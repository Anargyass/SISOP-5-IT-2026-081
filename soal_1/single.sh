#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$SCRIPT_DIR"
WORK_DIR="$ROOT_DIR/.work/single"
ROOTFS_DIR="$WORK_DIR/rootfs"
CACHE_DIR="$WORK_DIR/cache"
OUTPUT_DIR="$ROOT_DIR/osboot"
ALPINE_VERSION="${ALPINE_VERSION:-3.21.3}"
ALPINE_ARCH="${ALPINE_ARCH:-x86_64}"
ALPINE_RELEASE_URL="${ALPINE_RELEASE_URL:-https://dl-cdn.alpinelinux.org/alpine/v3.21/releases/x86_64}"
MINIROOTFS="alpine-minirootfs-${ALPINE_VERSION}-${ALPINE_ARCH}.tar.gz"
ROOT_PASSWORD="${ROOT_PASSWORD:-root123}"

need() {
    command -v "$1" >/dev/null 2>&1 || {
        printf 'single.sh: missing required command: %s\n' "$1" >&2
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

    cat > "$ROOTFS_DIR/etc/profile" <<'EOF'
if [ -t 0 ]; then
    clear 2>/dev/null || true
    cat <<'BANNER'
 ______                 _        _ _
|  ____|               | |      | | |
| |__ __ _ _ __ ___  ___| | _____| | |
|  __/ _` | '__/ _ \/ __| |/ / _ \ | |
| | | (_| | | |  __/ (__|   <  __/ | |
|_|  \__,_|_|  \___|\___|_|\_\___|_|_|

BANNER
    echo "Welcome, ${USER:-root}."
fi
EOF

    local root_hash
    root_hash="$(hash_password "$ROOT_PASSWORD" root)"
    cat > "$ROOTFS_DIR/etc/shadow" <<EOF
root:${root_hash}:0:0:99999:7:::
EOF
    cat > "$ROOTFS_DIR/etc/passwd" <<'EOF'
root:x:0:0:root:/root:/bin/sh
EOF
    cat > "$ROOTFS_DIR/etc/group" <<'EOF'
root:x:0:
EOF

    mkdir -p "$ROOTFS_DIR/dev" "$ROOTFS_DIR/proc" "$ROOTFS_DIR/sys" "$ROOTFS_DIR/etc" "$ROOTFS_DIR/tmp" "$ROOTFS_DIR/root" "$ROOTFS_DIR/run" "$ROOTFS_DIR/dev/pts"
    chmod 1777 "$ROOTFS_DIR/tmp"
    chmod 700 "$ROOTFS_DIR/root"

    cat > "$ROOTFS_DIR/init" <<'EOF'
#!/bin/sh
set -eu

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

export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
exec /bin/sh -l
EOF
    chmod +x "$ROOTFS_DIR/init"
}

main() {
    need openssl
    need tar
    need gzip
    need python3

    prepare_rootfs
    pack_initramfs "$ROOTFS_DIR" "$OUTPUT_DIR/single.gz"
    printf 'Single-user initramfs built at %s\n' "$OUTPUT_DIR/single.gz"
}

main "$@"
