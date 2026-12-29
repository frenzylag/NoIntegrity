#!/system/bin/sh
# Keybox check: expiry (every run) and Google revocation (every 24 h).
# $1 = force — check revocation right now.
. "${0%/*}/common.sh"
KB="$CONF/keybox.xml"
STATE="$CONF/kbcheck.state"      # md5 + time of last successful revocation check + result
NOTIFIED="$CONF/kbcheck.notified"
W="$CONF/.kbcheck.$$"
URL="https://android.googleapis.com/attestation/status"
DAY=86400
NOW=$(date +%s)

out() { printf '{"state":"%s","expires":%s,"revocation":"%s","checked":%s}\n' "$1" "${2:-0}" "${3:-unknown}" "${4:-0}"; }

notify() { # $1=type $2=title $3=text; no more than once a day
  last=$(sed -n "s/^$MD5:$1=//p" "$NOTIFIED" 2>/dev/null | tail -n 1)
  [ -n "$last" ] && [ $((NOW - last)) -lt $DAY ] && return 0
  c="cmd notification post -S bigtext -t '$2' ni_kb_$1 '$3'"
  if su -lp 2000 -c "$c" >/dev/null 2>&1 || su 2000 -c "$c" >/dev/null 2>&1 || sh -c "$c" >/dev/null 2>&1; then
    echo "$MD5:$1=$NOW" >> "$NOTIFIED"
    log "kbcheck: notification sent ($1)"
  else
    log "kbcheck: notification failed ($1)"
  fi
}

fetch() {
  c=$(find_curl) || return 1
  host=android.googleapis.com
  res=$(resolve_host $host) && set -- --resolve "$host:443:${res%% *}" || set --
  for ca in "--cacert $MODDIR/bin/cacert.pem" "--capath /apex/com.android.conscrypt/cacerts" "--capath /system/etc/security/cacerts"; do
    "$c" "$@" $ca -fsSL --connect-timeout 10 --max-time 60 -H "Cache-Control: no-cache" "$URL" -o "$W.json" 2>>"$LOG" && return 0
  done
  return 1
}

[ -s "$KB" ] || { out none; exit 0; }
# the standard AOSP keybox is not real — do not check it
cmp -s "$KB" "$MODDIR/keybox.default.xml" && { out aosp; exit 0; }
MD5=$(md5sum "$KB" | cut -d' ' -f1)
trap 'rm -f "$W".*' EXIT

# each PEM certificate -> a separate base64 file
tr -d '\r' < "$KB" | sed 's/-----BEGIN CERTIFICATE-----/\n&\n/g; s/-----END CERTIFICATE-----/\n&\n/g' |
  awk -v p="$W." '/-----BEGIN CERTIFICATE-----/ { f = p (++i) ".b64"; on = 1; next }
    /-----END CERTIFICATE-----/ { on = 0; close(f); next }
    on { gsub(/[ \t]/, ""); if (length($0)) print > f }'

for f in "$W".*.b64; do
  [ -f "$f" ] && base64 -d "$f" 2>/dev/null | od -An -v -tu1 | awk -f "$MODDIR/webui/x509.awk"
done > "$W.certs"
[ -s "$W.certs" ] || { log "kbcheck: cannot parse certificates"; out error; exit 1; }

# exclude self-signed roots from the expiry check: they are trusted by key
EXP=$(awk '$3 == 0 && (m == "" || $2 < m) { m = $2 } END { printf "%.0f", m }' "$W.certs")

RU=$(get_lang)
if [ "$EXP" -gt 0 ] && [ "$EXP" -le "$NOW" ]; then
  if [ "$RU" = ru ]; then notify expired "Keybox истёк" "Срок действия keybox закончился. Замените его в NoIntegrity."
  else notify expired "Keybox expired" "Your keybox has expired. Replace it in NoIntegrity."; fi
elif [ "$EXP" -gt 0 ] && [ $((EXP - NOW)) -le $((DAY + 3600)) ]; then
  if [ "$RU" = ru ]; then notify soon "Keybox скоро истечёт" "До истечения keybox меньше суток. Замените его в NoIntegrity."
  else notify soon "Keybox expires soon" "Your keybox expires in less than a day. Replace it in NoIntegrity."; fi
fi

OLD_MD5=""; CHECKED=0; REV=unknown
[ -f "$STATE" ] && read -r OLD_MD5 CHECKED REV < "$STATE"
[ "$OLD_MD5" = "$MD5" ] || { CHECKED=0; REV=unknown; }

if [ "$1" = force ] || [ $((NOW - CHECKED)) -ge $DAY ] || [ "$CHECKED" -gt "$NOW" ]; then
  if fetch && grep -q '"entries"' "$W.json"; then
    tr -d ' \t\r\n' < "$W.json" | tr 'A-F' 'a-f' > "$W.flat"
    REV=ok
    while read -r serial _; do
      if grep -qF "\"$serial\":{" "$W.flat"; then
        REV=revoked; log "kbcheck: serial $serial is in Google status list"
      fi
    done < "$W.certs"
    CHECKED=$NOW
    echo "$MD5 $CHECKED $REV" > "$STATE"
    log "kbcheck: revocation=$REV"
  else
    log "kbcheck: cannot fetch status list, will retry later"
    [ "$1" = force ] && REV=unknown
  fi
fi

if [ "$REV" = revoked ]; then
  if [ "$RU" = ru ]; then notify revoked "Keybox отозван" "Google отозвал или приостановил keybox. Замените его в NoIntegrity."
  else notify revoked "Keybox revoked" "Google revoked or suspended your keybox. Replace it in NoIntegrity."; fi
fi

ST=ok
[ "$EXP" -gt 0 ] && [ $((EXP - NOW)) -le $((DAY + 3600)) ] && ST=soon
[ "$EXP" -gt 0 ] && [ "$EXP" -le "$NOW" ] && ST=expired
[ "$REV" = revoked ] && ST=revoked
out "$ST" "$EXP" "$REV" "$CHECKED"
