# AESignalPath diagnostic bundle v1

Status: implemented · Bundle format version 1 · Last reviewed against `Sources/AEDiagnostics`

A diagnostic bundle is a **directory** of JSON and JSON Lines files, written atomically from a
staging directory. It is not a ZIP and contains no audio, stems, lyrics, artwork pixels or user
identifiers. The bundle is designed to be inspected with ordinary text tools.

## 1. Directory layout

```
<bundle>/
  manifest.json
  events.jsonl
  system.json
  storage.json
  telemetry.json
  latency.json
  capabilities.json
  graph.json          # optional, only when a graph snapshot was supplied
```

The exporter creates a sibling staging directory, writes every file, then moves the staging
directory to the destination in one operation. If the destination already exists the export fails
rather than merging into stale data; a failed write removes the staging directory.

## 2. `manifest.json`

| Field | Type | Meaning |
|---|---|---|
| `formatVersion` | int | `1` |
| `createdAt` | date | bundle creation time (JSON date) |
| `sdkVersion` | string | `AEVersionInfo.sdkVersion`, currently `1.0.0` |
| `containerSpecVersion` | string | `AEBF v1.0` |
| `codecSpecVersion` | string | `AELC v1.0` |
| `redaction` | string | human-readable redaction summary |
| `eventCount` | int | number of events written to `events.jsonl` |
| `files` | array | `{ name, byteCount, sha256 }` for every other file |
| `note` | string | fixed statement that the bundle contains no media or identifiers |

`files` is sorted by name and includes each file's SHA-256 so a bundle can be integrity-checked
without opening it.

## 3. `events.jsonl`

One JSON object per line, in emission order, after redaction. Each event originates from
`AEDiagnosticEvent` and contains a level, subsystem, message, timestamp and a string-keyed field map.
No absolute path, file name, track title, artist or device serial is emitted when the default policy
is active.

## 4. `system.json`

Static environment description: SDK and spec versions, build flags, OS and architecture identifiers,
and the capability audit inputs. It contains no host user name or home directory.

## 5. `storage.json`

An `AEStorageReport`: total bytes, per-category usage and the configured quota. Categories are
counts and byte totals only; no file names.

## 6. `telemetry.json`

```json
{
  "telemetry": { "...": "AERealtimeTelemetry" },
  "watchdog": { "...": "drained watchdog snapshot" }
}
```

`telemetry` is the latest real-time snapshot (render load, underruns, queue depth, sample rate,
channel count, active path). The watchdog section records deadline misses and the quality-shedding
state. Every number is measured; absent values remain absent rather than being filled with zeros.

## 7. `latency.json`

The drainer's latency histogram: bucket boundaries and counts, plus the total observation count. It is
sufficient to recompute percentiles exactly at the bucket resolution.

## 8. `capabilities.json`

The output of `AECapabilityAuditFormatter.audit(capabilities)`: every capability flag with a boolean
and a short explanation of why it is available or unavailable in this build/environment. This file is
the honest answer to "what can this device actually do".

## 9. `graph.json` (optional)

Present only when the caller supplies an `AEDiagnosticGraphSnapshot`. It lists nodes, their kinds,
connection edges and the compiled block size. It contains no audio buffers.

## 10. Redaction policy

`AEDiagnosticRedactionPolicy`:

| Field | Default | Effect |
|---|---|---|
| `redactPaths` | `true` | replaces absolute paths with a stable placeholder |
| `redactFileNames` | `true` | removes file names while keeping extensions where useful |
| `userHomeDirectory` | `NSHomeDirectory()` | prefix replaced before path redaction |

`summary` is one of "paths and file names redacted", "paths redacted", "file names redacted" or
"no redaction", and is copied into the manifest verbatim.

## 11. Guarantees

- A bundle is created only by `PrivacySafeDiagnosticBundleExporter.export(to:...)`; there is no
  partial bundle visible at the destination.
- Every file is JSON or JSON Lines and is UTF-8.
- The manifest's SHA-256 list covers the exact bytes written.
- The bundle never contains media, model weights, credentials or session tokens.
- Export does not include telemetry recorded after the drain that produced it.

## 12. Versioning

`formatVersion` is `1`. New optional files must be listed in `manifest.files` and must remain JSON.
Consumers must ignore unknown files and unknown JSON keys.
