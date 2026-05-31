#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$SCRIPT_DIR"
OUTPUT_DIR="$ROOT_DIR/osboot"
WORK_DIR="$ROOT_DIR/.work/iso"
ISO_ROOT="$WORK_DIR/iso"
ISO_PATH="$OUTPUT_DIR/farewell.iso"

ensure_artifact() {
    local file_path="$1"
    local script_path="$2"
    if [[ ! -f "$file_path" ]]; then
        bash "$script_path"
    fi
}

need() {
    command -v "$1" >/dev/null 2>&1 || {
        printf 'iso.sh: missing required command: %s\n' "$1" >&2
        exit 1
    }
}

main() {
    need grub-mkrescue
    need xorriso

    mkdir -p "$OUTPUT_DIR" "$ISO_ROOT/boot/grub"

    ensure_artifact "$OUTPUT_DIR/bzImage" "$ROOT_DIR/kernel.sh"
    ensure_artifact "$OUTPUT_DIR/single.gz" "$ROOT_DIR/single.sh"
    ensure_artifact "$OUTPUT_DIR/multi.gz" "$ROOT_DIR/multi.sh"

    cp "$OUTPUT_DIR/bzImage" "$ISO_ROOT/boot/bzImage"
    cp "$OUTPUT_DIR/single.gz" "$ISO_ROOT/boot/single.gz"
    cp "$OUTPUT_DIR/multi.gz" "$ISO_ROOT/boot/multi.gz"

    cat > "$ISO_ROOT/boot/grub/grub.cfg" <<'EOF'
set timeout=5
set default=0

menuentry "Farewell Party - Single User" {
    linux /boot/bzImage console=ttyS0 rdinit=/init
    initrd /boot/single.gz
}

menuentry "Farewell Party - Multi User" {
    linux /boot/bzImage console=ttyS0 rdinit=/init
    initrd /boot/multi.gz
}
EOF

    grub-mkrescue -o "$ISO_PATH" "$ISO_ROOT" >/dev/null
    printf 'ISO built at %s\n' "$ISO_PATH"
}

main "$@"
