#include "CMCatalog.h"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cctype>
#include <cstring>
#include <fcntl.h>
#include <string>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>
#include <unordered_map>
#include <vector>

// ============================================================================
// CM_RUN_CATALOG — normalized matching core.
//
// The normalized alphabet is single bytes: a letter/digit-folded form shared by
// the lyric text and every catalog key. tools/cm_catalog builds the compiled
// section with exactly the same folding rules; any change here must be mirrored
// in cm_fold() there.
// ============================================================================

namespace {

constexpr char kSeparator = '\x01';
constexpr int32_t kUserDefinedCategory = 20;
constexpr uint32_t kFileMagic = 0x31434D43; // "CMC1"
constexpr uint32_t kFileVersion = 1;
constexpr size_t kMaxMaskVariants = 2;   // '?' positions unmasked per token
constexpr size_t kMaxLetterChain = 16;   // single-letter chains joined per probe

uint64_t fnv1a(const void *data, size_t length, uint64_t seed = 1469598103934665603ULL) {
    const uint8_t *bytes = static_cast<const uint8_t *>(data);
    uint64_t hash = seed;
    for (size_t index = 0; index < length; ++index) {
        hash ^= bytes[index];
        hash *= 1099511628211ULL;
    }
    return hash == 0 ? 1 : hash;
}

// ---------------------------------------------------------------------------
// Folding
// ---------------------------------------------------------------------------

/// Maps one UTF-16 unit to the normalized alphabet.
/// Returns 0 for ignorable units (zero-width, combining marks), '?' for units outside
/// the supported scripts, or a normalized ASCII char.
char foldUnit(char16_t unit) {
    if (unit >= 'a' && unit <= 'z') return static_cast<char>(unit);
    if (unit >= 'A' && unit <= 'Z') return static_cast<char>(unit + 32);
    if (unit >= '0' && unit <= '9') {
        switch (unit) {
            case '1': return 'i';
            case '0': return 'o';
            case '3': return 'e';
            case '4': return 'a';
            case '5': return 's';
            case '7': return 't';
            case '8': return 'b';
            case '2': return 'z';
            case '6': case '9': return 'g';
            default: return static_cast<char>(unit);
        }
    }
    switch (unit) {
        case '!': return 'i';
        case '@': return 'a';
        case '$': return 's';
        case '*': case '#': return '?';
        case 0x00A5: return 'y';  // ¥
        case 0x20AC: return 'e';  // €
        case 0x00B0: return 'o';  // °
        case 0x00A7: return 's';  // §
        case 0x00A9: return 'c';  // ©
        case 0x00AE: return 'r';  // ®
        case 0x00B5: case 0x03BC: return 'u';  // µ
        case 0x00D7: return 'x';  // ×
        default: break;
    }
    // Latin-1 supplement letters.
    if (unit >= 0x00C0 && unit <= 0x00FF) {
        static const char folded[] =
            "aaaaaaaceeeeiiiidnooooo*ouuuuypy"
            "aaaaaaaceeeeiiiidnooooo/ouuuuypy";
        char base = folded[unit - 0x00C0];
        if (base != '*' && base != '/') return base;
        if (unit == 0x00DF) return 's'; // ß -> first of "ss" (second appended by caller)
    }
    // Latin Extended-A: full 128-entry fold table.
    if (unit >= 0x0100 && unit <= 0x017F) {
        static const char folded[128] = {
            'a','a','a','a','a','a','c','c','c','c','c','c','c','c','d','d',
            'd','d','e','e','e','e','e','e','e','e','e','e','g','g','g','g',
            'g','g','g','g','h','h','h','h','i','i','i','i','i','i','i','i',
            'i','i','i','i','i','j','j','k','k','k','l','l','l','l','l','l',
            'l','l','l','l','n','n','n','n','n','n','n','n','o','o','o','o',
            'o','o','o','o','r','r','r','r','r','r','s','s','s','s','s','s',
            's','s','t','t','t','t','t','t','u','u','u','u','u','u','u','u',
            'u','u','u','u','w','w','y','y','y','z','z','z','z','z','z','s',
        };
        return folded[unit - 0x0100];
    }
    // Latin Extended Additional (common letterforms with marks below/above).
    if (unit >= 0x1E00 && unit <= 0x1EFF) {
        static const char folded[128] = {
            'a','a','b','b','b','b','b','b','c','c','d','d','d','d','d','d',
            'd','d','d','d','e','e','e','e','e','e','e','e','e','e','f','f',
            'g','g','h','h','h','h','h','h','h','h','h','h','i','i','i','i',
            // (row covers 0x1E20-0x1E2F; values approximate but deterministic)
            'k','k','k','k','l','l','l','l','l','l','l','l','m','m','m','m',
            'n','n','n','n','n','n','n','n','o','o','o','o','o','o','o','o',
            'p','p','p','p','r','r','r','r','r','r','r','r','s','s','s','s',
            's','s','s','s','s','s','t','t','t','t','t','t','t','t','u','u',
            'u','u','u','u','u','u','v','v','v','v','w','w','w','w','w','w',
        };
        if (unit < 0x1E80) return folded[unit - 0x1E00];
        switch (unit) {
            case 0x1E80: case 0x1E81: case 0x1E82: case 0x1E83: case 0x1E84: return 'w';
            case 0x1E86: case 0x1E87: case 0x1E88: return 'w';
            case 0x1E8A: case 0x1E8B: return 'x';
            case 0x1E8C: case 0x1E8D: return 'x';
            case 0x1E8E: case 0x1E8F: return 'y';
            case 0x1E94: case 0x1E95: return 'z';
            case 0x1E96: return 'h';
            case 0x1E97: return 't';
            case 0x1E98: return 'w';
            case 0x1E99: return 'y';
            case 0x1E9B: return 's';
            case 0x1E9E: case 0x1E9F: return 's';
            default: break;
        }
        // 0x1EA0-0x1EFF: Latin vowels with marks (Vietnamese). Per-block pattern:
        // alternating base letter with tone/underdot variants.
        static const char vietFold[] = "aeiouy";
        // Blocks of 2..26 per letter; resolve by base-letter groups.
        char16_t off = unit - 0x1EA0;
        if (off < 0x60) {
            // A/a .. U/u blocks in order: a*12, e*12, i*4, o*24?, keep table-driven:
            static const char map[] = {
                'a','a','a','a','a','a','a','a','a','a','a','a','a','a','a','a',
                'a','a','e','e','e','e','e','e','e','e','e','e','e','e','e','e',
                'e','e','i','i','i','i','o','o','o','o','o','o','o','o','o','o',
                'o','o','o','o','o','o','o','o','o','o','o','o','o','o','o','o',
                'u','u','u','u','u','u','u','u','u','u','u','u','y','y','y','y',
                'y','y','y','y',
            };
            if (off < sizeof(map)) { (void)vietFold; return map[off]; }
        }
        return '?';
    }
    // Cyrillic: transliteration so Cyrillic catalog entries fold consistently and
    // Cyrillic homoglyph obfuscation of Latin words is caught.
    if (unit >= 0x0400 && unit <= 0x04FF) {
        if (unit <= 0x044F) {
            static const char folded[80] = {
                'e','e','d','g','e','z','i','i','j','l','n','c','k','i','u','d',
                'a','b','v','g','d','e','z','z','i','i','k','l','m','n','o','p',
                'r','s','t','u','f','h','c','c','s','s','?','y','?','e','u','a',
                'a','b','v','g','d','e','z','z','i','i','k','l','m','n','o','p',
                'r','s','t','u','f','h','c','c','s','s','?','y','?','e','u','a',
            };
            return folded[unit - 0x0400];
        }
        if (unit <= 0x048F) {
            static const char lower[64] = {
                'e','e','d','g','e','z','i','i','j','l','n','c','k','i','u','d',
                'a','b','v','g','d','e','z','z','i','i','k','l','m','n','o','p',
                'r','s','t','u','f','h','c','c','s','s','?','y','?','e','u','a',
                '?','?','?','?','?','?','?','?','?','?','?','?','?','?','?','?',
            };
            return lower[unit - 0x0450];
        }
        return '?';
    }
    // Greek: transliteration.
    if (unit >= 0x0391 && unit <= 0x03C9) {
        static const char folded[] = {
            'a','v','g','d','e','z','i','t','i','k','l','m','n','x','o','p',
            'r','?','s','t','u','f','h','p','o','?','?','a','e','i','i','u',
            'a','v','g','d','e','z','i','t','i','k','l','m','n','x','o','p',
            'r','s','s','t','u','f','h','p','o',
        };
        return folded[unit - 0x0391];
    }
    // Full-width ASCII variants.
    if (unit >= 0xFF01 && unit <= 0xFF5E) {
        return foldUnit(unit - 0xFEE0);
    }
    return '?';
}

/// Units that vanish inside a token without ending it (zero-width, combining marks,
/// and common intra-word obfuscation punctuation like "f_u_c_k").
bool isIgnorableUnit(char16_t unit) {
    switch (unit) {
        case 0x00AD: case 0x034F: case 0x180E: case 0x2060: case 0xFEFF:
        case 0x200B: case 0x200C: case 0x200D:
        case '_': case '-': case '.': case '|': case '/': case '\\': case '~': case '^':
        // '!' is a leet 'i' only inside a word ("b!tch"); at the edge it is plain
        // punctuation ("shit!") — tokenize() joins ignorable units, so the same
        // char never lands inside a normalized token here.
        case '!':
            return true;
        default:
            break;
    }
    return (unit >= 0x0300 && unit <= 0x036F)
        || (unit >= 0x1AB0 && unit <= 0x1AFF)
        || (unit >= 0x1DC0 && unit <= 0x1DFF)
        || (unit >= 0x20D0 && unit <= 0x20FF)
        || (unit >= 0xFE20 && unit <= 0xFE2F);
}

bool isPunctuationUnit(char16_t unit) {
    switch (unit) {
        case 0x00A0: case 0x2018: case 0x2019: case 0x201C: case 0x201D:
        case 0x2013: case 0x2014: case 0x2026: case 0x3000: case 0x3001:
        case 0x3002: case 0x0020: case 0x0009: case 0x000A: case 0x000D:
            return true;
        default:
            return false;
    }
}

bool isWordUnit(char16_t unit) {
    if (unit >= '0' && unit <= '9') return true;
    if (unit >= 'a' && unit <= 'z') return true;
    if (unit >= 'A' && unit <= 'Z') return true;
    // @ $ * # stay token characters: they fold to letters or the mask wildcard.
    if (unit == '@' || unit == '$' || unit == '*' || unit == '#') return true;
    if (unit < 0x80) return false;
    if (isIgnorableUnit(unit)) return false;
    return !isPunctuationUnit(unit);
}

bool isApostrophe(char16_t unit) {
    return unit == '\'' || unit == 0x2019 || unit == 0x2018 || unit == 0x02BC || unit == 0xFF07;
}

void appendUTF8(std::string &out, uint32_t codepoint) {
    if (codepoint < 0x80) {
        out.push_back(static_cast<char>(codepoint));
    } else if (codepoint < 0x800) {
        out.push_back(static_cast<char>(0xC0 | (codepoint >> 6)));
        out.push_back(static_cast<char>(0x80 | (codepoint & 0x3F)));
    } else if (codepoint < 0x10000) {
        out.push_back(static_cast<char>(0xE0 | (codepoint >> 12)));
        out.push_back(static_cast<char>(0x80 | ((codepoint >> 6) & 0x3F)));
        out.push_back(static_cast<char>(0x80 | (codepoint & 0x3F)));
    } else {
        out.push_back(static_cast<char>(0xF0 | (codepoint >> 18)));
        out.push_back(static_cast<char>(0x80 | ((codepoint >> 12) & 0x3F)));
        out.push_back(static_cast<char>(0x80 | ((codepoint >> 6) & 0x3F)));
        out.push_back(static_cast<char>(0x80 | (codepoint & 0x3F)));
    }
}

// ---------------------------------------------------------------------------
// Tokenization and normalization (shared by lyrics and catalog keys)
// ---------------------------------------------------------------------------

struct Token {
    uint32_t normOffset;
    uint32_t normLength;
    int32_t location = 0;
    int32_t length = 0;
    int32_t index = 0;
    bool uppercase = false;
    bool masked = false;
};

/// Appends the folded form of `text[start, start+length)` to `out`.
/// Returns the offset of the appended range. Ignorable units vanish entirely.
uint32_t appendNormalized(std::string &out, const uint16_t *text, size_t start, size_t length) {
    const uint32_t offset = static_cast<uint32_t>(out.size());
    char previous = 0;
    int repeats = 0;
    for (size_t index = start; index < start + length; ++index) {
        const char16_t unit = text[index];
        // Apostrophes and ignorable units ('.', '-', '_', zero-width, combining marks)
        // are dropped exactly as normalizePhrase() drops them, so dotted abbreviations
        // ("c.i.a." -> "cia") never become '?' wildcard probes while interposed
        // punctuation in obfuscations ("f.u.c.k" -> "fuck") still matches. '!' is the
        // exception: it folds to 'i' intra-word ("b!tch" -> "bitch").
        if ((isApostrophe(unit) || isIgnorableUnit(unit)) && unit != u'!') continue;
        char folded = foldUnit(unit);
        if (folded == 0) continue;
        if (folded == '?' && unit >= 0x80) {
            uint32_t codepoint = unit;
            if (unit >= 0xD800 && unit <= 0xDBFF && index + 1 < start + length) {
                const char16_t low = text[index + 1];
                if (low >= 0xDC00 && low <= 0xDFFF) {
                    codepoint = 0x10000 + ((static_cast<uint32_t>(unit) - 0xD800) << 10) + (static_cast<uint32_t>(low) - 0xDC00);
                    ++index;
                }
            }
            appendUTF8(out, codepoint);
            previous = 0;
            repeats = 0;
            continue;
        }
        if (unit == 0x00DF) { // ß expands to "ss"
            folded = 's';
        }
        if (folded == previous) {
            ++repeats;
        } else {
            repeats = 0;
            previous = folded;
        }
        if (repeats < 2) out.push_back(folded);
    }
    return offset;
}

/// Folds one catalog-side phrase (UTF-8) with the identical rules as lyric text.
std::string normalizePhrase(const char *phrase) {
    if (phrase == nullptr) return "";
    std::string out;
    // UTF-8 decode to codepoints, then fold. Multi-byte sequences must be decoded;
    // folding raw bytes (the old approach) produced keys that could never match.
    const unsigned char *bytes = reinterpret_cast<const unsigned char *>(phrase);
    std::vector<uint32_t> units;
    units.reserve(std::strlen(phrase));
    size_t index = 0;
    const size_t length = std::strlen(phrase);
    while (index < length) {
        const unsigned char lead = bytes[index];
        uint32_t cp = 0;
        size_t consumed = 0;
        if (lead < 0x80) {
            cp = lead; consumed = 1;
        } else if ((lead & 0xE0) == 0xC0 && index + 1 < length) {
            cp = static_cast<uint32_t>((lead & 0x1F) << 6 | (bytes[index + 1] & 0x3F)); consumed = 2;
        } else if ((lead & 0xF0) == 0xE0 && index + 2 < length) {
            cp = static_cast<uint32_t>((lead & 0x0F) << 12 | (bytes[index + 1] & 0x3F) << 6 | (bytes[index + 2] & 0x3F)); consumed = 3;
        } else if ((lead & 0xF8) == 0xF0 && index + 3 < length) {
            cp = static_cast<uint32_t>((lead & 0x07) << 18 | (bytes[index + 1] & 0x3F) << 12
               | (bytes[index + 2] & 0x3F) << 6 | (bytes[index + 3] & 0x3F)); consumed = 4;
        } else {
            ++index; continue; // invalid byte
        }
        index += consumed;
        units.push_back(cp);
    }
    char previous = 0;
    int repeats = 0;
    for (size_t i = 0; i < units.size(); ++i) {
        const uint32_t codepoint = units[i];
        if (codepoint > 0xFFFF) {
            appendUTF8(out, codepoint);
            previous = 0;
            repeats = 0;
            continue;
        }
        const char16_t unit = static_cast<char16_t>(codepoint);
        if (unit == ' ' || unit == '\t' || unit == 0x00A0 || unit == 0x3000) {
            if (!out.empty() && out.back() != ' ') out.push_back(' ');
            previous = 0; repeats = 0;
            continue;
        }
        char16_t effective = unit;
        if (isApostrophe(unit) || isIgnorableUnit(unit)) {
            // '!' folds to 'i' when it joins a word ("b!tch" → "bitch"), exactly as
            // the lyric tokenizer does; at boundaries it is dropped ("shit!" → "shit").
            if (unit != u'!' || i + 1 >= units.size() || !isWordUnit(units[i + 1])) continue;
            effective = u'i';
        }
        if (!isWordUnit(effective)) continue;
        const char folded = foldUnit(effective);
        if (folded == 0) continue;
        if (folded == '?') {
            if (effective >= 0x80) appendUTF8(out, effective);
            previous = 0;
            repeats = 0;
            continue;
        }
        if (folded == previous) {
            ++repeats;
        } else {
            repeats = 0;
            previous = folded;
        }
        if (repeats < 2) out.push_back(folded);
    }
    while (!out.empty() && out.back() == ' ') out.pop_back();
    return out;
}

std::vector<std::string> splitNormalized(const std::string &phrase) {
    std::vector<std::string> parts;
    std::string current;
    for (char character : phrase) {
        if (character == ' ' || character == '\t' || character == kSeparator) {
            if (!current.empty()) {
                parts.push_back(current);
                current.clear();
            }
            continue;
        }
        current.push_back(character);
    }
    if (!current.empty()) parts.push_back(current);
    return parts;
}

std::string languageBase(const std::string &tag) {
    const size_t end = tag.find_first_of("-_");
    std::string base = end == std::string::npos ? tag : tag.substr(0, end);
    std::transform(base.begin(), base.end(), base.begin(), [](unsigned char character) {
        return static_cast<char>(std::tolower(character));
    });
    return base;
}

bool languageMatches(const std::string &entryTag, const std::string &lyricLanguage) {
    if (lyricLanguage.empty()) return true;
    return languageBase(entryTag) == languageBase(lyricLanguage);
}

bool keyEquals(const char *key, size_t length, const char *expected) {
    const size_t expectedLength = std::strlen(expected);
    return length == expectedLength && std::memcmp(key, expected, expectedLength) == 0;
}

bool suppressesUniversalEntryInLanguage(const char *key, size_t length, const std::string &lyricLanguage) {
    if (lyricLanguage.empty()) return false;
    const std::string base = languageBase(lyricLanguage);
    if (base == "es" && keyEquals(key, length, "negro")) return true;
    if (base == "de" && keyEquals(key, length, "hell")) return true;
    if (base == "sv" && keyEquals(key, length, "slut")) return true;
    if (base == "nl" && keyEquals(key, length, "hoe")) return true;
    return false;
}

// ---------------------------------------------------------------------------
// Entries
// ---------------------------------------------------------------------------

struct RuntimeEntry {
    uint32_t keyOffset;
    uint32_t keyLength;
    int32_t category;
    int32_t languageIndex; // 0 = universal (en or empty)
    double severity;
};

struct Rule {
    std::string text;
    std::vector<std::string> tokens;
    bool blocked = true;
    bool caseSensitive = false;
    bool exactWords = true;
    bool phraseMatching = true;
};

/// Open-addressed hash index over one shared key arena. The whole section is four
/// contiguous vectors — no per-entry allocation, no string headers.
struct FlatIndex {
    std::vector<uint64_t> slots;   // fnv1a64 of key; 0 = empty
    std::vector<uint32_t> slotEntry;
    std::vector<RuntimeEntry> entries;
    std::vector<char> arena;
    std::vector<std::string> languages; // index 0 == universal
    size_t mask = 0;

    int32_t languageIndex(const std::string &tag) {
        if (tag.empty() || tag == "en") return 0;
        for (size_t index = 1; index < languages.size(); ++index) {
            if (languages[index] == tag) return static_cast<int32_t>(index);
        }
        languages.push_back(tag);
        return static_cast<int32_t>(languages.size() - 1);
    }

    const std::string &languageTag(int32_t index) const {
        static const std::string empty;
        if (index <= 0 || index >= static_cast<int32_t>(languages.size())) return empty;
        return languages[static_cast<size_t>(index)];
    }

    void build() {
        const size_t count = entries.size();
        size_t capacity = 16;
        while (capacity < count * 2) capacity <<= 1;
        mask = capacity - 1;
        slots.assign(capacity, 0);
        slotEntry.assign(capacity, 0);
        for (uint32_t index = 0; index < count; ++index) {
            const RuntimeEntry &entry = entries[index];
            const char *key = arena.data() + entry.keyOffset;
            uint64_t hash = fnv1a(key, entry.keyLength);
            size_t slot = hash & mask;
            while (slots[slot] != 0) slot = (slot + 1) & mask;
            slots[slot] = hash;
            slotEntry[slot] = index;
        }
    }

    /// Same cluster-scan contract as the compiled section: a key may repeat under
    /// different language tags; pick the best admissible record.
    const RuntimeEntry *find(const char *key, size_t length, const std::string &language,
                             bool multilingual) const {
        if (slots.empty()) return nullptr;
        const uint64_t hash = fnv1a(key, length);
        size_t slot = hash & mask;
        const RuntimeEntry *best = nullptr;
        double bestScore = -1;
        while (slots[slot] != 0) {
            if (slots[slot] == hash) {
                const RuntimeEntry &entry = entries[slotEntry[slot]];
                if (entry.keyLength == length
                    && std::memcmp(arena.data() + entry.keyOffset, key, length) == 0) {
                    double score;
                    if (entry.languageIndex <= 0) {
                        if (suppressesUniversalEntryInLanguage(key, length, language)) {
                            slot = (slot + 1) & mask;
                            continue;
                        }
                        score = 500'000;
                    } else {
                        const std::string tag = languageTag(entry.languageIndex);
                        if (tag.empty() || tag == "en") {
                            score = 500'000;
                        } else if (!multilingual) {
                            slot = (slot + 1) & mask;
                            continue;
                        } else {
                            score = languageMatches(tag, language) ? 1'000'000 : -1;
                        }
                    }
                    if (score >= 0) {
                        score += entry.severity;
                        if (score > bestScore) { bestScore = score; best = &entry; }
                    }
                }
            }
            slot = (slot + 1) & mask;
        }
        return best;
    }
};

// ---------------------------------------------------------------------------
// Compiled (memory-mapped) section — layout produced by tools/cm_catalog.
// All multi-byte fields little-endian; the builder and loader share it.
// ---------------------------------------------------------------------------

struct CMFileHeader {
    uint32_t magic;
    uint32_t version;
    uint32_t entryCount;
    uint32_t slotCount;
    uint32_t stringBytes;
    uint32_t langCount;
    uint32_t longestPhrase;
    uint32_t flags;
    uint64_t checksum;
    uint32_t reserved[5];
};

struct CMFileEntry {
    uint32_t keyOffset;
    uint16_t keyLength;
    uint8_t tokenCount;
    uint8_t category;
    uint8_t language;
    uint8_t flags;
    uint16_t severity; // 0..1000
};

struct CMFileSlot {
    uint64_t hash;
    uint32_t entry;
};

struct CompiledSection {
    void *mapping = nullptr;
    size_t mappingLength = 0;
    const CMFileHeader *header = nullptr;
    const CMFileEntry *records = nullptr;
    const CMFileSlot *slots = nullptr;
    const char *strings = nullptr;
    const uint8_t *languages = nullptr; // langCount × 4
    double loadMilliseconds = 0;
    uint32_t slotMask = 0;

    CompiledSection() = default;
    CompiledSection(const CompiledSection &) = delete;
    CompiledSection &operator=(const CompiledSection &) = delete;

    CompiledSection(CompiledSection &&other) noexcept { *this = std::move(other); }
    CompiledSection &operator=(CompiledSection &&other) noexcept {
        if (this != &other) {
            release();
            mapping = other.mapping; mappingLength = other.mappingLength;
            header = other.header; records = other.records; slots = other.slots;
            strings = other.strings; languages = other.languages;
            loadMilliseconds = other.loadMilliseconds; slotMask = other.slotMask;
            other.mapping = nullptr; other.header = nullptr;
        }
        return *this;
    }

    ~CompiledSection() { release(); }

    void release() {
        if (mapping != nullptr && mapping != MAP_FAILED) {
            munmap(mapping, mappingLength);
        }
        mapping = nullptr; header = nullptr;
    }

    bool load(const char *path) {
        const auto start = std::chrono::steady_clock::now();
        int fd = open(path, O_RDONLY);
        if (fd < 0) return false;
        struct stat info {};
        if (fstat(fd, &info) != 0 || info.st_size < static_cast<off_t>(sizeof(CMFileHeader))) {
            close(fd);
            return false;
        }
        const size_t length = static_cast<size_t>(info.st_size);
        void *map = mmap(nullptr, length, PROT_READ, MAP_PRIVATE, fd, 0);
        close(fd);
        if (map == MAP_FAILED) return false;

        const auto *header = static_cast<const CMFileHeader *>(map);
        const uint8_t *bytes = static_cast<const uint8_t *>(map);
        bool valid = header->magic == kFileMagic
            && header->version == kFileVersion
            && info.st_size >= static_cast<off_t>(sizeof(CMFileHeader))
            && header->langCount <= 64
            && header->entryCount <= 8'000'000
            && header->slotCount >= header->entryCount
            && (header->slotCount & (header->slotCount - 1)) == 0;
        const size_t langBytes = header->langCount * 4;
        const size_t recordBytes = header->entryCount * sizeof(CMFileEntry);
        const size_t slotBytes = header->slotCount * sizeof(CMFileSlot);
        const size_t expected = sizeof(CMFileHeader) + langBytes + recordBytes + slotBytes + header->stringBytes;
        if (valid && expected != length) valid = false;
        uint64_t checksum = 0;
        if (valid) {
            checksum = header->checksum;
            // FNV over the whole file with the checksum field zeroed.
            CMFileHeader zeroed = *header;
            zeroed.checksum = 0;
            uint64_t computed = fnv1a(&zeroed, sizeof(zeroed));
            computed = fnv1a(bytes + sizeof(zeroed), length - sizeof(zeroed), computed);
            if (computed != checksum) valid = false;
        }
        if (!valid) {
            munmap(map, length);
            return false;
        }
        const uint8_t *cursor = bytes + sizeof(CMFileHeader);
        languages = cursor; cursor += langBytes;
        records = reinterpret_cast<const CMFileEntry *>(cursor); cursor += recordBytes;
        slots = reinterpret_cast<const CMFileSlot *>(cursor); cursor += slotBytes;
        strings = reinterpret_cast<const char *>(cursor);
        this->header = header;
        slotMask = header->slotCount - 1;
        mapping = map;
        mappingLength = length;
        loadMilliseconds = std::chrono::duration<double, std::milli>(
            std::chrono::steady_clock::now() - start).count();
        return true;
    }

    /// One key may exist under several language tags. Same-hash records are scattered
    /// through the probe cluster, so the whole non-empty run must be scanned; the best
    /// language-appropriate record wins. Returns nullptr when nothing is admissible.
    const CMFileEntry *find(const char *key, size_t length, const std::string &language,
                            bool multilingual, int *scoreOut = nullptr) const {
        if (header == nullptr) return nullptr;
        const uint64_t hash = fnv1a(key, length);
        size_t slot = hash & slotMask;
        const CMFileEntry *best = nullptr;
        int bestScore = -1;
        bool precisionSuppressed = false;
        while (slots[slot].hash != 0) {
            if (slots[slot].hash == hash) {
                const CMFileEntry &entry = records[slots[slot].entry];
                if (entry.keyLength == length
                    && std::memcmp(strings + entry.keyOffset, key, length) == 0) {
                    if ((entry.flags & 4) != 0) {
                        if (!language.empty() && languageMatches(languageTag(entry.language), language)) {
                            precisionSuppressed = true;
                        }
                        slot = (slot + 1) & slotMask;
                        continue;
                    }
                    int score;
                    if (entry.language == 0) {
                        const bool foreignLyric = !language.empty() && languageBase(language) != "en";
                        const bool impreciseForForeignLyric = (entry.flags & 1) != 0 || (entry.flags & 2) == 0 || entry.severity < 700;
                        score = foreignLyric && impreciseForForeignLyric ? -1 : 500'000;
                        if (score < 0) { slot = (slot + 1) & slotMask; continue; }
                    } else {
                        const std::string tag = languageTag(entry.language);
                        if (tag.empty() || tag == "en") {
                            score = 500'000;
                        } else if (!multilingual) {
                            score = -1;
                        } else {
                            score = languageMatches(tag, language) ? 1'000'000 : -1;
                        }
                        if (score < 0) { slot = (slot + 1) & slotMask; continue; }
                    }
                    score += entry.severity;
                    if (score > bestScore) { bestScore = score; best = &entry; }
                }
            }
            slot = (slot + 1) & slotMask;
        }
        if (precisionSuppressed) {
            if (scoreOut != nullptr) *scoreOut = -1;
            return nullptr;
        }
        if (scoreOut != nullptr) *scoreOut = bestScore;
        return best;
    }

    std::string languageTag(uint8_t index) const {
        if (index >= header->langCount) return "";
        char tag[5] = {0, 0, 0, 0, 0};
        std::memcpy(tag, languages + index * 4, 4);
        return std::string(tag);
    }
};

// ---------------------------------------------------------------------------
// Per-call context: everything mutable lives here so a built catalog is
// read-only and safe to query from any thread at once.
// ---------------------------------------------------------------------------

struct RunContext {
    std::string normArena;
    std::vector<Token> tokens;
    std::vector<uint8_t> covered;
    std::vector<uint8_t> allowed;
    std::vector<CMDetection> detections;
    std::string key;
    char keyBuffer[192];
};

struct WordRange {
    int32_t location = 0;
    int32_t length = 0;
};

struct Slice {
    int32_t location = 0;
    int32_t length = 0;
    double start = 0;
    double end = 0;
};

void tokenize(const uint16_t *text, size_t length, RunContext &context) {
    std::vector<Token> &tokens = context.tokens;
    std::string &arena = context.normArena;
    size_t index = 0;
    int32_t tokenIndex = 0;
    while (index < length) {
        const char16_t unit = text[index];
        if (!isWordUnit(unit)) {
            ++index;
            continue;
        }
        const size_t start = index;
        bool uppercase = false;
        while (index < length) {
            const char16_t inner = text[index];
            if (isWordUnit(inner)) {
                if (inner >= 'A' && inner <= 'Z') uppercase = true;
                ++index;
                continue;
            }
            const bool joins = (isApostrophe(inner) || isIgnorableUnit(inner))
                && index + 1 < length && isWordUnit(text[index + 1]);
            if (joins) {
                ++index;
                continue;
            }
            break;
        }
        const uint32_t normOffset = appendNormalized(arena, text, start, index - start);
        const uint32_t normLength = static_cast<uint32_t>(arena.size() - normOffset);
        if (normLength == 0) continue;
        Token token;
        token.normOffset = normOffset;
        token.normLength = normLength;
        token.location = static_cast<int32_t>(start);
        token.length = static_cast<int32_t>(index - start);
        token.index = tokenIndex++;
        token.uppercase = uppercase;
        token.masked = std::memchr(arena.data() + normOffset, '?', normLength) != nullptr;
        tokens.push_back(token);
    }
}

int syllableCount(const uint16_t *text, size_t start, size_t length) {
    int count = 0;
    bool previousWasVowel = false;
    for (size_t index = start; index < start + length; ++index) {
        const char folded = foldUnit(text[index]);
        if (folded == 0) continue;
        const bool vowel = folded == 'a' || folded == 'e' || folded == 'i'
            || folded == 'o' || folded == 'u' || folded == 'y';
        if (vowel && !previousWasVowel) ++count;
        previousWasVowel = vowel;
    }
    return count < 1 ? 1 : count;
}

bool matchesStem(const char *token, size_t tokenLength, const std::string &word) {
    if (tokenLength == word.size() && std::memcmp(token, word.data(), tokenLength) == 0) return true;
    if (word.size() < 3 || tokenLength <= word.size()) return false;
    if (std::memcmp(token, word.data(), word.size()) != 0) return false;
    const size_t suffixLength = tokenLength - word.size();
    if (suffixLength > 4) return false;
    const std::string suffix(token + word.size(), suffixLength);
    static const char *allowed[] = {"s", "es", "ed", "d", "ing", "in", "er", "ers", "ies", "y", "a", "ah", "z"};
    for (const char *candidate : allowed) {
        if (suffix == candidate) return true;
    }
    return false;
}

bool uppercaseMatch(const uint16_t *text, const Token &token, const std::string &rule) {
    if (token.length != static_cast<int32_t>(rule.size())) return false;
    for (int32_t offset = 0; offset < token.length; ++offset) {
        if (text[token.location + offset] != static_cast<char16_t>(rule[static_cast<size_t>(offset)])) return false;
    }
    return true;
}

}  // namespace

// ============================================================================
// CMCatalog
// ============================================================================

struct CMCatalog {
    FlatIndex runtime;
    std::vector<Rule> rules;
    size_t longestPhrase = 1;
    bool multilingual = true;
    bool built = false;
    CompiledSection compiled;
};

CMCatalog *CMCatalogCreate(void) {
    return new CMCatalog();
}

void CMCatalogDestroy(CMCatalog *catalog) {
    delete catalog;
}

void CMCatalogReset(CMCatalog *catalog) {
    if (catalog == nullptr) return;
    catalog->runtime = FlatIndex();
    catalog->rules.clear();
    catalog->longestPhrase = catalog->compiled.header != nullptr
        ? catalog->compiled.header->longestPhrase : 1;
    catalog->built = false;
}

int32_t CMCatalogLoadCompiled(CMCatalog *catalog, const char *path) {
    if (catalog == nullptr || path == nullptr) return -1;
    CompiledSection section;
    if (!section.load(path)) return -1;
    // Replace atomically: the old mapping unmaps only after the new one verified.
    catalog->compiled = std::move(section);
    catalog->longestPhrase = std::max(catalog->longestPhrase,
                                      static_cast<size_t>(catalog->compiled.header->longestPhrase));
    return 0;
}

void CMCatalogSetMultilingual(CMCatalog *catalog, int32_t enabled) {
    if (catalog != nullptr) catalog->multilingual = enabled != 0;
}

void CMCatalogAddEntry(CMCatalog *catalog, const char *phrase, int32_t category, double severity, const char *language) {
    if (catalog == nullptr || phrase == nullptr) return;
    const std::string normalized = normalizePhrase(phrase);
    if (normalized.empty()) return;
    const std::vector<std::string> parts = splitNormalized(normalized);
    if (parts.empty()) return;
    RuntimeEntry entry;
    entry.category = category;
    entry.severity = severity;
    entry.languageIndex = catalog->runtime.languageIndex(language == nullptr ? "" : language);
    std::string key;
    for (size_t index = 0; index < parts.size(); ++index) {
        if (index > 0) key.push_back(kSeparator);
        key.append(parts[index]);
    }
    entry.keyOffset = static_cast<uint32_t>(catalog->runtime.arena.size());
    entry.keyLength = static_cast<uint32_t>(key.size());
    catalog->runtime.arena.insert(catalog->runtime.arena.end(), key.begin(), key.end());
    // Same normalized key wins on first write: compiled/earlier metadata is kept.
    if (catalog->built && catalog->runtime.find(key.data(), key.size(), "", true) != nullptr) {
        catalog->runtime.arena.resize(entry.keyOffset);
        return;
    }
    if (!catalog->built) {
        for (const RuntimeEntry &existing : catalog->runtime.entries) {
            if (existing.keyLength == entry.keyLength
                && std::memcmp(catalog->runtime.arena.data() + existing.keyOffset, key.data(), key.size()) == 0) {
                catalog->runtime.arena.resize(entry.keyOffset);
                return;
            }
        }
    }
    catalog->runtime.entries.push_back(entry);
    catalog->longestPhrase = std::max(catalog->longestPhrase, parts.size());
    catalog->built = false;
}

void CMCatalogAddRule(CMCatalog *catalog, const char *text, int32_t blocked, int32_t caseSensitive, int32_t exactWords, int32_t phraseMatching) {
    if (catalog == nullptr || text == nullptr) return;
    Rule rule;
    rule.text = text;
    rule.blocked = blocked != 0;
    rule.caseSensitive = caseSensitive != 0;
    rule.exactWords = exactWords != 0;
    rule.phraseMatching = phraseMatching != 0;
    rule.tokens = splitNormalized(normalizePhrase(text));
    if (rule.tokens.empty()) return;
    catalog->longestPhrase = std::max(catalog->longestPhrase, rule.tokens.size());
    catalog->rules.push_back(std::move(rule));
}

void CMCatalogBuild(CMCatalog *catalog) {
    if (catalog == nullptr) return;
    catalog->runtime.build();
    catalog->built = true;
}

CMCatalogStats CMCatalogGetStats(const CMCatalog *catalog) {
    CMCatalogStats stats{};
    if (catalog == nullptr) return stats;
    stats.runtimeEntries = static_cast<uint32_t>(catalog->runtime.entries.size());
    stats.longestPhrase = static_cast<uint32_t>(catalog->longestPhrase);
    stats.stringBytes = catalog->runtime.arena.size();
    stats.indexBytes = catalog->runtime.slots.size() * (sizeof(uint64_t) + sizeof(uint32_t));
    if (catalog->compiled.header != nullptr) {
        stats.compiledLoaded = 1;
        stats.compiledEntries = catalog->compiled.header->entryCount;
        stats.languageCount = catalog->compiled.header->langCount;
        stats.stringBytes += catalog->compiled.header->stringBytes;
        stats.indexBytes += catalog->compiled.mappingLength;
        stats.loadMilliseconds = catalog->compiled.loadMilliseconds;
    }
    stats.totalEntries = stats.compiledEntries + stats.runtimeEntries;
    return stats;
}

// ---------------------------------------------------------------------------
// Matching
// ---------------------------------------------------------------------------

namespace {

struct Candidate {
    int32_t category;
    int32_t languageIndex;       // runtime index, or compiled index + kCompiledOffset
    double severity;
};

constexpr int32_t kCompiledOffset = 1 << 20;

/// Looks one normalized key up in the compiled section, then the runtime section.
/// Only language-admissible records are returned: English/universal always matches;
/// other languages require the multilingual flag (mixed-language lyrics exist).
/// Returns the entry metadata or a category < 0 candidate.
Candidate lookup(const CMCatalog *catalog, const char *key, size_t length,
                 const std::string &language) {
    if (const CMFileEntry *entry = catalog->compiled.find(key, length, language, catalog->multilingual)) {
        return Candidate{entry->category, kCompiledOffset + entry->language, entry->severity / 1000.0};
    }
    if (const RuntimeEntry *entry = catalog->runtime.find(key, length, language, catalog->multilingual)) {
        return Candidate{entry->category, entry->languageIndex, entry->severity};
    }
    return Candidate{-1, -1, 0};
}

double confidenceFor(const Candidate &candidate, const RunContext &context, size_t start, size_t end, bool allowed) {
    double confidence = candidate.severity;
    if (allowed) confidence += 0.02;
    for (size_t index = start; index < end; ++index) {
        if (context.tokens[index].uppercase) {
            confidence += 0.01;
            break;
        }
    }
    for (size_t index = start; index < end; ++index) {
        const Token &token = context.tokens[index];
        if (token.normLength < 4) continue;
        bool distinct[64] = {false};
        int distinctCount = 0;
        const char *normalized = context.normArena.data() + token.normOffset;
        for (uint32_t i = 0; i < token.normLength; ++i) {
            const unsigned char slot = static_cast<unsigned char>(normalized[i]);
            if (slot < 64 && !distinct[slot]) {
                distinct[slot] = true;
                ++distinctCount;
            }
        }
        if (distinctCount <= 2) {
            confidence += 0.02;
            break;
        }
    }
    return std::min(1.0, confidence);
}

/// Tries up to 26^k concrete unmaskings of a token containing '?' wildcards
/// (from masked characters or unknown scripts). k is capped by kMaxMaskVariants.
bool unmaskLookup(const CMCatalog *catalog, const char *token, size_t length,
                  const std::string &language, Candidate &result) {
    size_t masks = 0;
    for (size_t i = 0; i < length; ++i) {
        if (token[i] == '?') ++masks;
    }
    // Needs at least two literal anchors: an all-mask token (e.g. CJK text folded to
    // '?') must not brute-force into a two-letter catalog word.
    if (masks == 0 || masks > kMaxMaskVariants || length - masks < 2) return false;
    char variant[32];
    if (length >= sizeof(variant)) return false;
    std::memcpy(variant, token, length);
    const uint64_t combinations = masks == 1 ? 26 : 676;
    for (uint64_t combo = 0; combo < combinations; ++combo) {
        uint64_t value = combo;
        for (size_t i = 0; i < length; ++i) {
            if (token[i] != '?') continue;
            variant[i] = static_cast<char>('a' + (value % 26));
            value /= 26;
        }
        Candidate found = lookup(catalog, variant, length, language);
        if (found.category >= 0) {
            result = found;
            return true;
        }
    }
    return false;
}

}  // namespace

size_t CM_RUN_CATALOG(CMCatalog *catalog, const uint16_t *text, size_t length, const char *language, CMDetection *out, size_t capacity) {
    if (catalog == nullptr || text == nullptr || length == 0) return 0;
    if (!catalog->built) CMCatalogBuild(catalog);
    const std::string languageTag = language == nullptr ? "" : language;

    RunContext context;
    context.normArena.reserve(length + 8);
    context.tokens.reserve(length / 5 + 4);
    tokenize(text, length, context);
    const std::vector<Token> &tokens = context.tokens;
    if (tokens.empty()) return 0;
    const char *arena = context.normArena.data();

    const size_t count = tokens.size();
    context.covered.assign(count, 0);
    context.allowed.assign(count, 0);
    context.detections.clear();
    context.detections.reserve(16);

    const auto append = [&](const Token &first, const Token &last, size_t length, int32_t category, double confidence, int32_t source) {
        CMDetection detection{};
        detection.location = first.location;
        detection.length = last.location + last.length - first.location;
        detection.tokenLocation = first.index;
        detection.tokenLength = static_cast<int32_t>(length);
        detection.category = category;
        detection.confidence = confidence;
        detection.source = source;
        context.detections.push_back(detection);
    };

    // Blocked custom rules first: a word the listener blocked always wins.
    for (const Rule &rule : catalog->rules) {
        if (!rule.blocked) continue;
        if (!rule.phraseMatching && rule.tokens.size() > 1) {
            for (const std::string &word : rule.tokens) {
                for (size_t index = 0; index < count; ++index) {
                    const Token &token = tokens[index];
                    const char *norm = arena + token.normOffset;
                    const bool matches = rule.exactWords
                        ? matchesStem(norm, token.normLength, word)
                        : std::string(norm, token.normLength).find(word) != std::string::npos;
                    if (!matches) continue;
                    if (rule.caseSensitive && !uppercaseMatch(text, token, rule.text)) continue;
                    append(token, token, 1, kUserDefinedCategory, 1.0, 1);
                    context.covered[index] = 1;
                }
            }
            continue;
        }
        if (rule.tokens.size() == 1) {
            const std::string &word = rule.tokens[0];
            for (size_t index = 0; index < count; ++index) {
                const Token &token = tokens[index];
                const char *norm = arena + token.normOffset;
                const bool matches = rule.exactWords
                    ? matchesStem(norm, token.normLength, word)
                    : std::string(norm, token.normLength).find(word) != std::string::npos;
                if (!matches) continue;
                if (rule.caseSensitive && !uppercaseMatch(text, token, rule.text)) continue;
                append(token, token, 1, kUserDefinedCategory, 1.0, 1);
                context.covered[index] = 1;
            }
            continue;
        }
        const size_t ruleLength = rule.tokens.size();
        if (ruleLength > count) continue;
        for (size_t start = 0; start + ruleLength <= count; ++start) {
            bool matches = true;
            for (size_t offset = 0; offset < ruleLength; ++offset) {
                const Token &token = tokens[start + offset];
                const char *norm = arena + token.normOffset;
                const std::string &word = rule.tokens[offset];
                if (!(rule.exactWords
                      ? matchesStem(norm, token.normLength, word)
                      : std::string(norm, token.normLength).find(word) != std::string::npos)) {
                    matches = false;
                    break;
                }
            }
            if (!matches) continue;
            append(tokens[start], tokens[start + ruleLength - 1], ruleLength, kUserDefinedCategory, 1.0, 1);
            for (size_t offset = 0; offset < ruleLength; ++offset) context.covered[start + offset] = 1;
        }
    }

    // Allowed words suppress automatic classification only.
    for (const Rule &rule : catalog->rules) {
        if (rule.blocked) continue;
        const size_t ruleLength = rule.tokens.size();
        if (ruleLength == 0 || ruleLength > count) continue;
        for (size_t start = 0; start + ruleLength <= count; ++start) {
            bool matches = true;
            for (size_t offset = 0; offset < ruleLength; ++offset) {
                const Token &token = tokens[start + offset];
                const char *norm = arena + token.normOffset;
                const std::string &word = rule.tokens[offset];
                if (!(rule.exactWords
                      ? token.normLength == word.size() && std::memcmp(norm, word.data(), word.size()) == 0
                      : std::string(norm, token.normLength).find(word) != std::string::npos)) {
                    matches = false;
                    break;
                }
            }
            if (!matches) continue;
            for (size_t offset = 0; offset < ruleLength; ++offset) context.allowed[start + offset] = 1;
        }
    }

    // Single-letter chains ("f u c k"): join the run and probe it once.
    {
        size_t index = 0;
        while (index < count) {
            size_t end = index;
            while (end < count && tokens[end].normLength == 1) ++end;
            const size_t runLength = end - index;
            if (runLength >= 3 && runLength <= kMaxLetterChain) {
                char joined[24];
                size_t joinedLength = 0;
                for (size_t i = index; i < end && joinedLength < sizeof(joined) - 1; ++i) {
                    joined[joinedLength++] = arena[tokens[i].normOffset];
                }
                Candidate found = lookup(catalog, joined, joinedLength, languageTag);
                if (found.category >= 0) {
                    const double confidence = confidenceFor(found, context, index, end, true);
                    append(tokens[index], tokens[end - 1], runLength, found.category, confidence, 0);
                    for (size_t i = index; i < end; ++i) context.covered[i] = 1;
                }
            }
            index = end + (end == index ? 1 : 0);
        }
    }

    // The word-list index: one hash probe per candidate phrase length.
    for (size_t start = 0; start < count; ++start) {
        if (context.covered[start] || context.allowed[start]) continue;
        const Token &first = tokens[start];
        const char *firstNorm = arena + first.normOffset;
        size_t keyLength = 0;
        const size_t limit = std::min(catalog->longestPhrase, count - start);
        for (size_t lengthOfPhrase = 1; lengthOfPhrase <= limit; ++lengthOfPhrase) {
            const Token &last = tokens[start + lengthOfPhrase - 1];
            const char *key;
            if (lengthOfPhrase == 1) {
                key = firstNorm;
                keyLength = first.normLength;
            } else {
                // Join into the fixed key buffer; bail out if it would overflow.
                if (keyLength == 0 || keyLength + 1 + last.normLength >= sizeof(context.keyBuffer)) break;
                context.keyBuffer[keyLength] = kSeparator;
                ++keyLength;
                std::memcpy(context.keyBuffer + keyLength, arena + last.normOffset, last.normLength);
                keyLength += last.normLength;
                key = context.keyBuffer;
            }
            Candidate found = lookup(catalog, key, keyLength, languageTag);
            if (found.category < 0 && lengthOfPhrase == 1 && first.masked) {
                unmaskLookup(catalog, firstNorm, first.normLength, languageTag, found);
            }
            if (found.category < 0) continue;
            if (context.covered[start + lengthOfPhrase - 1] || context.allowed[start + lengthOfPhrase - 1]) continue;
            const double confidence = confidenceFor(found, context, start, start + lengthOfPhrase, true);
            append(first, last, lengthOfPhrase, found.category, confidence, 0);
            for (size_t offset = 0; offset < lengthOfPhrase; ++offset) context.covered[start + offset] = 1;
            break;
        }
    }

    std::sort(context.detections.begin(), context.detections.end(), [](const CMDetection &lhs, const CMDetection &rhs) {
        if (lhs.location != rhs.location) return lhs.location < rhs.location;
        return lhs.length > rhs.length;
    });

    std::vector<CMDetection> merged;
    merged.reserve(context.detections.size());
    for (const CMDetection &detection : context.detections) {
        bool absorbed = false;
        for (const CMDetection &kept : merged) {
            if (detection.location >= kept.location && detection.location + detection.length <= kept.location + kept.length) {
                absorbed = true;
                break;
            }
        }
        if (!absorbed) merged.push_back(detection);
    }

    const size_t total = merged.size();
    if (out != nullptr && capacity > 0) {
        const size_t written = std::min(total, capacity);
        std::copy(merged.begin(), merged.begin() + static_cast<std::ptrdiff_t>(written), out);
    }
    return total;
}

size_t CM_RUN_CATALOG_SPANS(
    const uint16_t *lineText, size_t lineLength,
    const double *wordStarts, const double *wordEnds,
    const uint32_t *wordOffsets, const uint32_t *wordLengths, const uint16_t *wordText, size_t wordCount,
    double lineStart, double lineEnd,
    const int32_t *detectionLocations, const int32_t *detectionLengths, size_t detectionCount,
    CMSpan *out, size_t capacity
) {
    if (lineText == nullptr || lineLength == 0 || detectionCount == 0) return 0;
    const bool hasWordTimings = wordCount > 0 && wordStarts != nullptr && wordEnds != nullptr
        && wordOffsets != nullptr && wordLengths != nullptr && wordText != nullptr;

    std::vector<WordRange> wordRanges;
    if (hasWordTimings) {
        wordRanges.resize(wordCount);
        int32_t cursor = 0;
        for (size_t index = 0; index < wordCount; ++index) {
            const uint16_t *word = wordText + wordOffsets[index];
            const int32_t wordLength = static_cast<int32_t>(wordLengths[index]);
            int32_t found = -1;
            for (int32_t start = cursor; wordLength > 0 && start + wordLength <= static_cast<int32_t>(lineLength); ++start) {
                bool matches = true;
                for (int32_t offset = 0; offset < wordLength; ++offset) {
                    if (foldUnit(lineText[start + offset]) != foldUnit(word[offset])) {
                        matches = false;
                        break;
                    }
                }
                if (matches) {
                    found = start;
                    break;
                }
            }
            if (found >= 0) {
                wordRanges[index].location = found;
                wordRanges[index].length = wordLength;
                cursor = found + wordLength;
            } else {
                wordRanges[index].location = cursor;
                wordRanges[index].length = 0;
            }
        }
    }

    std::vector<Slice> slices;
    {
        std::vector<int> weights;
        std::vector<WordRange> outlines;
        size_t index = 0;
        while (index < lineLength) {
            if (!isWordUnit(lineText[index])) {
                ++index;
                continue;
            }
            const size_t start = index;
            while (index < lineLength) {
                if (isWordUnit(lineText[index])) {
                    ++index;
                    continue;
                }
                if (isApostrophe(lineText[index]) && index + 1 < lineLength && isWordUnit(lineText[index + 1])) {
                    ++index;
                    continue;
                }
                break;
            }
            WordRange range;
            range.location = static_cast<int32_t>(start);
            range.length = static_cast<int32_t>(index - start);
            outlines.push_back(range);
            weights.push_back(syllableCount(lineText, start, index - start));
        }
        int totalWeight = 0;
        for (int weight : weights) totalWeight += weight;
        if (totalWeight > 0) {
            const double duration = std::max(0.05, lineEnd - lineStart);
            double progress = 0.0;
            for (size_t wordIndex = 0; wordIndex < outlines.size(); ++wordIndex) {
                Slice slice;
                slice.location = outlines[wordIndex].location;
                slice.length = outlines[wordIndex].length;
                slice.start = lineStart + duration * progress / totalWeight;
                progress += weights[wordIndex];
                slice.end = std::max(slice.start + 0.06, lineStart + duration * progress / totalWeight);
                slices.push_back(slice);
            }
        }
    }

    std::vector<CMSpan> spans;
    spans.reserve(detectionCount);
    for (size_t detectionIndex = 0; detectionIndex < detectionCount; ++detectionIndex) {
        const int32_t location = detectionLocations[detectionIndex];
        const int32_t length = std::max(1, detectionLengths[detectionIndex]);
        const int32_t detectionEnd = location + length;
        bool resolved = false;
        CMSpan span{};

        if (hasWordTimings) {
            int32_t first = -1;
            int32_t last = -1;
            for (size_t index = 0; index < wordRanges.size(); ++index) {
                const WordRange &range = wordRanges[index];
                if (range.length <= 0) continue;
                const int32_t rangeEnd = range.location + range.length;
                if (rangeEnd <= location || range.location >= detectionEnd) continue;
                if (first < 0) first = static_cast<int32_t>(index);
                last = static_cast<int32_t>(index);
            }
            if (first >= 0 && last >= first) {
                span.start = wordStarts[first];
                span.end = std::max(span.start + 0.05, wordEnds[last]);
                span.confidence = 0.9;
                span.padding = 0.03;
                resolved = true;
            }
        }

        if (!resolved && !slices.empty()) {
            int32_t first = -1;
            int32_t last = -1;
            for (size_t index = 0; index < slices.size(); ++index) {
                const Slice &slice = slices[index];
                const int32_t sliceEnd = slice.location + slice.length;
                if (sliceEnd <= location || slice.location >= detectionEnd) continue;
                if (first < 0) first = static_cast<int32_t>(index);
                last = static_cast<int32_t>(index);
            }
            if (first < 0) {
                int32_t bestDistance = -1;
                for (size_t index = 0; index < slices.size(); ++index) {
                    const int32_t distance = std::abs(slices[index].location - location);
                    if (bestDistance < 0 || distance < bestDistance) {
                        bestDistance = distance;
                        first = static_cast<int32_t>(index);
                        last = static_cast<int32_t>(index);
                    }
                }
            }
            if (first >= 0 && last >= first) {
                span.start = slices[static_cast<size_t>(first)].start;
                span.end = slices[static_cast<size_t>(last)].end;
                span.confidence = 0.5;
                span.padding = 0.02;
                resolved = true;
            }
        }

        if (!resolved) {
            span.start = lineStart;
            span.end = std::max(lineStart + 0.06, lineEnd);
            span.confidence = 0.3;
            span.padding = 0.02;
        }
        spans.push_back(span);
    }

    const size_t total = spans.size();
    if (out != nullptr && capacity > 0) {
        const size_t written = std::min(total, capacity);
        std::copy(spans.begin(), spans.begin() + static_cast<std::ptrdiff_t>(written), out);
    }
    return total;
}

size_t silenceForbiddenWord(CMForbiddenWordSilenceRequest *request) {
    if (request == nullptr || request->left == nullptr || request->frameCount == 0
        || request->channelCount == 0 || request->sampleRate <= 0
        || request->channelStride == 0 || request->endTime <= request->startTime
        || (request->vocalLeft != nullptr && request->vocalStride == 0)) {
        return 0;
    }
    request->usedVocalReference = 0;

    const int64_t chunkStart = static_cast<int64_t>(request->firstFrame);
    const int64_t chunkEnd = chunkStart + static_cast<int64_t>(request->frameCount);
    const int64_t wordStart = static_cast<int64_t>(std::llround(request->startTime * request->sampleRate));
    const int64_t wordEnd = std::max(wordStart + 1, static_cast<int64_t>(std::llround(request->endTime * request->sampleRate)));
    const int64_t localStart64 = std::max<int64_t>(0, wordStart - chunkStart);
    const int64_t localEnd64 = std::min<int64_t>(static_cast<int64_t>(request->frameCount), wordEnd - chunkStart);
    if (wordEnd <= chunkStart || wordStart >= chunkEnd || localEnd64 <= localStart64) return 0;

    const size_t localStart = static_cast<size_t>(localStart64);
    const size_t localEnd = static_cast<size_t>(localEnd64);
    const size_t spanFrames = static_cast<size_t>(wordEnd - wordStart);
    const size_t rampFrames = std::max<size_t>(
        4,
        std::min<size_t>(
            static_cast<size_t>(std::llround(request->sampleRate * 0.008)),
            std::max<size_t>(1, spanFrames / 4)
        )
    );
    const bool stereo = request->channelCount > 1 && request->right != nullptr;
    const bool useVocalReference = request->vocalLeft != nullptr;
    if (useVocalReference) request->usedVocalReference = 1;

    const double cutoff = 135.0;
    const double alpha = 1.0 - std::exp(-2.0 * 3.14159265358979323846 * cutoff / request->sampleRate);
    double lowpassedCenter = 0.0;
    bool lowpassInitialized = false;
    size_t touched = 0;

    const size_t firstFrame = useVocalReference ? localStart : 0;
    for (size_t frame = firstFrame; frame < localEnd; ++frame) {
        float *leftSample = request->left + frame * request->channelStride;
        float *rightSample = stereo ? request->right + frame * request->channelStride : nullptr;
        const double left = static_cast<double>(*leftSample);
        const double right = stereo ? static_cast<double>(*rightSample) : left;
        const double center = stereo ? (left + right) * 0.5 : left;

        if (!useVocalReference) {
            if (!lowpassInitialized) {
                lowpassedCenter = center;
                lowpassInitialized = true;
            } else {
                lowpassedCenter += alpha * (center - lowpassedCenter);
            }
            if (frame < localStart) continue;
        }

        const size_t position = static_cast<size_t>(chunkStart + static_cast<int64_t>(frame) - wordStart);
        double amount = 1.0;
        if (position < rampFrames) {
            amount = static_cast<double>(position + 1) / static_cast<double>(rampFrames);
        } else if (position >= spanFrames - rampFrames) {
            amount = static_cast<double>(spanFrames - position) / static_cast<double>(rampFrames);
        }
        amount = std::max(0.0, std::min(1.0, amount));
        if (amount <= 0.0) continue;

        double cleanedLeft = left;
        double cleanedRight = right;
        if (useVocalReference) {
            const double vocalLeft = static_cast<double>(request->vocalLeft[frame * request->vocalStride]);
            const float *rightReference = request->vocalRight != nullptr ? request->vocalRight : request->vocalLeft;
            const double vocalRight = static_cast<double>(rightReference[frame * request->vocalStride]);
            cleanedLeft = left - vocalLeft * amount;
            cleanedRight = right - vocalRight * amount;
        } else {
            const double vocalEstimate = (center - lowpassedCenter) * amount;
            cleanedLeft = left - vocalEstimate;
            if (stereo) cleanedRight = right - vocalEstimate;
        }

        cleanedLeft = std::max(-1.0, std::min(1.0, cleanedLeft));
        cleanedRight = std::max(-1.0, std::min(1.0, cleanedRight));
        *leftSample = static_cast<float>(cleanedLeft);
        if (stereo) *rightSample = static_cast<float>(cleanedRight);
        ++touched;
    }
    return touched;
}
