#!/system/bin/sh
. "${0%/*}/common.sh"
MODE="$1"; URL="$2"; LABEL="$3"
KB="$CONF/keybox.xml"
TMP="$CONF/keybox.tmp"
UA="Mozilla/5.0 (Linux; Android 14; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Mobile Safari/537.36"

jesc() { printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g'; }
err()  { printf '{"ok":false,"error":"%s"}\n' "$(jesc "$1")"; }

save_source() {
  _lang=$(get_lang)
  printf '{"source":"%s","url":"%s","updated":%s,"lang":"%s","expires":""}\n' \
    "$(jesc "$1")" "$(jesc "$2")" "$(date +%s)" "$_lang" > "$CFG.tmp" && mv -f "$CFG.tmp" "$CFG"
  sh "$MODDIR/webui/check_keybox.sh" force </dev/null >/dev/null 2>&1 &
}

code_hint() {
  case "$1" in
    0) echo "ok" ;;
    6) echo "DNS" ;;
    7) echo "no connection" ;;
    22) echo "HTTP code" ;;
    28) echo "timeout" ;;
    35|51|53|58|59|60|77|80|83|90|91) echo "TLS/certificate" ;;
    *) echo "curl error $1" ;;
  esac
}

download() {
  _url="$1"; _out="$2"; _rc=1
  _c="$(find_curl)"
  _host=$(printf '%s' "$_url" | sed -n 's|^[A-Za-z][A-Za-z0-9+.-]*://\([^/:?#]*\).*|\1|p')
  _ip=""; _how=""
  if [ -n "$_host" ]; then
    _res=$(resolve_host "$_host")
    if [ -n "$_res" ]; then
      _ip=${_res%% *}
      _how=${_res#* }
      log "keybox: dns $_host -> $_ip ($_how)"
    fi
  fi
  _ca="$MODDIR/bin/cacert.pem"
  [ -f "$_ca" ] || _ca="${0%/*}/../bin/cacert.pem"
  [ -f "$_ca" ] || _ca=""

  if [ -n "$_c" ]; then
    log "keybox: downloader=$_c"
    _fetch() {
      "$_c" "$@" -fL --http1.1 --tlsv1.2 --connect-timeout 10 --max-time 90 \
        --retry 2 --retry-delay 1 -A "$UA" -e "https://keybox.kowx712.cc/" \
        "$_url" -o "$_out" 2>>"$LOG"
    }
    set --
    [ -n "$_ip" ] && set -- --resolve "$_host:443:$_ip"

    if [ -n "$_ca" ]; then
      log "keybox: attempt 1: --cacert $_ca"
      _fetch "$@" --cacert "$_ca"; _rc=$?
    else
      _rc=60
      log "keybox: cacert.pem not found, skipping attempt 1"
    fi

    if [ "$_rc" -ne 0 ]; then
      log "keybox: attempt 2: --capath /apex/com.android.conscrypt/cacerts + /system/etc/security/cacerts"
      _fetch "$@" --capath /apex/com.android.conscrypt/cacerts --capath /system/etc/security/cacerts; _rc=$?
    fi

    if [ "$_rc" -ne 0 ] && [ "$LABEL" != auto ]; then
      case "$_rc" in
        35|51|58|59|60|77|80|83|90|91)
          log "keybox: attempt 3: --insecure (chain did not verify, downloading without TLS validation; XML validator will check integrity)"
          _fetch "$@" -k; _rc=$? ;;
      esac
    fi

    if [ "$_rc" -eq 0 ] && [ -s "$_out" ]; then
      log "keybox: ok ($(wc -c < "$_out" | tr -d ' ') bytes)"
      return 0
    fi
    log "keybox: transport failed, curl exit=$_rc ($(code_hint "$_rc"))"
    return 1
  fi

  log "keybox: curl not found, falling back to busybox wget (limited TLS, likely to fail)"
  BB=/data/adb/ksu/bin/busybox
  [ -x "$BB" ] || BB=/data/adb/magisk/busybox
  if [ -x "$BB" ]; then
    "$BB" wget -q -T 30 -U "$UA" -O "$_out" "$_url" 2>>"$LOG"
  else
    wget -q -T 30 -U "$UA" -O "$_out" "$_url" 2>>"$LOG"
  fi
  _rc=$?
  [ "$_rc" -eq 0 ] && [ -s "$_out" ] && return 0
  return 1
}

# keybox valid if it's XML-ish and has an attestation/keybox root, not an HTML error page
valid_kb() {
  _f="$1"
  [ -s "$_f" ] || return 1
  [ "$(wc -c < "$_f")" -gt 100 ] || return 1
  head -c 400 "$_f" | grep -qi "<html" && return 1
  grep -qE "<(AndroidAttestation|Keybox|KeyBox|Attestation)" "$_f" || return 1
  return 0
}

case "$MODE" in
  import)
    IMPORT_B64="${2:-/data/local/tmp/keybox.import}"
    IMPORT_TMP="$CONF/keybox.xml.tmp"
    if [ ! -s "$IMPORT_B64" ]; then
      log "keybox: import failed: empty input"
      err "$(tr_msg import_empty)"; exit 1
    fi
    B64_SIZE=$(wc -c < "$IMPORT_B64" | tr -d ' ')
    if [ "$B64_SIZE" -gt 1398104 ]; then
      rm -f "$IMPORT_B64"
      log "keybox: import failed: encoded input exceeds limit"
      err "$(tr_msg import_size)"; exit 1
    fi
    rm -f "$IMPORT_TMP"
    if ! base64 -d "$IMPORT_B64" > "$IMPORT_TMP" 2>/dev/null; then
      rm -f "$IMPORT_B64" "$IMPORT_TMP"
      log "keybox: import failed: base64 decode"
      err "$(tr_msg import_decode)"; exit 1
    fi
    rm -f "$IMPORT_B64"
    SIZE=$(wc -c < "$IMPORT_TMP" | tr -d ' ')
    if [ "$SIZE" -eq 0 ]; then
      rm -f "$IMPORT_TMP"
      log "keybox: import failed: empty decoded file"
      err "$(tr_msg import_empty)"; exit 1
    fi
    if [ "$SIZE" -gt 1048576 ]; then
      rm -f "$IMPORT_TMP"
      log "keybox: import failed: file exceeds 1 MiB ($SIZE bytes)"
      err "$(tr_msg import_size)"; exit 1
    fi
    if ! grep -Eq '<([[:alnum:]_:-]+:)?AndroidAttestation([[:space:]>])' "$IMPORT_TMP"; then
      rm -f "$IMPORT_TMP"
      log "keybox: import failed: AndroidAttestation element missing"
      err "$(tr_msg import_root)"; exit 1
    fi
    if ! grep -Eq '<([[:alnum:]_:-]+:)?Key[[:space:]][^>]*algorithm[[:space:]]*=' "$IMPORT_TMP"; then
      rm -f "$IMPORT_TMP"
      log "keybox: import failed: Key algorithm attribute missing"
      err "$(tr_msg import_key)"; exit 1
    fi
    if ! grep -q -- '-----BEGIN CERTIFICATE-----' "$IMPORT_TMP"; then
      rm -f "$IMPORT_TMP"
      log "keybox: import failed: PEM certificate missing"
      err "$(tr_msg import_cert)"; exit 1
    fi
    chmod 600 "$IMPORT_TMP"
    if [ -f "$KB" ] && ! cp -af "$KB" "$CONF/keybox.bak"; then
      rm -f "$IMPORT_TMP"
      log "keybox: import failed: backup copy"
      err "$(tr_msg import_backup)"; exit 1
    fi
    if ! mv -f "$IMPORT_TMP" "$KB"; then
      rm -f "$IMPORT_TMP"
      log "keybox: import failed: atomic replace"
      err "$(tr_msg import_install)"; exit 1
    fi
    chmod 600 "$KB"
    save_source file ""
    log "keybox: imported from file ($SIZE bytes)"
    printf '{"ok":true,"message":"%s"}\n' "$(jesc "$(tr_msg import_ok)")"
    ;;
  aosp)
    cp -af "$CONF/keybox.xml" "$CONF/keybox.bak" 2>/dev/null
    cp -af "$MODDIR/keybox.default.xml" "$KB"
    chmod 600 "$KB"
    save_source aosp ""
    log "keybox: reverted to AOSP default"
    echo '{"ok":true}'
    ;;
  url)
    [ -n "$URL" ] || { err "$(tr_msg no_url)"; exit 1; }
    case "$URL" in
      http://*|https://*) ;;
      *) err "$(tr_msg bad_url)"; exit 1 ;;
    esac
    log "keybox: request url=$URL label=${LABEL:-custom}"
    rm -f "$TMP"
    if ! download "$URL" "$TMP"; then
      rm -f "$TMP"
      log "keybox: transport failed for $URL"
      err "$(tr_msg download_failed)"
      exit 1
    fi
    if ! valid_kb "$TMP"; then
      log "keybox: invalid content from $URL ($(wc -c < "$TMP" 2>/dev/null) bytes)"
      rm -f "$TMP"
      err "$(tr_msg invalid_download)"
      exit 1
    fi
    if cmp -s "$TMP" "$KB"; then
      rm -f "$TMP"
      log "keybox: unchanged"
      echo '{"ok":true}'
      exit 0
    fi
    cp -af "$KB" "$CONF/keybox.bak" 2>/dev/null
    mv -f "$TMP" "$KB"
    chmod 600 "$KB"
    _source="manual"
    case "$LABEL" in TAKR*) _source="TAKR" ;; auto) _source="auto" ;; esac
    save_source "$_source" "$URL"
    log "keybox: updated from $URL (${LABEL:-custom})"
    echo '{"ok":true}'
    ;;
  *)
    err "$(tr_msg unknown_mode)"
    ;;
esac
