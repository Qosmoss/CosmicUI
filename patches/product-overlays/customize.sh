#!/bin/bash
# Rebuild the framework RRO with this target's overlay resources.
#
# The donor's auto-generated framework RRO is decoded, its res/ is replaced
# with patches/product-overlays/<target>/ and the APK is rebuilt and signed.
# resources.arsc is compiled, so it cannot be edited in place.

OVERLAY="$ROOT_DIR/patches/product-overlays/$TARGET"
WORK="$WORK_DIR/apktool/product-overlays"

shopt -s nullglob
rros=("$PORT_ROOTFS"/product/overlay/framework-res__*__auto_generated_rro_product.apk)
shopt -u nullglob

[ ${#rros[@]} -eq 1 ] || die "product-overlays: expected one framework RRO, found ${#rros[@]}"
[ -d "$OVERLAY" ] || die "product-overlays: missing $OVERLAY"

rm -rf "$WORK"
trap 'rm -rf "$WORK"' EXIT

apk_decode "${rros[0]}" "$WORK/rro"
rm -rf "$WORK/rro/res"
cp -a "$OVERLAY" "$WORK/rro/res"
apk_build "$WORK/rro" "$WORK/rro.apk"
sudo cp -f "$WORK/rro.apk" "${rros[0]}"

echo "product-overlays: rebuilt ${rros[0]##*/}"
