# Fuzz harnesses

Two deterministic mutation harnesses exercise the parsers that accept untrusted bytes:

| Harness | Target | Entry point |
|---|---|---|
| `aebf-fuzz` | `AESuperblockHeader.decode`, `AEContainerReader`, `AEChunkCodec.decodeProvenance` | `FuzzPackage/AEBFParser/main.swift` |
| `aelc-fuzz` | `AELCEncoder.encode` → `AELCDecoder.decode` | `FuzzPackage/AELCDecode/main.swift` |

Both are seeded (`SplitMix64`) so a run is reproducible. The invariant is that no input traps: every
rejection must be a typed `AEError`.

## Run

The harnesses live in a scratch Swift package that depends on the SDK by path, so the SDK manifest is
not modified:

```sh
cd OpenTune/AudioExperienceKit/Fuzzers/FuzzPackage
swift run aebf-fuzz 2000
swift run aelc-fuzz 2000
```

The second argument is the iteration count (defaults: 500 for AEBF, 400 for AELC). A run prints a
one-line summary and exits non-zero only when a non-`AEError` is thrown or an invariant fails.
Verified on this repository with:

```text
aebf-fuzz: 500 iterations · headers parsed 471 · containers parsed 3 · provenance accepted 255 · rejected 431
aelc-fuzz: 500 iterations · decoded 6 · rejected 494
```

To run a single harness after the first build:

```sh
swift run -c release aebf-fuzz 100000
```

## libFuzzer

SwiftPM does not link the libFuzzer runtime here, so the checked-in harnesses are deterministic
loops rather than `LLVMFuzzerTestOneInput` targets. To build a libFuzzer binary, extract the body of
the loop into:

```swift
@_cdecl("LLVMFuzzerTestOneInput")
public func fuzzOneInput(_ data: UnsafePointer<UInt8>?, _ size: Int) -> Int32 {
    guard let data, size > 0 else { return 0 }
    let bytes = Data(bytes: data, count: size)
    _ = try? AEContainerReader(data: bytes)
    return 0
}
```

then compile with the sanitizer runtime and the SDK modules:

```sh
swift build
swiftc -sanitize=fuzzer \
  -I .build/arm64-apple-macosx/debug/Modules \
  -L .build/arm64-apple-macosx/debug \
  Fuzzers/FuzzPackage/AEBFParser/FuzzerEntry.swift -o /tmp/aebf-fuzzer
```

Paths under `.build/` are configuration- and architecture-specific; adjust them to your build. The
linker must also see the `AEFormat`, `AEFoundation` and `CAERuntime` artifacts produced by
`swift build`.

## Corpus

There is no committed corpus. Both harnesses start from a valid object they build at runtime, which
keeps the repository free of binary fixtures. Add a corpus directory only if you can license every
file in it.
