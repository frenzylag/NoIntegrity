# NoIntegrity

Play Integrity module for Magisk / KernelSU / APatch: TEESimulator-RS (Enginex0) +
PlayIntegrityFix inject-s (KOWX712) + our own WebUI with keybox verification and an app list.

## Structure

```
module/                  module's own files (scripts, webui/, webroot/, META-INF/, module.prop)
module-variants/inject/  upstream pins and sha256 (build.conf)
scripts/                 patch_zygisk.py, mkzip.py, check_update.py
vendor/                  upstream provenance (no binaries in git)
build.sh                 builds zip from our files + pinned upstreams
update.json              root-manager update metadata (updateJson)
CHANGELOG.md             changelog shown by root managers
.github/workflows/       test builds on master/PRs, releases on v* tags
```

## Build

Requires `bash`, `curl`, `sha256sum`, `python3`:

```sh
./build.sh            # -> build/out/NoIntegrity-<version>.zip
./build.sh --clean    # rebuild from scratch (re-download upstreams)
```

## How it works

- `build.sh` downloads TEESimulator-RS and PIF inject-s archives according to the pins in
  `build.conf`, verifies sha256, lays their files over `module/` and packs the zip.
- `zygisk/*.so` from inject-s overwrite `module.prop` with embedded strings on load,
  so `scripts/patch_zygisk.py` replaces them with values from `module/module.prop`
  (name, version, versionCode, author, description, updateJson). String length is unchanged;
  the `updateJson` URL must fit the 76-character upstream anchor.
- The module id is `playintegrityfix`: paths to it are hardcoded in the `.so` and `classes.dex` of PIF.
- The release version is taken from `module/module.prop` (`version` / `versionCode`).

## Updates and releases

`module/module.prop` points `updateJson` to `update.json` on `master`; root managers
(Magisk / KernelSU / APatch) compare its `versionCode` with the installed module and offer
the `zipUrl` when it is newer. Keep `module/module.prop`, `update.json`, and `CHANGELOG.md`
in sync; `scripts/check_update.py` validates them in CI.

- Pushing to `master` or opening a PR builds a test artifact (`build/out/NoIntegrity-<version>.zip`)
  and updates the prerelease `test` with a directly flashable `NoIntegrity-test.zip`.
- Pushing a `v*` tag builds and publishes the release zip matching `update.json`'s `zipUrl`.

## Updating upstreams

1. Change the tag/asset and sha256 of the new release in `module-variants/inject/build.conf`.
2. If the upstream changed the module strings embedded in the `.so` — update the anchors in
   `scripts/patch_zygisk.py` (the build will fail with a clear error if a string is not found).
