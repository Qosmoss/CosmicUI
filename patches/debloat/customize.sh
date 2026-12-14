#!/bin/bash
# Remove bundled bloatware.

SYS_DIR="${PORT_ROOTFS}/system/system/"
PROD_DIR="${PORT_ROOTFS}/product/"

remove_targets() {
    local base="$1"
    shift
    for rel in "$@"; do
        [ -e "$base/$rel" ] || continue
        info "debloat: removing ${base#"$PORT_ROOTFS"}/$rel"
        sudo rm -rf "$base/$rel"
    done
}

SYSTEM_BLOAT=(
    etc/permissions/privapp-permissions-com.wssyncmldm.xml
    priv-app/FotaAgent
)

PRODUCT_BLOAT=(
    app/Chrome
    app/TrichromeLibrary
)

remove_targets "$SYS_DIR" "${SYSTEM_BLOAT[@]}"
remove_targets "$PROD_DIR" "${PRODUCT_BLOAT[@]}"
