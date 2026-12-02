// 61 · Polyphase resampler for the stems engine (group S, architect A1.3): Kaiser-windowed sinc (120 dB
// design, ≥ 100 dB measured), passband to 0.907 × the lower Nyquist frequency (20 kHz for 44.1 ↔ 48 kHz),
// stopband from the lower Nyquist frequency. Zero phase: output frame n is the band-limited signal at input
// time n × inRate / outRate, so nothing needs to be trimmed afterwards.
#include "GrillaStems.h"
#include <algorithm>
#include <climits>
#include <cmath>
#include <cstring>
#include <new>
#include <vector>

namespace {

const double kPi = 3.14159265358979323846;

double besselI0(double x) {
    double sum = 1, term = 1;
    for (int k = 1; k < 200; k++) {
        term *= (x / (2 * k)) * (x / (2 * k));
        sum += term;
        if (term < sum * 1e-17) break;
    }
    return sum;
}

int64_t gcd64(int64_t a, int64_t b) {
    while (b) { const int64_t t = a % b; a = b; b = t; }
    return a;
}

}  // namespace

struct LGResampler {
    int32_t inRate = 0, outRate = 0;
    int channels = 1;
    int64_t up = 1, down = 1;  // outRate / inRate = up / down
    int half = 0;              // taps on each side of the interpolation point
    std::vector<float> taps;   // [up][2 × half]
    std::vector<float> history;  // interleaved input frames from `base`
    int64_t base = 0;          // absolute index of history[0]
    int64_t received = 0;      // input frames so far
    int64_t produced = 0;      // output frames so far
    bool ended = false;

    float sample(int64_t frame, int channel) const {
        if (frame < 0 || frame >= received) return 0.f;
        return history[size_t(frame - base) * size_t(channels) + size_t(channel)];
    }
};

extern "C" {

LGResampler *lg_resampler_create(int32_t inRate, int32_t outRate, int32_t channels) {
    if (inRate < 8000 || inRate > 192000 || outRate < 8000 || outRate > 192000 || channels < 1 || channels > 2) return nullptr;
    LGResampler *r = new (std::nothrow) LGResampler();
    if (!r) return nullptr;
    try {
        r->inRate = inRate;
        r->outRate = outRate;
        const int64_t g = gcd64(inRate, outRate);
        r->up = outRate / g;
        r->down = inRate / g;
        r->channels = channels;
        const double nyquist = 0.5 * std::min(inRate, outRate);
        const double pass = 0.907 * nyquist, stop = nyquist;
        const double cutoff = 0.5 * (pass + stop);
        const double attenuation = 120.0;
        const double beta = 0.1102 * (attenuation - 8.7);
        const double transition = 2 * kPi * (stop - pass) / inRate;  // radians per input sample
        const int length = int(std::ceil((attenuation - 8) / (2.285 * transition))) + 1;
        r->half = std::max(4, (length + 1) / 2);
        const int width = 2 * r->half;
        r->taps.assign(size_t(r->up) * size_t(width), 0.f);
        const double normal = besselI0(beta);
        const double rate = 2 * cutoff / inRate;  // cutoff in cycles per input sample × 2
        for (int64_t p = 0; p < r->up; p++) {
            const double phase = double(p) / double(r->up);
            for (int m = 0; m < width; m++) {
                // Tap m multiplies input frame (centre − half + 1 + m); u is its distance from the point.
                const double u = phase - double(m - r->half + 1);
                const double x = kPi * rate * u;
                const double sinc = std::fabs(x) < 1e-12 ? 1.0 : std::sin(x) / x;
                const double ratio = u / double(r->half);
                const double window = std::fabs(ratio) >= 1 ? 0.0 : besselI0(beta * std::sqrt(1 - ratio * ratio)) / normal;
                r->taps[size_t(p) * size_t(width) + size_t(m)] = float(rate * sinc * window);
            }
        }
    } catch (...) {
        delete r;
        return nullptr;
    }
    return r;
}

int lg_resampler_process(LGResampler *r, const float *in, int32_t frames, float *out, int32_t capacity) {
    if (!r || frames < 0 || capacity < 0 || (frames > 0 && !in) || (capacity > 0 && !out)) return LG_STEMS_ERROR_ARGUMENT;
    const bool ending = !in && frames == 0;
    if (r->ended && !ending) return LG_STEMS_ERROR_ARGUMENT;
    // How many outputs this call makes, before consuming anything.
    const int64_t available = r->received + frames;
    int64_t target;
    if (ending) {
        target = (r->received * r->up + r->down - 1) / r->down;
    } else {
        const int64_t last = available - 1 - r->half;
        target = last < 0 ? 0 : ((last + 1) * r->up + r->down - 1) / r->down;
    }
    const int64_t count = std::max<int64_t>(0, target - r->produced);
    if (count > capacity) return LG_STEMS_ERROR_CAPACITY;
    try {
        if (frames > 0) r->history.insert(r->history.end(), in, in + size_t(frames) * size_t(r->channels));
    } catch (...) {
        return LG_STEMS_ERROR_ARGUMENT;
    }
    r->received = available;
    if (ending) r->ended = true;
    const int width = 2 * r->half;
    for (int64_t k = 0; k < count; k++) {
        const int64_t n = r->produced + k;
        const int64_t position = n * r->down;
        const int64_t centre = position / r->up;
        const int64_t phase = position % r->up;
        const float *taps = r->taps.data() + size_t(phase) * size_t(width);
        const int64_t first = centre - r->half + 1;
        // Even and odd taps in two sums, in the same order on both paths (width is even).
        for (int c = 0; c < r->channels; c++) {
            float a = 0, b = 0;
            const bool inside = first >= r->base && first + width <= r->received;
            if (inside) {
                const float *x = r->history.data() + size_t(first - r->base) * size_t(r->channels) + size_t(c);
                for (int m = 0; m < width; m += 2) {
                    a += taps[m] * x[size_t(m) * size_t(r->channels)];
                    b += taps[m + 1] * x[size_t(m + 1) * size_t(r->channels)];
                }
            } else {
                for (int m = 0; m < width; m += 2) {
                    a += taps[m] * r->sample(first + m, c);
                    b += taps[m + 1] * r->sample(first + m + 1, c);
                }
            }
            out[size_t(k) * size_t(r->channels) + size_t(c)] = a + b;
        }
    }
    r->produced += count;
    // Drop input no later output needs.
    const int64_t need = (r->produced * r->down) / r->up - r->half + 1;
    if (need > r->base) {
        const int64_t drop = std::min<int64_t>(need - r->base, r->received - r->base);
        if (drop > 0) {
            r->history.erase(r->history.begin(), r->history.begin() + std::ptrdiff_t(drop * r->channels));
            r->base += drop;
        }
    }
    return int(count);
}

void lg_resampler_destroy(LGResampler *r) { delete r; }

namespace {
struct ResamplerState {
    char magic[4];
    int32_t version, inRate, outRate, channels, ended;
    int64_t received, produced, base, frames;
};
}  // namespace

int32_t lg_resampler_save(const LGResampler *r, void *state, int32_t capacity) {
    if (!r) return LG_STEMS_ERROR_ARGUMENT;
    const int64_t frames = int64_t(r->history.size()) / r->channels;
    const int64_t bytes = int64_t(sizeof(ResamplerState)) + int64_t(r->history.size()) * int64_t(sizeof(float));
    if (bytes > INT32_MAX) return LG_STEMS_ERROR_ARGUMENT;
    if (!state) return int32_t(bytes);
    if (capacity < bytes) return LG_STEMS_ERROR_CAPACITY;
    ResamplerState header{};
    std::memcpy(header.magic, "LGRS", 4);
    header.version = 1;
    header.inRate = r->inRate;
    header.outRate = r->outRate;
    header.channels = r->channels;
    header.ended = r->ended ? 1 : 0;
    header.received = r->received;
    header.produced = r->produced;
    header.base = r->base;
    header.frames = frames;
    std::memcpy(state, &header, sizeof header);
    if (!r->history.empty()) std::memcpy(static_cast<uint8_t *>(state) + sizeof header, r->history.data(), r->history.size() * sizeof(float));
    return int32_t(bytes);
}

LGResampler *lg_resampler_restore(const void *state, int32_t bytes) {
    if (!state || bytes < int32_t(sizeof(ResamplerState))) return nullptr;
    ResamplerState header{};
    std::memcpy(&header, state, sizeof header);
    if (std::memcmp(header.magic, "LGRS", 4) != 0 || header.version != 1 || header.frames < 0 ||
        int64_t(bytes) != int64_t(sizeof header) + header.frames * header.channels * int64_t(sizeof(float)))
        return nullptr;
    LGResampler *r = lg_resampler_create(header.inRate, header.outRate, header.channels);
    if (!r) return nullptr;
    if (header.base < 0 || header.received < header.base || header.base + header.frames != header.received || header.produced < 0) {
        delete r;
        return nullptr;
    }
    try {
        const float *values = reinterpret_cast<const float *>(static_cast<const uint8_t *>(state) + sizeof header);
        r->history.assign(values, values + size_t(header.frames) * size_t(header.channels));
    } catch (...) {
        delete r;
        return nullptr;
    }
    r->received = header.received;
    r->produced = header.produced;
    r->base = header.base;
    r->ended = header.ended != 0;
    return r;
}

}  // extern "C"
