// 59 · Disk streaming for full packs (architect A4): the slots, rings and reader behind
// GrillaStream.h. Kernel-internal; GrillaKernel.cpp binds voices to slots.
//
// One slot per streamed voice. The audio thread writes a request under a sequence lock (odd while
// it writes) and the filler (the reader thread, or the render thread in synchronous mode) fills
// the slot's ring with pread. Both counters carry the request's 24-bit tag in their top bits, so a
// stale fill or a stale consumption is simply ignored. The audio thread never blocks, allocates,
// frees or does I/O: it takes a bank reference at trigger (an atomic increment) and hands it back
// through a fixed queue that only the filler drains, so a bank is never deleted on the audio thread.
#ifndef GRILLA_STREAM_ENGINE_HPP
#define GRILLA_STREAM_ENGINE_HPP
#include "GrillaStream.h"
#include "GrillaTake.h"
#include <array>
#include <atomic>
#include <cstdint>
#include <limits>
#include <memory>
#include <thread>

// A read-only, reference-counted .lgs3 handle (lg_stream_open).
struct LGStreamFile { std::atomic<int> references{1}; int descriptor=-1; int64_t bytes=0; };
// 60 · A read-only, reference-counted take file (lg_take_open, TakeFile.cpp): the CAF's layout and an
// open descriptor the reader preads.
struct LGTakeFile { std::atomic<int> references{1}; int descriptor=-1; LGTakeInfo info{}; };

namespace grilla {
// The LGS3 zone-table rules of lg_sample_alloc_v3 (GrillaKernel.cpp), shared with the pack writer
// so a cache that is written always loads.
bool checkZones3(int32_t rate,const LGSampleZone3 *zones,int32_t count,int32_t residentFrames,int32_t flags);
constexpr uint64_t StreamFrameMask=(uint64_t(1)<<40)-1;
inline uint64_t streamPack(uint32_t tag,uint64_t frames){return (uint64_t(tag&0xFFFFFFu)<<40)|(frames&StreamFrameMask);}
inline uint32_t streamTag(uint64_t value){return uint32_t(value>>40);}
inline uint64_t streamFrames(uint64_t value){return value&StreamFrameMask;}

struct StreamSlot {
    // The request, written by the audio thread under the sequence lock.
    std::atomic<uint32_t> sequence{0};
    std::atomic<LGSampleBank*> bank{nullptr};
    std::atomic<LGStreamFile*> file{nullptr};
    std::atomic<int64_t> fileOffset{0};               // bytes of the zone's frame 0 in the file
    std::atomic<int32_t> first{0},frames{0},channels{1};   // stream frames first ..< frames of the zone
    // Ring frames published by the filler and released by the audio thread (tag | frames).
    std::atomic<uint64_t> filled{0},consumed{0};
    int16_t *ring=nullptr;
    // Filler-owned.
    uint32_t fillTag=0xFFFFFFFFu;uint64_t written=0;bool failed=false;
    // Audio-owned: the voice playing from the slot and the bank reference it holds.
    int owner=-1;uint32_t tag=0;LGSampleBank *held=nullptr;
};

// 60 · A take stream slot (lg_take_stream_config): float frames of one take from `first` on, shared by
// every clip that reads that stretch. The request protocol is the instrument slot's; the filler
// converts Int16/Int24/Int32/Float32 (either byte order) into float and may skip ahead to where the
// audio thread already consumed (after a stall).
struct TakeSlot {
    std::atomic<uint32_t> sequence{0};
    std::atomic<LGTakeFile*> take{nullptr};
    std::atomic<int64_t> first{0};
    std::atomic<uint64_t> filled{0},consumed{0};
    float *ring=nullptr;
    // Filler-owned.
    uint32_t fillTag=0xFFFFFFFFu;uint64_t written=0;bool failed=false;
    // Audio-owned: the request as posted, the reference it holds and the block bookkeeping.
    uint32_t tag=0;LGTakeFile *held=nullptr;int64_t start=0;uint64_t avail=0,low=0,mark=0;bool used=false;
};

class StreamEngine {
public:
    StreamEngine()=default;
    StreamEngine(const StreamEngine&)=delete;
    StreamEngine &operator=(const StreamEngine&)=delete;
    ~StreamEngine();
    // Control thread.
    bool configure(int slots,int ringFrames,int chunkFrames);
    bool start(bool threaded);
    void stop();
    // Releases every bank reference still held (the kernel is being destroyed; no render runs).
    void releaseAll();
    int slotCount=0,ringFrames=0,chunkFrames=0;
    bool started() const {return isStarted.load(std::memory_order_acquire);}
    bool threaded() const {return threadedMode.load(std::memory_order_acquire);}
    StreamSlot &slot(int index){return slots[size_t(index)];}
    const int16_t *ring(int index) const {return slots[size_t(index)].ring;}
    // Audio thread.
    uint32_t post(int index,LGSampleBank *bank,LGStreamFile *file,int64_t fileOffset,int32_t first,int32_t frames,int32_t channels);
    void cancel(int index);
    uint64_t available(int index,uint32_t tag) const {
        const uint64_t value=slots[size_t(index)].filled.load(std::memory_order_acquire);
        return streamTag(value)==(tag&0xFFFFFFu)?streamFrames(value):0;
    }
    void consume(int index,uint32_t tag,uint64_t frames){slots[size_t(index)].consumed.store(streamPack(tag,frames),std::memory_order_release);}
    // Synchronous mode: fills the slot inline as far as its ring allows (the offline render thread).
    void fillNow(int index,uint32_t tag,uint64_t consumed);
    // Filler: releases the banks the audio thread handed back.
    void drain();
    // Counters (lg_stream_stats).
    std::atomic<uint64_t> underruns{0},requests{0},bytesRead{0},leaked{0};
    std::atomic<uint32_t> active{0},peak{0};
    std::atomic<float> worstMarginMs{std::numeric_limits<float>::infinity()};
    // Fault injection for tests (lg_stream_debug): a wait before each reader pass, failing reads.
    std::atomic<int> debugDelayMicroseconds{0},debugFailReads{0};
    // 60 · Take streams. The pool may be configured while the reader runs: its size is published last.
    bool configureTakes(int slots,int ringFrames,int chunkFrames);
    int takeSlots() const {return takeCount.load(std::memory_order_acquire);}
    int takeRingFrames=0,takeChunkFrames=0;
    TakeSlot &take(int index){return takes[size_t(index)];}
    uint32_t postTake(int index,LGTakeFile *file,int64_t first);
    void cancelTake(int index);
    uint64_t takeAvailable(int index,uint32_t tag) const {
        const uint64_t value=takes[size_t(index)].filled.load(std::memory_order_acquire);
        return streamTag(value)==(tag&0xFFFFFFu)?streamFrames(value):0;
    }
    void takeConsume(int index,uint32_t tag,uint64_t frames){takes[size_t(index)].consumed.store(streamPack(tag,frames),std::memory_order_release);}
    void takeFillNow(int index){serviceTake(takes[size_t(index)]);}
    std::atomic<uint64_t> takeUnderruns{0},takeRequests{0},takeBytes{0},takeLeaked{0},primeWaits{0},primeLate{0};
    std::atomic<uint32_t> takeActive{0},takePeak{0};
    // lg_low_latency: the reader wakes every 1 ms instead of 2 while streams play.
    std::atomic<int> fastPoll{0};
private:
    static constexpr uint32_t ReleaseCapacity=4096;
    bool service(StreamSlot &slot);
    bool serviceTake(TakeSlot &slot);
    std::unique_ptr<TakeSlot[]> takes;
    std::unique_ptr<float[]> takeRings;
    std::unique_ptr<unsigned char[]> takeScratch;
    std::atomic<int> takeCount{0};
    std::array<LGTakeFile*,ReleaseCapacity> takeReleases{};
    std::atomic<uint32_t> takeReleaseWrite{0},takeReleaseRead{0};
    void run();
    std::unique_ptr<StreamSlot[]> slots;
    std::unique_ptr<int16_t[]> rings;
    std::array<LGSampleBank*,ReleaseCapacity> releases{};
    std::atomic<uint32_t> releaseWrite{0},releaseRead{0};
    std::thread reader;
    std::atomic<bool> running{false},threadedMode{false},isStarted{false};
};
}
#endif
