#!/usr/bin/env python3
"""Register genuine exported .watchface files for Listenify WatchFaceKit.

This utility never creates or edits .watchface packages. It scans the
developer-provided files in WatchFaceKit/Resources/NativeTemplates, computes
the same fingerprints as the app (WFKTemplateIntegrityValidator), matches them
against WatchFaceKit/Resources/TemplateManifests/template-catalog.json, and
writes WatchFaceKit/Resources/TemplateManifests/bundled-templates.json with
ONLY the files that actually exist. Missing files are reported as explicit
blockers and are never marked validated.

Usage (from the repository root):
  python3 OpenTune/tools/register_watchface_templates.py --dry-run
  python3 OpenTune/tools/register_watchface_templates.py
  python3 OpenTune/tools/register_watchface_templates.py --check
"""

from __future__ import annotations

import argparse
import datetime as dt
import hashlib
import json
import os
import stat
import sys
from pathlib import Path
from typing import Any

FAMILY_DIRS = {
    "modular": "modular",
    "photos": "photos",
    "analog": "analog",
    "digital": "other",
    "other": "other",
}
MAX_NATIVE_BYTES = 20 * 1024 * 1024
EXTENSION = "watchface"
PREVIEW_EXTENSIONS = ("png", "jpg", "jpeg")


def sha256_hex(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def fingerprint_file(path: Path) -> tuple[str, int]:
    """SHA-256 and size of a single-file package."""
    if path.is_symlink() or not path.is_file():
        raise ValueError("not a regular file")
    size = path.stat().st_size
    if size == 0:
        raise ValueError("file is empty")
    if size > MAX_NATIVE_BYTES:
        raise ValueError("file is larger than the supported limit")
    data = path.read_bytes()
    return sha256_hex(data), size


def fingerprint_directory(path: Path) -> tuple[str, int]:
    """Deterministic directory digest matching WFKTemplateIntegrityValidator:
    for each regular file in sorted relative-path order, hash
    relativePath + NUL + size + NUL + raw 32-byte SHA-256 + LF."""
    entries: list[tuple[str, Path]] = []
    for current, dirs, files in os.walk(path, followlinks=False):
        dirs[:] = sorted(d for d in dirs if not d.startswith("."))
        for name in files:
            if name.startswith("."):
                continue
            full = Path(current) / name
            if full.is_symlink():
                raise ValueError("package contains a symbolic link")
            mode = full.stat().st_mode
            if not stat.S_ISREG(mode):
                continue
            rel = full.relative_to(path).as_posix()
            entries.append((rel, full))
    entries.sort(key=lambda item: item[0])
    if not entries:
        raise ValueError("package is empty")
    digest = hashlib.sha256()
    total = 0
    for rel, full in entries:
        data = full.read_bytes()
        total += len(data)
        if total > MAX_NATIVE_BYTES:
            raise ValueError("package is larger than the supported limit")
        digest.update(rel.encode("utf-8"))
        digest.update(b"\x00")
        digest.update(str(len(data)).encode("ascii"))
        digest.update(b"\x00")
        digest.update(hashlib.sha256(data).digest())
        digest.update(b"\n")
    if total == 0:
        raise ValueError("package is empty")
    return digest.hexdigest(), total


def fingerprint(path: Path) -> tuple[str, int]:
    if path.is_dir():
        return fingerprint_directory(path)
    return fingerprint_file(path)


def locate_template(native_dir: Path, template: dict[str, Any]) -> Path | None:
    file_name = str(template.get("fileName", ""))
    if not file_name or "/" in file_name or "\\" in file_name or file_name.startswith("."):
        return None
    family = str(template.get("faceFamily", "other"))
    subdir = FAMILY_DIRS.get(family, "other")
    candidates = [
        native_dir / subdir / file_name,
        native_dir / file_name,
    ]
    for candidate in candidates:
        if candidate.exists() or candidate.is_symlink():
            return candidate
    return None


def preview_status(resources_dir: Path, template: dict[str, Any]) -> str:
    raw = template.get("previewAssetName")
    if not raw:
        return "none"
    preview_dir = resources_dir / "TemplatePreviews"
    name = str(raw)
    if "." in name:
        if (preview_dir / name).is_file():
            return "present"
    else:
        for ext in PREVIEW_EXTENSIONS:
            if (preview_dir / f"{name}.{ext}").is_file():
                return "present"
    return "missing"


def utc_now_iso() -> str:
    return dt.datetime.now(dt.timezone.utc).replace(microsecond=0).isoformat().replace("+00:00", "Z")


def build_bundled_manifest(
    catalog: dict[str, Any], resources_dir: Path
) -> tuple[dict[str, Any], list[str], list[str]]:
    native_dir = resources_dir / "NativeTemplates"
    templates_out: list[dict[str, Any]] = []
    missing: list[str] = []
    warnings: list[str] = []

    for template in catalog.get("templates", []):
        template_id = str(template.get("id", "<no-id>"))
        file_name = str(template.get("fileName", ""))
        if not file_name.lower().endswith(f".{EXTENSION}"):
            warnings.append(f"{template_id}: fileName does not end with .{EXTENSION}; skipped")
            continue
        found = locate_template(native_dir, template)
        if found is None:
            missing.append(
                f"{template_id}: missing NativeTemplates/{FAMILY_DIRS.get(str(template.get('faceFamily', 'other')), 'other')}/{file_name}"
            )
            continue
        try:
            checksum, size = fingerprint(found)
        except (OSError, ValueError) as error:
            warnings.append(f"{template_id}: {found.name} could not be registered ({error})")
            continue
        entry = dict(template)
        entry["distributionSource"] = "bundled"
        entry["origin"] = "bundled"
        entry["sha256"] = checksum
        entry["fileSizeBytes"] = size
        entry["validationStatus"] = "unvalidated"
        entry["validatedAt"] = "1970-01-01T00:00:00Z"
        entry["releaseStatus"] = "published"
        templates_out.append(entry)
        if preview_status(resources_dir, template) == "missing":
            warnings.append(
                f"{template_id}: preview asset {template.get('previewAssetName')} is missing from TemplatePreviews (optional)"
            )

    templates_out.sort(key=lambda item: str(item.get("id", "")))
    manifest = {
        "schemaVersion": 1,
        "channel": "bundled",
        "generatedAt": utc_now_iso(),
        "templates": templates_out,
    }
    return manifest, missing, warnings


def main() -> int:
    parser = argparse.ArgumentParser(description="Register exported .watchface templates for Listenify.")
    default_root = Path(__file__).resolve().parents[2]
    default_resources = default_root / "OpenTune" / "WatchFaceKit" / "Resources"
    parser.add_argument("--resources-dir", type=Path, default=default_resources)
    parser.add_argument("--catalog", type=Path, default=None, help="Defaults to <resources>/TemplateManifests/template-catalog.json")
    parser.add_argument("--output", type=Path, default=None, help="Defaults to <resources>/TemplateManifests/bundled-templates.json")
    parser.add_argument("--dry-run", action="store_true", help="Report results without writing the manifest")
    parser.add_argument("--check", action="store_true", help="Exit 1 if the existing manifest is out of date")
    parser.add_argument("--strict", action="store_true", help="Exit 1 when any required template file is missing")
    args = parser.parse_args()

    resources_dir: Path = args.resources_dir
    catalog_path: Path = args.catalog or resources_dir / "TemplateManifests" / "template-catalog.json"
    output_path: Path = args.output or resources_dir / "TemplateManifests" / "bundled-templates.json"

    if not catalog_path.is_file():
        print(f"ERROR: catalog not found: {catalog_path}", file=sys.stderr)
        return 1
    try:
        catalog = json.loads(catalog_path.read_text(encoding="utf-8"))
    except json.JSONDecodeError as error:
        print(f"ERROR: catalog is not valid JSON: {error}", file=sys.stderr)
        return 1

    manifest, missing, warnings = build_bundled_manifest(catalog, resources_dir)
    present = manifest["templates"]

    print("WatchFaceKit native template registration")
    print(f"  Catalog: {catalog_path}")
    print(f"  Output:  {output_path}")
    print(f"  Present and registered: {len(present)} of {len(catalog.get('templates', []))}")
    for entry in present:
        print(f"    OK       {entry['id']}  ->  {entry['fileName']}  ({entry['fileSizeBytes']} bytes)  sha256={entry['sha256']}")
    for item in missing:
        print(f"    MISSING  {item}")
    for item in warnings:
        print(f"    WARNING  {item}")

    if not present:
        print("No genuine .watchface files were found. Native installation stays unavailable until they are exported,")
        print("registered here, and validated on physical hardware. No entries are fabricated or marked validated.")

    if args.check:
        if not output_path.is_file():
            print("CHECK FAILED: bundled-templates.json does not exist")
            return 1
        try:
            existing = json.loads(output_path.read_text(encoding="utf-8"))
        except json.JSONDecodeError as error:
            print(f"CHECK FAILED: existing manifest is not valid JSON: {error}")
            return 1
        if existing.get("templates") != manifest["templates"]:
            print("CHECK FAILED: bundled-templates.json is out of date. Re-run without --check.")
            return 1
        print("CHECK OK: bundled-templates.json matches the files on disk.")
        return 1 if (args.strict and missing) else 0

    if not args.dry_run:
        output_path.parent.mkdir(parents=True, exist_ok=True)
        output_path.write_text(json.dumps(manifest, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
        print(f"Wrote {output_path} with {len(present)} verified-present template(s).")
    else:
        print("Dry run: no files were written.")

    return 1 if (args.strict and missing) else 0


if __name__ == "__main__":
    sys.exit(main())
