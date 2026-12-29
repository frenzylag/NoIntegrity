#!/system/bin/sh
. "${0%/*}/common.sh"
CMD="$1"
case "$CMD" in
  get) printf '{"lang":"%s"}\n' "$(get_lang)" ;;
  set)
    LANG="$2"
    [ "$LANG" = "ru" ] || LANG="en"
    SRC="unknown"; URL=""; UPDATED=0; EXPIRES=""
    if [ -f "$CFG" ]; then
      SRC=$(sed -n 's/.*"source"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$CFG" | head -n 1)
      URL=$(sed -n 's/.*"url"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$CFG" | head -n 1)
      UPDATED=$(sed -n 's/.*"updated"[[:space:]]*:[[:space:]]*\([0-9][0-9]*\).*/\1/p' "$CFG" | head -n 1)
      EXPIRES=$(sed -n 's/.*"expires"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$CFG" | head -n 1)
    fi
    [ -n "$SRC" ] || SRC="unknown"
    [ -n "$UPDATED" ] || UPDATED=0
    printf '{"source":"%s","url":"%s","updated":%s,"lang":"%s","expires":"%s"}\n' "$SRC" "$URL" "$UPDATED" "$LANG" "$EXPIRES" > "$CFG.tmp" &&
      mv -f "$CFG.tmp" "$CFG" && printf '{"ok":true,"lang":"%s"}\n' "$LANG" || printf '{"ok":false,"error":"%s"}\n' "$(tr_msg config_failed)"
    ;;
  *) printf '{"ok":false,"error":"unknown command"}\n' ;;
esac
