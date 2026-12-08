#ifndef AE_CHECKSUM_H
#define AE_CHECKSUM_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

uint32_t ae_crc32c(const void *data, size_t length);

typedef struct {
    uint32_t state;
} ae_crc32c_ctx;

void ae_crc32c_init(ae_crc32c_ctx *ctx);
void ae_crc32c_update(ae_crc32c_ctx *ctx, const void *data, size_t length);
uint32_t ae_crc32c_final(const ae_crc32c_ctx *ctx);

uint16_t ae_crc16(const void *data, size_t length);

uint8_t ae_crc8(const void *data, size_t length);

uint64_t ae_xxh64(const void *data, size_t length, uint64_t seed);

#ifdef __cplusplus
}
#endif

#endif
