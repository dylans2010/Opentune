#ifndef AE_CONVOLVER_H
#define AE_CONVOLVER_H

#ifdef __cplusplus
extern "C" {
#endif

/// Uniform partitioned overlap-save FFT convolver for a single channel.
///
/// The first partition is applied to the current block, so the convolver adds zero latency.
/// `ae_convolver_process` requires exactly `ae_convolver_block_size` frames per call.
typedef struct ae_convolver ae_convolver;

ae_convolver *ae_convolver_create(const double *impulse, int impulse_length, int block_size);
void ae_convolver_destroy(ae_convolver *convolver);
void ae_convolver_reset(ae_convolver *convolver);
int ae_convolver_block_size(const ae_convolver *convolver);
int ae_convolver_latency(const ae_convolver *convolver);
int ae_convolver_partition_count(const ae_convolver *convolver);
void ae_convolver_process(ae_convolver *convolver, const double *input, double *output, int frames);

#ifdef __cplusplus
} // extern "C"
#endif

#endif // AE_CONVOLVER_H
