// 61 · The `.lgdm` loader (group S, architect B2 `stems_lgdm_test`): variants of the tiny model's file are
// refused safely — truncated, misaligned tensor, damaged payload (with the payload check on; accepted with it
// off, as the app checks the hash once at install), unknown version, bad magic, damaged header, a swapped shape,
// a damaged config — and the mapping is gone after close (Linux: /proc/self/maps; the descriptor is closed as
// soon as the file is mapped).
#include "GrillaStems.h"
#include "Tensor.hpp"
#include "stems_test_support.hpp"
#include <cstring>
#include <dirent.h>
#include <fstream>
#include <iterator>
#include <unistd.h>

using namespace stemstest;

namespace {

std::vector<uint8_t> readFile(const std::string &path) {
    std::ifstream in(path, std::ios::binary);
    return std::vector<uint8_t>((std::istreambuf_iterator<char>(in)), std::istreambuf_iterator<char>());
}

void writeFile(const std::string &path, const std::vector<uint8_t> &bytes) {
    std::ofstream out(path, std::ios::binary | std::ios::trunc);
    out.write(reinterpret_cast<const char *>(bytes.data()), std::streamsize(bytes.size()));
}

uint32_t get32(const std::vector<uint8_t> &b, size_t at) { return uint32_t(b[at]) | uint32_t(b[at + 1]) << 8 | uint32_t(b[at + 2]) << 16 | uint32_t(b[at + 3]) << 24; }
void put32(std::vector<uint8_t> &b, size_t at, uint32_t v) { for (int i = 0; i < 4; i++) b[at + size_t(i)] = uint8_t(v >> (8 * i)); }
uint64_t get64(const std::vector<uint8_t> &b, size_t at) { return uint64_t(get32(b, at)) | uint64_t(get32(b, at + 4)) << 32; }
void put64(std::vector<uint8_t> &b, size_t at, uint64_t v) { put32(b, at, uint32_t(v)); put32(b, at + 4, uint32_t(v >> 32)); }

// Recomputes the header-and-table hash after an edit, so the edit itself is what gets checked.
void rehash(std::vector<uint8_t> &b) {
    const uint32_t count = get32(b, 12);
    lgstems::SHA256 hash;
    hash.update(b.data(), 4096 - 32);
    hash.update(b.data() + 4096, size_t(count) * 128);
    hash.finish(b.data() + 4096 - 32);
}

size_t entryOf(const std::vector<uint8_t> &b, const char *name) {
    const uint32_t count = get32(b, 12);
    for (uint32_t i = 0; i < count; i++) {
        const size_t at = 4096 + size_t(i) * 128;
        if (std::strncmp(reinterpret_cast<const char *>(b.data() + at), name, 80) == 0) return at;
    }
    return 0;
}

int openDescriptors() {
    int count = 0;
    if (DIR *dir = opendir("/dev/fd")) {
        while (readdir(dir)) count++;
        closedir(dir);
    }
    return count;
}

#if defined(__linux__)
bool mapped(const std::string &path) {
    std::ifstream maps("/proc/self/maps");
    std::string line;
    while (std::getline(maps, line))
        if (line.find(path) != std::string::npos) return true;
    return false;
}
#endif

std::string temporaryDirectory() {
    const char *base = std::getenv("TMPDIR");
    std::string pattern = std::string(base && *base ? base : "/tmp") + "/stems-lgdm.XXXXXX";
    std::vector<char> buffer(pattern.begin(), pattern.end());
    buffer.push_back(0);
    return mkdtemp(buffer.data()) ? std::string(buffer.data()) : std::string();
}

bool refused(const std::string &path, int verify) {
    LGStemsModel *model = lg_stems_open(path.c_str(), verify);
    if (model) lg_stems_close(model);
    return model == nullptr;
}

}  // namespace

int main() {
    const std::string source = std::string(fixtures()) + "htdemucs-tiny.lgdm";
    const std::vector<uint8_t> good = readFile(source);
    CHECK(good.size() > 8192, "fixture missing");
    const std::string dir = temporaryDirectory();
    CHECK(!dir.empty(), "temporary directory");
    if (good.size() <= 8192 || dir.empty()) return 1;
    const std::string path = dir + "/model.lgdm";
    auto variant = [&](const char *what, std::vector<uint8_t> bytes, int verify, bool expectRefused) {
        writeFile(path, bytes);
        CHECK(refused(path, verify) == expectRefused, "%s: %s", what, expectRefused ? "accepted" : "refused");
    };
    variant("good file", good, 1, false);
    variant("truncated", std::vector<uint8_t>(good.begin(), good.begin() + std::ptrdiff_t(good.size() / 2)), 0, true);
    variant("header only", std::vector<uint8_t>(good.begin(), good.begin() + 4096), 0, true);
    {
        std::vector<uint8_t> b = good;
        const size_t entry = entryOf(b, "encoder.0.conv.weight");
        CHECK(entry != 0, "entry");
        put64(b, entry + 104, get64(b, entry + 104) + 2);
        rehash(b);
        variant("misaligned tensor", b, 0, true);
    }
    {
        std::vector<uint8_t> b = good;
        const uint64_t payload = get64(b, 24);
        b[size_t(payload) + 100] ^= 0x40;
        variant("damaged payload, checked", b, 1, true);
        variant("damaged payload, unchecked", b, 0, false);
    }
    {
        std::vector<uint8_t> b = good;
        put32(b, 4, 2);
        rehash(b);
        variant("unknown version", b, 0, true);
    }
    {
        std::vector<uint8_t> b = good;
        b[0] = 'X';
        variant("bad magic", b, 0, true);
    }
    {
        std::vector<uint8_t> b = good;
        b[200] ^= 1;  // inside the config text, hash not updated
        variant("damaged header", b, 0, true);
    }
    {
        std::vector<uint8_t> b = good;
        const size_t entry = entryOf(b, "encoder.0.conv.weight");  // (8, 4, 8, 1) → (4, 8, 8, 1): same size
        const uint32_t d0 = get32(b, entry + 88), d1 = get32(b, entry + 92);
        put32(b, entry + 88, d1);
        put32(b, entry + 92, d0);
        rehash(b);
        variant("swapped shape", b, 0, true);
    }
    {
        std::vector<uint8_t> b = good;
        const uint32_t length = get32(b, 104);
        std::string config(reinterpret_cast<const char *>(b.data() + 108), length);
        const size_t at = config.find("\"depth\":4");
        CHECK(at != std::string::npos, "config has depth");
        if (at != std::string::npos) {
            b[108 + at + 8] = '9';
            rehash(b);
            variant("damaged config", b, 0, true);
        }
    }
    CHECK(refused(dir + "/missing.lgdm", 0), "missing file");
    CHECK(refused("", 0), "empty path");
    // The descriptor closes once mapped; the mapping goes on close.
    {
        writeFile(path, good);
        const int before = openDescriptors();
        LGStemsModel *model = lg_stems_open(path.c_str(), 0);
        CHECK(model != nullptr, "reopen");
        CHECK(openDescriptors() == before, "a descriptor stayed open (%d → %d)", before, openDescriptors());
#if defined(__linux__)
        CHECK(mapped(path), "file not mapped while open");
#endif
        lg_stems_close(model);
#if defined(__linux__)
        CHECK(!mapped(path), "file still mapped after close");
#endif
    }
    unlink(path.c_str());
    rmdir(dir.c_str());
    if (failures) { std::printf("stems_lgdm_test: %d failure(s)\n", failures); return 1; }
    std::printf("stems_lgdm_test: OK\n");
    return 0;
}
