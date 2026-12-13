# porting

Pick a target device and a base (donor) firmware, stack your patches, and build.
For the repo layout see [architecture.md](architecture.md); for writing patches
see [patching.md](patching.md); for APK/JAR fixes see
[apk-fixing.md](apk-fixing.md).

Dependencies (build.sh checks them all up front and fails fast):
samloader, curl, lz4, unzip, tar, simg2img, lpunpack, fsck.erofs,
mkfs.erofs, getfattr, setfattr, find, awk, tac, sed, sudo, xxd,
java, sha256sum, git, xargs.

Apktool and Uber APK Signer are downloaded into `tools/bin/` on first use and
verified against pinned checksums; see [`tools/README.md`](../tools/README.md)
and run `tools/fetch.sh` to pre-seed them. Install a JDK if `java` is missing.

Steps:

1. make target/<dev>/ (lowercase)
2. target/<dev>/config.sh — the target's identity:

       MODEL="SM-A556B"
       REGION="EUX"
       VERSION="A556BXXSABYI1"     # leave empty to pull the latest

3. pick a base ROM that's closest to your phone
4. target/<dev>/<base>.sh — the donor's identity plus your patch list:

       MODEL="SM-S711B"
       REGION="EUX"
       VERSION=""
       PATCHES=("vendor-replacement" "selinux-mappings" ... "camera-secure-heap")

5. build:

       ./build.sh a55 s23fe

   Validate the target/base configs and every declared patch without
   downloading or extracting firmware:

       ./build.sh --check a55 s23fe

It only downloads/unpacks a firmware if it isn't already in
workspace/firmwares/, so re-running after a patch tweak is fast. Rebuilt
partition images land in workspace/output/super/, loose images in
workspace/output/ — always from the target firmware, never the donor. Keep
the target's boot/vendor_boot/init_boot/dtbo and the rebuilt partitions on
the same firmware version; a boot chain from another version has a different
kernel, reserved-memory layout, and TEE/trustlet set.

Test the result on the phone. When something breaks, fix it in a patch, not a
one-off hack (see patching.md), so your fixes stay reusable and reproducible.

Every build writes workspace/output/build-info.txt — rom, target/base,
git commit + dirty flag, and the exact PATCHES list — plus SHA256SUMS for every
image. Keep them next to the flashed image so you can always trace a result
back to its inputs.
