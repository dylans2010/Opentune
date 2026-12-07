#include "ae_fec_rs.h"

#include <stdlib.h>
#include <string.h>

/* GF(2^8) with primitive polynomial x^8 + x^4 + x^3 + x^2 + 1 (0x11d), generator 2. */
static uint8_t g_exp[512];
static uint8_t g_log[256];
static int g_tables_ready = 0;

static void gf_build_tables(void) {
    if (g_tables_ready) { return; }
    uint16_t value = 1;
    for (int i = 0; i < 255; ++i) {
        g_exp[i] = (uint8_t)value;
        g_log[value] = (uint8_t)i;
        value <<= 1;
        if (value & 0x100u) { value ^= 0x11Du; }
    }
    for (int i = 255; i < 512; ++i) { g_exp[i] = g_exp[i - 255]; }
    g_log[0] = 0;
    g_tables_ready = 1;
}

uint8_t ae_fec_gf_mul(uint8_t a, uint8_t b) {
    gf_build_tables();
    if (a == 0 || b == 0) { return 0; }
    return g_exp[(int)g_log[a] + (int)g_log[b]];
}

uint8_t ae_fec_gf_inv(uint8_t a) {
    gf_build_tables();
    if (a == 0) { return 0; }
    return g_exp[255 - (int)g_log[a]];
}

static uint8_t gf_div(uint8_t a, uint8_t b) {
    if (a == 0) { return 0; }
    return ae_fec_gf_mul(a, ae_fec_gf_inv(b));
}

int ae_fec_configuration_is_valid(int data_count, int parity_count) {
    if (data_count < 1 || parity_count < 1) { return -1; }
    if (data_count + parity_count > AE_FEC_MAX_SHARDS) { return -1; }
    return 0;
}

/* Lagrange coefficient of data point `j` evaluated at `p` among points 1..data_count. */
static uint8_t gf_lagrange(int data_count, int j, uint8_t p) {
    uint8_t numerator = 1;
    uint8_t denominator = 1;
    const uint8_t xj = (uint8_t)(j + 1);
    for (int m = 0; m < data_count; ++m) {
        if (m == j) { continue; }
        const uint8_t xm = (uint8_t)(m + 1);
        numerator = ae_fec_gf_mul(numerator, (uint8_t)(p ^ xm));
        denominator = ae_fec_gf_mul(denominator, (uint8_t)(xj ^ xm));
    }
    return gf_div(numerator, denominator);
}

int ae_fec_encode(const uint8_t *const *data,
                  int data_count,
                  int parity_count,
                  size_t shard_size,
                  uint8_t *const *parity) {
    if (data == NULL || parity == NULL) { return -1; }
    if (ae_fec_configuration_is_valid(data_count, parity_count) != 0) { return -1; }
    for (int i = 0; i < data_count; ++i) {
        if (data[i] == NULL && shard_size > 0) { return -1; }
    }
    for (int i = 0; i < parity_count; ++i) {
        if (parity[i] == NULL && shard_size > 0) { return -1; }
    }
    gf_build_tables();

    for (int i = 0; i < parity_count; ++i) {
        const uint8_t p = (uint8_t)(data_count + 1 + i);
        memset(parity[i], 0, shard_size);
        for (int j = 0; j < data_count; ++j) {
            const uint8_t coefficient = gf_lagrange(data_count, j, p);
            if (coefficient == 0) { continue; }
            const uint8_t *source = data[j];
            uint8_t *destination = parity[i];
            for (size_t offset = 0; offset < shard_size; ++offset) {
                destination[offset] ^= ae_fec_gf_mul(coefficient, source[offset]);
            }
        }
    }
    return 0;
}

/* Inverts a k×k GF(256) matrix in place; returns 0 on success. */
static int gf_invert(uint8_t *matrix, int k) {
    uint8_t *inverse = (uint8_t *)calloc((size_t)k * (size_t)k, 1);
    if (inverse == NULL) { return -1; }
    for (int i = 0; i < k; ++i) { inverse[i * k + i] = 1; }

    for (int column = 0; column < k; ++column) {
        int pivot = -1;
        for (int row = column; row < k; ++row) {
            if (matrix[row * k + column] != 0) { pivot = row; break; }
        }
        if (pivot < 0) {
            free(inverse);
            return -1;
        }
        if (pivot != column) {
            for (int c = 0; c < k; ++c) {
                uint8_t temp = matrix[column * k + c];
                matrix[column * k + c] = matrix[pivot * k + c];
                matrix[pivot * k + c] = temp;
                temp = inverse[column * k + c];
                inverse[column * k + c] = inverse[pivot * k + c];
                inverse[pivot * k + c] = temp;
            }
        }
        const uint8_t diagonal = matrix[column * k + column];
        if (diagonal == 0) {
            free(inverse);
            return -1;
        }
        const uint8_t diagonal_inverse = ae_fec_gf_inv(diagonal);
        for (int c = 0; c < k; ++c) {
            matrix[column * k + c] = ae_fec_gf_mul(matrix[column * k + c], diagonal_inverse);
            inverse[column * k + c] = ae_fec_gf_mul(inverse[column * k + c], diagonal_inverse);
        }
        for (int row = 0; row < k; ++row) {
            if (row == column) { continue; }
            const uint8_t factor = matrix[row * k + column];
            if (factor == 0) { continue; }
            for (int c = 0; c < k; ++c) {
                matrix[row * k + c] ^= ae_fec_gf_mul(factor, matrix[column * k + c]);
                inverse[row * k + c] ^= ae_fec_gf_mul(factor, inverse[column * k + c]);
            }
        }
    }

    memcpy(matrix, inverse, (size_t)k * (size_t)k);
    free(inverse);
    return 0;
}

int ae_fec_recover(const uint8_t *const *shards,
                   const int *present,
                   int data_count,
                   int parity_count,
                   size_t shard_size,
                   uint8_t *const *recovered) {
    if (shards == NULL || present == NULL || recovered == NULL) { return -1; }
    if (ae_fec_configuration_is_valid(data_count, parity_count) != 0) { return -1; }
    gf_build_tables();

    const int total = data_count + parity_count;
    int *chosen = (int *)calloc((size_t)total, sizeof(int));
    if (chosen == NULL) { return -1; }
    int chosen_count = 0;
    for (int i = 0; i < total && chosen_count < data_count; ++i) {
        if (present[i] != 0) { chosen[chosen_count++] = i; }
    }
    if (chosen_count < data_count) {
        free(chosen);
        return -1;
    }

    uint8_t *matrix = (uint8_t *)calloc((size_t)data_count * (size_t)data_count, 1);
    if (matrix == NULL) {
        free(chosen);
        return -1;
    }

    for (int row = 0; row < data_count; ++row) {
        const int shard = chosen[row];
        if (shard < data_count) {
            matrix[row * data_count + shard] = 1;
        } else {
            const uint8_t p = (uint8_t)(shard + 1);
            for (int j = 0; j < data_count; ++j) {
                matrix[row * data_count + j] = gf_lagrange(data_count, j, p);
            }
        }
    }

    if (gf_invert(matrix, data_count) != 0) {
        free(matrix);
        free(chosen);
        return -1;
    }

    uint8_t *scratch = (uint8_t *)malloc(shard_size == 0 ? 1 : shard_size);
    if (scratch == NULL) {
        free(matrix);
        free(chosen);
        return -1;
    }

    for (int j = 0; j < data_count; ++j) {
        memset(scratch, 0, shard_size);
        for (int row = 0; row < data_count; ++row) {
            const uint8_t coefficient = matrix[j * data_count + row];
            if (coefficient == 0) { continue; }
            const uint8_t *source = shards[chosen[row]];
            for (size_t offset = 0; offset < shard_size; ++offset) {
                scratch[offset] ^= ae_fec_gf_mul(coefficient, source[offset]);
            }
        }
        if (recovered[j] != NULL) { memcpy(recovered[j], scratch, shard_size); }
    }

    free(scratch);
    free(matrix);
    free(chosen);
    return 0;
}
