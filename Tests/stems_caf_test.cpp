// 61 · Stems CAF writer (group S): the header build 60's take reader accepts (caff v1, lpcm, little-endian Int16,
// packed stereo, the data size patched), samples within the TPDF dither of x × 32768, the dither's statistics on
// silence, clipping and NaN, the sha256 of the file's bytes, the same bytes for any chunking and for a file
// resumed (and cut back) at a frame count, and refusals for files that are not ours.
#include "GrillaStems.h"
#include "Tensor.hpp"
#include "stems_test_support.hpp"
#include <cstring>
#include <fstream>
#include <iterator>
#include <unistd.h>

using namespace stemstest;

namespace {

std::vector<uint8_t> readFile(const std::string &path) {
    std::ifstream in(path, std::ios::binary);
    return std::vector<uint8_t>((std::istreambuf_iterator<char>(in)), std::istreambuf_iterator<char>());
}

uint64_t big(const uint8_t *p, int bytes) {
    uint64_t v = 0;
    for (int i = 0; i < bytes; i++) v = v << 8 | p[i];
    return v;
}

std::string write(const std::string &path, const std::vector<float> &x, int channels, const std::vector<int> &chunks) {
    LGCAFWriter *w = lg_caf_create(path.c_str(), 48000, channels);
    CHECK(w != nullptr, "create");
    const int64_t frames = int64_t(x.size()) / channels;
    int64_t at = 0;
    size_t which = 0;
    while (at < frames) {
        const int64_t step = std::min<int64_t>(chunks.empty() ? frames : chunks[which++ % chunks.size()], frames - at);
        CHECK(lg_caf_append(w, x.data() + size_t(at * channels), int32_t(step)) == 1, "append");
        at += step;
    }
    char sha[65] = {0};
    CHECK(lg_caf_close(w, sha) == 1, "close");
    return sha;
}

}  // namespace

int main() {
    const char *base = std::getenv("TMPDIR");
    std::string pattern = std::string(base && *base ? base : "/tmp") + "/stems-caf.XXXXXX";
    std::vector<char> buffer(pattern.begin(), pattern.end());
    buffer.push_back(0);
    if (!mkdtemp(buffer.data())) return 1;
    const std::string dir = buffer.data(), path = dir + "/a.caf", other = dir + "/b.caf";
    const int64_t frames = 48000;
    std::vector<float> x(size_t(2 * frames));
    for (int64_t n = 0; n < frames; n++) {
        x[size_t(2 * n)] = float(0.5 * std::sin(0.01 * double(n)));
        x[size_t(2 * n + 1)] = float(0.25 * std::sin(0.037 * double(n)));
    }
    const std::string sha = write(path, x, 2, {});
    const std::vector<uint8_t> file = readFile(path);
    // Header (as TakeFile.cpp parses it).
    CHECK(file.size() == size_t(68 + frames * 4), "file size %zu", file.size());
    CHECK(std::memcmp(file.data(), "caff", 4) == 0 && big(&file[4], 2) == 1 && std::memcmp(&file[8], "desc", 4) == 0 && big(&file[12], 8) == 32, "caff/desc");
    uint64_t rateBits = big(&file[20], 8);
    double rate;
    std::memcpy(&rate, &rateBits, 8);
    CHECK(rate == 48000 && std::memcmp(&file[28], "lpcm", 4) == 0 && big(&file[32], 4) == 2 && big(&file[36], 4) == 4 && big(&file[40], 4) == 1 &&
              big(&file[44], 4) == 2 && big(&file[48], 4) == 16,
          "desc fields");
    CHECK(std::memcmp(&file[52], "data", 4) == 0 && big(&file[56], 8) == uint64_t(4 + frames * 4), "data chunk size");
    // Samples within dither of x × 32768.
    double worst = 0;
    for (int64_t i = 0; i < 2 * frames; i++) {
        const int16_t q = int16_t(uint16_t(file[size_t(68 + 2 * i)]) | uint16_t(file[size_t(69 + 2 * i)]) << 8);
        worst = std::fmax(worst, std::fabs(double(q) - double(x[size_t(i)]) * 32768.0));
    }
    CHECK(worst <= 1.5, "quantisation error %.3f LSB", worst);
    // The sha256 is that of the bytes.
    {
        lgstems::SHA256 hash;
        hash.update(file.data(), file.size());
        uint8_t digest[32];
        char hex[65];
        hash.finish(digest);
        lgstems::hexDigest(digest, hex);
        CHECK(sha == hex, "sha256 %s vs %s", sha.c_str(), hex);
    }
    // Any chunking: the same bytes.
    CHECK(write(other, x, 2, {1, 17, 4096, 3}) == sha, "chunked file differs");
    // Resumed at 20000 frames after writing 30000: cut back and continued, the same bytes.
    {
        LGCAFWriter *w = lg_caf_create(other.c_str(), 48000, 2);
        lg_caf_append(w, x.data(), 30000);
        lg_caf_close(w, nullptr);
        CHECK(lg_caf_resume(other.c_str(), 48000, 1, 20000) == nullptr, "resume with another format");
        CHECK(lg_caf_resume(other.c_str(), 48000, 2, 30001) == nullptr, "resume past the end");
        CHECK(lg_caf_resume((dir + "/missing.caf").c_str(), 48000, 2, 0) == nullptr, "resume a missing file");
        w = lg_caf_resume(other.c_str(), 48000, 2, 20000);
        CHECK(w != nullptr, "resume");
        if (w) {
            lg_caf_append(w, x.data() + 40000, int32_t(frames - 20000));
            char resumed[65];
            CHECK(lg_caf_close(w, resumed) == 1 && sha == resumed, "resumed file differs");
        }
    }
    // Silence: TPDF gives −1, 0, +1 with probabilities 1/8, 3/4, 1/8.
    {
        const std::vector<float> zeros(size_t(2) * 200000, 0.f);
        write(other, zeros, 2, {});
        const std::vector<uint8_t> z = readFile(other);
        int64_t counts[3] = {0, 0, 0}, outside = 0;
        for (size_t i = 0; i < zeros.size(); i++) {
            const int16_t q = int16_t(uint16_t(z[68 + 2 * i]) | uint16_t(z[69 + 2 * i]) << 8);
            if (q < -1 || q > 1) outside++;
            else counts[q + 1]++;
        }
        const double n = double(zeros.size());
        CHECK(outside == 0 && std::fabs(counts[0] / n - 0.125) < 0.005 && std::fabs(counts[2] / n - 0.125) < 0.005, "dither: %lld %lld %lld (%lld outside)",
              (long long)counts[0], (long long)counts[1], (long long)counts[2], (long long)outside);
    }
    // Clipping and non-finite samples.
    {
        const std::vector<float> extreme = {1.5f, -1.5f, NAN, INFINITY, 1.0f, -1.0f};
        write(other, extreme, 2, {});
        const std::vector<uint8_t> e = readFile(other);
        int16_t q[6];
        for (int i = 0; i < 6; i++) q[i] = int16_t(uint16_t(e[size_t(68 + 2 * i)]) | uint16_t(e[size_t(69 + 2 * i)]) << 8);
        CHECK(q[0] == 32767 && q[1] == -32768 && std::abs(q[2]) <= 1 && std::abs(q[3]) <= 1 && q[4] == 32767 && q[5] >= -32768 && q[5] <= -32767,
              "extremes %d %d %d %d %d %d", q[0], q[1], q[2], q[3], q[4], q[5]);
    }
    CHECK(lg_caf_create("", 48000, 2) == nullptr && lg_caf_create(other.c_str(), 48000, 3) == nullptr, "bad arguments");
    CHECK(lg_caf_append(nullptr, x.data(), 1) == 0 && lg_caf_close(nullptr, nullptr) == 0, "NULL writer");
    unlink(path.c_str());
    unlink(other.c_str());
    rmdir(dir.c_str());
    if (failures) { std::printf("stems_caf_test: %d failure(s)\n", failures); return 1; }
    std::printf("stems_caf_test: OK\n");
    return 0;
}
