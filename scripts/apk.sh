#!/bin/bash
# APK/JAR tooling for patches.
#
# apktool decodes a compiled APK/JAR into smali/resources and rebuilds it.
# Uber APK Signer aligns and signs rebuilt APKs. Both are downloaded into
# tools/ on first use. To bump a version, change the URL below and delete the
# old jar.
#
# Patch scripts call:
#   apk_decode <apk> <out-dir>
#   apk_build  <out-dir> <out-apk>
#   smali_patch <rootfs-file> <smali-file> <op> [args]

APKTOOL_URL="https://github.com/iBotPeaches/Apktool/releases/download/v2.11.1/apktool_2.11.1.jar"
SIGNER_URL="https://github.com/patrickfav/uber-apk-signer/releases/download/v1.3.0/uber-apk-signer-1.3.0.jar"
APKTOOL_JAR="$ROOT_DIR/tools/apktool.jar"
APK_SIGNER_JAR="$ROOT_DIR/tools/uber-apk-signer.jar"
SMALI_ROOT="$WORK_DIR/apktool/smali"

# _apk_download <url> <destination>
_apk_download() {
    local url="$1" out="$2"
    [ -f "$out" ] && return 0

    mkdir -p "$(dirname "$out")"
    info "downloading ${out##*/}"
    curl -fLsS --retry 4 "$url" -o "$out.part" \
        && mv -f "$out.part" "$out" \
        || { rm -f "$out.part"; die "could not download ${out##*/}"; }
}

# run a java tool quietly, but show its output when it fails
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

# apk_decode <apk> <output-dir>
apk_decode() {
    local apk="$1" out="$2"
    [ -f "$apk" ] || die "apk: no such file: $apk"

    _apk_download "$APKTOOL_URL" "$APKTOOL_JAR"
    info "decoding ${apk##*/}"
    rm -rf "$out"
    _apk_java -jar "$APKTOOL_JAR" d -f -o "$out" "$apk" \
        || die "apk: could not decode $apk"
}

# apk_build <decoded-dir> <output-apk>
apk_build() {
    local dir="$1" out="$2" tmp="$2.tmp.apk"
    [ -d "$dir" ] || die "apk: no such directory: $dir"

    _apk_download "$APKTOOL_URL" "$APKTOOL_JAR"
    _apk_download "$SIGNER_URL" "$APK_SIGNER_JAR"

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

# smali_decoded <rootfs-relative-file>; result in $SMALI_DIR
smali_decoded() {
    SMALI_DIR="$SMALI_ROOT/$1"
    [ -d "$SMALI_DIR" ] || apk_decode "$PORT_ROOTFS/$1" "$SMALI_DIR"
}

# smali_build <rootfs-relative-file> <decoded-dir>
smali_build() {
    local rel="$1" dir="$2" out
    out="$WORK_DIR/apktool/out.${rel##*.}"

    mkdir -p "$WORK_DIR/apktool"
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
#
# The method is the text after `.method` up to the return type, e.g.
# `isAllowed()Z`. Check that nothing still calls a method before removing it.
smali_patch() {
    local rel="$1" smali="$2" op="$3"
    shift 3

    [ -f "$PORT_ROOTFS/$rel" ] || die "smali: no such file: $rel"
    smali_decoded "$rel"
    local path="$SMALI_DIR/$smali"
    [ -f "$path" ] || die "smali: no such file: $rel/$smali"

    if [ "$op" = remove ]; then
        rm -f "$path"
        smali_build "$rel" "$SMALI_DIR"
        return 0
    fi

    local before="$path.before"
    cp -f "$path" "$before"

    local method value replacement
    case "$op" in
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
        null|strip|return|replace)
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
            esac
            ;;
        *)
            die "smali: unknown operation: $op"
            ;;
    esac

    if cmp -s "$path" "$before"; then
        rm -f "$before"
        die "smali: $op made no change to $rel/$smali"
    fi
    rm -f "$before"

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
