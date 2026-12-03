// 61 · Stems engine internals (group S): f16 widening, SHA-256, the worker pool and the planning arena.
#include "Tensor.hpp"
#include <algorithm>
#include <cstdlib>
#include <cstring>
#if defined(__aarch64__) || defined(__ARM_NEON)
#include <arm_neon.h>
#endif
#if defined(__SSE__) || defined(__x86_64__)
#include <xmmintrin.h>
#endif
#if defined(__APPLE__)
#include <pthread/qos.h>
#endif

namespace lgstems {

float halfToFloat(uint16_t h) {
    const uint32_t sign = uint32_t(h & 0x8000u) << 16;
    uint32_t exponent = (h >> 10) & 0x1Fu;
    uint32_t mantissa = h & 0x3FFu;
    uint32_t bits;
    if (exponent == 0x1F) {
        bits = sign | 0x7F800000u | (mantissa << 13);
    } else if (exponent != 0) {
        bits = sign | ((exponent + 112) << 23) | (mantissa << 13);
    } else if (mantissa == 0) {
        bits = sign;
    } else {
        // Subnormal half: normalise.
        exponent = 113;
        while ((mantissa & 0x400u) == 0) { mantissa <<= 1; exponent--; }
        mantissa &= 0x3FFu;
        bits = sign | (exponent << 23) | (mantissa << 13);
    }
    float value;
    std::memcpy(&value, &bits, 4);
    return value;
}

void widenHalf(const uint16_t *source, float *target, size_t count) {
    size_t i = 0;
#if defined(__aarch64__)
    for (; i + 4 <= count; i += 4) {
        const uint16x4_t raw = vld1_u16(source + i);
        vst1q_f32(target + i, vcvt_f32_f16(vreinterpret_f16_u16(raw)));
    }
#endif
    for (; i < count; i++) target[i] = halfToFloat(source[i]);
}

// --- SHA-256 (FIPS 180-4) -----------------------------------------------------------------------

namespace {
const uint32_t kRound[64] = {
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5, 0xd807aa98, 0x12835b01, 0x243185be,
    0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa,
    0x5cb0a9dc, 0x76f988da, 0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967, 0x27b70a85,
    0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85, 0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3,
    0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070, 0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f,
    0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2};

inline uint32_t rotr(uint32_t x, int n) { return (x >> n) | (x << (32 - n)); }

void compress(uint32_t state[8], const uint8_t block[64]) {
    uint32_t w[64];
    for (int i = 0; i < 16; i++)
        w[i] = uint32_t(block[4 * i]) << 24 | uint32_t(block[4 * i + 1]) << 16 | uint32_t(block[4 * i + 2]) << 8 | uint32_t(block[4 * i + 3]);
    for (int i = 16; i < 64; i++) {
        const uint32_t s0 = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ (w[i - 15] >> 3);
        const uint32_t s1 = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ (w[i - 2] >> 10);
        w[i] = w[i - 16] + s0 + w[i - 7] + s1;
    }
    uint32_t a = state[0], b = state[1], c = state[2], d = state[3], e = state[4], f = state[5], g = state[6], h = state[7];
    for (int i = 0; i < 64; i++) {
        const uint32_t t1 = h + (rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25)) + ((e & f) ^ (~e & g)) + kRound[i] + w[i];
        const uint32_t t2 = (rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22)) + ((a & b) ^ (a & c) ^ (b & c));
        h = g; g = f; f = e; e = d + t1; d = c; c = b; b = a; a = t1 + t2;
    }
    state[0] += a; state[1] += b; state[2] += c; state[3] += d; state[4] += e; state[5] += f; state[6] += g; state[7] += h;
}
}  // namespace

void SHA256::reset() {
    static const uint32_t initial[8] = {0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19};
    std::memcpy(state, initial, sizeof state);
    length = 0;
    used = 0;
}

void SHA256::update(const void *data, size_t bytes) {
    const uint8_t *cursor = static_cast<const uint8_t *>(data);
    length += bytes;
    while (bytes > 0) {
        if (used == 0 && bytes >= 64) {
            compress(state, cursor);
            cursor += 64;
            bytes -= 64;
            continue;
        }
        const size_t take = std::min(bytes, size_t(64) - used);
        std::memcpy(block + used, cursor, take);
        used += take;
        cursor += take;
        bytes -= take;
        if (used == 64) { compress(state, block); used = 0; }
    }
}

void SHA256::finish(uint8_t digest[32]) {
    const uint64_t bits = length * 8;
    const uint8_t one = 0x80, zero = 0;
    update(&one, 1);
    while (used != 56) update(&zero, 1);
    uint8_t tail[8];
    for (int i = 0; i < 8; i++) tail[i] = uint8_t(bits >> (56 - 8 * i));
    update(tail, 8);
    for (int i = 0; i < 8; i++)
        for (int b = 0; b < 4; b++) digest[4 * i + b] = uint8_t(state[i] >> (24 - 8 * b));
}

void hexDigest(const uint8_t digest[32], char hex[65]) {
    static const char digits[] = "0123456789abcdef";
    for (int i = 0; i < 32; i++) { hex[2 * i] = digits[digest[i] >> 4]; hex[2 * i + 1] = digits[digest[i] & 15]; }
    hex[64] = 0;
}

// --- Flush to zero -------------------------------------------------------------------------------

FlushDenormals::FlushDenormals() {
#if defined(__SSE__) || defined(__x86_64__)
    saved = _mm_getcsr();
    _mm_setcsr(unsigned(saved) | 0x8040u);
#elif defined(__aarch64__)
    uint64_t fpcr;
    __asm__ __volatile__("mrs %0, fpcr" : "=r"(fpcr));
    saved = fpcr;
    fpcr |= uint64_t(1) << 24;
    __asm__ __volatile__("msr fpcr, %0" : : "r"(fpcr));
#endif
}

FlushDenormals::~FlushDenormals() {
#if defined(__SSE__) || defined(__x86_64__)
    _mm_setcsr(unsigned(saved));
#elif defined(__aarch64__)
    __asm__ __volatile__("msr fpcr, %0" : : "r"(saved));
#endif
}

// --- Pool ---------------------------------------------------------------------------------------

Pool::Pool(int threads) : count(std::max(1, threads)) {
    workers.reserve(size_t(count - 1));
#if defined(__APPLE__)
    // Workers take the QoS of the thread that creates the job (userInitiated in the foreground, utility in the
    // background, as the app chooses).
    const qos_class_t qos = qos_class_self();
    for (int i = 1; i < count; i++)
        workers.emplace_back([this, i, qos] {
            pthread_set_qos_class_self_np(qos, 0);
            loop(i);
        });
#else
    for (int i = 1; i < count; i++) workers.emplace_back([this, i] { loop(i); });
#endif
}

Pool::~Pool() {
    {
        std::lock_guard<std::mutex> lock(mutex);
        stopping = true;
    }
    wake.notify_all();
    for (auto &thread : workers) thread.join();
}

void Pool::work(int worker) {
    for (;;) {
        const int index = next.fetch_add(1, std::memory_order_relaxed);
        if (index >= total) return;
        current(currentContext, index, worker);
    }
}

void Pool::loop(int worker) {
    FlushDenormals flush;
    uint64_t seen = 0;
    for (;;) {
        {
            std::unique_lock<std::mutex> lock(mutex);
            wake.wait(lock, [&] { return stopping || generation != seen; });
            if (stopping) return;
            seen = generation;
        }
        work(worker);
        {
            std::lock_guard<std::mutex> lock(mutex);
            if (--busy == 0) done.notify_one();
        }
    }
}

void Pool::run(int tasks, Task task, void *context) {
    if (tasks <= 0) return;
    if (count == 1 || tasks == 1) {
        for (int i = 0; i < tasks; i++) task(context, i, 0);
        return;
    }
    {
        std::lock_guard<std::mutex> lock(mutex);
        current = task;
        currentContext = context;
        total = tasks;
        next.store(0, std::memory_order_relaxed);
        busy = count - 1;
        generation++;
    }
    wake.notify_all();
    work(0);
    std::unique_lock<std::mutex> lock(mutex);
    done.wait(lock, [&] { return busy == 0; });
}

// --- Arena --------------------------------------------------------------------------------------

namespace {
inline size_t roundBytes(size_t floats) { return (floats * sizeof(float) + 63) & ~size_t(63); }
void *systemTake(size_t bytes) {
    void *pointer = nullptr;
    if (posix_memalign(&pointer, 64, bytes ? bytes : 64) != 0) return nullptr;
    return pointer;
}
}  // namespace

Arena::~Arena() {
    for (auto &entry : lives)
        if (entry.system) std::free(entry.pointer);
    std::free(block);
}

float *Arena::take(size_t floats) {
    const size_t bytes = roundBytes(floats);
    if (planned && cursor < records.size() && records[cursor].bytes == bytes && records[cursor].born == clock) {
        float *pointer = reinterpret_cast<float *>(block + records[cursor].offset);
        lives.push_back({pointer, int(cursor), false, bytes});
        cursor++;
        clock++;
        live += int64_t(bytes);
        peakLive = std::max(peakLive, live);
        return pointer;
    }
    if (planned) misses++;
    if (limit > 0 && live + int64_t(bytes) > limit) return nullptr;
    float *pointer = static_cast<float *>(systemTake(bytes));
    if (!pointer) return nullptr;
    allocations++;
    int record = -1;
    if (recording) {
        records.push_back({bytes, clock, -1, 0});
        record = int(records.size()) - 1;
    }
    clock++;
    lives.push_back({pointer, record, true, bytes});
    mostLive = std::max(mostLive, lives.size());
    live += int64_t(bytes);
    systemLive += int64_t(bytes);
    peakLive = std::max(peakLive, live);
    peakSystem = std::max(peakSystem, systemLive);
    return pointer;
}

void Arena::give(float *buffer) {
    if (!buffer) return;
    for (size_t i = lives.size(); i-- > 0;) {
        if (lives[i].pointer != buffer) continue;
        const Live entry = lives[i];
        lives.erase(lives.begin() + std::ptrdiff_t(i));
        if (entry.record >= 0) {
            Record &record = records[size_t(entry.record)];
            if (recording) record.died = clock;
            else if (record.died != clock) misses++;
        }
        clock++;
        if (entry.system) {
            std::free(entry.pointer);
            systemLive -= int64_t(entry.bytes);
        }
        live -= int64_t(entry.bytes);
        return;
    }
}

bool Arena::endSegment() {
    if (!lives.empty()) { misses++; return false; }
    if (planned) {
        const bool repeated = cursor == records.size();
        if (!repeated) misses++;
        cursor = 0;
        clock = 0;
        return repeated;
    }
    // Plan: place the biggest buffers first, each at the lowest offset clear of every placed buffer whose
    // lifetime overlaps its own.
    recording = false;
    for (auto &record : records)
        if (record.died < 0) record.died = clock;
    std::vector<int> order(records.size());
    for (size_t i = 0; i < order.size(); i++) order[i] = int(i);
    std::stable_sort(order.begin(), order.end(), [&](int a, int b) { return records[size_t(a)].bytes > records[size_t(b)].bytes; });
    std::vector<int> placed;
    std::vector<std::pair<size_t, size_t>> taken;
    placed.reserve(records.size());
    size_t total = 0;
    for (int index : order) {
        Record &record = records[size_t(index)];
        taken.clear();
        for (int other : placed) {
            const Record &o = records[size_t(other)];
            if (o.born < record.died && record.born < o.died) taken.push_back({o.offset, o.offset + o.bytes});
        }
        std::sort(taken.begin(), taken.end());
        size_t offset = 0;
        for (const auto &range : taken) {
            if (range.first >= offset + record.bytes) break;
            offset = std::max(offset, range.second);
        }
        record.offset = offset;
        total = std::max(total, offset + record.bytes);
        placed.push_back(index);
    }
    if (limit > 0 && int64_t(total) > limit) return false;
    block = static_cast<uint8_t *>(systemTake(total));
    if (!block) return false;
    blockBytes = total;
    planned = true;
    cursor = 0;
    clock = 0;
    lives.reserve(mostLive + 16);
    return true;
}

void Arena::abandon() {
    for (auto &entry : lives)
        if (entry.system) std::free(entry.pointer);
    lives.clear();
    live = 0;
    systemLive = 0;
    cursor = 0;
    clock = 0;
    if (!planned) {
        records.clear();
        recording = true;
    }
}

}  // namespace lgstems
