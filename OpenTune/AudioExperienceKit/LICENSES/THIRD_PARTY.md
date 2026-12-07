# Third-party components

The Audio Experience package contains **no vendored third-party source code, no package
dependencies and no model weights**.

| Category | Status |
|---|---|
| Swift Package dependencies | none |
| Vendored C/C++ libraries | none |
| Copied algorithms with attribution requirements | none known; the DSP and codec kernels are original implementations |
| Bundled fonts, images, audio | none |
| Bundled HRTF/SOFA datasets | none |
| Bundled ML models | none |

## System libraries and frameworks

The package links libraries provided by the operating system, not vendored copies:

- **SQLite** (`sqlite3`) — linked by `AEPersistence` for the on-device catalog. It is the system
  library supplied by Apple's SDK, not a bundled build. Its use is governed by the OS licence.
- **Apple frameworks** — Foundation, Accelerate, AudioToolbox, CoreAudio, AVFoundation, CoreMotion,
  SwiftUI, Swift Charts and os. They are used through the SDK and are not redistributed here.

## Datasets you supply

If you add a SOFA/HRIR dataset, an impulse-response library or any other third-party asset, you are
responsible for its licence and attribution. Record the dataset name and licence in
[`NOTICE.md`](NOTICE.md) and keep the licence text alongside the asset. The SDK's
`AEHRTFProvenance.measured(dataset:license:)` exists so the licence travels with the render.

## Reporting an omission

If you believe a component is missing from this list, open an issue with the file path and the
licence you believe applies. Do not add the component to a release until the entry is resolved.
