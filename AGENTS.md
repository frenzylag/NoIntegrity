# AGENTS.md

## Project overview

NoIntegrity is a Magisk / KernelSU / APatch module that combines:

- **TEESimulator-RS** (Enginex0) — TEE/attestation implementation, `lib/*`, `tee_classes.dex`, keybox/target configs;
- **PlayIntegrityFix inject-s** (KOWX712) — PIF engine and Zygisk inject, `classes.dex`, `pif.prop`, `autopif.sh`, `zygisk/*.so`;
- **NoIntegrity WebUI** — own scripts and HTML/JS interface for status, keybox management/checking, fingerprint updates, PIF props, and `target.txt` editing.

The module id is intentionally `playintegrityfix`: upstream PIF hardcodes this path in its `.so` files and `classes.dex`. Do not rename it without a full upstream-compatible migration.

## Repository layout

```
module/                  module files shipped in the zip (scripts, webui/, webroot/, META-INF/, module.prop)
module-variants/inject/  upstream pins and checksums (build.conf)
scripts/                 patch_zygisk.py (fixes embedded upstream strings), mkzip.py (deterministic zip), check_update.py (validates update metadata)
vendor/                  upstream provenance/license notes; upstream binaries are NOT stored in git
build.sh                 downloads pinned upstreams, verifies sha256, overlays them on module/, builds zip
update.json              root-manager update metadata referenced by module.prop updateJson
CHANGELOG.md             changelog shown by root managers
.github/workflows/       build workflow (test builds/prerelease on master/PRs) and release workflow (tags v*)
README.md                build and architecture overview
```

Build artifacts live in `build/` and are gitignored (`build/`, `*.zip`, `*.part`). Never commit downloaded upstream archives, extracted files, or the resulting zip.

## Build

Requirements: `bash`, `curl`, `sha256sum`, `python3`.

```sh
./build.sh            # -> build/out/NoIntegrity-<version>.zip
./build.sh --clean    # remove build/ and re-download upstreams
```

`build.sh` reads upstream pins from `module-variants/inject/build.conf`, verifies every archive by sha256, copies `module/` into `build/stage/`, overlays TEESimulator-RS and PIF files, patches embedded `module.prop` strings in `zygisk/*.so`, validates required files, and packs the zip.

Version values come from `module/module.prop` (`version` / `versionCode`). Release tags are `v*`.

### Updating an upstream

1. Update `TEE_*` or `PIF_*` tag/asset/sha256 in `module-variants/inject/build.conf`.
2. Run `./build.sh --clean`; the build fails clearly on sha256 mismatch or missing files.
3. If upstream changed embedded `module.prop` strings in `zygisk/*.so`, update `TARGETS` anchors in `scripts/patch_zygisk.py`.
4. Update version info in `module/module.prop` and relevant docs if needed.

## Key implementation rules

- **Do not change module id** `playintegrityfix`; configs and upstream binaries depend on it.
- `module/customize.sh` selects the device ABI files from `lib/<abi>/`, moves binaries to module root, creates `/data/adb/tricky_store/`, preserves user config on update, and removes conflicting leftovers. Keep installation behavior compatible with Magisk / KernelSU / APatch.
- `module/daemon` must run `tee_classes.dex` (not PIF's `classes.dex`) because both dex files live in one module.
- `patch_zygisk.py` replaces strings in-place and preserves string length; do not change padding logic casually.
- `module/common_func.sh` provides prop helpers and PIF-compatible download helpers used by setup scripts.
- WebUI scripts in `module/webui/` are invoked from `module/webroot/app.js` over the KSU WebUI bridge as `/system/bin/sh` scripts. They exchange JSON with the frontend; keep JSON schemas stable unless updating both sides.
  - `common.sh` — constants, `get_lang`, `tr_msg`, curl/host resolution helpers.
  - `status.sh`, `check_keybox.sh`, `update_keybox.sh`, `update_fp.sh`, `prop.sh`, `apps.sh`, `targets.sh`, `logs.sh`, `killps.sh`, `auto.sh`, `lang.sh`.
- Runtime config directory is `/data/adb/tricky_store` (`keybox.xml`, `target.txt`, `security_patch.txt`, `auto.conf`, `kbcheck.*`). WebUI config is `module_dir/webui_config.json`. PIF prop path prefers `/data/adb/pif.prop`, falling back to module's `pif.prop`.
- Auto Integrity (`auto.sh`) runs from `service.sh`: hourly keybox check/auto update scheduler; fingerprint updates every 1–7 days; keybox URL points to the project's keybox repo.
- Keybox revocation checks use Google's attestation status endpoint with bundled `cacert.pem` / system CA fallbacks and host resolution fallback.

## Localization

The module supports Russian and English UI. Russian user-facing translations are deliberate and must be preserved when translating code/comments/docs:

- `module/webroot/app.js`: `en` and `ru` translation objects;
- `module/webui/common.sh`: `tr_msg` `*:ru` / `*:en` branches;
- `module/webui/check_keybox.sh`: `RU=ru` notification branches.

All comments, docs, logs, and non-localized strings should be in English.

## Verification before finishing changes

- Run `bash -n build.sh` and `sh -n` on modified shell scripts.
- Run `python3 -m py_compile scripts/*.py` (remove `__pycache__` afterwards).
- Run `python3 scripts/check_update.py` when touching version/update metadata.
- Run `./build.sh` for build-affecting changes; verify required files in `build/stage` and the output zip path.
- Check `git status` to ensure no `build/`, archives, or `__pycache__` are staged.

## Update metadata and release flow

- `module/module.prop` has `updateJson=https://raw.githubusercontent.com/frenzylag/NoIntegrity/master/update.json`. The URL must stay within the 76-character PIF `.so` anchor patched by `scripts/patch_zygisk.py`.
- Keep `module/module.prop` (`version` / `versionCode`), `update.json` (`version` / `versionCode` / `zipUrl`), and `CHANGELOG.md` in sync. `scripts/check_update.py` validates them in CI.
- `.github/workflows/build.yml` runs on pushes to `master`, PRs, and `workflow_dispatch`: builds a test artifact and updates the prerelease `test` with flashable `NoIntegrity-test.zip`. It does not create a real release.
- Only a pushed tag matching `v*` triggers `.github/workflows/release.yml`, which builds and publishes the release asset at `update.json`'s `zipUrl`.
