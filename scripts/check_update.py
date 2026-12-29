#!/usr/bin/env python3
"""Validate update.json and module update metadata before CI builds/releases."""
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
EXPECTED_UPDATE_JSON_URL = (
    "https://raw.githubusercontent.com/frenzylag/NoIntegrity/master/update.json"
)
MAX_EMBEDDED_URL_LEN = 76  # length of the upstream PIF updateJson string patched into .so


def read_props(path):
    props = {}
    for line in path.read_text(encoding="utf-8").splitlines():
        if "=" in line:
            key, value = line.split("=", 1)
            props[key] = value
    return props


def fail(message):
    sys.exit(f"update check failed: {message}")


def main():
    props = read_props(ROOT / "module/module.prop")
    version = props.get("version", "")
    version_code = props.get("versionCode", "")
    update_url = props.get("updateJson", "")

    if not version or not version_code.isdigit():
        fail("module/module.prop has no valid version/versionCode")
    if update_url != EXPECTED_UPDATE_JSON_URL:
        fail(f"module.prop updateJson must be {EXPECTED_UPDATE_JSON_URL!r}")
    if len(update_url) > MAX_EMBEDDED_URL_LEN:
        fail(f"updateJson URL is too long for the PIF .so anchor ({len(update_url)} > {MAX_EMBEDDED_URL_LEN})")

    try:
        info = json.loads((ROOT / "update.json").read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        fail(f"cannot read update.json: {exc}")

    if info.get("version") != version:
        fail(f"update.json version {info.get('version')!r} != module version {version!r}")
    if info.get("versionCode") != int(version_code):
        fail(f"update.json versionCode {info.get('versionCode')!r} != {version_code}")
    expected_zip = (
        f"https://github.com/frenzylag/NoIntegrity/releases/download/"
        f"v{version}/NoIntegrity-{version}.zip"
    )
    if info.get("zipUrl") != expected_zip:
        fail(f"update.json zipUrl must be {expected_zip!r}")
    if not info.get("changelog"):
        fail("update.json changelog is empty")

    print(f"update metadata ok: {version} ({version_code}) -> {expected_zip}")


if __name__ == "__main__":
    main()
