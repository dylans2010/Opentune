#include "ae_aelc_internal.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

struct ae_aelc_decoder {
    uint8_t *encoded;
    size_t encodedSize;
    size_t encodedCapacity;
    size_t parseOffset;

    int headerParsed;
    int channels;
    int bitDepth;
    int profile;
    int64_t totalFrames;
    uint32_t streamCRC;

    int32_t *decoded;
    int64_t decodedCapacity;
    int64_t decodedStartSample;
    int64_t decodedCount;
    int64_t readCursor;

    int64_t nextFrameIndex;
    int hasError;
    char error[192];
};

static void ae_dec_set_error(ae_aelc_decoder *decoder, const char *message) {
    if (decoder == NULL) { return; }
    decoder->hasError = 1;
    snprintf(decoder->error, sizeof(decoder->error), "%s", message == NULL ? "unknown error" : message);
}

/* ── Frame decoding ───────────────────────────────────────────────────────── */

static int ae_decode_verbatim(const uint8_t *payload, size_t size, int count, int sampleBits, int64_t *out) {
    if (sampleBits < 1 || sampleBits > 62) { return -1; }
    ae_bit_reader reader;
    ae_br_init(&reader, payload, size);
    const uint64_t signBit = 1ULL << (sampleBits - 1);
    const uint64_t mask = (1ULL << sampleBits) - 1ULL;
    for (int i = 0; i < count; ++i) {
        const uint64_t raw = ae_br_read_bits(&reader, (unsigned)sampleBits);
        if (ae_br_failed(&reader)) { return -1; }
        uint64_t value = raw & mask;
        if (value & signBit) { value |= ~mask; }
        out[i] = (int64_t)value;
    }
    return 0;
}

static int ae_decode_subframe(const uint8_t *frame,
                              size_t frameSize,
                              size_t *position,
                              int frames,
                              int64_t *transformed,
                              int64_t *residuals,
                              int64_t *secondary) {
    if (*position + AE_AELC_SUBFRAME_HEADER_BYTES > frameSize) {  return -1; }
    const uint8_t mode = frame[*position + 0];
    const uint8_t shift = frame[*position + 1];
    const uint8_t order = frame[*position + 2];
    const uint8_t entropy = frame[*position + 3];
    const uint8_t partitionExp = frame[*position + 4];
    const uint8_t sampleBits = frame[*position + 6];
    const uint32_t payloadBytes = ae_aelc_u32le(frame + *position + 8);
    *position += AE_AELC_SUBFRAME_HEADER_BYTES;

    if (*position + payloadBytes > frameSize) {  return -1; }
    const uint8_t *payload = frame + *position;
    *position += payloadBytes;

    if (shift > 31 || sampleBits < 1 || sampleBits > 62) {  return -1; }
    if (mode > AE_MODE_LPC_NLMS) {  return -1; }
    if (order > 32) {  return -1; }
    if (mode == AE_MODE_VERBATIM) {
        if (ae_decode_verbatim(payload, payloadBytes, frames, sampleBits, transformed) != 0) {  return -1; }
    } else {
        const size_t coefficientBytes = mode >= AE_MODE_LPC ? (size_t)order * 2 : 0;
        if (payloadBytes < coefficientBytes) { return -1; }
        int16_t coefficients[32];
        memset(coefficients, 0, sizeof(coefficients));
        for (int i = 0; i < order; ++i) {
            coefficients[i] = (int16_t)ae_aelc_u16le(payload + (size_t)i * 2);
        }
        const uint8_t *body = payload + coefficientBytes;
        const size_t bodySize = payloadBytes - coefficientBytes;

        if (entropy == AE_ENTROPY_RANS) {
            if (ae_aelc_rans_decode(body, bodySize, frames, residuals) != 0) {  return -1; }
        } else if (entropy == AE_ENTROPY_RICE) {
            if (ae_aelc_rice_decode(body, bodySize, frames, residuals) != 0) {  return -1; }
        } else {
            return -1;
        }

        if (mode == AE_MODE_FIXED) {
            for (int i = 0; i < frames; ++i) {
                const int64_t prediction = i < order ? 0 : ae_aelc_fixed_predict(transformed, i, order);
                transformed[i] = i < order ? residuals[i] : residuals[i] + prediction;
            }
        } else if (mode == AE_MODE_LPC) {
            for (int i = 0; i < frames; ++i) {
                const int64_t prediction = i < order ? 0 : ae_aelc_lpc_predict(transformed, i, coefficients, order);
                transformed[i] = i < order ? residuals[i] : residuals[i] + prediction;
            }
        } else {
            ae_aelc_nlms_apply(residuals, frames, secondary);
            for (int i = 0; i < frames; ++i) {
                const int64_t prediction = i < order ? 0 : ae_aelc_lpc_predict(transformed, i, coefficients, order);
                transformed[i] = i < order ? secondary[i] : secondary[i] + prediction;
            }
        }
        (void)partitionExp;
    }

    /* Undo the wasted-LSB shift using multiplication (defined for negative values). */
    if (shift > 0) {
        const int64_t scale = (int64_t)1 << shift;
        for (int i = 0; i < frames; ++i) { transformed[i] *= scale; }
    }
    return 0;
}

static int ae_decode_frame(const uint8_t *frame,
                           size_t frameSize,
                           int expectedChannels,
                           int expectedBitDepth,
                           int64_t *firstFrameOut,
                           int *framesOut,
                           int32_t *const *outPlanes,
                           int64_t planeCapacity) {
    if (frameSize < AE_AELC_FRAME_FIXED_BYTES + 4) {  return AE_AELC_ERR_TRUNCATED; }
    if (frame[0] != 0xFF || frame[1] != 0xF8) {  return AE_AELC_ERR_CORRUPT; }

    const uint32_t declaredBytes = ae_aelc_u32le(frame + 2);
    if ((size_t)declaredBytes + 6u != frameSize) {  return AE_AELC_ERR_CORRUPT; }
    const uint32_t storedCRC = ae_aelc_u32le(frame + frameSize - 4);
    if (ae_crc32c(frame, frameSize - 4) != storedCRC) {  return AE_AELC_ERR_CORRUPT; }

    const uint64_t firstFrame = ae_aelc_u32le(frame + 10);
    const uint32_t frames = ae_aelc_u32le(frame + 14);
    const int channels = frame[18];
    const int bitDepth = frame[19];
    const int transform = frame[20];

    if (channels != expectedChannels || bitDepth != expectedBitDepth) {  return AE_AELC_ERR_CORRUPT; }
    if (channels < 1 || channels > 128) { return AE_AELC_ERR_CORRUPT; }
    if (frames == 0 || frames > 65536) { return AE_AELC_ERR_CORRUPT; }
    if ((int64_t)frames > planeCapacity) { return AE_AELC_ERR_TRUNCATED; }
    if (transform > AE_TRANSFORM_LIFTING) { return AE_AELC_ERR_CORRUPT; }

    size_t position = AE_AELC_FRAME_FIXED_BYTES;
    int16_t weights[128];
    memset(weights, 0, sizeof(weights));
    if (transform == AE_TRANSFORM_LIFTING) {
        if (position + (size_t)channels * 2 > frameSize) { return AE_AELC_ERR_TRUNCATED; }
        for (int c = 1; c < channels; ++c) {
            weights[c - 1] = (int16_t)ae_aelc_u16le(frame + position);
            position += 2;
        }
    }

    int64_t *storage = (int64_t *)malloc(sizeof(int64_t) * (size_t)frames * (size_t)channels);
    int64_t *scratchA = (int64_t *)malloc(sizeof(int64_t) * (size_t)frames);
    int64_t *scratchB = (int64_t *)malloc(sizeof(int64_t) * (size_t)frames);
    int64_t *scratchC = (int64_t *)malloc(sizeof(int64_t) * (size_t)frames);
    if (storage == NULL || scratchA == NULL || scratchB == NULL || scratchC == NULL) {
        free(storage); free(scratchA); free(scratchB); free(scratchC);
        return AE_AELC_ERR_NO_MEMORY;
    }

    int64_t *planes[128];
    for (int c = 0; c < channels; ++c) { planes[c] = storage + (size_t)c * (size_t)frames; }

    int result = AE_AELC_OK;
    for (int c = 0; c < channels; ++c) {
        if (ae_decode_subframe(frame, frameSize - 4, &position, frames, planes[c], scratchA, scratchB) != 0) {
            result = AE_AELC_ERR_CORRUPT;
            break;
        }
    }

    if (result == AE_AELC_OK) {
        int64_t *inverse = (int64_t *)malloc(sizeof(int64_t) * (size_t)frames * (size_t)channels);
        if (inverse == NULL) {
            result = AE_AELC_ERR_NO_MEMORY;
        } else {
            int64_t *inversePlanes[128];
            for (int c = 0; c < channels; ++c) { inversePlanes[c] = inverse + (size_t)c * (size_t)frames; }
            ae_aelc_transform_decode(planes, channels, frames, transform, weights, inversePlanes);
            for (int c = 0; c < channels; ++c) {
                int32_t *destination = outPlanes[c];
                const int64_t *source = inversePlanes[c];
                for (uint32_t i = 0; i < frames; ++i) { destination[i] = (int32_t)source[i]; }
            }
            free(inverse);
        }
    }

    free(storage);
    free(scratchA);
    free(scratchB);
    free(scratchC);

    if (result != AE_AELC_OK) { return result; }
    *firstFrameOut = (int64_t)firstFrame;
    *framesOut = (int)frames;
    return AE_AELC_OK;
}

/* ── One-shot decode ──────────────────────────────────────────────────────── */

int ae_aelc_decode(const uint8_t *data,
                   size_t size,
                   int32_t *const *out_planes,
                   int channels,
                   int64_t capacity_frames,
                   int64_t *out_frames) {
    if (data == NULL || out_planes == NULL || out_frames == NULL) { return AE_AELC_ERR_INVALID; }
    if (size < AE_AELC_STREAM_HEADER_BYTES || channels < 1) { return AE_AELC_ERR_TRUNCATED; }
    if (memcmp(data, "AELC", 4) != 0) { return AE_AELC_ERR_CORRUPT; }
    if (data[4] != AE_AELC_VERSION) { return AE_AELC_ERR_UNSUPPORTED; }
    const int bitDepth = data[5];
    const int streamChannels = data[6];
    const uint64_t declaredFrames = ae_aelc_u32le(data + 8);
    if (ae_crc32c(data, 16) != ae_aelc_u32le(data + 16)) { return AE_AELC_ERR_CORRUPT; }
    if (streamChannels != channels) { return AE_AELC_ERR_INVALID; }
    if (bitDepth != 16 && bitDepth != 24 && bitDepth != 32) { return AE_AELC_ERR_UNSUPPORTED; }
    if (declaredFrames > (uint64_t)capacity_frames) { return AE_AELC_ERR_STATE; }
    for (int c = 0; c < channels; ++c) {
        if (out_planes[c] == NULL && declaredFrames > 0) { return AE_AELC_ERR_INVALID; }
    }

    int32_t *planeStorage = (int32_t *)malloc(sizeof(int32_t) * 65536u * (size_t)channels);
    if (planeStorage == NULL) { return AE_AELC_ERR_NO_MEMORY; }
    int32_t *planes[128];
    for (int c = 0; c < channels; ++c) { planes[c] = planeStorage + (size_t)c * 65536u; }

    size_t position = AE_AELC_STREAM_HEADER_BYTES;
    int64_t expectedFrame = 0;
    int result = AE_AELC_OK;
    while (position < size) {
        if (position + 6 > size) { result = AE_AELC_ERR_TRUNCATED; break; }
        if (data[position] != 0xFF || data[position + 1] != 0xF8) { result = AE_AELC_ERR_CORRUPT; break; }
        const uint32_t frameBytes = ae_aelc_u32le(data + position + 2);
        if (frameBytes < AE_AELC_FRAME_FIXED_BYTES + 4 - 6u) { result = AE_AELC_ERR_CORRUPT; break; }
        const size_t frameSize = (size_t)frameBytes + 6u;
        if (position + frameSize > size) { result = AE_AELC_ERR_TRUNCATED; break; }

        int64_t firstFrame = 0;
        int frames = 0;
        result = ae_decode_frame(data + position, frameSize, channels, bitDepth,
                                 &firstFrame, &frames, planes, 65536);
        if (result != AE_AELC_OK) { break; }
        if (firstFrame != expectedFrame) { result = AE_AELC_ERR_CORRUPT; break; }
        for (int c = 0; c < channels; ++c) {
            memcpy(out_planes[c] + firstFrame, planes[c], (size_t)frames * sizeof(int32_t));
        }
        expectedFrame += frames;
        position += frameSize;
    }
    free(planeStorage);
    if (result != AE_AELC_OK) { return result; }

    if (expectedFrame != (int64_t)declaredFrames) { return AE_AELC_ERR_CORRUPT; }
    *out_frames = expectedFrame;
    return AE_AELC_OK;
}

int ae_aelc_inspect(const uint8_t *data,
                    size_t size,
                    int *channels,
                    int *bit_depth,
                    int64_t *total_frames,
                    int *profile,
                    uint32_t *stream_crc) {
    if (data == NULL || size < AE_AELC_STREAM_HEADER_BYTES) { return AE_AELC_ERR_TRUNCATED; }
    if (memcmp(data, "AELC", 4) != 0 || data[4] != AE_AELC_VERSION) { return AE_AELC_ERR_CORRUPT; }
    const uint32_t crc = ae_crc32c(data, 16);
    if (crc != ae_aelc_u32le(data + 16)) { return AE_AELC_ERR_CORRUPT; }
    if (channels != NULL) { *channels = data[6]; }
    if (bit_depth != NULL) { *bit_depth = data[5]; }
    if (total_frames != NULL) { *total_frames = (int64_t)ae_aelc_u32le(data + 8); }
    if (profile != NULL) { *profile = data[7]; }
    if (stream_crc != NULL) { *stream_crc = crc; }
    return AE_AELC_OK;
}

/* ── Incremental decoder ──────────────────────────────────────────────────── */

ae_aelc_decoder *ae_aelc_decoder_create(void) {
    ae_aelc_decoder *decoder = (ae_aelc_decoder *)calloc(1, sizeof(ae_aelc_decoder));
    return decoder;
}

void ae_aelc_decoder_destroy(ae_aelc_decoder *decoder) {
    if (decoder == NULL) { return; }
    free(decoder->encoded);
    free(decoder->decoded);
    free(decoder);
}

void ae_aelc_decoder_reset(ae_aelc_decoder *decoder) {
    if (decoder == NULL) { return; }
    decoder->parseOffset = 0;
    decoder->headerParsed = 0;
    decoder->channels = 0;
    decoder->bitDepth = 0;
    decoder->profile = 0;
    decoder->totalFrames = 0;
    decoder->streamCRC = 0;
    decoder->decodedStartSample = 0;
    decoder->decodedCount = 0;
    decoder->readCursor = 0;
    decoder->nextFrameIndex = 0;
    decoder->hasError = 0;
    decoder->error[0] = '\0';
}

static int ae_decoder_ensure_capacity(ae_aelc_decoder *decoder, int64_t frames) {
    if (frames <= decoder->decodedCapacity) { return 0; }
    int64_t capacity = decoder->decodedCapacity == 0 ? 8192 : decoder->decodedCapacity;
    while (capacity < frames) { capacity *= 2; }
    if (capacity > 1 << 26) { capacity = frames; }
    const size_t planeBytes = (size_t)capacity * sizeof(int32_t);
    if (planeBytes / sizeof(int32_t) != (size_t)capacity) { return -1; }
    int32_t *storage = (int32_t *)malloc(planeBytes * (size_t)decoder->channels);
    if (storage == NULL) { return -1; }
    memset(storage, 0, planeBytes * (size_t)decoder->channels);
    for (int c = 0; c < decoder->channels; ++c) {
        if (decoder->decoded != NULL && decoder->decodedCapacity > 0) {
            memcpy(storage + (size_t)c * (size_t)capacity,
                   decoder->decoded + (size_t)c * (size_t)decoder->decodedCapacity,
                   (size_t)decoder->decodedCapacity * sizeof(int32_t));
        }
    }
    free(decoder->decoded);
    decoder->decoded = storage;
    decoder->decodedCapacity = capacity;
    return 0;
}

static void ae_decoder_append(ae_aelc_decoder *decoder, int64_t frameFirst, int32_t *const *planes, int frames) {
    int64_t offset = frameFirst - decoder->decodedStartSample;
    int64_t skip = 0;
    if (offset < 0) {
        skip = -offset;
        offset = 0;
    }
    if (skip >= frames) { return; }
    const int count = frames - (int)skip;
    if (ae_decoder_ensure_capacity(decoder, offset + count) != 0) {
        ae_dec_set_error(decoder, "Unable to allocate decode buffer.");
        return;
    }
    for (int c = 0; c < decoder->channels; ++c) {
        int32_t *destination = decoder->decoded + (size_t)c * (size_t)decoder->decodedCapacity + offset;
        memcpy(destination, planes[c] + skip, (size_t)count * sizeof(int32_t));
    }
    if (offset + count > decoder->decodedCount) { decoder->decodedCount = offset + count; }
}

static int ae_decoder_parse_header(ae_aelc_decoder *decoder) {
    if (decoder->headerParsed) { return 0; }
    if (decoder->encodedSize < AE_AELC_STREAM_HEADER_BYTES) { return 0; }
    const uint8_t *data = decoder->encoded;
    if (memcmp(data, "AELC", 4) != 0) {
        ae_dec_set_error(decoder, "Not an AELC stream.");
        return AE_AELC_ERR_CORRUPT;
    }
    if (data[4] != AE_AELC_VERSION) {
        ae_dec_set_error(decoder, "Unsupported AELC version.");
        return AE_AELC_ERR_UNSUPPORTED;
    }
    if (ae_crc32c(data, 16) != ae_aelc_u32le(data + 16)) {
        ae_dec_set_error(decoder, "Stream header CRC mismatch.");
        return AE_AELC_ERR_CORRUPT;
    }
    const int bitDepth = data[5];
    if (bitDepth != 16 && bitDepth != 24 && bitDepth != 32) {
        ae_dec_set_error(decoder, "Unsupported bit depth.");
        return AE_AELC_ERR_UNSUPPORTED;
    }
    const int channels = data[6];
    if (channels < 1 || channels > 128) {
        ae_dec_set_error(decoder, "Invalid channel count.");
        return AE_AELC_ERR_CORRUPT;
    }
    decoder->channels = channels;
    decoder->bitDepth = bitDepth;
    decoder->profile = data[7];
    decoder->totalFrames = (int64_t)ae_aelc_u32le(data + 8);
    decoder->streamCRC = ae_aelc_u32le(data + 16);
    decoder->headerParsed = 1;
    decoder->parseOffset = AE_AELC_STREAM_HEADER_BYTES;
    if (decoder->decoded == NULL) {
        if (ae_decoder_ensure_capacity(decoder, 8192) != 0) {
            ae_dec_set_error(decoder, "Unable to allocate decode buffer.");
            return AE_AELC_ERR_NO_MEMORY;
        }
    }
    return 0;
}

int ae_aelc_decoder_feed(ae_aelc_decoder *decoder, const uint8_t *data, size_t size) {
    if (decoder == NULL || (data == NULL && size > 0)) { return AE_AELC_ERR_INVALID; }
    if (decoder->hasError) { return AE_AELC_ERR_STATE; }

    if (size > 0) {
        if (decoder->encodedSize + size > decoder->encodedCapacity) {
            size_t capacity = decoder->encodedCapacity == 0 ? 65536 : decoder->encodedCapacity;
            while (capacity < decoder->encodedSize + size) { capacity *= 2; }
            uint8_t *buffer = (uint8_t *)realloc(decoder->encoded, capacity);
            if (buffer == NULL) {
                ae_dec_set_error(decoder, "Unable to grow encoded buffer.");
                return AE_AELC_ERR_NO_MEMORY;
            }
            decoder->encoded = buffer;
            decoder->encodedCapacity = capacity;
        }
        memcpy(decoder->encoded + decoder->encodedSize, data, size);
        decoder->encodedSize += size;
    }

    const int headerResult = ae_decoder_parse_header(decoder);
    if (headerResult != 0) { return headerResult; }
    if (!decoder->headerParsed) { return AE_AELC_OK; }

    while (decoder->parseOffset + 6 <= decoder->encodedSize) {
        const uint8_t *frame = decoder->encoded + decoder->parseOffset;
        if (frame[0] != 0xFF || frame[1] != 0xF8) {
            ae_dec_set_error(decoder, "Frame sync lost.");
            return AE_AELC_ERR_CORRUPT;
        }
        const uint32_t frameBytes = ae_aelc_u32le(frame + 2);
        if (frameBytes < (uint32_t)(AE_AELC_FRAME_FIXED_BYTES - 6 + 4)) {
            ae_dec_set_error(decoder, "Invalid frame size.");
            return AE_AELC_ERR_CORRUPT;
        }
        const size_t frameSize = (size_t)frameBytes + 6u;
        if (decoder->parseOffset + frameSize > decoder->encodedSize) { break; }

        int32_t *planes[128];
        int32_t *planeStorage = (int32_t *)malloc(sizeof(int32_t) * 65536 * (size_t)decoder->channels);
        if (planeStorage == NULL) {
            ae_dec_set_error(decoder, "Unable to allocate frame buffer.");
            return AE_AELC_ERR_NO_MEMORY;
        }
        const uint32_t frames = ae_aelc_u32le(frame + 14);
        if (frames == 0 || frames > 65536) {
            free(planeStorage);
            ae_dec_set_error(decoder, "Invalid frame length.");
            return AE_AELC_ERR_CORRUPT;
        }
        for (int c = 0; c < decoder->channels; ++c) {
            planes[c] = planeStorage + (size_t)c * 65536;
        }

        int64_t firstFrame = 0;
        int frameCount = 0;
        const int result = ae_decode_frame(frame, frameSize, decoder->channels, decoder->bitDepth,
                                           &firstFrame, &frameCount, planes, (int64_t)frames);
        if (result != AE_AELC_OK) {
            free(planeStorage);
            ae_dec_set_error(decoder, result == AE_AELC_ERR_NO_MEMORY
                ? "Out of memory decoding frame."
                : "Corrupt or truncated frame.");
            return result;
        }
        ae_decoder_append(decoder, firstFrame, planes, frameCount);
        free(planeStorage);
        if (decoder->hasError) { return AE_AELC_ERR_NO_MEMORY; }

        decoder->parseOffset += frameSize;
        decoder->nextFrameIndex++;
    }
    return AE_AELC_OK;
}

int ae_aelc_decoder_info(ae_aelc_decoder *decoder,
                         int *channels,
                         int *bit_depth,
                         int64_t *total_frames) {
    if (decoder == NULL) { return AE_AELC_ERR_INVALID; }
    if (!decoder->headerParsed) {
        const int result = ae_decoder_parse_header(decoder);
        if (result != 0) { return result; }
        if (!decoder->headerParsed) { return AE_AELC_ERR_TRUNCATED; }
    }
    if (channels != NULL) { *channels = decoder->channels; }
    if (bit_depth != NULL) { *bit_depth = decoder->bitDepth; }
    if (total_frames != NULL) { *total_frames = decoder->totalFrames; }
    return AE_AELC_OK;
}

int64_t ae_aelc_decoder_frames_available(const ae_aelc_decoder *decoder) {
    if (decoder == NULL) { return 0; }
    return decoder->decodedCount - decoder->readCursor;
}

int64_t ae_aelc_decoder_read(ae_aelc_decoder *decoder,
                             int32_t *const *planes,
                             int64_t request_frames) {
    if (decoder == NULL || planes == NULL || request_frames < 0) { return 0; }
    int64_t available = ae_aelc_decoder_frames_available(decoder);
    const int64_t count = request_frames < available ? request_frames : available;
    if (count <= 0) { return 0; }
    for (int c = 0; c < decoder->channels; ++c) {
        if (planes[c] == NULL) { return 0; }
    }
    for (int c = 0; c < decoder->channels; ++c) {
        memcpy(planes[c],
               decoder->decoded + (size_t)c * (size_t)decoder->decodedCapacity + decoder->readCursor,
               (size_t)count * sizeof(int32_t));
    }
    decoder->readCursor += count;
    if (decoder->readCursor >= decoder->decodedCount) {
        decoder->decodedStartSample += decoder->decodedCount;
        decoder->decodedCount = 0;
        decoder->readCursor = 0;
    }
    return count;
}

int ae_aelc_decoder_seek(ae_aelc_decoder *decoder, int64_t frame) {
    if (decoder == NULL || frame < 0) { return AE_AELC_ERR_INVALID; }
    if (!decoder->headerParsed) {
        const int result = ae_decoder_parse_header(decoder);
        if (result != 0) { return result; }
        if (!decoder->headerParsed) { return AE_AELC_ERR_TRUNCATED; }
    }
    if (frame > decoder->totalFrames) { return AE_AELC_ERR_STATE; }

    decoder->decodedStartSample = frame;
    decoder->decodedCount = 0;
    decoder->readCursor = 0;

    size_t position = AE_AELC_STREAM_HEADER_BYTES;
    while (position + 6 <= decoder->encodedSize) {
        const uint8_t *frameData = decoder->encoded + position;
        if (frameData[0] != 0xFF || frameData[1] != 0xF8) { return AE_AELC_ERR_CORRUPT; }
        const uint32_t frameBytes = ae_aelc_u32le(frameData + 2);
        const size_t frameSize = (size_t)frameBytes + 6u;
        if (position + frameSize > decoder->encodedSize) { return AE_AELC_ERR_TRUNCATED; }
        const int64_t first = (int64_t)ae_aelc_u32le(frameData + 10);
        const int frames = (int)ae_aelc_u32le(frameData + 14);
        if (first + frames <= frame) {
            position += frameSize;
            continue;
        }

        int32_t *planes[128];
        int32_t *planeStorage = (int32_t *)malloc(sizeof(int32_t) * (size_t)frames * (size_t)decoder->channels);
        if (planeStorage == NULL) { return AE_AELC_ERR_NO_MEMORY; }
        for (int c = 0; c < decoder->channels; ++c) {
            planes[c] = planeStorage + (size_t)c * (size_t)frames;
        }
        int64_t decodedFirst = 0;
        int decodedCount = 0;
        const int result = ae_decode_frame(frameData, frameSize, decoder->channels, decoder->bitDepth,
                                           &decodedFirst, &decodedCount, planes, (int64_t)frames);
        if (result != AE_AELC_OK) {
            free(planeStorage);
            return result;
        }
        ae_decoder_append(decoder, decodedFirst, planes, decodedCount);
        free(planeStorage);
        position += frameSize;
    }
    decoder->parseOffset = position;
    return AE_AELC_OK;
}

const char *ae_aelc_decoder_last_error(const ae_aelc_decoder *decoder) {
    if (decoder == NULL || decoder->error[0] == '\0') { return "no error"; }
    return decoder->error;
}
