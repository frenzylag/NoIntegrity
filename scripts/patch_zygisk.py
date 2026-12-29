#!/usr/bin/env python3
"""Patch the module.prop strings embedded in the zygisk .so files from PlayIntegrityFix (inject-s).

On load, inject-s overwrites module.prop with the values of these strings, so the
module name/version/description must match. The replacement is in-place: the string
length does not change, and the tail is padded with spaces (for updateJson — with newlines).

Usage: patch_zygisk.py <module.prop> <file.so> [file.so ...]
"""
import sys

# upstream string -> key from module.prop; if the key is missing — empty value
TARGETS = [
    (b"Play Integrity Fix [INJECT]", "name", b" "),
    (b"v4.10-inject-s", "version", b" "),
    (b"4100", "versionCode", b"\n"),
    (b"chiteroman, KOWX712", "author", b" "),
    (b"Universal modular fix for Play Integrity on devices running Android 8-17",
     "description", b" "),
    (b"https://fastly.jsdelivr.net/gh/KOWX712/playintegrityfix@inject_s/update.json",
     "updateJson", b"\n"),
    # the "updateJson=" key itself in .so — if it is absent from module.prop, cut it out too
    (b"updateJson=", "!updateJson", b"\n"),
]


def read_props(path):
    props = {}
    with open(path, encoding="utf-8") as fh:
        for line in fh:
            line = line.rstrip("\r\n")
            if "=" in line:
                key, val = line.split("=", 1)
                props[key] = val
    return props


def main(argv):
    if len(argv) < 3:
        sys.exit(__doc__)
    props = read_props(argv[1])
    for so in argv[2:]:
        data = bytearray(open(so, "rb").read())
        for old, key, pad in TARGETS:
            if key.startswith("!"):
                if props.get(key[1:]):
                    continue
                key, val = key[1:], ""
            else:
                val = props.get(key, "")
            if key == "updateJson" and not val:
                # empty updateJson: the string is written to module.prop as empty
                new = b""
            elif key == "versionCode":
                new = val.encode() + b"\n" if val else b""
            else:
                new = val.encode()
            if not new and key != "updateJson":
                sys.exit(f"{so}: module.prop has no {key}")
            if len(new) > len(old):
                sys.exit(f"{so}: {key} is longer than the upstream string ({len(new)} > {len(old)}): {val!r}")
            pat = b"\x00" + old + b"\x00"
            idx = data.find(pat)
            if idx < 0:
                sys.exit(f"{so}: string {key} not found ({old!r}) — upstream changed, update the patcher")
            if data.find(pat, idx + 1) >= 0:
                sys.exit(f"{so}: string {key} occurs more than once")
            repl = new + pad * (len(old) - len(new))
            data[idx + 1 : idx + 1 + len(old)] = repl
        open(so, "wb").write(bytes(data))
        print(f"  patched {so}")


if __name__ == "__main__":
    main(sys.argv)
