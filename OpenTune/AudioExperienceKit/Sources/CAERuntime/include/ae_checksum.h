#ifndef AE_CHECKSUM_H
#define AE_CHECKSUM_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// CRC-32C (Castagnoli), polynomial 0x1EDC6F41, reflected, init/xorout 0xFFFFFFFF.
uint32_t ae_crc32c(const void *data, size_t length);

typedef struct {
    uint32_t state;
} ae_crc32c_ctx;

void ae_crc32c_init(ae_crc32c_ctx *ctx);
void ae_crc32c_update(ae_crc32c_ctx *ctx, const void *data, size_t length);
uint32_t ae_crc32c_final(const ae_crc32c_ctx *ctx);

/// CRC-16/ARC (poly 0x8005 reflected, init 0x0000).
uint16_t ae_crc16(const void *data, size_t length);

/// CRC-8/ATM (poly 0x07, init 0x00).
uint8_t ae_crc8(const void *data, size_t length);

/// XXH64 (64-bit xxHash) for fast non-cryptographic content hashing.
uint64_t ae_xxh64(const void *data, size_t length, uint64_t seed);

/// SHA-256 helpers are implemented in Swift (AEFoundation) for portability.

#ifdef __cplusplus
} // extern "C"
#endif

#endif // AE_CHECKSUM_H
