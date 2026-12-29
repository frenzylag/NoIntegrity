#!/system/bin/sh
CONFIG_DIR=/data/adb/tricky_store

# TEESimulator
for pid in $(pidof TEESimulator) $(pidof supervisor) $(pidof daemon); do
  kill -9 "$pid" 2>/dev/null
done
rm -rf "$CONFIG_DIR/persistent_keys"
rm -f "$CONFIG_DIR/tee_status.txt" "$CONFIG_DIR/boot_hash.bin" "$CONFIG_DIR/boot_key.bin"
rm -f "$CONFIG_DIR/security_patch.txt" "$CONFIG_DIR/security_patch.txt.next" "$CONFIG_DIR/last_bulletin_fetch.json"
rm -rf /data/media/0/TEESimulator
rm -f "$CONFIG_DIR"/kbcheck.* "$CONFIG_DIR"/auto.conf

# the libcertgen shim dir, only if we're the ones who created it (no real module.prop inside)
[ -f /data/adb/modules/tricky_store/module.prop ] || rm -rf /data/adb/modules/tricky_store

rm -f /data/adb/pif.prop

# PlayIntegrityFork (LeafOS gmscompat prop)
if [ -f /data/system/gms_certified_props.json ]; then
  resetprop -p --delete persist.sys.spoof.gms
  resetprop -c $(resetprop -Z persist.sys.spoof.gms) >/dev/null 2>&1 || true
fi
resetprop -c >/dev/null 2>&1 || true

rm -f /data/data/com.google.android.gms/cache/pif.prop /data/data/com.google.android.gms/pif.prop \
      /data/data/com.google.android.gms/cache/pif.json /data/data/com.google.android.gms/pif.json
