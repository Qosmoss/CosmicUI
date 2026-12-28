# the stock vendor lacks this donor camera lib
lib=libAImode_wrapper.camera.samsung.so
list="$PORT_ROOTFS/vendor/etc/public.libraries.txt"

cp -a --remove-destination "$SOURCE_ROOTFS/vendor/lib64/$lib" "$PORT_ROOTFS/vendor/lib64/$lib"
grep -qxF "$lib" "$list" || echo "$lib" >> "$list"
