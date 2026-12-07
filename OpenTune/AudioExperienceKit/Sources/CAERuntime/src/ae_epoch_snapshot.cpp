#include "ae_epoch_snapshot.h"

#include <atomic>
#include <cstdlib>
#include <cstring>
#include <new>

namespace {
constexpr int kSlotCount = 3;
}

struct ae_epoch_snapshot {
    size_t element_size = 0;
    size_t alignment = 64;
    unsigned char *storage = nullptr;
    std::atomic<int> published{-1};
    int writing = -1;
    std::atomic<uint64_t> generation{0};
};

namespace {
size_t roundUp(size_t value, size_t alignment) {
    if (alignment == 0) { return value; }
    return (value + alignment - 1) / alignment * alignment;
}
}

ae_epoch_snapshot *ae_epoch_create(size_t element_size, size_t alignment) {
    if (element_size == 0) { return nullptr; }
    if (alignment < alignof(void *) || (alignment & (alignment - 1)) != 0) { alignment = 64; }

    auto *snapshot = new (std::nothrow) ae_epoch_snapshot();
    if (snapshot == nullptr) { return nullptr; }

    const size_t total = roundUp(element_size, alignment) * kSlotCount;
    void *raw = nullptr;
    if (posix_memalign(&raw, alignment, total) != 0) {
        delete snapshot;
        return nullptr;
    }
    std::memset(raw, 0, total);
    snapshot->element_size = element_size;
    snapshot->alignment = alignment;
    snapshot->storage = static_cast<unsigned char *>(raw);
    return snapshot;
}

void ae_epoch_destroy(ae_epoch_snapshot *snapshot) {
    if (snapshot == nullptr) { return; }
    std::free(snapshot->storage);
    delete snapshot;
}

void *ae_epoch_begin_write(ae_epoch_snapshot *snapshot) {
    if (snapshot == nullptr) { return nullptr; }
    const int current = snapshot->published.load(std::memory_order_acquire);
    int slot = 0;
    for (int candidate = 0; candidate < kSlotCount; ++candidate) {
        if (candidate != current && candidate != snapshot->writing) {
            slot = candidate;
            break;
        }
    }
    snapshot->writing = slot;
    const size_t stride = roundUp(snapshot->element_size, snapshot->alignment);
    return snapshot->storage + stride * static_cast<size_t>(slot);
}

void ae_epoch_publish(ae_epoch_snapshot *snapshot) {
    if (snapshot == nullptr || snapshot->writing < 0) { return; }
    snapshot->published.store(snapshot->writing, std::memory_order_release);
    snapshot->generation.fetch_add(1, std::memory_order_release);
    snapshot->writing = -1;
}

const void *ae_epoch_acquire(ae_epoch_snapshot *snapshot) {
    if (snapshot == nullptr) { return nullptr; }
    const int slot = snapshot->published.load(std::memory_order_acquire);
    if (slot < 0) { return nullptr; }
    const size_t stride = roundUp(snapshot->element_size, snapshot->alignment);
    return snapshot->storage + stride * static_cast<size_t>(slot);
}

uint64_t ae_epoch_generation(const ae_epoch_snapshot *snapshot) {
    return snapshot == nullptr ? 0 : snapshot->generation.load(std::memory_order_acquire);
}

void ae_epoch_reclaim(ae_epoch_snapshot *snapshot) {
    // Slots are preallocated for the lifetime of the cell, so reclamation is a no-op. The function
    // exists so control threads have a documented place to advance their bookkeeping and so tests
    // can assert that reclamation never allocates or frees on the render path.
    (void)snapshot;
}
