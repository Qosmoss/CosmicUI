# writing patches

A patch is a Magisk-style module that makes one change to the port tree. When
you find a device bug while testing, the fix goes in a patch so the next
rebuild stays clean and reproducible.

Start with [`patches/README.md`](../patches/README.md) for the current patch
index, and [`apk-fixing.md`](apk-fixing.md) when the fix lives inside an
APK/JAR.

A patch dir can contain:

    patches/<name>/module.prop          id/name/author/description (shown in logs)
    patches/<name>/disable              skip this module
    patches/<name>/customize.sh         shell hook, sourced with set -e
    patches/<name>/system.prop          props for the system build.prop
    patches/<name>/product.prop         props for the product build.prop
    patches/<name>/vendor.prop          ...same for odm, vendor_dlkm, system_dlkm
    patches/<name>/system_ext.prop      ...and the other partitions
    patches/<name>/system/...           files copied into the port
    patches/<name>/smali/...            decoded APK/JAR patches
    patches/<name>/unified_config-p     extra metadata lines for partition p

Partition trees mirror `workspace/firmwares/<node>/rootfs/`. A file for
`/system/system/framework/services.jar` lives at
`patches/<name>/system/system/framework/services.jar`; a product app lives at
`patches/<name>/product/app/...`. Files are merged, not replacing the whole
partition.

Shared patches live at the top level, device-specific ones under patches/<device>/.
You declare a patch in the base config (target/<dev>/<base>.sh) in apply order:

    PATCHES=("vendor-replacement" "selinux-mappings" ... "a55/camera-lib-fix")

Later patches win on the same file or metadata path, so run the stock
replacement patches first and device fixes after. A listed patch that isn't on
disk is a hard error.

## apply order

For each module, `module_apply()` in `scripts/patch.sh`:

1. skips the module if `disable` exists;
2. copies `system/`, `system_ext/`, `product/`, `vendor/`, `odm/`,
   `vendor_dlkm/`, `system_dlkm/`, `odm_dlkm/` into the port and records
   metadata (uid/gid/mode/SELinux) for every path, unless `customize.sh`
   contains a `SKIPUNZIP=1` line; replaced files keep their existing
   owner/label;
3. merges every `unified_config-*` in the dir (last line per path wins);
4. applies `*.prop` files through `set_prop`;
5. sources `customize.sh` in a subshell with `set -e`;
6. applies `smali/` patches.

Inside `customize.sh` you have: ROOT_DIR, WORK_DIR, OUTPUT, PORT,
PORT_ROOTFS, PORT_METADATA, SOURCE_*, TARGET_*, MODEL, REGION, VERSION,
ROM_NAME, ROM_VERSION, and the info/warn/die/merge_metadata helpers.

Conventions: use sudo for anything under PORT_ROOTFS (it's root-owned), plain
redirects are fine in PORT_METADATA; guard your inputs and make a missing
optional file a warn + return 0, not a crash; end with a status line.

## props

`system.prop` / `vendor.prop` / etc. hold plain `key=value` lines. `key=`
deletes the property; comments start with `#`. This is enough for most
build.prop tweaks without a shell script.

`patches/32bit-to-64bit` is the reference: four prop files, no customize.sh.

## smali patches

Two ways, both decode the APK/JAR with apktool, apply the change, rebuild it,
and copy it back to the port. The tool versions and checksums are in
`tools/tools.conf`, and the jars live in `tools/bin/`; see
[`tools/README.md`](../tools/README.md).

1. Unified diffs under `smali/<rootfs-path>/`:

       patches/<name>/smali/system/system/framework/services.jar/fix.patch

   Generate them from a decoded tree:

       # decode with apktool, then:
       cd /tmp/dec
       git init -q && git add -A && git commit -qm base
       # edit smali/...
       git diff --binary > /path/to/patches/<name>/smali/system/system/framework/services.jar/fix.patch

2. `smali_patch` from `customize.sh` (see `scripts/patch.sh`):

       smali_patch system/system/framework/services.jar \
           smali/com/android/server/foo/Bar.smali \
           return "isAllowed()Z" true

   Operations: `remove`, `null <method>`, `strip <method>`,
   `return <method> <value>`, `replace <method> <old> <new>`,
   `replaceall <old> <new>`.

   `remove` and `strip` refuse to touch a class or method that is still
   referenced (that would only fail later at runtime). Set
   `SMALI_ALLOW_UNSAFE=1` to force the edit.

APKs are rebuilt and signed with the local test key; JARs are rebuilt without
a signature. A rebuilt APK loses the OEM signer, so only use this on APKs
whose signature is not relied on (or pair it with a signature-check patch).

## metadata

`unified_config` format — one line per file, relative to the firmware node's
rootfs/ dir. The partition dir is part of the path, so a cfg path is the
same spelling as the on-disk path:

    <rootfs-rel-path>|uid|gid|mode|selinux|caps
    /system/system/etc/vintf/manifest.xml|0|0|644|u:object_r:system_file:s0|0x0

uid/gid are numbers, never names. selinux is the label text as-is
(e.g. u:object_r:system_file:s0), empty means "leave it alone"; caps is
0x + hex of the 16-byte kernel_cap_t, or 0x0 for none. repack restores
caps through xxd + setfattr, so they land byte-exact.

The partition is the file suffix (unified_config-vendor feeds vendor.img).
repack applies these before mkfs.erofs, so anything you add needs an entry
or it gets default labels. Lines for paths that don't exist on disk are
skipped, so deleting a file never needs pruning.

Module partition trees get metadata automatically; a module's own
`unified_config-*` is merged after that and overrides the defaults (useful
for `vendor_fw_file`, `tee_file`, ...).

## testing

Check a patch's shell hook with `bash -n patches/<name>/customize.sh` (when
present), or validate the whole declared list without firmware:
`./build.sh --check a55 s23fe`. Re-running ./build.sh reuses
workspace/firmwares (download/unpack no-op),
so you're testing the patch phase. It writes workspace/output/build-info.txt
with the date, rom, target/base, git commit + dirty flag, and the exact
PATCHES list.
