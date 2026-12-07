#include "ae_spsc_ring.h"

#include <cstring>

struct ae_ring_f32 {
    explicit ae_ring_f32(uint32_t capacity) : ring(capacity) {}
    ae::SpscRing<float> ring;
};

ae_ring_f32 *ae_ring_f32_create(uint32_t minimum_capacity) {
    if (minimum_capacity < 2) { return nullptr; }
    return new (std::nothrow) ae_ring_f32(minimum_capacity);
}

void ae_ring_f32_destroy(ae_ring_f32 *ring) { delete ring; }

uint32_t ae_ring_f32_write(ae_ring_f32 *ring, const float *samples, uint32_t count) {
    if (ring == nullptr || (samples == nullptr && count > 0)) { return 0; }
    uint32_t written = 0;
    while (written < count && ring->ring.push(samples[written])) { ++written; }
    return written;
}

uint32_t ae_ring_f32_read(ae_ring_f32 *ring, float *samples, uint32_t count) {
    if (ring == nullptr || (samples == nullptr && count > 0)) { return 0; }
    uint32_t read = 0;
    float value = 0;
    while (read < count && ring->ring.pop(value)) {
        samples[read++] = value;
    }
    return read;
}

uint32_t ae_ring_f32_available(const ae_ring_f32 *ring) {
    return ring == nullptr ? 0 : ring->ring.available();
}

uint32_t ae_ring_f32_capacity(const ae_ring_f32 *ring) {
    return ring == nullptr ? 0 : ring->ring.capacity();
}
