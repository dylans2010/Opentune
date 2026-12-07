#include "ae_aelc_internal.h"

#include <stdlib.h>
#include <string.h>

typedef struct {
    int mode;
    int order;
    int entropy;
    int partitionExp;
    int shift;
    int sampleBits;
    int16_t coefficients[32];
    uint8_t *payload;
    size_t payloadBytes;
} ae_subframe_choice;

static int ae_profile_lpc_orders(int profile, int *orders, int *count) {
    switch (profile) {
    case AE_AELC_PROFILE_FAST:
        orders[0] = 2; orders[1] = 8;
        *count = 2;
        return 0;
    case AE_AELC_PROFILE_BALANCED:
        orders[0] = 2; orders[1] = 8; orders[2] = 16;
        *count = 3;
        return 0;
    case AE_AELC_PROFILE_ARCHIVAL:
        orders[0] = 2; orders[1] = 4; orders[2] = 8; orders[3] = 16; orders[4] = 24; orders[5] = 32;
        *count = 6;
        return 0;
    default:
        return -1;
    }
}

static int ae_transient_block_size(const int64_t *samples, int maximum) {
    if (maximum <= 1024) { return maximum; }
    const int window = maximum > 4096 ? 4096 : maximum;
    const int bucket = 256;
    const int buckets = window / bucket;
    if (buckets < 2) { return window; }

    int64_t energy[16];
    int usable = 0;
    for (int b = 0; b < buckets && b < 16; ++b) {
        int64_t sum = 0;
        const int start = b * bucket;
        for (int i = start + 1; i < start + bucket; ++i) {
            const int64_t difference = samples[i] - samples[i - 1];
            sum += difference < 0 ? -difference : difference;
        }
        energy[b] = sum;
        usable++;
    }
    int64_t maximumEnergy = 0;
    int64_t total = 0;
    for (int b = 0; b < usable; ++b) {
        total += energy[b];
        if (energy[b] > maximumEnergy) { maximumEnergy = energy[b]; }
    }
    const int64_t average = usable > 0 ? total / usable : 0;
    if (average <= 0) { return window; }
    if (maximumEnergy > average * 6) { return 1024; }
    if (maximumEnergy > average * 3) { return 2048; }
    return window;
}

static size_t ae_encode_residuals_best(const int64_t *residuals,
                                       int count,
                                       int profile,
                                       uint8_t *trial,
                                       size_t trialCapacity,
                                       uint8_t *destination,
                                       size_t destinationCapacity,
                                       int *entropyOut,
                                       int *partitionExpOut) {
    static const int fastExponents[] = {2, 4, 6};
    static const int fullExponents[] = {0, 2, 4, 6};
    const int *exponents = profile == AE_AELC_PROFILE_FAST ? fastExponents : fullExponents;
    const int exponentCount = profile == AE_AELC_PROFILE_FAST ? 3 : 4;

    size_t bestSize = 0;
    int bestEntropy = AE_ENTROPY_RICE;
    int bestExp = 4;

    for (int i = 0; i < exponentCount; ++i) {
        const int exp = exponents[i];
        size_t written = 0;
        if (ae_aelc_rice_encode(residuals, count, exp, trial, trialCapacity, &written) != 0) { continue; }
        if (bestSize == 0 || (written < bestSize && written <= destinationCapacity)) {
            bestSize = written;
            bestEntropy = AE_ENTROPY_RICE;
            bestExp = exp;
            memcpy(destination, trial, written);
        }
    }

    if (profile == AE_AELC_PROFILE_ARCHIVAL && count >= 1024) {
        const size_t written = ae_aelc_rans_encode(residuals, count, trial, trialCapacity);
        if (written > 0 && written <= destinationCapacity && (bestSize == 0 || written < bestSize)) {
            bestSize = written;
            bestEntropy = AE_ENTROPY_RANS;
            bestExp = 0;
            memcpy(destination, trial, written);
        }
    }

    if (bestSize == 0) { return 0; }
    *entropyOut = bestEntropy;
    *partitionExpOut = bestExp;
    return bestSize;
}

/* Compares one candidate against the current best and keeps the smaller payload. */
static void ae_consider_case(ae_subframe_choice *best,
                             int mode,
                             int order,
                             const int16_t *coefficients,
                             const int64_t *residuals,
                             int count,
                             int sampleBits,
                             int entropy,
                             int partitionExp,
                             int profile,
                             uint8_t *trial,
                             size_t trialCapacity,
                             uint8_t *payload,
                             size_t payloadCapacity,
                             uint8_t *bestPayload,
                             size_t bestCapacity) {
    const size_t coefficientBytes = mode >= AE_MODE_LPC ? (size_t)order * 2 : 0;
    if (coefficientBytes + 16 > payloadCapacity || coefficientBytes + 16 > bestCapacity) { return; }

    size_t payloadBytes = 0;
    if (mode == AE_MODE_VERBATIM) {
        payloadBytes = ((size_t)count * (size_t)sampleBits + 7) / 8;
        if (payloadBytes > payloadCapacity) { return; }
        memset(payload, 0, payloadBytes);
        ae_bit_writer writer;
        ae_bw_init(&writer, payload, payloadBytes);
        const uint64_t mask = sampleBits >= 64 ? ~0ULL : ((1ULL << sampleBits) - 1ULL);
        for (int i = 0; i < count; ++i) {
            if (ae_bw_write_bits(&writer, (uint64_t)residuals[i] & mask, (unsigned)sampleBits) != 0) { return; }
        }
        ae_bw_align(&writer);
        payloadBytes = ae_bw_bytes(&writer);
    } else {
        int chosenEntropy = entropy;
        int chosenExp = partitionExp;
        const size_t bodyBytes = ae_encode_residuals_best(
            residuals, count, profile, trial, trialCapacity,
            payload, payloadCapacity - coefficientBytes,
            &chosenEntropy, &chosenExp);
        if (bodyBytes == 0) { return; }
        payloadBytes = bodyBytes;
        if (mode >= AE_MODE_LPC) {
            if (coefficientBytes + bodyBytes > payloadCapacity) { return; }
            memmove(payload + coefficientBytes, payload, bodyBytes);
            for (int i = 0; i < order; ++i) {
                ae_aelc_put_u16(payload + (size_t)i * 2, (uint16_t)coefficients[i]);
            }
            payloadBytes += coefficientBytes;
            if (payloadBytes > payloadCapacity) { return; }
        }
        entropy = chosenEntropy;
        partitionExp = chosenExp;
    }

    if (best->payloadBytes != 0 && payloadBytes >= best->payloadBytes) { return; }
    best->mode = mode;
    best->order = order;
    best->entropy = entropy;
    best->partitionExp = partitionExp;
    best->sampleBits = sampleBits;
    best->payloadBytes = payloadBytes;
    if (mode >= AE_MODE_LPC) {
        for (int i = 0; i < order; ++i) { best->coefficients[i] = coefficients[i]; }
    }
    memcpy(bestPayload, payload, payloadBytes);
}

static int ae_encode_channel(ae_subframe_choice *choice,
                             const int64_t *transformed,
                             int count,
                             int bitDepth,
                             int extraBits,
                             int profile,
                             int64_t *shifted,
                             int64_t *residuals,
                             int64_t *secondary,
                             uint8_t *scratch,
                             size_t scratchCapacity,
                             uint8_t *trial,
                             uint8_t *payload,
                             uint8_t *bestPayload,
                             size_t payloadCapacity) {
    uint64_t combined = 0;
    for (int i = 0; i < count; ++i) { combined |= (uint64_t)transformed[i]; }

    int shift = 0;
    if (combined != 0) {
        const uint64_t lowest = combined & (~combined + 1ULL);
        shift = 63 - ae_aelc_clz64(lowest);
        if (shift > 31) { shift = 31; }
    }

    int sampleBits = bitDepth + extraBits - shift;
    if (sampleBits <= 0) {
        shift = 0;
        sampleBits = bitDepth + extraBits;
    }
    if (sampleBits > 62) { return -1; }

    for (int i = 0; i < count; ++i) { shifted[i] = transformed[i] >> shift; }

    memset(choice, 0, sizeof(*choice));
    choice->payload = bestPayload;
    choice->shift = shift;
    choice->sampleBits = sampleBits;

    ae_consider_case(choice, AE_MODE_VERBATIM, 0, NULL, shifted, count, sampleBits,
                     AE_ENTROPY_RICE, 0, profile, trial, scratchCapacity,
                     payload, payloadCapacity, bestPayload, payloadCapacity);

    for (int order = 1; order <= 4; ++order) {
        if (count <= order + 1) { continue; }
        ae_aelc_fixed_residuals(shifted, count, order, residuals);
        ae_consider_case(choice, AE_MODE_FIXED, order, NULL, residuals, count, sampleBits,
                         AE_ENTROPY_RICE, 4, profile, trial, scratchCapacity,
                         payload, payloadCapacity, bestPayload, payloadCapacity);
    }

    int orders[8];
    int orderCount = 0;
    if (ae_profile_lpc_orders(profile, orders, &orderCount) != 0) { return -1; }

    int nlmsOrder = 0;
    int16_t nlmsCoefficients[32];
    memset(nlmsCoefficients, 0, sizeof(nlmsCoefficients));

    for (int i = 0; i < orderCount; ++i) {
        const int order = orders[i];
        if (count <= order + 8) { continue; }
        int16_t coefficients[32];
        if (!ae_aelc_lpc_coefficients(shifted, count, order, coefficients)) { continue; }
        ae_aelc_lpc_residuals(shifted, count, coefficients, order, residuals);
        const size_t before = choice->payloadBytes;
        ae_consider_case(choice, AE_MODE_LPC, order, coefficients, residuals, count, sampleBits,
                         AE_ENTROPY_RICE, 4, profile, trial, scratchCapacity,
                         payload, payloadCapacity, bestPayload, payloadCapacity);
        if (profile == AE_AELC_PROFILE_ARCHIVAL && choice->payloadBytes < before) {
            nlmsOrder = order;
            memcpy(nlmsCoefficients, coefficients, sizeof(nlmsCoefficients));
        }
    }

    if (profile == AE_AELC_PROFILE_ARCHIVAL && nlmsOrder > 0) {
        ae_aelc_lpc_residuals(shifted, count, nlmsCoefficients, nlmsOrder, residuals);
        ae_aelc_nlms_residuals(residuals, count, secondary);

        int entropy = AE_ENTROPY_RICE;
        int partitionExp = 4;
        const size_t coefficientBytes = (size_t)nlmsOrder * 2;
        const size_t bodyBytes = ae_encode_residuals_best(
            secondary, count, profile, trial, scratchCapacity,
            payload + coefficientBytes, payloadCapacity - coefficientBytes,
            &entropy, &partitionExp);
        if (bodyBytes > 0) {
            const size_t payloadBytes = coefficientBytes + bodyBytes;
            if (choice->payloadBytes == 0 || payloadBytes < choice->payloadBytes) {
                for (int i = 0; i < nlmsOrder; ++i) {
                    ae_aelc_put_u16(payload + (size_t)i * 2, (uint16_t)nlmsCoefficients[i]);
                }
                choice->mode = AE_MODE_LPC_NLMS;
                choice->order = nlmsOrder;
                choice->entropy = entropy;
                choice->partitionExp = partitionExp;
                choice->payloadBytes = payloadBytes;
                for (int i = 0; i < nlmsOrder; ++i) { choice->coefficients[i] = nlmsCoefficients[i]; }
                memcpy(bestPayload, payload, payloadBytes);
            }
        }
    }

    (void)scratch;
    return 0;
}

static int ae_write_frame(uint8_t *out,
                          size_t capacity,
                          size_t *offset,
                          int64_t *const *planes,
                          int channels,
                          int64_t firstFrame,
                          int frames,
                          int bitDepth,
                          int profile,
                          int frameIndex) {
    const size_t start = *offset;
    const size_t maximumFrame = ae_aelc_max_frame_bytes(channels, frames, bitDepth);
    if (start > capacity || capacity - start < maximumFrame) { return AE_AELC_ERR_STATE; }

    uint8_t *frame = out + start;
    memset(frame, 0, maximumFrame);
    frame[0] = 0xFF;
    frame[1] = 0xF8;
    ae_aelc_put_u32(frame + 6, (uint32_t)frameIndex);
    ae_aelc_put_u32(frame + 10, (uint32_t)firstFrame);
    ae_aelc_put_u32(frame + 14, (uint32_t)frames);
    frame[18] = (uint8_t)channels;
    frame[19] = (uint8_t)bitDepth;

    int transform = AE_TRANSFORM_INDEPENDENT;
    int16_t weights[128];
    memset(weights, 0, sizeof(weights));

    if (channels == 2) {
        int64_t midSideEnergy = 0;
        int64_t leftSideEnergy = 0;
        int64_t rightSideEnergy = 0;
        for (int i = 0; i < frames; ++i) {
            const int64_t left = planes[0][i];
            const int64_t right = planes[1][i];
            const int64_t side = left - right;
            const int64_t mid = right + (side >> 1);
            midSideEnergy += ae_aelc_abs64(mid) + ae_aelc_abs64(side);
            leftSideEnergy += ae_aelc_abs64(left) + ae_aelc_abs64(side);
            rightSideEnergy += ae_aelc_abs64(right) + ae_aelc_abs64(side);
        }
        int64_t best = ae_aelc_plane_energy(planes[0], frames) + ae_aelc_plane_energy(planes[1], frames);
        if (midSideEnergy < best) { best = midSideEnergy; transform = AE_TRANSFORM_MID_SIDE; }
        if (leftSideEnergy < best) { best = leftSideEnergy; transform = AE_TRANSFORM_LEFT_SIDE; }
        if (rightSideEnergy < best) { transform = AE_TRANSFORM_RIGHT_SIDE; }
    } else if (channels > 2) {
        transform = AE_TRANSFORM_LIFTING;
        for (int c = 1; c < channels; ++c) {
            weights[c - 1] = ae_aelc_lifting_weight(planes[c], planes[c - 1], frames);
        }
    }

    frame[20] = (uint8_t)transform;
    frame[21] = 0;
    size_t position = AE_AELC_FRAME_FIXED_BYTES;
    if (transform == AE_TRANSFORM_LIFTING) {
        for (int c = 1; c < channels; ++c) {
            ae_aelc_put_u16(frame + position, (uint16_t)weights[c - 1]);
            position += 2;
        }
    }

    const int extraBits = transform == AE_TRANSFORM_LIFTING ? 4
        : (transform == AE_TRANSFORM_INDEPENDENT ? 0 : 1);

    int64_t *transformedStorage = (int64_t *)malloc(sizeof(int64_t) * (size_t)frames * (size_t)channels);
    int64_t *shifted = (int64_t *)malloc(sizeof(int64_t) * (size_t)frames);
    int64_t *residuals = (int64_t *)malloc(sizeof(int64_t) * (size_t)frames);
    int64_t *secondary = (int64_t *)malloc(sizeof(int64_t) * (size_t)frames);
    const size_t scratchCapacity = (size_t)frames * 8 + 2048;
    uint8_t *scratch = (uint8_t *)malloc(scratchCapacity);
    uint8_t *trial = (uint8_t *)malloc(scratchCapacity);
    uint8_t *payload = (uint8_t *)malloc(scratchCapacity);
    uint8_t *bestPayload = (uint8_t *)malloc(scratchCapacity);
    if (transformedStorage == NULL || shifted == NULL || residuals == NULL || secondary == NULL
        || scratch == NULL || trial == NULL || payload == NULL || bestPayload == NULL) {
        free(transformedStorage); free(shifted); free(residuals); free(secondary);
        free(scratch); free(trial); free(payload); free(bestPayload);
        return AE_AELC_ERR_NO_MEMORY;
    }

    int64_t *transformedPlanes[128];
    for (int c = 0; c < channels; ++c) {
        transformedPlanes[c] = transformedStorage + (size_t)c * (size_t)frames;
    }
    ae_aelc_transform_encode(planes, channels, frames, transform, weights, transformedPlanes);

    int result = AE_AELC_OK;
    for (int c = 0; c < channels; ++c) {
        ae_subframe_choice choice;
        if (ae_encode_channel(&choice, transformedPlanes[c], frames, bitDepth, extraBits, profile,
                              shifted, residuals, secondary, scratch, scratchCapacity,
                              trial, payload, bestPayload, scratchCapacity) != 0) {
            result = AE_AELC_ERR_STATE;
            break;
        }

        if (position + AE_AELC_SUBFRAME_HEADER_BYTES + choice.payloadBytes + 4 > maximumFrame) {
            result = AE_AELC_ERR_STATE;
            break;
        }
        frame[position + 0] = (uint8_t)choice.mode;
        frame[position + 1] = (uint8_t)choice.shift;
        frame[position + 2] = (uint8_t)choice.order;
        frame[position + 3] = (uint8_t)choice.entropy;
        frame[position + 4] = (uint8_t)choice.partitionExp;
        frame[position + 5] = (uint8_t)(choice.mode >= AE_MODE_LPC ? AE_AELC_LPC_Q : 0);
        frame[position + 6] = (uint8_t)choice.sampleBits;
        frame[position + 7] = 0;
        ae_aelc_put_u32(frame + position + 8, (uint32_t)choice.payloadBytes);
        position += AE_AELC_SUBFRAME_HEADER_BYTES;
        memcpy(frame + position, choice.payload, choice.payloadBytes);
        position += choice.payloadBytes;
    }

    if (result == AE_AELC_OK) {
        ae_aelc_put_u32(frame + 2, (uint32_t)(position + 4u - 6u));
        const uint32_t crc = ae_crc32c(frame, position);
        ae_aelc_put_u32(frame + position, crc);
        position += 4;
        *offset = start + position;
    }

    free(transformedStorage); free(shifted); free(residuals); free(secondary);
    free(scratch); free(trial); free(payload); free(bestPayload);
    return result;
}

size_t ae_aelc_max_frame_bytes(int channels, int block_frames, int bit_depth) {
    if (channels <= 0 || block_frames <= 0) { return 0; }
    const size_t perChannel = AE_AELC_SUBFRAME_HEADER_BYTES + 64
        + (size_t)block_frames * 8u + 2048u;
    return 256u + (size_t)channels * perChannel + (size_t)bit_depth;
}

size_t ae_aelc_max_stream_bytes(int channels, int64_t frame_count, int bit_depth) {
    if (frame_count < 0) { return 0; }
    const int block = 8192;
    const int64_t blocks = frame_count == 0 ? 0 : (frame_count + block - 1) / block;
    return AE_AELC_STREAM_HEADER_BYTES
        + (size_t)blocks * ae_aelc_max_frame_bytes(channels, block, bit_depth)
        + ae_aelc_max_frame_bytes(channels, block, bit_depth);
}

int ae_aelc_encode(const int32_t *const *planes,
                   int channels,
                   int64_t frame_count,
                   int bit_depth,
                   int profile,
                   uint8_t *out,
                   size_t out_capacity,
                   size_t *out_size) {
    if (planes == NULL || out == NULL || out_size == NULL) { return AE_AELC_ERR_INVALID; }
    if (channels < 1 || channels > 128) { return AE_AELC_ERR_INVALID; }
    if (bit_depth != 16 && bit_depth != 24 && bit_depth != 32) { return AE_AELC_ERR_UNSUPPORTED; }
    if (profile < 0 || profile > 2) { return AE_AELC_ERR_INVALID; }
    if (frame_count < 0 || frame_count > 0xFFFFFFFFLL) { return AE_AELC_ERR_INVALID; }
    if (out_capacity < AE_AELC_STREAM_HEADER_BYTES) { return AE_AELC_ERR_STATE; }
    for (int c = 0; c < channels; ++c) {
        if (planes[c] == NULL && frame_count > 0) { return AE_AELC_ERR_INVALID; }
    }

    memset(out, 0, out_capacity);
    out[0] = 'A'; out[1] = 'E'; out[2] = 'L'; out[3] = 'C';
    out[4] = AE_AELC_VERSION;
    out[5] = (uint8_t)bit_depth;
    out[6] = (uint8_t)channels;
    out[7] = (uint8_t)profile;
    ae_aelc_put_u32(out + 8, (uint32_t)frame_count);
    const int baseBlock = profile == AE_AELC_PROFILE_ARCHIVAL ? 8192 : 4096;
    ae_aelc_put_u16(out + 12, (uint16_t)baseBlock);
    ae_aelc_put_u16(out + 14, 0);
    ae_aelc_put_u32(out + 16, ae_crc32c(out, 16));

    size_t offset = AE_AELC_STREAM_HEADER_BYTES;
    int64_t position = 0;
    int frameIndex = 0;

    int64_t *staging = NULL;
    if (frame_count > 0) {
        staging = (int64_t *)malloc(sizeof(int64_t) * (size_t)channels * (size_t)baseBlock);
        if (staging == NULL) { return AE_AELC_ERR_NO_MEMORY; }
    }

    int64_t sampleWindow[8192];
    int64_t *framePlanes[128];

    while (position < frame_count) {
        const int64_t remaining = frame_count - position;
        int block = baseBlock < remaining ? baseBlock : (int)remaining;
        if (block > 1024 && block == baseBlock) {
            int window = remaining < baseBlock ? (int)remaining : baseBlock;
            if (window > 8192) { window = 8192; }
            for (int i = 0; i < window; ++i) { sampleWindow[i] = planes[0][position + i]; }
            block = ae_transient_block_size(sampleWindow, window);
        }

        for (int c = 0; c < channels; ++c) {
            int64_t *destination = staging + (size_t)c * (size_t)block;
            const int32_t *source = planes[c] + position;
            for (int i = 0; i < block; ++i) { destination[i] = (int64_t)source[i]; }
            framePlanes[c] = destination;
        }

        const int result = ae_write_frame(out, out_capacity, &offset, framePlanes, channels,
                                          position, block, bit_depth, profile, frameIndex);
        if (result != AE_AELC_OK) {
            free(staging);
            return result;
        }
        position += block;
        frameIndex++;
    }

    free(staging);
    *out_size = offset;
    return AE_AELC_OK;
}
