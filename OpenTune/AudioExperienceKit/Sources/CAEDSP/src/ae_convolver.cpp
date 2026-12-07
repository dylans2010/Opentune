#include "ae_convolver.h"

#include <algorithm>
#include <cmath>
#include <complex>
#include <cstring>
#include <new>
#include <vector>

#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif

namespace {

class Radix2FFT {
public:
    explicit Radix2FFT(int size) : size_(size), permutation_(size), twiddles_(size / 2) {
        int bits = 0;
        while ((1 << bits) < size_) { ++bits; }
        for (int index = 0; index < size_; ++index) {
            int reversed = 0;
            for (int bit = 0; bit < bits; ++bit) {
                reversed = (reversed << 1) | ((index >> bit) & 1);
            }
            permutation_[static_cast<size_t>(index)] = reversed;
        }
        for (int index = 0; index < size_ / 2; ++index) {
            const double angle = -2.0 * M_PI * static_cast<double>(index) / static_cast<double>(size_);
            twiddles_[static_cast<size_t>(index)] = std::complex<double>(std::cos(angle), std::sin(angle));
        }
    }

    int size() const { return size_; }

    void forward(std::vector<std::complex<double>> &data) const {
        transform(data, false);
    }

    void inverse(std::vector<std::complex<double>> &data) const {
        transform(data, true);
        const double scale = 1.0 / static_cast<double>(size_);
        for (auto &value : data) { value *= scale; }
    }

private:
    void transform(std::vector<std::complex<double>> &data, bool invert) const {
        for (int index = 0; index < size_; ++index) {
            const int target = permutation_[static_cast<size_t>(index)];
            if (target > index) { std::swap(data[static_cast<size_t>(index)], data[static_cast<size_t>(target)]); }
        }
        for (int length = 2; length <= size_; length <<= 1) {
            const int half = length / 2;
            const int stride = size_ / length;
            for (int start = 0; start < size_; start += length) {
                for (int k = 0; k < half; ++k) {
                    std::complex<double> twiddle = twiddles_[static_cast<size_t>(k * stride)];
                    if (invert) { twiddle = std::conj(twiddle); }
                    const std::complex<double> even = data[static_cast<size_t>(start + k)];
                    const std::complex<double> odd = data[static_cast<size_t>(start + k + half)] * twiddle;
                    data[static_cast<size_t>(start + k)] = even + odd;
                    data[static_cast<size_t>(start + k + half)] = even - odd;
                }
            }
        }
    }

    int size_;
    std::vector<int> permutation_;
    std::vector<std::complex<double>> twiddles_;
};

} // namespace

struct ae_convolver {
    int blockSize = 512;
    int fftSize = 1024;
    int partitions = 1;
    Radix2FFT *fft = nullptr;
    std::vector<std::vector<std::complex<double>>> spectra; // H per partition
    std::vector<std::complex<double>> fdl;                  // frequency-domain delay line
    std::vector<std::complex<double>> accumulator;
    std::vector<std::complex<double>> timeBuffer;
    std::vector<double> previousInput;
    int fdlPosition = 0;

    ~ae_convolver() { delete fft; }
};

ae_convolver *ae_convolver_create(const double *impulse, int impulse_length, int block_size) {
    if (impulse == nullptr || impulse_length <= 0 || block_size < 16 || block_size > 8192 ||
        (block_size & (block_size - 1)) != 0) {
        return nullptr;
    }
    auto *convolver = new (std::nothrow) ae_convolver();
    if (convolver == nullptr) { return nullptr; }
    convolver->blockSize = block_size;
    convolver->fftSize = block_size * 2;
    convolver->partitions = (impulse_length + block_size - 1) / block_size;
    convolver->fft = new (std::nothrow) Radix2FFT(convolver->fftSize);
    if (convolver->fft == nullptr) { delete convolver; return nullptr; }

    convolver->spectra.assign(static_cast<size_t>(convolver->partitions), {});
    for (int partition = 0; partition < convolver->partitions; ++partition) {
        std::vector<std::complex<double>> buffer(static_cast<size_t>(convolver->fftSize), {0.0, 0.0});
        const int start = partition * block_size;
        const int count = std::min(block_size, impulse_length - start);
        for (int index = 0; index < count; ++index) {
            buffer[static_cast<size_t>(index)] = {impulse[start + index], 0.0};
        }
        convolver->fft->forward(buffer);
        convolver->spectra[static_cast<size_t>(partition)] = std::move(buffer);
    }
    convolver->fdl.assign(static_cast<size_t>(convolver->partitions) * convolver->fftSize, {0.0, 0.0});
    convolver->accumulator.assign(static_cast<size_t>(convolver->fftSize), {0.0, 0.0});
    convolver->timeBuffer.assign(static_cast<size_t>(convolver->fftSize), {0.0, 0.0});
    convolver->previousInput.assign(static_cast<size_t>(block_size), 0.0);
    return convolver;
}

void ae_convolver_destroy(ae_convolver *convolver) { delete convolver; }

void ae_convolver_reset(ae_convolver *convolver) {
    if (convolver == nullptr) { return; }
    std::fill(convolver->fdl.begin(), convolver->fdl.end(), std::complex<double>(0, 0));
    std::fill(convolver->previousInput.begin(), convolver->previousInput.end(), 0.0);
    convolver->fdlPosition = 0;
}

int ae_convolver_block_size(const ae_convolver *convolver) {
    return convolver == nullptr ? 0 : convolver->blockSize;
}

int ae_convolver_latency(const ae_convolver *convolver) { (void)convolver; return 0; }

int ae_convolver_partition_count(const ae_convolver *convolver) {
    return convolver == nullptr ? 0 : convolver->partitions;
}

void ae_convolver_process(ae_convolver *convolver, const double *input, double *output, int frames) {
    if (convolver == nullptr || input == nullptr || output == nullptr) { return; }
    if (frames != convolver->blockSize) { return; }
    const int block = convolver->blockSize;
    const int fftSize = convolver->fftSize;

    for (int index = 0; index < block; ++index) {
        convolver->timeBuffer[static_cast<size_t>(index)] = {convolver->previousInput[static_cast<size_t>(index)], 0.0};
        convolver->timeBuffer[static_cast<size_t>(block + index)] = {input[index], 0.0};
    }
    convolver->fft->forward(convolver->timeBuffer);

    const size_t base = static_cast<size_t>(convolver->fdlPosition) * static_cast<size_t>(fftSize);
    for (int index = 0; index < fftSize; ++index) {
        convolver->fdl[base + static_cast<size_t>(index)] = convolver->timeBuffer[static_cast<size_t>(index)];
    }

    std::fill(convolver->accumulator.begin(), convolver->accumulator.end(), std::complex<double>(0, 0));
    for (int partition = 0; partition < convolver->partitions; ++partition) {
        const int slot = (convolver->fdlPosition - partition + convolver->partitions) % convolver->partitions;
        const size_t offset = static_cast<size_t>(slot) * static_cast<size_t>(fftSize);
        const auto &spectrum = convolver->spectra[static_cast<size_t>(partition)];
        for (int index = 0; index < fftSize; ++index) {
            convolver->accumulator[static_cast<size_t>(index)] +=
                convolver->fdl[offset + static_cast<size_t>(index)] * spectrum[static_cast<size_t>(index)];
        }
    }

    convolver->fft->inverse(convolver->accumulator);
    for (int index = 0; index < block; ++index) {
        output[index] = convolver->accumulator[static_cast<size_t>(block + index)].real();
    }

    for (int index = 0; index < block; ++index) {
        convolver->previousInput[static_cast<size_t>(index)] = input[index];
    }
    convolver->fdlPosition = (convolver->fdlPosition + 1) % convolver->partitions;
}
