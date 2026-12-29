#!/system/bin/sh
MODDIR="${0%/*}"

if [ -z "$MMRL" ] && [ -n "$MAGISKTMP$KSU$APATCH" ]; then
  pm path io.github.a13e300.ksuwebui >/dev/null 2>&1 && {
    am start -n "io.github.a13e300.ksuwebui/.WebUIActivity" -e id "playintegrityfix"
    exit 0
  }
  pm path com.dergoogler.mmrl.wx >/dev/null 2>&1 && {
    am start -n "com.dergoogler.mmrl.wx/.ui.activity.webui.WebUIActivity" -e MOD_ID "playintegrityfix"
    exit 0
  }
fi

# No WebUI app found: do a CLI update instead (fingerprint only, keep current keybox).
echo "WebUI app not found. Updating the fingerprint from the console."
sh "$MODDIR/webui/update_fp.sh"
