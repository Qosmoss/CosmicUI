#!/bin/bash
# floating_feature.xml helpers for patches.
#
# The file is only present after the donor has been copied into the port, so
# these helpers resolve it when they are called instead of at source time.

TARGET_XML_PATH="${TARGET_XML_PATH:-/system/system/etc/floating_feature.xml}"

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
