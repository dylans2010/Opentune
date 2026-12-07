#ifndef AE_RT_ARENA_H
#define AE_RT_ARENA_H

#include "ae_rt_types.h"

#ifdef __cplusplus
extern "C" {
#endif

/// A preallocated, aligned bump arena. All real-time scratch memory is carved from an arena that
/// was allocated on the control thread before rendering started.
typedef struct ae_rt_arena ae_rt_arena;

ae_rt_arena *ae_rt_arena_create(size_t bytes);
void ae_rt_arena_destroy(ae_rt_arena *arena);
/// Resets the bump pointer to zero. Called once per render quantum at most.
void ae_rt_arena_reset(ae_rt_arena *arena);
/// Allocates `bytes` at `alignment` (power of two). Returns NULL when exhausted; never mallocs.
void *ae_rt_arena_alloc(ae_rt_arena *arena, size_t bytes, size_t alignment);
size_t ae_rt_arena_used(const ae_rt_arena *arena);
size_t ae_rt_arena_capacity(const ae_rt_arena *arena);
uint64_t ae_rt_arena_high_water(const ae_rt_arena *arena);
uint64_t ae_rt_arena_allocations(const ae_rt_arena *arena);
uint64_t ae_rt_arena_exhaustions(const ae_rt_arena *arena);

#ifdef __cplusplus
} // extern "C"
#endif

#endif // AE_RT_ARENA_H
