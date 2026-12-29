# vendor/

Upstream binaries are not stored here — they are downloaded and verified by `build.sh` using the pins from
`module-variants/inject/build.conf`:

| Component | Upstream | License | What we take |
|---|---|---|---|
| TEESimulator-RS `v6.0.1-307` | Enginex0/TEESimulator-RS | GPL-3.0 | `lib/*`, `classes.dex` → `tee_classes.dex`, `keybox.xml`, `target.txt`, `sepolicy.rule` |
| PlayIntegrityFix `v4.10-inject-s` | KOWX712/PlayIntegrityFix | GPL-3.0 | `classes.dex`, `pif.prop`, `autopif.sh`, `zygisk/*.so` |

Changes to upstreams:
- `zygisk/*.so` — in-place patch of `module.prop` strings (`scripts/patch_zygisk.py`), sources are not modified;
- `daemon` — our own (runs `tee_classes.dex` instead of `classes.dex`, since we have two dex files in one module).

Our own module files live in `module/`: `customize.sh`, `service.sh`, `post-fs-data.sh`,
`action.sh`, `uninstall.sh`, `common_func.sh`, `common_setup.sh`, `killpi.sh`, `daemon`,
`webui/`, `webroot/`, `bin/`, `META-INF/`, `module.prop`, `CREDITS.md`, `app_replace_list.txt`.

TODO:
- `module/bin/curl-aarch64` (10 MB) and `cacert.pem` — temporary blob, replace with our own fetcher
  (Rust/static binary, all ABIs) and remove from git;
- TEESimulator in the pin is stock `v6.0.1-307`; check whether fixes from AlwaysStrong are needed for Android 17.
