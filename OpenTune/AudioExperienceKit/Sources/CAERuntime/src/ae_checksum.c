#include "ae_checksum.h"

#include <stdatomic.h>
#include <string.h>

/* ── CRC-32C ────────────────────────────────────────────────────────────────
   Reflected Castagnoli polynomial. The 256-entry table is built once; concurrent builders compute
   identical values, so the benign race on `table_ready` never changes behaviour. */

static uint32_t g_crc32c_table[256];
static atomic_int g_crc32c_ready = 0;

static void ae_crc32c_build_table(void) {
    for (uint32_t i = 0; i < 256; ++i) {
        uint32_t crc = i;
        for (int bit = 0; bit < 8; ++bit) {
            crc = (crc >> 1) ^ (0x82F63B78u & (uint32_t)(-(int32_t)(crc & 1u)));
        }
        g_crc32c_table[i] = crc;
    }
    atomic_store(&g_crc32c_ready, 1);
}

static inline uint32_t ae_crc32c_byte(uint32_t crc, uint8_t byte) {
    return g_crc32c_table[(crc ^ byte) & 0xFFu] ^ (crc >> 8);
}

void ae_crc32c_init(ae_crc32c_ctx *ctx) {
    if (ctx == NULL) { return; }
    if (atomic_load(&g_crc32c_ready) == 0) { ae_crc32c_build_table(); }
    ctx->state = 0xFFFFFFFFu;
}

void ae_crc32c_update(ae_crc32c_ctx *ctx, const void *data, size_t length) {
    if (ctx == NULL || data == NULL) { return; }
    if (atomic_load(&g_crc32c_ready) == 0) { ae_crc32c_build_table(); }
    const uint8_t *bytes = (const uint8_t *)data;
    uint32_t crc = ctx->state;
    for (size_t i = 0; i < length; ++i) { crc = ae_crc32c_byte(crc, bytes[i]); }
    ctx->state = crc;
}

uint32_t ae_crc32c_final(const ae_crc32c_ctx *ctx) {
    if (ctx == NULL) { return 0; }
    return ctx->state ^ 0xFFFFFFFFu;
}

uint32_t ae_crc32c(const void *data, size_t length) {
    ae_crc32c_ctx ctx;
    ae_crc32c_init(&ctx);
    ae_crc32c_update(&ctx, data, length);
    return ae_crc32c_final(&ctx);
}

/* ── CRC-16/ARC ───────────────────────────────────────────────────────────── */

uint16_t ae_crc16(const void *data, size_t length) {
    const uint8_t *bytes = (const uint8_t *)data;
    uint16_t crc = 0x0000;
    for (size_t i = 0; i < length; ++i) {
        crc ^= (uint16_t)bytes[i];
        for (int bit = 0; bit < 8; ++bit) {
            crc = (crc & 1u) ? (uint16_t)((crc >> 1) ^ 0xA001u) : (uint16_t)(crc >> 1);
        }
    }
    return crc;
}

/* ── CRC-8/ATM ────────────────────────────────────────────────────────────── */

uint8_t ae_crc8(const void *data, size_t length) {
    const uint8_t *bytes = (const uint8_t *)data;
    uint8_t crc = 0x00;
    for (size_t i = 0; i < length; ++i) {
        crc ^= bytes[i];
        for (int bit = 0; bit < 8; ++bit) {
            crc = (crc & 0x80u) ? (uint8_t)((crc << 1) ^ 0x07u) : (uint8_t)(crc << 1);
        }
    }
    return crc;
}

/* ── XXH64 ────────────────────────────────────────────────────────────────── */

static uint64_t xxh_read64(const void *p) {
    uint64_t value;
    memcpy(&value, p, sizeof(value));
    return value;
}

static uint32_t xxh_read32(const void *p) {
    uint32_t value;
    memcpy(&value, p, sizeof(value));
    return value;
}

static uint64_t xxh_rotl(uint64_t x, int r) { return (x << r) | (x >> (64 - r)); }

static uint64_t xxh_round(uint64_t acc, uint64_t input) {
    acc += input * 14029467366897019727ULL;
    acc = xxh_rotl(acc, 31);
    acc *= 11400714785074694791ULL;
    return acc;
}

static uint64_t xxh_merge(uint64_t acc, uint64_t value) {
    acc ^= xxh_round(0, value);
    return acc * 11400714785074694791ULL + 9650029242287828579ULL;
}

uint64_t ae_xxh64(const void *data, size_t length, uint64_t seed) {
    const uint8_t *p = (const uint8_t *)data;
    const uint8_t *end = p + length;
    const uint64_t p1 = 11400714785074694791ULL;
    const uint64_t p2 = 14029467366897019727ULL;
    const uint64_t p3 = 1609587929392839161ULL;
    const uint64_t p4 = 9650029242287828579ULL;
    const uint64_t p5 = 2870177450012600261ULL;
    uint64_t h = 0;

    if (length >= 32) {
        uint64_t v1 = seed + p1 + p2;
        uint64_t v2 = seed + p2;
        uint64_t v3 = seed;
        uint64_t v4 = seed - p1;
        const uint8_t *limit = end - 32;
        do {
            v1 = xxh_round(v1, xxh_read64(p)); p += 8;
            v2 = xxh_round(v2, xxh_read64(p)); p += 8;
            v3 = xxh_round(v3, xxh_read64(p)); p += 8;
            v4 = xxh_round(v4, xxh_read64(p)); p += 8;
        } while (p <= limit);
        h = xxh_rotl(v1, 1) + xxh_rotl(v2, 7) + xxh_rotl(v3, 12) + xxh_rotl(v4, 18);
        h = xxh_merge(h, v1);
        h = xxh_merge(h, v2);
        h = xxh_merge(h, v3);
        h = xxh_merge(h, v4);
    } else {
        h = seed + p5;
    }

    h += (uint64_t)length;

    while (p + 8 <= end) {
        uint64_t k1 = xxh_round(0, xxh_read64(p));
        h ^= k1;
        h = xxh_rotl(h, 27) * p1 + p4;
        p += 8;
    }

    if (p + 4 <= end) {
        h ^= (uint64_t)xxh_read32(p) * p1;
        h = xxh_rotl(h, 23) * p2 + p3;
        p += 4;
    }

    while (p < end) {
        h ^= (*p) * p5;
        h = xxh_rotl(h, 11) * p1;
        ++p;
    }

    h ^= h >> 33;
    h *= p2;
    h ^= h >> 29;
    h *= p3;
    h ^= h >> 32;
    return h;
}
