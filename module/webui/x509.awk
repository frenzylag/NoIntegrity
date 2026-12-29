# input: DER bytes from `od -An -v -tu1`; output: "serial_hex notAfter_epoch selfsigned"
{ for (i = 1; i <= NF; i++) b[n++] = $i + 0 }
function tlv(p,   l, c, i) {
  T = b[p++]; l = b[p++]
  if (l >= 128) { c = l - 128; l = 0; for (i = 0; i < c; i++) l = l * 256 + b[p++] }
  S = p; E = p + l
}
function raw(a, z,   s, i) { for (i = a; i < z; i++) s = s sprintf("%02x", b[i]); return s }
# days since 1970-01-01 (independent of date -d)
function days(y, m, d,   era, yoe, doy) {
  if (m <= 2) y--
  era = int(y / 400); yoe = y - era * 400
  doy = int((153 * (m > 2 ? m - 3 : m + 9) + 2) / 5) + d - 1
  return era * 146097 + yoe * 365 + int(yoe / 4) - int(yoe / 100) + doy - 719468
}
function num(p, len,   v, i) { for (i = 0; i < len; i++) v = v * 10 + b[p + i] - 48; return v }
END {
  tlv(0); tlv(S)                      # Certificate -> TBSCertificate
  tlv(S); if (T == 160) tlv(E)        # [0] version
  serial = raw(S, E); sub(/^0+/, "", serial)
  tlv(E)                              # signature alg
  tlv(E); iss = raw(S, E); vend = E   # issuer
  tlv(vend); vs = S; subj = E
  tlv(vs); tlv(E)                     # notBefore, notAfter
  if (T == 23) { y = num(S, 2); y += (y >= 50 ? 1900 : 2000); p = S + 2 }
  else if (T == 24) { y = num(S, 4); p = S + 4 }
  else exit 1
  t = days(y, num(p, 2), num(p+2, 2)) * 86400 + num(p+4, 2) * 3600 + num(p+6, 2) * 60 + num(p+8, 2)
  tlv(subj); printf "%s %.0f %d\n", serial, t, (raw(S, E) == iss)
}
