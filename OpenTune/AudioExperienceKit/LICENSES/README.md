# Third-party data, standards and attributions

Audio Experience ships **no third-party source code** and **no measured HRTF dataset**. All DSP,
codec, container and analysis code is first-party.

## Standards referenced

- **ITU-R BS.1770-5** — loudness and true-peak measurement. Implemented from the published
  specification; an EBU Tech 3341 sine test signal is used in the DSP tests.
- **EBU R128** — loudness normalization practice.
- **AES69 / SOFA** — HRIR dataset convention. The loader is first-party; users may supply their own
  licensed SOFA files. No dataset is redistributed.
- **Standard DSP literature** — biquad and Linkwitz-Riley crossover designs use the classic public
  design equations.

## Synthetic assets

- `AEProceduralHRTFProvider` generates HRTFs from a rigid-sphere head model. It is labelled
  `syntheticSphericalHead` everywhere and is not a measurement of any person.
- Test signals (sine, clicks, noise) are generated at runtime. No copyrighted audio is bundled.

## If a measured dataset is added later

Add it under `Resources/HRTF/` with its license, attribution and a SHA-256 manifest, and record the
provenance as `.measured(dataset:license:)` so the UI can name it. Never present a synthetic model as
measured.
