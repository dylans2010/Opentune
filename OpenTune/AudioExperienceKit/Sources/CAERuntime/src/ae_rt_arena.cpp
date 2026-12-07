#include "ae_rt_arena.h"

#include <cstdlib>
#include <cstring>
#include <new>

struct ae_rt_arena {
    unsigned char *base = nullptr;
    size_t capacity = 0;
    size_t used = 0;
    size_t high_water = 0;
    uint64_t allocations = 0;
    uint64_t exhaustions = 0;
};

ae_rt_arena *ae_rt_arena_create(size_t bytes) {
    if (bytes == 0) { return nullptr; }
    auto *arena = new (std::nothrow) ae_rt_arena();
    if (arena == nullptr) { return nullptr; }
    const size_t rounded = (bytes + 63) / 64 * 64;
    void *raw = nullptr;
    if (posix_memalign(&raw, 64, rounded) != 0) {
        delete arena;
        return nullptr;
    }
    std::memset(raw, 0, rounded);
    arena->base = static_cast<unsigned char *>(raw);
    arena->capacity = rounded;
    return arena;
}

void ae_rt_arena_destroy(ae_rt_arena *arena) {
    if (arena == nullptr) { return; }
    std::free(arena->base);
    delete arena;
}

void ae_rt_arena_reset(ae_rt_arena *arena) {
    if (arena == nullptr) { return; }
    arena->used = 0;
}

void *ae_rt_arena_alloc(ae_rt_arena *arena, size_t bytes, size_t alignment) {
    if (arena == nullptr || bytes == 0) { return nullptr; }
    if (alignment < alignof(void *)) { alignment = alignof(void *); }
    if ((alignment & (alignment - 1)) != 0) { return nullptr; }

    const size_t aligned = (arena->used + alignment - 1) & ~(alignment - 1);
    if (aligned > arena->capacity || bytes > arena->capacity - aligned) {
        ++arena->exhaustions;
        return nullptr;
    }
    void *pointer = arena->base + aligned;
    arena->used = aligned + bytes;
    if (arena->used > arena->high_water) { arena->high_water = arena->used; }
    ++arena->allocations;
    return pointer;
}

size_t ae_rt_arena_used(const ae_rt_arena *arena) { return arena == nullptr ? 0 : arena->used; }
size_t ae_rt_arena_capacity(const ae_rt_arena *arena) { return arena == nullptr ? 0 : arena->capacity; }
uint64_t ae_rt_arena_high_water(const ae_rt_arena *arena) { return arena == nullptr ? 0 : arena->high_water; }
uint64_t ae_rt_arena_allocations(const ae_rt_arena *arena) { return arena == nullptr ? 0 : arena->allocations; }
uint64_t ae_rt_arena_exhaustions(const ae_rt_arena *arena) { return arena == nullptr ? 0 : arena->exhaustions; }
