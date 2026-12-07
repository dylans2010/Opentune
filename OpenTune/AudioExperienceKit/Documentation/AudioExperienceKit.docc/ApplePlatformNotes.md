# Apple platform notes

## iOS

- `AVAudioSession` categories and route changes are observed by `OutputRouteMonitor`.
- Interruptions, media-services reset and route loss emit typed events for the playback host.
- Head tracking uses `CMHeadphoneMotionManager` when the hardware exposes it.
- HealthKit audiogram import is opt-in, read-only, capped at ±6 dB and labelled as a listening
  accommodation, not a medical device.

## macOS

- Core Audio HAL enumerates output devices, transports, nominal and available sample rates.
- Opt-in sample-rate matching changes `kAudioDevicePropertyNominalSampleRate` and verifies it took
  effect.
- Opt-in Hog Mode is acquired only during playback and released on pause, sleep, unplug and
  termination.
- Exclusive, rate-matched, wired DAC + Original Audio is the only combination reported as a
  bit-perfect hardware path.

## Shared

- `AEUI` compiles on iOS and macOS. iOS uses grouped lists inside the host's navigation stack;
  macOS uses the same form content with a wider column. The SDK never creates its own
  `NavigationStack` around host-pushed screens.
- Background work uses `BGProcessingTask` on iOS and `NSBackgroundActivityScheduler` on macOS; the
  scheduler respects thermal state, Low Power Mode, charging-only policy and the free-disk floor.

## Not verifiable without hardware

Bluetooth codec identifiers are usually not exposed by the OS. No codec name is invented when the
platform does not report one.
