# shellcheck shell=sh
# NoIntegrity = TEESimulator-RS (JingMatrix/Enginex0) + PlayIntegrityFix inject-s (KOWX712)
# id stays "playintegrityfix": PIF's zygisk .so and classes.dex have that path baked in.

if [ "$BOOTMODE" != true ]; then
  ui_print "! Install from recovery is NOT supported"
  abort "! Please install from Magisk / KernelSU / APatch app"
fi

if [ "$API" -lt 29 ]; then
  abort "! Android 10 or newer is required (TEESimulator-RS)"
fi

check_zygisk() {
  if find /data/adb/modules /data/adb/modules_update -name "libzygisk.so" 2>/dev/null | grep -q .; then
    return 0
  fi
  if [ -d /data/adb/magisk ]; then
    ZS=$(magisk --sqlite "SELECT value FROM settings WHERE key='zygisk';")
    [ "$ZS" = "value=0" ] && abort "! Enable Zygisk (or install ZygiskNext/ReZygisk)"
  else
    abort "! ZygiskNext or ReZygisk is required"
  fi
}
check_zygisk

for CONFLICT in safetynet-fix MagiskHidePropsConf; do
  [ -d "/data/adb/modules/$CONFLICT" ] && ui_print "! $CONFLICT conflicts with this module; it is recommended to remove it"
done
[ -d /data/adb/modules/playcurl ] && ui_print "! playcurl may overwrite the fingerprint"
[ -d /data/adb/modules/tricky_store ] && [ ! -f /data/adb/modules/tricky_store/module.prop ] || \
  ui_print "! A separate tricky_store module was detected; remove it because its configuration paths conflict"

# Preserve user config across updates (same dir, since id is unchanged)
OLD=/data/adb/modules/playintegrityfix
for FILE in custom.pif.prop custom.pif.json custom.app_replace_list.txt \
            skipmatchdevice skippersistprop skipdelprop system.prop \
            webui_config.json keybox_source.json; do
  [ -f "$OLD/$FILE" ] && cp -af "$OLD/$FILE" "$MODPATH/$FILE"
done
[ -d "$OLD/system" ] && cp -afL "$OLD/system" "$MODPATH"

case "$ARCH" in
  arm64) ABI=arm64-v8a ;;
  arm)   ABI=armeabi-v7a ;;
  x64)   ABI=x86_64 ;;
  x86)   ABI=x86 ;;
  *)     abort "! Unsupported architecture: $ARCH" ;;
esac
ui_print "- ABI: $ABI"

for f in libTEESimulator.so libinject.so libsupervisor.so; do
  [ -f "$MODPATH/lib/$ABI/$f" ] || abort "! Missing $f for $ABI"
  cp -af "$MODPATH/lib/$ABI/$f" "$MODPATH/$f"
done
[ -f "$MODPATH/lib/$ABI/libcertgen.so" ] && cp -af "$MODPATH/lib/$ABI/libcertgen.so" "$MODPATH/libcertgen.so"
rm -rf "$MODPATH/lib"
mv "$MODPATH/libinject.so" "$MODPATH/inject"
mv "$MODPATH/libsupervisor.so" "$MODPATH/supervisor"
chmod 755 "$MODPATH/daemon" "$MODPATH/inject" "$MODPATH/supervisor"
[ -f "$MODPATH/libcertgen.so" ] && chmod 644 "$MODPATH/libcertgen.so"

chmod 755 "$MODPATH"/webui/*.sh "$MODPATH"/autopif.sh "$MODPATH"/bin/* 2>/dev/null

CONFIG_DIR=/data/adb/tricky_store
mkdir -p "$CONFIG_DIR"
[ -f "$CONFIG_DIR/keybox.xml" ]        || { cp -af "$MODPATH/keybox.xml" "$CONFIG_DIR/"; ui_print "- Added AOSP software keybox"; }
[ -f "$CONFIG_DIR/target.txt" ]        || cp -af "$MODPATH/target.txt" "$CONFIG_DIR/"
[ -f "$CONFIG_DIR/security_patch.txt" ] || echo "system=prop" > "$CONFIG_DIR/security_patch.txt"
[ -f "$CONFIG_DIR/hbk" ]               || head -c 32 /dev/random > "$CONFIG_DIR/hbk"
rm -f "$CONFIG_DIR/tee_status.txt"
mv "$MODPATH/keybox.xml" "$MODPATH/keybox.default.xml"
rm -f "$MODPATH/target.txt"

# Clean up leftovers both projects warn about
for pkg in com.google.android.gms com.android.vending; do
  for dir in "/data/user_de/0/$pkg" "/data/data/$pkg"; do
    [ -d "$dir" ] || continue
    for a in libinject.so classes.dex pif.prop pif.json cache/pif.prop cache/pif.json; do
      rm -f "$dir/$a"
    done
  done
done

ui_print "- Done. Open the WebUI to configure the keybox source and perform the initial fingerprint update."
