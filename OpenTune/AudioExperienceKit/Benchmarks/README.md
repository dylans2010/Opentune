# Benchmarks

No benchmark numbers are published in this repository. Throughput depends on the device, build
configuration, thermal state, sample rate, channel count and material. Run the harness on the machine
you care about and record the environment with the result.

## Commands

```sh
cd OpenTune/AudioExperienceKit
swift build -c release --product ae

.build/release/ae benchmark --json
.build/release/ae benchmark --codec --json
.build/release/ae benchmark --dsp --json
.build/release/ae benchmark --mir --json
```

The harness generates deterministic signals, measures them with a monotonic clock and prints only
measured values. `--json` is machine-readable and contains no progress text.

Targeted test suites also report timing-independent invariants (bit-exactness, null verification,
gate outcomes), which are the checks that should gate a release:

```sh
swift test --filter "AECodecTests."
swift test --filter "AEPlaybackIntegrationTests."
```

## Environment block

Record this with every run:

| Field | Value |
|---|---|
| Date | |
| Commit | |
| Device / model | |
| OS version | |
| Swift version | |
| Build configuration | release |
| Sample rate / channels / bit depth | |
| Material | generated signal (`ae benchmark`) |

## Results template

Leave cells empty until you have measured them. Do not copy numbers from another machine or another
build.

### Codec

| Operation | Material | Frames | Wall time (s) | Realtime factor | Encoded bytes | Ratio |
|---|---|---:|---:|---:|---:|---:|
| AELC encode (balanced) | | | | | | |
| AELC decode | | | | | | |
| AELC encode (archival) | | | | | | |

### DSP

| Operation | Block size | Channels | Wall time (s) | Realtime factor |
|---|---:|---:|---:|---:|
| Render graph (adaptive) | | | | |
| Convolver | | | | |
| HOA render (order 2) | | | | |
| Binaural render | | | | |

### MIR

| Stage | Duration (s of audio) | Wall time (s) | Realtime factor |
|---|---:|---:|---:|
| Full analysis | | | |
| Beat/downbeat only | | | |
| Fingerprint only | | | |

## Reading results

- Realtime factor = audio seconds processed ÷ wall seconds. A value of 10 means ten seconds of audio
  per second of compute.
- Compare only runs with the same build configuration, sample rate, channel count and material.
- A number from `ae benchmark` is a measurement of that run, not a guarantee or a certification.
