#!/bin/bash
# firmware prep: download the zip, unpack it, split super, extract partitions.

download_fw() {
    info "getting $NODE_DIR ($MODEL, CSC $REGION)"
    mkdir -p "$NODE_DIR/downloads"
    [ -f "$FIRMWARE" ] && { info "have $FIRMWARE"; return 0; }

    local ver="$VERSION"
    if [ -z "$ver" ]; then
        info "no pin, checking latest"
        ver="$(samloader check-update -m "$MODEL" -r "$REGION" | tail -n1 | tr -d '\r')"
        [ -n "$ver" ] || die "could not resolve version for $MODEL/$REGION"
    fi

    info "downloading $ver"
    samloader download -m "$MODEL" -r "$REGION" -v "$ver" -o "$FIRMWARE" \
        || die "download failed ($MODEL/$REGION, $ver)"
    [ -s "$FIRMWARE" ] || { rm -f "$FIRMWARE"; die "$FIRMWARE missing or empty"; }
    unzip -tq "$FIRMWARE" >/dev/null || { rm -f "$FIRMWARE"; die "invalid downloaded ZIP"; }
    printf '%s\n' "$ver" > "$NODE_DIR/firmware-version.txt"
}

unpack_fw() {
    if find "$EXTRACTED" -maxdepth 1 -type f -name '*.img' -print -quit 2>/dev/null | grep -q .; then
        info "have $EXTRACTED"
        return 0
    fi

    if [ -z "$(ls -A "$UNPACKED" 2>/dev/null)" ]; then
        [ -f "$FIRMWARE" ] || die "no firmware at $FIRMWARE"
        mkdir -p "$UNPACKED"

        local ap
        ap="$(unzip -Z1 "$FIRMWARE" 2>/dev/null | grep -E '(^|/)AP_.*\.(tar|tar\.md5|zip)$' | head -n 1)"
        if [ -n "$ap" ]; then
            info "extracting $ap"
            case "$ap" in
                *.zip)
                    unzip -j -q "$FIRMWARE" "$ap" -d "$UNPACKED" || die "extract zip failed"
                    local inner_zip="$UNPACKED/${ap##*/}"
                    unzip -j -q "$inner_zip" '*' -d "$UNPACKED" || die "unpack inner zip failed"
                    rm -f "$inner_zip"
                    ;;
                *)
                    unzip -p "$FIRMWARE" "$ap" | tar -xf - -C "$UNPACKED" || die "extract AP tar failed"
                    ;;
            esac
        else
            info "no AP pkg, unpacking zip directly"
            unzip -j -q "$FIRMWARE" '*' -d "$UNPACKED" || die "unpack failed"
        fi

        # Unpack any nested AP tar/zip left at top level of UNPACKED
        local nested
        for nested in "$UNPACKED"/AP_*.tar "$UNPACKED"/AP_*.tar.md5; do
            [ -f "$nested" ] || continue
            info "extracting ${nested##*/}"
            tar -xf "$nested" -C "$UNPACKED" || die "nested tar failed: $nested"
            rm -f "$nested"
        done

        # Decompress any .lz4 files (including super.img.lz4)
        local f
        for f in "$UNPACKED"/*.lz4; do
            [ -e "$f" ] || break
            info "decompressing ${f##*/}"
            lz4 -d -f --rm "$f" "${f%.lz4}" >/dev/null || die "lz4 failed: $f"
        done

        [ -n "$(ls -A "$UNPACKED" 2>/dev/null)" ] || die "unpack produced nothing"
        info "unpacked to $UNPACKED"
    fi

    [ -f "$UNPACKED/super.img" ] || die "no super.img in $UNPACKED"
    if [ "${COSMICUI_CI_LOW_DISK:-0}" = 1 ]; then rm -f -- "$FIRMWARE"; fi
    mkdir -p "$EXTRACTED"

    local raw="$UNPACKED/super.img.raw"
    local cleanup_raw=0
    if file -b "$UNPACKED/super.img" 2>/dev/null | grep -qi "sparse"; then
        info "super.img (sparse) -> raw"
        simg2img "$UNPACKED/super.img" "$raw" && [ -s "$raw" ] || { rm -f "$raw"; die "simg2img failed"; }
        cleanup_raw=1
    else
        info "super.img already raw, skipping simg2img"
        raw="$UNPACKED/super.img"
    fi

    info "lpunpacking..."
    lpunpack "$raw" "$EXTRACTED" || { [ "$cleanup_raw" -eq 1 ] && rm -f "$raw"; die "lpunpack failed"; }
    [ "$cleanup_raw" -eq 1 ] && rm -f "$raw"
    if [ "${COSMICUI_CI_LOW_DISK:-0}" = 1 ]; then rm -f -- "$UNPACKED/super.img"; fi

    local img
    rm -f "$EXTRACTED"/*_b.img
    for img in "$EXTRACTED"/*_a.img; do
        [ -f "$img" ] && mv -- "$img" "${img%_a.img}.img"
    done
    info "extracted partitions to $EXTRACTED"
}

# extract every raw partition image into $ROOTFS
unpack_img() {
    if [ -n "$(ls -A "$ROOTFS" 2>/dev/null)" ]; then
        info "have $ROOTFS"
        return 0
    fi

    unpack_fw
    local -a imgs
    mapfile -t imgs < <(find "$EXTRACTED" -maxdepth 1 -type f -name '*.img' | sort)
    [ ${#imgs[@]} -gt 0 ] || die "no .img in $EXTRACTED"

    mkdir -p "$ROOTFS" "$METADATA"

    local img name out cfg fails=0
    for img in "${imgs[@]}"; do
        name="${img##*/}"; name="${name%.img}"
        if [ ! -s "$img" ]; then info "skipping empty partition $name"; continue; fi
        out="$ROOTFS/$name"
        case "$out" in "$ROOTFS"/*) ;; *) die "unexpected path: $out" ;; esac
        cfg="$METADATA/unified_config-$name"
        : > "$cfg"

        info "unpacking $name..."
        sudo rm -rf "$out" && mkdir -p "$out"
        if ! sudo fsck.erofs --extract="$out" --xattrs --force --overwrite --preserve "$img" >/dev/null \
            || [ -z "$(ls -A "$out" 2>/dev/null)" ]; then
            warn "failed or empty: $name"
            sudo rm -rf "$out"
            fails=$((fails + 1))
            continue
        fi

        record_attrs "$out" "$cfg"
        if [ "${COSMICUI_CI_LOW_DISK:-0}" = 1 ]; then rm -f -- "$img"; fi
        info "$name done"
    done

    [ "$fails" -eq 0 ] || die "$fails partition(s) failed"
}

prepare_firmware() {
    download_fw
    unpack_fw
    unpack_img
    if [ "${COSMICUI_CI_LOW_DISK:-0}" = 1 ]; then
        rm -f -- "$FIRMWARE" "$UNPACKED/super.img" "$UNPACKED/super.img.raw"
        df -h "$WORK_DIR"
    fi
}
