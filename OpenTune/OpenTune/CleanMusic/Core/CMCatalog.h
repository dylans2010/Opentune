#ifndef CM_CATALOG_H
#define CM_CATALOG_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// C++ core of Clean Music. Internal name: CM_RUN_CATALOG.
///
/// It owns the fast word index and the word placement. Swift owns the policy: which
/// categories are on, the sensitivity thresholds and what the UI shows.
///
/// The catalog has two sections: an optional compiled section (a memory-mapped read-only
/// index produced by tools/cm_catalog) and a runtime section (lexicon entries and custom
/// rules added through the C API). Both are immutable after CMCatalogBuild, so a built
/// catalog is safe to query from any thread without locking.
///
/// A detection is one filtered word or phrase inside one lyric line.
typedef struct {
    int32_t location;
    int32_t length;
    int32_t tokenLocation;
    int32_t tokenLength;
    int32_t category;
    double confidence;
    int32_t source; // 0 = lexicon/compiled, 1 = blocked rule
} CMDetection;

/// One silence window for the filter, in seconds.
typedef struct {
    double start;
    double end;
    double confidence;
    double padding;
} CMSpan;

typedef struct {
    float *left;
    float *right;
    size_t channelStride;
    const float *vocalLeft;
    const float *vocalRight;
    size_t vocalStride;
    size_t frameCount;
    uint32_t channelCount;
    double sampleRate;
    uint64_t firstFrame;
    double startTime;
    double endTime;
    int32_t usedVocalReference;
} CMForbiddenWordSilenceRequest;

/// Measured facts about a loaded catalog. Everything is computed on demand; nothing here
/// is estimated.
typedef struct {
    uint32_t totalEntries;      // compiled + runtime entries
    uint32_t compiledEntries;   // entries in the compiled (memory-mapped) section
    uint32_t runtimeEntries;    // entries added at run time
    uint32_t languageCount;     // distinct language tags in the compiled section
    uint64_t stringBytes;       // bytes of normalized key text
    uint64_t indexBytes;        // bytes of lookup index (mapped file or heap table)
    uint32_t longestPhrase;     // longest phrase, in tokens
    uint32_t compiledLoaded;    // 1 when a verified compiled catalog is mapped
    double loadMilliseconds;    // wall time to map/verify the compiled section
} CMCatalogStats;

typedef struct CMCatalog CMCatalog;

CMCatalog *CMCatalogCreate(void);
void CMCatalogDestroy(CMCatalog *catalog);

/// Clears the runtime section (entries and rules). The compiled section stays mapped.
void CMCatalogReset(CMCatalog *catalog);

/// Maps a compiled catalog file (tools/cm_catalog output) into the runtime section's
/// fast path. Returns 0 on success; on failure the catalog is untouched and the caller
/// can keep or rebuild the runtime fallback instead. Safe to call again to atomically
/// replace a previously loaded compiled section.
int32_t CMCatalogLoadCompiled(CMCatalog *catalog, const char *path);

/// Adds one word-list entry into the runtime section. `language` may be null or empty.
void CMCatalogAddEntry(CMCatalog *catalog, const char *phrase, int32_t category, double severity, const char *language);

/// Adds one custom rule. `stem` makes a blocked word also match its short forms.
void CMCatalogAddRule(CMCatalog *catalog, const char *text, int32_t blocked, int32_t caseSensitive, int32_t exactWords, int32_t phraseMatching);

/// When 0, only English/universal entries match (multilingual filtering off). Default 1.
void CMCatalogSetMultilingual(CMCatalog *catalog, int32_t enabled);

/// Builds the runtime token index. Must be called after the last add. Only the runtime
/// section is (re)built — the compiled section is already immutable.
void CMCatalogBuild(CMCatalog *catalog);

/// Measured facts about the catalog.
CMCatalogStats CMCatalogGetStats(const CMCatalog *catalog);

/// Finds every filtered word in one line. Returns the number of detections; writes at most
/// `capacity` of them. When the return value exceeds `capacity`, call again with a larger
/// buffer — the count pass and the fill pass are the same traversal, so a single call with
/// a large enough buffer is the fast path.
size_t CM_RUN_CATALOG(CMCatalog *catalog, const uint16_t *text, size_t length, const char *language, CMDetection *out, size_t capacity);

/// Places detections on the real words of a line.
///
/// Words are given as one UTF-16 buffer plus offsets and lengths. When word timings exist the
/// span covers exactly the detected word; otherwise the line is split between its words by
/// syllable count. Returns exactly `detectionCount` spans, so one call always suffices.
size_t CM_RUN_CATALOG_SPANS(
    const uint16_t *lineText, size_t lineLength,
    const double *wordStarts, const double *wordEnds,
    const uint32_t *wordOffsets, const uint32_t *wordLengths, const uint16_t *wordText, size_t wordCount,
    double lineStart, double lineEnd,
    const int32_t *detectionLocations, const int32_t *detectionLengths, size_t detectionCount,
    CMSpan *out, size_t capacity);

size_t silenceForbiddenWord(CMForbiddenWordSilenceRequest *request);

#ifdef __cplusplus
}
#endif

#endif
