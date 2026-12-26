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

# the whole build runs as root
[ "$EUID" -eq 0 ] || { printf 'ERROR: run as root\n' >&2; exit 1; }

BASE_CFG="./target/$TARGET/$SOURCE.sh"
TARGET_CFG="./target/$TARGET/config.sh"
[ -f "$BASE_CFG" ]   || { printf 'no base config: %s\n' "$BASE_CFG" >&2; exit 1; }
[ -f "$TARGET_CFG" ] || { printf 'no target config: %s\n' "$TARGET_CFG" >&2; exit 1; }

# load config, helpers, and pipeline stages
source ./config.sh
source ./scripts/common.sh
source ./scripts/deps.sh
source ./scripts/firmware.sh
source ./scripts/apk.sh
source ./scripts/patch.sh
source ./scripts/repack_img.sh

# check and install tools before starting any work
install_deps

info "1/4 donor ($SOURCE)"
fetch_firmware "$BASE_CFG" "$SOURCE"

info "2/4 target ($TARGET)"
fetch_firmware "$TARGET_CFG" "$TARGET"

info "3/4 patches"
apply_patches

info "4/4 repack"
repack_img

write_manifest
info "done. images in $OUTPUT/super"
