#!/usr/bin/env python3
"""Packs a directory into a zip while preserving permissions (without depending on zip/unzip).

Usage: mkzip.py <directory> <output.zip>
"""
import os
import stat
import sys
import zipfile


def main(argv):
    if len(argv) != 3:
        sys.exit(__doc__)
    src, dst = argv[1], argv[2]
    entries = []
    for root, dirs, files in os.walk(src):
        dirs.sort()
        for name in sorted(files):
            full = os.path.join(root, name)
            rel = os.path.relpath(full, src)
            entries.append((rel, full))
    with zipfile.ZipFile(dst, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as zf:
        for rel, full in entries:
            st = os.stat(full)
            info = zipfile.ZipInfo(rel, date_time=(2026, 1, 1, 0, 0, 0))
            info.compress_type = zipfile.ZIP_DEFLATED
            info.external_attr = (stat.S_IFREG | stat.S_IMODE(st.st_mode)) << 16
            with open(full, "rb") as fh:
                zf.writestr(info, fh.read())
    print(f"  {len(entries)} files -> {dst}")


if __name__ == "__main__":
    main(sys.argv)
