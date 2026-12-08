# Resources

This directory is intentionally empty of binary assets.

## What is not bundled

- **No audio.** Every test signal and benchmark signal is generated at runtime.
- **No HRTF/SOFA dataset.** A measured HRTF is licensed data; the SDK cannot redistribute one.
- **No ML model weights.** Separation and analysis use deterministic signal processing in this
  package; a host that plugs in a separation model supplies its own weights and licence.
- **No artwork, fonts or lyrics.** Artwork in a container comes from the user's own file.
- **No default impulse responses.** Room acoustics is generated from geometry and an FDN design.

## Adding a SOFA file (user-supplied HRTF)

`SOFADatasetLoader.load(url:)` accepts any path the host can read. A reasonable convention for
Listenify is:

```
Application Support/OpenTune/AudioExperience/HRTF/<dataset-name>.sofa
```

Loading is explicit; the SDK does not scan that folder automatically:

```swift
let hrir = try SOFADatasetLoader.load(url: sofaURL)
let bank = try await sdk.binauralFilters(for: hrir, order: 2)
```

Requirements enforced by the loader:

| Requirement | Limit |
|---|---|
| File size | ≤ 256 MiB |
| `Data.IR` dimensions | `[direction][receiver][tap]`, numeric |
| Receivers | exactly 2 |
| Taps | ≤ 4 096 |
| `Data.SamplingRate` | present, positive |
| `SourcePosition` | `[direction][3]`, spherical degrees/metres |
| HDF5 layout | contiguous datasets; chunked datasets are rejected |

`SOFADatasetLoader.Metadata` reads those fields without building the filter bank, so an import UI can
preview a file before accepting it.

## Responsibility

Keep the dataset's licence text next to the file and show the dataset name and licence in the UI.
Register the dataset in [`../LICENSES/NOTICE.md`](../LICENSES/NOTICE.md) when it ships with a host
application. Do not commit licensed HRTF data to this repository.
