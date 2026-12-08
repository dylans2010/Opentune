#ifndef AE_EPOCH_SNAPSHOT_H
#define AE_EPOCH_SNAPSHOT_H

#include "ae_rt_types.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef struct ae_epoch_snapshot ae_epoch_snapshot;

ae_epoch_snapshot *ae_epoch_create(size_t element_size, size_t alignment);
void ae_epoch_destroy(ae_epoch_snapshot *snapshot);
void *ae_epoch_begin_write(ae_epoch_snapshot *snapshot);
void ae_epoch_publish(ae_epoch_snapshot *snapshot);
const void *ae_epoch_acquire(ae_epoch_snapshot *snapshot);
uint64_t ae_epoch_generation(const ae_epoch_snapshot *snapshot);
void ae_epoch_reclaim(ae_epoch_snapshot *snapshot);

#ifdef __cplusplus
}
#endif

#endif
