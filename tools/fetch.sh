#!/bin/bash
# Download the pinned patch tools into tools/bin/.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
source tools/tools.conf

fetch() {
    local url="$1" sha="$2" out="$3"

    if [ -f "$out" ]; then
        if printf '%s  %s\n' "$sha" "$out" | sha256sum -c - >/dev/null 2>&1; then
            printf 'have %s\n' "${out#"$PWD"/}"
            return 0
        fi
        printf 'checksum mismatch, replacing %s\n' "${out#"$PWD"/}"
        rm -f "$out"
    fi

    mkdir -p "$(dirname "$out")"
    printf 'downloading %s\n' "${out#"$PWD"/}"
    if ! curl -fLsS --retry 4 "$url" -o "$out.part"; then
        rm -f "$out.part"
        printf 'download failed: %s\n' "$url" >&2
        exit 1
    fi
    if ! printf '%s  %s\n' "$sha" "$out.part" | sha256sum -c - >/dev/null; then
        rm -f "$out.part"
        printf 'checksum failed: %s\n' "$url" >&2
        exit 1
    fi
    mv -f "$out.part" "$out"
}

fetch "$APKTOOL_URL" "$APKTOOL_SHA256" "$APKTOOL_JAR"
fetch "$SIGNER_URL" "$SIGNER_SHA256" "$APK_SIGNER_JAR"
