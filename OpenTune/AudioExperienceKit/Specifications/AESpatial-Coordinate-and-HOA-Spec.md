# Spatial coordinates, HOA and binaural rendering

## 1. Frame

Right-handed, listener-centred: **+X right, +Y up, −Z forward**, metres.
Azimuth 0° is front, +90° right, range (−180°, +180°]. Elevation −90°…+90°. Distance 0.1…50 m.

```
x = r · cos(elevation) · sin(azimuth)
y = r · sin(elevation)
z = −r · cos(elevation) · cos(azimuth)
```

The conversion is bijective; round-trip error is < 1e-9 in tests.

## 2. Objects

Each object carries gain, angular spread (0° point … 360° diffuse), anchor (world / listener /
head-locked), priority 0…255 and a bed-fold policy. When the object budget is exceeded, the lowest
priority diffuse objects fold into the HOA bed; the fold measures the replaced objects' energy and
scales the bed so the total level does not jump.

Distance applies inverse-distance gain, air absorption (high shelf) and an optional near-field
boost below 1 m. No distance model is applied twice.

## 3. HOA

ACN channel ordering and SN3D normalization. Order 1 = 4 channels, order 2 = 9, order 3 = 16.

- Encoding uses real spherical harmonics with max-r_E weighting for spread.
- Rotation applies a real SH rotation (built by re-encoding rotated sampling directions) to the
  whole soundfield, so cost is independent of object count and energy is preserved (< 0.01 dB
  measured across 100 random rotations).
- Speaker decoding uses an AllRAD-style projection with max-r_E weights onto the detected layout.
- Binaural decoding builds per-frequency filters from an HRIR set: regularized complex least squares
  below 1.5 kHz and magnitude least squares (MagLS) above it, then energy-normalizes the bank.

## 4. HRTF

- `SOFADatasetLoader` reads a documented HDF5 subset of the AES69 SOFA convention (simple
  free-field HRIR datasets). Unsupported features fail with a precise error.
- No measured dataset is bundled. `AEProceduralHRTFProvider` is a rigid-sphere model
  (Woodworth ITD, head-shadow low-pass, pinna notch) labelled `syntheticSphericalHead`.
- Anthropometric scaling adjusts ITD by head radius. No claim of personalization is made.

## 5. Stereo → immersive

STFT (1024/2048, 75% overlap Hann) computes per-bin ICC, ICLD and ICPD, smoothed across ERB bands.
Energy is split into a coherent centre/lead, lateral direct components and a diffuse ambient field.
Guardrails: sub-bass below 120 Hz stays coherent and centred; broadband transients bypass the
spatial path; ambient decorrelation uses controlled all-passes. `monoCompatibility()` reports the
measured fold-down correlation and spectral deviation.

Provenance is always explicit: `Original Stereo`, `Immersive Rendering of Stereo`,
`Estimated Object-Based Rendering` or `Native Artist-Authored Immersive`.

## 6. Head tracking

`CMHeadphoneMotionManager` where available, with capability discovery, reference capture,
SLERP/Kalman smoothing, recentering and gentle auto-recentre. Tracking loss falls back to static
rendering; the UI says so.
