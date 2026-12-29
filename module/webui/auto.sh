#!/system/bin/sh
# Auto Integrity: keybox once a day, fingerprint every 1-7 days.
# get | set on <0|1> | set days <1-7> | run
. "${0%/*}/common.sh"
export PATH="$PATH:/data/adb/ksu/bin:/data/adb/ap/bin:/data/adb/magisk"
AUTO_URL="https://raw.githubusercontent.com/frenzylag/nointegritykeybox/refs/heads/main/keybox.xml"
ACONF="$CONF/auto.conf"
LOCK=/dev/.ni_auto.lock
DAY=86400

val() { v=$(sed -n "s/^$1=\([0-9][0-9]*\)$/\1/p" "$ACONF" 2>/dev/null | tail -n 1); echo "${v:-$2}"; }
put() {
  { grep -v "^$1=" "$ACONF" 2>/dev/null; echo "$1=$2"; } > "$ACONF.tmp.$$" && mv -f "$ACONF.tmp.$$" "$ACONF"
}
due() { now=$(date +%s); [ $((now - $1)) -ge "$2" ] || [ "$1" -gt "$now" ]; }

case "$1" in
  get)
    printf '{"on":%s,"days":%s,"kb":%s,"fp":%s}\n' "$(val ON 0)" "$(val DAYS 3)" "$(val LAST_KB 0)" "$(val LAST_FP 0)" ;;
  set)
    case "$2:$3" in
      on:[01]) put ON "$3"; log "auto: enabled=$3" ;;
      days:[1-7]) put DAYS "$3"; log "auto: fingerprint every $3 day(s)" ;;
      *) echo '{"ok":false}'; exit 1 ;;
    esac
    echo '{"ok":true}' ;;
  run)
    [ "$(val ON 0)" = 1 ] || exit 0
    mkdir "$LOCK" 2>/dev/null || exit 0
    trap 'rmdir "$LOCK"' EXIT
    if due "$(val LAST_KB 0)" $DAY; then
      if sh "$MODDIR/webui/update_keybox.sh" url "$AUTO_URL" auto | grep -q '"ok":true'; then
        put LAST_KB "$(date +%s)"
      else
        log "auto: keybox update failed, will retry"
      fi
    fi
    if due "$(val LAST_FP 0)" $(($(val DAYS 3) * DAY)); then
      if sh "$MODDIR/webui/update_fp.sh" | grep -q '"ok":true'; then
        put LAST_FP "$(date +%s)"
      else
        log "auto: fingerprint update failed, will retry"
      fi
    fi ;;
esac
