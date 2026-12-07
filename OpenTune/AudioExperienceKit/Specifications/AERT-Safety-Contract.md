# Real-time audio safety contract

This contract applies to every function reachable from the render callback.

## 1. Forbidden on the render thread

- `malloc`, `calloc`, `realloc`, `free`, `new`, `delete`, Swift allocation, array/dictionary CoW,
  existential boxing.
- Any blocking lock: `os_unfair_lock` waits, `pthread_mutex`, `NSLock` waits, semaphores,
  `DispatchQueue.sync`.
- Actor hops, `Task` creation, Objective-C message sends that allocate, file or network I/O,
  SQLite, `os_log`, `print`, Core ML inference.
- Unbounded loops or data-dependent O(n²) work.

## 2. Lock-free primitives (`CAERuntime`)

- **SPSC ring** (`ae_spsc_ring.h`): 64-byte padded atomic writer/reader indices, acquire/release,
  one reserved slot so push cannot overwrite unread data. No allocation in push/pop.
- **Epoch snapshot** (`ae_epoch_snapshot.h`): single writer, triple-buffered cell; the RT thread
  reads a published slot that can never be the slot being written.
- **Arena** (`ae_rt_arena.h`): aligned bump allocation from preallocated memory; reset per quantum;
  exhaustion returns NULL and increments a counter instead of aborting.
- **Watchdog** (`ae_rt_watchdog.h`): render brackets plus allocation/lock notes; violations are
  counted, and tests assert zero in the offline render path.

## 3. Graph rules

- The control thread compiles a new immutable graph, preallocating buffers, coefficients, delay
  lines and FFT plans; it is published atomically.
- Topology changes crossfade over 64–256 samples.
- Continuous parameters use 10–30 ms one-pole smoothing.
- Every node reports its latency; the PDC solver inserts delay on shorter branches so converging
  paths have zero relative skew. Verified by impulse null tests.
- Bypass is a true sample path, not a zeroed gain: Original Audio returns the decoded integers
  unchanged and the null test asserts `maximumSampleDifference == 0`.

## 4. Quality shedding

If p95 render time exceeds 70% of the quantum budget or an underrun occurs, the control plane sheds
in this order: oversampling 4x→2x and linear→minimum phase; HOA order reduction and reverb tail off;
stereo up-mix off; gain-staged stereo passthrough. Optional processing never causes a dropout.

## 5. Measurement

`AERealtimeTelemetry` exposes render time, peak time, budget, underruns, active node count, ring fill
and shed level. The diagnostics tier drains these atomics without touching the render thread.
