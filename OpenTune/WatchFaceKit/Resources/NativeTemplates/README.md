# Native Templates

Place **genuine** `.watchface` files exported through Apple's Watch app here.
Listenify never fabricates, edits or unpacks these files.

Layout (single-file exports from Apple's Watch app):

```
NativeTemplates/
├── modular/   Listenify-Modular.watchface, Listenify-Modular-Minimal.watchface
├── photos/    Listenify-Photos.watchface
├── analog/    Listenify-Analog.watchface
└── other/     Listenify-Digital.watchface
```

A flat file directly under `NativeTemplates/` is also accepted by the
registration tool. Missing files are listed as blockers; they are **not**
included in `TemplateManifests/bundled-templates.json` and are never marked
validated.

## Register exported files

From the repository root:

```bash
python3 OpenTune/tools/register_watchface_templates.py --dry-run
python3 OpenTune/tools/register_watchface_templates.py
```

The tool computes the SHA-256 checksum and size, matches the file against
`TemplateManifests/template-catalog.json`, and writes
`TemplateManifests/bundled-templates.json` with **only present files**. Runtime
validation still re-checks every file before installation is offered.

See `OpenTune/WatchFaceKit/WatchFaceKit-TemplateAcquisition.md` for the full
export checklist.
