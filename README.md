# CosmicUI

An automated, modular ROM port engine: pull a donor firmware, adapt it onto a
target device, stack your fixes as patches, and repack a flashable build — all in
one place, reproducibly.

The idea is to stop re-doing the same messy manual porting every time an
update drops. CosmicUI keeps the moving parts separate:

- **target** — the device you're building for (`target/<dev>/config.sh`)
- **base** — the donor firmware you port from (`target/<dev>/<base>.sh`)
- **patches** — isolated, reusable Magisk-style modules (`patches/`)
- **tools** — pinned APK tooling (`tools/tools.conf` → `tools/bin/`)

Mix and match any of them, rebuild whenever a new base or security patch
lands, and every build records its inputs so results are traceable.

## repository map

```
build.sh                 entry point: donor -> target -> patches -> repack
config.sh                global paths and defaults
target/<device>/         device identity, pinned firmware, PATCHES order
patches/                 one self-contained fix per directory
patches/<device>/        device-specific fixes
scripts/                 the pipeline (see docs/architecture.md)
tools/                   apktool + APK signer manifest and fetch script
docs/                    architecture, patching, APK fixing, porting
```

## the pipeline

1. **donor** — download and extract the base firmware named by the target.
2. **target** — download the device firmware; its kernel, DT, boot images, and
   vendor blobs are what make the result boot.
3. **patches** — copy the donor tree into the port and apply every listed
   patch in order.
4. **repack** — apply owners/labels/caps, rebuild the EROFS partitions, and
   assemble `super` plus `build-info.txt` and `SHA256SUMS`.

## start here

1. [Architecture](docs/architecture.md) — the whole map and where to change what
2. [How to Port](docs/porting.md) — set up a target, pick a base, build
3. [Writing Patches](docs/patching.md) — the module contract and apply order
4. [Fixing an APK/JAR](docs/apk-fixing.md) — decode, edit, rebuild, ship
5. [`patches/README.md`](patches/README.md) — what every current patch does
6. [`tools/README.md`](tools/README.md) — the two pinned tools and how to bump them

Validate without downloading firmware:

```
./build.sh --check a55 s23fe
```

Build:

```
./build.sh a55 s23fe
```

## roadmap

- broaden compatibility across more target / base pairs

## contributing

Fixed a device bug or added a target? Package it cleanly as a patch or target
config and open a PR.

## Big thanks to:
- **[DeathThoughts](https://github.com/DeathThoughts)**
- **[fiqys](https://github.com/fiqys)**
