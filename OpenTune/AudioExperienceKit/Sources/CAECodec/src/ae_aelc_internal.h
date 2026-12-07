#ifndef AE_AELC_INTERNAL_H
#define AE_AELC_INTERNAL_H

#include "ae_aelc.h"
#include "ae_bitstream.h"
#include "ae_checksum.h"

#include <math.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#define AE_AELC_VERSION 1
#define AE_AELC_STREAM_HEADER_BYTES 20
#define AE_AELC_FRAME_FIXED_BYTES 22
#define AE_AELC_SUBFRAME_HEADER_BYTES 12
#define AE_AELC_MAX_RICE_K 40
#define AE_AELC_RICE_ESCAPE_K 63
#define AE_AELC_LPC_Q 12
#define AE_AELC_NLMS_TAPS 16
#define AE_AELC_NLMS_SHIFT 15
#define AE_AELC_NLMS_STEP 20

enum {
    AE_TRANSFORM_INDEPENDENT = 0,
    AE_TRANSFORM_MID_SIDE = 1,
    AE_TRANSFORM_LEFT_SIDE = 2,
    AE_TRANSFORM_RIGHT_SIDE = 3,
    AE_TRANSFORM_LIFTING = 4,
};

enum {
    AE_ENTROPY_RICE = 0,
    AE_ENTROPY_RANS = 1,
};

enum {
    AE_MODE_VERBATIM = 0,
    AE_MODE_FIXED = 1,
    AE_MODE_LPC = 2,
    AE_MODE_LPC_NLMS = 3,
};

static inline uint16_t ae_aelc_u16le(const uint8_t *p) {
    return (uint16_t)((uint16_t)p[0] | ((uint16_t)p[1] << 8));
}

static inline uint32_t ae_aelc_u32le(const uint8_t *p) {
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

static inline void ae_aelc_put_u16(uint8_t *p, uint16_t v) {
    p[0] = (uint8_t)(v & 0xFFu);
    p[1] = (uint8_t)((v >> 8) & 0xFFu);
}

static inline void ae_aelc_put_u32(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)(v & 0xFFu);
    p[1] = (uint8_t)((v >> 8) & 0xFFu);
    p[2] = (uint8_t)((v >> 16) & 0xFFu);
    p[3] = (uint8_t)((v >> 24) & 0xFFu);
}

static inline int64_t ae_aelc_abs64(int64_t v) { return v < 0 ? -v : v; }

static inline int64_t ae_aelc_clamp64(int64_t v, int64_t lo, int64_t hi) {
    if (v < lo) { return lo; }
    if (v > hi) { return hi; }
    return v;
}

static inline int ae_aelc_clz64(uint64_t v) {
    if (v == 0) { return 64; }
    int count = 0;
    while ((v & 0x8000000000000000ULL) == 0) { v <<= 1; ++count; }
    return count;
}

static inline unsigned ae_aelc_bit_length(uint64_t v) {
    return v == 0 ? 0u : (unsigned)(64 - ae_aelc_clz64(v));
}

/* ── Fixed polynomial predictors (orders 0...4) ───────────────────────────── */

static inline int64_t ae_aelc_fixed_predict(const int64_t *history, int index, int order) {
    switch (order) {
    case 0: return 0;
    case 1: return history[index - 1];
    case 2: return 2 * history[index - 1] - history[index - 2];
    case 3: return 3 * history[index - 1] - 3 * history[index - 2] + history[index - 3];
    case 4: return 4 * history[index - 1] - 6 * history[index - 2] + 4 * history[index - 3] - history[index - 4];
    default: return 0;
    }
}

static inline void ae_aelc_fixed_residuals(const int64_t *samples, int count, int order, int64_t *residuals) {
    const int start = order > count ? count : order;
    for (int i = 0; i < start; ++i) { residuals[i] = samples[i]; }
    for (int i = start; i < count; ++i) {
        residuals[i] = samples[i] - ae_aelc_fixed_predict(samples, i, order);
    }
}

/* ── LPC (autocorrelation + Levinson-Durbin, Q12 coefficients) ────────────── */

static inline int ae_aelc_lpc_coefficients(const int64_t *samples, int count, int order, int16_t *quantized) {
    if (order < 1 || order > 32 || count <= order + 4) { return 0; }
    double *windowed = (double *)malloc(sizeof(double) * (size_t)count);
    if (windowed == NULL) { return 0; }
    for (int i = 0; i < count; ++i) {
        const double window = 0.5 - 0.5 * cos(2.0 * 3.14159265358979323846 * (double)i / (double)(count - 1));
        windowed[i] = (double)samples[i] * window;
    }

    double autocorrelation[33];
    for (int lag = 0; lag <= order; ++lag) {
        double sum = 0;
        for (int i = lag; i < count; ++i) { sum += windowed[i] * windowed[i - lag]; }
        autocorrelation[lag] = sum;
    }
    free(windowed);

    if (!(autocorrelation[0] > 1e-9) || !isfinite(autocorrelation[0])) { return 0; }
    autocorrelation[0] += autocorrelation[0] * 1e-9;

    double a[33] = {0};
    double error = autocorrelation[0];
    for (int i = 1; i <= order; ++i) {
        double accumulator = autocorrelation[i];
        for (int j = 1; j < i; ++j) { accumulator -= a[j] * autocorrelation[i - j]; }
        const double reflection = accumulator / error;
        if (!isfinite(reflection)) { return 0; }
        a[i] = reflection;
        for (int j = 1; j < i; ++j) { a[j] -= reflection * a[i - j]; }
        error *= (1.0 - reflection * reflection);
        if (!(error > 0) || !isfinite(error)) { return 0; }
    }

    for (int j = 1; j <= order; ++j) {
        double scaled = a[j] * (double)(1 << AE_AELC_LPC_Q);
        if (!isfinite(scaled)) { return 0; }
        scaled = scaled > 32767.0 ? 32767.0 : (scaled < -32768.0 ? -32768.0 : scaled);
        quantized[j - 1] = (int16_t)lrint(scaled);
    }
    return 1;
}

static inline int64_t ae_aelc_lpc_predict(const int64_t *samples, int index, const int16_t *coefficients, int order) {
    int64_t sum = 0;
    for (int k = 1; k <= order; ++k) { sum += (int64_t)coefficients[k - 1] * samples[index - k]; }
    return (sum + (1 << (AE_AELC_LPC_Q - 1))) >> AE_AELC_LPC_Q;
}

static inline void ae_aelc_lpc_residuals(const int64_t *samples, int count, const int16_t *coefficients, int order, int64_t *residuals) {
    for (int i = 0; i < count; ++i) {
        residuals[i] = i < order ? samples[i] : samples[i] - ae_aelc_lpc_predict(samples, i, coefficients, order);
    }
}

/* ── Integer NLMS second stage (archival) ─────────────────────────────────── */

static inline int32_t ae_aelc_nlms_scale(int32_t value) {
    const int32_t limit = 1 << 20;
    return value > limit ? limit : (value < -limit ? -limit : value);
}

static inline void ae_aelc_nlms_residuals(const int64_t *input, int count, int64_t *output) {
    int32_t weights[AE_AELC_NLMS_TAPS];
    int32_t history[AE_AELC_NLMS_TAPS];
    memset(weights, 0, sizeof(weights));
    memset(history, 0, sizeof(history));

    for (int i = 0; i < count; ++i) {
        int64_t accumulator = 0;
        for (int k = 0; k < AE_AELC_NLMS_TAPS; ++k) {
            accumulator += (int64_t)weights[k] * (int64_t)history[k];
        }
        const int64_t prediction = accumulator >> AE_AELC_NLMS_SHIFT;
        const int64_t error = input[i] - prediction;
        output[i] = error;

        const int32_t scaled_error = ae_aelc_nlms_scale((int32_t)(error >> 4));
        for (int k = 0; k < AE_AELC_NLMS_TAPS; ++k) {
            const int32_t delta = (int32_t)(((int64_t)scaled_error * (int64_t)(history[k] >> 8)) >> AE_AELC_NLMS_STEP);
            weights[k] = (int32_t)ae_aelc_clamp64((int64_t)weights[k] + (int64_t)delta, -(1 << 18), 1 << 18);
        }
        for (int k = AE_AELC_NLMS_TAPS - 1; k > 0; --k) { history[k] = history[k - 1]; }
        history[0] = (int32_t)ae_aelc_clamp64(input[i], -(1 << 23), 1 << 23);
    }
}

static inline void ae_aelc_nlms_apply(const int64_t *errors, int count, int64_t *reconstructed) {
    int32_t weights[AE_AELC_NLMS_TAPS];
    int32_t history[AE_AELC_NLMS_TAPS];
    memset(weights, 0, sizeof(weights));
    memset(history, 0, sizeof(history));

    for (int i = 0; i < count; ++i) {
        int64_t accumulator = 0;
        for (int k = 0; k < AE_AELC_NLMS_TAPS; ++k) {
            accumulator += (int64_t)weights[k] * (int64_t)history[k];
        }
        const int64_t prediction = accumulator >> AE_AELC_NLMS_SHIFT;
        const int64_t value = errors[i] + prediction;
        reconstructed[i] = value;

        const int32_t scaled_error = ae_aelc_nlms_scale((int32_t)(errors[i] >> 4));
        for (int k = 0; k < AE_AELC_NLMS_TAPS; ++k) {
            const int32_t delta = (int32_t)(((int64_t)scaled_error * (int64_t)(history[k] >> 8)) >> AE_AELC_NLMS_STEP);
            weights[k] = (int32_t)ae_aelc_clamp64((int64_t)weights[k] + (int64_t)delta, -(1 << 18), 1 << 18);
        }
        for (int k = AE_AELC_NLMS_TAPS - 1; k > 0; --k) { history[k] = history[k - 1]; }
        history[0] = (int32_t)ae_aelc_clamp64(value, -(1 << 23), 1 << 23);
    }
}

/* ── Golomb-Rice ──────────────────────────────────────────────────────────── */

static inline int ae_aelc_partition_count(int exp) { return 1 << (exp < 0 ? 0 : (exp > 6 ? 6 : exp)); }

static inline int ae_aelc_partition_bounds(int count, int exp, int partition, int *start, int *length) {
    const int parts = ae_aelc_partition_count(exp);
    const int per = (count + parts - 1) / parts;
    const int begin = partition * per;
    if (begin >= count) { return 0; }
    const int end = begin + per > count ? count : begin + per;
    *start = begin;
    *length = end - begin;
    return 1;
}

/* Chooses the cheapest Rice parameter for one partition using a bit-length histogram. */
static inline uint8_t ae_aelc_rice_choose_k(const int64_t *residuals, int start, int length) {
    unsigned histogram[65];
    memset(histogram, 0, sizeof(histogram));
    unsigned max_bits = 0;
    for (int i = 0; i < length; ++i) {
        const uint64_t mapped = ae_zigzag_encode(residuals[start + i]);
        const unsigned bits = ae_aelc_bit_length(mapped);
        histogram[bits]++;
        if (bits > max_bits) { max_bits = bits; }
    }

    uint64_t best_cost = UINT64_MAX;
    uint8_t best_k = 0;
    for (uint8_t k = 0; k <= AE_AELC_MAX_RICE_K; ++k) {
        uint64_t cost = (uint64_t)length * (uint64_t)(k + 1);
        for (unsigned bits = k + 1; bits <= 64; ++bits) {
            if (histogram[bits] == 0) { continue; }
            const unsigned shift = bits - k;
            const uint64_t contribution = shift > 40 ? (1ULL << 40) : (1ULL << shift);
            cost += (uint64_t)histogram[bits] * contribution;
            if (cost > (1ULL << 60)) { break; }
        }
        if (cost < best_cost) {
            best_cost = cost;
            best_k = k;
        }
    }

    const uint64_t escape_cost = (uint64_t)length * 64 + 6;
    if (max_bits > 48 && escape_cost < best_cost) { return AE_AELC_RICE_ESCAPE_K; }
    return best_k;
}

/* Returns the exact encoded size in bytes for the chosen partition layout. */
static inline size_t ae_aelc_rice_encoded_size(const int64_t *residuals, int count, int exp) {
    const int parts = ae_aelc_partition_count(exp);
    size_t bits = 8; /* partition exponent */
    for (int part = 0; part < parts; ++part) {
        int start = 0;
        int length = 0;
        if (!ae_aelc_partition_bounds(count, exp, part, &start, &length)) { continue; }
        const uint8_t k = ae_aelc_rice_choose_k(residuals, start, length);
        bits += 6;
        if (k == AE_AELC_RICE_ESCAPE_K) {
            bits += (size_t)length * 64;
            continue;
        }
        bits += (size_t)length * (size_t)(k + 1);
        for (int i = 0; i < length; ++i) {
            bits += (size_t)(ae_zigzag_encode(residuals[start + i]) >> k);
        }
    }
    return (bits + 7) / 8;
}

static inline int ae_aelc_rice_encode(const int64_t *residuals, int count, int exp, uint8_t *out, size_t capacity, size_t *written) {
    ae_bit_writer writer;
    ae_bw_init(&writer, out, capacity);
    if (ae_bw_write_bits(&writer, (uint64_t)exp, 8) != 0) { return -1; }

    const int parts = ae_aelc_partition_count(exp);
    for (int part = 0; part < parts; ++part) {
        int start = 0;
        int length = 0;
        if (!ae_aelc_partition_bounds(count, exp, part, &start, &length)) { continue; }
        const uint8_t k = ae_aelc_rice_choose_k(residuals, start, length);
        if (ae_bw_write_bits(&writer, k, 6) != 0) { return -1; }
        for (int i = 0; i < length; ++i) {
            const uint64_t mapped = ae_zigzag_encode(residuals[start + i]);
            if (k == AE_AELC_RICE_ESCAPE_K) {
                if (ae_bw_write_bits(&writer, mapped, 64) != 0) { return -1; }
            } else {
                if (ae_bw_write_unary(&writer, mapped >> k) != 0) { return -1; }
                if (ae_bw_write_bits(&writer, mapped, k) != 0) { return -1; }
            }
        }
    }
    ae_bw_align(&writer);
    if (writer.overflowed) { return -1; }
    *written = ae_bw_bytes(&writer);
    return 0;
}

static inline int ae_aelc_rice_decode(const uint8_t *payload, size_t size, int count, int64_t *out) {
    ae_bit_reader reader;
    ae_br_init(&reader, payload, size);
    const int exp = (int)ae_br_read_bits(&reader, 8);
    if (ae_br_failed(&reader) || exp > 6) { return -1; }

    const int parts = ae_aelc_partition_count(exp);
    for (int part = 0; part < parts; ++part) {
        int start = 0;
        int length = 0;
        if (!ae_aelc_partition_bounds(count, exp, part, &start, &length)) { continue; }
        const int k = (int)ae_br_read_bits(&reader, 6);
        if (ae_br_failed(&reader)) { return -1; }
        for (int i = 0; i < length; ++i) {
            uint64_t mapped = 0;
            if (k == AE_AELC_RICE_ESCAPE_K) {
                mapped = ae_br_read_bits(&reader, 64);
            } else {
                if (k > 40) { return -1; }
                const uint64_t quotient = ae_br_read_unary(&reader, (1ULL << 40));
                if (ae_br_failed(&reader)) { return -1; }
                const uint64_t remainder = k == 0 ? 0 : ae_br_read_bits(&reader, (unsigned)k);
                mapped = (quotient << k) | remainder;
            }
            if (ae_br_failed(&reader)) { return -1; }
            out[start + i] = ae_zigzag_decode(mapped);
        }
    }
    return 0;
}

/* ── rANS (32-bit state, 12-bit probabilities) ────────────────────────────── */

#define AE_RANS_SCALE_BITS 12
#define AE_RANS_TOTAL (1 << AE_RANS_SCALE_BITS)
#define AE_RANS_LOWER (1u << 23)
#define AE_RANS_MAX_SYMBOLS 256
#define AE_RANS_ESCAPE_SYMBOL 255

static inline size_t ae_aelc_rans_max_size(int count) {
    return (size_t)count * 4 + 4096;
}

static inline uint32_t ae_aelc_rans_symbol(int64_t residual) {
    const uint64_t mapped = ae_zigzag_encode(residual);
    return mapped < AE_RANS_ESCAPE_SYMBOL ? (uint32_t)mapped : AE_RANS_ESCAPE_SYMBOL;
}

/* Builds normalized frequencies summing to 4096. Returns 0 on success. */
static inline int ae_aelc_rans_build_frequencies(const int64_t *residuals, int count, uint16_t *frequencies) {
    uint32_t counts[AE_RANS_MAX_SYMBOLS];
    memset(counts, 0, sizeof(counts));
    for (int i = 0; i < count; ++i) { counts[ae_aelc_rans_symbol(residuals[i])]++; }

    uint32_t used = 0;
    for (int s = 0; s < AE_RANS_MAX_SYMBOLS; ++s) {
        if (counts[s] > 0) { used++; }
    }
    if (used == 0) { return -1; }

    uint32_t assigned = 0;
    int largest = 0;
    for (int s = 0; s < AE_RANS_MAX_SYMBOLS; ++s) {
        if (counts[s] == 0) {
            frequencies[s] = 0;
            continue;
        }
        uint32_t value = (uint32_t)(((uint64_t)counts[s] * AE_RANS_TOTAL) / (uint64_t)count);
        if (value == 0) { value = 1; }
        if (value > AE_RANS_TOTAL - 255) { value = AE_RANS_TOTAL - 255; }
        frequencies[s] = (uint16_t)value;
        assigned += value;
        if (counts[s] > counts[largest]) { largest = s; }
    }

    if (assigned < AE_RANS_TOTAL) {
        frequencies[largest] = (uint16_t)(frequencies[largest] + (AE_RANS_TOTAL - assigned));
    } else if (assigned > AE_RANS_TOTAL) {
        uint32_t excess = assigned - AE_RANS_TOTAL;
        for (int s = 0; s < AE_RANS_MAX_SYMBOLS && excess > 0; ++s) {
            if (frequencies[s] <= 1) { continue; }
            const uint32_t reducible = frequencies[s] - 1;
            const uint32_t reduction = reducible < excess ? reducible : excess;
            frequencies[s] = (uint16_t)(frequencies[s] - reduction);
            excess -= reduction;
        }
        if (excess > 0) { return -1; }
    }
    return 0;
}

static inline void ae_aelc_rans_cumulative(const uint16_t *frequencies, uint16_t *cumulative) {
    uint32_t sum = 0;
    for (int s = 0; s < AE_RANS_MAX_SYMBOLS; ++s) {
        cumulative[s] = (uint16_t)sum;
        sum += frequencies[s];
    }
}

/* Encodes into `out`; returns bytes written (0 on failure). */
static inline size_t ae_aelc_rans_encode(const int64_t *residuals, int count, uint8_t *out, size_t capacity) {
    if (count <= 0 || capacity < 4096) { return 0; }
    uint16_t frequencies[AE_RANS_MAX_SYMBOLS];
    if (ae_aelc_rans_build_frequencies(residuals, count, frequencies) != 0) { return 0; }
    uint16_t cumulative[AE_RANS_MAX_SYMBOLS];
    ae_aelc_rans_cumulative(frequencies, cumulative);

    const size_t table_bytes = AE_RANS_MAX_SYMBOLS * 2;
    if (capacity < table_bytes + 8) { return 0; }
    for (int s = 0; s < AE_RANS_MAX_SYMBOLS; ++s) {
        ae_aelc_put_u16(out + s * 2, frequencies[s]);
    }

    uint8_t *escape_buffer = (uint8_t *)malloc((size_t)count * 10 + 16);
    if (escape_buffer == NULL) { return 0; }
    size_t escape_size = 0;
    uint32_t escape_count = 0;
    /* Escape values are written in forward order so the decoder reads them in stream order. */
    for (int i = 0; i < count; ++i) {
        if (ae_aelc_rans_symbol(residuals[i]) == AE_RANS_ESCAPE_SYMBOL) {
            escape_size += ae_varint_encode(ae_zigzag_encode(residuals[i]), escape_buffer + escape_size);
            escape_count++;
        }
    }

    uint8_t *stream = (uint8_t *)malloc((size_t)count * 4 + 1024);
    if (stream == NULL) {
        free(escape_buffer);
        return 0;
    }
    uint8_t *cursor = stream + ((size_t)count * 4 + 1024);
    uint32_t state = AE_RANS_LOWER;

    for (int i = count - 1; i >= 0; --i) {
        const uint32_t symbol = ae_aelc_rans_symbol(residuals[i]);
        const uint32_t frequency = frequencies[symbol];
        if (frequency == 0) {
            free(stream);
            free(escape_buffer);
            return 0;
        }
        const uint32_t maximum = ((AE_RANS_LOWER >> AE_RANS_SCALE_BITS) << 8) * frequency;
        uint32_t x = state;
        while (x >= maximum) {
            if (cursor <= stream) {
                free(stream);
                free(escape_buffer);
                return 0;
            }
            *--cursor = (uint8_t)(x & 0xFFu);
            x >>= 8;
        }
        state = ((x / frequency) << AE_RANS_SCALE_BITS) + (x % frequency) + cumulative[symbol];
    }

    if (cursor - stream < 4) {
        free(stream);
        free(escape_buffer);
        return 0;
    }
    cursor -= 4;
    cursor[0] = (uint8_t)((state >> 24) & 0xFFu);
    cursor[1] = (uint8_t)((state >> 16) & 0xFFu);
    cursor[2] = (uint8_t)((state >> 8) & 0xFFu);
    cursor[3] = (uint8_t)(state & 0xFFu);
    const size_t stream_size = (size_t)(stream + ((size_t)count * 4 + 1024) - cursor);

    const size_t total = table_bytes + 4 + 4 + stream_size + escape_size;
    if (total > capacity) {
        free(stream);
        free(escape_buffer);
        return 0;
    }
    uint8_t *destination = out + table_bytes;
    ae_aelc_put_u32(destination, (uint32_t)stream_size);
    ae_aelc_put_u32(destination + 4, escape_count);
    memcpy(destination + 8, cursor, stream_size);
    if (escape_size > 0) { memcpy(destination + 8 + stream_size, escape_buffer, escape_size); }

    free(stream);
    free(escape_buffer);
    return total;
}

static inline int ae_aelc_rans_decode(const uint8_t *payload, size_t size, int count, int64_t *out) {
    if (size < AE_RANS_MAX_SYMBOLS * 2 + 8) { return -1; }
    uint16_t frequencies[AE_RANS_MAX_SYMBOLS];
    uint32_t total = 0;
    for (int s = 0; s < AE_RANS_MAX_SYMBOLS; ++s) {
        frequencies[s] = ae_aelc_u16le(payload + s * 2);
        total += frequencies[s];
    }
    if (total != AE_RANS_TOTAL) { return -1; }

    uint16_t cumulative[AE_RANS_MAX_SYMBOLS];
    ae_aelc_rans_cumulative(frequencies, cumulative);

    uint8_t *lookup = (uint8_t *)malloc(AE_RANS_TOTAL);
    if (lookup == NULL) { return -1; }
    for (int s = 0; s < AE_RANS_MAX_SYMBOLS; ++s) {
        for (uint32_t index = 0; index < frequencies[s]; ++index) {
            lookup[cumulative[s] + index] = (uint8_t)s;
        }
    }

    const uint32_t stream_size = ae_aelc_u32le(payload + AE_RANS_MAX_SYMBOLS * 2);
    const uint32_t escape_count = ae_aelc_u32le(payload + AE_RANS_MAX_SYMBOLS * 2 + 4);
    const uint8_t *stream = payload + AE_RANS_MAX_SYMBOLS * 2 + 8;
    if (stream_size < 4 || stream_size > size - AE_RANS_MAX_SYMBOLS * 2 - 8) {
        free(lookup);
        return -1;
    }
    const uint8_t *stream_end = stream + stream_size;
    const uint8_t *escape = stream_end;
    const uint8_t *escape_end = payload + size;

    uint32_t state = ((uint32_t)stream[0] << 24) | ((uint32_t)stream[1] << 16)
        | ((uint32_t)stream[2] << 8) | (uint32_t)stream[3];
    const uint8_t *cursor = stream + 4;
    uint32_t escapes_read = 0;

    for (int i = 0; i < count; ++i) {
        if (state < AE_RANS_LOWER) {
            free(lookup);
            return -1;
        }
        const uint32_t slot = state & (AE_RANS_TOTAL - 1);
        const uint32_t symbol = lookup[slot];
        state = (uint32_t)frequencies[symbol] * (state >> AE_RANS_SCALE_BITS)
            + slot - (uint32_t)cumulative[symbol];
        while (state < AE_RANS_LOWER) {
            if (cursor >= stream_end) {
                free(lookup);
                return -1;
            }
            state = (state << 8) | (uint32_t)(*cursor++);
        }
        if (symbol == AE_RANS_ESCAPE_SYMBOL) {
            uint64_t value = 0;
            size_t consumed = 0;
            if (escapes_read >= escape_count || escape >= escape_end) {
                free(lookup);
                return -1;
            }
            if (ae_varint_decode(escape, (size_t)(escape_end - escape), &value, &consumed) != 0) {
                free(lookup);
                return -1;
            }
            escape += consumed;
            escapes_read++;
            out[i] = ae_zigzag_decode(value);
        } else {
            out[i] = ae_zigzag_decode(symbol);
        }
    }
    free(lookup);
    return 0;
}

/* ── Transforms ───────────────────────────────────────────────────────────── */

/* Applies the reversible transform into `out` planes (each `count` samples). */
static inline void ae_aelc_transform_encode(int64_t *const *in, int channels, int count, int transform, const int16_t *weights, int64_t *const *out) {
    for (int c = 0; c < channels; ++c) {
        if (transform == AE_TRANSFORM_MID_SIDE && c == 0) {
            for (int i = 0; i < count; ++i) { out[0][i] = in[1][i] + ((in[0][i] - in[1][i]) >> 1); }
        } else if (transform == AE_TRANSFORM_MID_SIDE && c == 1) {
            for (int i = 0; i < count; ++i) { out[1][i] = in[0][i] - in[1][i]; }
        } else if (transform == AE_TRANSFORM_LEFT_SIDE && c == 0) {
            for (int i = 0; i < count; ++i) { out[0][i] = in[0][i]; }
        } else if (transform == AE_TRANSFORM_LEFT_SIDE && c == 1) {
            for (int i = 0; i < count; ++i) { out[1][i] = in[0][i] - in[1][i]; }
        } else if (transform == AE_TRANSFORM_RIGHT_SIDE && c == 0) {
            for (int i = 0; i < count; ++i) { out[0][i] = in[1][i] - in[0][i]; }
        } else if (transform == AE_TRANSFORM_RIGHT_SIDE && c == 1) {
            for (int i = 0; i < count; ++i) { out[1][i] = in[1][i]; }
        } else if (transform == AE_TRANSFORM_LIFTING && c > 0) {
            const int32_t weight = weights[c - 1];
            for (int i = 0; i < count; ++i) {
                out[c][i] = in[c][i] - (((int64_t)weight * out[c - 1][i] + 2048) >> 12);
            }
        } else {
            for (int i = 0; i < count; ++i) { out[c][i] = in[c][i]; }
        }
    }
}

static inline void ae_aelc_transform_decode(int64_t *const *in, int channels, int count, int transform, const int16_t *weights, int64_t *const *out) {
    for (int c = 0; c < channels; ++c) {
        for (int i = 0; i < count; ++i) { out[c][i] = in[c][i]; }
    }
    if (transform == AE_TRANSFORM_MID_SIDE) {
        for (int i = 0; i < count; ++i) {
            const int64_t side = out[1][i];
            const int64_t mid = out[0][i];
            const int64_t right = mid - (side >> 1);
            out[1][i] = right;
            out[0][i] = right + side;
        }
    } else if (transform == AE_TRANSFORM_LEFT_SIDE) {
        for (int i = 0; i < count; ++i) { out[1][i] = out[0][i] - out[1][i]; }
    } else if (transform == AE_TRANSFORM_RIGHT_SIDE) {
        for (int i = 0; i < count; ++i) { out[0][i] = out[1][i] - out[0][i]; }
    } else if (transform == AE_TRANSFORM_LIFTING) {
        for (int c = channels - 1; c > 0; --c) {
            const int32_t weight = weights[c - 1];
            for (int i = 0; i < count; ++i) {
                out[c][i] = out[c][i] + (((int64_t)weight * out[c - 1][i] + 2048) >> 12);
            }
        }
    }
}

/* Chooses the correlation weight in Q12 for the lifting chain. */
static inline int16_t ae_aelc_lifting_weight(const int64_t *current, const int64_t *reference, int count) {
    double correlation = 0;
    double energy = 0;
    for (int i = 0; i < count; ++i) {
        correlation += (double)current[i] * (double)reference[i];
        energy += (double)reference[i] * (double)reference[i];
    }
    if (energy <= 0) { return 0; }
    double weight = correlation / energy * 4096.0;
    if (!isfinite(weight)) { return 0; }
    if (weight > 8192.0) { weight = 8192.0; }
    if (weight < -8192.0) { weight = -8192.0; }
    return (int16_t)lrint(weight);
}

static inline int64_t ae_aelc_plane_energy(const int64_t *plane, int count) {
    int64_t sum = 0;
    for (int i = 0; i < count; ++i) {
        const int64_t value = plane[i];
        sum += value < 0 ? -value : value;
    }
    return sum;
}

#endif /* AE_AELC_INTERNAL_H */
