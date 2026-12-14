# writing patches

A patch is a directory in `patches/<name>/` that makes one change to the port
tree. When you find a device bug while testing, the fix goes in a patch so the
next rebuild stays clean and reproducible.

A patch dir can contain:

    patches/<name>/patch.prop           id/name/author/description (shown in logs)
    patches/<name>/disable              skip this patch
    patches/<name>/customize.sh         shell hook, sourced with set -e
    patches/<name>/system.prop          props for the system build.prop
    patches/<name>/product.prop         props for the product build.prop
    patches/<name>/vendor.prop          ...same for odm, vendor_dlkm, system_dlkm
    patches/<name>/system_ext.prop      ...and the other partitions
    patches/<name>/<partition>/...      files merged into that port partition
    patches/<name>/files/...            private assets for customize.sh
    patches/<name>/smali/...            decoded APK/JAR patches
    patches/<name>/unified_config-<part>  extra metadata lines for a partition

The patch root mirrors `workspace/firmwares/<node>/rootfs/`. A file for
`/system/system/framework/services.jar` lives at
`patches/<name>/system/system/framework/services.jar`; a product app lives at
`patches/<name>/product/app/...`. For each patch, partitions are discovered
from the top-level directories currently in the port, and only matching patch
directories are merged. Any partition name works without a hardcoded list.
Files are merged, not replacing the whole partition. Metadata is recorded for
everything copied, and a file the patch replaces keeps its existing owner and
label. Directories that don't match a port partition (`files/`, `a55/`,
`A556B/`, ...) are private to the patch; `smali/` is reserved for diffs.

If a patch introduces a new partition, create it in `customize.sh` (under
`$PORT_ROOTFS`) and provide a `unified_config-<partition>` file for its
metadata. Because partitions are re-discovered for every patch, later patches
can use `<partition>/...` normally.

Keep assets that `customize.sh` installs conditionally or transforms in a
non-partition directory (for example `files/`). When uid/gid 0, no SELinux
label, or no caps is wrong for a path, add it to
`unified_config-<partition>`. `*.prop` files find the partition's build.prop
automatically.

Shared patches live at the top level, device-specific ones under patches/<device>/.
You declare a patch in the base config (target/<dev>/<base>.sh) in apply order:

    PATCHES=("vendor-replacement" "selinux-mappings" ... "a55/camera-lib-fix")

Later patches win on the same file or metadata path, so run the stock
replacement patches first and device fixes after. A listed patch that isn't on
disk is a hard error.

## apply order

For each patch, `apply_patch()` in `scripts/patch.sh`:

1. skips the patch if `disable` exists;
2. copies every top-level patch directory that matches a partition in the
   port and records metadata (uid/gid/mode/SELinux) for every path;
3. merges every `unified_config-*` in the dir (last line per path wins);
4. applies `*.prop` files through `set_prop` (`key=value`; an empty value writes
   `key=` and a value of `-d` removes the key);
5. sources `customize.sh` in a subshell with `set -e`;
6. applies `smali/` patches.

Inside `customize.sh` you have: PATCH_DIR, ROOT_DIR, WORK_DIR, OUTPUT, PORT,
PORT_ROOTFS, PORT_METADATA, SOURCE_*, TARGET_*, MODEL, REGION, VERSION,
ROM_NAME, ROM_VERSION, and the helpers from common.sh, apk.sh and patch.sh
(info/warn/die, merge_metadata, set_prop, build_prop_path, apk_decode,
apk_build, smali_patch).

Conventions: use sudo for anything under PORT_ROOTFS (it's root-owned),
plain redirects are fine in PORT_METADATA; guard your inputs and make a
missing optional file a warn + return 0, not a crash; end with a status line.

## metadata

unified_config format — one line per file, relative to the firmware node's
rootfs/ dir. The partition dir is part of the path, so a cfg path is the
same spelling as the on-disk path:

    <rootfs-rel-path>|uid|gid|mode|selinux|caps
    /system/system/etc/vintf/manifest.xml|0|0|644|u:object_r:system_file:s0|0x0

uid/gid are numbers, never names. selinux is the label text as-is
(e.g. u:object_r:system_file:s0), empty means "leave it alone"; caps is
0x + hex of the 16-byte kernel_cap_t, or 0x0 for none. repack restores
caps through xxd + setfattr, so they land byte-exact.

The partition is the file suffix (unified_config-vendor feeds vendor.img).
repack applies these before mkfs.erofs. New paths copied from a patch default
to uid/gid 0, no SELinux label, and caps 0x0; add an entry when the device
needs something else. Lines for paths that don't exist on disk are skipped, so
deleting a file never needs pruning.

A patch's own `unified_config-*` overrides the automatic metadata, which is
useful for labels like `vendor_fw_file` or `tee_file`.

## fixing an APK or JAR

Prefer, in order: replace the file with the target's stock copy, change a
prop, and only then patch compiled code.

The tools live in `tools/` (gitignored) and are downloaded the first time a
patch needs them. Versions and URLs are at the top of `scripts/apk.sh`.

Decode a file into a scratch tree:

    java -jar tools/apktool.jar d -f -o /tmp/dec \
        workspace/port/rootfs/system/system/framework/services.jar

The decoded tree has `smali/`, `smali_classes2/`, `res/`, and
`AndroidManifest.xml`. Edit smali directly, or use a helper from
`scripts/apk.sh` in customize.sh:

    apk_decode <apk> <out-dir>
    apk_build  <out-dir> <out-apk>       # rebuild + zipalign + sign
    smali_patch <rootfs-file> <smali-file> <op> [args]

`smali_patch` operations:

    remove                              delete the smali file
    null <method>                       replace a void method body
    strip <method>                      delete the method
    return <method> <value>             make the method return a constant
    replace <method> <old> <new>        replace a line or const-string
    replaceall <old> <new>              replace in the whole file

The method is the text after `.method` up to the return type, for example:

    smali_patch system/system/framework/services.jar \
        smali/com/android/server/foo/Bar.smali return "isAllowed()Z" true

For a larger edit, put the diff in the patch's `smali/` tree:

    cd /tmp/dec
    git init -q && git add -A && git commit -qm base
    # edit smali/...
    git diff --binary > /path/to/patches/<name>/smali/system/system/framework/services.jar/fix.patch

`apply_patch()` applies every `*.patch` under `smali/<rootfs-path>/` and
rebuilds the file.

A rebuilt APK is signed with a local debug key and loses the OEM signature;
only resign an APK whose signature is not checked. A JAR is rebuilt unsigned.
Before `strip` or `remove`, grep the decoded tree for the class or method —
anything still calling it will crash at runtime.

Check a patch's shell hook with `bash -n patches/<name>/customize.sh` (when
present). `smali/` diffs are applied with `git apply`, so git is needed for
those (the `smali_patch` helper does not). Re-running ./build.sh reuses
workspace/firmwares (download/unpack no-op), so you're testing the patch phase.
It writes workspace/output/build-info.txt with the date, rom, target/base,
git commit + dirty flag, and the exact PATCHES list.
