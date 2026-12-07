# Quickstart

## Initialise once

```swift
import AudioExperienceKit

let storage = FileManager.default
    .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("OpenTune/AudioExperience")

let experience = try await AudioExperience.initialize(
    configuration: .default,
    hostBridge: MyHostBridge(),
    storageRoot: storage
)
```

Initialise exactly one `AudioExperience` per process. It owns one playback host, one analysis
engine, one scheduler and one persistence store.

## Analyse and optimize

```swift
let report = try await experience.inspectSource(at: fileURL)
let analysis = try await experience.analyzeFile(at: fileURL, includeWaveform: false)
let profile = try await experience.optimize(
    track: AETrackDescriptor(
        id: trackID,
        title: title,
        durationSeconds: report.durationSeconds,
        provenance: report.provenance
    ),
    intelligence: analysis
)
```

Show **OpenTunes Optimized** only when `profile.verification.state == .optimized`.

## Play back

```swift
try await experience.playFile(at: fileURL, track: descriptor, mode: .adaptive)
let path = await experience.signalPath()
let null = try await experience.verifyOriginalAudio()
```

`verifyOriginalAudio()` renders the loaded buffer through the bypass path and reports the maximum
sample difference. In Original Audio mode it is zero.
