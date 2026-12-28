#!/bin/bash
# copy the donor into $PORT, then run every patches/<name>/patch.sh in order.
# a patch may also ship a metadata file with attribute lines.

# set_prop <file in rootfs> <key> <value>
set_prop() {
    local file="$PORT_ROOTFS/$1"
    sed -i "/^$2=/d" "$file"
    printf '%s=%s\n' "$2" "$3" >> "$file"
}

# build_props <partition>...; print the build.prop files that exist
build_props() {
    local part f
    for part in "$@"; do
        for f in "$part/build.prop" "$part/etc/build.prop" "$part/system/build.prop"; do
            [ ! -f "$PORT_ROOTFS/$f" ] || printf '%s\n' "$f"
        done
    done
}

# stock <path in rootfs>: replace the donor's copy with the target's,
# together with its attributes
stock() {
    [ -e "$TARGET_ROOTFS/$1" ] || die "not in target firmware: $1"
    rm -rf "${PORT_ROOTFS:?}/$1"
    mkdir -p "$(dirname "$PORT_ROOTFS/$1")"
    cp -a "$TARGET_ROOTFS/$1" "$PORT_ROOTFS/$1"

    awk -F'|' -v p="/$1" '
        { under = ($1 == p || index($1, p "/") == 1) }
        NR == FNR { if (under) print; next }
        !under' "$TARGET_METADATA" "$PORT_METADATA" > "$PORT_METADATA.tmp"
    mv "$PORT_METADATA.tmp" "$PORT_METADATA"
}

apply_patches() {
    info "copying donor"
    rm -rf "$PORT" && mkdir -p "$PORT_ROOTFS"
    cp -a "$SOURCE_ROOTFS"/. "$PORT_ROOTFS/"
    cp "$SOURCE_METADATA" "$PORT_METADATA"

    # boot images always come from the target: the donor's cannot boot it
    find "$TARGET_UNPACKED" -maxdepth 1 -name '*.img' ! -name 'super*' \
        ! -name userdata.img -exec cp {} "$PORT/" \;

    local patch PATCH_DIR
    for patch in "${PATCHES[@]}"; do
        PATCH_DIR="$ROOT_DIR/patches/$patch"
        [ -f "$PATCH_DIR/patch.sh" ] || die "no patch: $patch"
        info "patch: $patch"
        # keep this a plain statement: behind || or if, set -e stops working
        ( source "$PATCH_DIR/patch.sh" )
        [ ! -f "$PATCH_DIR/metadata" ] || merge_metadata "$PORT_METADATA" "$PATCH_DIR/metadata"
    done
    rm -rf "$WORK_DIR/apktool"
}
