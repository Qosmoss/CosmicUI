#!/bin/bash
# shared helpers for build.sh and the phase scripts.

info() { printf '==> %s\n' "$*"; }
warn() { printf 'WARNING: %s\n' "$*" >&2; }
die()  { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

# stop if any tool is missing
require_cmds() {
    local miss=() c
    for c in "$@"; do command -v "$c" >/dev/null 2>&1 || miss+=("$c"); done
    [ ${#miss[@]} -eq 0 ] || die "missing tools: ${miss[*]}"
}

# point firmware vars at one node under workspace/firmwares/
firmware_paths() {
    NODE_DIR="$WORK_DIR/firmwares/$1"
    FIRMWARE="$NODE_DIR/downloads/firmware.zip"
    UNPACKED="$NODE_DIR/unpacked"
    EXTRACTED="$NODE_DIR/extracted"
    ROOTFS="$NODE_DIR/rootfs"
    METADATA="$NODE_DIR/metadata"
}

# merge extra metadata into port config; on duplicate paths, last line wins
merge_metadata() {
    local port="$1"; shift
    mkdir -p "$(dirname "$port")"
    [ -f "$port" ] || : > "$port"

    local f srcs=("$port")
    for f in "$@"; do [ -f "$f" ] && srcs+=("$f"); done

    local tmp; tmp="$(mktemp)"
    tac "${srcs[@]}" | awk -F'|' '!seen[$1]++' | tac > "$tmp"
    mv -f "$tmp" "$port"
}

# dump rel|uid|gid|mode|selinux|caps for every entry under $1 into $2
record_attrs() {
    local out="$1" cfg="$2" pfx="${1%/*}"
    local num sel cap
    num="$(mktemp)"; sel="$(mktemp)"; cap="$(mktemp)"

    # -printf uses lstat so symlinks keep their own mode; getfattr exits
    # non-zero when an entry lacks the attribute, but still outputs valid data.
    sudo find "$out" -printf '%p|%U|%G|%m\n' > "$num"
    sudo getfattr -R -n security.selinux    -h --absolute-names "$out" > "$sel" 2>/dev/null || true
    sudo getfattr -R -n security.capability -e hex -h --absolute-names "$out" > "$cap" 2>/dev/null || true

    awk -v PFX="$pfx" '
      /^# file: /              { cur = substr($0, 9); next }
      /^security\.selinux="/   { gsub(/^security\.selinux="|"/, ""); sel[cur] = $0; next }
      /^security\.capability=/ { cap[cur] = substr($0, index($0, "=") + 1); next }
      !index($0, "|")          { next }
      {
        split($0, a, "|"); p = a[1]
        k = (p in cap) ? cap[p] : "0x0"
        rel = (index(p, PFX) == 1) ? substr(p, length(PFX) + 1) : p
        printf "%s|%s|%s|%s|%s|%s\n", rel, a[2], a[3], a[4], sel[p], k
      }
    ' "$sel" "$cap" "$num" > "$cfg"

    rm -f "$num" "$sel" "$cap"
}

# apply unified_config attributes to the port tree before mkfs.erofs
apply_attrs() {
    local cfg="$1" rel uid gid mode ctx caps path cap_hex
    while IFS='|' read -r rel uid gid mode ctx caps; do
        [ -n "$rel" ] || continue
        path="$PORT_ROOTFS$rel"
        [ -e "$path" ] || [ -L "$path" ] || continue

        sudo chown -h "$uid:$gid" "$path" || warn "chown: $path"
        sudo chmod -h "$mode" "$path" 2>/dev/null || true
        [ -L "$path" ] && continue

        [ -n "$ctx" ] && { sudo setfattr -n security.selinux -v "$ctx" "$path" 2>/dev/null || true; }

        if [ "$caps" != "0x0" ]; then
            cap_hex="$(printf '%s' "${caps#0x}" | xxd -r -p | xxd -p -c 256)"
            sudo setfattr -h -n security.capability -v "0x$cap_hex" "$path" || warn "caps: $path"
        fi
    done < "$cfg"
}

# hash the output images so a flashed build can be verified later
write_checksums() {
    ( cd "$OUTPUT" && find . -type f -name '*.img' -print0 \
        | sort -z | xargs -0 -r sha256sum > SHA256SUMS )
}

# record build inputs so output images trace back to their source
write_manifest() {
    mkdir -p "$OUTPUT"
    local commit="unknown" dirty="no" p
    if command -v git >/dev/null 2>&1; then
        commit="$(git rev-parse HEAD 2>/dev/null || echo unknown)"
        [ -n "$(git status --porcelain 2>/dev/null)" ] && dirty="yes"
    fi
    {
        printf 'CosmicUI build manifest\ndate_utc=%s\nrom=%s %s\ntarget=%s\nbase=%s\ngit_commit=%s\ngit_dirty=%s\npatches:\n' \
            "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$ROM_NAME" "$ROM_VERSION" "$TARGET" "$SOURCE" "$commit" "$dirty"
        for p in "${PATCHES[@]}"; do printf '  - %s\n' "$p"; done
    } > "$OUTPUT/build-info.txt"
}
