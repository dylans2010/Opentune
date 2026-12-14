#!/usr/bin/env python3
"""Checks Listenify's Siri action registry against the App Intents metadata Xcode extracted.

Usage: tools/validate_siri_registry.py /path/to/OpenTune.app

The registry (`SiriActionRegistry`) is built from intent types, so an entry cannot exist without
its App Intent. This script checks the other direction and the system limits, using the built
`Metadata.appintents/extract.actionsdata`:

  * every extracted App Intent is listed in the registry (nothing implemented is missing),
  * every registry entry was extracted (nothing obsolete),
  * no intent is listed twice,
  * each `catalog` descriptor names its own intent type,
  * tool intents stay within the 40-per-app limit and App Shortcuts within 10,
  * the App Shortcuts in the binary match `ListenifyAppShortcuts.intentIdentifiers`.

Exit status 0 means consistent; 1 means at least one problem was found.
"""
import json
import pathlib
import re
import sys

TOOL_LIMIT = 40
SHORTCUT_LIMIT = 10
ROOT = pathlib.Path(__file__).resolve().parent.parent
SIRI = ROOT / "OpenTune" / "Siri"

# WidgetKit control/configuration intents are extracted as App Intents metadata, but they are
# configuration and control-surface plumbing rather than conversational Siri directory actions.
# They are tracked separately so a control cannot silently disappear from the binary while keeping
# the Siri action catalogue free of duplicate system-control-only entries.
SYSTEM_CONTROL_INTENTS = {
    "SCSystemControlIntent", "SCNavigationControlIntent", "SCSetControlValueIntent",
    "SCPlaylistControlIntent", "SCArtistControlIntent", "SCAlbumControlIntent",
    "SCDJModeControlIntent", "SCRadioStationControlIntent", "SCSleepTimerControlIntent",
    "SCAudioEffectControlIntent", "SCPlaybackModeControlIntent",
    "SCControlConfigurationIntent", "SCNavigationConfigurationIntent",
    "SCPlaylistConfigurationIntent", "SCArtistConfigurationIntent", "SCAlbumConfigurationIntent",
    "SCDJModeConfigurationIntent", "SCRadioStationConfigurationIntent",
    "SCSleepTimerConfigurationIntent", "SCAudioEffectConfigurationIntent",
    "SCPlaybackModeConfigurationIntent",
}


def registry_entries():
    entries = []
    for path in sorted(SIRI.rglob("*.swift")):
        text = path.read_text()
        for block in re.findall(r"static (?:let|var) \w+Intents: \[any SiriCataloguedIntent\.Type\] = \[(.*?)\]", text, re.S):
            entries += re.findall(r"(\w+)\.self", block)
    return entries


def catalog_mismatches():
    problems = []
    for path in sorted(SIRI.rglob("*.swift")):
        text = path.read_text()
        owner = None
        for line in text.splitlines():
            match = re.match(r"\s*(?:struct|extension) (\w+)", line)
            if match:
                owner = match.group(1)
            used = re.search(r"SiriActionDescriptor\(\s*$", line)
            named = re.match(r"\s*(\w+)\.self, \.\w+, \"", line)
            if named and owner and named.group(1) != owner and not used:
                problems.append(f"{path.name}: descriptor in {owner} names {named.group(1)}")
    return problems


def shortcut_identifiers():
    text = (SIRI / "ListenifyAppShortcuts.swift").read_text()
    body = text[text.index("static var intentIdentifiers"):]
    return set(re.findall(r"\"(\w+Intent)\"", body))


def main():
    if len(sys.argv) != 2:
        print(__doc__)
        return 1
    data_path = pathlib.Path(sys.argv[1]) / "Metadata.appintents" / "extract.actionsdata"
    if not data_path.exists():
        print(f"error: {data_path} not found. Build the app first.")
        return 1
    data = json.loads(data_path.read_text())
    all_extracted = set(data["actions"])
    extracted = all_extracted - SYSTEM_CONTROL_INTENTS
    missing_system_controls = sorted(SYSTEM_CONTROL_INTENTS - all_extracted)
    unknown_system_controls = sorted(all_extracted & SYSTEM_CONTROL_INTENTS - SYSTEM_CONTROL_INTENTS)
    listed = registry_entries()
    problems = []
    problems += [f"system control metadata missing: {name}" for name in missing_system_controls]
    problems += [f"unexpected system control metadata: {name}" for name in unknown_system_controls]

    duplicates = sorted({name for name in listed if listed.count(name) > 1})
    problems += [f"duplicate registry entry: {name}" for name in duplicates]
    problems += [f"implemented but missing from the registry: {name}" for name in sorted(extracted - set(listed))]
    problems += [f"in the registry but not extracted (obsolete?): {name}" for name in sorted(set(listed) - extracted)]
    problems += catalog_mismatches()

    tools = sorted(
        name for name, action in data["actions"].items()
        if any("ool" in json.dumps(item) for item in action.get("systemProtocolMetadataV2", []) + action.get("systemProtocols", []))
    )
    if len(tools) > TOOL_LIMIT:
        problems.append(f"{len(tools)} tool intents; the limit is {TOOL_LIMIT}")

    shortcuts = [item.get("actionIdentifier") for item in data.get("autoShortcuts", [])]
    if len(shortcuts) > SHORTCUT_LIMIT:
        problems.append(f"{len(shortcuts)} App Shortcuts; the limit is {SHORTCUT_LIMIT}")
    declared = shortcut_identifiers()
    problems += [f"App Shortcut not in intentIdentifiers: {name}" for name in sorted(set(shortcuts) - declared)]
    problems += [f"intentIdentifiers lists an intent with no App Shortcut: {name}" for name in sorted(declared - set(shortcuts))]

    schemas = sorted(name for name, action in data["actions"].items() if action.get("assistantDefinedSchemas"))
    print(f"App Intents extracted:  {len(extracted)}")
    print(f"Registry entries:       {len(listed)}")
    print(f"App Entities:           {len(data.get('entities', {}))}")
    print(f"App Enums:              {len(data.get('enums', {}))}")
    print(f"Apple schema intents:   {len(schemas)}")
    print(f"Tool intents:           {len(tools)} (limit {TOOL_LIMIT})")
    print(f"App Shortcuts:          {len(shortcuts)} (limit {SHORTCUT_LIMIT})")
    print(f"System Control intents: {len(all_extracted & SYSTEM_CONTROL_INTENTS)}")
    if problems:
        print("\nProblems:")
        for problem in problems:
            print(f"  - {problem}")
        return 1
    print("\nRegistry and metadata are consistent.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
