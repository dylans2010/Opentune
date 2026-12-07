#ifndef AE_EPOCH_SNAPSHOT_H
#define AE_EPOCH_SNAPSHOT_H

#include "ae_rt_types.h"

#ifdef __cplusplus
extern "C" {
#endif

/// A single-writer, lock-free, triple-buffered snapshot cell.
///
/// The control thread writes into a slot returned by `ae_epoch_begin_write`, then publishes it
/// atomically. The real-time thread calls `ae_epoch_acquire` and never blocks. Because there are
/// three slots and only one writer, the slot being read is never the slot being written.
typedef struct ae_epoch_snapshot ae_epoch_snapshot;

ae_epoch_snapshot *ae_epoch_create(size_t element_size, size_t alignment);
void ae_epoch_destroy(ae_epoch_snapshot *snapshot);
/// Returns a writable slot. Its contents are undefined; fully initialize before publishing.
void *ae_epoch_begin_write(ae_epoch_snapshot *snapshot);
/// Publishes the slot returned by the most recent `ae_epoch_begin_write`.
void ae_epoch_publish(ae_epoch_snapshot *snapshot);
/// Real-time safe read. Returns NULL until the first publish. Valid until the next acquire.
const void *ae_epoch_acquire(ae_epoch_snapshot *snapshot);
uint64_t ae_epoch_generation(const ae_epoch_snapshot *snapshot);
/// Reclaims slots that are older than the last two published generations.
void ae_epoch_reclaim(ae_epoch_snapshot *snapshot);

#ifdef __cplusplus
} // extern "C"
#endif

#endif // AE_EPOCH_SNAPSHOT_H
