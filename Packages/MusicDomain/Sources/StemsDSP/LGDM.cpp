// 61 · The `.lgdm` weights container (group S, architect A1.5): a read-only mmap with every structural field
// checked before anything is used, the header and table hash on every open and the payload hash on request.
#include "LGDM.hpp"
#include "Tensor.hpp"
#include <algorithm>
#include <cstdlib>
#include <cstring>
#include <fcntl.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

namespace lgstems {

namespace {
const size_t kHeaderBytes = 4096, kEntryBytes = 128, kNameBytes = 80;

uint32_t read32(const uint8_t *p) { return uint32_t(p[0]) | uint32_t(p[1]) << 8 | uint32_t(p[2]) << 16 | uint32_t(p[3]) << 24; }
uint64_t read64(const uint8_t *p) { return uint64_t(read32(p)) | uint64_t(read32(p + 4)) << 32; }

bool fail(std::string *error, const char *reason) {
    if (error) *error = reason;
    return false;
}

void skipSpace(const std::string &s, size_t &i) {
    while (i < s.size() && (s[i] == ' ' || s[i] == '\n' || s[i] == '\r' || s[i] == '\t')) i++;
}

bool parseString(const std::string &s, size_t &i, std::string &out) {
    if (i >= s.size() || s[i] != '"') return false;
    i++;
    out.clear();
    while (i < s.size() && s[i] != '"') {
        if (s[i] == '\\') {
            if (i + 1 >= s.size()) return false;
            const char c = s[i + 1];
            if (c == '"' || c == '\\' || c == '/') out.push_back(c);
            else if (c == 'n') out.push_back('\n');
            else if (c == 't') out.push_back('\t');
            else return false;
            i += 2;
            continue;
        }
        out.push_back(s[i++]);
    }
    if (i >= s.size()) return false;
    i++;
    return true;
}
}  // namespace

bool parseFlatJSON(const std::string &s, std::map<std::string, JSONValue> &out) {
    size_t i = 0;
    skipSpace(s, i);
    if (i >= s.size() || s[i] != '{') return false;
    i++;
    skipSpace(s, i);
    if (i < s.size() && s[i] == '}') return true;
    for (;;) {
        std::string key;
        skipSpace(s, i);
        if (!parseString(s, i, key)) return false;
        skipSpace(s, i);
        if (i >= s.size() || s[i] != ':') return false;
        i++;
        skipSpace(s, i);
        if (i >= s.size()) return false;
        JSONValue value;
        if (s[i] == '"') {
            value.kind = JSONValue::String;
            if (!parseString(s, i, value.text)) return false;
        } else if (s[i] == '[') {
            value.kind = JSONValue::Strings;
            i++;
            skipSpace(s, i);
            if (i < s.size() && s[i] == ']') {
                i++;
            } else {
                for (;;) {
                    std::string item;
                    skipSpace(s, i);
                    if (!parseString(s, i, item)) return false;
                    value.items.push_back(item);
                    skipSpace(s, i);
                    if (i < s.size() && s[i] == ',') { i++; continue; }
                    if (i < s.size() && s[i] == ']') { i++; break; }
                    return false;
                }
            }
        } else if (s.compare(i, 4, "true") == 0) {
            value.kind = JSONValue::Bool; value.flag = true; i += 4;
        } else if (s.compare(i, 5, "false") == 0) {
            value.kind = JSONValue::Bool; value.flag = false; i += 5;
        } else {
            const char *start = s.c_str() + i;
            char *end = nullptr;
            value.number = std::strtod(start, &end);
            if (end == start) return false;
            i += size_t(end - start);
        }
        out[key] = value;
        skipSpace(s, i);
        if (i < s.size() && s[i] == ',') { i++; continue; }
        if (i < s.size() && s[i] == '}') return true;
        return false;
    }
}

void TensorRef::widen(float *out) const {
    if (dtype == kDtypeF16) widenHalf(static_cast<const uint16_t *>(data), out, size_t(count));
    else std::memcpy(out, data, size_t(count) * sizeof(float));
}

bool TensorRef::hasShape(std::initializer_list<int64_t> expected) const {
    if (!data || int(expected.size()) != rank) return false;
    int axis = 0;
    for (int64_t value : expected)
        if (shape[axis++] != value) return false;
    return true;
}

std::unique_ptr<LGDMFile> LGDMFile::open(const char *path, bool verifyPayload, std::string *error) {
    if (!path || !*path) { fail(error, "no path"); return nullptr; }
    const int descriptor = ::open(path, O_RDONLY | O_CLOEXEC);
    if (descriptor < 0) { fail(error, "cannot open"); return nullptr; }
    struct stat info {};
    if (fstat(descriptor, &info) != 0 || !S_ISREG(info.st_mode) || info.st_size < off_t(kHeaderBytes)) {
        ::close(descriptor);
        fail(error, "not a regular file or too short");
        return nullptr;
    }
    const size_t bytes = size_t(info.st_size);
    void *mapped = mmap(nullptr, bytes, PROT_READ, MAP_PRIVATE, descriptor, 0);
    ::close(descriptor);
    if (mapped == MAP_FAILED) { fail(error, "mmap failed"); return nullptr; }
    std::unique_ptr<LGDMFile> file(new LGDMFile());
    file->map = mapped;
    file->mapBytes = bytes;
    const uint8_t *base = static_cast<const uint8_t *>(mapped);
    if (std::memcmp(base, "LGDM", 4) != 0) { fail(error, "bad magic"); return nullptr; }
    if (read32(base + 4) != 1) { fail(error, "unknown version"); return nullptr; }
    if (read32(base + 8) != kHeaderBytes) { fail(error, "bad header size"); return nullptr; }
    const uint64_t count = read32(base + 12);
    const uint64_t tableOffset = read64(base + 16), payloadOffset = read64(base + 24), payloadBytes = read64(base + 32);
    if (count == 0 || count > 100000 || tableOffset != kHeaderBytes) { fail(error, "bad tensor table"); return nullptr; }
    const uint64_t tableBytes = count * kEntryBytes;
    if (tableOffset + tableBytes > payloadOffset || payloadOffset % 4096 != 0 || payloadOffset > bytes || payloadBytes > bytes - payloadOffset) {
        fail(error, "truncated or inconsistent layout");
        return nullptr;
    }
    // Header and table hash.
    {
        SHA256 hash;
        hash.update(base, kHeaderBytes - 32);
        hash.update(base + tableOffset, size_t(tableBytes));
        uint8_t digest[32];
        hash.finish(digest);
        if (std::memcmp(digest, base + kHeaderBytes - 32, 32) != 0) { fail(error, "header hash mismatch"); return nullptr; }
    }
    hexDigest(base + 40, file->sha);
    {
        char arch[33];
        std::memcpy(arch, base + 72, 32);
        arch[32] = 0;
        file->arch = arch;
    }
    const uint32_t jsonBytes = read32(base + 104);
    if (jsonBytes > kHeaderBytes - 108 - 32) { fail(error, "config too long"); return nullptr; }
    file->json.assign(reinterpret_cast<const char *>(base + 108), jsonBytes);
    const uint8_t *payload = base + payloadOffset;
    for (uint64_t index = 0; index < count; index++) {
        const uint8_t *entry = base + tableOffset + index * kEntryBytes;
        char name[kNameBytes + 1];
        std::memcpy(name, entry, kNameBytes);
        name[kNameBytes] = 0;
        TensorRef ref;
        ref.dtype = int(read32(entry + 80));
        ref.rank = int(read32(entry + 84));
        if ((ref.dtype != kDtypeF16 && ref.dtype != kDtypeF32) || ref.rank < 1 || ref.rank > 4 || !name[0]) {
            fail(error, "bad tensor entry");
            return nullptr;
        }
        int64_t elements = 1;
        for (int axis = 0; axis < ref.rank; axis++) {
            ref.shape[axis] = int64_t(read32(entry + 88 + 4 * axis));
            if (ref.shape[axis] <= 0 || ref.shape[axis] > (int64_t(1) << 30)) { fail(error, "bad tensor shape"); return nullptr; }
            elements *= ref.shape[axis];
            if (elements > (int64_t(1) << 34)) { fail(error, "bad tensor shape"); return nullptr; }
        }
        const uint64_t offset = read64(entry + 104), length = read64(entry + 112);
        const uint64_t itemBytes = ref.dtype == kDtypeF16 ? 2 : 4;
        if (offset % 64 != 0 || length != uint64_t(elements) * itemBytes || offset > payloadBytes || length > payloadBytes - offset) {
            fail(error, "misaligned or out-of-range tensor");
            return nullptr;
        }
        ref.count = elements;
        ref.data = payload + offset;
        if (file->tensors.count(name)) { fail(error, "duplicate tensor"); return nullptr; }
        file->tensors[name] = ref;
        file->order.push_back(name);
    }
    if (verifyPayload) {
        SHA256 hash;
        const size_t step = size_t(1) << 22;
        for (uint64_t at = 0; at < payloadBytes; at += step)
            hash.update(payload + at, size_t(std::min<uint64_t>(step, payloadBytes - at)));
        uint8_t digest[32];
        hash.finish(digest);
        if (std::memcmp(digest, base + 40, 32) != 0) { fail(error, "payload hash mismatch"); return nullptr; }
    }
    return file;
}

LGDMFile::~LGDMFile() {
    if (map) munmap(map, mapBytes);
}

const TensorRef *LGDMFile::find(const std::string &name) const {
    const auto found = tensors.find(name);
    return found == tensors.end() ? nullptr : &found->second;
}

}  // namespace lgstems
