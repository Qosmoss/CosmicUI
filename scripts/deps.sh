#!/bin/bash
# check build dependencies and install whatever is missing.
# build.sh calls install_deps first; standalone (as root): ./scripts/deps.sh

SAMLOADER_URL="https://github.com/topjohnwu/samloader-rs/releases/download/2.2.0/samloader-v2.2.0-linux-x86_64.zip"
APKTOOL_URL="https://github.com/iBotPeaches/Apktool/releases/download/v2.11.1/apktool_2.11.1.jar"
SIGNER_URL="https://github.com/patrickfav/uber-apk-signer/releases/download/v1.3.0/uber-apk-signer-1.3.0.jar"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APKTOOL_JAR="$ROOT_DIR/tools/apktool.jar"
APK_SIGNER_JAR="$ROOT_DIR/tools/uber-apk-signer.jar"
SAMLOADER="$ROOT_DIR/tools/samloader"

APT_PKGS=(curl git lz4 unzip tar gawk sed findutils coreutils attr xxd file
    default-jdk-headless android-sdk-libsparse-utils liblz4-1 liblzma5
    libdeflate0 libselinux1 libuuid1 libzstd1 erofs-utils android-sdk-libsparse-utils)

# true if mkfs.erofs and fsck.erofs exist and are at least 1.8
_erofs_ok() {
    command -v fsck.erofs >/dev/null 2>&1 || return 1
    local v
    v="$(mkfs.erofs -V 2>&1 | grep -oE '[0-9]+\.[0-9]+(\.[0-9]+)?' | head -n1)"
    [ -n "$v" ] && [ "$(printf '1.8\n%s\n' "$v" | sort -V | head -n1)" = 1.8 ]
}

download() {
    curl -fLsS --retry 4 "$1" -o "$2" || die "download failed: $1"
}


install_deps() {
    info "checking dependencies"
    apt-get update
    apt-get install -y --no-install-recommends "${APT_PKGS[@]}"
    local need_sam=""
    [ -x "$SAMLOADER" ] || need_sam=1
    if [ -n "$need_sam" ]; then
        info "installing samloader"
        download "$SAMLOADER_URL" "./samloader.zip"
        unzip -ojq "./samloader.zip" -d "$ROOT_DIR/tools"
        chmod +x "$SAMLOADER"
        rm -rf ./samloader.zip
    fi
    hash -r
    # apktool and the APK signer (helpers and URLs live in apk.sh)
    download "$APKTOOL_URL" "$APKTOOL_JAR"
    download "$SIGNER_URL" "$APK_SIGNER_JAR"
    _erofs_ok || die "erofs-utils is still older than 1.8 (check PATH)"
    info "all dependencies ready"
}

# run directly
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    set -euo pipefail
    ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
    WORK_DIR="$ROOT_DIR/workspace"
    source "$ROOT_DIR/scripts/common.sh"
    [ "$EUID" -eq 0 ] || die "run as root"
    install_deps
fi
