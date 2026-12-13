# architecture

CosmicUI is four stages: **fetch → fetch → patch → repack**. Everything a port
needs is a file in this repo; nothing is hidden in a build server or an external
config.

```
build.sh                  entry point, runs the four stages
config.sh                 global paths and defaults
target/<device>/
  config.sh               device identity + pinned firmware version
  <base>.sh               donor base + the PATCHES order for that port
patches/<name>/           one self-contained fix (Magisk-style module)
  module.prop             id / name / version / author / description
  disable                 present => skip this module
  customize.sh            shell hook, sourced with set -e
  <partition>/...         files copied into the port
  <partition>.prop        key=value edits to that partition's build.prop
  smali/<rootfs path>/    *.patch diffs applied to a decoded APK/JAR
  unified_config-<part>   explicit metadata (uid/gid/mode/label/caps)
patches/<device>/<name>/  device-specific variant of a patch
scripts/
  common.sh               info/warn/die, metadata merge, manifest, checksums
  firmware.sh             download, unpack, extract partition images
  patch.sh                APK/smali tools, module_apply, patch_apply, validate
  repack_img.sh           apply metadata, mkfs.erofs, build super images
  utils.sh                floating_feature helpers
tools/
  tools.conf              pinned apktool + APK signer versions/checksums
  fetch.sh                download them into tools/bin/ (gitignored)
docs/
  architecture.md         this file
  patching.md             how a patch module works
  apk-fixing.md           how to debug and patch an APK/JAR
  porting.md              setup, dependencies, build steps
```

## the four stages

1. **donor** — `target/<device>/<base>.sh` names the source firmware. It is
   downloaded and extracted to `workspace/firmwares/<base>/` (`rootfs/`,
   `metadata/`, `unpacked/`).
2. **target** — `target/<device>/config.sh` names the device firmware. It is
   fetched the same way. Its loose boot images, kernel, DT, and vendor blobs are
   what make the result boot on the target.
3. **patch** — `scripts/patch.sh` copies the donor tree to `workspace/port/`,
   copies the target's loose images, then applies every entry in `PATCHES` in
   order. This is the only stage you edit for a fix.
4. **repack** — `scripts/repack_img.sh` writes `unified_config` attributes,
   rebuilds each partition with `mkfs.erofs`, and assembles `super`.
   `workspace/output/` gets the images, `build-info.txt`, and `SHA256SUMS`.

## where to change what

| I want to… | edit |
| --- | --- |
| fix a boot / vendor / framework bug | add `patches/<name>/` and list it in `target/<dev>/<base>.sh` |
| change patch order | `PATCHES` in `target/<dev>/<base>.sh` |
| add a device | `target/<dev>/config.sh` + one file per base |
| add or bump a tool | `tools/tools.conf`, then `tools/fetch.sh` |
| change a partition label/owner | a module's `unified_config-<part>` |
| change the pipeline itself | `build.sh` or `scripts/*.sh` |

A patch never edits `build.sh`, and a target never edits a patch. That is the
whole point: a fix stays readable and can be dropped when a base update makes it
unnecessary.

## the patch contract

`module_apply()` uses the same directory layout Magisk and UN1CA use, so a
module can be read without running anything:

1. `disable` exists → skip.
2. Copy every `<partition>/` tree, recording uid/gid/mode/SELinux/caps. A file
   that already exists in the port keeps its existing owner and label.
3. Merge the module's `unified_config-*` over the generated metadata (last line
   for a path wins, so explicit entries override the defaults).
4. Apply `*.prop` files to that partition's `build.prop`.
5. Source `customize.sh` in a subshell.
6. Apply `smali/<rootfs path>/*.patch` diffs.

Steps 2–4 are declarative: if the fix is a file, a prop, or a label, you do not
need shell. Use `customize.sh` only for logic, and `smali_patch` only when the
change lives inside compiled code.

## tools

APK work needs two pinned jars. They are downloaded to `tools/bin/` on first use
and their SHA-256 is checked before every run. `tools/tools.conf` is the single
source of truth; `tools/fetch.sh` pre-seeds them.

- **Apktool** — decode/rebuild APK and JAR trees.
- **Uber APK Signer** — zipalign + sign rebuilt APKs with a local debug key.

See [apk-fixing.md](apk-fixing.md) for the decode → edit → rebuild → patch
workflow and the failure table.
