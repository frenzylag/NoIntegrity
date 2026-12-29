#!/usr/bin/env bash
# NoIntegrity build.sh
#
# Builds the module zip from two pinned upstreams and our files from module/:
#   Enginex0/TEESimulator-RS  — lib/*, tee_classes.dex, keybox.xml, target.txt, sepolicy.rule
#   KOWX712/PlayIntegrityFix  — classes.dex, pif.prop, autopif.sh, zygisk/*.so (with module.prop string patch)
#
# Usage:
#   ./build.sh [--clean] [variant]     # default variant: inject
# Output: build/out/NoIntegrity-<version>.zip
#
# Requires: bash, curl, sha256sum, python3.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"

if [ "${1:-}" = "--clean" ]; then
  rm -rf "$ROOT/build"
  shift || true
fi
VARIANT="${1:-inject}"
CONF="$ROOT/module-variants/$VARIANT/build.conf"
[ -f "$CONF" ] || { echo "! No such build variant: $VARIANT" >&2; exit 1; }
# shellcheck source=/dev/null
. "$CONF"

BUILD="$ROOT/build"
CACHE="$BUILD/cache"
STAGE="$BUILD/stage"
OUT="$BUILD/out"
mkdir -p "$CACHE" "$OUT"

die() { echo "! $*" >&2; exit 1; }

MODPROP="$ROOT/module/module.prop"
VER="$(sed -n 's/^version=//p' "$MODPROP" | head -n1)"
VERCODE="$(sed -n 's/^versionCode=//p' "$MODPROP" | head -n1)"
[ -n "$VER" ] && [ -n "$VERCODE" ] || die "module.prop: missing version/versionCode"

fetch_pinned() { # repo tag asset sha256 -> $CACHE/<asset>
  local repo="$1" tag="$2" asset="$3" want="$4"
  local dest="$CACHE/$asset"
  if [ ! -f "$dest" ]; then
    echo ">> downloading $repo $tag: $asset"
    curl -fsSL --retry 3 --connect-timeout 20 \
      "https://github.com/$repo/releases/download/$tag/$asset" -o "$dest.part" \
      || die "failed to download $asset"
    mv "$dest.part" "$dest"
  fi
  printf '%s  %s\n' "$want" "$dest" | sha256sum -c --status - \
    || { sha256sum "$dest"; die "sha256 mismatch: $asset (did upstream replace the release?)"; }
}

unzip_to() { # zip dir
  rm -rf "$2"; mkdir -p "$2"
  python3 -m zipfile -e "$1" "$2"
}

rm -rf "$STAGE"
mkdir -p "$STAGE"

# 1. Our module files
cp -a "$ROOT/module/." "$STAGE/"

# 2. TEESimulator-RS
fetch_pinned "$TEE_REPO" "$TEE_TAG" "$TEE_ASSET" "$TEE_SHA256"
TEE_EX="$BUILD/$TEE_TAG"
unzip_to "$CACHE/$TEE_ASSET" "$TEE_EX"
[ -d "$TEE_EX/lib" ] || die "TEE archive has no lib/"
cp -a "$TEE_EX/lib" "$STAGE/lib"
[ -f "$TEE_EX/$TEE_DEX_FROM" ] || die "TEE archive has no $TEE_DEX_FROM"
cp "$TEE_EX/$TEE_DEX_FROM" "$STAGE/$TEE_DEX_TO"
for f in $TEE_FILES; do
  [ -f "$TEE_EX/$f" ] || die "TEE archive has no $f"
  cp "$TEE_EX/$f" "$STAGE/$f"
done

# 3. PlayIntegrityFix (inject-s)
fetch_pinned "$PIF_REPO" "$PIF_TAG" "$PIF_ASSET" "$PIF_SHA256"
PIF_EX="$BUILD/$PIF_TAG"
unzip_to "$CACHE/$PIF_ASSET" "$PIF_EX"
for f in $PIF_FILES; do
  [ -e "$PIF_EX/$f" ] || die "PIF archive has no $f"
  cp -a "$PIF_EX/$f" "$STAGE/$f"
done
# .so from inject-s overwrite module.prop with embedded strings on load:
# patch them with values from module/module.prop (in-place, length unchanged).
python3 "$ROOT/scripts/patch_zygisk.py" "$STAGE/module.prop" "$STAGE"/zygisk/*.so

# 4. Verify that everything required for the module to start is present
for f in module.prop customize.sh classes.dex "$TEE_DEX_TO" daemon pif.prop autopif.sh lib; do
  [ -e "$STAGE/$f" ] || die "missing $f in stage"
done
[ -d "$STAGE/zygisk" ] || die "missing zygisk/ in stage"
[ -d "$STAGE/webui" ] && [ -f "$STAGE/webroot/index.html" ] || die "missing webui/webroot"
for abi in arm64-v8a armeabi-v7a; do
  for so in libTEESimulator.so libinject.so libsupervisor.so; do
    [ -f "$STAGE/lib/$abi/$so" ] || die "missing lib/$abi/$so"
  done
done

# 5. zip
OUTZIP="$OUT/NoIntegrity-$VER.zip"
rm -f "$OUTZIP"
python3 "$ROOT/scripts/mkzip.py" "$STAGE" "$OUTZIP"
echo "done: $OUTZIP ($(du -h "$OUTZIP" | cut -f1))"
