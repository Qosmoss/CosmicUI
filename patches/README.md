# patches

One directory = one fix. A patch is a Magisk-style module, so you can read it
without running anything: props, files, metadata, and an optional shell hook.
The full contract is in [docs/patching.md](../docs/patching.md); APK/JAR work is
in [docs/apk-fixing.md](../docs/apk-fixing.md).

Shared patches live here; device-specific ones live under `patches/<device>/`.
The list that is actually applied, and its order, is `PATCHES` in
`target/<device>/<base>.sh`.

## what is here

| patch | applies to | what it does | how |
| --- | --- | --- | --- |
| `32bit-to-64bit` | shared | advertise only `arm64-v8a` in `ro.product.cpu.abilist*` and `ro.zygote` | four `*.prop` files |
| `adblock-hosts` | shared | replace the system hosts file with the StevenBlack list | `customize.sh` downloads it |
| `camera-fix` | shared | use the target's stock `camera-feature.xml` | `customize.sh` copies it |
| `debloat` | shared | remove FotaAgent, its permission XML, Chrome, and TrichromeLibrary | `customize.sh` removes paths |
| `product-overlays` | shared + `a55/` | rebuild the framework RRO with target overlay resources | `customize.sh` decodes, swaps `res/`, rebuilds, signs |
| `rom-branding` | shared | set `ro.build.display.id` and verify it | `customize.sh` rewrites one prop |
| `selinux-mappings` | shared | use the target's system_ext policy mapping | `customize.sh` copies the dir and syncs metadata |
| `vbmeta-patch` | shared | set AVB `HASHTREE_DISABLED \| VERIFICATION_DISABLED` | `customize.sh` writes byte 123 of vbmeta |
| `vendor-replacement` | shared | replace the donor vendor partition with the target's stock one | `customize.sh` removes and copies the tree, syncs metadata |
| `vintf` | shared | use the target's VINTF manifest and compatibility matrix | `customize.sh` copies them and syncs metadata |
| `vndk` | shared | use the target's VNDK APEX | `customize.sh` swaps the apex dir; `unified_config-system` labels it |
| `a55/camera-lib-fix` | A55 | restore the donor `libAImode_wrapper.camera.samsung.so` in the stock vendor and whitelist it | `customize.sh` + `unified_config-vendor` |
| `a55/unify-vendor` | A55 | unify SM-A556B/E firmware, Wi-Fi, and TEE blobs behind `ro.boot.em.model` / `ro.boot.bootloader` | `customize.sh` + `init.a55x.unify.rc` + `unified_config-vendor` |

## anatomy

```
patches/<name>/
  module.prop            id / name / version / author / description (logged)
  disable                create this file to skip the module
  customize.sh           logic; sourced with set -e after the declarative steps
  <partition>/...        files copied into the port (system, product, vendor, ...)
  <partition>.prop       key=value; an empty value deletes the prop
  smali/<rootfs path>/   *.patch diffs applied to a decoded APK/JAR
  unified_config-<part>  explicit metadata: path|uid|gid|mode|label|caps
```

`system/`, `product/`, `vendor/`, `system_ext/`, `odm/`, `vendor_dlkm/`,
`system_dlkm/`, and `odm_dlkm/` are copied automatically. Metadata is recorded
for every copied path; a replaced file keeps its existing owner and label.
Props and metadata are applied before `customize.sh`, so the hook sees a
consistent tree.

## apply order

`target/a55/s23fe.sh` is the current example:

```bash
PATCHES=("vendor-replacement" "a55/unify-vendor" "selinux-mappings" \
         "vbmeta-patch" "32bit-to-64bit" "a55/camera-lib-fix" \
         "adblock-hosts" "debloat" "rom-branding" "vintf" "vndk" \
         "camera-fix" "product-overlays")
```

Rules that matter:

- later patches win on the same file or metadata path;
- replace the vendor first, then apply vendor fixes (`a55/unify-vendor`,
  `selinux-mappings`);
- APK rebuilds (`product-overlays`) go last, after every file that feeds them;
- a patch that is listed but missing on disk is a hard error.

## add a patch

1. copy the shape of the closest existing patch;
2. give it a `module.prop` (`id`, `name`, `version`, `versionCode`, `author`,
   `description`);
3. put the fix in the simplest form: prop → file tree → `customize.sh` →
   smali;
4. add its name to `PATCHES` in `target/<device>/<base>.sh`;
5. validate:

   ```
   ./build.sh --check a55 s23fe
   ```

One concern per patch. If it only makes sense for one device, put it under
`patches/<device>/`.

## debug a patch

- **not applied?** check `disable`, then the `PATCHES` list, then the log line
  `patch: <name> (...)`.
- **wrong owner/label after boot?** add a `unified_config-<part>` line for the
  path; explicit lines override the defaults.
- **prop missing?** the partition's `build.prop` may live at a different path;
  `set_prop` warns and skips when it cannot find one.
- **shell error?** `bash -n patches/<name>/customize.sh`.
- **APK/JAR crash?** see the failure table in
  [docs/apk-fixing.md](../docs/apk-fixing.md).

Modules run in `( set -e; source ... )`, so a failed command stops the build and
variables do not leak into the next patch.
