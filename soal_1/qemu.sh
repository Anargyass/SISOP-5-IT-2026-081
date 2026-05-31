#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$SCRIPT_DIR"
OUTPUT_DIR="$ROOT_DIR/osboot"

usage() {
    cat <<'EOF'
Usage:
  ./qemu.sh --single
  ./qemu.sh --multi
  ./qemu.sh --all
EOF
}

ensure_artifact() {
    local file_path="$1"
    local script_path="$2"
    if [[ ! -f "$file_path" ]]; then
        bash "$script_path"
    fi
}

need() {
    command -v "$1" >/dev/null 2>&1 || {
        printf 'qemu.sh: missing required command: %s\n' "$1" >&2
        exit 1
    }
}

main() {
    need qemu-system-x86_64

    local mode="${1:-}"
    local qemu_args=(-m 1024 -smp 2 -nographic -serial mon:stdio -nic user,model=virtio-net-pci)

    if [[ -r /dev/kvm && -w /dev/kvm ]]; then
        qemu_args+=(-enable-kvm)
    fi

    case "$mode" in
        --single)
            ensure_artifact "$OUTPUT_DIR/bzImage" "$ROOT_DIR/kernel.sh"
            ensure_artifact "$OUTPUT_DIR/single.gz" "$ROOT_DIR/single.sh"
            exec qemu-system-x86_64 "${qemu_args[@]}" -kernel "$OUTPUT_DIR/bzImage" -initrd "$OUTPUT_DIR/single.gz" -append 'console=ttyS0 rdinit=/init'
            ;;
        --multi)
            ensure_artifact "$OUTPUT_DIR/bzImage" "$ROOT_DIR/kernel.sh"
            ensure_artifact "$OUTPUT_DIR/multi.gz" "$ROOT_DIR/multi.sh"
            exec qemu-system-x86_64 "${qemu_args[@]}" -kernel "$OUTPUT_DIR/bzImage" -initrd "$OUTPUT_DIR/multi.gz" -append 'console=ttyS0 rdinit=/init'
            ;;
        --all)
            ensure_artifact "$OUTPUT_DIR/farewell.iso" "$ROOT_DIR/iso.sh"
            exec qemu-system-x86_64 "${qemu_args[@]}" -cdrom "$OUTPUT_DIR/farewell.iso"
            ;;
        *)
            usage
            exit 1
            ;;
    esac
}

main "$@"
