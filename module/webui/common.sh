MODDIR=/data/adb/modules/playintegrityfix
CONF=/data/adb/tricky_store
CFG="$MODDIR/webui_config.json"
LOG="$MODDIR/webui/run.log"
log() { echo "$(date '+%F %T') $*" >> "$LOG"; }
pifprop() {
  [ -f /data/adb/pif.prop ] && { echo /data/adb/pif.prop; return; }
  [ -f "$MODDIR/pif.prop" ] && { echo "$MODDIR/pif.prop"; return; }
  echo ""
}

get_lang() {
  _lang="en"
  [ -f "$CFG" ] && _lang=$(sed -n 's/.*"lang"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$CFG" | head -n 1)
  [ "$_lang" = "ru" ] || _lang="en"
  printf '%s' "$_lang"
}
tr_msg() {
  _lang=$(get_lang)
  _key="$1"
  case "$_key:$_lang" in
    import_size:ru) echo "Файл больше 1 МБ" ;;
    import_root:ru) echo "Не найден элемент AndroidAttestation" ;;
    import_key:ru) echo "Не найден элемент Key с атрибутом algorithm" ;;
    import_cert:ru) echo "Не найден сертификат PEM" ;;
    import_decode:ru) echo "Не удалось декодировать base64" ;;
    import_empty:ru) echo "Пустой файл импорта" ;;
    import_write:ru) echo "Не удалось записать временный keybox" ;;
    import_backup:ru) echo "Не удалось создать резервную копию keybox" ;;
    import_install:ru) echo "Не удалось установить keybox" ;;
    import_ok:ru) echo "Keybox импортирован из файла" ;;
    empty_package:ru) echo "Пустое имя пакета" ;;
    bad_mode:ru) echo "Неизвестный режим" ;;
    bad_package:ru) echo "Некорректное имя пакета" ;;
    bad_base64:ru) echo "Пустые или некорректные данные base64" ;;
    unknown_field:ru) echo "Неизвестное поле" ;;
    update_fp_failed:ru) echo "Не удалось обновить fingerprint, см. логи" ;;
    empty_package:en) echo "Package name is empty" ;;
    bad_mode:en) echo "Unknown mode" ;;
    bad_package:en) echo "Invalid package name" ;;
    bad_base64:en) echo "Empty or invalid base64 data" ;;
    unknown_field:en) echo "Unknown field" ;;
    update_fp_failed:en) echo "Fingerprint update failed; see logs" ;;
    empty_logs:ru) echo "(пока пусто)" ;;
    empty_logs:en) echo "(empty)" ;;
    config_failed:ru) echo "Не удалось сохранить настройки языка" ;;
    config_failed:en) echo "Could not save language settings" ;;
    no_url:ru) echo "Не указан URL" ;;
    bad_url:ru) echo "URL должен начинаться с http(s)" ;;
    download_failed:ru) echo "Не удалось скачать файл (сеть/TLS/HTTP), см. лог" ;;
    invalid_download:ru) echo "Скачанный файл не похож на keybox.xml (HTML/ошибка сервера), см. лог" ;;
    unknown_mode:ru) echo "Неизвестная команда" ;;
    unknown_mode:en) echo "Unknown command" ;;
    no_url:en) echo "URL is missing" ;;
    bad_url:en) echo "URL must use http(s)" ;;
    download_failed:en) echo "Download failed (network/TLS/HTTP); see log" ;;
    invalid_download:en) echo "Downloaded file is not a keybox.xml (HTML/server error); see log" ;;
    import_size:en) echo "File is larger than 1 MB" ;;
    import_root:en) echo "AndroidAttestation element not found" ;;
    import_key:en) echo "Key element with algorithm attribute not found" ;;
    import_cert:en) echo "No PEM certificate block found" ;;
    import_decode:en) echo "Base64 decoding failed" ;;
    import_empty:en) echo "Import file is empty" ;;
    import_write:en) echo "Could not write temporary keybox" ;;
    import_backup:en) echo "Could not back up the current keybox" ;;
    import_install:en) echo "Could not install keybox" ;;
    import_ok:en) echo "Keybox imported from file" ;;
    *) echo "Operation failed" ;;
  esac
}

find_curl() {
  _self="${0%/*}"
  for c in "$MODDIR/bin/curl-aarch64" "$MODDIR/bin/curl" \
           "$_self/../bin/curl-aarch64" "$_self/bin/curl-aarch64"; do
    [ -f "$c" ] || continue
    if [ ! -x "$c" ]; then
      chmod 755 "$c" 2>/dev/null && log "keybox: fixed exec bit on $c"
    fi
    if [ -x "$c" ]; then printf '%s' "$c"; return 0; fi
    if cp -f "$c" /data/local/tmp/curl-aarch64 2>/dev/null && chmod 755 /data/local/tmp/curl-aarch64 2>/dev/null; then
      log "keybox: $c not executable, using /data/local/tmp copy"
      printf '%s' /data/local/tmp/curl-aarch64; return 0
    fi
  done
  command -v curl >/dev/null 2>&1 && { command -v curl; return 0; }
  return 1
}

resolve_host() {
  _h="$1"
  _ip=$(ping -c 1 -W 2 "$_h" 2>/dev/null | sed -n 's/^[^(]*(\([0-9][0-9.]*\)).*/\1/p' | head -n 1)
  if [ -n "$_ip" ]; then printf '%s ping' "$_ip"; return 0; fi
  _bb=""
  for _c in /data/adb/ksu/bin/busybox /data/adb/magisk/busybox /system/bin/busybox; do
    [ -x "$_c" ] && { _bb="$_c"; break; }
  done
  [ -n "$_bb" ] || return 1
  for _d in $(getprop net.dns1) $(getprop net.dns2) 1.1.1.1 8.8.8.8; do
    [ -n "$_d" ] || continue
    _ip=$("$_bb" nslookup "$_h" "$_d" 2>/dev/null | sed -n 's/^[[:space:]]*Address:[[:space:]]*\([0-9][0-9.]*\)[[:space:]]*$/\1/p' | tail -n 1)
    [ -n "$_ip" ] && { printf '%s nslookup:%s' "$_ip" "$_d"; return 0; }
  done
  return 1
}

