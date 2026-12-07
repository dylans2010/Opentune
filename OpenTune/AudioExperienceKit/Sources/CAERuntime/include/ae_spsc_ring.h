#ifndef AE_SPSC_RING_H
#define AE_SPSC_RING_H

#include "ae_rt_types.h"

#ifdef __cplusplus
#include <atomic>
#include <cstddef>
#include <cstdint>
#include <vector>

namespace ae {

/// Cache-line padded single-producer / single-consumer ring.
///
/// Capacity is rounded up to a power of two; one slot is always reserved so `push` never has to
/// overwrite unread data. `push`/`pop` never allocate and never block.
template <typename T>
class SpscRing {
public:
    explicit SpscRing(uint32_t minimumCapacity)
        : capacity_(roundUp(minimumCapacity + 1)),
          mask_(capacity_ - 1),
          buffer_(capacity_),
          writer_(0),
          reader_(0) {}

    bool push(const T &value) {
        const uint32_t write = writer_.load(std::memory_order_relaxed);
        const uint32_t read = reader_.load(std::memory_order_acquire);
        const uint32_t next = (write + 1) & mask_;
        if (next == read) { return false; }
        buffer_[write] = value;
        writer_.store(next, std::memory_order_release);
        return true;
    }

    bool pop(T &out) {
        const uint32_t read = reader_.load(std::memory_order_relaxed);
        const uint32_t write = writer_.load(std::memory_order_acquire);
        if (read == write) { return false; }
        out = buffer_[read];
        reader_.store((read + 1) & mask_, std::memory_order_release);
        return true;
    }

    uint32_t available() const {
        const uint32_t write = writer_.load(std::memory_order_acquire);
        const uint32_t read = reader_.load(std::memory_order_acquire);
        return (write + capacity_ - read) & mask_;
    }

    uint32_t freeSpace() const {
        return capacity_ - 1 - available();
    }

    uint32_t capacity() const { return capacity_ - 1; }

    void reset() {
        reader_.store(0, std::memory_order_release);
        writer_.store(0, std::memory_order_release);
    }

private:
    static uint32_t roundUp(uint32_t requested) {
        uint32_t value = requested < 2 ? 2 : requested;
        value--;
        value |= value >> 1;
        value |= value >> 2;
        value |= value >> 4;
        value |= value >> 8;
        value |= value >> 16;
        return value + 1;
    }

    const uint32_t capacity_;
    const uint32_t mask_;
    std::vector<T> buffer_;
    alignas(AE_CACHE_LINE) std::atomic<uint32_t> writer_;
    alignas(AE_CACHE_LINE) std::atomic<uint32_t> reader_;
};

} // namespace ae
#endif // __cplusplus

#ifdef __cplusplus
extern "C" {
#endif

typedef struct ae_ring_f32 ae_ring_f32;

ae_ring_f32 *ae_ring_f32_create(uint32_t minimum_capacity);
void ae_ring_f32_destroy(ae_ring_f32 *ring);
/// Returns the number of samples written (may be less than `count` when full).
uint32_t ae_ring_f32_write(ae_ring_f32 *ring, const float *samples, uint32_t count);
/// Returns the number of samples read.
uint32_t ae_ring_f32_read(ae_ring_f32 *ring, float *samples, uint32_t count);
uint32_t ae_ring_f32_available(const ae_ring_f32 *ring);
uint32_t ae_ring_f32_capacity(const ae_ring_f32 *ring);

#ifdef __cplusplus
} // extern "C"
#endif

#endif // AE_SPSC_RING_H
