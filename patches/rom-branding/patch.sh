# show the ROM name as the build number
for f in $(build_props system product); do
    set_prop "$f" ro.build.display.id "${ROM_NAME}_v$ROM_VERSION"
done
