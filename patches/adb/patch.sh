# adb from boot, without authorization (debug builds only)
for f in $(build_props system); do set_prop "$f" ro.adb.secure 0; done
for f in $(build_props product); do set_prop "$f" persist.sys.usb.config mtp,conn_gadget,adb; done
for f in $(build_props vendor); do
    set_prop "$f" ro.adb.secure 0
    set_prop "$f" persist.sys.usb.config mtp,adb
done
