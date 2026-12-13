#!/bin/bash
# Patches: APK/JAR tooling, smali edits, and Magisk-style modules.
#
# This is the single patching layer. build.sh calls patch_apply, which copies
# the donor into $PORT and then applies each patches/<name>/ directory in the
# order declared by PATCHES.
#
# A patch module can contain:
#   module.prop            id/name/version/author/description
#   disable                skip the module
#   customize.sh           shell hook, sourced with set -e
#   <partition>/...        files copied into the port (system, product, ...)
#   <partition>.prop       props set in that partition's build.prop
#   smali/<rootfs-path>/   *.patch files applied to the decoded APK/JAR
#   unified_config-<part>  explicit metadata lines (override auto defaults)
#
# Partition paths mirror workspace/firmwares/<node>/rootfs/, so a system file
# is <module>/system/system/..., matching the port tree exactly.
#
# Tool versions, URLs, and checksums are in tools/tools.conf. Binaries are
# downloaded into tools/bin/ on first use and re-verified before every run.
# Rebuilt APKs are zip-aligned and signed with the signer's embedded debug key.

source "$(dirname "${BASH_SOURCE[0]}")/../tools/tools.conf"

MODULE_PARTITIONS=(system system_ext product vendor odm
                   vendor_dlkm system_dlkm odm_dlkm)
MODULE_WORK="${MODULE_WORK:-$WORK_DIR/apktool/modules}"

# --------------------------------------------------------------------------
# APK/JAR tooling
# --------------------------------------------------------------------------

# run a java tool quietly, but print its output when it fails
_apk_java() {
    local log
    log="$(mktemp)"
    if ! java "$@" > "$log" 2>&1; then
        cat "$log" >&2
        rm -f "$log"
        return 1
    fi
    rm -f "$log"
}

# apk_fetch <url> <sha256> <destination>
apk_fetch() {
    local url="$1" sha="$2" out="$3"
    if [ -f "$out" ]; then
        printf '%s  %s\n' "$sha" "$out" | sha256sum -c - >/dev/null 2>&1 \
            && return 0
        warn "checksum mismatch: ${out##*/}, downloading again"
        rm -f "$out"
    fi

    mkdir -p "$(dirname "$out")"
    info "downloading ${out##*/}"
    curl -fLsS --retry 4 "$url" -o "$out.part" \
        && printf '%s  %s\n' "$sha" "$out.part" | sha256sum -c - >/dev/null \
        && mv -f "$out.part" "$out" \
        || { rm -f "$out.part"; die "could not download ${out##*/}"; }
}

# apk_decode <apk> <output-dir>
apk_decode() {
    local apk="$1" out="$2"
    [ -f "$apk" ] || die "apk: no such file: $apk"

    apk_fetch "$APKTOOL_URL" "$APKTOOL_SHA256" "$APKTOOL_JAR"
    info "decoding ${apk##*/}"
    rm -rf "$out"
    _apk_java -jar "$APKTOOL_JAR" d -f -o "$out" "$apk" \
        || die "apk: could not decode $apk"
}

# apk_build <decoded-dir> <output-apk>
apk_build() {
    local dir="$1" out="$2" tmp="$2.tmp.apk"
    [ -d "$dir" ] || die "apk: no such directory: $dir"

    apk_fetch "$APKTOOL_URL" "$APKTOOL_SHA256" "$APKTOOL_JAR"
    apk_fetch "$SIGNER_URL" "$SIGNER_SHA256" "$APK_SIGNER_JAR"

    # Drop the original signatures so the signer starts from a clean APK.
    rm -rf "$dir/original/META-INF" "$dir/build" "$dir/dist"
    rm -f "$out" "$tmp"
    mkdir -p "$(dirname "$out")"

    info "building ${out##*/}"
    _apk_java -jar "$APKTOOL_JAR" b -f -o "$tmp" "$dir" \
        || { rm -f "$tmp"; die "apk: could not build $dir"; }

    info "signing ${out##*/}"
    _apk_java -jar "$APK_SIGNER_JAR" -a "$tmp" --allowResign --overwrite \
        || { rm -f "$tmp"; die "apk: could not sign $out"; }

    mv -f "$tmp" "$out"
}

# --------------------------------------------------------------------------
# Smali helpers
# --------------------------------------------------------------------------

# smali_decoded <rootfs-relative-file>; result in $SMALI_DIR
smali_decoded() {
    local rel="$1"
    SMALI_DIR="$MODULE_WORK/$rel"
    [ -d "$SMALI_DIR" ] || apk_decode "$PORT_ROOTFS/$rel" "$SMALI_DIR"
}

# smali_build <rootfs-relative-file> <decoded-dir>
smali_build() {
    local rel="$1" dir="$2"
    local out="$MODULE_WORK/out.${rel##*.}"

    rm -rf "$dir/original/META-INF" "$dir/build" "$dir/dist"
    rm -f "$out"

    info "building ${rel##*/}"
    if [[ "$rel" == *.jar ]]; then
        _apk_java -jar "$APKTOOL_JAR" b -f -o "$out" "$dir" \
            || die "smali: could not build $rel"
    else
        apk_build "$dir" "$out"
    fi

    sudo cp -f "$out" "$PORT_ROOTFS/$rel"
    rm -f "$out"
}

# smali_patch <rootfs-relative-file> <smali-path> <operation> [args]
#
#   remove                              delete the smali file
#   null <method>                       replace a void method body
#   strip <method>                      delete the method
#   return <method> <value>             make the method return a constant
#   replace <method> <value> <new>      replace a line or const-string in the method
#   replaceall <value> <new>            replace in the whole file
smali_patch() {
    local rel="$1" smali="$2" op="$3"
    shift 3

    local root="$PORT_ROOTFS/$rel"
    [ -f "$root" ] || die "smali: no such file: $rel"

    smali_decoded "$rel"
    local path="$SMALI_DIR/$smali"
    [ -f "$path" ] || die "smali: no such file: $rel/$smali"

    local method value replacement before
    before="$(sha1sum "$path")"

    case "$op" in
        remove)
            # Removing a class that is still referenced produces a jar that
            # fails verification at runtime, so refuse unless explicitly
            # allowed.
            local desc refs
            desc="$(sed -n 's/^\.class.* \(L.*;\)$/\1/p' "$path" | head -n1)"
            if [ -z "$desc" ]; then
                desc="L${smali#smali/}"
                desc="${desc%.smali};"
            fi
            refs="$(grep -rlF -- "$desc" "$SMALI_DIR"/smali* 2>/dev/null \
                | grep -vF -- "$path" || true)"
            if [ -n "$refs" ] && [ "${SMALI_ALLOW_UNSAFE:-0}" != 1 ]; then
                warn "smali: $smali is still referenced:"
                printf '  %s\n' "${refs//$SMALI_DIR\//}" >&2
                die "smali: refusing to remove $smali (set SMALI_ALLOW_UNSAFE=1 to force)"
            fi
            rm -f "$path"
            smali_build "$rel" "$SMALI_DIR"
            return 0
            ;;
        replaceall)
            value="$1"; replacement="$2"
            [ -n "$value" ] || die "smali: replaceall needs a value"
            awk -v s="$value" -v r="$replacement" '
                {
                    while ((i = index($0, s)) > 0)
                        $0 = substr($0, 1, i - 1) r substr($0, i + length(s))
                    print
                }
            ' "$path" > "$path.tmp" || die "smali: replaceall failed"
            mv -f "$path.tmp" "$path"
            ;;
        *)
            method="$1"
            [ -n "$method" ] && [[ "$method" == *"("* ]] \
                || die "smali: invalid method: ${method:-<empty>}"
            grep '^\.method' "$path" | grep -qF -- "$method" \
                || die "smali: method not found in $rel/$smali: $method"

            case "$op" in
                null)
                    [[ "${method#*)}" == V ]] || die "smali: null needs a void method"
                    _smali_null "$path" "$method"
                    ;;
                strip)
                    if [ "${SMALI_ALLOW_UNSAFE:-0}" != 1 ]; then
                        local refs
                        # Any remaining invocation of this signature is a
                        # runtime crash once the method is gone. The target
                        # file is included, because self-calls matter too.
                        refs="$(grep -rnF -- "$method" "$SMALI_DIR"/smali* 2>/dev/null \
                            | grep -v '\.method' || true)"
                        if [ -n "$refs" ]; then
                            warn "smali: $method is still referenced:"
                            printf '  %s\n' "${refs//$SMALI_DIR\//}" >&2
                            die "smali: refusing to strip $method (set SMALI_ALLOW_UNSAFE=1 to force)"
                        fi
                    fi
                    _smali_strip "$path" "$method"
                    ;;
                return)
                    value="$2"
                    [ -n "$value" ] || die "smali: return needs a value"
                    _smali_return "$path" "$method" "$value"
                    ;;
                replace)
                    value="$2"; replacement="$3"
                    [ -n "$value" ] || die "smali: replace needs a value"
                    _smali_replace "$path" "$method" "$value" "$replacement"
                    ;;
                *)
                    die "smali: unknown operation: $op"
                    ;;
            esac
            ;;
    esac

    [ "$(sha1sum "$path")" != "$before" ] \
        || die "smali: $op made no change to $rel/$smali"

    smali_build "$rel" "$SMALI_DIR"
}

_smali_null() {
    local path="$1" method="$2"
    awk -v fn="$method" '
        /^\.method/ && index($0, fn) {
            print; print "    .locals 0"; print ""; print "    return-void"
            inside = 1; next
        }
        inside && /^\.end method/ { print; inside = 0; next }
        inside { next }
        { print }
    ' "$path" > "$path.tmp" || return 1
    mv -f "$path.tmp" "$path"
}

_smali_strip() {
    local path="$1" method="$2"
    awk -v fn="$method" '
        /^\.method/ && index($0, fn) { inside = 1; next }
        inside && /^\.end method/ { inside = 0; next }
        inside { next }
        { print }
    ' "$path" > "$path.tmp" || return 1
    mv -f "$path.tmp" "$path"
}

_smali_return() {
    local path="$1" method="$2" value="$3"
    local ret="${method#*)}"
    local loc=".locals 2" val retop

    case "$ret" in
        V)
            die "smali: cannot return a value from a void method"
            ;;
        Ljava/lang/String\;)
            val="const-string v0, \"$value\""
            retop="return-object v0"
            ;;
        Z)
            case "$value" in
                true)  value=0x1 ;;
                false) value=0x0 ;;
            esac
            [ "$value" = 0x0 ] || [ "$value" = 0x1 ] \
                || die "smali: boolean value must be true/false/0x0/0x1"
            val="const/4 v0, $value"
            retop="return v0"
            ;;
        B|S|C|I)
            val="const v0, $value"
            retop="return v0"
            ;;
        J)
            val="const-wide v0, $value"
            retop="return-wide v0"
            ;;
        *)
            [ "$value" = null ] \
                || die "smali: only null is supported for object return type $ret"
            val="const/4 v0, 0x0"
            retop="return-object v0"
            ;;
    esac

    awk -v fn="$method" -v loc="$loc" -v val="$val" -v ret="$retop" '
        /^\.method/ && index($0, fn) {
            print; print "    " loc; print ""; print "    " val; print ""; print "    " ret
            inside = 1; next
        }
        inside && /^\.end method/ { print; inside = 0; next }
        inside { next }
        { print }
    ' "$path" > "$path.tmp" || return 1
    mv -f "$path.tmp" "$path"
}

_smali_replace() {
    local path="$1" method="$2" value="$3" replacement="$4"
    awk -v fn="$method" -v str="$value" -v rep="$replacement" '
        BEGIN { inside = 0; isline = (index(rep, "\n") > 0) }
        /^\.method/ && index($0, fn) { inside = 1 }
        inside {
            if (isline) {
                if (index($0, str)) {
                    gsub(/\\n/, "\n", rep)
                    print rep
                    next
                }
            } else if ($0 ~ /^[[:space:]]*const-string(\/jumbo)?/) {
                sub("\"" str "\"", "\"" rep "\"")
            } else {
                line = $0
                gsub(/^[ \t]+|[ \t]+$/, "", line)
                if (line == str) {
                    match($0, /^[ \t]+/)
                    indent = substr($0, RSTART, RLENGTH)
                    $0 = indent rep
                }
            }
        }
        inside && /^\.end method/ { inside = 0 }
        { print }
    ' "$path" > "$path.tmp" || return 1
    mv -f "$path.tmp" "$path"
}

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
        *) return 1 ;;
    esac

    for f in "${candidates[@]}"; do
        if sudo test -f "$PORT_ROOTFS/$f"; then
            printf '%s\n' "$PORT_ROOTFS/$f"
            return 0
        fi
    done
    return 1
}

# set_prop <partition> <key> <value>; an empty value deletes the prop
set_prop() {
    local part="$1" key="$2" value="$3" file tmp

    file="$(module_build_prop "$part")" \
        || { warn "prop [$part]: no build.prop, skipping $key"; return 0; }

    case "$value" in
        -d|--delete) value="" ;;
    esac

    tmp="$(mktemp)"
    # Match the key even if the line has leading whitespace, and keep every
    # unrelated property untouched.
    sudo awk -v k="$key" '
        { line = $0; sub(/^[ \t]+/, "", line) }
        index(line, k "=") != 1
    ' "$file" > "$tmp"
    [ -z "$value" ] || printf '%s=%s\n' "$key" "$value" >> "$tmp"
    sudo tee "$file" < "$tmp" >/dev/null
    rm -f "$tmp"

    info "prop [$part] $key=${value:-<deleted>}"
}

# default gid for a partition tree (matches AOSP/UN1CA fallbacks)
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
            printf 'u:object_r:system_file:s0'
            ;;
    esac
}

# copy a module partition tree and record metadata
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

        case "$part" in
            system|system_ext|product|vendor|odm|\
            vendor_dlkm|system_dlkm|odm_dlkm) ;;
            *)
                warn "module: unknown prop partition: ${f##*/}"
                continue
                ;;
        esac

        if ! module_build_prop "$part" >/dev/null; then
            warn "prop [$part]: no build.prop, skipping ${f##*/}"
            continue
        fi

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
    done < <(find "$root" -type d \( -name '*.apk' -o -name '*.jar' \) | sort)
}

# module_apply <name> <dir>
module_apply() {
    local name="$1" dir="$2"
    [ -d "$dir" ] || die "patch '$name' not found"

    if [ -f "$dir/disable" ]; then
        info "patch: $name (disabled)"
        return 0
    fi

    local label="$name" author="" part cfg skip=0
    if [ -f "$dir/module.prop" ]; then
        label="$(sed -n 's/^name=//p' "$dir/module.prop" | head -n1)"
        author="$(sed -n 's/^author=//p' "$dir/module.prop" | head -n1)"
        [ -n "$label" ] || label="$name"
    fi
    info "patch: $name ($label${author:+, $author})"

    grep -qx 'SKIPUNZIP=1' "$dir/customize.sh" 2>/dev/null && skip=1
    if [ "$skip" -eq 0 ]; then
        for part in "${MODULE_PARTITIONS[@]}"; do
            module_copy_tree "$part" "$dir"
        done
    fi

    for cfg in "$dir"/unified_config-*; do
        [ -f "$cfg" ] || continue
        merge_metadata "$PORT_METADATA/${cfg##*/}" "$cfg"
    done

    module_apply_props "$dir"

    if [ -f "$dir/customize.sh" ]; then
        ( set -e; source "$dir/customize.sh" ) || return 1
    fi

    module_apply_smali "$dir"
}

# patch_validate: check the declared module layout without touching the port
patch_validate() {
    local rc=0 name dir f part target rel seen=" "
    local -a targets

    [ ${#PATCHES[@]} -gt 0 ] || { info "patches: none declared"; return 0; }

    for name in "${PATCHES[@]}"; do
        case "$name" in
            /*|*..*)
                warn "patch '$name': invalid path"
                rc=1
                continue
                ;;
        esac
        if [[ "$seen" == *" $name "* ]]; then
            warn "patch '$name': listed more than once"
            rc=1
        fi
        seen+="$name "

        dir="$ROOT_DIR/patches/$name"
        if [ ! -d "$dir" ]; then
            warn "patch '$name': directory not found"
            rc=1
            continue
        fi

        if [ ! -f "$dir/module.prop" ]; then
            warn "patch '$name': missing module.prop"
            rc=1
        else
            grep -q '^id=' "$dir/module.prop" \
                || { warn "patch '$name': module.prop has no id"; rc=1; }
            grep -q '^name=' "$dir/module.prop" \
                || { warn "patch '$name': module.prop has no name"; rc=1; }
        fi

        if [ -f "$dir/customize.sh" ] && ! bash -n "$dir/customize.sh"; then
            warn "patch '$name': customize.sh syntax error"
            rc=1
        fi

        for f in "$dir"/*.prop; do
            [ -f "$f" ] || continue
            part="${f##*/}"; part="${part%.prop}"
            [ "$part" = module ] && continue
            case "$part" in
                system|system_ext|product|vendor|odm|\
                vendor_dlkm|system_dlkm|odm_dlkm) ;;
                *) warn "patch '$name': unknown prop partition ${f##*/}"; rc=1 ;;
            esac
            if ! awk '/^[[:space:]]*(#|$)/ { next } !/=/ { exit 1 }' "$f"; then
                warn "patch '$name': malformed line in ${f##*/}"
                rc=1
            fi
        done

        for f in "$dir"/unified_config-*; do
            [ -f "$f" ] || continue
            if ! awk -F'|' '/^[[:space:]]*(#|$)/ { next }
                NF != 6 || $1 !~ /^\// { exit 1 }' "$f"; then
                warn "patch '$name': bad metadata line in ${f##*/}"
                rc=1
            fi
        done

        if [ -d "$dir/smali" ]; then
            mapfile -t targets < <(find "$dir/smali" -type d \
                \( -name '*.apk' -o -name '*.jar' \) -print)
            for target in "${targets[@]}"; do
                rel="${target#"$dir/smali/"}"
                if ! compgen -G "$target/*.patch" >/dev/null; then
                    warn "patch '$name': no .patch files under smali/$rel"
                    rc=1
                fi
            done
            while IFS= read -r f; do
                warn "patch '$name': stray file smali/${f#"$dir/smali/"}"
                rc=1
            done < <(find "$dir/smali" -maxdepth 1 -type f -print)
        fi
    done

    [ "$rc" -eq 0 ] || die "patch validation failed"
    info "patches: ${#PATCHES[@]} module(s) ok"
}

# --------------------------------------------------------------------------
# Entry point
# --------------------------------------------------------------------------

# copy the donor into $PORT, then apply each declared patch in order
patch_apply() {
    case "$PORT" in "$WORK_DIR"/port) ;; *) die "unexpected PORT: $PORT" ;; esac

    patch_validate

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

    rm -rf "$MODULE_WORK"

    [ ${#PATCHES[@]} -gt 0 ] || { info "no patches to apply"; return 0; }

    local patch
    for patch in "${PATCHES[@]}"; do
        module_apply "$patch" "$ROOT_DIR/patches/$patch" \
            || die "patch '$patch' failed"
    done

    rm -rf "$MODULE_WORK"
    info "all patches applied"
}
