#!/usr/bin/env python3
"""Сверяет строки, которые компилятор нашёл в коде (после `make build`), с Localizable.xcstrings.

Печатает ключи без английского перевода и ключи каталога, которых больше нет в коде.
Код возврата 1, если есть строки без перевода.
"""
import glob
import json
import sys

CATALOG = "MacToolbox/Resources/Localizable.xcstrings"
STRINGSDATA = "build/Build/Intermediates.noindex/MacToolbox.build/Debug/MacToolbox.build/Objects-normal/*/*.stringsdata"

used = {}
for path in glob.glob(STRINGSDATA):
    for entries in json.load(open(path)).get("tables", {}).values():
        for entry in entries:
            used.setdefault(entry["key"], path.rsplit("/", 1)[-1].removesuffix(".stringsdata"))
if not used:
    sys.exit("Нет .stringsdata — сначала выполните make build")

strings = json.load(open(CATALOG))["strings"]
missing = sorted(
    key for key in used
    if strings.get(key, {}).get("shouldTranslate") is not False
    and "en" not in strings.get(key, {}).get("localizations", {})
)
stale = sorted(key for key in strings if key not in used)

for key in missing:
    print(f"нет перевода  {used[key]}: {key!r}")
for key in stale:
    print(f"не используется  {key!r}")
sys.exit(1 if missing else 0)
