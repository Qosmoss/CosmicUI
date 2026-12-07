#!/bin/bash
# ./build.sh <target> <base>   e.g. ./build.sh a55 s23fe
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"

usage() {
    printf 'usage: ./build.sh <target> <base>\n' >&2
    exit 2
}

TARGET="${1:-}"
SOURCE="${2:-}"
[ -n "$TARGET" ] && [ -n "$SOURCE" ] || usage

BASE_CFG="./target/$TARGET/$SOURCE.sh"
TARGET_CFG="./target/$TARGET/config.sh"
[ -f "$BASE_CFG" ]   || { printf 'no base config: %s\n' "$BASE_CFG" >&2; exit 1; }
[ -f "$TARGET_CFG" ] || { printf 'no target config: %s\n' "$TARGET_CFG" >&2; exit 1; }

# load config, helpers, and pipeline stages
source ./config.sh
source ./scripts/common.sh
source ./scripts/firmware.sh
source ./scripts/patch_port.sh
source ./scripts/repack_img.sh
source ./scripts/utils.sh

# fail fast before starting any work
require_cmds samloader curl lz4 unzip tar simg2img lpunpack fsck.erofs mkfs.erofs \
    getfattr setfattr find awk tac sed sudo xxd

# prepare one firmware node and extract its partitions
fetch() {
    source "$1"
    firmware_paths "$2"
    prepare_firmware
}

main() {
    info "1/4 donor ($SOURCE)"
    fetch "$BASE_CFG" "$SOURCE"

    info "2/4 target ($TARGET)"
    fetch "$TARGET_CFG" "$TARGET"

    info "3/4 patches"
    patch_port
    if [ "${COSMICUI_CI_LOW_DISK:-0}" = 1 ]; then
        # All patches have finished; no original rootfs is needed by repack.
        case "$WORK_DIR" in "$ROOT_DIR/workspace") ;; *) die "unexpected CI workspace";; esac
        for node in "$SOURCE" "$TARGET"; do
            version_file="$WORK_DIR/firmwares/$node/firmware-version.txt"
            if [ -s "$version_file" ]; then
                cp "$version_file" "$PORT/$node-firmware-version.txt"
            fi
        done
        sudo rm -rf -- "$WORK_DIR/firmwares/$SOURCE" "$WORK_DIR/firmwares/$TARGET"
        df -h "$WORK_DIR"
    fi

    info "4/4 repack"
    repack_img

    write_manifest
    for node in "$SOURCE" "$TARGET"; do
        if [ -s "$PORT/$node-firmware-version.txt" ]; then
            printf '%s_firmware=%s\n' "$node" "$(cat "$PORT/$node-firmware-version.txt")" >> "$OUTPUT/build-info.txt"
        fi
    done
    info "done. images in $OUTPUT/super"
}

main
