#!/bin/bash
# ./build.sh <target> <base>   e.g. ./build.sh a55 s23fe
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"

usage() {
    printf 'usage: ./build.sh [--check] <target> <base>\n' >&2
    exit 2
}

CHECK=0
if [ "${1:-}" = "--check" ]; then
    CHECK=1
    shift
fi
[ $# -le 2 ] || usage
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
source ./scripts/patch.sh
source ./scripts/repack_img.sh
source ./scripts/utils.sh

# fail fast before starting any work; --check only parses configs and patches
if [ "$CHECK" -eq 0 ]; then
    require_cmds samloader curl lz4 unzip tar simg2img lpunpack fsck.erofs mkfs.erofs \
        getfattr setfattr find awk tac sed sudo xxd java sha256sum git xargs
fi

# prepare one firmware node and extract its partitions
fetch() {
    source "$1"
    firmware_paths "$2"
    prepare_firmware
}

main() {
    if [ "$CHECK" -eq 1 ]; then
        source "$BASE_CFG"
        patch_validate
        info "check: configs and patches ok"
        return 0
    fi

    info "1/4 donor ($SOURCE)"
    fetch "$BASE_CFG" "$SOURCE"

    info "2/4 target ($TARGET)"
    fetch "$TARGET_CFG" "$TARGET"

    info "3/4 patches"
    patch_apply

    info "4/4 repack"
    repack_img

    write_manifest
    write_checksums
    info "done. images in $OUTPUT/super"
}

main
