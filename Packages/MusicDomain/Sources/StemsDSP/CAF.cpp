// 61 · Int16 CAF writer for stems (group S, architect A1.3): LPCM, little-endian, interleaved, the layout build
// 60's take reader parses (TakeFile.cpp). TPDF dither from a hash of (frame, channel), so the bytes depend only
// on the samples and their position: a file resumed after a checkpoint is identical to one written in one go.
#include "GrillaStems.h"
#include "Tensor.hpp"
#include <algorithm>
#include <cmath>
#include <cstring>
#include <fcntl.h>
#include <new>
#include <sys/stat.h>
#include <unistd.h>

namespace {

const int64_t kHeaderBytes = 68;  // caff header 8 + desc chunk 12 + 32 + data chunk 12 + edit count 4

void putBig(uint8_t *p, uint64_t value, int bytes) {
    for (int i = 0; i < bytes; i++) p[i] = uint8_t(value >> (8 * (bytes - 1 - i)));
}

void makeHeader(uint8_t header[kHeaderBytes], int32_t rate, int32_t channels, int64_t frames) {
    std::memset(header, 0, kHeaderBytes);
    std::memcpy(header, "caff", 4);
    putBig(header + 4, 1, 2);
    std::memcpy(header + 8, "desc", 4);
    putBig(header + 12, 32, 8);
    const double value = double(rate);
    uint64_t bits;
    std::memcpy(&bits, &value, 8);
    putBig(header + 20, bits, 8);
    std::memcpy(header + 28, "lpcm", 4);
    putBig(header + 32, 2, 4);  // kCAFLinearPCMFormatFlagIsLittleEndian; signed integer
    putBig(header + 36, uint64_t(2 * channels), 4);
    putBig(header + 40, 1, 4);
    putBig(header + 44, uint64_t(channels), 4);
    putBig(header + 48, 16, 4);
    std::memcpy(header + 52, "data", 4);
    putBig(header + 56, uint64_t(4 + frames * 2 * channels), 8);
    // edit count (4 bytes) stays 0
}

uint32_t mix32(uint32_t x) {
    x ^= x >> 16;
    x *= 0x7FEB352Du;
    x ^= x >> 15;
    x *= 0x846CA68Bu;
    x ^= x >> 16;
    return x;
}

// Uniform in [0, 1) from the frame, channel and draw.
float uniform(int64_t frame, int channel, int draw) {
    const uint32_t key = mix32(uint32_t(frame) ^ mix32(uint32_t(uint64_t(frame) >> 32) + 0x9E3779B9u * uint32_t(channel * 2 + draw + 1)));
    return float(key >> 8) * (1.0f / 16777216.0f);
}

bool writeAt(int descriptor, int64_t offset, const void *data, size_t bytes) {
    const uint8_t *cursor = static_cast<const uint8_t *>(data);
    while (bytes > 0) {
        const ssize_t wrote = pwrite(descriptor, cursor, bytes, off_t(offset));
        if (wrote <= 0) return false;
        cursor += wrote;
        offset += wrote;
        bytes -= size_t(wrote);
    }
    return true;
}

bool readAt(int descriptor, int64_t offset, void *data, size_t bytes) {
    uint8_t *cursor = static_cast<uint8_t *>(data);
    while (bytes > 0) {
        const ssize_t got = pread(descriptor, cursor, bytes, off_t(offset));
        if (got <= 0) return false;
        cursor += got;
        offset += got;
        bytes -= size_t(got);
    }
    return true;
}

}  // namespace

struct LGCAFWriter {
    int descriptor = -1;
    int32_t rate = 48000, channels = 2;
    int64_t frames = 0;
    bool failed = false;

    bool patchSize() {
        uint8_t size[8];
        putBig(size, uint64_t(4 + frames * 2 * channels), 8);
        return writeAt(descriptor, 56, size, 8);
    }
};

extern "C" {

LGCAFWriter *lg_caf_create(const char *path, int32_t rate, int32_t channels) {
    if (!path || !*path || rate < 8000 || rate > 192000 || channels < 1 || channels > 2) return nullptr;
    LGCAFWriter *w = new (std::nothrow) LGCAFWriter();
    if (!w) return nullptr;
    w->rate = rate;
    w->channels = channels;
    w->descriptor = ::open(path, O_RDWR | O_CREAT | O_TRUNC | O_CLOEXEC, 0644);
    uint8_t header[kHeaderBytes];
    makeHeader(header, rate, channels, 0);
    if (w->descriptor < 0 || !writeAt(w->descriptor, 0, header, kHeaderBytes) || fsync(w->descriptor) != 0) {
        if (w->descriptor >= 0) ::close(w->descriptor);
        delete w;
        return nullptr;
    }
    return w;
}

LGCAFWriter *lg_caf_resume(const char *path, int32_t rate, int32_t channels, int64_t frames) {
    if (!path || !*path || rate < 8000 || rate > 192000 || channels < 1 || channels > 2 || frames < 0) return nullptr;
    const int descriptor = ::open(path, O_RDWR | O_CLOEXEC);
    if (descriptor < 0) return nullptr;
    uint8_t found[kHeaderBytes], expected[kHeaderBytes];
    makeHeader(expected, rate, channels, 0);
    struct stat info {};
    const int64_t bytes = kHeaderBytes + frames * 2 * channels;
    // Our own header, whatever data size it recorded, and at least `frames` frames on disk.
    const bool ours = fstat(descriptor, &info) == 0 && int64_t(info.st_size) >= bytes && readAt(descriptor, 0, found, kHeaderBytes) &&
                      std::memcmp(found, expected, 56) == 0 && std::memcmp(found + 64, expected + 64, 4) == 0;
    if (!ours || ftruncate(descriptor, off_t(bytes)) != 0) {
        ::close(descriptor);
        return nullptr;
    }
    LGCAFWriter *w = new (std::nothrow) LGCAFWriter();
    if (!w) { ::close(descriptor); return nullptr; }
    w->descriptor = descriptor;
    w->rate = rate;
    w->channels = channels;
    w->frames = frames;
    if (!w->patchSize() || fsync(descriptor) != 0) {
        ::close(descriptor);
        delete w;
        return nullptr;
    }
    return w;
}

int lg_caf_append(LGCAFWriter *w, const float *interleaved, int32_t frames) {
    if (!w || w->failed || frames < 0 || (frames > 0 && !interleaved)) return 0;
    if (frames == 0) return 1;
    uint8_t buffer[8192];
    const int perChunk = int(sizeof buffer) / (2 * w->channels);
    for (int32_t start = 0; start < frames; start += perChunk) {
        const int count = std::min<int32_t>(perChunk, frames - start);
        for (int n = 0; n < count; n++) {
            const int64_t frame = w->frames + start + n;
            for (int c = 0; c < w->channels; c++) {
                float x = interleaved[size_t(start + n) * size_t(w->channels) + size_t(c)];
                if (!std::isfinite(x)) x = 0.f;
                const float dither = uniform(frame, c, 0) + uniform(frame, c, 1) - 1.0f;  // TPDF, ±1 LSB
                const float scaled = x * 32768.0f + dither;
                const float rounded = std::floor(scaled + 0.5f);
                const int value = rounded > 32767.f ? 32767 : rounded < -32768.f ? -32768 : int(rounded);
                const uint16_t word = uint16_t(int16_t(value));
                uint8_t *p = buffer + (size_t(n) * size_t(w->channels) + size_t(c)) * 2;
                p[0] = uint8_t(word & 0xFF);
                p[1] = uint8_t(word >> 8);
            }
        }
        const int64_t offset = kHeaderBytes + (w->frames + start) * 2 * w->channels;
        if (!writeAt(w->descriptor, offset, buffer, size_t(count) * 2 * size_t(w->channels))) { w->failed = true; return 0; }
    }
    w->frames += frames;
    if (!w->patchSize() || fsync(w->descriptor) != 0) { w->failed = true; return 0; }
    return 1;
}

int lg_caf_close(LGCAFWriter *w, char sha256Hex[65]) {
    if (!w) return 0;
    bool ok = !w->failed && w->patchSize() && fsync(w->descriptor) == 0;
    if (ok && sha256Hex) {
        lgstems::SHA256 hash;
        uint8_t buffer[65536];
        const int64_t total = kHeaderBytes + w->frames * 2 * w->channels;
        for (int64_t at = 0; ok && at < total; at += int64_t(sizeof buffer)) {
            const size_t bytes = size_t(std::min<int64_t>(int64_t(sizeof buffer), total - at));
            ok = readAt(w->descriptor, at, buffer, bytes);
            hash.update(buffer, bytes);
        }
        uint8_t digest[32];
        hash.finish(digest);
        lgstems::hexDigest(digest, sha256Hex);
    }
    if (::close(w->descriptor) != 0) ok = false;
    delete w;
    return ok ? 1 : 0;
}

}  // extern "C"
