#ifndef AE_FEC_RS_H
#define AE_FEC_RS_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define AE_FEC_MAX_SHARDS 255

int ae_fec_configuration_is_valid(int data_count, int parity_count);

int ae_fec_encode(const uint8_t *const *data,
                  int data_count,
                  int parity_count,
                  size_t shard_size,
                  uint8_t *const *parity);

int ae_fec_recover(const uint8_t *const *shards,
                   const int *present,
                   int data_count,
                   int parity_count,
                   size_t shard_size,
                   uint8_t *const *recovered);

uint8_t ae_fec_gf_mul(uint8_t a, uint8_t b);
uint8_t ae_fec_gf_inv(uint8_t a);

#ifdef __cplusplus
}
#endif

#endif
