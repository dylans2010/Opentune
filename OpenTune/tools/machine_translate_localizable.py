#!/usr/bin/env python3
"""Populate Listenify's Xcode string catalogs with machine translations.

The generated translations are static entries in the .xcstrings catalog, so the app itself
never depends on a network translation service. Entries are marked machine_translated rather
than translated so later linguistic review is visible in Xcode.
"""

from __future__ import annotations

import argparse
import concurrent.futures
import json
import html
import re
import sys
import threading
import time
import urllib.parse
import urllib.request
from pathlib import Path

TARGET_LOCALES: dict[str, str] = {
    "es-419": "es-419",
    "es": "es",
    "fr": "fr",
    "fr-CA": "fr-CA",
    "de": "de",
    "it": "it",
    "pt-BR": "pt-BR",
    "pt-PT": "pt-PT",
    "ja": "ja",
    "ko": "ko",
    "zh-Hans": "zh-CN",
    "zh-Hant": "zh-TW",
    "ar": "ar",
    "hi": "hi",
    "ru": "ru",
    "uk": "uk",
    "tr": "tr",
    "nl": "nl",
    "pl": "pl",
    "sv": "sv",
    "da": "da",
    "nb": "no",
    "fi": "fi",
    "el": "el",
    "cs": "cs",
    "ro": "ro",
    "id": "id",
    "vi": "vi",
    "th": "th",
    "he": "he",
    "ms": "ms",
    "hu": "hu",
    "hr": "hr",
    "sk": "sk",
    "fil": "tl",
}

PROTECTED_TERMS = [
    "Listenify Audio Experience",
    "Listenify Connect",
    "Listenify Optimized",
    "Listenify Rewind",
    "Listenify DJ",
    "Smart Shuffle",
    "Music Memory",
    "Mood Stations",
    "Open Share",
    "Audio Experience",
    "YouTube Music",
    "Apple Translation",
    "Apple Music",
    "Listenify",
    "OpenTune",
    "AutoMix",
    "ReplayGain",
    "AirPlay",
    "SharePlay",
    "Siri",
]

PRINTF_RE = re.compile(
    r"(?<!%)%(?!%)(?:(\d+)\$)?([-+ 0#]*\d*(?:\.\d+)?(?:ll|l|hh|h)?[@dDiuoxXfFeEgGaAcCsS])"
)
SHORTCUT_RE = re.compile(r"\$\{[^}]+\}")
ENDPOINT = "https://translate.googleapis.com/translate_a/single"


def printf_placeholders(text: str) -> list[str]:
    return [m.group(0) for m in PRINTF_RE.finditer(text)]


def positionalize(text: str) -> str:
    """Give unpositioned printf placeholders stable positions before translation."""
    index = 0

    def replace(match: re.Match[str]) -> str:
        nonlocal index
        position, spec = match.groups()
        if position:
            return match.group(0)
        index += 1
        return f"%{index}${spec}"

    return PRINTF_RE.sub(replace, text)


def protect(text: str) -> tuple[str, dict[str, str]]:
    protected = text
    tokens: dict[str, str] = {}
    for index, term in enumerate(sorted(PROTECTED_TERMS, key=len, reverse=True)):
        token = f"ZXQ{index}ZXQ"
        if term in protected:
            protected = protected.replace(term, token)
            tokens[token] = term

    shortcut_index = len(PROTECTED_TERMS)

    def protect_shortcut(match: re.Match[str]) -> str:
        nonlocal shortcut_index
        token = f"ZXQ{shortcut_index}ZXQ"
        shortcut_index += 1
        tokens[token] = match.group(0)
        return token

    protected = SHORTCUT_RE.sub(protect_shortcut, protected)
    return protected, tokens


def restore(text: str, tokens: dict[str, str]) -> str:
    restored = text
    for token, term in tokens.items():
        restored = restored.replace(token, term)
        restored = re.sub(
            rf"ZXQ\s*{token[3:-3]}\s*ZXQ",
            term,
            restored,
            flags=re.IGNORECASE,
        )
    return restored


def google_translate(text: str, target: str, timeout: float = 25.0) -> str:
    params = urllib.parse.urlencode(
        {
            "client": "gtx",
            "sl": "en",
            "tl": target,
            "dt": "t",
            "q": text,
        }
    ).encode()
    request = urllib.request.Request(ENDPOINT, data=params)
    with urllib.request.urlopen(request, timeout=timeout) as response:
        payload = json.load(response)
    return "".join(part[0] for part in payload[0] if part and part[0])


def mymemory_translate(text: str, target: str, timeout: int = 30) -> str:
    query = urllib.parse.urlencode({"q": text, "langpair": f"en|{target}"})
    request = urllib.request.Request(
        "https://api.mymemory.translated.net/get?" + query,
        headers={"User-Agent": "ListenifyLocalization/1.0"},
    )
    with urllib.request.urlopen(request, timeout=timeout) as response:
        payload = json.loads(response.read().decode("utf-8"))
    if payload.get("responseStatus") not in (200, "200"):
        raise ValueError(f"MyMemory translation failed: {payload.get('responseDetails')}")
    return html.unescape(payload["responseData"]["translatedText"])


def mymemory_batch(texts: list[str], target: str) -> list[str]:
    encoded = [text.replace("\n", "\\n") for text in texts]
    joined = "\n||||\n".join(encoded)
    output = mymemory_translate(joined, target)
    lines = [line.strip() for line in output.split("\n||||\n")]
    if len(lines) != len(texts):
        lines = [line.strip() for line in output.split("||||")]
    if len(lines) != len(texts):
        raise ValueError(f"MyMemory returned {len(lines)} lines for {len(texts)} inputs")
    return [line.replace("\\n", "\n") for line in lines]


def translators_python_batch(texts: list[str], target: str) -> list[str]:
    """Translate newline-separated batches through the optional `translators` package."""
    try:
        import translators  # type: ignore[import-not-found]
    except ImportError as error:
        raise ValueError("optional translators package is not installed") from error
    joined = "\n".join(text.replace("\n", "\\n") for text in texts)
    language = {"es-419": "es", "pt-BR": "pt", "he": "iw"}.get(target, target)
    for service in ("google", "alibaba"):
        try:
            output = translators.translate_text(
                joined,
                translator=service,
                from_language="en",
                to_language=language,
                timeout=20,
            )
            lines = [line.strip() for line in str(output).split("\n")]
            if len(lines) == len(texts):
                return [line.replace("\\n", "\n") for line in lines]
        except Exception:
            continue
    raise ValueError("translators package could not translate the batch")


def translate_batch(texts: list[str], target: str, retries: int = 3) -> list[str]:
    """Translate a batch, recursively splitting when the service changes line structure."""
    if not texts:
        return []
    encoded = [text.replace("\n", "\\n") for text in texts]
    joined = "\n".join(encoded)
    last_error: Exception | None = None
    for attempt in range(retries):
        try:
            output = google_translate(joined, target)
            lines = output.split("\n")
            if len(lines) == len(texts):
                return [line.replace("\\n", "\n") for line in lines]
            break
        except Exception as error:  # network and service errors are retried below
            last_error = error
            for fallback in (translators_python_batch, mymemory_batch):
                try:
                    return fallback(texts, target)
                except Exception as fallback_error:
                    last_error = fallback_error
            time.sleep(0.4 * (attempt + 1))
    if len(texts) == 1:
        if last_error:
            raise last_error
        return [output.replace("\n", " ").replace("\\n", "\n")]
    middle = len(texts) // 2
    return translate_batch(texts[:middle], target, retries) + translate_batch(texts[middle:], target, retries)


def has_translatable_text(text: str) -> bool:
    stripped = PRINTF_RE.sub("", text)
    stripped = SHORTCUT_RE.sub("", stripped)
    stripped = re.sub(r"[\d\W_]+", "", stripped, flags=re.UNICODE)
    return any(character.isalpha() for character in stripped)


def source_text(key: str, entry: dict) -> str:
    english = entry.get("localizations", {}).get("en", {})
    unit = english.get("stringUnit", {})
    return unit.get("value") or key


def placeholders_for(text: str) -> list[str]:
    return printf_placeholders(text) + SHORTCUT_RE.findall(text)


def canonical_placeholder(placeholder: str) -> str:
    return re.sub(r"^%(?:\d+\$)?", "%", placeholder)


def placeholders_match(source: str, translation: str) -> bool:
    source_placeholders = [canonical_placeholder(item) for item in placeholders_for(source) if not item.startswith("${")]
    source_placeholders += SHORTCUT_RE.findall(source)
    translation_placeholders = [canonical_placeholder(item) for item in placeholders_for(translation) if not item.startswith("${")]
    translation_placeholders += SHORTCUT_RE.findall(translation)
    return sorted(source_placeholders) == sorted(translation_placeholders)


CACHE_PATH = Path("/tmp/listenify-translation-cache.json")
CACHE_LOCK = threading.Lock()


def load_translation_cache() -> dict[str, dict[str, str]]:
    try:
        data = json.loads(CACHE_PATH.read_text(encoding="utf-8"))
        if isinstance(data, dict):
            return {str(k): v for k, v in data.items() if isinstance(v, dict)}
    except (OSError, json.JSONDecodeError):
        pass
    return {}


def save_translation_cache(cache: dict[str, dict[str, str]]) -> None:
    temporary = CACHE_PATH.with_suffix(".tmp")
    temporary.write_text(json.dumps(cache, ensure_ascii=False, sort_keys=True), encoding="utf-8")
    temporary.replace(CACHE_PATH)


def cache_lookup(cache: dict[str, dict[str, str]], target: str, source: str) -> str | None:
    with CACHE_LOCK:
        return cache.get(target, {}).get(source)


def cache_store(cache: dict[str, dict[str, str]], target: str, source: str, value: str) -> None:
    with CACHE_LOCK:
        cache.setdefault(target, {})[source] = value


def simple_catalog_value(text: str, state: str = "machine_translated") -> dict:
    return {"stringUnit": {"state": state, "value": text}}


def translate_simple_entries(
    catalog: dict,
    locales: list[str],
    overwrite: bool,
    workers: int,
    chunk_size: int,
) -> tuple[int, list[str]]:
    strings = catalog.get("strings", {})
    items: list[tuple[str, str]] = []
    for key, entry in strings.items():
        if not key or not isinstance(entry, dict):
            continue
        source = positionalize(source_text(key, entry))
        if not has_translatable_text(source):
            continue
        if "variations" in entry.get("localizations", {}).get("en", {}):
            continue
        items.append((key, source))

    problems: list[str] = []
    written = 0
    cache = load_translation_cache()

    def translate_locale(locale: str) -> tuple[str, dict[str, str], list[str]]:
        target = TARGET_LOCALES[locale]
        needed: list[tuple[str, str]] = []
        existing: dict[str, str] = {}
        for key, source in items:
            entry = strings[key]
            localizations = entry.setdefault("localizations", {})
            current = localizations.get(locale, {})
            current_value = current.get("stringUnit", {}).get("value")
            if current_value and not overwrite:
                existing[key] = current_value
            else:
                cached = cache_lookup(cache, target, source)
                if cached and placeholders_match(source, cached):
                    existing[key] = cached
                else:
                    needed.append((key, source))
        translated: dict[str, str] = dict(existing)
        failures: list[str] = []
        for start in range(0, len(needed), chunk_size):
            batch = needed[start : start + chunk_size]
            protected_batch = []
            token_batch = []
            for _, source in batch:
                protected, tokens = protect(source)
                protected_batch.append(protected)
                token_batch.append(tokens)
            try:
                output = translate_batch(protected_batch, target)
            except Exception as error:
                failures.extend(f"{key}: translation request failed: {error}" for key, _ in batch)
                continue
            print(f"{locale}: {min(start + len(batch), len(needed))}/{len(needed)}", flush=True)
            for (key, source), protected, tokens, raw in zip(batch, protected_batch, token_batch, output):
                value = restore(raw.strip(), tokens)
                if not placeholders_match(source, value):
                    try:
                        individual_protected, individual_tokens = protect(source)
                        value = restore(
                            google_translate(individual_protected.replace("\n", "\\n"), target).replace("\n", " ").strip(),
                            individual_tokens,
                        )
                    except Exception:
                        pass
                if not value:
                    failures.append(f"{key}: empty translation")
                    continue
                if not placeholders_match(source, value):
                    failures.append(f"{key}: placeholder mismatch: {value!r}")
                    continue
                translated[key] = value
                cache_store(cache, target, source, value)
            with CACHE_LOCK:
                save_translation_cache(cache)
        return locale, translated, failures

    with concurrent.futures.ThreadPoolExecutor(max_workers=workers) as executor:
        results = list(executor.map(translate_locale, locales))

    for locale, translations, failures in results:
        problems.extend(f"{locale}: {failure}" for failure in failures)
        for key, value in translations.items():
            localizations = strings[key].setdefault("localizations", {})
            localizations[locale] = simple_catalog_value(value)
            written += 1
        print(f"{locale}: {len(translations)} simple entries, {len(failures)} skipped", flush=True)
    return written, problems


def plural_categories(locale: str) -> list[str]:
    if locale in {"ja", "ko", "zh-Hans", "zh-Hant", "vi", "th", "id", "ms", "fil"}:
        return ["other"]
    if locale == "ar":
        return ["zero", "one", "two", "few", "many", "other"]
    if locale in {"ru", "uk", "pl", "cs", "sk", "hr"}:
        return ["one", "few", "many", "other"]
    if locale == "ro":
        return ["one", "few", "other"]
    return ["one", "other"]


def example_number(category: str) -> int:
    return {"zero": 0, "one": 1, "two": 2, "few": 3, "many": 11, "other": 5}[category]


def replace_number_with_placeholder(translated: str, number: int) -> str:
    return translated.replace(str(number), "%lld", 1)


def manual_plural_overrides(locale: str) -> dict[str, dict[str, str]]:
    """Small reviewed corrections for plural categories machine systems often lexicalize as words."""
    if locale == "ar":
        return {
            "%lld duplicate tracks detected": {
                "one": "تم اكتشاف %lld مسار مكرر",
                "two": "تم اكتشاف %lld مسارين مكررين",
            },
            "%lld minutes": {"one": "%lld دقيقة", "two": "%lld دقيقتان"},
            "%lld songs": {"one": "%lld أغنية", "two": "%lld أغنيتان"},
        }
    if locale == "he":
        return {
            "%lld duplicate tracks detected": {"one": "זוהתה %lld רצועה כפולה"},
            "%lld minutes": {"one": "%lld דקה"},
            "%lld songs": {"one": "%lld שיר"},
        }
    return {}


def translate_plural_entries(catalog: dict, locales: list[str]) -> int:
    strings = catalog.get("strings", {})
    written = 0
    plural_keys = []
    for key, entry in strings.items():
        plural = entry.get("localizations", {}).get("en", {}).get("variations", {}).get("plural")
        if plural:
            plural_keys.append((key, plural))
    if not plural_keys:
        return 0

    for locale in locales:
        target = TARGET_LOCALES[locale]
        categories = plural_categories(locale)
        prompts: list[str] = []
        references: list[tuple[str, str, str, int]] = []
        for key, plural in plural_keys:
            for category in categories:
                source_category = "one" if category in {"zero", "one"} else "other"
                source = plural.get(source_category, plural.get("other", {})).get("stringUnit", {}).get("value", key)
                number = example_number(category)
                prompts.append(source.replace("%lld", str(number), 1))
                references.append((key, category, source, number))
        output = translate_batch(prompts, target)
        grouped: dict[str, dict[str, dict]] = {}
        for (key, category, source, number), translated in zip(references, output):
            value = replace_number_with_placeholder(translated.strip(), number).replace("\u00a0", " ")
            if placeholders_match(source, value):
                grouped.setdefault(key, {})[category] = simple_catalog_value(value)
        for key, override_variants in manual_plural_overrides(locale).items():
            for category, value in override_variants.items():
                grouped.setdefault(key, {})[category] = simple_catalog_value(value)
        for key, variants in grouped.items():
            entry = strings[key]
            localizations = entry.setdefault("localizations", {})
            localizations[locale] = {"variations": {"plural": variants}}
            written += len(variants)
        print(f"{locale}: {sum(len(v) for v in grouped.values())} plural variants", flush=True)
    return written


def load_catalog(path: Path) -> dict:
    return json.loads(path.read_text(encoding="utf-8"))


def save_catalog(path: Path, catalog: dict) -> None:
    path.write_text(
        json.dumps(catalog, ensure_ascii=False, indent=2, sort_keys=True) + "\n",
        encoding="utf-8",
    )


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("catalog", type=Path)
    parser.add_argument("--locales", nargs="*", default=list(TARGET_LOCALES))
    parser.add_argument("--overwrite", action="store_true")
    parser.add_argument("--workers", type=int, default=10)
    parser.add_argument("--chunk-size", type=int, default=80)
    parser.add_argument("--dry-run", action="store_true")
    args = parser.parse_args()

    unknown = sorted(set(args.locales) - set(TARGET_LOCALES))
    if unknown:
        parser.error(f"unsupported locales: {', '.join(unknown)}")

    catalog = load_catalog(args.catalog)
    simple_count, problems = translate_simple_entries(
        catalog,
        args.locales,
        overwrite=args.overwrite,
        workers=args.workers,
        chunk_size=args.chunk_size,
    )
    plural_count = translate_plural_entries(catalog, args.locales)
    print(f"simple entries written: {simple_count}")
    print(f"plural variants written: {plural_count}")
    if problems:
        print(f"skipped/problem entries: {len(problems)}", file=sys.stderr)
        for problem in problems[:80]:
            print(problem, file=sys.stderr)
    if not args.dry_run:
        save_catalog(args.catalog, catalog)
    return 1 if problems else 0


if __name__ == "__main__":
    raise SystemExit(main())
