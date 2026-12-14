#!/bin/bash
# Patch stage: copy the donor into $PORT, then apply each declared patch.
#
# A patch is a directory in patches/<name>/:
#   patch.prop             id/name/version/author/description (for the log)
#   disable                present => skip the patch
#   customize.sh           shell hook, sourced with set -e
#   <partition>/...        files merged when that partition exists in the port
#   <partition>.prop       key=value edits to that partition's build.prop
#   smali/<rootfs path>/   *.patch diffs for a decoded APK/JAR
#   unified_config-<part>  explicit metadata (overrides generated defaults)

# --------------------------------------------------------------------------
# Patch helpers
# --------------------------------------------------------------------------

# build_prop_path <partition>; print the first build.prop found in the port
build_prop_path() {
    local part="$1" prefix sub path
    for prefix in "$part" "system/$part" "system/system/$part"; do
        for sub in "" "/etc"; do
            path="$PORT_ROOTFS/$prefix$sub/build.prop"
            if sudo test -f "$path"; then
                printf '%s\n' "$path"
                return 0
            fi
        done
    done
    return 1
}

# set_prop <partition> <key> <value>; value -d/--delete removes the prop
set_prop() {
    local part="$1" key="$2" value="$3" file tmp
    local delete=0

    file="$(build_prop_path "$part")" \
        || { warn "prop [$part]: no build.prop, skipping $key"; return 0; }

    case "$value" in
        -d|--delete) delete=1 ;;
    esac

    tmp="$(mktemp)"
    sudo awk -v k="$key" '
        { line = $0; sub(/^[ \t]+/, "", line) }
        index(line, k "=") != 1
    ' "$file" > "$tmp"
    if [ "$delete" -eq 0 ]; then
        printf '%s=%s\n' "$key" "$value" >> "$tmp"
        info "prop [$part] $key=$value"
    else
        info "prop [$part] $key=<deleted>"
    fi
    sudo tee "$file" < "$tmp" >/dev/null
    rm -f "$tmp"
}

# copy <partition>/ into the port and record metadata
copy_partition_tree() {
    local part="$1" dir="$2"
    local src="$dir/$part" dst="$PORT_ROOTFS/$part"
    local cfg="$PORT_METADATA/unified_config-$part"
    [ -d "$src" ] || return 0

    info "copy [$part]"
    sudo mkdir -p "$dst"
    sudo cp -a "$src/." "$dst/"

    # Reuse existing owner/label/caps for files the patch replaces. New paths
    # default to root:root with no label; list them in unified_config-<part>
    # when the device needs something else.
    [ -f "$cfg" ] || : > "$cfg"
    local -A have=()
    local p uid gid mode ctx caps
    while IFS='|' read -r p uid gid mode ctx caps; do
        [ -n "$p" ] && have["$p"]="$uid|$gid|$ctx|$caps"
    done < "$cfg"

    local rel type key tmp
    tmp="$(mktemp)"
    while IFS='|' read -r rel mode type; do
        [ -n "$rel" ] || continue
        [ "$type" = d ] && mode=755
        key="/$part/$rel"

        if [ -n "${have[$key]+x}" ]; then
            IFS='|' read -r uid gid ctx caps <<< "${have[$key]}"
        else
            uid=0; gid=0; ctx=""; caps="0x0"
        fi

        sudo chown -h "$uid:$gid" "$dst/$rel"
        [ "$type" = d ] && sudo chmod 755 "$dst/$rel"
        printf '%s|%s|%s|%s|%s|%s\n' "$key" "$uid" "$gid" "$mode" "$ctx" "$caps"
    done < <(find "$src" -mindepth 1 -printf '%P|%m|%y\n') > "$tmp"
    merge_metadata "$cfg" "$tmp"
    rm -f "$tmp"
}

patch_apply_props() {
    local dir="$1" f part line key value

    for f in "$dir"/*.prop; do
        [ -f "$f" ] || continue
        part="${f##*/}"; part="${part%.prop}"
        [ "$part" = patch ] && continue

        while IFS= read -r line || [ -n "$line" ]; do
            case "$line" in ''|'#'*) continue ;; esac
            key="${line%%=*}"
            value="${line#*=}"
            if [ "$key" = "$line" ]; then
                warn "patch: malformed prop line in ${f##*/}: $line"
                continue
            fi
            set_prop "$part" "$key" "$value"
        done < "$f"
    done
}

patch_apply_smali() {
    local dir="$1" root="$dir/smali" target rel patch
    local -a patches
    [ -d "$root" ] || return 0
    command -v git >/dev/null || die "smali: git is required for .patch files"

    while IFS= read -r target; do
        rel="${target#"$root"/}"
        mapfile -t patches < <(find "$target" -type f -name '*.patch' | sort)
        [ ${#patches[@]} -gt 0 ] || continue
        [ -f "$PORT_ROOTFS/$rel" ] || die "smali: $rel not found in the port"

        smali_decoded "$rel"
        for patch in "${patches[@]}"; do
            info "smali: ${rel##*/} <- ${patch##*/}"
            git apply --directory="$SMALI_DIR" --unsafe-paths "$patch" \
                || die "smali: could not apply ${patch##*/} to $rel"
        done
        smali_build "$rel" "$SMALI_DIR"
        rm -rf "$SMALI_DIR"
    done < <(find "$root" -type d \( -name '*.apk' -o -name '*.jar' \) | sort)
}

# --------------------------------------------------------------------------
# Entry point
# --------------------------------------------------------------------------

# apply_patch <name> <dir>; apply one patch
apply_patch() {
    local name="$1" dir="$2"
    [ -d "$dir" ] || die "patch '$name' not found"

    if [ -f "$dir/disable" ]; then
        info "patch: $name (disabled)"
        return 0
    fi

    local label="$name" part cfg PATCH_DIR
    if [ -f "$dir/patch.prop" ]; then
        label="$(sed -n 's/^name=//p' "$dir/patch.prop" | head -n1)"
        [ -n "$label" ] || label="$name"
    fi
    info "patch: $name ($label)"

    # Discover partitions from the port for every patch, so a partition
    # created by an earlier patch is picked up by later patches.
    local port_part
    for port_part in "$PORT_ROOTFS"/*/; do
        [ -d "$port_part" ] || continue
        part="${port_part%/}"; part="${part##*/}"
        [ "$part" = smali ] && continue
        [ -d "$dir/$part" ] || continue
        copy_partition_tree "$part" "$dir"
    done

    for cfg in "$dir"/unified_config-*; do
        [ -f "$cfg" ] || continue
        merge_metadata "$PORT_METADATA/${cfg##*/}" "$cfg"
    done

    patch_apply_props "$dir"

    if [ -f "$dir/customize.sh" ]; then
        PATCH_DIR="$dir"
        ( set -e; source "$dir/customize.sh" ) || return 1
    fi

    patch_apply_smali "$dir"
}

# copy the donor into $PORT, then apply each declared patch in order
apply_patches() {
    case "$PORT" in "$WORK_DIR"/port) ;; *) die "unexpected PORT: $PORT" ;; esac

    info "wiping $PORT"
    sudo rm -rf "$PORT" && mkdir -p "$PORT_ROOTFS" "$PORT_METADATA"

    info "copying donor"
    sudo cp -a "$SOURCE_ROOTFS"/. "$PORT_ROOTFS/"
    sudo cp -a "$SOURCE_METADATA"/. "$PORT_METADATA/"

    # Loose images (boot, dtbo, init_boot, vendor_boot, vbmeta, ...) always
    # come from the target. The donor's kernel/DT cannot boot this device and
    # its reserved-memory layout (including secure_camera) does not match the
    # target TEE, so copying them here silently ships an unbootable or broken
    # boot chain.
    if [ -d "$TARGET_UNPACKED" ]; then
        find "$TARGET_UNPACKED" -maxdepth 1 -type f -name '*.img' \
            ! -name 'super.img' ! -name 'super.img.raw' \
            ! -name 'super_empty.img' ! -name 'userdata.img' \
            -exec cp -f -- {} "$PORT/" \;
    fi

    [ ${#PATCHES[@]} -gt 0 ] || { info "no patches to apply"; return 0; }

    local patch
    for patch in "${PATCHES[@]}"; do
        apply_patch "$patch" "$ROOT_DIR/patches/$patch" \
            || die "patch '$patch' failed"
    done

    rm -rf "$WORK_DIR/apktool"
    info "all patches applied"
}
