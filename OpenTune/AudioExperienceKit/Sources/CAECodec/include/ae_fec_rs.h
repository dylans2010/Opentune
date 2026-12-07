#ifndef AE_FEC_RS_H
#define AE_FEC_RS_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/*
 * Systematic Reed-Solomon erasure code over GF(2^8), primitive polynomial 0x11d.
 *
 * Shards are evaluated on the polynomial that interpolates the data shards at points
 * x = 1..data_count (the "data points"); parity shard i is the evaluation at x = data_count + 1 + i.
 * Any `data_count` of the `data_count + parity_count` shards reconstruct the original data.
 * All shards are `shard_size` bytes.
 */

#define AE_FEC_MAX_SHARDS 255

/* Returns 0 on success, -1 on invalid configuration. */
int ae_fec_configuration_is_valid(int data_count, int parity_count);

/* Encodes `parity_count` parity shards from `data_count` data shards. */
int ae_fec_encode(const uint8_t *const *data,
                  int data_count,
                  int parity_count,
                  size_t shard_size,
                  uint8_t *const *parity);

/*
 * Reconstructs all data shards from any `data_count` present shards.
 *
 * `shards` holds data shards at indices [0, data_count) and parity shards at
 * [data_count, data_count + parity_count). `present[i]` is non-zero when shard i is intact.
 * `recovered` receives the reconstructed data shards; it may alias the input shard pointers.
 * Returns 0 on success, -1 when fewer than `data_count` shards are present or inputs are invalid.
 */
int ae_fec_recover(const uint8_t *const *shards,
                   const int *present,
                   int data_count,
                   int parity_count,
                   size_t shard_size,
                   uint8_t *const *recovered);

/* Exposed for tests and container verification. */
uint8_t ae_fec_gf_mul(uint8_t a, uint8_t b);
uint8_t ae_fec_gf_inv(uint8_t a);

#ifdef __cplusplus
} /* extern "C" */
#endif

#endif /* AE_FEC_RS_H */
