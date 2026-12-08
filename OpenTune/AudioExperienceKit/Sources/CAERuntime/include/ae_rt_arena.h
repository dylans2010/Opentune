#ifndef AE_RT_ARENA_H
#define AE_RT_ARENA_H

#include "ae_rt_types.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef struct ae_rt_arena ae_rt_arena;

ae_rt_arena *ae_rt_arena_create(size_t bytes);
void ae_rt_arena_destroy(ae_rt_arena *arena);
void ae_rt_arena_reset(ae_rt_arena *arena);
void *ae_rt_arena_alloc(ae_rt_arena *arena, size_t bytes, size_t alignment);
size_t ae_rt_arena_used(const ae_rt_arena *arena);
size_t ae_rt_arena_capacity(const ae_rt_arena *arena);
uint64_t ae_rt_arena_high_water(const ae_rt_arena *arena);
uint64_t ae_rt_arena_allocations(const ae_rt_arena *arena);
uint64_t ae_rt_arena_exhaustions(const ae_rt_arena *arena);

#ifdef __cplusplus
}
#endif

#endif
