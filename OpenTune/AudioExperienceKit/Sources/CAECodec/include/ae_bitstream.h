#ifndef AE_BITSTREAM_H
#define AE_BITSTREAM_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* LSB-first bit writer. The destination buffer must be zeroed by the caller. */

typedef struct {
    uint8_t *data;
    size_t capacity_bytes;
    size_t bit_count;
    int overflowed;
} ae_bit_writer;

void ae_bw_init(ae_bit_writer *writer, uint8_t *data, size_t capacity_bytes);
/* Writes the low `count` bits of `value` (count <= 64). Returns 0 on success, -1 on overflow. */
int ae_bw_write_bits(ae_bit_writer *writer, uint64_t value, unsigned count);
/* Writes `zeros` zero bits followed by a terminating one bit. */
int ae_bw_write_unary(ae_bit_writer *writer, uint64_t zeros);
/* Pads to the next byte boundary. */
void ae_bw_align(ae_bit_writer *writer);
size_t ae_bw_bit_count(const ae_bit_writer *writer);
size_t ae_bw_bytes(const ae_bit_writer *writer);

typedef struct {
    const uint8_t *data;
    size_t size_bits;
    size_t bit_pos;
    int failed;
} ae_bit_reader;

void ae_br_init(ae_bit_reader *reader, const uint8_t *data, size_t size_bytes);
/* Reads `count` bits LSB-first. Returns 0 and sets failed on out-of-bounds. */
uint64_t ae_br_read_bits(ae_bit_reader *reader, unsigned count);
/* Reads zeros until a one bit. Fails when more than `max_zeros` zeros were read. */
uint64_t ae_br_read_unary(ae_bit_reader *reader, uint64_t max_zeros);
void ae_br_align(ae_bit_reader *reader);
int ae_br_failed(const ae_bit_reader *reader);
size_t ae_br_bits_remaining(const ae_bit_reader *reader);

uint64_t ae_zigzag_encode(int64_t value);
int64_t ae_zigzag_decode(uint64_t value);

/* Bounds-checked 64-bit varint (LEB128) helpers used by payload tails. */
size_t ae_varint_encode(uint64_t value, uint8_t *out);
int ae_varint_decode(const uint8_t *data, size_t size, uint64_t *value, size_t *consumed);

#ifdef __cplusplus
} /* extern "C" */
#endif

#endif /* AE_BITSTREAM_H */
