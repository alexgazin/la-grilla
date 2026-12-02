// 60 · Step-0 checks: group K extends this file into the full take_file test (CAF mono and stereo,
// Int24/Float32, LE/BE, header bounds, damaged files refused, streaming sha equals lg_sha256).
// Step 0 checks what it implemented: the streaming SHA-256 equals lg_sha256 for any chunking, the
// Float32 render writer produces a file lg_take_check reads back with the digest of its bytes, and
// damaged headers are refused.
#include "GrillaTake.h"
#include <cassert>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <algorithm>
#include <string>
#include <vector>

static std::vector<uint8_t> readAll(const std::string &path) {
    std::vector<uint8_t> bytes;
    FILE *file = std::fopen(path.c_str(), "rb");
    if (!file) return bytes;
    uint8_t buffer[4096];
    size_t count;
    while ((count = std::fread(buffer, 1, sizeof buffer, file)) > 0) bytes.insert(bytes.end(), buffer, buffer + count);
    std::fclose(file);
    return bytes;
}

static void writeAll(const std::string &path, const std::vector<uint8_t> &bytes) {
    FILE *file = std::fopen(path.c_str(), "wb");
    assert(file);
    std::fwrite(bytes.data(), 1, bytes.size(), file);
    std::fclose(file);
}

int main() {
    // Streaming SHA-256 against the one-shot digest, for lengths around the block edges and odd chunks.
    for (int length : {0, 1, 55, 56, 63, 64, 65, 127, 128, 1000, 70000}) {
        std::vector<uint8_t> data(static_cast<size_t>(length));
        for (int i = 0; i < length; i++) data[size_t(i)] = uint8_t((i * 131 + 7) & 0xFF);
        char whole[65], streamed[65];
        assert(lg_sha256(data.data(), length, whole) == 1);
        for (int chunk : {1, 7, 64, 100, 4096}) {
            LGSha256 *hash = lg_sha256_begin();
            assert(hash);
            for (int at = 0; at < length; at += chunk) assert(lg_sha256_update(hash, data.data() + at, std::min(chunk, length - at)) == 1);
            assert(lg_sha256_end(hash, streamed) == 1);
            assert(std::strcmp(whole, streamed) == 0);
        }
    }
    char empty[65];
    LGSha256 *hash = lg_sha256_begin();
    assert(lg_sha256_end(hash, empty) == 1 && std::strcmp(empty, "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855") == 0);
    assert(lg_sha256_update(nullptr, nullptr, 0) == 0 && lg_sha256_end(nullptr, empty) == 0);

    // A stereo Float32 render through the writer reads back with lg_take_check and hashes to its bytes.
    const char *folder = std::getenv("TMPDIR");
    const std::string path = std::string(folder && *folder ? folder : "/tmp") + "/grilla-take-file-test-" + std::to_string(std::rand()) + ".caf";
    LGTakeWriter *writer = lg_take_write_begin(path.c_str(), 48000, 2);
    assert(writer);
    std::vector<float> block(2 * 1000);
    for (int pass = 0; pass < 5; pass++) {
        for (int i = 0; i < 1000; i++) { block[size_t(2 * i)] = float(std::sin((pass * 1000 + i) * 0.01)); block[size_t(2 * i + 1)] = -block[size_t(2 * i)]; }
        assert(lg_take_write(writer, block.data(), 1000) == 1);
    }
    char digest[65];
    assert(lg_take_write_end(writer, digest) == 1);
    LGTakeInfo info{};
    assert(lg_take_check(path.c_str(), &info) == 1);
    assert(info.rate == 48000 && info.channels == 2 && info.bits == 32 && info.isFloat == 1 && info.bigEndian == 0 && info.frames == 5000);
    const auto bytes = readAll(path);
    assert(int64_t(bytes.size()) == info.dataOffset + 5000 * 8);
    char direct[65];
    assert(lg_sha256(bytes.data(), int32_t(bytes.size()), direct) == 1 && std::strcmp(direct, digest) == 0);
    float first; std::memcpy(&first, bytes.data() + info.dataOffset + 8 * 1, 4);
    assert(std::fabs(first - float(std::sin(0.01))) < 1e-7f);
    LGTakeFile *take = lg_take_open(path.c_str(), nullptr);
    assert(take);
    lg_take_close(take);

    // Damaged files: a wrong magic, a truncated data chunk, three channels.
    auto broken = bytes; broken[0] = 'x'; writeAll(path, broken); assert(lg_take_check(path.c_str(), &info) == 0);
    broken = bytes; broken.resize(60); writeAll(path, broken); assert(lg_take_check(path.c_str(), &info) == 0);
    broken = bytes; broken[8 + 12 + 27] = 3; writeAll(path, broken); assert(lg_take_check(path.c_str(), &info) == 0);
    std::remove(path.c_str());
    assert(lg_take_check(path.c_str(), &info) == 0 && !lg_take_open(path.c_str(), nullptr));
    assert(!lg_take_write_begin(path.c_str(), 48000, 3) && !lg_take_write_begin(nullptr, 48000, 1));
    writer = lg_take_write_begin(path.c_str(), 44100, 1);
    lg_take_write_cancel(writer);
    assert(lg_take_check(path.c_str(), &info) == 0);
    std::printf("take_file: step-0 checks (streaming SHA-256 = lg_sha256; Float32 writer read back by lg_take_check; damaged headers refused) until group K lands\n");
}
