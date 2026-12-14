#!/bin/bash
# Patch stage: copy the donor into $PORT, then apply each declared module.
#
# A module is a Magisk-style directory in patches/<name>/:
#   module.prop            id/name/version/author/description (for the log)
#   disable                present => skip the module
#   customize.sh           shell hook, sourced with set -e
#   <partition>/...        files merged when that partition exists in the port
#   <partition>.prop       key=value edits to that partition's build.prop
#   smali/<rootfs path>/   *.patch diffs for a decoded APK/JAR
#   unified_config-<part>  explicit metadata (overrides generated defaults)

# --------------------------------------------------------------------------
# Module helpers
# --------------------------------------------------------------------------

module_build_prop() {
    local part="$1" f
    local -a candidates

    case "$part" in
        system)      candidates=(system/system/build.prop system/build.prop) ;;
        system_ext)  candidates=(system_ext/etc/build.prop system_ext/build.prop
                                 system/system/system_ext/etc/build.prop) ;;
        product)     candidates=(product/etc/build.prop product/build.prop) ;;
        vendor)      candidates=(vendor/build.prop vendor/etc/build.prop) ;;
        odm)         candidates=(odm/etc/build.prop odm/build.prop) ;;
        vendor_dlkm) candidates=(vendor_dlkm/etc/build.prop vendor_dlkm/build.prop) ;;
        system_dlkm) candidates=(system_dlkm/etc/build.prop system_dlkm/build.prop) ;;
        odm_dlkm)    candidates=(odm_dlkm/etc/build.prop odm_dlkm/build.prop) ;;
        *)           candidates=("$part/build.prop" "$part/etc/build.prop") ;;
    esac

    for f in "${candidates[@]}"; do
        if sudo test -f "$PORT_ROOTFS/$f"; then
            printf '%s\n' "$PORT_ROOTFS/$f"
            return 0
        fi
    done
    return 1
}

# set_prop <partition> <key> <value>; value -d/--delete removes the prop
set_prop() {
    local part="$1" key="$2" value="$3" file tmp
    local delete=0

    file="$(module_build_prop "$part")" \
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

# default gid for a partition tree
module_gid() {
    case "$1" in
        vendor) printf '2000' ;;
        *)      printf '0' ;;
    esac
}

# default SELinux label for a path copied from a module tree
module_ctx() {
    local part="$1" rel="$2" top="${2%%/*}"

    case "$part" in
        system|system_ext|product)
            printf 'u:object_r:system_file:s0'
            ;;
        system_dlkm)
            printf 'u:object_r:system_dlkm_file:s0'
            ;;
        vendor|odm|vendor_dlkm)
            case "$top" in
                etc)      printf 'u:object_r:vendor_configs_file:s0' ;;
                firmware) printf 'u:object_r:vendor_fw_file:s0' ;;
                overlay)  printf 'u:object_r:vendor_overlay_file:s0' ;;
                apex)     printf 'u:object_r:vendor_apex_file:s0' ;;
                app)      printf 'u:object_r:vendor_app_file:s0' ;;
                *)        printf 'u:object_r:vendor_file:s0' ;;
            esac
            ;;
        *)
            # Unknown partition: use a common label; override it with the
            # module's unified_config-<partition> when the device differs.
            printf 'u:object_r:system_file:s0'
            ;;
    esac
}

# copy <partition>/ into the port and record metadata
module_copy_tree() {
    local part="$1" dir="$2"
    local src="$dir/$part" dst="$PORT_ROOTFS/$part"
    local cfg="$PORT_METADATA/unified_config-$part"
    [ -d "$src" ] || return 0

    info "copy [$part]"
    sudo mkdir -p "$dst"
    sudo cp -a "$src/." "$dst/"

    # Reuse the existing owner/label for files the module replaces, and apply
    # defaults only to paths that are not already in the partition config.
    [ -f "$cfg" ] || : > "$cfg"
    local -A have=()
    local p uid gid mode ctx caps
    while IFS='|' read -r p uid gid mode ctx caps; do
        [ -n "$p" ] && have["$p"]="$uid|$gid|$ctx|$caps"
    done < "$cfg"

    local rel type key default_gid tmp
    default_gid="$(module_gid "$part")"
    tmp="$(mktemp)"
    while IFS='|' read -r rel mode type; do
        [ -n "$rel" ] || continue
        [ "$type" = d ] && mode=755
        key="/$part/$rel"

        if [ -n "${have[$key]+x}" ]; then
            IFS='|' read -r uid gid ctx caps <<< "${have[$key]}"
        else
            uid=0; gid="$default_gid"; caps="0x0"
            ctx="$(module_ctx "$part" "$rel")"
        fi

        sudo chown -h "$uid:$gid" "$dst/$rel"
        [ "$type" = d ] && sudo chmod 755 "$dst/$rel"
        printf '%s|%s|%s|%s|%s|%s\n' "$key" "$uid" "$gid" "$mode" "$ctx" "$caps"
    done < <(find "$src" -mindepth 1 -printf '%P|%m|%y\n') > "$tmp"
    merge_metadata "$cfg" "$tmp"
    rm -f "$tmp"
}

module_apply_props() {
    local dir="$1" f part line key value

    for f in "$dir"/*.prop; do
        [ -f "$f" ] || continue
        part="${f##*/}"; part="${part%.prop}"
        [ "$part" = module ] && continue

        while IFS= read -r line || [ -n "$line" ]; do
            case "$line" in ''|'#'*) continue ;; esac
            key="${line%%=*}"
            value="${line#*=}"
            if [ "$key" = "$line" ]; then
                warn "module: malformed prop line in ${f##*/}: $line"
                continue
            fi
            set_prop "$part" "$key" "$value"
        done < "$f"
    done
}

module_apply_smali() {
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
# Helpers available to customize.sh
# --------------------------------------------------------------------------

TARGET_XML_PATH="${TARGET_XML_PATH:-/system/system/etc/floating_feature.xml}"

# floating_feature.xml is only present after the donor is copied, so resolve
# it when called instead of at source time.
_ff_file() {
    local file="$PORT_ROOTFS$TARGET_XML_PATH"
    [ -f "$file" ] || { warn "floating-features: $file not found"; return 1; }
    printf '%s\n' "$file"
}

_ff_esc() {
    printf '%s' "$1" | sed -e 's/[&\\|]/\\&/g'
}

# ff_set <tag> <value>
ff_set() {
    local file tag="$1" val
    file="$(_ff_file)" || return 0
    val="$(_ff_esc "$2")"
    sudo sed -i -E "s|(<${tag}>)[^<]*(</${tag}>)|\1${val}\2|g" "$file"
    info "ff: set $tag"
}

# ff_del <tag>
ff_del() {
    local file tag="$1"
    file="$(_ff_file)" || return 0
    sudo sed -i -E "/<${tag}>/d" "$file"
    info "ff: del $tag"
}

# --------------------------------------------------------------------------
# Entry point
# --------------------------------------------------------------------------

# module_apply <name> <dir>
module_apply() {
    local name="$1" dir="$2"
    [ -d "$dir" ] || die "patch '$name' not found"

    if [ -f "$dir/disable" ]; then
        info "patch: $name (disabled)"
        return 0
    fi

    local label="$name" part cfg PATCH_DIR
    if [ -f "$dir/module.prop" ]; then
        label="$(sed -n 's/^name=//p' "$dir/module.prop" | head -n1)"
        [ -n "$label" ] || label="$name"
    fi
    info "patch: $name ($label)"

    # Discover partitions from the port for every module, so a partition
    # created by an earlier patch is picked up by later patches.
    local port_part
    for port_part in "$PORT_ROOTFS"/*/; do
        [ -d "$port_part" ] || continue
        part="${port_part%/}"; part="${part##*/}"
        [ "$part" = smali ] && continue
        [ -d "$dir/$part" ] || continue
        module_copy_tree "$part" "$dir"
    done

    for cfg in "$dir"/unified_config-*; do
        [ -f "$cfg" ] || continue
        merge_metadata "$PORT_METADATA/${cfg##*/}" "$cfg"
    done

    module_apply_props "$dir"

    if [ -f "$dir/customize.sh" ]; then
        PATCH_DIR="$dir"
        ( set -e; source "$dir/customize.sh" ) || return 1
    fi

    module_apply_smali "$dir"
}

# copy the donor into $PORT, then apply each declared patch in order
patch_apply() {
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
        module_apply "$patch" "$ROOT_DIR/patches/$patch" \
            || die "patch '$patch' failed"
    done

    rm -rf "$WORK_DIR/apktool"
    info "all patches applied"
}
