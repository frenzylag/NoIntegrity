# Changelog

## 2.2.2

- Fix installer variable leak (`MODID`) that could create a bogus `playintegrityfork` directory with the same module id and crash some root managers.
- Remove stale duplicate `playintegrityfork` directory when reinstalling.
- Keep all custom install-time variables prefixed so Magisk/KernelSU/APatch installers are not affected.

## 2.2.1

- Added root-manager update support (`updateJson` in `module.prop` and `update.json`).
- Added CI test builds with a flashable prerelease zip; releases remain tag-driven.

## 2.2.0

- Populate `target.txt` on first install from installed user apps and the default app list.
- Exclude root-granted apps and root managers from the generated `target.txt`.
- Remove conflicting modules (`tricky_store`, `teesim`, `playintegrityfork`) on install.
