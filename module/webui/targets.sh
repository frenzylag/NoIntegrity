#!/system/bin/sh
. "${0%/*}/common.sh"
CMD="$1"
T="$CONF/target.txt"

jesc() { printf '%s' "$1" | sed 's/\\/\\\\/g;s/"/\\"/g;s/	/\\t/g'; }

case "$CMD" in
  get)
    printf '['
    FIRST=1
    while IFS= read -r line || [ -n "$line" ]; do
      [ $FIRST -eq 0 ] && printf ','
      FIRST=0
      printf '"%s"' "$(jesc "$line")"
    done < "$T"
    if [ -s "$T" ] && [ "$(tail -c 1 "$T" | wc -l | tr -d ' ')" -gt 0 ]; then
      [ $FIRST -eq 0 ] && printf ','
      printf '""'
    fi
    printf ']\n' 
    ;;
  set)
    # $2 = base64 of the complete target.txt content; retain comments and blank lines.
    if ! printf '%s' "$2" | base64 -d > "$T.new" 2>/dev/null; then
      rm -f "$T.new"
      printf '{"ok":false,"error":"%s"}\n' "$(tr_msg bad_base64)"
      exit 1
    fi
    mv -f "$T.new" "$T" && chmod 600 "$T" 2>/dev/null
    log "targets: updated ($(wc -l < "$T") lines)"
    echo '{"ok":true}'
    ;;
  *) printf '{"ok":false,"error":"%s"}\n' "$(tr_msg unknown_mode)" ;;
esac
