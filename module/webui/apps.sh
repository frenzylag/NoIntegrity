#!/system/bin/sh
. "${0%/*}/common.sh"

T="$CONF/target.txt"
DEX="$MODDIR/bin/labels.dex"
[ -f "$T" ] || : > "$T"

jesc() { printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g'; }

# package + readable label from a string like com.foo.bar
dump_pretty() {
  awk '
    NF {
      pkg = $0
      n = split(pkg, a, ".")
      lab = a[n]
      if (n > 1 && length(lab) <= 3) lab = a[n-1] " " lab
      gsub(/[._-]/, " ", lab)
      lab = toupper(substr(lab, 1, 1)) substr(lab, 2)
      printf "%s\t%s\t%d\t1\n", pkg, lab, 0
    }'
}

dump_apps() {
  if [ -f "$DEX" ] && [ -x /system/bin/app_process ]; then
    out=$(CLASSPATH="$DEX" timeout 20 /system/bin/app_process /system/bin --nice-name=ni-labels AppLabels 2>>"$LOG" | awk -F'\t' 'NF>=4')
    if [ -n "$out" ]; then
      printf '%s\n' "$out"
      log "apps: labels via app_process, $(printf '%s\n' "$out" | wc -l) packages"
      return 0
    fi
    log "apps: app_process returned no list, falling back to pm"
  fi
  all=$(cmd package list packages 2>/dev/null)
  [ -n "$all" ] || all=$(pm list packages 2>/dev/null)
  sysl=$(cmd package list packages -s 2>/dev/null)
  [ -n "$sysl" ] || sysl=$(pm list packages -s 2>/dev/null)
  printf '%s\n' "$sysl" | sed -n 's/^package://p' > "$CONF/.sys.list" 2>/dev/null
  printf '%s\n' "$all" | sed -n 's/^package://p' | awk -v sysf="$CONF/.sys.list" '
    BEGIN { while ((getline l < sysf) > 0) s[l] = 1 }
    NF {
      pkg = $0
      n = split(pkg, a, ".")
      lab = a[n]
      if (n > 1 && length(lab) <= 3) lab = a[n-1] " " lab
      gsub(/[._-]/, " ", lab)
      lab = toupper(substr(lab, 1, 1)) substr(lab, 2)
      printf "%s\t%s\t%d\t1\n", pkg, lab, (pkg in s) ? 1 : 0
    }'
  rm -f "$CONF/.sys.list"
}

cmd_list() {
  dump_apps > "$CONF/.apps.tsv" 2>/dev/null
  if [ ! -s "$CONF/.apps.tsv" ]; then
    echo '[]'
    return
  fi
  awk -F'\t' -v tf="$T" '
    BEGIN {
      printf "["
      first = 1
      while ((getline line < tf) > 0) {
        if (line == "" || substr(line, 1, 1) == "#") continue
        mode = "auto"
        c = substr(line, length(line), 1)
        if (c == "!") { mode = "gen"; line = substr(line, 1, length(line) - 1) }
        else if (c == "?") { mode = "leaf"; line = substr(line, 1, length(line) - 1) }
        gsub(/^[ \t]+/, "", line); gsub(/[ \t]+$/, "", line)
        if (line != "") t[line] = mode
      }
      close(tf)
    }
    {
      pkg = $1
      label = $2
      if (label == "" || label ~ /^[ \t]+$/) label = $1
      gsub(/\\/, "\\\\", label)
      gsub(/"/, "\\\"", label)
      if (!first) printf ","
      first = 0
      printf "{\"pkg\":\"%s\",\"label\":\"%s\",\"sys\":%d,\"launcher\":%d,\"mode\":\"%s\"}", \
        pkg, label, $3 + 0, $4 + 0, ((pkg in t) ? t[pkg] : "off")
    }
    END { printf "]\n" }
  ' "$CONF/.apps.tsv"
  rm -f "$CONF/.apps.tsv"
}

cmd_set() {
  mode="$1"
  pkg="$2"
  [ -n "$pkg" ] || { printf '{"ok":false,"error":"%s"}\n' "$(tr_msg empty_package)"; return; }
  case "$mode" in auto|leaf|gen|off) ;; *) printf '{"ok":false,"error":"%s"}\n' "$(tr_msg bad_mode)"; return ;; esac
  case "$pkg" in *[!A-Za-z0-9._]*) printf '{"ok":false,"error":"%s"}\n' "$(tr_msg bad_package)"; return ;; esac
  awk -v pkg="$pkg" -v mode="$mode" '
    BEGIN {
      want = pkg
      if (mode == "gen") want = pkg "!"
      else if (mode == "leaf") want = pkg "?"
      done = 0
    }
    {
      line = $0
      base = line
      c = substr(line, length(line), 1)
      if (c == "!" || c == "?") base = substr(line, 1, length(line) - 1)
      if (base == pkg) {
        if (mode == "off") next
        if (!done) { print want; done = 1 }
        next
      }
      print
    }
    END { if (mode != "off" && !done) print want }
  ' "$T" > "$T.new.$$" && mv "$T.new.$$" "$T"
  chmod 600 "$T" 2>/dev/null
  log "targets: $pkg -> $mode"
  printf '{"ok":true,"pkg":"%s","mode":"%s"}\n' "$(jesc "$pkg")" "$mode"
}

case "${1:-list}" in
  list) cmd_list ;;
  set) cmd_set "$2" "$3" ;;
  *) printf '{"ok":false,"error":"%s"}\n' "$(tr_msg unknown_mode)" ;;
esac
