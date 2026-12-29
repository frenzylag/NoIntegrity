#!/system/bin/sh
# Force-stop Play Store and DroidGuard (based on killpi.sh by osm0sis)
. "${0%/*}/common.sh"

if [ "$(id -u)" != "0" ]; then
  echo '{"ok":false}'
  exit 1
fi

am force-stop com.android.vending >/dev/null 2>&1
for p in com.google.android.gms.unstable com.android.vending; do
  killall "$p" >/dev/null 2>&1
done
sleep 1

# Play Store must not stay alive; the system may immediately restart DroidGuard
if pidof com.android.vending >/dev/null 2>&1; then
  log "killps: com.android.vending still running"
  echo '{"ok":false}'
else
  log "killps: Play Store and DroidGuard stopped"
  echo '{"ok":true}'
fi
