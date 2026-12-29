# shellcheck shell=sh
# NoIntegrity = TEESimulator-RS (JingMatrix/Enginex0) + PlayIntegrityFix inject-s (KOWX712)
# id stays "playintegrityfix": PIF's zygisk .so and classes.dex have that path baked in.

if [ "$BOOTMODE" != true ]; then
  ui_print "! Install from recovery is NOT supported"
  abort "! Please install from Magisk / KernelSU / APatch app"
fi

if [ "$API" -lt 29 ]; then
  abort "! Android 10 or newer is required (TEESimulator-RS)"
fi

check_zygisk() {
  if find /data/adb/modules /data/adb/modules_update -name "libzygisk.so" 2>/dev/null | grep -q .; then
    return 0
  fi
  if [ -d /data/adb/magisk ]; then
    ZS=$(magisk --sqlite "SELECT value FROM settings WHERE key='zygisk';")
    [ "$ZS" = "value=0" ] && abort "! Enable Zygisk (or install ZygiskNext/ReZygisk)"
  else
    abort "! ZygiskNext or ReZygisk is required"
  fi
}
check_zygisk

for CONFLICT in safetynet-fix MagiskHidePropsConf; do
  [ -d "/data/adb/modules/$CONFLICT" ] && ui_print "! $CONFLICT conflicts with this module; it is recommended to remove it"
done
[ -d /data/adb/modules/playcurl ] && ui_print "! playcurl may overwrite the fingerprint"

# Remove bogus duplicate-id directory created by earlier NoIntegrity builds
# (older customize.sh reused the installer's MODID variable).
for NI_MOD_DIR in /data/adb/modules /data/adb/modules_update; do
  if [ -f "$NI_MOD_DIR/playintegrityfork/module.prop" ] && \
     grep -qx 'id=playintegrityfix' "$NI_MOD_DIR/playintegrityfork/module.prop" 2>/dev/null; then
    rm -rf "$NI_MOD_DIR/playintegrityfork"
    ui_print "! Removed stale duplicate module directory: $NI_MOD_DIR/playintegrityfork"
  fi
done

# Remove conflicting modules by id on next reboot.
# IMPORTANT: do not reuse installer variables such as MODID/MODPATH/MODNAME here:
# customize.sh is sourced by Magisk/KernelSU/APatch installers and leaks globals.
for NI_CONFLICT_ID in tricky_store teesim playintegrityfork; do
  for NI_MOD_DIR in /data/adb/modules /data/adb/modules_update; do
    if [ -f "$NI_MOD_DIR/$NI_CONFLICT_ID/module.prop" ]; then
      touch "$NI_MOD_DIR/$NI_CONFLICT_ID/remove"
      ui_print "! Conflicting module '$NI_CONFLICT_ID' detected; it will be removed on next reboot"
    fi
  done
done

# Preserve user config across updates (same dir, since id is unchanged)
OLD=/data/adb/modules/playintegrityfix
for FILE in custom.pif.prop custom.pif.json custom.app_replace_list.txt \
            skipmatchdevice skippersistprop skipdelprop system.prop \
            webui_config.json keybox_source.json; do
  [ -f "$OLD/$FILE" ] && cp -af "$OLD/$FILE" "$MODPATH/$FILE"
done
[ -d "$OLD/system" ] && cp -afL "$OLD/system" "$MODPATH"

case "$ARCH" in
  arm64) NI_ABI=arm64-v8a ;;
  arm)   NI_ABI=armeabi-v7a ;;
  x64)   NI_ABI=x86_64 ;;
  x86)   NI_ABI=x86 ;;
  *)     abort "! Unsupported architecture: $ARCH" ;;
esac
ui_print "- ABI: $NI_ABI"

for f in libTEESimulator.so libinject.so libsupervisor.so; do
  [ -f "$MODPATH/lib/$NI_ABI/$f" ] || abort "! Missing $f for $NI_ABI"
  cp -af "$MODPATH/lib/$NI_ABI/$f" "$MODPATH/$f"
done
[ -f "$MODPATH/lib/$NI_ABI/libcertgen.so" ] && cp -af "$MODPATH/lib/$NI_ABI/libcertgen.so" "$MODPATH/libcertgen.so"
rm -rf "$MODPATH/lib"
mv "$MODPATH/libinject.so" "$MODPATH/inject"
mv "$MODPATH/libsupervisor.so" "$MODPATH/supervisor"
chmod 755 "$MODPATH/daemon" "$MODPATH/inject" "$MODPATH/supervisor"
[ -f "$MODPATH/libcertgen.so" ] && chmod 644 "$MODPATH/libcertgen.so"

chmod 755 "$MODPATH"/webui/*.sh "$MODPATH"/autopif.sh "$MODPATH"/bin/* 2>/dev/null

CONFIG_DIR=/data/adb/tricky_store
mkdir -p "$CONFIG_DIR"
[ -f "$CONFIG_DIR/keybox.xml" ]        || { cp -af "$MODPATH/keybox.xml" "$CONFIG_DIR/"; ui_print "- Added AOSP software keybox"; }

if [ -f "$CONFIG_DIR/target.txt" ]; then
  ui_print "- Keeping existing target.txt"
else
  ui_print "- Building target.txt from installed user apps"
  TARGET_TMP="$CONFIG_DIR/.target.txt.$$"
  TARGET_EXCL_PKG="$CONFIG_DIR/.target_excl_pkg.$$"
  TARGET_EXCL_UID="$CONFIG_DIR/.target_excl_uid.$$"
  TARGET_INSTALLED="$CONFIG_DIR/.target_installed.$$"
  TARGET_SEEN="$CONFIG_DIR/.target_seen.$$"
  TARGET_MAGISK="$CONFIG_DIR/.target_magisk.$$"
  : > "$TARGET_TMP"
  : > "$TARGET_EXCL_PKG"
  : > "$TARGET_EXCL_UID"
  : > "$TARGET_INSTALLED"
  : > "$TARGET_SEEN"

  cleanup_target_tmp() {
    rm -f "$TARGET_TMP" "$TARGET_EXCL_PKG" "$TARGET_EXCL_UID" \
          "$TARGET_INSTALLED" "$TARGET_SEEN" "$TARGET_MAGISK"
  }
  trap 'cleanup_target_tmp' EXIT INT TERM HUP

  # Exclude root managers (standard packages and common forks/repackaged builds).
  for _pkg in \
    com.topjohnwu.magisk \
    io.github.vvb2060.magisk \
    io.github.huskydg.magisk \
    me.weishu.kernelsu \
    me.weishu.kernelsu.pr \
    com.rifsxd.ksunext \
    com.sukisu.ultra \
    com.sukisu.ultra.pr \
    me.bmax.apatch \
    eu.chainfire.supersu \
    com.noshufou.android.su \
    com.koushikdutta.superuser \
    com.thirdparty.superuser \
    com.yellowes.su \
    com.kingroot.kinguser \
    com.kingo.root \
    com.zm2.root
  do
    printf '%s\n' "$_pkg" >> "$TARGET_EXCL_PKG"
  done

  # KernelSU-family builds may report a custom manager package name.
  if [ -x /data/adb/ksu/bin/ksud ]; then
    _kpkg=$(/data/adb/ksu/bin/ksud debug package 2>/dev/null | head -n 1 | tr -d '\r')
    case "$_kpkg" in
      ''|*[!A-Za-z0-9._]*) ;;
      *.*) printf '%s\n' "$_kpkg" >> "$TARGET_EXCL_PKG" ;;
    esac
  fi

  # Root-granted apps (Magisk policy 2 = allow, 3 = restrict).
  if command -v magisk >/dev/null 2>&1; then
    magisk --sqlite "SELECT uid FROM policies WHERE policy IN (2,3) AND (until=0 OR until>strftime('%s','now'));" 2>/dev/null > "$TARGET_MAGISK"
    while IFS= read -r _line; do
      _uid=${_line#*=}
      _uid=$(printf '%s' "$_uid" | tr -d ' \r')
      case "$_uid" in
        ''|*[!0-9]*) continue ;;
      esac
      printf '%s\n' "$((_uid % 100000))" >> "$TARGET_EXCL_UID"
    done < "$TARGET_MAGISK"
  fi

  # Root-granted apps (KernelSU allowlist v2-v4: header + app_profile records).
  if [ -f /data/adb/ksu/.allowlist ]; then
    _ksu_file=/data/adb/ksu/.allowlist
    _ksu_magic=$(od -An -tu4 -j 0 -N 4 "$_ksu_file" 2>/dev/null | tr -d ' \t\r\n')
    _ksu_ver=$(od -An -tu4 -j 4 -N 4 "$_ksu_file" 2>/dev/null | tr -d ' \t\r\n')
    if [ "$_ksu_magic" = "2135642965" ]; then
      case "$_ksu_ver" in
        2|3) _ksu_rec=776 ;;
        4)   _ksu_rec=784 ;;
        *)   _ksu_rec=0 ;;
      esac
      if [ "$_ksu_rec" -gt 0 ]; then
        _ksu_size=$(wc -c < "$_ksu_file" 2>/dev/null | tr -d ' \t\r\n')
        _pos=8
        while [ $((_pos + _ksu_rec)) -le "${_ksu_size:-0}" ]; do
          _allow=$(od -An -tu1 -j $((_pos + 264)) -N 1 "$_ksu_file" 2>/dev/null | tr -d ' \t\r\n')
          if [ "$_allow" != "0" ]; then
            _key=$(dd if="$_ksu_file" bs=1 skip=$((_pos + 4)) count=255 2>/dev/null | tr '\000' '\n' | head -n 1 | tr -d '\r')
            _key=$(printf '%s' "$_key" | tr -d '\r\n')
            case "$_key" in
              ''|*[!A-Za-z0-9._]*) ;;
              *) printf '%s\n' "$_key" >> "$TARGET_EXCL_PKG" ;;
            esac
          fi
          _pos=$((_pos + _ksu_rec))
        done
      fi
    fi
  fi

  # Root-granted apps (APatch package_config CSV: allow=1, exclude=0).
  if [ -f /data/adb/ap/package_config ]; then
    while IFS=, read -r _pkg _exclude _allow _uid _to_uid _sctx; do
      _pkg=$(printf '%s' "$_pkg" | tr -d '\r"')
      _exclude=$(printf '%s' "$_exclude" | tr -d ' \r"')
      _allow=$(printf '%s' "$_allow" | tr -d ' \r"')
      case "$_pkg" in
        ''|'#'*) continue ;;
      esac
      [ "$_allow" = "1" ] && [ "$_exclude" = "0" ] || continue
      case "$_pkg" in
        *[!A-Za-z0-9._]*) continue ;;
      esac
      printf '%s\n' "$_pkg" >> "$TARGET_EXCL_PKG"
    done < /data/adb/ap/package_config
  fi

  # Installed third-party packages with their UIDs.
  _pm_out=""
  if command -v pm >/dev/null 2>&1; then
    _pm_out=$(pm list packages -3 -U --user 0 2>/dev/null)
    [ -n "$_pm_out" ] || _pm_out=$(pm list packages -3 -U 2>/dev/null)
  fi
  if [ -z "$_pm_out" ] && command -v cmd >/dev/null 2>&1; then
    _pm_out=$(cmd package list packages -3 -U --user 0 2>/dev/null)
    [ -n "$_pm_out" ] || _pm_out=$(cmd package list packages -3 -U 2>/dev/null)
  fi
  printf '%s\n' "$_pm_out" | while IFS= read -r _line; do
    _line=$(printf '%s' "$_line" | tr -d '\r')
    case "$_line" in
      package:*) ;;
      *) continue ;;
    esac
    _rest=${_line#package:}
    _pkg=${_rest%% *}
    case "$_pkg" in
      ''|*[!A-Za-z0-9._]*) continue ;;
    esac
    _uid=""
    case "$_rest" in
      *uid:*) _uid=${_rest##*uid:} ;;
    esac
    _uid=$(printf '%s' "$_uid" | tr -d ' \r')
    if [ -z "$_uid" ] && [ -d "/data/data/$_pkg" ]; then
      _uid=$(stat -c '%u' "/data/data/$_pkg" 2>/dev/null | tr -d ' \r')
    fi
    printf '%s %s\n' "$_pkg" "$_uid" >> "$TARGET_INSTALLED"
  done

  target_lookup_uid() {
    _lu_pkg="$1"
    _lu_uid=""
    while read -r _lu_p _lu_u; do
      if [ "$_lu_p" = "$_lu_pkg" ]; then
        _lu_uid="$_lu_u"
        break
      fi
    done < "$TARGET_INSTALLED"
    printf '%s' "$_lu_uid"
  }

  target_add() {
    _ta_pkg="$1"
    _ta_uid="${2:-}"
    [ -n "$_ta_pkg" ] || return 0
    case "$_ta_pkg" in
      *[!A-Za-z0-9._]*) return 0 ;;
    esac
    if grep -qxF "$_ta_pkg" "$TARGET_EXCL_PKG" 2>/dev/null; then
      return 0
    fi
    _ta_uid=$(printf '%s' "$_ta_uid" | tr -d ' \r')
    case "$_ta_uid" in
      ''|*[!0-9]*) ;;
      *)
        if grep -qxF "$((_ta_uid % 100000))" "$TARGET_EXCL_UID" 2>/dev/null; then
          return 0
        fi
        ;;
    esac
    if grep -qxF "$_ta_pkg" "$TARGET_SEEN" 2>/dev/null; then
      return 0
    fi
    printf '%s\n' "$_ta_pkg" >> "$TARGET_SEEN"
    printf '%s\n' "$_ta_pkg" >> "$TARGET_TMP"
  }

  # Start with upstream's default targets plus our explicit list.
  for _seed in "$MODPATH/target.txt" "$MODPATH/target_extra.txt"; do
    [ -f "$_seed" ] || continue
    while IFS= read -r _line || [ -n "$_line" ]; do
      _line=$(printf '%s' "$_line" | tr -d '\r')
      [ -n "$_line" ] || continue
      case "$_line" in
        '#'*) continue ;;
      esac
      _pkg=${_line%% *}
      _pkg=${_pkg%%!}
      _pkg=${_pkg%%\?}
      _uid=$(target_lookup_uid "$_pkg")
      target_add "$_pkg" "$_uid"
    done < "$_seed"
  done

  # Add every installed third-party app, excluding root-granted apps and root managers.
  while IFS= read -r _line || [ -n "$_line" ]; do
    _line=$(printf '%s' "$_line" | tr -d '\r')
    [ -n "$_line" ] || continue
    _pkg=${_line%% *}
    _uid=${_line#* }
    target_add "$_pkg" "$_uid"
  done < "$TARGET_INSTALLED"

  if [ -s "$TARGET_TMP" ]; then
    mv -f "$TARGET_TMP" "$CONFIG_DIR/target.txt"
  else
    cp -af "$MODPATH/target.txt" "$CONFIG_DIR/target.txt"
  fi
  chmod 600 "$CONFIG_DIR/target.txt" 2>/dev/null
  _count=$(wc -l < "$CONFIG_DIR/target.txt" 2>/dev/null | tr -d ' \t\r\n')
  ui_print "- Populated target.txt ($_count packages)"
  cleanup_target_tmp
  trap - EXIT INT TERM HUP
fi

[ -f "$CONFIG_DIR/security_patch.txt" ] || echo "system=prop" > "$CONFIG_DIR/security_patch.txt"
[ -f "$CONFIG_DIR/hbk" ]               || head -c 32 /dev/random > "$CONFIG_DIR/hbk"
rm -f "$CONFIG_DIR/tee_status.txt"
mv "$MODPATH/keybox.xml" "$MODPATH/keybox.default.xml"
rm -f "$MODPATH/target.txt" "$MODPATH/target_extra.txt"

# Clean up leftovers both projects warn about
for pkg in com.google.android.gms com.android.vending; do
  for dir in "/data/user_de/0/$pkg" "/data/data/$pkg"; do
    [ -d "$dir" ] || continue
    for a in libinject.so classes.dex pif.prop pif.json cache/pif.prop cache/pif.json; do
      rm -f "$dir/$a"
    done
  done
done

ui_print "- Done. Open the WebUI to configure the keybox source and perform the initial fingerprint update."
