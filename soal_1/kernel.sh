#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$SCRIPT_DIR"
WORK_DIR="$ROOT_DIR/.work/kernel"
SRC_DIR="$WORK_DIR/linux-6.1.1"
OUTPUT_DIR="$ROOT_DIR/osboot"
KERNEL_VERSION="${KERNEL_VERSION:-6.1.1}"
JOBS="${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 4)}"
BASE_URL="${KERNEL_BASE_URL:-https://cdn.kernel.org/pub/linux/kernel/v6.x}"

need() {
    command -v "$1" >/dev/null 2>&1 || {
        printf 'kernel.sh: missing required command: %s\n' "$1" >&2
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

apply_fragment() {
    local config_file="$1"

    while IFS='=' read -r key value; do
        [[ "$key" == CONFIG_* ]] || continue
        key="${key#CONFIG_}"
        case "$value" in
            y)
                scripts/config --enable "$key"
                ;;
            m)
                scripts/config --module "$key"
                ;;
            n)
                scripts/config --disable "$key"
                ;;
        esac
    done < <(grep '^CONFIG_' "$config_file" || true)

    make olddefconfig >/dev/null
}

main() {
    need make
    need tar
    need bc
    need perl
    need gcc
    need ld

    mkdir -p "$WORK_DIR" "$OUTPUT_DIR"

    local archive_name="linux-${KERNEL_VERSION}.tar.xz"
    local archive_path="$WORK_DIR/$archive_name"
    local source_url="$BASE_URL/$archive_name"

    if [[ ! -d "$SRC_DIR" ]]; then
        if [[ ! -f "$archive_path" ]]; then
            printf 'Downloading Linux %s...\n' "$KERNEL_VERSION"
            download "$source_url" "$archive_path"
        fi
        rm -rf "$SRC_DIR"
        tar -xf "$archive_path" -C "$WORK_DIR"
    fi

    pushd "$SRC_DIR" >/dev/null
    make mrproper >/dev/null
    make x86_64_defconfig >/dev/null

    if [[ -f "$ROOT_DIR/.config" ]]; then
        if [[ ! -x scripts/config ]]; then
            printf 'kernel.sh: scripts/config not found in kernel tree\n' >&2
            exit 1
        fi
        apply_fragment "$ROOT_DIR/.config"
    fi

    make -j"$JOBS" bzImage
    cp arch/x86/boot/bzImage "$OUTPUT_DIR/bzImage"
    popd >/dev/null

    printf 'Kernel built at %s\n' "$OUTPUT_DIR/bzImage"
}

main "$@"
