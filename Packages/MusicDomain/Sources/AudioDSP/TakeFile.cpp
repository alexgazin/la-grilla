// Bit-identical arithmetic on every platform (Linux tests, macOS, iPhone): no fused multiply-add contraction,
// which arm64 clang otherwise applies (audio_lanes and basic_pitch differed on Apple silicon).
#if defined(__clang__)
#pragma clang fp contract(off)
#endif
// 60 · Take files (GrillaTake.h, group K): the CAF header check, read-only handles and the Float32
// render writer. Control and worker threads only; the take stream slots that read the handles live in
// StreamEngine.cpp (the reader) and GrillaKernel.cpp (lg_take_stream_config and the audio side).
#include "GrillaTake.h"
#include "StreamEngine.hpp"
#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <new>
#include <string>
#include <cerrno>
#include <fcntl.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <unistd.h>

namespace {
constexpr int64_t MaxTakeFrames = int64_t(192000) * 601;

uint64_t bigEndian(const uint8_t *bytes, int count) { uint64_t value = 0; for (int i = 0; i < count; i++) value = (value << 8) | bytes[i]; return value; }
void putBigEndian(uint8_t *bytes, uint64_t value, int count) { for (int i = count - 1; i >= 0; i--) { bytes[i] = uint8_t(value & 0xFF); value >>= 8; } }

bool seekTo(FILE *file, int64_t position) { return fseeko(file, off_t(position), SEEK_SET) == 0; }

// pread exactly `count` bytes at `offset`.
bool readAt(int descriptor, int64_t offset, void *target, size_t count) {
    auto *cursor = static_cast<unsigned char *>(target);
    while (count > 0) {
        const ssize_t got = pread(descriptor, cursor, count, off_t(offset));
        if (got < 0) { if (errno == EINTR) continue; return false; }
        if (got == 0) return false;
        cursor += got; count -= size_t(got); offset += got;
    }
    return true;
}

int openReadOnly(const char *path) {
    int flags = O_RDONLY;
#ifdef O_CLOEXEC
    flags |= O_CLOEXEC;
#endif
    const int descriptor = open(path, flags);
    if (descriptor < 0) return -1;
    struct stat info {};
    if (fstat(descriptor, &info) != 0 || !S_ISREG(info.st_mode)) { close(descriptor); return -1; }
    return descriptor;
}

// Reads the chunk table of an open CAF: the format (desc) and where the samples (data) are.
bool readHeader(int descriptor, LGTakeInfo &info) {
    uint8_t head[8];
    if (!readAt(descriptor, 0, head, 8) || std::memcmp(head, "caff", 4) != 0 || bigEndian(head + 4, 2) != 1) return false;
    struct stat status {};
    if (fstat(descriptor, &status) != 0) return false;
    const int64_t size = int64_t(status.st_size);
    if (size < 8) return false;
    int64_t cursor = 8, dataStart = -1, dataBytes = -1;
    bool format = false;
    int32_t bytesPerFrame = 0;
    for (int step = 0; step < 64 && cursor + 12 <= size; step++) {
        uint8_t chunk[12];
        if (!readAt(descriptor, cursor, chunk, 12)) return false;
        const uint64_t raw = bigEndian(chunk + 4, 8);
        const bool data = std::memcmp(chunk, "data", 4) == 0;
        const int64_t available = size - cursor - 12;
        const int64_t length = (raw == UINT64_MAX && data) ? available : int64_t(raw);
        if (raw > uint64_t(INT64_MAX) && !(raw == UINT64_MAX && data)) return false;
        if (length < 0 || length > available) return false;
        if (std::memcmp(chunk, "desc", 4) == 0) {
            uint8_t desc[32];
            if (length != 32 || !readAt(descriptor, cursor + 12, desc, 32)) return false;
            uint64_t rateBits = bigEndian(desc, 8);
            double rate; std::memcpy(&rate, &rateBits, 8);
            const uint64_t flags = bigEndian(desc + 12, 4), packet = bigEndian(desc + 16, 4), framesPerPacket = bigEndian(desc + 20, 4);
            const uint64_t channels = bigEndian(desc + 24, 4), bits = bigEndian(desc + 28, 4);
            const bool isFloat = (flags & 1) != 0;
            if (std::memcmp(desc + 8, "lpcm", 4) != 0 || !std::isfinite(rate) || rate < 8000 || rate > 192000 || std::fabs(rate - std::round(rate)) > 1e-6) return false;
            if (framesPerPacket != 1 || channels < 1 || channels > 2 || (bits != 16 && bits != 24 && bits != 32) || (isFloat && bits != 32)) return false;
            if (packet != channels * bits / 8 || (flags & ~uint64_t(3)) != 0) return false;
            info.rate = int32_t(std::lround(rate)); info.channels = int32_t(channels); info.bits = int32_t(bits);
            info.isFloat = isFloat ? 1 : 0; info.bigEndian = (flags & 2) ? 0 : 1;
            bytesPerFrame = int32_t(packet); format = true;
        } else if (data) {
            if (length < 4) return false;
            dataStart = cursor + 12 + 4; dataBytes = length - 4;
        }
        cursor += 12 + length;
    }
    if (!format || dataStart < 0 || bytesPerFrame <= 0) return false;
    info.frames = dataBytes / bytesPerFrame;
    info.dataOffset = dataStart;
    return info.frames > 0 && info.frames <= MaxTakeFrames;
}
}

int lg_take_check(const char *path, LGTakeInfo *info) {
    if (!path) return 0;
    const int descriptor = openReadOnly(path);
    if (descriptor < 0) return 0;
    LGTakeInfo found{};
    const bool ok = readHeader(descriptor, found);
    close(descriptor);
    if (!ok) return 0;
    if (info) *info = found;
    return 1;
}

LGTakeFile *lg_take_open(const char *path, LGTakeInfo *info) {
    if (!path) return nullptr;
    const int descriptor = openReadOnly(path);
    if (descriptor < 0) return nullptr;
    LGTakeInfo found{};
    if (!readHeader(descriptor, found)) { close(descriptor); return nullptr; }
    auto *take = new (std::nothrow) LGTakeFile();
    if (!take) { close(descriptor); return nullptr; }
    take->descriptor = descriptor; take->info = found;
    if (info) *info = found;
    return take;
}

void lg_take_close(LGTakeFile *take) {
    if (take && take->references.fetch_sub(1, std::memory_order_acq_rel) == 1) { if (take->descriptor >= 0) close(take->descriptor); delete take; }
}

struct LGTakeWriter { FILE *file = nullptr; std::string path, partial; int32_t channels = 1; int64_t frames = 0; bool failed = false; };

LGTakeWriter *lg_take_write_begin(const char *path, int32_t rate, int32_t channels) {
    if (!path || !*path || rate < 8000 || rate > 192000 || channels < 1 || channels > 2) return nullptr;
    auto *writer = new (std::nothrow) LGTakeWriter();
    if (!writer) return nullptr;
    try { writer->path = path; writer->partial = writer->path + ".partial"; } catch (...) { delete writer; return nullptr; }
    writer->channels = channels;
    writer->file = std::fopen(writer->partial.c_str(), "wb");
    if (!writer->file) { delete writer; return nullptr; }
    // "caff" v1, desc (Float32 little-endian, packed, interleaved), data with its size patched by end.
    uint8_t header[68] = {};
    std::memcpy(header, "caff", 4); putBigEndian(header + 4, 1, 2);
    std::memcpy(header + 8, "desc", 4); putBigEndian(header + 12, 32, 8);
    const double value = double(rate); uint64_t bits; std::memcpy(&bits, &value, 8); putBigEndian(header + 20, bits, 8);
    std::memcpy(header + 28, "lpcm", 4); putBigEndian(header + 32, 3, 4); putBigEndian(header + 36, uint64_t(4 * channels), 4);
    putBigEndian(header + 40, 1, 4); putBigEndian(header + 44, uint64_t(channels), 4); putBigEndian(header + 48, 32, 4);
    std::memcpy(header + 52, "data", 4); putBigEndian(header + 56, 4, 8);
    if (std::fwrite(header, 1, sizeof header, writer->file) != sizeof header) { lg_take_write_cancel(writer); return nullptr; }
    return writer;
}

int lg_take_write(LGTakeWriter *writer, const float *interleaved, int32_t frames) {
    if (!writer || writer->failed || frames < 0 || (frames > 0 && !interleaved)) return 0;
    if (writer->frames + frames > MaxTakeFrames) { writer->failed = true; return 0; }
    uint8_t buffer[4096];
    const int64_t samples = int64_t(frames) * writer->channels;
    for (int64_t start = 0; start < samples; start += 1024) {
        const int64_t count = std::min<int64_t>(1024, samples - start);
        for (int64_t i = 0; i < count; i++) {
            const float sample = std::isfinite(interleaved[start + i]) ? interleaved[start + i] : 0.f;
            uint32_t word; std::memcpy(&word, &sample, 4);
            for (int b = 0; b < 4; b++) buffer[i * 4 + b] = uint8_t((word >> (8 * b)) & 0xFF);
        }
        if (std::fwrite(buffer, 4, size_t(count), writer->file) != size_t(count)) { writer->failed = true; return 0; }
    }
    writer->frames += frames;
    return 1;
}

int lg_take_write_end(LGTakeWriter *writer, char sha256Hex[65]) {
    if (!writer) return 0;
    bool ok = !writer->failed && writer->frames > 0;
    if (ok) {
        uint8_t size[8]; putBigEndian(size, uint64_t(4 + writer->frames * writer->channels * 4), 8);
        ok = std::fflush(writer->file) == 0 && seekTo(writer->file, 56) && std::fwrite(size, 1, 8, writer->file) == 8 && std::fflush(writer->file) == 0;
    }
    if (std::fclose(writer->file) != 0) ok = false;
    writer->file = nullptr;
    if (ok && sha256Hex) {
        FILE *file = std::fopen(writer->partial.c_str(), "rb");
        LGSha256 *hash = file ? lg_sha256_begin() : nullptr;
        ok = hash != nullptr;
        uint8_t buffer[65536];
        while (ok) {
            const size_t count = std::fread(buffer, 1, sizeof buffer, file);
            if (count > 0) ok = lg_sha256_update(hash, buffer, int32_t(count)) == 1;
            if (count < sizeof buffer) { ok = ok && !std::ferror(file); break; }
        }
        if (hash) ok = lg_sha256_end(hash, sha256Hex) == 1 && ok;
        if (file) std::fclose(file);
    }
    if (ok) ok = std::rename(writer->partial.c_str(), writer->path.c_str()) == 0;
    if (!ok) std::remove(writer->partial.c_str());
    delete writer;
    return ok ? 1 : 0;
}

void lg_take_write_cancel(LGTakeWriter *writer) {
    if (!writer) return;
    if (writer->file) std::fclose(writer->file);
    std::remove(writer->partial.c_str());
    delete writer;
}
