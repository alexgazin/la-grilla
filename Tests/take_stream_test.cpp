// 60 · Take streaming (architect A1.2, B1): build-60 takes play from disk through the take stream slots.
// - A streamed take and the same samples in RAM render byte for byte (Float32, Int24 little- and
//   big-endian, Int16; a stereo take's two channels).
// - The live reader (every pass 20 ms late) equals the synchronous offline fill byte for byte, after the
//   transport waited for priming: Play holds until the clips under the playhead have 50 ms.
// - Loop-seam and comp-seam prefetch over 100 cycles with the 20 ms delay: 0 underruns.
// - A take removed from disk while it plays keeps playing; failing reads fade out with no click.
// - Rendering never allocates.
#include "GrillaKernel.h"
#include "GrillaStream.h"
#include "GrillaTake.h"
#include <algorithm>
#include <atomic>
#include <cassert>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <new>
#include <string>
#include <thread>
#include <unistd.h>
#include <vector>

static thread_local bool insideRender = false;
static std::atomic<unsigned> renderAllocations{0};
[[gnu::noinline]] void *operator new(std::size_t size) { if (insideRender) renderAllocations++; if (void *p = std::malloc(size ? size : 1)) return p; throw std::bad_alloc(); }
[[gnu::noinline]] void *operator new[](std::size_t size) { return ::operator new(size); }
[[gnu::noinline]] void operator delete(void *p) noexcept { std::free(p); }
[[gnu::noinline]] void operator delete[](void *p) noexcept { std::free(p); }
[[gnu::noinline]] void operator delete(void *p, std::size_t) noexcept { std::free(p); }
[[gnu::noinline]] void operator delete[](void *p, std::size_t) noexcept { std::free(p); }

namespace {
constexpr double Rate = 48000;
std::string folder;

void putBE(std::vector<uint8_t> &out, uint64_t value, int bytes) { for (int i = bytes - 1; i >= 0; i--) out.push_back(uint8_t((value >> (8 * i)) & 0xFF)); }
// A CAF take: Int16/Int24 integers or Float32 values, interleaved, either byte order.
std::string writeCAF(const char *name, int rate, int channels, int bits, bool isFloat, bool bigEndian, const std::vector<double> &samples) {
    std::vector<uint8_t> out = {'c', 'a', 'f', 'f', 0, 1, 0, 0, 'd', 'e', 's', 'c'};
    putBE(out, 32, 8);
    double r = rate; uint64_t rateBits; std::memcpy(&rateBits, &r, 8); putBE(out, rateBits, 8);
    out.insert(out.end(), {'l', 'p', 'c', 'm'});
    putBE(out, (isFloat ? 1 : 0) | (bigEndian ? 0 : 2), 4); putBE(out, uint64_t(channels * bits / 8), 4); putBE(out, 1, 4); putBE(out, uint64_t(channels), 4); putBE(out, uint64_t(bits), 4);
    out.insert(out.end(), {'d', 'a', 't', 'a'});
    putBE(out, 4 + samples.size() * size_t(bits / 8), 8); putBE(out, 0, 4);
    for (double s : samples) {
        uint32_t word;
        if (isFloat) { const float f = float(s); std::memcpy(&word, &f, 4); }
        else word = uint32_t(int32_t(std::lround(s)));
        const int bytes = bits / 8;
        for (int b = 0; b < bytes; b++) out.push_back(uint8_t((word >> (8 * (bigEndian ? bytes - 1 - b : b))) & 0xFF));
    }
    const std::string path = folder + "/" + name;
    FILE *file = std::fopen(path.c_str(), "wb"); assert(file);
    std::fwrite(out.data(), 1, out.size(), file); std::fclose(file);
    return path;
}
struct Stereo { std::vector<float> l, r; };
bool same(const std::vector<float> &a, const std::vector<float> &b, size_t from = 0, size_t count = SIZE_MAX) {
    count = std::min({count, a.size() - from, b.size() - from});
    return std::memcmp(a.data() + from, b.data() + from, count * sizeof(float)) == 0;
}
// Renders `frames` in 256-frame blocks; paced at `speed` x real time when > 0. Returns the block where
// the transport first moved (lg_tick), or -1.
int render(LGKernel *k, Stereo &out, int frames, double speed = 0) {
    out.l.assign(size_t(frames), 0); out.r.assign(size_t(frames), 0);
    int moved = -1;
    const auto start = std::chrono::steady_clock::now();
    for (int at = 0, block = 0; at < frames; at += 256, block++) {
        const int n = std::min(256, frames - at);
        insideRender = true; lg_render(k, out.l.data() + at, out.r.data() + at, n); insideRender = false;
        if (moved < 0 && lg_tick(k) > 0) moved = block;
        if (speed > 0) std::this_thread::sleep_until(start + std::chrono::duration<double>((at + n) / Rate / speed));
    }
    return moved;
}
LGKernel *song(double bpm, int end, int loop) {
    LGKernel *k = lg_create(Rate);
    const LGNote none[1] = {};
    assert(lg_submit(k, none, 0, bpm, 0, end, loop, 1));
    return k;
}
// mode 0: no streams (RAM layout), 1: synchronous, 2: live reader (every pass `delayMs` late).
void streams(LGKernel *k, int mode, int delayMs = 0) {
    if (mode == 0) return;
    assert(lg_take_stream_config(k, 48, 16384, 4096) == 1 && lg_stream_start(k, mode == 2 ? 1 : 0) == 1);
    if (delayMs > 0) assert(lg_stream_debug(k, delayMs * 1000, 0) == 1);
}
}

int main() {
    char made[] = "/tmp/grilla-take-stream-XXXXXX";
    assert(mkdtemp(made));
    folder = made;
    constexpr int seconds = 6, frames = int(Rate) * seconds;
    std::vector<double> signal(static_cast<size_t>(frames));
    uint32_t noise = 0x1234567u;
    for (int i = 0; i < frames; i++) { noise ^= noise << 13; noise ^= noise >> 17; noise ^= noise << 5; signal[size_t(i)] = 0.45 * std::sin(i * 0.0213) + 0.1 * (double(noise % 2001) / 1000 - 1); }

    // 1. Streamed = RAM, byte for byte. The RAM take holds exactly the floats the file decodes to.
    const auto compare = [&](const char *name, int bits, bool isFloat, bool bigEndian) {
        std::vector<double> stored(signal.size());
        std::vector<float> decoded(signal.size());
        for (size_t i = 0; i < signal.size(); i++) {
            if (isFloat) { stored[i] = signal[i]; decoded[i] = float(signal[i]); }
            else { const double full = bits == 24 ? 8388608.0 : 32768.0; stored[i] = std::lround(signal[i] * (full - 1)); decoded[i] = float(stored[i]) / float(full); }
        }
        const std::string path = writeCAF(name, 48000, 1, bits, isFloat, bigEndian, stored);
        Stereo ram, disk;
        for (int mode = 0; mode < 2; mode++) {
            LGKernel *k = song(120, 15360, 0);
            streams(k, mode);
            LGAudioClip2 clip{}; clip.lane = 1; clip.startTick = 480; clip.endTick = 480 + 1920 * 4; clip.offsetSeconds = 0.25; clip.gainDB = -2; clip.fadeInSeconds = 0.05f; clip.fadeOutSeconds = 0.3f;
            LGAudioLane lanes[2] = {}; lanes[1].gainDB = -1; lanes[1].pan = 0.3f; lanes[1].audible = 1; lanes[0].audible = 1;
            if (mode == 0) {
                LGAudioBuffer *buffer = lg_audio_create(decoded.data(), int32_t(decoded.size()), 48000);
                const LGAudioClip plain{1, clip.startTick, clip.endTick, clip.offsetSeconds, clip.gainDB, clip.fadeInSeconds, clip.fadeOutSeconds};
                const LGTrackMix mixes[2] = {{0, 0, 1}, {-1, 0.3f, 1}};
                assert(lg_audio_submit(k, &plain, &buffer, 1, mixes, 2) == 1);
                lg_audio_release(buffer);
            } else {
                LGTakeInfo info{};
                LGTakeFile *take = lg_take_open(path.c_str(), &info);
                assert(take && info.bits == bits && info.isFloat == (isFloat ? 1 : 0) && info.bigEndian == (bigEndian ? 1 : 0) && info.frames == frames);
                assert(lg_audio_submit2(k, &clip, nullptr, &take, 1, lanes, 2) == 1);
                lg_take_close(take);
                if (std::string(name) == "float.caf") unlink(path.c_str());   // removed while it plays: still plays
            }
            lg_seek(k, 0); lg_play(k, 1);
            render(k, mode == 0 ? ram : disk, int(Rate * 5));
            lg_destroy(k);
        }
        float peak = 0; for (float v : ram.l) peak = std::max(peak, std::fabs(v));
        assert(peak > 0.05f && same(ram.l, disk.l) && same(ram.r, disk.r));
    };
    renderAllocations = 0;
    compare("float.caf", 32, true, false);
    compare("int24.caf", 24, false, false);
    compare("int24be.caf", 24, false, true);
    compare("int16.caf", 16, false, false);
    compare("floatbe.caf", 32, true, true);
    assert(renderAllocations == 0);

    // A stereo Int24 take on a stereo lane: its left channel equals a RAM take of the left samples on a
    // hard-left mono lane (left output), its right channel a hard-right one (right output).
    {
        std::vector<double> pair(signal.size() * 2);
        std::vector<float> left(signal.size()), right(signal.size());
        for (size_t i = 0; i < signal.size(); i++) {
            pair[2 * i] = std::lround(signal[i] * 8388607); pair[2 * i + 1] = std::lround(-0.7 * signal[signal.size() - 1 - i] * 8388607);
            left[i] = float(pair[2 * i]) / 8388608.f; right[i] = float(pair[2 * i + 1]) / 8388608.f;
        }
        const std::string path = writeCAF("stereo.caf", 48000, 2, 24, false, false, pair);
        Stereo disk, ramLeft, ramRight;
        {
            LGKernel *k = song(120, 15360, 0); streams(k, 1);
            LGTakeFile *take = lg_take_open(path.c_str(), nullptr); assert(take);
            LGAudioClip2 clip{}; clip.startTick = 0; clip.endTick = 7680; clip.offsetSeconds = 0.1;
            LGAudioLane lane{}; lane.audible = 1; lane.stereo = 1;
            assert(lg_audio_submit2(k, &clip, nullptr, &take, 1, &lane, 1) == 1); lg_take_close(take);
            lg_seek(k, 0); lg_play(k, 1); render(k, disk, int(Rate * 4)); lg_destroy(k);
        }
        const auto ramRun = [&](const std::vector<float> &samples, float pan, Stereo &out) {
            LGKernel *k = song(120, 15360, 0);
            LGAudioBuffer *buffer = lg_audio_create(samples.data(), int32_t(samples.size()), 48000);
            const LGAudioClip clip{0, 0, 7680, 0.1, 0, 0, 0}; const LGTrackMix mix{0, pan, 1};
            assert(lg_audio_submit(k, &clip, &buffer, 1, &mix, 1) == 1); lg_audio_release(buffer);
            lg_seek(k, 0); lg_play(k, 1); render(k, out, int(Rate * 4)); lg_destroy(k);
        };
        ramRun(left, -1, ramLeft); ramRun(right, 1, ramRight);
        assert(same(disk.l, ramLeft.l) && same(disk.r, ramRight.r));
    }

    // 2 + 3. A loop with a comp seam and a clip across the seam, 100 cycles: the live reader with every
    // pass 20 ms late equals the synchronous fill byte for byte, after waiting for priming; 0 underruns.
    // 187.5 BPM: a tick is 1/3000 s; the loop is one beat (960 ticks, 0.32 s); 10 ms is 30 ticks.
    {
        std::vector<double> second(signal.size()), third(signal.size());
        for (size_t i = 0; i < signal.size(); i++) { second[i] = 0.5 * std::sin(double(i) * 0.0071); third[i] = signal[signal.size() - 1 - i]; }
        const std::string a = writeCAF("comp-a.caf", 48000, 1, 32, true, false, signal), b = writeCAF("comp-b.caf", 44100, 1, 24, false, false, [&] { std::vector<double> v(second.size()); for (size_t i = 0; i < v.size(); i++) v[i] = std::lround(second[i] * 8388607); return v; }());
        const std::string c = writeCAF("across.caf", 48000, 2, 32, true, true, [&] { std::vector<double> v(third.size() * 2); for (size_t i = 0; i < third.size(); i++) { v[2 * i] = third[i]; v[2 * i + 1] = signal[i]; } return v; }());
        constexpr int cycles = 100, loopFrames = 15360;   // 0.32 s
        Stereo live, offline;
        LGTakeStreamStats liveStats{}, offlineStats{};
        int held = -1;
        for (int mode = 1; mode <= 2; mode++) {
            LGKernel *k = song(187.5, 960, 1);
            streams(k, mode, mode == 2 ? 20 : 0);
            LGTakeFile *takes[3] = {lg_take_open(a.c_str(), nullptr), lg_take_open(b.c_str(), nullptr), lg_take_open(c.c_str(), nullptr)};
            assert(takes[0] && takes[1] && takes[2]);
            LGAudioClip2 clips[3] = {};
            clips[0].lane = 0; clips[0].startTick = 0; clips[0].endTick = 495; clips[0].offsetSeconds = 1.0; clips[0].fadeOutSeconds = 0.01f; clips[0].fadeShape = 1;
            clips[1].lane = 0; clips[1].startTick = 465; clips[1].endTick = 960; clips[1].offsetSeconds = 2.0; clips[1].fadeInSeconds = 0.01f; clips[1].fadeShape = 1;
            clips[2].lane = 1; clips[2].startTick = 0; clips[2].endTick = 960; clips[2].offsetSeconds = 3.0; clips[2].adtCents = 10; clips[2].adtDelayMs = 20; clips[2].seed = 7;
            LGAudioLane lanes[2] = {}; lanes[0].audible = lanes[1].audible = 1; lanes[1].stereo = 1; lanes[0].compRatio = 3; lanes[0].compThresholdDB = -20; lanes[0].compAttackMs = 5; lanes[0].compReleaseMs = 60;
            LGTakeFile *const order[3] = {takes[0], takes[1], takes[2]};
            assert(lg_audio_submit2(k, clips, nullptr, order, 3, lanes, 2) == 1);
            for (auto *t : takes) lg_take_close(t);
            lg_seek(k, 0); lg_play(k, 1);
            renderAllocations = 0;
            // Real time (the 20 ms late passes against the 0.32 s loop; twice real time left no margin on a
            // macOS runner, whose sleeps overshoot).
            const int moved = render(k, mode == 2 ? live : offline, loopFrames * cycles + 4096, mode == 2 ? 1.0 : 0);
            assert(renderAllocations == 0);
            assert(lg_take_stream_stats(k, mode == 2 ? &liveStats : &offlineStats) == 1);
            if (mode == 2) held = moved;
            else assert(moved == 0);
            lg_destroy(k);
        }
        // The live run waited for priming (its first block had nothing yet), then played what the offline run played.
        std::fprintf(stderr, "take_stream loop: held %d, prime waits %d late %d, underruns live %d offline %d\n", held, int(liveStats.primeWaits),
                     int(liveStats.primeLate), int(liveStats.underruns), int(offlineStats.underruns));
        assert(held >= 1 && liveStats.primeWaits == 1 && liveStats.primeLate == 0 && liveStats.underruns == 0 && offlineStats.underruns == 0);
        const size_t shift = size_t(held) * 256, count = size_t(loopFrames) * cycles;
        for (size_t i = 0; i < shift; i++) assert(live.l[i] == 0 && live.r[i] == 0);
        assert(std::memcmp(live.l.data() + shift, offline.l.data(), count * sizeof(float)) == 0 && std::memcmp(live.r.data() + shift, offline.r.data(), count * sizeof(float)) == 0);
        float peak = 0; for (size_t i = 0; i < count; i++) peak = std::max(peak, std::fabs(offline.l[i]));
        assert(peak > 0.05f && liveStats.requests >= 3 && liveStats.peak <= 48 && liveStats.bytesRead > 0);
        std::printf("take_stream: 100 loop cycles with a comp seam and a clip across the seam, reader 20 ms late: held %d block(s) for priming, then = offline byte for byte, 0 underruns, %llu streams, peak %u slots\n",
                    held, static_cast<unsigned long long>(liveStats.requests), liveStats.peak);
    }

    // Failing reads: the clip fades out over 5 ms from its last sample (no click) and counts one underrun.
    {
        std::vector<double> smooth(signal.size());
        for (size_t i = 0; i < smooth.size(); i++) smooth[i] = 0.45 * std::sin(double(i) * 0.0213);
        const std::string path = writeCAF("fail.caf", 48000, 1, 32, true, false, smooth);
        LGKernel *k = song(120, 15360, 0); streams(k, 2);
        LGTakeFile *take = lg_take_open(path.c_str(), nullptr); assert(take);
        LGAudioClip2 clip{}; clip.startTick = 0; clip.endTick = 7680;
        LGAudioLane lane{}; lane.audible = 1;
        assert(lg_audio_submit2(k, &clip, nullptr, &take, 1, &lane, 1) == 1); lg_take_close(take);
        lg_seek(k, 0); lg_play(k, 1);
        Stereo first, rest;
        render(k, first, int(Rate * 0.5), 1.0);
        assert(lg_stream_debug(k, 0, 1) == 1);
        render(k, rest, int(Rate * 1.5), 1.0);
        LGTakeStreamStats stats{}; assert(lg_take_stream_stats(k, &stats) == 1);
        float jump = 0, tail = 0;
        for (size_t i = 1; i < rest.l.size(); i++) jump = std::max(jump, std::fabs(rest.l[i] - rest.l[i - 1]));
        for (size_t i = rest.l.size() - 4800; i < rest.l.size(); i++) tail = std::max(tail, std::fabs(rest.l[i]));
        assert(stats.underruns >= 1 && tail == 0 && jump < 0.02f);
        lg_destroy(k);
    }
    for (const char *name : {"int24.caf", "int24be.caf", "int16.caf", "floatbe.caf", "stereo.caf", "comp-a.caf", "comp-b.caf", "across.caf", "fail.caf"}) unlink((folder + "/" + name).c_str());
    rmdir(made);
    std::puts("take_stream: streamed = RAM byte for byte (Float32, Int24 LE/BE, Int16, stereo); live reader = offline after priming; loop and comp seams prefetched over 100 cycles at 20 ms read delay with 0 underruns; unlinked takes keep playing; failing reads fade out; 0 render allocations");
}
