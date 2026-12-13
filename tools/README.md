# tools

Pinned binaries used when a patch needs to decode, rebuild, or sign an APK/JAR.
Nothing here is committed except the manifest and this README; the jars land in
`tools/bin/` on demand.

| Tool | Version | Used for | Binary |
| --- | --- | --- | --- |
| [Apktool](https://github.com/iBotPeaches/Apktool) | 2.11.1 | decode/rebuild APKs and JARs | `tools/bin/apktool.jar` |
| [Uber APK Signer](https://github.com/patrickfav/uber-apk-signer) | 1.3.0 | zipalign + sign rebuilt APKs | `tools/bin/uber-apk-signer.jar` |

`tools/tools.conf` is the single source of truth for versions, URLs, and
SHA-256 checksums. The patch stage verifies a cached binary before every use, so
a corrupted or manually replaced tool is rejected.

## fetch manually

```
tools/fetch.sh
```

The build downloads the same tools automatically when a patch first needs them,
so this is only useful for pre-seeding a machine or checking connectivity.

## update a tool

1. change the version/URL/checksum in `tools/tools.conf`
2. delete the old file in `tools/bin/`
3. run `tools/fetch.sh` and confirm the checksum passes
4. run `./build.sh --check a55 s23fe`, then rebuild a patch that uses it

## why these two

- **Apktool** gives a deterministic decoded tree (`smali/`, `res/`,
  `AndroidManifest.xml`) that patches can diff and edit.
- **Uber APK Signer** resigns rebuilt APKs with an embedded debug key. That is
  enough for APKs shipped inside a system image that do not enforce the OEM
  signature. Rebuilt JARs are not signed.

See `docs/apk-fixing.md` for the full decode → edit → rebuild → patch workflow.
