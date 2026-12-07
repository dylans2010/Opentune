#include "ae_bitstream.h"

#include <string.h>

void ae_bw_init(ae_bit_writer *writer, uint8_t *data, size_t capacity_bytes) {
    if (writer == NULL) { return; }
    writer->data = data;
    writer->capacity_bytes = data == NULL ? 0 : capacity_bytes;
    writer->bit_count = 0;
    writer->overflowed = 0;
}

int ae_bw_write_bits(ae_bit_writer *writer, uint64_t value, unsigned count) {
    if (writer == NULL || count > 64) { return -1; }
    if (writer->overflowed) { return -1; }
    if (count > 0) {
        const size_t total_bits = writer->capacity_bytes * 8;
        if (writer->bit_count > total_bits || count > total_bits - writer->bit_count) {
            writer->overflowed = 1;
            return -1;
        }
    }

    unsigned remaining = count;
    while (remaining > 0) {
        const size_t byte_index = writer->bit_count >> 3;
        const unsigned bit_offset = (unsigned)(writer->bit_count & 7u);
        const unsigned space = 8u - bit_offset;
        const unsigned take = remaining < space ? remaining : space;
        const uint8_t mask = (uint8_t)((1u << take) - 1u);
        const uint8_t bits = (uint8_t)(value & mask);
        if (bit_offset == 0) {
            /* First write into this byte: assign so no stale buffer contents leak into the stream. */
            writer->data[byte_index] = bits;
        } else {
            writer->data[byte_index] |= (uint8_t)(bits << bit_offset);
        }
        value >>= take;
        writer->bit_count += take;
        remaining -= take;
    }
    return 0;
}

int ae_bw_write_unary(ae_bit_writer *writer, uint64_t zeros) {
    if (writer == NULL || writer->overflowed) { return -1; }
    uint64_t remaining = zeros;
    while (remaining > 0) {
        const unsigned chunk = remaining > 32 ? 32u : (unsigned)remaining;
        if (ae_bw_write_bits(writer, 0, chunk) != 0) { return -1; }
        remaining -= chunk;
    }
    return ae_bw_write_bits(writer, 1, 1);
}

void ae_bw_align(ae_bit_writer *writer) {
    if (writer == NULL) { return; }
    const unsigned remainder = (unsigned)(writer->bit_count & 7u);
    if (remainder != 0) { (void)ae_bw_write_bits(writer, 0, 8u - remainder); }
}

size_t ae_bw_bit_count(const ae_bit_writer *writer) {
    return writer == NULL ? 0 : writer->bit_count;
}

size_t ae_bw_bytes(const ae_bit_writer *writer) {
    if (writer == NULL) { return 0; }
    return (writer->bit_count + 7u) / 8u;
}

/* ── Reader ───────────────────────────────────────────────────────────────── */

void ae_br_init(ae_bit_reader *reader, const uint8_t *data, size_t size_bytes) {
    if (reader == NULL) { return; }
    reader->data = data;
    reader->size_bits = data == NULL ? 0 : size_bytes * 8;
    reader->bit_pos = 0;
    reader->failed = 0;
}

uint64_t ae_br_read_bits(ae_bit_reader *reader, unsigned count) {
    if (reader == NULL || count > 64) { return 0; }
    if (reader->failed) { return 0; }
    if (count > 0) {
        if (reader->bit_pos > reader->size_bits || count > reader->size_bits - reader->bit_pos) {
            reader->failed = 1;
            return 0;
        }
    }

    uint64_t value = 0;
    unsigned shift = 0;
    unsigned remaining = count;
    while (remaining > 0) {
        const size_t byte_index = reader->bit_pos >> 3;
        const unsigned bit_offset = (unsigned)(reader->bit_pos & 7u);
        const unsigned space = 8u - bit_offset;
        const unsigned take = remaining < space ? remaining : space;
        const uint8_t mask = (uint8_t)((1u << take) - 1u);
        const uint8_t bits = (uint8_t)((reader->data[byte_index] >> bit_offset) & mask);
        value |= (uint64_t)bits << shift;
        shift += take;
        reader->bit_pos += take;
        remaining -= take;
    }
    return value;
}

uint64_t ae_br_read_unary(ae_bit_reader *reader, uint64_t max_zeros) {
    if (reader == NULL || reader->failed) { return 0; }
    uint64_t zeros = 0;
    for (;;) {
        if (reader->bit_pos >= reader->size_bits) {
            reader->failed = 1;
            return 0;
        }
        if (ae_br_read_bits(reader, 1) != 0) { return zeros; }
        ++zeros;
        if (zeros > max_zeros) {
            reader->failed = 1;
            return 0;
        }
    }
}

void ae_br_align(ae_bit_reader *reader) {
    if (reader == NULL || reader->failed) { return; }
    const unsigned remainder = (unsigned)(reader->bit_pos & 7u);
    if (remainder != 0) { (void)ae_br_read_bits(reader, 8u - remainder); }
}

int ae_br_failed(const ae_bit_reader *reader) { return reader == NULL || reader->failed; }

size_t ae_br_bits_remaining(const ae_bit_reader *reader) {
    if (reader == NULL || reader->failed || reader->bit_pos > reader->size_bits) { return 0; }
    return reader->size_bits - reader->bit_pos;
}

uint64_t ae_zigzag_encode(int64_t value) {
    return ((uint64_t)value << 1) ^ (uint64_t)(value >> 63);
}

int64_t ae_zigzag_decode(uint64_t value) {
    return (int64_t)(value >> 1) ^ -(int64_t)(value & 1u);
}

size_t ae_varint_encode(uint64_t value, uint8_t *out) {
    size_t count = 0;
    do {
        uint8_t byte = (uint8_t)(value & 0x7Fu);
        value >>= 7;
        if (value != 0) { byte |= 0x80u; }
        if (out != NULL) { out[count] = byte; }
        ++count;
    } while (value != 0 && count < 10);
    return count;
}

int ae_varint_decode(const uint8_t *data, size_t size, uint64_t *value, size_t *consumed) {
    if (data == NULL || value == NULL) { return -1; }
    uint64_t result = 0;
    unsigned shift = 0;
    size_t index = 0;
    while (index < size && index < 10) {
        const uint8_t byte = data[index++];
        result |= (uint64_t)(byte & 0x7Fu) << shift;
        if ((byte & 0x80u) == 0) {
            *value = result;
            if (consumed != NULL) { *consumed = index; }
            return 0;
        }
        shift += 7;
    }
    return -1;
}
