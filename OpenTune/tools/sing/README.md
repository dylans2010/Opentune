# Listenify Sing — model tooling

This folder is the Mac-side half of Sing. It does **not** run on the Linux
VM that hosts this repo, and nothing here is part of the app bundle.

## What Sing is

Sing separates a downloaded song into a vocals stem and an instrumental
stem, entirely on-device, so the listener can lower (or remove) the vocals
while the song plays. Architecture: chunked **offline** processing plus
cached stems — never real-time. Sing only works where the app can read
decoded local PCM (a downloaded song or a local import). Stream-only songs
are ineligible, visibly, with a reason.

## Models

| Model | Size | Vocals SDR | Licence | Status |
|---|---|---|---|---|
| SCNet (standard) | 12.9 MB int8 ONNX / ~23 MB fp16 | 9.88 dB | **MIT, confirmed in writing by the author** (starrytong/SCNet#35, 2026-07-17) | **Conversion pending** — no Core ML artifact yet |
| UVR MDX-Net Voc FT | ~32 MB `.mlpackage` | unverified | MIT + credit | **Downloadable now** — ready artifact, verified hashes |
| Open-Unmix UMX-HQ vocals | 17.8 MB fp16 | 6.75 dB | MIT (Zenodo 3370489) | Not validated — no published SHA-256, no verified Core ML contract |

Fallback order is SCNet → UVR → UMX-HQ. **Demucs is never used**: its
pretrained weights are research-only, not MIT, and must not be shipped
(see R1 §1). UMX-L weights are CC BY-NC-SA 4.0 and must never be
substituted for UMX-HQ.

Full research: `~/workspace/opentune-ui/research-R1-sing-models.md`.

## Files

- `models.json` — the machine-readable manifest. Mirrors
  `SingModelCatalog.swift`; the two must agree. A model is downloadable
  only when every file carries a SHA-256 (small `.mlpackage`
  `Manifest.json` files excepted — verified by exact size plus the
  package loading). The app never downloads a model without a recorded
  hash.
- `convert-scnet-to-coreml.py` — converts the SCNet ONNX checkpoint into
  a Core ML `.mlpackage` and checks it against ONNX Runtime.

## Converting SCNet (Mac only)

```sh
cd OpenTune/tools/sing
pip install torch onnx2torch coremltools onnxruntime numpy
python3 convert-scnet-to-coreml.py
```

The script:

1. Downloads `scnet.int8.onnx` and verifies its SHA-256 against
   `models.json` (a mismatch aborts — never convert an unverified
   checkpoint).
2. Inspects the ONNX graph and aborts if the input/output shapes differ
   from the contract (`[1, 4, 2049, 476]` in, four stems out).
3. Converts ONNX → torch (`onnx2torch`) → `torch.jit.trace` → coremltools
   `mlprogram` (CPU+GPU; LSTM is not stable on the Neural Engine).
4. Runs a parity check: the same golden inputs through ONNX Runtime and
   the converted model. It fails if the max abs error exceeds 0.05 or the
   relative error exceeds 0.05 — a conversion that changes the model's
   maths is not a conversion.
5. Prints the manifest entry (files, sizes, SHA-256, feature names) to
   paste into `SingModelCatalog.swift` and `models.json`.

If `onnx2torch` fails on the graph (the known risk: LSTM / GroupNorm /
band-split ops), Sing still ships — UVR is the working fallback. Record
the failing op in the script output and try the coremltools built-in ONNX
converter as a second attempt (opset ≤ 10 only — likely to fail on this
opset-17 graph).

## Hosting the converted model

The app downloads Core ML artifacts; it never runs ONNX. After the
conversion succeeds:

1. Upload `output/scnet.mlpackage` to a GitHub release in
   `dylans2010/Opentune` (e.g.
   `https://github.com/dylans2010/Opentune/releases/download/sing-models-1/scnet.mlpackage`).
   A `.mlpackage` is a directory — zip it for the release and record the
   zip's contents, or host the files individually under stable URLs.
2. Put the release URLs, sizes, and SHA-256 hashes into `models.json`
   and `SingModelCatalog.swift` (the script prints the entry).
3. Fill in `inputFeatureName` / `outputFeatureName` from the script's
   output — the engine prefers those names and falls back to the model's
   single multi-array input/output.

## DSP contract (what the app must reproduce)

The `.mlpackage` is the learned core only — the STFT/iSTFT live in the
app (`SingDSP.swift` / `VocalSeparationEngine.swift`), and the model
silently degrades or swaps stems if the host DSP differs. Verified
against the publisher's own export docs (`gyoom/UVR-MDX-CoreML`
`README.md` + `export/export_mdx_coreml.py` + `export/README.md`,
2026-12-01) for UVR MDX-Net:

- Periodic Hann window, `center=True` reflect padding, **unnormalized**
  STFT (`torch.stft(normalized=False)`).
- **Nyquist bin dropped**: `dim_f = n_fft / 2` — 3072 for Voc FT
  (`n_fft` 6144), 2048 for 9482 (`n_fft` 4096). SCNet keeps it: 2049.
- I/O `[1, 4, dim_f, 256]`, complex-as-channels
  `[L_re, L_im, R_re, R_im]`, flat row-major index
  `((plane*dim_f)+bin)*dim_t + frame`.
- Feature names `"input"` / `"output"`; real **fp16** I/O, `mlprogram`,
  iOS 16+. The app feeds `MLMultiArray(.float16)` — a float32 array
  would fail the model's type check.
- Output is the vocal spectrogram; instrumental = mix − vocals (complex
  subtraction, so the stems stay phase-aligned and sum back to the mix).
- The mix is normalized before the STFT; the engine divides by the
  whole-track peak and multiplies it back after the iSTFT.
- Compute units are a load-time choice: `.all` (ANE → GPU → CPU) for
  UVR's plain conv U-Net; SCNet stays `.cpuAndGPU` (LSTM, not
  ANE-stable).
- `n_fft` 6144 is **not** a power of two, so the radix-2-only FFT used
  to throw "Invalid model DSP parameters" before inference. `SingFFT`
  now transforms any size up to 65536 via Bluestein (chirp-Z), which
  reduces to radix-2 convolutions — no vDSP private API, no size
  fudging. `stft`/`istft` throw instead of returning empty spectrograms
  or silence, and the engine guard accepts exactly the sizes the DSP
  supports.
- Separation runs at the model's 44.1 kHz; the stems are resampled back
  to the source's sample rate before caching, because the player only
  activates stems whose rate matches the original file. Decoding goes
  through `AVAudioConverter` for anything that is not already 44.1 kHz
  stereo (`AVAudioFile` does not sample-rate-convert).
- Segmenting is 50% overlap with an equal-power crossfade (the
  reference uses 10% overlap; 50% costs ~2× the inference for cleaner
  boundaries). Chunking is bounded-memory and single-lane
  (`BackgroundWorkCoordinator` `.vocalSeparation`, max 1); track change
  cancels the in-flight task and the player falls back to the original
  mix.

## Mac gate (Dylan)

Before Sing is called done on a device:

- [ ] Run the conversion; record the parity numbers.
- [ ] Download UVR in the app; separate a downloaded song; listen to
      both stems (vocals-only and instrumental-only) for artefacts at
      segment boundaries.
- [ ] Confirm the recorded UVR contract against the downloaded
      `.mlmodel`'s own feature descriptions (`input`/`output`,
      `[1, 4, 3072, 256]`, fp16) — recorded from the publisher's export
      docs, not yet read off the artifact itself.
- [ ] Separate a 48 kHz song and a mono song; confirm the stems play
      (sample-rate restoration + converter decode) and sound right.
- [ ] Measure on-device: separation time per minute of audio (RTF),
      peak RAM, and thermal behaviour on iPhone 15 Pro and one A16
      device; decide fp16 vs int8 for SCNet.
- [ ] Measure UVR's vocals SDR on MUSDB18-HQ excerpts (R1 claims none).
- [ ] Confirm the vocal-level slider mixes live with no gap at track
      boundaries, and that gapless advance falls back cleanly while
      stems are active (v1 refuses gapless + stems by design).
- [ ] `cd OpenTune/OpenTuneCore && swift test` — SingTests included
      (DSP + catalog tests, and an end-to-end separation test with an
      identity mock runner at the real UVR `[1, 4, 3072, 256]` fp16
      shape). The mock proves the pipeline, not the model: real
      inference is verified only by the download-and-listen steps above.
