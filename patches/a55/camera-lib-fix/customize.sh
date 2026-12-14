#!/bin/bash
# Copy the donor camera lib back into the stock vendor + whitelist it.
LIB="/vendor/lib64/libAImode_wrapper.camera.samsung.so"
NAME="${LIB##*/}"
SRC="$SOURCE_ROOTFS$LIB"
DST="$PORT_ROOTFS$LIB"
CFG="$PORT_ROOTFS/vendor/etc/public.libraries.txt"

[ -f "$SRC" ] || { warn "camera-lib-fix: no donor $LIB"; return 0; }

info "camera-lib-fix: copying $LIB from donor"
sudo rm -f "$DST"
sudo cp -a "$SRC" "$DST"

if [ -f "$CFG" ]; then
    if ! sudo grep -qxF "$NAME" "$CFG"; then
        echo "$NAME" | sudo tee -a "$CFG" > /dev/null
        info "camera-lib-fix: whitelisted in public.libraries.txt"
    fi
else
    warn "camera-lib-fix: $CFG missing, lib may be blocked by the linker"
fi
