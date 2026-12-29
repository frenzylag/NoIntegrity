#!/system/bin/sh
. "${0%/*}/common.sh"
cd "$MODDIR" || exit 1

{
  echo "== $(date '+%F %T') autopif.sh =="
  sh autopif.sh 2>&1
} >> "$LOG" 2>&1
RC=$?

PP=$(pifprop)
if [ $RC -ne 0 ] || [ -z "$PP" ]; then
  log "update_fp: autopif failed (rc=$RC)"
  printf '{"ok":false,"error":"%s"}\n' "$(tr_msg update_fp_failed)"
  exit 1
fi

SECURITY_PATCH=$(grep '^SECURITY_PATCH=' "$PP" | cut -d= -f2-)
SHORT=$(echo "$SECURITY_PATCH" | awk -F- '{print $1 $2}')

# TEESimulator-RS has its own security_patch.txt format (system=/boot=/vendor=),
# unrelated to the classic-TrickyStore format autopif.sh's own sync logic writes.
# Re-write it ourselves so the two stay consistent.
TS_SECPAT="$CONF/security_patch.txt"
SYSMODE="$SHORT"
[ -f "$TS_SECPAT" ] && grep -q '^system=prop' "$TS_SECPAT" && SYSMODE="prop"
if [ -n "$SECURITY_PATCH" ]; then
  {
    echo "system=$SYSMODE"
    echo "boot=$SECURITY_PATCH"
    echo "vendor=$SECURITY_PATCH"
  } > "$TS_SECPAT"
  log "update_fp: synced security_patch.txt (system=$SYSMODE, boot/vendor=$SECURITY_PATCH)"
fi

sh "$MODDIR/killpi.sh" >> "$LOG" 2>&1 || true
log "update_fp: done, FP=$(grep '^FINGERPRINT=' "$PP" | cut -d= -f2-)"
echo "{\"ok\":true,\"fingerprint\":\"$(grep '^FINGERPRINT=' "$PP" | cut -d= -f2- | sed 's/\\/\\\\/g;s/"/\\"/g')\",\"security_patch\":\"$SECURITY_PATCH\"}"
