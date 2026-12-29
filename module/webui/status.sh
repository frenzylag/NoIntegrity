#!/system/bin/sh
. "${0%/*}/common.sh"

j_esc() { printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g'; }

TEE_UP=0
pidof TEESimulator >/dev/null 2>&1 && TEE_UP=1
ZYG_UP=0
find /data/adb/modules /data/adb/modules_update -name libzygisk.so 2>/dev/null | grep -q . && ZYG_UP=1

KB_FILE="$CONF/keybox.xml"
KB_MTIME=0; KB_SIZE=0; KB_SRC="unknown"
[ -f "$KB_FILE" ] && {
  KB_MTIME=$(date -r "$KB_FILE" '+%s' 2>/dev/null || echo 0)
  KB_SIZE=$(wc -c < "$KB_FILE" 2>/dev/null || echo 0)
  grep -q "Google Software Attestation" "$KB_FILE" 2>/dev/null && KB_SRC="aosp"
}
KB_SRC_CFG=""
if [ -f "$CFG" ]; then
  KB_SRC_CFG=$(sed -n 's/.*"source"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$CFG" | head -n 1)
fi
[ -n "$KB_SRC_CFG" ] && KB_SRC="$KB_SRC_CFG"
case "$KB_SRC" in
  TAKR*) KB_SRC="TAKR" ;;
  custom*) KB_SRC="manual" ;;
esac

PP=$(pifprop)
FP=""; SECPATCH=""
[ -n "$PP" ] && {
  FP=$(grep '^FINGERPRINT=' "$PP" | cut -d= -f2-)
  SECPATCH=$(grep '^SECURITY_PATCH=' "$PP" | cut -d= -f2-)
}
FP_MTIME=0
[ -n "$PP" ] && FP_MTIME=$(date -r "$PP" '+%s' 2>/dev/null || echo 0)

printf '{'
printf '"tee_running":%s,' "$TEE_UP"
printf '"zygisk_present":%s,' "$ZYG_UP"
printf '"keybox_source":"%s",' "$(j_esc "$KB_SRC")"
printf '"keybox_size":%s,' "$KB_SIZE"
printf '"keybox_mtime":%s,' "$KB_MTIME"
printf '"fingerprint":"%s",' "$(j_esc "$FP")"
printf '"fingerprint_mtime":%s,' "$FP_MTIME"
printf '"security_patch":"%s",' "$(j_esc "$SECPATCH")"
printf '"module_version":"%s"' "$(j_esc "$(grep '^version=' "$MODDIR/module.prop" | cut -d= -f2-)")"
printf '}\n'
