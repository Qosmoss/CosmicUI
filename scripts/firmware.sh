#!/bin/bash
# download -> unpacked -> extracted -> rootfs. each step deletes its input, so
# only unpacked/, rootfs/ and the small metadata/ remain. a step writes under a
# temporary name first, so an interrupted one is redone.

download_fw() {
    [ -f "$ZIP" ] && return 0
    local ver="$VERSION"
    [ -n "$ver" ] || ver="$(samloader check-update -m "$MODEL" -r "$REGION" | tail -n1 | tr -d '\r')"
    info "downloading $MODEL/$REGION $ver"
    mkdir -p "$NODE_DIR"
    rm -f "$ZIP.part"
    samloader download -m "$MODEL" -r "$REGION" -v "$ver" -o "$ZIP.part"
    mv "$ZIP.part" "$ZIP"
}

unpack_fw() {
    [ -f "$UNPACKED/super.img" ] && return 0
    download_fw
    local tmp="$UNPACKED.tmp" ap f
    ap="$(unzip -Z1 "$ZIP" | grep -m1 -E '^AP_.*\.tar(\.md5)?$')" || die "no AP tar in $ZIP"
    info "unpacking $ap"
    rm -rf "$tmp" "$UNPACKED" && mkdir -p "$tmp"
    unzip -p "$ZIP" "$ap" | tar -xf - -C "$tmp"
    for f in "$tmp"/*.lz4; do
        [ ! -e "$f" ] || lz4 -q -d --rm "$f" "${f%.lz4}"
    done
    mv "$tmp" "$UNPACKED"
    rm "$ZIP"
}

split_super() {
    [ -d "$EXTRACTED" ] && return 0
    unpack_fw
    local tmp="$EXTRACTED.tmp" raw="$UNPACKED/super.img" img
    rm -rf "$tmp" && mkdir -p "$tmp"
    if file -b "$raw" | grep -qi sparse; then
        simg2img "$raw" "$tmp/super.raw"
        raw="$tmp/super.raw"
    fi
    info "splitting super.img"
    lpunpack "$raw" "$tmp"
    rm -f "$tmp/super.raw" "$tmp"/*_b.img
    for img in "$tmp"/*_a.img; do
        [ ! -f "$img" ] || mv "$img" "${img%_a.img}.img"
    done
    mv "$tmp" "$EXTRACTED"
    rm "$UNPACKED/super.img"
}

extract_rootfs() {
    split_super
    local tmp="$ROOTFS.tmp" img name
    rm -rf "$tmp" "$METADATA" && mkdir -p "$tmp" "$METADATA"
    for img in "$EXTRACTED"/*.img; do
        [ -s "$img" ] || continue
        name="$(basename "$img" .img)"
        info "extracting $name"
        fsck.erofs --extract="$tmp/$name" --xattrs --preserve "$img" >/dev/null
        record_attrs "$tmp/$name" "$METADATA/unified_config-$name"
    done
    mv "$tmp" "$ROOTFS"
    rm -r "$EXTRACTED"
}

# fetch_firmware <config-file> <node>
fetch_firmware() {
    source "$1"
    NODE_DIR="$WORK_DIR/firmwares/$2"
    ZIP="$NODE_DIR/firmware.zip"
    UNPACKED="$NODE_DIR/unpacked"
    EXTRACTED="$NODE_DIR/extracted"
    ROOTFS="$NODE_DIR/rootfs"
    METADATA="$NODE_DIR/metadata"

    if [ -d "$ROOTFS" ] && [ -d "$UNPACKED" ]; then
        info "have $NODE_DIR"
    else
        extract_rootfs
    fi
}
