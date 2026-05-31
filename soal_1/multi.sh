#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$SCRIPT_DIR"
WORK_DIR="$ROOT_DIR/.work/multi"
ROOTFS_DIR="$WORK_DIR/rootfs"
CACHE_DIR="$WORK_DIR/cache"
OUTPUT_DIR="$ROOT_DIR/osboot"
ALPINE_VERSION="${ALPINE_VERSION:-3.21.3}"
ALPINE_ARCH="${ALPINE_ARCH:-x86_64}"
ALPINE_RELEASE_URL="${ALPINE_RELEASE_URL:-https://dl-cdn.alpinelinux.org/alpine/v3.21/releases/x86_64}"
MINIROOTFS="alpine-minirootfs-${ALPINE_VERSION}-${ALPINE_ARCH}.tar.gz"

need() {
    command -v "$1" >/dev/null 2>&1 || {
        printf 'multi.sh: missing required command: %s\n' "$1" >&2
        exit 1
    }
}

download() {
    local url="$1"
    local target="$2"
    if command -v curl >/dev/null 2>&1; then
        curl -L --fail --silent --show-error "$url" -o "$target"
    else
        wget -O "$target" "$url"
    fi
}

hash_password() {
    local password="$1"
    local salt="$2"
    openssl passwd -6 -salt "$salt" "$password"
}

pack_initramfs() {
    local rootfs="$1"
    local output="$2"

    if command -v cpio >/dev/null 2>&1; then
        (cd "$rootfs" && find . -print0 | LC_ALL=C sort -z | cpio --null -o --format=newc --owner 0:0) | gzip -9 > "$output"
        return
    fi

    python3 - "$rootfs" "$output" <<'PY'
import gzip
import os
import stat
import sys
from pathlib import Path

root = Path(sys.argv[1])
output = Path(sys.argv[2])

def pad(data: bytes) -> bytes:
    return data + b"\0" * ((4 - (len(data) % 4)) % 4)

def header(name: str, mode: int, uid: int, gid: int, size: int, mtime: int, nlink: int = 1, devmajor: int = 0, devminor: int = 0, rdevmajor: int = 0, rdevminor: int = 0, ino: int = 0) -> bytes:
    fields = [
        b"070701",
        f"{ino:08x}".encode(),
        f"{mode & 0xFFFFFFFF:08x}".encode(),
        f"{uid:08x}".encode(),
        f"{gid:08x}".encode(),
        f"{nlink:08x}".encode(),
        f"{mtime:08x}".encode(),
        f"{size:08x}".encode(),
        f"{devmajor:08x}".encode(),
        f"{devminor:08x}".encode(),
        f"{rdevmajor:08x}".encode(),
        f"{rdevminor:08x}".encode(),
        f"{len(name.encode()) + 1:08x}".encode(),
        b"00000000",
    ]
    return b"".join(fields)

entries = []
for path in sorted(root.rglob("*")):
    rel = path.relative_to(root).as_posix()
    st = path.lstat()
    entries.append((rel, st))

with gzip.open(output, "wb", compresslevel=9) as gz:
    ino = 1
    for rel, st in entries:
        mode = st.st_mode
        if stat.S_ISDIR(mode):
            size = 0
        elif stat.S_ISLNK(mode):
            size = len(os.readlink(root / rel).encode())
        else:
            size = st.st_size
        gz.write(header(rel, mode, st.st_uid, st.st_gid, size, int(st.st_mtime), st.st_nlink, ino=ino))
        gz.write(pad(rel.encode() + b"\0"))
        if stat.S_ISREG(mode):
            with open(root / rel, "rb") as fh:
                gz.write(pad(fh.read()))
        elif stat.S_ISLNK(mode):
            gz.write(pad(os.readlink(root / rel).encode()))
        ino += 1

    trailer = "TRAILER!!!"
    gz.write(header(trailer, 0, 0, 0, 0, 0, ino=ino))
    gz.write(pad(trailer.encode() + b"\0"))
PY
}

prepare_rootfs() {
    local tarball="$CACHE_DIR/$MINIROOTFS"
    local base_url="$ALPINE_RELEASE_URL/$MINIROOTFS"

    rm -rf "$ROOTFS_DIR"
    mkdir -p "$ROOTFS_DIR" "$CACHE_DIR" "$OUTPUT_DIR"

    if [[ ! -f "$tarball" ]]; then
        printf 'Downloading Alpine minirootfs...\n'
        download "$base_url" "$tarball"
    fi

    tar -xzf "$tarball" -C "$ROOTFS_DIR"

    cat > "$ROOTFS_DIR/etc/apk/repositories" <<'EOF'
http://dl-cdn.alpinelinux.org/alpine/v3.21/main
http://dl-cdn.alpinelinux.org/alpine/v3.21/community
EOF

    cat > "$ROOTFS_DIR/usr/bin/party" <<'EOF'
#!/bin/sh
exec /sbin/apk --repositories-file /etc/apk/repositories "$@"
EOF
    chmod +x "$ROOTFS_DIR/usr/bin/party"

    cat > "$ROOTFS_DIR/root/fuse3_demo.sh" <<'EOF'
#!/bin/sh
set -eu

if ! command -v party >/dev/null 2>&1; then
    echo 'party is not available' >&2
    exit 1
fi

party add --no-cache acl fuse3 fuse3-dev gcc musl-dev make >/dev/null

cat > /tmp/fuse3_demo.c <<'C'
#define FUSE_USE_VERSION 314
#define _FILE_OFFSET_BITS 64

#include <fuse3/fuse.h>
#include <errno.h>
#include <string.h>

static const char *demo_path = "/hello.txt";
static const char *demo_text = "Farewell Party FUSE demo\n";

static int demo_getattr(const char *path, struct stat *stbuf, struct fuse_file_info *fi)
{
    (void)fi;
    memset(stbuf, 0, sizeof(*stbuf));

    if (strcmp(path, "/") == 0) {
        stbuf->st_mode = S_IFDIR | 0755;
        stbuf->st_nlink = 2;
        return 0;
    }

    if (strcmp(path, demo_path) == 0) {
        stbuf->st_mode = S_IFREG | 0444;
        stbuf->st_nlink = 1;
        stbuf->st_size = strlen(demo_text);
        return 0;
    }

    return -ENOENT;
}

static int demo_readdir(const char *path, void *buf, fuse_fill_dir_t filler, off_t offset, struct fuse_file_info *fi, enum fuse_readdir_flags flags)
{
    (void)offset;
    (void)fi;
    (void)flags;

    if (strcmp(path, "/") != 0) {
        return -ENOENT;
    }

    filler(buf, ".", NULL, 0, 0);
    filler(buf, "..", NULL, 0, 0);
    filler(buf, demo_path + 1, NULL, 0, 0);
    return 0;
}

static int demo_open(const char *path, struct fuse_file_info *fi)
{
    if (strcmp(path, demo_path) != 0) {
        return -ENOENT;
    }

    if ((fi->flags & O_ACCMODE) != O_RDONLY) {
        return -EACCES;
    }

    return 0;
}

static int demo_read(const char *path, char *buf, size_t size, off_t offset, struct fuse_file_info *fi)
{
    (void)fi;

    if (strcmp(path, demo_path) != 0) {
        return -ENOENT;
    }

    size_t len = strlen(demo_text);
    if ((size_t)offset >= len) {
        return 0;
    }

    if (offset + (off_t)size > (off_t)len) {
        size = len - (size_t)offset;
    }

    memcpy(buf, demo_text + offset, size);
    return (int)size;
}

static const struct fuse_operations demo_ops = {
    .getattr = demo_getattr,
    .readdir = demo_readdir,
    .open = demo_open,
    .read = demo_read,
};

int main(int argc, char *argv[])
{
    return fuse_main(argc, argv, &demo_ops, NULL);
}
C

    gcc -O2 -Wall -Wextra -D_FILE_OFFSET_BITS=64 /tmp/fuse3_demo.c -o /tmp/fuse3_demo -lfuse3

    mkdir -p /mnt/fuse3_demo
    /tmp/fuse3_demo /mnt/fuse3_demo -f &
    demo_pid=$!
    trap 'kill "$demo_pid" >/dev/null 2>&1 || true; umount /mnt/fuse3_demo >/dev/null 2>&1 || true' EXIT INT TERM

    sleep 1
    cat /mnt/fuse3_demo/hello.txt
    umount /mnt/fuse3_demo
    kill "$demo_pid" >/dev/null 2>&1 || true
    trap - EXIT INT TERM
    echo 'FUSE demo completed.'
EOF
    chmod +x "$ROOTFS_DIR/root/fuse3_demo.sh"

    mkdir -p "$ROOTFS_DIR/home/henn" "$ROOTFS_DIR/home/hann" "$ROOTFS_DIR/home/viii" "$ROOTFS_DIR/home/kids" "$ROOTFS_DIR/etc/init.d" "$ROOTFS_DIR/dev/pts" "$ROOTFS_DIR/run" "$ROOTFS_DIR/tmp" "$ROOTFS_DIR/root"

    local root_hash henn_hash hann_hash viii_hash kids_hash
    root_hash="$(hash_password root123 root)"
    henn_hash="$(hash_password henn123 henn)"
    hann_hash="$(hash_password hann123 hann)"
    viii_hash="$(hash_password viii123 viii)"
    kids_hash="$(hash_password kids123 kids)"

    cat > "$ROOTFS_DIR/etc/passwd" <<'EOF'
root:x:0:0:root:/root:/bin/sh
henn:x:1000:1000:Henn:/home/henn:/bin/sh
hann:x:1001:1001:Hann:/home/hann:/bin/sh
viii:x:1002:1002:Viii:/home/viii:/bin/sh
kids:x:1003:1003:Kids:/home/kids:/bin/sh
EOF

    cat > "$ROOTFS_DIR/etc/group" <<'EOF'
root:x:0:
henn:x:1000:
hann:x:1001:
viii:x:1002:
kids:x:1003:
EOF

    cat > "$ROOTFS_DIR/etc/shadow" <<EOF
root:${root_hash}:0:0:99999:7:::
henn:${henn_hash}:0:0:99999:7:::
hann:${hann_hash}:0:0:99999:7:::
viii:${viii_hash}:0:0:99999:7:::
kids:${kids_hash}:0:0:99999:7:::
EOF

    cat > "$ROOTFS_DIR/etc/profile" <<'EOF'
if [ -t 0 ]; then
    clear 2>/dev/null || true
    cat <<'BANNER'
 ______                 _______              _   _            
|  ____|               |__   __|            | | | |           
| |__ __ _ _ __ ___  ___   | | ___  _ __    | |_| |__   ___   
|  __/ _` | '__/ _ \/ __|  | |/ _ \| '__|   | __| '_ \ / _ \  
| | | (_| | | |  __/ (__   | | (_) | |      | |_| | | |  __/  
|_|  \__,_|_|  \___|\___|  |_|\___/|_|       \__|_| |_|\___|  

BANNER
    echo "Welcome, ${USER:-root}."
fi
EOF

    cat > "$ROOTFS_DIR/etc/apk/repositories" <<'EOF'
http://dl-cdn.alpinelinux.org/alpine/v3.21/main
http://dl-cdn.alpinelinux.org/alpine/v3.21/community
EOF

    cat > "$ROOTFS_DIR/etc/inittab" <<'EOF'
::sysinit:/etc/init.d/rcS
ttyS0::respawn:/sbin/getty -L ttyS0 115200 vt100
tty1::respawn:/sbin/getty 115200 tty1 vt100
::ctrlaltdel:/sbin/reboot
::shutdown:/bin/umount -a -r
EOF

    cat > "$ROOTFS_DIR/etc/init.d/rcS" <<'EOF'
#!/bin/sh
mount -t proc proc /proc
mount -t sysfs sys /sys
mount -t devtmpfs devtmpfs /dev 2>/dev/null || mount -t tmpfs tmpfs /dev
mkdir -p /dev/pts /dev/shm /run /tmp /root
mount -t devpts devpts /dev/pts 2>/dev/null || true
mount -t tmpfs tmpfs /run
mount -t tmpfs tmpfs /tmp

if command -v udhcpc >/dev/null 2>&1; then
    udhcpc -i eth0 -q -n -t 5 || true
fi

cat > /etc/resolv.conf <<'RESOLV'
nameserver 10.0.2.3
nameserver 8.8.8.8
nameserver 1.1.1.1
RESOLV

chmod 755 /root /tmp
chmod 700 /root
chmod 1777 /tmp

chmod 755 /home/henn /home/hann /home/viii /home/kids

if ! command -v setfacl >/dev/null 2>&1; then
    if command -v party >/dev/null 2>&1; then
        party add --no-cache acl >/dev/null 2>&1 || true
    fi
fi

if command -v setfacl >/dev/null 2>&1; then
    setfacl -m u:henn:rwx /home/henn /home/hann /home/viii /home/kids
    setfacl -m u:hann:rwx /home/hann /home/viii /home/kids
    setfacl -m u:viii:rwx /home/viii /home/kids
    setfacl -m u:kids:rwx /home/kids
else
    echo 'Warning: setfacl is not available, using basic home-directory permissions.'
fi

chmod 755 /home/henn
chmod 755 /home/hann
chmod 755 /home/viii
chmod 755 /home/kids
chown -R henn:henn /home/henn
chown -R hann:hann /home/hann
chown -R viii:viii /home/viii
chown -R kids:kids /home/kids
exit 0
EOF
    chmod +x "$ROOTFS_DIR/etc/init.d/rcS"

    cat > "$ROOTFS_DIR/init" <<'EOF'
#!/bin/sh
exec /sbin/init
EOF
    chmod +x "$ROOTFS_DIR/init"

    chmod 1777 "$ROOTFS_DIR/tmp"
    chmod 700 "$ROOTFS_DIR/root"
    chmod 755 "$ROOTFS_DIR/home" "$ROOTFS_DIR/dev" "$ROOTFS_DIR/proc" "$ROOTFS_DIR/sys" "$ROOTFS_DIR/etc"
}

main() {
    need openssl
    need tar
    need gzip
    need python3

    prepare_rootfs
    pack_initramfs "$ROOTFS_DIR" "$OUTPUT_DIR/multi.gz"
    printf 'Multi-user initramfs built at %s\n' "$OUTPUT_DIR/multi.gz"
}

main "$@"
