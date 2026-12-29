#!/system/bin/sh
. "${0%/*}/common.sh"
N="${1:-200}"
[ -f "$LOG" ] && tail -n "$N" "$LOG" || printf '%s\n' "$(tr_msg empty_logs)"
