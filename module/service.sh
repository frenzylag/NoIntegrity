MODDIR=${0%/*}
cd "$MODDIR"
. "$MODDIR/common_func.sh"

# TEESimulator's own binaries look for libcertgen.so under modules/tricky_store/.
# We ship it under our own (playintegrityfix) dir, so point a shim there.
TS=/data/adb/modules/tricky_store
if [ -f "$MODDIR/libcertgen.so" ] && [ ! -e "$TS/libcertgen.so" ]; then
  mkdir -p "$TS"
  ln -sf "$MODDIR/libcertgen.so" "$TS/libcertgen.so"
fi

# --- TEESimulator-RS daemon ---
./supervisor ./daemon "$MODDIR" &

# --- Keybox watchdog: expiry every hour, revocation every 24 h ---
(
  until [ "$(getprop sys.boot_completed)" = "1" ]; do sleep 5; done
  sleep 60
  while true; do
    sh "$MODDIR/webui/check_keybox.sh" >/dev/null 2>&1
    sh "$MODDIR/webui/auto.sh" run >/dev/null 2>&1
    sleep 3600
  done
) &

# --- PlayIntegrityFork sensitive props (from osm0sis service.sh) ---
resetprop_if_match ro.boot.mode recovery unknown
resetprop_if_match ro.bootmode recovery unknown
resetprop_if_match vendor.boot.mode recovery unknown

resetprop_if_diff ro.boot.selinux enforcing
[ -f "$MODDIR/skipdelprop" ] || delprop_if_exist ro.build.selinux
if [ "$(toybox cat /sys/fs/selinux/enforce)" = "0" ]; then
  chmod 640 /sys/fs/selinux/enforce
  chmod 440 /sys/fs/selinux/policy
fi

(
  until [ "$(getprop sys.boot_completed)" = "1" ]; do sleep 1; done

  resetprop_if_diff ro.secureboot.lockstate locked
  resetprop_if_diff ro.boot.flash.locked 1
  resetprop_if_diff ro.boot.realme.lockstate 1
  resetprop_if_diff ro.boot.vbmeta.device_state locked
  resetprop_if_diff vendor.boot.verifiedbootstate green
  resetprop_if_diff ro.boot.verifiedbootstate green
  resetprop_if_diff ro.boot.veritymode enforcing
  resetprop_if_diff vendor.boot.vbmeta.device_state locked
  resetprop_if_diff sys.oem_unlock_allowed 0
  resetprop --compact >/dev/null 2>&1 || true

  # clear logd size overrides (TEESimulator's)
  setprop persist.logd.size ""
  setprop persist.logd.size.crash ""
  setprop persist.logd.size.system ""
  setprop persist.logd.size.main ""
) &
