# CosmicUI

An automated, modular ROM port engine: pull a donor firmware, adapt it onto a
target device, stack your fixes as patches, and repack a flashable build — all in
one place, reproducibly.

The idea is to stop re-doing the same messy manual porting every time an
update drops. CosmicUI keeps the moving parts separate:

- **target** — the device you're building for (`target/<dev>/config.sh`)
- **base** — the donor firmware you port from (`target/<dev>/<base>.sh`)
- **patches** — isolated, reusable Magisk-style modules (`patches/`)
- **tools** — apktool and the APK signer, downloaded into `tools/` on demand

Mix and match any of them, rebuild whenever a new base or security patch
lands, and every build records its inputs so results are traceable.

Getting started:

1. read [How to Port](docs/porting.md) — set up a target, pick a base, declare your patches, run `./build.sh <target> <base>`
2. read [Writing Patches](docs/patching.md) — how a patch runs, and how to fix an APK/JAR

## roadmap

- broaden compatibility across more target / base pairs

## contributing

Fixed a device bug or added a target? Package it cleanly as a patch or target
config and open a PR.

## Big thanks to:
- **[DeathThoughts](https://github.com/DeathThoughts)**
- **[fiqys](https://github.com/fiqys)**
