# CNativeRecommendations

Native C scoring core for Listenify recommendations, used by the Swift
wrapper `NativeTasteEngine` (`Sources/OpenTuneCore/Recommendations/`).

## Layout (SwiftPM C target)

- `CNativeRecommendations.c` — the scorer (pure C11, no C++).
- `include/CNativeRecommendations/CNativeRecommendations.h` — the public
  API: feature structs, weights, `cnative_rank_candidates()`.

Pure C was chosen over C++ on purpose: the scorer needs no objects,
templates, or exceptions — plain structs and a single function keep the
Swift/C boundary trivial (no name mangling, no `extern "C"` shim) and the
code auditable for the local-only rule.

## Rules

- Pure computation only: no file I/O, no networking, no globals holding
  user data. Inputs are plain numbers from the Swift wrapper; nothing here
  sees a song title, an id, or listening history.
- Deterministic for identical inputs: no randomness, no clock, no I/O.
  Ties break to the lower input index.
- Invalid inputs (null, empty, too many, NaN, out-of-range) return an
  error code — never garbage, never a crash.

## Weights

Documented in the header (`cnative_default_weights()`). In short:
artist affinity 0.50, genre 0.25, recency 0.15, play 0.10, seed-artist
match 0.20, seed-genre match 0.08, liked +0.25, downloaded +0.10,
skip penalty 0.60 per unit skip rate, duration mismatch up to 0.10,
consecutive-same-artist 0.20, repeat-artist 0.06 per earlier pick.

## Checking the C code without a Swift toolchain

```sh
cd Sources/CNativeRecommendations
gcc -std=c11 -Wall -Wextra -Werror -Wpedantic -I include -c CNativeRecommendations.c -o /tmp/cnative.o
```

Full verification is the Mac gate: `cd OpenTune/OpenTuneCore && swift build && swift test`
