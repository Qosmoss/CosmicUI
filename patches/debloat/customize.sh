#!/bin/bash

SYS_DIR="${PORT_ROOTFS}/system/system/"
PROD_DIR="${PORT_ROOTFS}/product/"

remove_targets() {
    local base="$1"
    shift
    for rel in "$@"; do
        if [ -e "$base/$rel" ]; then
            echo "[DEBLOAT] Removing $base/$rel"
            sudo rm -rf "$base/$rel"
        fi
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

echo "[DEBLOAT] Done."
