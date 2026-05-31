#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$SCRIPT_DIR"
OUTPUT_DIR="$ROOT_DIR/osboot"
STAMP="$(date +%d%m%Y-%H%M%S)"
ARCHIVE="$OUTPUT_DIR/farewell_backup_${STAMP}.zip"

ensure_artifact() {
    local file_path="$1"
    local script_path="$2"
    if [[ ! -f "$file_path" ]]; then
        bash "$script_path"
    fi
}

need() {
    command -v "$1" >/dev/null 2>&1 || {
        printf 'backup.sh: missing required command: %s\n' "$1" >&2
        exit 1
    }
}

main() {
    need zip
    mkdir -p "$OUTPUT_DIR"

    ensure_artifact "$OUTPUT_DIR/bzImage" "$ROOT_DIR/kernel.sh"
    ensure_artifact "$OUTPUT_DIR/single.gz" "$ROOT_DIR/single.sh"
    ensure_artifact "$OUTPUT_DIR/multi.gz" "$ROOT_DIR/multi.sh"
    ensure_artifact "$OUTPUT_DIR/farewell.iso" "$ROOT_DIR/iso.sh"

    zip -j "$ARCHIVE" "$OUTPUT_DIR/bzImage" "$OUTPUT_DIR/single.gz" "$OUTPUT_DIR/multi.gz" "$OUTPUT_DIR/farewell.iso" >/dev/null
    rm -f "$OUTPUT_DIR/bzImage" "$OUTPUT_DIR/single.gz" "$OUTPUT_DIR/multi.gz" "$OUTPUT_DIR/farewell.iso"
    printf 'Backup archive created at %s\n' "$ARCHIVE"
}

main "$@"
