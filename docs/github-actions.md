# Building CosmicUI with GitHub Actions

1. Merge the workflow into main and enable Actions in repository settings if needed.
2. Open Actions > Build CosmicUI > Run workflow, choose a55/s23fe, and leave preflight_only unchecked.
3. Download CosmicUI-a55-s23fe from the successful run's Artifacts section. Verify SHA256SUMS and read build-info.txt before testing.

The workflow uses GitHub's ubuntu-24.04 hosted runner, with no separate server or manually installed tools. It installs pinned samloader, lpunpack and EROFS tools, validates SELinux label round-tripping, runs `./build.sh --check a55 s23fe` to validate every patch module, pre-seeds the pinned Apktool and APK signer with `tools/fetch.sh`, then invokes the normal build pipeline. The optional preflight_only checkbox tests the toolchain without downloading firmware. A push to the CI development branch only runs preflight.

The workflow frees disk space before starting and requires at least 40 GiB available; actual peak usage depends on the firmware, and standard GitHub runners only guarantee 14 GB free before cleanup. A full build may still need a larger runner or a separate prepared-image pipeline. Samsung FUS availability for the pinned target is not guaranteed; no automatic fallback to a different target version is allowed.

Artifacts are partition images, not a signed OTA. Successful CI is not evidence of a bootable ROM. The full firmware build and device tests are still required.
