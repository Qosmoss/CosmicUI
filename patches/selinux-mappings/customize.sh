#!/bin/bash
# Replace the donor's SELinux policy-mapping directory with the target's
# stock one, and sync the metadata so the repack step applies the right
# labels.
#
# This must target the *system_ext* mapping, not the platform one. The port
# keeps the target's vendor (a55, plat_sepolicy_vers=34.0) but the donor's
# system policy (s23fe). The donor's system_ext 34.0 mapping references
# Samsung types (kumihosync/mosey) that only exist in the donor's vendor
# policy, so secilc cannot resolve them with the target vendor and init
# aborts before userspace. Using the target's system_ext mapping restores
# the mapping set that booted before the 69bab24 rewrite.

MAPPING_FS="/system/system/system_ext/etc/selinux/mapping"   # on-disk == cfg path

STOCK_MAPPING="$TARGET_ROOTFS$MAPPING_FS"
PORT_MAPPING="$PORT_ROOTFS$MAPPING_FS"
STOCK_CFG="$TARGET_METADATA/unified_config-system"
PORT_CFG="$PORT_METADATA/unified_config-system"

if [ ! -d "$STOCK_MAPPING" ]; then
    warn "selinux-mappings: target mapping directory not found ($STOCK_MAPPING) — skipping"
    return 0
fi

if [ -d "$PORT_MAPPING" ]; then
    info "selinux-mappings: removing donor mapping files"
    sudo rm -rf "$PORT_MAPPING"
fi
info "selinux-mappings: copying target mapping files"
sudo mkdir -p "$(dirname "$PORT_MAPPING")"
sudo cp -a "$STOCK_MAPPING" "$PORT_MAPPING"

if [ -f "$STOCK_CFG" ] && [ -f "$PORT_CFG" ]; then
    # Drop the donor's mapping entries, then add the target's (last wins).
    TMP_STRIPPED="$(mktemp)"
    grep -v -E "^${MAPPING_FS}(/|\\||$)" "$PORT_CFG" > "$TMP_STRIPPED" || true
    cat "$TMP_STRIPPED" > "$PORT_CFG"
    rm -f "$TMP_STRIPPED"

    TMP_STOCK_LINES="$(mktemp)"
    grep -E "^${MAPPING_FS}(/|\\||$)" "$STOCK_CFG" > "$TMP_STOCK_LINES" || true

    if [ -s "$TMP_STOCK_LINES" ]; then
        merge_metadata "$PORT_CFG" "$TMP_STOCK_LINES"
        info "selinux-mappings: synced target metadata"
    else
        warn "selinux-mappings: no mapping entries in target metadata ($STOCK_CFG)"
    fi
    rm -f "$TMP_STOCK_LINES"
else
    warn "selinux-mappings: metadata missing ($STOCK_CFG or $PORT_CFG); labels may be wrong"
fi
