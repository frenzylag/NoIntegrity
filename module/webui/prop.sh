#!/system/bin/sh
. "${0%/*}/common.sh"
CMD="$1"; KEY="$2"; VAL="$3"
FIELDS="spoofBuild spoofProps spoofProvider spoofSignature spoofVendingBuild spoofVendingSdk DEBUG"

PIF=/data/adb/pif.prop
ensure_prop() { [ -f "$PIF" ] || cp -af "$MODDIR/pif.prop" "$PIF"; }

case "$CMD" in
  get)
    PP=$(pifprop)
    printf '{'
    FIRST=1
    for F in $FIELDS; do
      [ $FIRST -eq 0 ] && printf ','
      FIRST=0
      V=0
      [ -n "$PP" ] && V=$(grep "^$F=" "$PP" | cut -d= -f2-)
      printf '"%s":"%s"' "$F" "$(printf '%s' "$V" | sed 's/\\/\\\\/g;s/"/\\"/g')"
    done
    printf '}\n'
    ;;
  set)
    case " $FIELDS " in *" $KEY "*) ;; *) printf '{"ok":false,"error":"%s"}\n' "$(tr_msg unknown_field)"; exit 1;; esac
    ensure_prop
    PP="$PIF"
    [ "$VAL" = 1 ] && VAL=true || VAL=false
    if grep -q "^$KEY=" "$PP"; then
      sed -i "s/^$KEY=.*/$KEY=$VAL/" "$PP"
    else
      echo "$KEY=$VAL" >> "$PP"
    fi
    log "prop: $KEY=$VAL"
    echo '{"ok":true}'
    ;;
  *) printf '{"ok":false,"error":"%s"}\n' "$(tr_msg unknown_mode)" ;;
esac
