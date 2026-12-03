#ifndef GRILLA_STEMS_TENSOR_HPP
#define GRILLA_STEMS_TENSOR_HPP
// 61 · Stems engine internals (group S): f16 widening, SHA-256, the worker pool and the job arena.
#include <atomic>
#include <condition_variable>
#include <cstddef>
#include <cstdint>
#include <mutex>
#include <thread>
#include <vector>

namespace lgstems {

// IEEE half → float, exact (subnormals, infinities and NaN included).
float halfToFloat(uint16_t h);
void widenHalf(const uint16_t *source, float *target, size_t count);

struct SHA256 {
    uint32_t state[8];
    uint64_t length;
    uint8_t block[64];
    size_t used;
    SHA256() { reset(); }
    void reset();
    void update(const void *data, size_t bytes);
    void finish(uint8_t digest[32]);
};
void hexDigest(const uint8_t digest[32], char hex[65]);

// Flush-to-zero for the current thread while it lives (x86 FTZ/DAZ, AArch64 FPCR.FZ), restored after.
// Subnormal values appear in peaked attention rows and gates; on x86 they cost ~100 cycles each, and
// they are far below anything audible (< 1.2e-38).
class FlushDenormals {
public:
    FlushDenormals();
    ~FlushDenormals();
    FlushDenormals(const FlushDenormals &) = delete;
    FlushDenormals &operator=(const FlushDenormals &) = delete;

private:
    uint64_t saved = 0;
};

// A fixed set of workers. run(count, task, context) calls task(context, index, worker) once for every
// index in [0, count), the calling thread taking part as worker 0, and returns when all are done. Which
// worker runs an index never changes what the index computes, so results do not depend on the thread
// count. No allocation per run.
class Pool {
public:
    typedef void (*Task)(void *context, int index, int worker);
    explicit Pool(int threads);
    ~Pool();
    Pool(const Pool &) = delete;
    Pool &operator=(const Pool &) = delete;
    int threads() const { return count; }
    void run(int tasks, Task task, void *context);

private:
    void loop(int worker);
    void work(int worker);
    int count;
    std::vector<std::thread> workers;
    std::mutex mutex;
    std::condition_variable wake, done;
    uint64_t generation = 0;
    int busy = 0;
    bool stopping = false;
    Task current = nullptr;
    void *currentContext = nullptr;
    int total = 0;
    std::atomic<int> next{0};
};

template <class F> void parallelFor(Pool &pool, int tasks, F &&body) {
    struct Box { F *body; };
    Box box{&body};
    pool.run(tasks, [](void *context, int index, int worker) { (*static_cast<Box *>(context)->body)(index, worker); }, &box);
}

// The job's working memory. Segment 1 takes each buffer from the system and records the sequence of
// requests and releases; after it, plan() packs the recorded lifetimes into one block (greedy by size)
// and every later segment, which makes the same requests in the same order, gets the planned offsets:
// no allocation after the first segment. A request that does not match the plan (it cannot happen with
// a fixed segment length) falls back to the system and is counted.
class Arena {
public:
    explicit Arena(int64_t limitBytes) : limit(limitBytes) {}
    ~Arena();
    Arena(const Arena &) = delete;
    Arena &operator=(const Arena &) = delete;
    // 64-byte aligned, uninitialised; nullptr when the limit or the system says no.
    float *take(size_t floats);
    void give(float *buffer);
    // Called after each segment: plans after the first one, then checks that the pattern repeated.
    bool endSegment();
    // After a failed segment: releases what is live and forgets an unfinished recording.
    void abandon();
    int64_t liveBytes() const { return live; }
    int64_t peakLiveBytes() const { return peakLive; }
    int64_t capacityBytes() const { return planned ? int64_t(blockBytes) : peakSystem; }
    uint64_t systemAllocations() const { return allocations; }
    uint64_t mismatches() const { return misses; }
    bool isPlanned() const { return planned; }

private:
    struct Record { size_t bytes; int64_t born, died; size_t offset; };
    struct Live { float *pointer; int record; bool system; size_t bytes; };
    int64_t limit;
    std::vector<Record> records;
    std::vector<Live> lives;
    int64_t clock = 0;
    size_t cursor = 0;
    bool planned = false, recording = true;
    uint8_t *block = nullptr;
    size_t blockBytes = 0;
    int64_t live = 0, peakLive = 0, systemLive = 0, peakSystem = 0;
    uint64_t allocations = 0, misses = 0;
    size_t mostLive = 0;
};

// A float buffer from the arena, released when it goes out of scope (the arena outlives it).
class Buffer {
public:
    Buffer() = default;
    Buffer(Arena &arena, size_t floats) : owner(&arena), data(arena.take(floats)), size(floats) {}
    ~Buffer() { reset(); }
    Buffer(const Buffer &) = delete;
    Buffer &operator=(const Buffer &) = delete;
    Buffer(Buffer &&other) noexcept : owner(other.owner), data(other.data), size(other.size) { other.data = nullptr; }
    Buffer &operator=(Buffer &&other) noexcept {
        if (this != &other) { reset(); owner = other.owner; data = other.data; size = other.size; other.data = nullptr; }
        return *this;
    }
    void reset() { if (data && owner) owner->give(data); data = nullptr; }
    float *get() const { return data; }
    size_t floats() const { return size; }
    explicit operator bool() const { return data != nullptr; }

private:
    Arena *owner = nullptr;
    float *data = nullptr;
    size_t size = 0;
};

// Thrown inside a segment when the arena refuses a buffer; the job turns it into LG_STEMS_ERROR_MEMORY.
struct OutOfMemory {};

inline float *need(Buffer &buffer) {
    if (!buffer) throw OutOfMemory();
    return buffer.get();
}

}  // namespace lgstems
#endif
