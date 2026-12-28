# disable AVB: set the vbmeta flags byte (offset 123) to 3
printf '\x03' | dd of="$PORT/vbmeta.img" bs=1 seek=123 conv=notrunc status=none
