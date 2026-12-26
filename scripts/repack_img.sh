#!/bin/bash
# apply recorded attrs, repack each partition as erofs into $OUTPUT/super

repack_img() {
    case "$OUTPUT" in "$WORK_DIR"/output) ;; *) die "unexpected OUTPUT: $OUTPUT" ;; esac
    [ -d "$PORT_ROOTFS" ] || die "missing $PORT_ROOTFS"

    local -a parts
    mapfile -t parts < <(find "$PORT_ROOTFS" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' | sort)
    [ ${#parts[@]} -gt 0 ] || die "no partitions in $PORT_ROOTFS"

    local part src img cfg
    for part in "${parts[@]}"; do
        [ -f "$PORT_METADATA/unified_config-$part" ] || die "no metadata for '$part'"
    done

    rm -rf "$OUTPUT" && mkdir -p "$OUTPUT/super"

    for part in "${parts[@]}"; do
        src="$PORT_ROOTFS/$part"
        img="$OUTPUT/super/$part.img"
        cfg="$PORT_METADATA/unified_config-$part"

        info "attrs [$part]"
        apply_attrs "$cfg"

        local unlabeled
        unlabeled="$(getfattr -R -h -n security.selinux --absolute-names "$src" 2>&1 >/dev/null || true)"
        [ -z "$unlabeled" ] || warn "unlabeled files in $part:"$'\n'"$(head -n5 <<< "$unlabeled")"
        [ "$part" != system ] \
            || getfattr -h -n security.selinux "$src/system/bin/init" >/dev/null 2>&1 \
            || die "init has no SELinux label: delete workspace/firmwares/*/rootfs and use a privileged container"

        info "erofs [$part]"
        rm -f "$img"
        mkfs.erofs -z lz4hc,9 -b 4096 -T 1640995200 --mount-point="/$part" "$img" "$src/" \
            || die "mkfs.erofs failed [$part]"
        [ -s "$img" ] || die "no output [$part]"
        info "[$part] done"
    done

    if [ -d "$PORT" ]; then
        find "$PORT" -maxdepth 1 -type f -name '*.img' -exec cp -f -- {} "$OUTPUT/" \;
    fi
    info "repacked into $OUTPUT/super"
}
