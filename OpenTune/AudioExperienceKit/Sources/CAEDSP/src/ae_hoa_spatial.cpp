#include "ae_hoa_spatial.h"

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

struct Vec3 {
    double x = 0;
    double y = 0;
    double z = 0;
};

double degToRad(double degrees) { return degrees * M_PI / 180.0; }

Vec3 directionFromAngles(double azimuthDeg, double elevationDeg) {
    const double azimuth = degToRad(azimuthDeg);
    const double elevation = degToRad(elevationDeg);
    // Right-handed: +X right, +Y up, -Z forward.
    return {
        std::cos(elevation) * std::sin(azimuth),
        std::sin(elevation),
        -std::cos(elevation) * std::cos(azimuth),
    };
}

void anglesFromDirection(const Vec3 &direction, double *azimuthDeg, double *elevationDeg) {
    const Vec3 normalized = [&]() {
        const double length = std::sqrt(direction.x * direction.x + direction.y * direction.y + direction.z * direction.z);
        if (length < 1e-12) { return Vec3{0, 0, -1}; }
        return Vec3{direction.x / length, direction.y / length, direction.z / length};
    }();
    *elevationDeg = std::asin(std::max(-1.0, std::min(1.0, normalized.y))) * 180.0 / M_PI;
    *azimuthDeg = std::atan2(normalized.x, -normalized.z) * 180.0 / M_PI;
}

// Real SN3D spherical harmonics, ACN order.
void evalSN3D(int order, double x, double y, double z, double *out) {
    out[0] = 1.0;
    if (order >= 1) {
        out[1] = y;
        out[2] = z;
        out[3] = x;
    }
    if (order >= 2) {
        out[4] = std::sqrt(3.0) * x * y;
        out[5] = std::sqrt(3.0) * y * z;
        out[6] = (3.0 * z * z - 1.0) * 0.5;
        out[7] = std::sqrt(3.0) * x * z;
        out[8] = std::sqrt(3.0) * 0.5 * (x * x - y * y);
    }
    if (order >= 3) {
        out[9] = std::sqrt(5.0 / 8.0) * y * (3.0 * x * x - y * y);
        out[10] = std::sqrt(15.0) * x * y * z;
        out[11] = std::sqrt(3.0 / 8.0) * y * (5.0 * z * z - 1.0);
        out[12] = 0.5 * z * (5.0 * z * z - 3.0);
        out[13] = std::sqrt(3.0 / 8.0) * x * (5.0 * z * z - 1.0);
        out[14] = 0.5 * std::sqrt(15.0) * z * (x * x - y * y);
        out[15] = std::sqrt(5.0 / 8.0) * x * (x * x - 3.0 * y * y);
    }
}

void evalSN3DAtAngles(int order, double azimuthDeg, double elevationDeg, double *out) {
    const Vec3 direction = directionFromAngles(azimuthDeg, elevationDeg);
    evalSN3D(order, direction.x, direction.y, direction.z, out);
}

struct Mat3 {
    double m[3][3] = {{1, 0, 0}, {0, 1, 0}, {0, 0, 1}};
};

Mat3 multiply(const Mat3 &a, const Mat3 &b) {
    Mat3 out;
    for (int row = 0; row < 3; ++row) {
        for (int column = 0; column < 3; ++column) {
            out.m[row][column] = a.m[row][0] * b.m[0][column]
                + a.m[row][1] * b.m[1][column] + a.m[row][2] * b.m[2][column];
        }
    }
    return out;
}

Mat3 rotationMatrix(double yawDeg, double pitchDeg, double rollDeg) {
    const double yaw = degToRad(yawDeg);
    const double pitch = degToRad(pitchDeg);
    const double roll = degToRad(rollDeg);
    Mat3 ry;
    ry.m[0][0] = std::cos(yaw); ry.m[0][2] = std::sin(yaw);
    ry.m[2][0] = -std::sin(yaw); ry.m[2][2] = std::cos(yaw);
    Mat3 rx;
    rx.m[1][1] = std::cos(pitch); rx.m[1][2] = -std::sin(pitch);
    rx.m[2][1] = std::sin(pitch); rx.m[2][2] = std::cos(pitch);
    Mat3 rz;
    rz.m[0][0] = std::cos(roll); rz.m[0][1] = -std::sin(roll);
    rz.m[1][0] = std::sin(roll); rz.m[1][1] = std::cos(roll);
    return multiply(multiply(ry, rx), rz);
}

Vec3 apply(const Mat3 &matrix, const Vec3 &value) {
    return {
        matrix.m[0][0] * value.x + matrix.m[0][1] * value.y + matrix.m[0][2] * value.z,
        matrix.m[1][0] * value.x + matrix.m[1][1] * value.y + matrix.m[1][2] * value.z,
        matrix.m[2][0] * value.x + matrix.m[2][1] * value.y + matrix.m[2][2] * value.z,
    };
}

Mat3 transpose(const Mat3 &matrix) {
    Mat3 out;
    for (int row = 0; row < 3; ++row) {
        for (int column = 0; column < 3; ++column) {
            out.m[row][column] = matrix.m[column][row];
        }
    }
    return out;
}

double spreadWeight(int degree, double spreadDeg) {
    if (spreadDeg <= 0.0) { return 1.0; }
    const double normalized = std::min(1.0, spreadDeg / 180.0);
    return std::pow(std::cos(normalized * M_PI * 0.5), static_cast<double>(degree));
}

/// Least-squares pseudo-inverse of a K x C matrix, returned as C x K.
std::vector<double> pseudoInverse(const std::vector<double> &matrix, int rows, int columns) {
    // Normal equations: (A^T A)^-1 A^T. A is K x C, output is C x K.
    std::vector<double> normal(static_cast<size_t>(columns) * columns, 0.0);
    for (int i = 0; i < columns; ++i) {
        for (int j = 0; j < columns; ++j) {
            double sum = 0.0;
            for (int k = 0; k < rows; ++k) {
                sum += matrix[static_cast<size_t>(k) * columns + i] * matrix[static_cast<size_t>(k) * columns + j];
            }
            normal[static_cast<size_t>(i) * columns + j] = sum;
        }
    }
    // Gaussian elimination with partial pivoting; add a small ridge for conditioning.
    std::vector<double> inverse(static_cast<size_t>(columns) * columns, 0.0);
    for (int i = 0; i < columns; ++i) { inverse[static_cast<size_t>(i) * columns + i] = 1.0; }
    for (int column = 0; column < columns; ++column) {
        int pivot = column;
        for (int row = column + 1; row < columns; ++row) {
            if (std::abs(normal[static_cast<size_t>(row) * columns + column]) >
                std::abs(normal[static_cast<size_t>(pivot) * columns + column])) {
                pivot = row;
            }
        }
        if (pivot != column) {
            for (int index = 0; index < columns; ++index) {
                std::swap(normal[static_cast<size_t>(column) * columns + index],
                          normal[static_cast<size_t>(pivot) * columns + index]);
                std::swap(inverse[static_cast<size_t>(column) * columns + index],
                          inverse[static_cast<size_t>(pivot) * columns + index]);
            }
        }
        const double diagonal = normal[static_cast<size_t>(column) * columns + column];
        if (std::abs(diagonal) < 1e-12) { continue; }
        for (int index = 0; index < columns; ++index) {
            normal[static_cast<size_t>(column) * columns + index] /= diagonal;
            inverse[static_cast<size_t>(column) * columns + index] /= diagonal;
        }
        for (int row = 0; row < columns; ++row) {
            if (row == column) { continue; }
            const double factor = normal[static_cast<size_t>(row) * columns + column];
            if (factor == 0.0) { continue; }
            for (int index = 0; index < columns; ++index) {
                normal[static_cast<size_t>(row) * columns + index] -=
                    factor * normal[static_cast<size_t>(column) * columns + index];
                inverse[static_cast<size_t>(row) * columns + index] -=
                    factor * inverse[static_cast<size_t>(column) * columns + index];
            }
        }
    }

    std::vector<double> result(static_cast<size_t>(columns) * rows, 0.0);
    for (int c = 0; c < columns; ++c) {
        for (int k = 0; k < rows; ++k) {
            double sum = 0.0;
            for (int i = 0; i < columns; ++i) {
                sum += inverse[static_cast<size_t>(c) * columns + i] * matrix[static_cast<size_t>(k) * columns + i];
            }
            result[static_cast<size_t>(c) * rows + k] = sum;
        }
    }
    return result;
}

std::vector<double> fibonacciDirections(int count) {
    std::vector<double> directions(static_cast<size_t>(count) * 3, 0.0);
    const double golden = M_PI * (3.0 - std::sqrt(5.0));
    for (int index = 0; index < count; ++index) {
        const double y = 1.0 - 2.0 * (index + 0.5) / count;
        const double radius = std::sqrt(std::max(0.0, 1.0 - y * y));
        const double theta = golden * index;
        directions[static_cast<size_t>(index) * 3] = std::cos(theta) * radius;
        directions[static_cast<size_t>(index) * 3 + 1] = y;
        directions[static_cast<size_t>(index) * 3 + 2] = std::sin(theta) * radius;
    }
    return directions;
}

} // namespace

int ae_hoa_channel_count(int order) {
    if (order < 0 || order > 3) { return 0; }
    return (order + 1) * (order + 1);
}

void ae_hoa_eval_sh(int order, double azimuth_deg, double elevation_deg, double *out) {
    if (out == nullptr || order < 0 || order > 3) { return; }
    evalSN3DAtAngles(order, azimuth_deg, elevation_deg, out);
}

void ae_hoa_encode(int order, double azimuth_deg, double elevation_deg, double spread_deg, double *out) {
    const int channels = ae_hoa_channel_count(order);
    if (out == nullptr || channels == 0) { return; }
    evalSN3DAtAngles(order, azimuth_deg, elevation_deg, out);
    int index = 0;
    for (int degree = 0; degree <= order; ++degree) {
        const double weight = spreadWeight(degree, spread_deg);
        for (int m = 0; m < 2 * degree + 1; ++m) { out[index++] *= weight; }
    }
}

void ae_hoa_encode_frames(
    int order,
    double azimuth_deg,
    double elevation_deg,
    double spread_deg,
    const double *mono,
    double *const *sh_frames,
    int frames
) {
    const int channels = ae_hoa_channel_count(order);
    if (mono == nullptr || sh_frames == nullptr || channels == 0 || frames <= 0) { return; }
    double gains[16] = {0};
    ae_hoa_encode(order, azimuth_deg, elevation_deg, spread_deg, gains);
    for (int channel = 0; channel < channels; ++channel) {
        if (sh_frames[channel] == nullptr) { continue; }
        for (int frame = 0; frame < frames; ++frame) {
            sh_frames[channel][frame] = mono[frame] * gains[channel];
        }
    }
}

// ── Rotator ─────────────────────────────────────────────────────────────────

struct ae_hoa_rotator {
    int order = 1;
    int channels = 4;
    int directionCount = 0;
    std::vector<double> directions; // xyz
    std::vector<double> basis;      // K x C
    std::vector<double> pinv;       // C x K
    std::vector<double> scratch;    // C
};

ae_hoa_rotator *ae_hoa_rotator_create(int order) {
    const int channels = ae_hoa_channel_count(order);
    if (channels == 0) { return nullptr; }
    auto *rotator = new (std::nothrow) ae_hoa_rotator();
    if (rotator == nullptr) { return nullptr; }
    rotator->order = order;
    rotator->channels = channels;
    rotator->directionCount = std::max(512, channels * channels * 8);
    rotator->directions = fibonacciDirections(rotator->directionCount);
    rotator->basis.assign(static_cast<size_t>(rotator->directionCount) * channels, 0.0);
    for (int k = 0; k < rotator->directionCount; ++k) {
        evalSN3D(
            order,
            rotator->directions[static_cast<size_t>(k) * 3],
            rotator->directions[static_cast<size_t>(k) * 3 + 1],
            rotator->directions[static_cast<size_t>(k) * 3 + 2],
            &rotator->basis[static_cast<size_t>(k) * channels]);
    }
    rotator->pinv = pseudoInverse(rotator->basis, rotator->directionCount, channels);
    rotator->scratch.assign(static_cast<size_t>(channels), 0.0);
    return rotator;
}

void ae_hoa_rotator_destroy(ae_hoa_rotator *rotator) { delete rotator; }

void ae_hoa_rotate(
    ae_hoa_rotator *rotator,
    double yaw_deg,
    double pitch_deg,
    double roll_deg,
    const double *coefficients,
    double *rotated
) {
    if (rotator == nullptr || coefficients == nullptr || rotated == nullptr) { return; }
    const Mat3 matrix = rotationMatrix(yaw_deg, pitch_deg, roll_deg);
    const Mat3 inverse = transpose(matrix);
    const int channels = rotator->channels;
    const int count = rotator->directionCount;
    std::vector<double> values(static_cast<size_t>(count), 0.0);
    for (int k = 0; k < count; ++k) {
        const Vec3 original = {
            rotator->directions[static_cast<size_t>(k) * 3],
            rotator->directions[static_cast<size_t>(k) * 3 + 1],
            rotator->directions[static_cast<size_t>(k) * 3 + 2],
        };
        const Vec3 rotatedDirection = apply(inverse, original);
        double basis[16] = {0};
        evalSN3D(rotator->order, rotatedDirection.x, rotatedDirection.y, rotatedDirection.z, basis);
        double value = 0.0;
        for (int channel = 0; channel < channels; ++channel) { value += coefficients[channel] * basis[channel]; }
        values[static_cast<size_t>(k)] = value;
    }
    for (int channel = 0; channel < channels; ++channel) {
        double sum = 0.0;
        for (int k = 0; k < count; ++k) {
            sum += rotator->pinv[static_cast<size_t>(channel) * count + k] * values[static_cast<size_t>(k)];
        }
        rotated[channel] = sum;
    }
}

// ── AllRAD decoder ──────────────────────────────────────────────────────────

struct ae_allrad_decoder {
    int order = 1;
    int channels = 4;
    int speakerCount = 0;
    std::vector<double> matrix; // speaker x channel
};

double ae_allrad_max_re_weight(int order, int degree) {
    if (degree < 0 || degree > order || order < 0) { return 0.0; }
    const double angle = degToRad(137.9 / static_cast<double>(order + 1));
    const double x = std::cos(angle);
    switch (degree) {
    case 0: return 1.0;
    case 1: return x;
    case 2: return (3.0 * x * x - 1.0) * 0.5;
    case 3: return (5.0 * x * x * x - 3.0 * x) * 0.5;
    default: return 0.0;
    }
}

ae_allrad_decoder *ae_allrad_decoder_create(
    int order,
    const double *azimuths_deg,
    const double *elevations_deg,
    int speaker_count
) {
    const int channels = ae_hoa_channel_count(order);
    if (channels == 0 || azimuths_deg == nullptr || speaker_count <= 0 || speaker_count > 128) {
        return nullptr;
    }
    auto *decoder = new (std::nothrow) ae_allrad_decoder();
    if (decoder == nullptr) { return nullptr; }
    decoder->order = order;
    decoder->channels = channels;
    decoder->speakerCount = speaker_count;
    decoder->matrix.assign(static_cast<size_t>(speaker_count) * channels, 0.0);
    std::vector<double> weights(static_cast<size_t>(order + 1), 1.0);
    for (int degree = 0; degree <= order; ++degree) { weights[static_cast<size_t>(degree)] = ae_allrad_max_re_weight(order, degree); }
    for (int speaker = 0; speaker < speaker_count; ++speaker) {
        double basis[16] = {0};
        evalSN3DAtAngles(order, azimuths_deg[speaker], elevations_deg != nullptr ? elevations_deg[speaker] : 0.0, basis);
        int index = 0;
        for (int degree = 0; degree <= order; ++degree) {
            for (int m = 0; m < 2 * degree + 1; ++m) {
                decoder->matrix[static_cast<size_t>(speaker) * channels + index] = basis[index] * weights[static_cast<size_t>(degree)];
                ++index;
            }
        }
    }
    return decoder;
}

void ae_allrad_decoder_destroy(ae_allrad_decoder *decoder) { delete decoder; }

int ae_allrad_speaker_count(const ae_allrad_decoder *decoder) {
    return decoder == nullptr ? 0 : decoder->speakerCount;
}

void ae_allrad_decode(const ae_allrad_decoder *decoder, const double *coefficients, double *speakers) {
    if (decoder == nullptr || coefficients == nullptr || speakers == nullptr) { return; }
    for (int speaker = 0; speaker < decoder->speakerCount; ++speaker) {
        double sum = 0.0;
        for (int channel = 0; channel < decoder->channels; ++channel) {
            sum += decoder->matrix[static_cast<size_t>(speaker) * decoder->channels + channel]
                * coefficients[channel];
        }
        speakers[speaker] = sum;
    }
}

// ── Binaural ────────────────────────────────────────────────────────────────

namespace {

class SimpleFFT {
public:
    explicit SimpleFFT(int size) : size_(size), permutation_(size), twiddles_(size / 2) {
        int bits = 0;
        while ((1 << bits) < size_) { ++bits; }
        for (int index = 0; index < size_; ++index) {
            int reversed = 0;
            for (int bit = 0; bit < bits; ++bit) { reversed = (reversed << 1) | ((index >> bit) & 1); }
            permutation_[static_cast<size_t>(index)] = reversed;
        }
        for (int index = 0; index < size_ / 2; ++index) {
            const double angle = -2.0 * M_PI * static_cast<double>(index) / static_cast<double>(size_);
            twiddles_[static_cast<size_t>(index)] = std::complex<double>(std::cos(angle), std::sin(angle));
        }
    }

    int size() const { return size_; }

    void forward(std::vector<std::complex<double>> &data) const { transform(data, false); }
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

int nextPowerOfTwo(int value) {
    int size = 1;
    while (size < value) { size <<= 1; }
    return size;
}

} // namespace

struct ae_hoa_binaural {
    int order = 1;
    int channels = 4;
    int directionCount = 0;
    int hrirTaps = 0;
    int filterTaps = 0;
    std::vector<double> pinv;      // C x K
    std::vector<double> filters;   // ear (2) x C x filterTaps
    std::vector<std::vector<double>> historyL; // C x filterTaps
    std::vector<std::vector<double>> historyR;
    int historyIndex = 0;
};

ae_hoa_binaural *ae_hoa_binaural_create(
    int order,
    const double *azimuths_deg,
    const double *elevations_deg,
    const double *hrirs,
    int direction_count,
    int hrir_taps,
    int filter_taps
) {
    const int channels = ae_hoa_channel_count(order);
    if (channels == 0 || azimuths_deg == nullptr || hrirs == nullptr ||
        direction_count < channels || hrir_taps <= 0 || filter_taps <= 0 || filter_taps > 2048) {
        return nullptr;
    }
    auto *binaural = new (std::nothrow) ae_hoa_binaural();
    if (binaural == nullptr) { return nullptr; }
    binaural->order = order;
    binaural->channels = channels;
    binaural->directionCount = direction_count;
    binaural->hrirTaps = hrir_taps;
    binaural->filterTaps = filter_taps;

    std::vector<double> basis(static_cast<size_t>(direction_count) * channels, 0.0);
    for (int d = 0; d < direction_count; ++d) {
        evalSN3DAtAngles(order, azimuths_deg[d], elevations_deg != nullptr ? elevations_deg[d] : 0.0,
                         &basis[static_cast<size_t>(d) * channels]);
    }
    binaural->pinv = pseudoInverse(basis, direction_count, channels);

    const int fftSize = nextPowerOfTwo(std::max(hrir_taps, filter_taps) * 2);
    SimpleFFT fft(fftSize);
    binaural->filters.assign(static_cast<size_t>(2) * channels * filter_taps, 0.0);

    for (int ear = 0; ear < 2; ++ear) {
        std::vector<std::vector<std::complex<double>>> spectra(static_cast<size_t>(direction_count));
        for (int d = 0; d < direction_count; ++d) {
            std::vector<std::complex<double>> buffer(static_cast<size_t>(fftSize), {0.0, 0.0});
            for (int tap = 0; tap < hrir_taps; ++tap) {
                const double value = hrirs[(static_cast<size_t>(d) * 2 + ear) * hrir_taps + tap];
                buffer[static_cast<size_t>(tap)] = {value, 0.0};
            }
            fft.forward(buffer);
            spectra[static_cast<size_t>(d)] = std::move(buffer);
        }

        std::vector<std::vector<std::complex<double>>> channelFilters(
            static_cast<size_t>(channels),
            std::vector<std::complex<double>>(static_cast<size_t>(fftSize), {0.0, 0.0}));

        for (int bin = 0; bin < fftSize / 2; ++bin) {
            // Magnitude weighting approximates MagLS: at high frequencies only the magnitude is
            // matched, with the phase taken from the plain least-squares solution.
            std::vector<double> magnitude(static_cast<size_t>(direction_count), 0.0);
            std::vector<double> real(static_cast<size_t>(direction_count), 0.0);
            std::vector<double> imaginary(static_cast<size_t>(direction_count), 0.0);
            double maximumMagnitude = 1e-12;
            for (int d = 0; d < direction_count; ++d) {
                const auto value = spectra[static_cast<size_t>(d)][static_cast<size_t>(bin)];
                real[static_cast<size_t>(d)] = value.real();
                imaginary[static_cast<size_t>(d)] = value.imag();
                magnitude[static_cast<size_t>(d)] = std::abs(value);
                maximumMagnitude = std::max(maximumMagnitude, magnitude[static_cast<size_t>(d)]);
            }

            std::vector<double> solutionReal(static_cast<size_t>(channels), 0.0);
            std::vector<double> solutionImag(static_cast<size_t>(channels), 0.0);
            for (int c = 0; c < channels; ++c) {
                for (int d = 0; d < direction_count; ++d) {
                    const double weight = binaural->pinv[static_cast<size_t>(c) * direction_count + d];
                    solutionReal[static_cast<size_t>(c)] += weight * real[static_cast<size_t>(d)];
                    solutionImag[static_cast<size_t>(c)] += weight * imaginary[static_cast<size_t>(d)];
                }
            }

            const double frequency = static_cast<double>(bin) * 48000.0 / fftSize;
            if (frequency > 1500.0) {
                // Above 1.5 kHz, fit magnitude only and keep the least-squares phase (MagLS).
                for (int c = 0; c < channels; ++c) {
                    double sum = 0.0;
                    for (int d = 0; d < direction_count; ++d) {
                        sum += binaural->pinv[static_cast<size_t>(c) * direction_count + d]
                            * magnitude[static_cast<size_t>(d)];
                    }
                    const double phase = std::atan2(solutionImag[static_cast<size_t>(c)],
                                                    solutionReal[static_cast<size_t>(c)]);
                    solutionReal[static_cast<size_t>(c)] = sum * std::cos(phase);
                    solutionImag[static_cast<size_t>(c)] = sum * std::sin(phase);
                }
            }

            // Hermitian symmetry.
            for (int c = 0; c < channels; ++c) {
                channelFilters[static_cast<size_t>(c)][static_cast<size_t>(bin)] =
                    std::complex<double>(solutionReal[static_cast<size_t>(c)], solutionImag[static_cast<size_t>(c)]);
                const int mirror = fftSize - bin;
                if (mirror < fftSize) {
                    channelFilters[static_cast<size_t>(c)][static_cast<size_t>(mirror)] =
                        std::conj(channelFilters[static_cast<size_t>(c)][static_cast<size_t>(bin)]);
                }
            }
        }

        for (int c = 0; c < channels; ++c) {
            std::vector<std::complex<double>> time(fftSize);
            for (int index = 0; index < fftSize; ++index) {
                time[static_cast<size_t>(index)] = channelFilters[static_cast<size_t>(c)][static_cast<size_t>(index)];
            }
            fft.inverse(time);
            for (int tap = 0; tap < filter_taps; ++tap) {
                binaural->filters[(static_cast<size_t>(ear) * channels + c) * filter_taps + tap] =
                    time[static_cast<size_t>(tap)].real();
            }
        }
    }

    binaural->historyL.assign(static_cast<size_t>(channels), std::vector<double>(static_cast<size_t>(filter_taps), 0.0));
    binaural->historyR.assign(static_cast<size_t>(channels), std::vector<double>(static_cast<size_t>(filter_taps), 0.0));
    return binaural;
}

void ae_hoa_binaural_destroy(ae_hoa_binaural *binaural) { delete binaural; }

void ae_hoa_binaural_reset(ae_hoa_binaural *binaural) {
    if (binaural == nullptr) { return; }
    for (auto &history : binaural->historyL) { std::fill(history.begin(), history.end(), 0.0); }
    for (auto &history : binaural->historyR) { std::fill(history.begin(), history.end(), 0.0); }
    binaural->historyIndex = 0;
}

int ae_hoa_binaural_filter_taps(const ae_hoa_binaural *binaural) {
    return binaural == nullptr ? 0 : binaural->filterTaps;
}

void ae_hoa_binaural_render(
    ae_hoa_binaural *binaural,
    const double *const *sh_frames,
    double *left,
    double *right,
    int frames
) {
    if (binaural == nullptr || sh_frames == nullptr || left == nullptr || right == nullptr || frames <= 0) {
        return;
    }
    const int channels = binaural->channels;
    const int taps = binaural->filterTaps;
    for (int frame = 0; frame < frames; ++frame) {
        double sumL = 0.0;
        double sumR = 0.0;
        for (int c = 0; c < channels; ++c) {
            auto &historyL = binaural->historyL[static_cast<size_t>(c)];
            auto &historyR = binaural->historyR[static_cast<size_t>(c)];
            historyL[static_cast<size_t>(binaural->historyIndex)] = sh_frames[c] != nullptr ? sh_frames[c][frame] : 0.0;
            historyR[static_cast<size_t>(binaural->historyIndex)] = sh_frames[c] != nullptr ? sh_frames[c][frame] : 0.0;
            const double *filterL = &binaural->filters[(static_cast<size_t>(0) * channels + c) * taps];
            const double *filterR = &binaural->filters[(static_cast<size_t>(1) * channels + c) * taps];
            for (int tap = 0; tap < taps; ++tap) {
                const int slot = (binaural->historyIndex - tap + taps * 2) % taps;
                const double value = historyL[static_cast<size_t>(slot)];
                sumL += value * filterL[tap];
                sumR += value * filterR[tap];
            }
        }
        left[frame] = sumL;
        right[frame] = sumR;
        binaural->historyIndex = (binaural->historyIndex + 1) % taps;
    }
}
