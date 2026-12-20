#include "CAESing.h"

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstdlib>
#include <cstring>
#include <new>

struct caes_ring {
    uint32_t capacity;
    uint32_t channels;
    float *storage;
    std::atomic<uint64_t> writeIndex;
    std::atomic<uint64_t> readIndex;

    caes_ring(uint32_t cap, uint32_t ch)
        : capacity(cap), channels(ch), storage(nullptr), writeIndex(0), readIndex(0) {
        storage = static_cast<float *>(std::calloc(static_cast<size_t>(capacity) * channels, sizeof(float)));
    }

    ~caes_ring() {
        std::free(storage);
    }
};

static inline uint64_t ring_available(const caes_ring *ring) {
    uint64_t w = ring->writeIndex.load(std::memory_order_acquire);
    uint64_t r = ring->readIndex.load(std::memory_order_acquire);
    return w >= r ? w - r : 0;
}

extern "C" caes_ring *caes_ring_create(uint32_t capacity_frames, uint32_t channels) {
    if (capacity_frames == 0 || channels == 0) { return nullptr; }
    caes_ring *ring = new (std::nothrow) caes_ring(capacity_frames, channels);
    if (!ring) { return nullptr; }
    if (!ring->storage) {
        delete ring;
        return nullptr;
    }
    return ring;
}

extern "C" void caes_ring_destroy(caes_ring *ring) {
    delete ring;
}

extern "C" void caes_ring_reset(caes_ring *ring) {
    if (!ring) { return; }
    ring->readIndex.store(0, std::memory_order_release);
    ring->writeIndex.store(0, std::memory_order_release);
}

extern "C" uint32_t caes_ring_write_planar2(caes_ring *ring, const float *ch0, const float *ch1, uint32_t frames) {
    if (!ring || ring->channels != 2 || frames == 0) { return 0; }
    uint64_t w = ring->writeIndex.load(std::memory_order_relaxed);
    uint64_t r = ring->readIndex.load(std::memory_order_acquire);
    uint64_t used = w >= r ? w - r : 0;
    uint64_t space = used >= ring->capacity ? 0 : ring->capacity - used;
    uint32_t n = static_cast<uint32_t>(std::min<uint64_t>(frames, space));
    if (n == 0) { return 0; }
    uint32_t pos = static_cast<uint32_t>(w % ring->capacity);
    uint32_t first = std::min(n, ring->capacity - pos);
    for (uint32_t i = 0; i < first; ++i) {
        float *dst = ring->storage + static_cast<size_t>(pos + i) * 2;
        dst[0] = ch0[i];
        dst[1] = ch1[i];
    }
    uint32_t second = n - first;
    for (uint32_t i = 0; i < second; ++i) {
        float *dst = ring->storage + static_cast<size_t>(i) * 2;
        dst[0] = ch0[first + i];
        dst[1] = ch1[first + i];
    }
    ring->writeIndex.store(w + n, std::memory_order_release);
    return n;
}

extern "C" uint32_t caes_ring_write_planar4(caes_ring *ring, const float *ch0, const float *ch1, const float *ch2, const float *ch3, uint32_t frames) {
    if (!ring || ring->channels != 4 || frames == 0) { return 0; }
    uint64_t w = ring->writeIndex.load(std::memory_order_relaxed);
    uint64_t r = ring->readIndex.load(std::memory_order_acquire);
    uint64_t used = w >= r ? w - r : 0;
    uint64_t space = used >= ring->capacity ? 0 : ring->capacity - used;
    uint32_t n = static_cast<uint32_t>(std::min<uint64_t>(frames, space));
    if (n == 0) { return 0; }
    uint32_t pos = static_cast<uint32_t>(w % ring->capacity);
    uint32_t first = std::min(n, ring->capacity - pos);
    for (uint32_t i = 0; i < first; ++i) {
        float *dst = ring->storage + static_cast<size_t>(pos + i) * 4;
        dst[0] = ch0[i];
        dst[1] = ch1[i];
        dst[2] = ch2[i];
        dst[3] = ch3[i];
    }
    uint32_t second = n - first;
    for (uint32_t i = 0; i < second; ++i) {
        float *dst = ring->storage + static_cast<size_t>(i) * 4;
        dst[0] = ch0[first + i];
        dst[1] = ch1[first + i];
        dst[2] = ch2[first + i];
        dst[3] = ch3[first + i];
    }
    ring->writeIndex.store(w + n, std::memory_order_release);
    return n;
}

extern "C" uint64_t caes_ring_write_count(const caes_ring *ring) {
    return ring ? ring->writeIndex.load(std::memory_order_acquire) : 0;
}

extern "C" uint64_t caes_ring_read_count(const caes_ring *ring) {
    return ring ? ring->readIndex.load(std::memory_order_acquire) : 0;
}

extern "C" uint32_t caes_ring_available(const caes_ring *ring) {
    return ring ? static_cast<uint32_t>(ring_available(ring)) : 0;
}

extern "C" uint32_t caes_ring_discard(caes_ring *ring, uint32_t frames) {
    if (!ring || frames == 0) { return 0; }
    uint64_t r = ring->readIndex.load(std::memory_order_relaxed);
    uint64_t w = ring->writeIndex.load(std::memory_order_acquire);
    uint64_t avail = w >= r ? w - r : 0;
    uint32_t n = static_cast<uint32_t>(std::min<uint64_t>(frames, avail));
    if (n == 0) { return 0; }
    ring->readIndex.store(r + n, std::memory_order_release);
    return n;
}

struct caes_render {
    caes_ring *original;
    caes_ring *processed;
    uint32_t sampleRate;
    std::atomic<float> targetGain;
    std::atomic<float> crossfadeMs;

    double currentGain;
    double bypassBlend;
    bool processedActive;
    uint32_t crossfadeRemaining;
    uint32_t crossfadeTotal;
    uint32_t fallbackRemaining;
    uint32_t fallbackTotal;
    float lastOutL;
    float lastOutR;
    uint64_t renderedFrames;
    uint64_t processedConsumed;
    std::atomic<uint32_t> underruns;

    caes_render(caes_ring *orig, caes_ring *proc, uint32_t rate)
        : original(orig), processed(proc), sampleRate(rate), targetGain(1.0f), crossfadeMs(60.0f),
          currentGain(1.0), bypassBlend(0.0), processedActive(false), crossfadeRemaining(0),
          crossfadeTotal(1), fallbackRemaining(0), fallbackTotal(1), lastOutL(0), lastOutR(0),
          renderedFrames(0), processedConsumed(0), underruns(0) {}

    inline float readOriginal(uint32_t index, int channel) const {
        uint64_t r = original->readIndex.load(std::memory_order_relaxed);
        uint32_t pos = static_cast<uint32_t>((r + index) % original->capacity);
        return original->storage[static_cast<size_t>(pos) * 2 + channel];
    }

    inline void readProcessed(uint32_t index, float &vL, float &vR, float &iL, float &iR) const {
        uint64_t r = processed->readIndex.load(std::memory_order_relaxed);
        uint32_t pos = static_cast<uint32_t>((r + index) % processed->capacity);
        const float *frame = processed->storage + static_cast<size_t>(pos) * 4;
        vL = frame[0];
        vR = frame[1];
        iL = frame[2];
        iR = frame[3];
    }

    inline void consumeOriginal(uint32_t frames) {
        if (frames == 0) { return; }
        uint64_t r = original->readIndex.load(std::memory_order_relaxed);
        original->readIndex.store(r + frames, std::memory_order_release);
        renderedFrames += frames;
    }

    inline void consumeProcessed(uint32_t frames) {
        if (frames == 0) { return; }
        uint64_t r = processed->readIndex.load(std::memory_order_relaxed);
        processed->readIndex.store(r + frames, std::memory_order_release);
        processedConsumed += frames;
    }
};

extern "C" caes_render *caes_render_create(caes_ring *original, caes_ring *processed, uint32_t sample_rate) {
    if (!original || !processed || sample_rate == 0) { return nullptr; }
    return new (std::nothrow) caes_render(original, processed, sample_rate);
}

extern "C" void caes_render_destroy(caes_render *render) {
    delete render;
}

extern "C" void caes_render_reset(caes_render *render) {
    if (!render) { return; }
    render->processedActive = false;
    render->crossfadeRemaining = 0;
    render->crossfadeTotal = 1;
    render->fallbackRemaining = 0;
    render->fallbackTotal = 1;
    render->lastOutL = 0;
    render->lastOutR = 0;
    render->renderedFrames = 0;
    render->processedConsumed = 0;
    render->currentGain = render->targetGain.load(std::memory_order_relaxed);
    render->bypassBlend = render->currentGain >= 0.999f ? 1.0 : 0.0;
    render->underruns.store(0, std::memory_order_relaxed);
}

extern "C" void caes_render_set_gain(caes_render *render, float target_gain) {
    if (!render) { return; }
    render->targetGain.store(std::min(1.0f, std::max(0.0f, target_gain)), std::memory_order_relaxed);
}

extern "C" void caes_render_set_crossfade_ms(caes_render *render, float milliseconds) {
    if (!render) { return; }
    render->crossfadeMs.store(std::min(500.0f, std::max(0.0f, milliseconds)), std::memory_order_relaxed);
}

static inline float clamp1(float v) {
    return v > 1.0f ? 1.0f : (v < -1.0f ? -1.0f : v);
}

extern "C" void caes_render_process(caes_render *render, float *outL, float *outR, uint32_t frames) {
    if (!render || !outL || !outR || frames == 0) { return; }
    const uint32_t sr = render->sampleRate;
    const double gainCoef = 1.0 - std::exp(-1.0 / (0.008 * static_cast<double>(sr)));
    const double bypassCoef = 1.0 - std::exp(-1.0 / (0.015 * static_cast<double>(sr)));
    const double targetGain = static_cast<double>(render->targetGain.load(std::memory_order_relaxed));
    const bool wantBypass = targetGain >= 0.999;

    uint32_t processedIndex = 0;
    while (processedIndex < frames) {
        uint64_t origAvail64 = ring_available(render->original);
        uint32_t origAvail = static_cast<uint32_t>(std::min<uint64_t>(origAvail64, frames - processedIndex));

        if (!render->processedActive) {
            uint64_t procWrite = render->processed->writeIndex.load(std::memory_order_acquire);
            const uint64_t leadFrames = 1024;
            if (processedIndex == 0 && procWrite >= render->renderedFrames + leadFrames) {
                uint64_t procRead = render->processed->readIndex.load(std::memory_order_acquire);
                uint64_t stale = render->renderedFrames > procRead ? render->renderedFrames - procRead : 0;
                while (stale > 0) {
                    uint32_t chunk = static_cast<uint32_t>(std::min<uint64_t>(stale, 65536));
                    caes_ring_discard(render->processed, chunk);
                    stale -= chunk;
                }
                render->processedConsumed = render->renderedFrames;
                render->processedActive = true;
                float ms = render->crossfadeMs.load(std::memory_order_relaxed);
                render->crossfadeTotal = std::max<uint32_t>(1, static_cast<uint32_t>(ms * 0.001 * sr));
                render->crossfadeRemaining = render->crossfadeTotal;
            }
        }

        if (!render->processedActive || processedIndex != 0) {
            // Bypass path (initial activation, fallback, or mid-block after a processed underrun).
            for (uint32_t i = 0; i < origAvail; ++i) {
                float oL = render->readOriginal(i, 0);
                float oR = render->readOriginal(i, 1);
                float outl = oL;
                float outr = oR;
                if (render->fallbackRemaining > 0) {
                    float fade = static_cast<float>(render->fallbackRemaining) / static_cast<float>(render->fallbackTotal);
                    outl = oL + (render->lastOutL - oL) * fade;
                    outr = oR + (render->lastOutR - oR) * fade;
                    render->fallbackRemaining -= 1;
                }
                outL[processedIndex + i] = clamp1(outl);
                outR[processedIndex + i] = clamp1(outr);
                render->lastOutL = outL[processedIndex + i];
                render->lastOutR = outR[processedIndex + i];
                render->currentGain += (targetGain - render->currentGain) * gainCoef;
                render->bypassBlend += ((wantBypass ? 1.0 : 0.0) - render->bypassBlend) * bypassCoef;
            }
            render->consumeOriginal(origAvail);
            processedIndex += origAvail;
            if (origAvail < frames - processedIndex + origAvail) {
                // Ring underrun: fill the rest of the callback with silence.
                for (; processedIndex < frames; ++processedIndex) {
                    outL[processedIndex] = 0;
                    outR[processedIndex] = 0;
                }
                render->underruns.fetch_add(1, std::memory_order_relaxed);
                return;
            }
            continue;
        }

        // Processed active: mix aligned original and processed frames.
        uint64_t procAvail64 = ring_available(render->processed);
        uint32_t procAvail = static_cast<uint32_t>(std::min<uint64_t>(procAvail64, frames));
        uint32_t available = std::min(procAvail, static_cast<uint32_t>(ring_available(render->original)));
        if (available == 0) {
            render->processedActive = false;
            render->underruns.fetch_add(1, std::memory_order_relaxed);
            render->fallbackTotal = std::max<uint32_t>(1, static_cast<uint32_t>(0.002 * sr));
            render->fallbackRemaining = render->fallbackTotal;
            continue;
        }
        uint32_t remainingInBlock = frames;
        for (uint32_t i = 0; i < available; ++i) {
            float oL = render->readOriginal(i, 0);
            float oR = render->readOriginal(i, 1);
            float vL, vR, iL, iR;
            render->readProcessed(i, vL, vR, iL, iR);
            render->currentGain += (targetGain - render->currentGain) * gainCoef;
            render->bypassBlend += ((wantBypass ? 1.0 : 0.0) - render->bypassBlend) * bypassCoef;
            float pL = clamp1(static_cast<float>(iL + vL * render->currentGain));
            float pR = clamp1(static_cast<float>(iR + vR * render->currentGain));
            float blend = static_cast<float>(render->bypassBlend);
            float mixedL = pL * (1.0f - blend) + oL * blend;
            float mixedR = pR * (1.0f - blend) + oR * blend;
            if (render->crossfadeRemaining > 0) {
                float t = 1.0f - static_cast<float>(render->crossfadeRemaining) / static_cast<float>(render->crossfadeTotal);
                mixedL = oL * (1.0f - t) + mixedL * t;
                mixedR = oR * (1.0f - t) + mixedR * t;
                render->crossfadeRemaining -= 1;
            }
            outL[processedIndex + i] = clamp1(mixedL);
            outR[processedIndex + i] = clamp1(mixedR);
            render->lastOutL = outL[processedIndex + i];
            render->lastOutR = outR[processedIndex + i];
        }
        render->consumeOriginal(available);
        render->consumeProcessed(available);
        processedIndex += available;
        remainingInBlock -= available;
        if (remainingInBlock > 0) {
            // Processed underrun inside this callback: fall back to original for the rest.
            render->processedActive = false;
            render->underruns.fetch_add(1, std::memory_order_relaxed);
            render->fallbackTotal = std::max<uint32_t>(1, static_cast<uint32_t>(0.002 * sr));
            render->fallbackRemaining = render->fallbackTotal;
        }
    }
}

extern "C" uint64_t caes_render_rendered_frames(const caes_render *render) {
    return render ? render->renderedFrames : 0;
}

extern "C" uint64_t caes_render_processed_frames(const caes_render *render) {
    return render ? render->processedConsumed : 0;
}

extern "C" uint32_t caes_render_underruns(const caes_render *render) {
    return render ? render->underruns.load(std::memory_order_relaxed) : 0;
}

extern "C" void caes_render_reset_underruns(caes_render *render) {
    if (render) { render->underruns.store(0, std::memory_order_relaxed); }
}

extern "C" bool caes_render_is_processed_active(const caes_render *render) {
    return render ? render->processedActive : false;
}
