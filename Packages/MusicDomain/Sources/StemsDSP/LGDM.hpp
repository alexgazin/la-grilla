#ifndef GRILLA_STEMS_LGDM_HPP
#define GRILLA_STEMS_LGDM_HPP
// 61 · The `.lgdm` weights container (group S, architect A1.5). Little-endian:
//   [0, 4096)  header: "LGDM", version 1, header size 4096, tensor count, table offset, payload offset,
//              payload bytes, payload SHA-256 (raw 32 bytes), architecture (32 bytes, NUL-padded),
//              config JSON length and text; its last 32 bytes are the SHA-256 of the rest of the
//              header and of the tensor table, checked on every open.
//   table      128-byte entries: name (80 bytes, NUL-padded), dtype (1 = f16, 2 = f32), rank (≤ 4),
//              shape[4], offset (from the payload start, 64-byte aligned), bytes.
//   payload    the tensors, each 64-byte aligned; it starts on a 4096-byte boundary.
// scripts/stems/lgdm.py writes it; the same container holds the test goldens (f32 tensors).
#include <cstdint>
#include <map>
#include <memory>
#include <string>
#include <vector>

namespace lgstems {

enum { kDtypeF16 = 1, kDtypeF32 = 2 };

struct TensorRef {
    const void *data = nullptr;
    int dtype = 0;
    int rank = 0;
    int64_t shape[4] = {0, 0, 0, 0};
    int64_t count = 0;
    explicit operator bool() const { return data != nullptr; }
    // Copies the values as f32 into out[count].
    void widen(float *out) const;
    bool hasShape(std::initializer_list<int64_t> expected) const;
};

// A flat JSON object: numbers, booleans, strings and arrays of strings (what the config needs).
struct JSONValue {
    enum Kind { Number, Bool, String, Strings } kind = Number;
    double number = 0;
    bool flag = false;
    std::string text;
    std::vector<std::string> items;
};
bool parseFlatJSON(const std::string &text, std::map<std::string, JSONValue> &out);

class LGDMFile {
public:
    // NULL with a reason for a missing, truncated or damaged file.
    static std::unique_ptr<LGDMFile> open(const char *path, bool verifyPayload, std::string *error);
    ~LGDMFile();
    LGDMFile(const LGDMFile &) = delete;
    LGDMFile &operator=(const LGDMFile &) = delete;
    const TensorRef *find(const std::string &name) const;
    size_t tensorCount() const { return order.size(); }
    const std::string &name(size_t index) const { return order[index]; }
    const std::string &architecture() const { return arch; }
    const std::string &config() const { return json; }
    const char *payloadSha256() const { return sha; }

private:
    LGDMFile() = default;
    void *map = nullptr;
    size_t mapBytes = 0;
    std::string arch, json;
    char sha[65] = {0};
    std::map<std::string, TensorRef> tensors;
    std::vector<std::string> order;
};

}  // namespace lgstems
#endif
