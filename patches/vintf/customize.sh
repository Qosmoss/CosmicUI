#!/bin/bash
# Replace the donor VINTF device matrix/manifest with the target's stock one
# and sync the metadata so labels survive the repack.

VINTF_DIR="/system/system/etc/vintf"
PORT_VINTF_TARGET="$PORT_ROOTFS$VINTF_DIR"
STOCK_VINTF_SOURCE="$TARGET_ROOTFS$VINTF_DIR"

sudo mkdir -p "$PORT_VINTF_TARGET"

if [ -f "$STOCK_VINTF_SOURCE/compatibility_matrix.device.xml" ]; then
    info "vintf: swapping in target compatibility matrix"
    sudo cp -a "$STOCK_VINTF_SOURCE/compatibility_matrix.device.xml" "$PORT_VINTF_TARGET/compatibility_matrix.device.xml"
else
    warn "vintf: compatibility_matrix.device.xml not found in $STOCK_VINTF_SOURCE"
fi

if [ -f "$STOCK_VINTF_SOURCE/manifest.xml" ]; then
    info "vintf: swapping in target device manifest"
    sudo cp -a "$STOCK_VINTF_SOURCE/manifest.xml" "$PORT_VINTF_TARGET/manifest.xml"
else
    warn "vintf: manifest.xml not found in $STOCK_VINTF_SOURCE"
fi

PORT_CFG="$PORT_METADATA/unified_config-system"
STOCK_CFG="$TARGET_METADATA/unified_config-system"

if [ -f "$STOCK_CFG" ] && [ -f "$PORT_CFG" ]; then
    TMP_PATCH_CFG="$(mktemp)"
    grep -E "^${VINTF_DIR}(/|\\||$)" "$STOCK_CFG" > "$TMP_PATCH_CFG" || true

    if [ -s "$TMP_PATCH_CFG" ]; then
        # Target entries override donor entries on duplicate paths.
        merge_metadata "$PORT_CFG" "$TMP_PATCH_CFG"
        info "vintf: synced target metadata"
    else
        warn "vintf: no VINTF entries in target metadata ($STOCK_CFG)"
    fi
    rm -f "$TMP_PATCH_CFG"
fi
