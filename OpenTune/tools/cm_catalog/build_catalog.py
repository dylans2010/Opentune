#!/usr/bin/env python3
"""Builds the compiled Clean Music catalog (cmcatalog.cmcat).

Reads curated and appropriately licensed seed sources from sources/, expands them with a
bounded, documented set of linguistic variants (inflections, intentional misspellings,
leet-digit vowel forms, obfuscation spellings and phrase compounds), deduplicates in
normalized space, and emits:

  - cmcatalog.cmcat    compiled memory-mappable index loaded by CMCatalogLoadCompiled
  - cmcatalog.json     manifest: real counts, languages, checksum, sources

Every emitted entry carries a category index (matching CleanMusicCategory.allCases order),
a severity (0-1000) and a language tag. Variants are deterministic derivations of real
seed words — no random words, no fabricated translations.

IMPORTANT: cm_fold / cm_isword / normalize_key must mirror foldUnit/isWordUnit/
isIgnorableUnit/normalizePhrase in OpenTune/CleanMusic/Core/CMCatalog.cpp exactly.
"""

import json
import os
import struct
import sys
import time
import hashlib

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.join(HERE, "sources")
OUT_DIR = os.path.join(HERE, "..", "..", "OpenTune", "CleanMusic", "Resources")

CATEGORIES = [
    "generalProfanity", "severeProfanity", "vulgarLanguage", "racialSlurs",
    "ethnicSlurs", "religiousDiscrimination", "homophobicLanguage",
    "genderDiscrimination", "hatefulExpressions", "derogatoryComments",
    "personalInsults", "harassment", "bullying", "threateningLanguage",
    "abusiveStatements", "sexuallyExplicitLanguage", "graphicViolentLanguage",
    "drugReferences", "degradingExpressions", "negativeComments", "userDefined",
]
CAT_INDEX = {name: i for i, name in enumerate(CATEGORIES)}

# ---------------------------------------------------------------------------
# Normalization — MUST mirror CMCatalog.cpp foldUnit/isIgnorableUnit/normalizePhrase.
# ---------------------------------------------------------------------------

_LATIN1 = "aaaaaaaceeeeiiiidnooooo*ouuuuypyaaaaaaaceeeeiiiidnooooo/ouuuuypy"
_LATIN_EXT_A = list(
    "aaaaaa" + "cccccccc" + "dd" +
    "dd" + "eeeeeeeeee" + "gggg" +
    "gggg" + "hhhh" + "iiiiiiii" +
    "iiiii" + "jj" + "kkk" + "llllll" +
    "llll" + "nnnnnnnn" + "oooo" +
    "oooo" + "rrrrrr" + "ssssss" +
    "ss" + "tttttt" + "uuuuuuuu" +
    "uuuu" + "ww" + "yyy" + "zzzzzz" + "s"
)
assert len(_LATIN_EXT_A) == 128, len(_LATIN_EXT_A)
_EXT_ADD = list(
    "aabbbbbbccd" + "ddddd" +      # 1E00-1E0F
    "dddd" + "e" * 10 + "ff" +     # 1E10-1E1F
    "gg" + "h" * 10 + "iiii" +     # 1E20-1E2F
    "kkkk" + "llllllll" + "mmmm" + # 1E30-1E3F
    "nnnnnnnn" + "oooooooo" +      # 1E40-1E4F
    "pppp" + "rrrrrrrr" + "ssss" + # 1E50-1E5F
    "ssssss" + "tttttttt" + "uu" + # 1E60-1E6F
    "uuuuuu" + "vvvv" + "wwwwww"   # 1E70-1E7F
)
assert len(_EXT_ADD) == 128, len(_EXT_ADD)

_CYR_UPPER = list(
    "eedgeziijlnckiud"
    "abvgdezziiklmnop"
    "rstufhccss?y?eua"
    "abvgdezziiklmnop"
    "rstufhccss?y?eua"
)
_CYR_LOWER = list(
    "eedgeziijlnckiud"
    "abvgdezziiklmnop"
    "rstufhccss?y?eua"
    "????????????????"
)
_GREEK = list(
    "avgdezitiklmnxop"
    "r?stufhpo??aeiiu"
    "avgdezitiklmnxop"
    "rsstufhpo"
)

_VIET_MAP = (
    "a" * 18 + "e" * 16 + "i" * 4 + "o" * 26 + "u" * 12 + "y" * 8
)


def cm_fold(cp):
    """Mirror of foldUnit(char16_t). Returns a char, 0 (ignorable) or '?'."""
    c = chr(cp) if cp <= 0x10FFFF else "?"
    if "a" <= c <= "z":
        return c
    if "A" <= c <= "Z":
        return chr(cp + 32)
    if "0" <= c <= "9":
        return {"1": "i", "0": "o", "3": "e", "4": "a", "5": "s",
                "7": "t", "8": "b", "2": "z", "6": "g", "9": "g"}[c]
    special = {"!": "i", "@": "a", "$": "s", "*": "?", "#": "?",
               "¥": "y", "€": "e", "°": "o", "§": "s", "©": "c",
               "®": "r", "µ": "u", "μ": "u", "×": "x"}
    if c in special:
        return special[c]
    if 0x00C0 <= cp <= 0x00FF:
        base = _LATIN1[cp - 0x00C0]
        if base not in "*/":
            return base
        if cp == 0x00DF:
            return "s"
    if 0x0100 <= cp <= 0x017F:
        return _LATIN_EXT_A[cp - 0x0100]
    if 0x1E00 <= cp <= 0x1E7F:
        return _EXT_ADD[cp - 0x1E00]
    if 0x1E80 <= cp <= 0x1EFF:
        sw = {0x1E80: "w", 0x1E81: "w", 0x1E82: "w", 0x1E83: "w", 0x1E84: "w",
              0x1E86: "w", 0x1E87: "w", 0x1E88: "w", 0x1E8A: "x", 0x1E8B: "x",
              0x1E8C: "x", 0x1E8D: "x", 0x1E8E: "y", 0x1E8F: "y",
              0x1E94: "z", 0x1E95: "z", 0x1E96: "h", 0x1E97: "t",
              0x1E98: "w", 0x1E99: "y", 0x1E9B: "s", 0x1E9E: "s", 0x1E9F: "s"}
        if cp in sw:
            return sw[cp]
        off = cp - 0x1EA0
        if 0 <= off < len(_VIET_MAP):
            return _VIET_MAP[off]
        return "?"
    if 0x0400 <= cp <= 0x044F:
        return _CYR_UPPER[cp - 0x0400]
    if 0x0450 <= cp <= 0x048F:
        return _CYR_LOWER[cp - 0x0450]
    if 0x0391 <= cp <= 0x03C9:
        return _GREEK[cp - 0x0391]
    if 0xFF01 <= cp <= 0xFF5E:
        return cm_fold(cp - 0xFEE0)
    return "?"


_IGNORABLE_SINGLE = {0x00AD, 0x034F, 0x180E, 0x2060, 0xFEFF,
                     0x200B, 0x200C, 0x200D,
                     ord("_"), ord("-"), ord("."), ord("|"), ord("/"),
                     ord("\\"), ord("~"), ord("^"), ord("!")}
_IGNORABLE_RANGES = ((0x0300, 0x036F), (0x1AB0, 0x1AFF), (0x1DC0, 0x1DFF),
                     (0x20D0, 0x20FF), (0xFE20, 0xFE2F))


def cm_is_ignorable(cp):
    if cp in _IGNORABLE_SINGLE:
        return True
    return any(lo <= cp <= hi for lo, hi in _IGNORABLE_RANGES)


_PUNCT = {0x00A0, 0x2018, 0x2019, 0x201C, 0x201D, 0x2013, 0x2014, 0x2026,
          0x3000, 0x3001, 0x3002, 0x0020, 0x0009, 0x000A, 0x000D}
_APOSTROPHE = {ord("'"), 0x2019, 0x2018, 0x02BC, 0xFF07}


def cm_isword(cp):
    if ord("0") <= cp <= ord("9") or ord("a") <= cp <= ord("z") or ord("A") <= cp <= ord("Z"):
        return True
    if chr(cp) in "@$*#":
        return True
    if cp < 0x80:
        return False
    if cm_is_ignorable(cp):
        return False
    return cp not in _PUNCT


def normalize_key(text):
    """Mirror of normalizePhrase(): returns normalized key with spaces between tokens."""
    units = [ord(c) for c in text]
    out = []
    previous = None
    repeats = 0
    for i, cp in enumerate(units):
        if cp in (ord(" "), ord("\t"), 0x00A0, 0x3000):
            if out and out[-1] != " ":
                out.append(" ")
            previous = None
            repeats = 0
            continue
        if cp in _APOSTROPHE or cm_is_ignorable(cp):
            # '!' joins intra-word as 'i' (mirror of the C++ tokenizer/normalizePhrase).
            if cp != ord("!") or i + 1 >= len(units) or not cm_isword(units[i + 1]):
                continue
            cp = ord("i")
        if not cm_isword(cp):
            continue
        folded = cm_fold(cp)
        if folded == 0:
            continue
        if folded == "?":
            if cp >= 0x80:
                out.append(chr(cp))
                previous = None
                repeats = 0
            continue
        if folded == previous:
            repeats += 1
        else:
            repeats = 0
            previous = folded
        if repeats < 2:
            out.append(folded)
    while out and out[-1] == " ":
        out.pop()
    return "".join(out)


def key_of(phrase):
    """Normalized join key used by the catalog index (tokens joined with \\x01)."""
    norm = normalize_key(phrase)
    if not norm:
        return ""
    parts = [p for p in norm.replace("\x01", " ").split(" ") if p]
    return "\x01".join(parts)


# ---------------------------------------------------------------------------
# Variant generation (normalized space)
# ---------------------------------------------------------------------------

VOWELS = "aeiou"
SUFFIXES = ["s", "es", "ed", "d", "ing", "in", "er", "ers", "ies", "y", "a", "ah", "z"]
# Documented real-world misspelling/leet-letter derivations applied to normalized keys.
CONS_SUBS = [
    ("c", "k"), ("k", "c"), ("ck", "k"), ("s", "z"), ("z", "s"),
    ("x", "ks"), ("ph", "f"), ("f", "ph"), ("th", "d"), ("d", "th"),
    ("t", "d"), ("u", "v"), ("v", "u"), ("oo", "u"), ("u", "oo"),
    ("ie", "y"), ("w", "wh"), ("g", "j"), ("j", "g"), ("c", "x"),
]
STOPWORDS = {"the", "a", "of", "you", "your", "me", "my", "i", "and", "or",
             "to", "up", "on", "in", "it", "is", "are", "be", "an", "at", "de",
             "la", "le", "el", "en", "un", "une", "du", "das", "die", "der"}


def _vowel_positions(w):
    return [i for i, c in enumerate(w) if c in VOWELS]


def _valid_variant(v, min_len=2):
    if len(v) < min_len or "?" in v:
        return False
    vowels = sum(1 for c in v if c in VOWELS)
    if len(v) >= 4 and (vowels == 0 or vowels == len(v)):
        return False
    # no consonant run longer than 4 for longer words (rejects "fsckt"-style noise)
    run = max_run = 0
    for c in v:
        run = run + 1 if c not in VOWELS else 0
        max_run = max(max_run, run)
    if len(v) >= 5 and max_run > 4:
        return False
    return True


def light_inflection_variants(w):
    out = set()
    if len(w) < 2 or not w.isascii() or not w.isalpha():
        return out
    for suffix in ("s", "es", "e", "en", "a"):
        out.add(w + suffix)
    if w.endswith("s") and len(w) > 2:
        out.add(w[:-1])
    if w.endswith("es") and len(w) > 3:
        out.add(w[:-2])
    return out


def obfuscation_variants(w):
    """Nonword-shaped obfuscations for non-English seeds.

    Transpositions and consonant swaps collide too often with ordinary Romance- and
    Germanic-language words, so only repeat-collapse obfuscation is generated here.
    """
    out = set()
    if len(w) < 2 or not w.isascii() or not w.isalpha():
        return out
    seen = set()
    doubled = 0
    for i, c in enumerate(w):
        if c in seen or doubled >= 4:
            continue
        seen.add(c)
        out.add(w[:i] + c + w[i:])
        doubled += 1
    return {v for v in out if _valid_variant(v) and v != w}


def word_variants(w, full=True):
    """Bounded linguistic variants of a normalized single-word key."""
    out = set()
    if len(w) < 2 or not w.isascii() or not w.isalpha():
        return out
    # 1. Inflections (same set the runtime stem matcher recognizes).
    for suf in SUFFIXES:
        if suf == "ies" and w.endswith("y"):
            out.add(w[:-1] + "ies")
        elif suf != "ies":
            out.add(w + suf)
    if w.endswith("ing"):
        out.add(w[:-1])          # fucking -> fuckin
    if w.endswith("in"):
        out.add(w + "g")         # fuckin -> fucking
    if w.endswith("es"):
        out.add(w[:-2])
    if w.endswith("s") and len(w) > 2:
        out.add(w[:-1])
    # 2. Single-vowel substitutions (also how leet digits fold: 4->a 3->e 1->i 0->o).
    vpos = _vowel_positions(w)
    for i in vpos:
        for v in VOWELS:
            if v != w[i]:
                out.add(w[:i] + v + w[i + 1:])
    # 3. Pairwise vowel combos — only for short words, capped.
    if full and len(w) <= 8 and 2 <= len(vpos) <= 3:
        import itertools
        combos = 0
        for i, j in itertools.combinations(vpos, 2):
            for vi in VOWELS:
                if vi == w[i]:
                    continue
                for vj in VOWELS:
                    if vj == w[j]:
                        continue
                    cand = w[:i] + vi + w[i + 1:j] + vj + w[j + 1:]
                    out.add(cand)
                    combos += 1
                    if combos >= 24:
                        break
                if combos >= 24:
                    break
            if combos >= 24:
                break
    # 4. Vowel drops (one vowel at a time).
    for i in vpos:
        cand = w[:i] + w[i + 1:]
        if _valid_variant(cand):
            out.add(cand)
    # 5. Doubled letters (repeat-collapse keeps two, so a doubled letter is a real variant).
    seen = set()
    doubled = 0
    for i, c in enumerate(w):
        if c in seen or doubled >= 4:
            continue
        seen.add(c)
        out.add(w[:i] + c + w[i:])
        doubled += 1
    # 6. Truncations.
    out.add(w[:-1])
    out.add(w[1:])
    # 6b. Adjacent-letter transpositions (common typed obfuscation, e.g. "fukc").
    if full:
        for i in range(min(len(w) - 1, 5)):
            if w[i] != w[i + 1]:
                out.add(w[:i] + w[i + 1] + w[i] + w[i + 2:])
    # 7. Documented letter substitutions, one application each.
    if full:
        for a, b in CONS_SUBS:
            start = 0
            applied = 0
            while applied < 2:
                pos = w.find(a, start)
                if pos < 0:
                    break
                out.add(w[:pos] + b + w[pos + len(a):])
                start = pos + len(a)
                applied += 1
    # 8. Common apostrophe/phonetic clippings are normalization-identical, skip.
    return {v for v in out if _valid_variant(v) and v != w}


def phrase_variants(key_tokens, max_variants=8):
    """Variants of a multi-token entry: vowel subs + drops on content words only."""
    out = set()
    content = [i for i, t in enumerate(key_tokens) if len(t) >= 4 and t not in STOPWORDS]
    for i in content[:4]:
        w = key_tokens[i]
        subs = set()
        for p in _vowel_positions(w)[:2]:
            for v in VOWELS:
                if v != w[p]:
                    subs.add(w[:p] + v + w[p + 1:])
        for p in _vowel_positions(w)[:1]:
            cand = w[:p] + w[p + 1:]
            if _valid_variant(cand):
                subs.add(cand)
        for s in sorted(subs)[:4]:
            toks = list(key_tokens)
            toks[i] = s
            out.add("\x01".join(toks))
            if len(out) >= max_variants:
                return out
    return out


# ---------------------------------------------------------------------------
# Classification of imported (uncurated) words
# ---------------------------------------------------------------------------

# Ordered substring rules -> (category, severity). First match wins.
SUBSTR_RULES = [
    (["nigg", "negro", "neeg", "coon", "sambo", "jigaboo", "jiggaboo", "darkie",
      "darky", "pickaninny", "porchmonkey", "junglebunny", "mooncricket",
      "spearchucker", "tarbaby", "jigga", "spade", "spook"], "racialSlurs", 0.92),
    (["kike", "kyke", "spic", "spick", "spik", "gook", "chink", "wetback",
      "beaner", "paki", "towelhead", "raghead", "kraut", "wog", "golliwog",
      "hymie", "sheeny", "yid", "honky", "honkey", "cracker", "cracka",
      "gringo", "wop", "dago", "guinea", "greaseball", "polack", "polak",
      "mick", "bohunk", "squarehead", "limey", "pikey", "gypsy", "abo",
      "boong", "chinaman", "coolie", "jap", "ruski", "russki", "moskal",
      "khokhol", "churka", "zipperhead", "camel jock", "dune coon",
      "sandnigg", "spearchuck", "injun", "redskin", "taig", "fenian",
      "white trash", "slant"], "ethnicSlurs", 0.88),
    (["faggot", "fagg", "fagot", "fag ", "fags", "faggy", "faggit", "poof",
      "poofter", "poofta", "pansy", "queer", "dyke", "lezbo", "lesbo", "lezz",
      "sodomite", "batty", "shirtlifter", "fudgepack", "homo"], "homophobicLanguage", 0.9),
    (["tranny", "trannie", "shemale", "ladyboy", "heshe", "troon"],
     "genderDiscrimination", 0.9),
    (["retard", "tard", "spaz", "spastic", "spakka", "mongo", "mongoloid",
      "cripple", "gimp", "sperg", "autis", "downie", "downy", "sped",
      "window licker"], "derogatoryComments", 0.85),
    (["hitler", "nazi", "kkk", "klux", "klan", "heil", "ethnic cleans",
      "white power", "white suprem", "sieg"], "hatefulExpressions", 0.9),
    (["kill", "murder", "kys", "die", "death", "shoot", "stab", "slit",
      "strangle", "beating", "lynch", "suicid", "genocide"], "threateningLanguage", 0.85),
    (["rape", "rapist", "molest", "pedo", "paedo", "gore", "behead",
      "decapit", "dismember", "mutilat", "massacre", "slaughter",
      "necrophil", "bestiality", "zoophil", "incest", "eviscerat",
      "disembowel"], "graphicViolentLanguage", 0.85),
    (["fuck", "fuk", "fck", "phuck", "fvck", "motherf", "mofo", "stfu",
      "gtfo", "wtf", "fml", "effin", "effing", "muthaf", "mothaf"],
     "severeProfanity", 0.9),
    (["shit", "crap", "bullshit", "damn", "hell", "bastard", "goddamn",
      "dammit", "merde", "mierda", "scheisse", "putain", "kurwa", "blyat",
      "caralho", "porra"], "generalProfanity", 0.85),
    (["bitch", "btch", "biatch", "bich"], "vulgarLanguage", 0.85),
    (["whore", "slut", "hoe", "skank", "slag", "thot", "tramp", "trollop",
      "hussy", "harlot", "hooker", "prostitut"], "degradingExpressions", 0.85),
    (["dick", "cock", "pussy", "cunt", "twat", "arse", "wank", "prick",
      "dildo", "penis", "vagina", "bollocks", "ballsack", "nutsack",
      "scrotum", "minge", "knob", "bellend", "clit", "anus", "boner",
      "dong", "schlong", "tosser", "piss", "ass"], "vulgarLanguage", 0.8),
    (["cum", "jizz", "orgasm", "blowjob", "blow job", "handjob", "hand job",
      "rimjob", "rimming", "masturbat", "porn", "titti", "boob", "titty",
      "nipple", "nude", "nudes", "erotic", "fellatio", "cunnilingus",
      "gangbang", "orgy", "threesome", "bondage", "vibrat", "penetrat",
      "ejaculat", "semen", "sperm", "creampie", "bukkake", "deepthroat",
      "facesitting", "fingering", "fisting", "hentai", "onlyfans",
      "stripper", "anal", "doggystyle", "sex"], "sexuallyExplicitLanguage", 0.8),
    (["cocaine", "heroin", "meth", "crack", "weed", "marijuana", "cannabis",
      "xanax", "xans", "molly", "ecstasy", "lsd", "shroom", "ketamine",
      "fentanyl", "oxycontin", "oxycodone", "percocet", "percs", "sizzurp",
      "dope", "joint", "blunt", "spliff", "stoned", "stoner", "pothead",
      "junkie", "tweaker", "kush", "ganja", "reefer", "doobie", "benzo",
      "valium", "adderall", "ritalin", "vicodin", "codeine", "opiate",
      "opioid", "dmt", "salvia", "pcp", "angel dust", "lean", "snort",
      "freebase", "krokodil", "flakka", "bath salts", "huff"], "drugReferences", 0.75),
    (["idiot", "moron", "stupid", "dumb", "loser", "cretin", "imbecile",
      "dork", "fool", "ugly", "fatass", "fat ass", "worthless", "pathetic",
      "useless", "scum", "douche", "pig", "cow", "numpty", "pillock",
      "prat", "muppet", "divvy", "halfwit", "dimwit", "nitwit", "peabrain",
      "birdbrain", "doofus", "dolt", "dunce", "dumbo", "redneck",
      "hillbilly", "hick", "yokel", "lowlife", "dirtbag", "sleaze",
      "slimeball"], "personalInsults", 0.7),
    (["bully"], "bullying", 0.6),
    (["harass"], "harassment", 0.6),
    (["hate you", "hate u", "shut up", "shutup"], "abusiveStatements", 0.7),
]


LANGUAGE_EXACT_CLASSIFICATION = {
    "es": {
        "pedo": ("generalProfanity", 0.84), "pedos": ("generalProfanity", 0.84),
        "droga": ("drugReferences", 0.75), "drogas": ("drugReferences", 0.75),
        "violar": ("graphicViolentLanguage", 0.85), "violador": ("graphicViolentLanguage", 0.85),
        "ramera": ("degradingExpressions", 0.85), "patan": ("personalInsults", 0.7),
        "tarado": ("personalInsults", 0.7),
    },
    "pt": {
        "cocaina": ("drugReferences", 0.75), "besta": ("personalInsults", 0.7),
        "burra": ("personalInsults", 0.7), "otario": ("personalInsults", 0.7),
        "vagabundo": ("personalInsults", 0.7), "vagabunda": ("personalInsults", 0.7),
    },
    "it": {
        "scemo": ("personalInsults", 0.7), "scema": ("personalInsults", 0.7),
        "scemi": ("personalInsults", 0.7), "cadavere": ("graphicViolentLanguage", 0.8),
        "secchione": ("personalInsults", 0.7), "ciccione": ("personalInsults", 0.7),
        "moccioso": ("personalInsults", 0.7), "infame": ("personalInsults", 0.7),
        "cornuto": ("personalInsults", 0.7),
    },
}


def classify(phrase_norm, lang="en"):
    """(category_index, severity*1000) for an imported word from substring evidence."""
    flat = phrase_norm.replace("\x01", " ")
    exact = LANGUAGE_EXACT_CLASSIFICATION.get(lang, {}).get(flat)
    if exact is not None:
        cat, sev = exact
        return CAT_INDEX[cat], int(round(sev * 1000))
    padded = " " + flat + " "
    for needles, cat, sev in SUBSTR_RULES:
        for n in needles:
            if n in flat or (" " + n + " ") in padded:
                return CAT_INDEX[cat], int(round(sev * 1000))
    return CAT_INDEX["generalProfanity"], 800


# ---------------------------------------------------------------------------
# Loader for the seed sources
# ---------------------------------------------------------------------------

def load_common_en():
    """High-frequency English words (google-10000-english 'no swears' list) used to
    exclude generated variants and uncurated seeds that collide with ordinary words."""
    path = os.path.join(SRC, "common_en.txt")
    out = set()
    if os.path.exists(path):
        for line in open(path, encoding="utf-8", errors="replace"):
            key = key_of(line.strip())
            if key and "\x01" not in key:
                out.add(key)
    return out


COMMON_EN = load_common_en()

PRECISION_EXCLUSIONS_RAW = {
    "es": """
        anda andá asesinato asno bizcocho bollo boniato brocha cachar callate cállate chancla chaqueta
        cocos coger cola come comer compañero compañeros concha conejo conejos copa correa cuchara cuchillo
        curtir estaca exprimir forro gomas huevo huevos idiota ignorante impermeable infierno leche lerdo
        martillo melon melones melón mico mojar montar paja pajara pájara pajaro pájaro palo papaya pargo
        pata pato pepa pico pistola plomo polvo raja rifle seno senos tirar transar travesti trio trío volar yegua zorra
        vete caliente calientes bola bolas pelota pelotas cosa mama mamá papa papá caso pasar alla allá tenga
        negro negra negros pudo aca acá ocho cliente acabado pido pesar trago pedi pedí playa gana marca ponga
        pollo jerry techo corta balas oso ruta amar rata punta naci nací tirado guitarra casó rita celos willie
        otro roto cogido ganan hueco manchas acabada gustarle popa pisar traga cono colgados pito orina racista sádico
        calamidad cantimplora puchero maciza brisco kms guinea labia naboo
    """.split(),
    "fr": """
        baiser bourré bourrée chatte déconne déconner folle gerbe gueule jouir meuf péter pipi tanche
        tard mettre gros retard envoyer gosse sauter poche douche exploser porc pot boule taper poil panier
        chérie cherie facile cher ordre classe sacré sacre chasse viré vire sucre baisse chant
        glisser dégager plume flûte pourrir grouille matos graine melon décharger crosse démonter piment shampoing
        mouillé faciale enfiler moule choper défoncer engueuler fourrer gland minou diarrhée
    """.split(),
    "it": """
        bagnarsi balle battere biga bordello cagna fava finocchio imbecille monta montare palle patacca pesce
        pomiciare pompa porco quaglia regina sbattere sbattersi sega topa vacca vangare fallo tirare pipi
        anno mente segni piscina menti scopre cancro cadavere mona marrone marroni falli culla penne spagnola spade
    """.split(),
    "pt": """
        aborto amador aranha bissexual bumbum burro cerveja comer frango assado heterosexual homosexual inferno
        lésbica mama pau peidar pênis pinto torneira transar veado rapariga saco gozar cassete
        vida cabra rabo vio sapato besta desgraça desgraçado desgraçada broche consolo pica
    """.split(),
    "de": """bimbo bonze nackt penis hell kraut moose knacker""".split(),
    "nl": """
        aardappels asbak bekken beurt gat graftak hol muts paal palen poot pot schatje standje toeter
        hoe hun slag trap douche nicht watje zeker ballen maatje troon spook mick hoera anita griet engerd balen naakt
    """.split(),
    "pl": """debil jajco jajko suka góry górę łez leż paki""".split(),
    "sv": """pippa pitt sås slut slag löser prat sådan sikta ivan mick prick slant spik spade knäcker skänk""".split(),
    "cs": """debil flundra žrát""".split(),
    "fi": """haahka lahtari muna palli pallit reikä tavara viiksi""".split(),
    "hu": """barom barmok barmokat barmot marha marhák marhákat marhát pele pelék pofa pofákat pofát""".split(),
    "tr": """çingene Çingenede Çingeneden Çingeneler Çingenelerde Çingenelerden Çingenelere Çingeneleri Çingenelerin Çingenenin Çingeneye Çingeneyi göre sık sıkı""".split(),
}
PRECISION_EXCLUSIONS = {
    lang: {key_of(word) for word in words}
    for lang, words in PRECISION_EXCLUSIONS_RAW.items()
}

FOREIGN_COMMON_PRECISION_EXCLUSIONS = "mick fritz paddy cracker".split()
for _lang in ("ar", "cs", "da", "de", "eo", "es", "fa", "fi", "fil", "fr", "hi", "hu",
              "it", "ja", "kab", "ko", "nl", "no", "pl", "pt", "pt-pt", "ru", "sv", "th",
              "tl", "tlh", "tr", "zh"):
    PRECISION_EXCLUSIONS.setdefault(_lang, set()).update(
        key_of(word) for word in FOREIGN_COMMON_PRECISION_EXCLUSIONS
    )


def precision_excluded(key, lang):
    return key in PRECISION_EXCLUSIONS.get(lang, set())


def load_seeds():
    """Returns dict normalized_key -> (category, severity*1000, lang_idx, tokens)."""
    seeds = {}

    def add(phrase, category, severity, langs, source):
        key = key_of(phrase)
        if not key:
            return 0
        cat_idx = CAT_INDEX.get(category)
        if cat_idx is None:
            raise ValueError(f"unknown category {category} for {phrase!r}")
        sev_i = int(round(severity * 1000))
        for lang in langs:
            k = (key, lang)
            prev = seeds.get(k)
            if prev is None or (source == "curated" and prev[3] != "curated") or \
               (source == prev[3] and sev_i > prev[1]):
                seeds[k] = (cat_idx, sev_i, lang, source)
        return 1

    loaded = {"curated": 0, "profane_words": 0, "cuss": 0, "ldnoobw": 0}

    # 1. Curated files (explicit category/severity/languages).
    for name in ("curated_lexicon.txt", "curated_extra.txt"):
        path = os.path.join(SRC, name)
        if not os.path.exists(path):
            continue
        for line in open(path, encoding="utf-8"):
            line = line.strip()
            if not line or line.startswith("#"):
                continue
            phrase, cat, sev, langs = line.split("\t")
            loaded["curated"] += add(phrase, cat, float(sev), langs.split(","), "curated")

    # 2. profane-words (WTFPL): English, classify by substring evidence.
    pw_path = os.path.join(SRC, "profane_words_en.json")
    if os.path.exists(pw_path):
        for phrase in json.load(open(pw_path, encoding="utf-8")):
            key = key_of(phrase)
            if not key or ("\x01" not in key and key in COMMON_EN):
                continue
            cat, sev = classify(key)
            k = (key, "en")
            if k not in seeds or seeds[k][3] != "curated":
                seeds[k] = (cat, sev, "en", "profane_words")
                loaded["profane_words"] += 1

    # 3. words/cuss (MIT): per-language files "phrase<TAB>sureness".
    cuss_dir = os.path.join(SRC, "cuss")
    if os.path.isdir(cuss_dir):
        for fname in sorted(os.listdir(cuss_dir)):
            lang = fname.rsplit(".", 1)[0]
            for line in open(os.path.join(cuss_dir, fname), encoding="utf-8", errors="replace"):
                parts = line.rstrip("\n").split("\t")
                if len(parts) != 2 or not parts[0]:
                    continue
                minimum_sureness = 1 if lang == "en" else 2
                if int(parts[1]) < minimum_sureness:
                    continue
                key = key_of(parts[0])
                if not key or ("\x01" not in key and key in COMMON_EN) or precision_excluded(key, lang):
                    continue
                cat, sev = classify(key, lang)
                sev = min(sev + int(parts[1]) * 40, 1000)
                k = (key, lang)
                if k not in seeds:
                    seeds[k] = (cat, sev, lang, "cuss")
                    loaded["cuss"] += 1

    # 4. LDNOOBW (CC-BY 4.0): per-language files.
    ld_dir = os.path.join(SRC, "ldnoobw")
    if os.path.isdir(ld_dir):
        for fname in sorted(os.listdir(ld_dir)):
            lang = fname.split("-")[0].split("_")[0]
            if lang == "fr-CA-u-sd-caqc":
                lang = "fr"
            for line in open(os.path.join(ld_dir, fname), encoding="utf-8", errors="replace"):
                phrase = line.strip()
                if not phrase or phrase.startswith("#"):
                    continue
                key = key_of(phrase)
                if not key or ("\x01" not in key and key in COMMON_EN) or precision_excluded(key, lang):
                    continue
                cat, sev = classify(key, lang)
                k = (key, lang)
                if k not in seeds:
                    seeds[k] = (cat, sev, lang, "ldnoobw")
                    loaded["ldnoobw"] += 1

    return seeds, loaded


def expand(seeds):
    """Returns final dict (key,lang) -> (cat, sev, source) including variants."""
    out = dict(seeds)
    generated = 0
    for (key, lang), (cat, sev, _l, source) in list(seeds.items()):
        tokens = key.split("\x01")
        is_curated = source == "curated"
        if len(tokens) == 1:
            w = tokens[0]
            full = lang in ("en", "fr", "es", "de", "it", "pt", "nl", "pl", "sv",
                            "da", "no", "fi")
            variants = word_variants(w, full=full and is_curated or lang == "en")
            # Outside English, broad mutation creates a large number of ordinary words
            # ("polla" -> "pollo", "mamar" -> "mama"). Keep only repeat-collapse
            # obfuscations there; curated roots also receive inflections.
            if lang != "en":
                variants = obfuscation_variants(w)
                if is_curated:
                    variants |= light_inflection_variants(w)
            for v in variants:
                if v == w or v in COMMON_EN or precision_excluded(v, lang):
                    continue
                k = (v, lang)
                new_sev = max(450, int(sev * 0.97))
                if k not in out:
                    out[k] = (cat, new_sev, lang, "variant")
                    generated += 1
        else:
            for vk in phrase_variants(tokens):
                k = (vk, lang)
                if k not in out:
                    out[k] = (cat, max(450, int(sev * 0.95)), lang, "variant")
                    generated += 1
            # Joined/split compound forms.
            joined = "".join(tokens)
            for vk in (joined,):
                k = (vk, lang)
                if len(vk) >= 3 and k not in out:
                    out[k] = (cat, max(450, int(sev * 0.95)), lang, "variant")
                    generated += 1
    return out, generated


# ---------------------------------------------------------------------------
# Binary writer — layout consumed by CMCatalogLoadCompiled.
# ---------------------------------------------------------------------------

FNV_OFFSET = 1469598103934665603
FNV_PRIME = 1099511628211


def fnv1a(data, seed=FNV_OFFSET):
    h = seed
    for b in data:
        h ^= b
        h = (h * FNV_PRIME) & 0xFFFFFFFFFFFFFFFF
    return h or 1


def build_binary(entries):
    """entries: dict (key,lang)->(cat,sev,lang,source). Returns (bytes, manifest bits)."""
    # language table: index 0 = "en" (universal)
    langs = sorted({lang for (_k, lang) in entries})
    langs.remove("en")
    langs = ["en"] + langs
    lang_idx = {l: i for i, l in enumerate(langs)}

    # string arena + records
    arena = bytearray()
    records = []
    longest = 1
    seen_keys = set()
    unique = 0
    for (key, lang), (cat, sev, _l, source) in sorted(entries.items()):
        kb = key.encode("utf-8")
        # dedupe identical normalized key+lang (already unique by dict key)
        off = len(arena)
        arena += kb
        tok_count = key.count("\x01") + 1
        longest = max(longest, tok_count)
        flags = (1 if source == "variant" else 0) | (2 if source == "curated" else 0)
        records.append((off, len(kb), tok_count, cat, lang_idx[lang], flags,
                        max(0, min(1000, int(sev)))))
        unique += 1
        seen_keys.add((key, lang))

    suppression_count = 0
    for lang, keys in sorted(PRECISION_EXCLUSIONS.items()):
        for key in sorted(keys):
            if not key or (key, lang) in seen_keys:
                continue
            kb = key.encode("utf-8")
            off = len(arena)
            arena += kb
            records.append((off, len(kb), 1, 0, lang_idx[lang], 4, 0))
            suppression_count += 1
            seen_keys.add((key, lang))

    # open-addressed slot table, same scheme as FlatIndex::build
    n = len(records)
    slot_count = 16
    while slot_count < n * 2:
        slot_count <<= 1
    slots = [(0, 0)] * slot_count
    mask = slot_count - 1
    for idx, (off, klen, _tc, _c, _l, _f, _s) in enumerate(records):
        kb = arena[off:off + klen]
        h = fnv1a(bytes(kb))
        slot = h & mask
        while slots[slot][0] != 0:
            slot = (slot + 1) & mask
        slots[slot] = (h, idx)

    # sizeof(CMFileHeader) == 64 (8-byte alignment tail padding after reserved[5]).
    HEADER_FMT = "<8IQ6I"
    lang_bytes = b"".join(l.encode("ascii")[:4].ljust(4, b"\x00") for l in langs)
    rec_bytes = b"".join(struct.pack("<IHBBBBH", *r) for r in records)
    # sizeof(CMFileSlot) == 16: u64 hash + u32 entry + tail alignment padding.
    slot_bytes = b"".join(struct.pack("<QI4x", *s) for s in slots)

    header = struct.pack(
        HEADER_FMT,
        0x31434D43, 1, n, slot_count, len(arena), len(langs),
        longest, 0, 0, 0, 0, 0, 0, 0, 0)
    payload = lang_bytes + rec_bytes + slot_bytes + bytes(arena)

    zeroed = bytearray(header)
    h = fnv1a(bytes(zeroed))
    h = fnv1a(payload, h)
    header = struct.pack(
        HEADER_FMT,
        0x31434D43, 1, n, slot_count, len(arena), len(langs),
        longest, 0, h, 0, 0, 0, 0, 0, 0)
    blob = header + payload
    return blob, langs, unique, suppression_count


def main():
    t0 = time.time()
    seeds, loaded = load_seeds()
    entries, generated = expand(seeds)
    blob, langs, unique, suppression_count = build_binary(entries)

    os.makedirs(OUT_DIR, exist_ok=True)
    bin_path = os.path.join(OUT_DIR, "cmcatalog.cmcat")
    tmp_path = bin_path + ".tmp"
    with open(tmp_path, "wb") as f:
        f.write(blob)
    os.replace(tmp_path, bin_path)

    lang_counts = {}
    for (key, lang) in entries:
        lang_counts[lang] = lang_counts.get(lang, 0) + 1

    manifest = {
        "format": "CMC1",
        "formatVersion": 1,
        "totalEntries": unique,
        "uniqueNormalizedKeys": unique,
        "precisionSuppressedKeys": suppression_count,
        "seedEntries": len(seeds),
        "generatedVariants": generated,
        "seedsBySource": loaded,
        "languages": {l: lang_counts.get(l, 0) for l in langs},
        "languageCount": len(langs),
        "fileBytes": len(blob),
        "sha256": hashlib.sha256(blob).hexdigest(),
        "builtAt": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
        "sources": [
            {"name": "LDNOOBW (Shutterstock bad-words list)",
             "license": "CC-BY-4.0",
             "url": "https://github.com/LDNOOBW/List-of-Dirty-Naughty-Obscene-and-Otherwise-Bad-Words"},
            {"name": "profane-words (zautumnz)",
             "license": "WTFPL-2.0",
             "url": "https://github.com/zautumnz/profane-words"},
            {"name": "Listenify curated lexicon",
             "license": "internal"},
        ],
        "variantPolicy": ("documented derivations: inflections, vowel substitutions "
                          "(leet folds), vowel drops, letter doubling, truncations, "
                          "consonant substitutions, content-word phrase variants"),
    }
    with open(os.path.join(OUT_DIR, "cmcatalog.json"), "w", encoding="utf-8") as f:
        json.dump(manifest, f, indent=2, sort_keys=True)

    print(f"seeds={len(seeds)} (+{generated} variants) -> {unique} entries "
          f"in {len(langs)} languages, {len(blob)} bytes, "
          f"{time.time()-t0:.1f}s -> {bin_path}")


if __name__ == "__main__":
    main()
