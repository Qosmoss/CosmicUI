# writing patches

A patch is `patches/<name>/patch.sh` (device-specific ones live in
`patches/<target>/<name>/`). Add its name to `PATCHES` in the base config;
order matters. Remove the name to disable it.

patch.sh is plain shell, run as root with `set -e`: any failing command stops
the build. Paths are relative to the partition roots in `$PORT_ROOTFS`, so the
system partition's files are under `system/system/`.

Variables: `PATCH_DIR`, `PORT`, `PORT_ROOTFS`, `SOURCE_ROOTFS`,
`TARGET_ROOTFS`, `TARGET`, `WORK_DIR`, `ROM_NAME`, `ROM_VERSION`.

    stock <path>                    take the target's stock file or directory
    build_props <partition>...      list the existing build.prop files
    set_prop <file> <key> <value>   set a property in one of them
    info | warn | die <message>

APK and JAR (see scripts/apk.sh):

    apk_decode <apk> <dir>
    apk_build <dir> <apk>
    smali_patch <file in rootfs> <smali path> <operation> [args]

## attributes

A patch that adds files can ship a `metadata` file next to patch.sh, one line
per path, for any partition:


    /vendor/etc/init/foo.rc|0|0|644|u:object_r:vendor_configs_file:s0|0x0

The fields are path, uid, gid, mode, SELinux label and capabilities.
