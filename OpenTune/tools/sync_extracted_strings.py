#!/usr/bin/env python3
"""Merge keys emitted by the Swift compiler's Release stringsdata into a string catalog."""

import json
import pathlib
import sys


def main() -> int:
    if len(sys.argv) != 3:
        print("usage: sync_extracted_strings.py <stringsdata-directory> <catalog.xcstrings>")
        return 1
    stringsdata_dir = pathlib.Path(sys.argv[1])
    catalog_path = pathlib.Path(sys.argv[2])
    catalog = json.loads(catalog_path.read_text(encoding="utf-8"))
    strings = catalog.setdefault("strings", {})
    found = set()
    for path in sorted(stringsdata_dir.glob("*.stringsdata")):
        try:
            data = json.loads(path.read_text(encoding="utf-8"))
        except (json.JSONDecodeError, UnicodeDecodeError):
            continue
        for item in data.get("tables", {}).get("Localizable", []):
            key = item.get("key")
            if isinstance(key, str):
                found.add(key)
    added = 0
    for key in sorted(found):
        if key not in strings:
            strings[key] = {}
            added += 1
    catalog_path.write_text(
        json.dumps(catalog, ensure_ascii=False, indent=2, sort_keys=True) + "\n",
        encoding="utf-8",
    )
    print(f"extracted keys: {len(found)}")
    print(f"added keys: {added}")
    print(f"catalog keys: {len(strings)}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
