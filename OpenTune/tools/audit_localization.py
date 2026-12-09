#!/usr/bin/env python3
"""Repository-level localization audit for Listenify.

Validates catalog structure, language coverage, placeholders and plural variants, then runs a
conservative SwiftUI source scan for user-facing literals that have not been extracted into the
application catalog. The Swift scan is heuristic; catalog findings are authoritative.
"""

from __future__ import annotations

import argparse
import json
import re
import sys
from collections import Counter
from pathlib import Path

EXPECTED_LOCALES = [
    "es-419", "es", "fr", "fr-CA", "de", "it", "pt-BR", "pt-PT", "ja", "ko",
    "zh-Hans", "zh-Hant", "ar", "hi", "ru", "uk", "tr", "nl", "pl", "sv",
    "da", "nb", "fi", "el", "cs", "ro", "id", "vi", "th", "he", "ms", "hu",
    "hr", "sk", "fil",
]

PRINTF_RE = re.compile(
    r"(?<!%)%(?!%)(?:(\d+)\$)?([-+ 0#]*\d*(?:\.\d+)?(?:ll|l|hh|h)?[@dDiuoxXfFeEgGaAcCsS])"
)
SHORTCUT_RE = re.compile(r"\$\{[^}]+\}")
PROTECTED_OR_STABLE = {
    "", "Listenify", "OpenTune", "OPENTUNE", "Listenify Connect", "Listenify DJ", "Listenify Rewind",
    "Listenify Optimized", "Listenify Audio Experience", "Smart Shuffle", "Music Memory", "Open Share",
    "Audio Experience", "AutoMix", "ReplayGain", "AirPlay", "SharePlay", "Siri", "DJ", "EQ", "CSV", "JSON", "PDF",
    "BETA", "LIVE", "NEW", "OS", "UI", "Wi-Fi", "LRCLIB", "YouTube Music", "Apple Music", "Apple Translation",
}
USER_FACING_PATTERN = re.compile(
    r"(?:Text|Button|Label|Picker|Toggle|Menu|Section|NavigationLink|TextField|SecureField)\s*\(\s*\"((?:\\.|[^\"\\])*)\"|"
    r"\.(?:navigationTitle|accessibilityLabel|accessibilityHint|accessibilityValue|searchable)\s*\([^\n]*?\"((?:\\.|[^\"\\])*)\""
)


def placeholders(text: str) -> list[str]:
    printf = [re.sub(r"^%(?:\d+\$)?", "%", m.group(0)) for m in PRINTF_RE.finditer(text)]
    return printf + SHORTCUT_RE.findall(text)


def has_text(text: str) -> bool:
    stripped = PRINTF_RE.sub("", text)
    stripped = SHORTCUT_RE.sub("", stripped)
    stripped = re.sub(r"[\d\W_]+", "", stripped, flags=re.UNICODE)
    return any(c.isalpha() for c in stripped)


def source_text(key: str, entry: dict) -> str:
    return entry.get("localizations", {}).get("en", {}).get("stringUnit", {}).get("value") or key


def entry_values(localization: dict) -> list[str]:
    values = []
    if "stringUnit" in localization:
        values.append(localization["stringUnit"].get("value", ""))
    plural = localization.get("variations", {}).get("plural", {})
    for variant in plural.values():
        values.append(variant.get("stringUnit", {}).get("value", ""))
    return [value for value in values if value]



def expected_plural_categories(locale: str) -> list[str]:
    if locale in {"ja", "ko", "zh-Hans", "zh-Hant", "vi", "th", "id", "ms", "fil"}:
        return ["other"]
    if locale == "ar":
        return ["zero", "one", "two", "few", "many", "other"]
    if locale in {"ru", "uk", "pl", "cs", "sk", "hr"}:
        return ["one", "few", "many", "other"]
    if locale == "ro":
        return ["one", "few", "other"]
    return ["one", "other"]

def audit_catalog(path: Path, locales: list[str]) -> tuple[dict, list[str], list[str]]:
    errors: list[str] = []
    warnings: list[str] = []
    try:
        catalog = json.loads(path.read_text(encoding="utf-8"))
    except Exception as error:
        return {}, [f"{path}: invalid JSON: {error}"], warnings

    strings = catalog.get("strings")
    if not isinstance(strings, dict):
        return {}, [f"{path}: missing strings object"], warnings

    summary = {"keys": len(strings), "locales": {}}
    translatable_keys = [key for key, entry in strings.items() if key and has_text(source_text(key, entry))]

    for locale in locales:
        translated = 0
        missing = []
        mismatches = []
        identical = []
        for key in translatable_keys:
            entry = strings[key]
            source = source_text(key, entry)
            localization = entry.get("localizations", {}).get(locale)
            values = entry_values(localization or {})
            if not values:
                missing.append(key)
                continue
            translated += 1
            for value in values:
                if Counter(placeholders(source)) != Counter(placeholders(value)):
                    mismatches.append(key)
                    break
            plural = (localization or {}).get("variations", {}).get("plural", {})
            required_categories = expected_plural_categories(locale)
            if plural and any(category not in plural for category in required_categories):
                mismatches.append(key)
            if key not in PROTECTED_OR_STABLE and values[0] == source and len(source.split()) > 1:
                identical.append(key)
        if missing:
            errors.append(f"{path.name}/{locale}: {len(missing)} missing translations")
        if mismatches:
            errors.append(f"{path.name}/{locale}: {len(mismatches)} placeholder mismatches: {mismatches[:8]}")
        if identical:
            warnings.append(f"{path.name}/{locale}: {len(identical)} translations identical to English (heuristic)")
        summary["locales"][locale] = {
            "translated": translated,
            "total": len(translatable_keys),
            "coverage": round(translated * 100 / max(1, len(translatable_keys)), 2),
            "missing": len(missing),
            "placeholder_mismatches": len(mismatches),
            "identical_to_english": len(identical),
        }
    return summary, errors, warnings


def unescape_swift_literal(value: str) -> str:
    return value.replace('\\"', '"').replace("\\n", "\n").replace("\\t", "\t").replace("\\\\", "\\")


def audit_swift_sources(root: Path, catalog_keys: set[str]) -> list[str]:
    warnings = []
    scanned = 0
    missing = Counter()
    for path in root.rglob("*.swift"):
        if any(part in {".build", "Tests", "OpenTuneSiriTests"} for part in path.parts):
            continue
        try:
            text = path.read_text(encoding="utf-8")
        except UnicodeDecodeError:
            continue
        scanned += 1
        for match in USER_FACING_PATTERN.finditer(text):
            literal = next(group for group in match.groups() if group is not None)
            value = unescape_swift_literal(literal)
            if not has_text(value) or len(value) < 2 or "%@" in value or "\\(" in literal:
                continue
            if value not in catalog_keys:
                missing[str(path.relative_to(root))] += 1
    if missing:
        sample = ", ".join(f"{name} ({count})" for name, count in missing.most_common(8))
        warnings.append(f"SwiftUI literals not found in the app catalog in {len(missing)} files (heuristic): {sample}")
    return warnings


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("catalog", type=Path)
    parser.add_argument("--source-root", type=Path)
    parser.add_argument("--json", action="store_true")
    parser.add_argument("--strict-warnings", action="store_true")
    args = parser.parse_args()

    summary, errors, warnings = audit_catalog(args.catalog, EXPECTED_LOCALES)
    if args.source_root and summary:
        try:
            catalog_keys = set(json.loads(args.catalog.read_text(encoding="utf-8")).get("strings", {}))
            warnings.extend(audit_swift_sources(args.source_root, catalog_keys))
        except Exception as error:
            warnings.append(f"Swift source scan failed: {error}")

    if args.json:
        print(json.dumps({"summary": summary, "errors": errors, "warnings": warnings}, ensure_ascii=False, indent=2))
    else:
        print(f"keys: {summary.get('keys', 0)}")
        for locale, data in summary.get("locales", {}).items():
            print(f"{locale}: {data['translated']}/{data['total']} ({data['coverage']}%), missing {data['missing']}, placeholder mismatches {data['placeholder_mismatches']}")
        for warning in warnings:
            print(f"warning: {warning}")
        for error in errors:
            print(f"error: {error}", file=sys.stderr)
    return 1 if errors or (args.strict_warnings and warnings) else 0


if __name__ == "__main__":
    raise SystemExit(main())
