// Bit-identical arithmetic on every platform (Linux tests, macOS, iPhone): no fused multiply-add contraction,
// which arm64 clang otherwise applies (audio_lanes and basic_pitch differed on Apple silicon).
#if defined(__clang__)
#pragma clang fp contract(off)
#endif
// 61 · The render front (GrillaFront.h; group P): between the audio callback and the kernel, outside
// GrillaKernel.cpp. Idle it is the straight-through lg_render_midi call (bit-identical to build 60). It splits a
// block at a scheduled host time for the room's start and stop (group J), and in practice it stretches the whole
// studio output with Signalsmith Stretch (MIT, vendored by build 60 in ThirdParty/signalsmith): rate 0.5…1 keeps
// the pitch, a transpose moves it, MIDI parts follow the speed because they are part of the mix.
//
// Real time: both stretchers (the default preset and the cheaper one for A13) and every buffer are made in
// lg_render_front_create on the control thread and warmed up there, so rendering never allocates
// (render_front_test counts operator new). Settings cross threads as atomics; the schedule as a seqlock.
#include "GrillaFront.h"
#include "ThirdParty/signalsmith/signalsmith-stretch.h"
#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstring>
#include <memory>
#include <new>
#include <vector>

namespace {

using Stretch = signalsmith::stretch::SignalsmithStretch<float>;
constexpr double Pi = 3.14159265358979323846;
constexpr double BeatTicks = 960, BarTicks = 3840;
constexpr int RingSize = 1024;
constexpr int MaxClicks = 8;
static_assert(std::atomic<double>::is_always_lock_free && std::atomic<float>::is_always_lock_free, "the front's settings are lock-free");

/// A stretch of kernel input: where it starts in the input stream, its length and the kernel's tick before and
/// after it (the tick of the frame before it and of its last frame).
struct Chunk { int64_t start = 0; int32_t frames = 0; double tick0 = 0, tick1 = 0; };

/// Direct: the kernel's own output (with the click, the count-in, the gain or a scheduled split).
/// Restart: the old sound fades out while the stretcher's pre-roll is pulled from the new place.
/// Stretch: the stretched output. Release: the stretched sound crossfades back to the direct one.
enum class Mode { Direct, Restart, Stretch, Release };

/// Signalsmith reads planar input through `inputs[c][i]`; this offsets every channel by `offset`.
struct Planar {
    float *const *channels;
    int offset;
    const float *operator[](int c) const { return channels[c] + offset; }
};

}

struct LGRenderFront {
    double sampleRate = 48000;
    int maxFrames = 0;
    int fadeFrames = 480;
    // Control → render.
    std::atomic<float> rate{1}, semitones{0}, gainDB{0};
    std::atomic<int> click{0}, cheaper{0}, countIn{0};
    std::atomic<double> bpm{0}, loopStart{0}, loopEnd{0};
    std::atomic<uint32_t> scheduleSequence{0};
    std::atomic<uint64_t> scheduleHost{0};
    std::atomic<double> scheduleTick{0};
    std::atomic<int> schedulePlay{0};
    std::atomic<double> seekTick{-1};
    // Render → control.
    std::atomic<double> heard{-1};
    std::atomic<int> latency{0};

    // Render thread only.
    std::unique_ptr<Stretch> stretchers[2];
    int prerollCapacity = 0;
    Mode mode = Mode::Direct;
    int active = 0, fading = -1;
    float stretchLevel = 0, directLevel = 1;
    bool fadeDirect = false;
    float appliedSemitones[2] = {0, 0};
    double accumulator = 0;
    std::vector<float> queue[2];
    float *queuePointers[2] = {nullptr, nullptr};
    int queued = 0, queueCapacity = 0;
    int64_t queueStart = 0, cursor = 0;
    std::vector<float> zeros, scratch[2];
    float *zeroPointers[2] = {nullptr, nullptr};
    Chunk ring[RingSize];
    int ringNext = 0, ringCount = 0;
    int clickStarts[MaxClicks] = {};
    bool clickAccents[MaxClicks] = {};
    int clickCount = 0, clickAge = -1, clickLength = 0;
    double clickPhase = 0, clickStep = 0;
    bool countArmed = false;
    uint32_t scheduleSeen = 0;
    bool hasSchedule = false;
    uint64_t scheduledHost = 0;
    double scheduledTick = 0;
    int scheduledPlay = 0;
    double gainNow = 1;

    // MARK: Input

    void record(int64_t start, int frames, double tick0, double tick1) {
        ring[ringNext] = Chunk{start, int32_t(frames), tick0, tick1};
        ringNext = (ringNext + 1) % RingSize;
        ringCount = std::min(RingSize, ringCount + 1);
    }

    double loopLength(double start, double end) const { return end > start ? end - start : 0; }

    /// The tick of input frame `index` (the kernel input stream), from the chunks pulled lately.
    double tickAt(int64_t index, double loopS, double loopE) const {
        if (ringCount == 0) return -1;
        const double span = loopLength(loopS, loopE);
        for (int n = 0; n < ringCount; n++) {
            const Chunk &c = ring[(ringNext - 1 - n + RingSize) % RingSize];
            if (c.start > index && n + 1 < ringCount) continue;
            if (index >= c.start + c.frames) return c.tick1;
            double d = c.tick1 - c.tick0;
            if (d < 0 && span > 0) d += span;
            if (d < 0) return c.tick1;   // a seek inside the chunk: no interpolation across it
            const double fraction = c.frames > 0 ? double(std::max<int64_t>(0, index - c.start) + 1) / c.frames : 1;
            double tick = c.tick0 + std::min(1.0, fraction) * d;
            if (span > 0 && tick >= loopE) tick -= span;
            return tick;
        }
        return ring[(ringNext - ringCount + RingSize) % RingSize].tick0;
    }

    /// Renders `frames` kernel frames into `left`/`right`, split at a scheduled transport change (`split`) and at
    /// the loop seam for a count-in; every piece is recorded in the ring. Returns true when the transport jumped
    /// (a play start, or a move the tempo and the loop cannot explain).
    bool pull(LGKernel *k, LGMIDIHub *hub, uint64_t host, double tps, float *left, float *right, int frames, bool split,
              double tempo, double loopS, double loopE, bool counting) {
        bool jumped = false;
        int done = 0;
        const double tp = tempo > 0 ? tempo * BeatTicks / (60 * sampleRate) : 0;
        while (done < frames) {
            int piece = std::min(maxFrames, frames - done);
            // The room's start or stop lands on its exact frame (1:1 output only; a stretched block takes it at once).
            bool applyNow = false;
            if (hasSchedule) {
                const uint64_t at = host + uint64_t(tps > 0 ? double(done) * tps / sampleRate : 0);
                if (!split || tps <= 0 || scheduledHost <= at) applyNow = true;
                else {
                    const double offset = std::floor(double(scheduledHost - at) * sampleRate / tps + 0.5);
                    if (offset < piece) { if (offset <= 0) applyNow = true; else piece = int(offset); }
                }
            }
            if (applyNow) {
                if (scheduledPlay) { lg_seek(k, int(std::max(0.0, scheduledTick))); lg_play(k, 1); } else lg_play(k, 0);
                hasSchedule = false;
                countArmed = false;
            }
            // Count-in before each pass: lg_countin exactly at the frame where the kernel would wrap.
            bool armAfter = false;
            if (counting && tp > 0 && loopE > loopS && !countArmed && lg_playing(k) && lg_countremaining(k) == 0) {
                const double position = lg_tick(k);
                if (position >= loopS && position < loopE) {
                    const double seam = std::ceil((loopE - 0.5 * tp - position) / tp - 1);
                    if (seam >= 0 && seam < piece) { if (seam == 0) { armAfter = false; lg_countin(k, int(std::lround(4 * 60 / tempo * sampleRate))); countArmed = true; } else { piece = int(seam); armAfter = true; } }
                }
            }
            const int wasPlaying = lg_playing(k);
            const double tick0 = lg_tick(k);
            const uint64_t at = host + uint64_t(tps > 0 ? double(done) * tps / sampleRate : 0);
            lg_render_midi(k, hub, at, tps, left + done, right + done, piece);
            const double tick1 = lg_tick(k);
            const int nowPlaying = lg_playing(k);
            if (armAfter) { lg_countin(k, int(std::lround(4 * 60 / tempo * sampleRate))); countArmed = true; }
            if (!nowPlaying) countArmed = false;
            if (countArmed && tick1 + tp < tick0) countArmed = false;   // wrapped after its count-in
            bool jumpHere = false;
            if (!wasPlaying && nowPlaying) jumpHere = true;
            else if (wasPlaying && nowPlaying && tp > 0 && !countArmed && lg_countremaining(k) == 0) {
                double advance = tick1 - tick0;
                const double span = loopLength(loopS, loopE), tolerance = 2 * tp + 0.005 * piece * tp + 1e-6;   // the room's tempo trim moves ≤ 0.2 %
                if (advance < -tolerance && span > 0) advance += span;
                if (advance < -tolerance || advance > piece * tp + tolerance) jumpHere = true;
            }
            // A stopped transport does not move; a jump starts where it landed (no interpolation across it).
            const double from = !nowPlaying ? tick1 : jumpHere ? (tp > 0 ? std::max(0.0, tick1 - piece * tp) : tick1) : tick0;
            record(cursor, piece, from, tick1);
            cursor += piece;
            done += piece;
            jumped = jumped || jumpHere;
        }
        return jumped;
    }

    /// Pulls `frames` into the stretch queue.
    bool pullQueued(LGKernel *k, LGMIDIHub *hub, uint64_t host, double tps, int frames, double tempo, double loopS, double loopE, bool counting) {
        frames = std::min(frames, queueCapacity - queued);
        if (frames <= 0) return false;
        const bool jumped = pull(k, hub, host, tps, queue[0].data() + queued, queue[1].data() + queued, frames, false, tempo, loopS, loopE, counting);
        queued += frames;
        return jumped;
    }

    void consume(int frames) {
        frames = std::min(frames, queued);
        if (frames <= 0) return;
        for (int c = 0; c < 2; c++) std::memmove(queue[c].data(), queue[c].data() + frames, size_t(queued - frames) * sizeof(float));
        queued -= frames;
        queueStart += frames;
    }

    // MARK: Stretch

    Stretch &stretcher(int index) { return *stretchers[index]; }

    int preroll(int index, float r) { return stretcher(index).inputLatency() + int(std::lround(double(r) * stretcher(index).outputLatency())); }

    /// Starts over from the transport's new place: the sound that plays now fades out (the stretched one, or the
    /// direct one when the stretch was off) and the next frames pulled become the pre-roll.
    void restart(bool fromDirect) {
        if (mode == Mode::Stretch || mode == Mode::Release) fading = mode == Mode::Stretch ? active : fading;
        if (mode == Mode::Direct) fading = -1;
        fadeDirect = fromDirect;
        if (fromDirect && mode == Mode::Direct) directLevel = 1;
        mode = Mode::Restart;
        queued = 0;
        queueStart = cursor;
        accumulator = 0;
        countArmed = false;
    }

    /// Writes the fading stretcher's output (fed silence) times its falling level into `left`/`right` (added).
    void fadeStretched(int index, float *left, float *right, int frames, float target) {
        if (index < 0 || stretchLevel <= 0) { if (target <= 0) stretchLevel = 0; return; }
        float *out[2] = {scratch[0].data(), scratch[1].data()};
        const int input = std::max(1, int(std::lround(double(rate.load(std::memory_order_relaxed)) * frames)));
        stretcher(index).process(Planar{zeroPointers, 0}, std::min(input, maxFrames), out, frames);
        const float step = 1.f / float(fadeFrames);
        for (int i = 0; i < frames; i++) {
            stretchLevel = target < stretchLevel ? std::max(target, stretchLevel - step) : std::min(target, stretchLevel + step);
            left[i] += out[0][i] * stretchLevel;
            right[i] += out[1][i] * stretchLevel;
        }
    }

    // MARK: Click

    void scheduleClicks(double heard0, double heard1, int frames, double tempo, double loopS, double loopE) {
        clickCount = 0;
        if (tempo <= 0 || heard0 < 0 || heard1 < 0) return;
        const double span = loopLength(loopS, loopE), tp = tempo * BeatTicks / (60 * sampleRate);
        if (span > 0 && heard1 < heard0) heard1 += span;
        if (heard1 <= heard0 || heard1 - heard0 > 2 * frames * tp + 2 * tp) return;   // stopped, counting in, or a jump
        for (double beat = std::floor(heard0 / BeatTicks) + 1; beat * BeatTicks <= heard1 && clickCount < MaxClicks; beat++) {
            double tick = beat * BeatTicks;
            const int at = std::clamp(int(std::lround((tick - heard0) / (heard1 - heard0) * frames)), 0, frames - 1);
            if (span > 0 && tick >= loopE) tick -= span;
            clickStarts[clickCount] = at;
            clickAccents[clickCount] = std::fmod(tick, BarTicks) < 0.5;
            clickCount++;
        }
    }

    void writeClicks(float *left, float *right, int frames) {
        int next = 0;
        const double attack = sampleRate * 0.001, decay = sampleRate * 0.008;
        for (int i = 0; i < frames; i++) {
            if (next < clickCount && clickStarts[next] == i) {
                clickAge = 0;
                clickPhase = 0;
                clickStep = 2 * Pi * (clickAccents[next] ? 2093.0 : 1046.5) / sampleRate;
                next++;
            }
            if (clickAge < 0) continue;
            if (clickAge >= clickLength) { clickAge = -1; continue; }
            const double envelope = std::min(1.0, clickAge / attack) * std::exp(-clickAge / decay);
            const float value = float(0.3 * envelope * std::sin(clickPhase));
            left[i] += value;
            right[i] += value;
            clickPhase += clickStep;
            clickAge++;
        }
    }

    // MARK: Block

    void applyGain(float *left, float *right, int frames) {
        const float db = gainDB.load(std::memory_order_relaxed);
        const double target = db <= -120 ? 0.0 : std::pow(10.0, double(db) / 20);
        if (target == 1.0 && gainNow == 1.0) return;
        // Double precision, so the ramp reaches 1 and snaps (in float it stalls 7e-6 short of it).
        const double coefficient = 1 - std::exp(-1 / (sampleRate * 0.005));
        for (int i = 0; i < frames; i++) {
            gainNow += (target - gainNow) * coefficient;
            if (std::fabs(target - gainNow) < 1e-6) gainNow = target;
            left[i] = float(left[i] * gainNow);
            right[i] = float(right[i] * gainNow);
        }
    }

    void readSchedule() {
        const uint32_t first = scheduleSequence.load(std::memory_order_acquire);
        if (first == scheduleSeen || (first & 1u)) return;
        const uint64_t host = scheduleHost.load(std::memory_order_relaxed);
        const double tick = scheduleTick.load(std::memory_order_relaxed);
        const int play = schedulePlay.load(std::memory_order_relaxed);
        std::atomic_thread_fence(std::memory_order_acquire);
        if (scheduleSequence.load(std::memory_order_relaxed) != first) return;
        scheduleSeen = first;
        hasSchedule = true;
        scheduledHost = host;
        scheduledTick = tick;
        scheduledPlay = play;
    }

    /// Nothing to do: no stretch, click, count-in, schedule, seek or gain, and no fade in progress.
    bool idle() {
        readSchedule();
        if (mode != Mode::Direct || hasSchedule || gainNow != 1.0 || gainDB.load(std::memory_order_relaxed) != 0.f) return false;
        if (seekTick.load(std::memory_order_relaxed) >= 0) return false;
        const float r = rate.load(std::memory_order_relaxed), semis = semitones.load(std::memory_order_relaxed);
        if (r < 0.9995f || std::fabs(semis) > 1e-4f) return false;
        const double tempo = bpm.load(std::memory_order_relaxed);
        if (tempo <= 0) return true;
        return click.load(std::memory_order_relaxed) == 0 && !(countIn.load(std::memory_order_relaxed) != 0 && loopEnd.load(std::memory_order_relaxed) > loopStart.load(std::memory_order_relaxed));
    }

    void block(LGKernel *k, LGMIDIHub *hub, uint64_t host, double tps, float *left, float *right, int frames) {
        const float r = std::clamp(rate.load(std::memory_order_relaxed), 0.5f, 1.f);
        const float semis = std::clamp(semitones.load(std::memory_order_relaxed), -6.f, 6.f);
        const double tempo = bpm.load(std::memory_order_relaxed), loopS = loopStart.load(std::memory_order_relaxed), loopE = loopEnd.load(std::memory_order_relaxed);
        const bool clicking = click.load(std::memory_order_relaxed) != 0 && tempo > 0;
        const bool counting = countIn.load(std::memory_order_relaxed) != 0 && tempo > 0 && loopE > loopS;
        const bool stretchWanted = r < 0.9995f || std::fabs(semis) > 1e-4f;
        const int wanted = cheaper.load(std::memory_order_relaxed) != 0 ? 1 : 0;
        const double seek = seekTick.exchange(-1, std::memory_order_acq_rel);

        if (seek >= 0) {
            lg_seek(k, int(std::min(2147483647.0, seek)));
            countArmed = false;
            if (mode == Mode::Stretch || mode == Mode::Restart) restart(false);
        }
        // Turning the stretch on or off, or a change of preset.
        if (stretchWanted && (mode == Mode::Direct || mode == Mode::Release)) { active = wanted; restart(true); }
        else if (stretchWanted && mode == Mode::Stretch && wanted != active) { fading = active; restart(false); fading = active; active = wanted; }
        else if (!stretchWanted && (mode == Mode::Stretch || mode == Mode::Restart)) {
            // Back to the direct sound: it rises from where it is (silent unless a restart from it was still fading).
            if (mode == Mode::Stretch) { fading = active; directLevel = 0; }
            else if (!fadeDirect) directLevel = 0;
            mode = Mode::Release;
            queued = 0;
        }
        if (std::fabs(appliedSemitones[active] - semis) > 1e-5f) {
            stretcher(active).setTransposeSemitones(semis, float(8000 / sampleRate));
            appliedSemitones[active] = semis;
        }

        const int64_t blockStart = cursor;
        double heard0 = -1, heard1 = -1;
        const float step = 1.f / float(fadeFrames);
        switch (mode) {
        case Mode::Direct:
        case Mode::Release: {
            pull(k, hub, host, tps, left, right, frames, true, tempo, loopS, loopE, counting);
            if (mode == Mode::Release) {
                for (int i = 0; i < frames; i++) { directLevel = std::min(1.f, directLevel + step); left[i] *= directLevel; right[i] *= directLevel; }
                fadeStretched(fading, left, right, frames, 0);
                if (stretchLevel <= 0 && directLevel >= 1) { mode = Mode::Direct; fading = -1; }
            }
            heard0 = tickAt(blockStart, loopS, loopE);
            heard1 = tickAt(blockStart + frames - 1, loopS, loopE);
            latency.store(0, std::memory_order_relaxed);
            break;
        }
        case Mode::Restart: {
            std::fill(left, left + frames, 0.f);
            std::fill(right, right + frames, 0.f);
            if (fadeDirect && directLevel > 0) {
                // The direct sound plays on as it fades; its frames are the start of the pre-roll.
                const int before = queued;
                pullQueued(k, hub, host, tps, frames, tempo, loopS, loopE, false);
                for (int i = 0; i < frames && before + i < queued; i++) {
                    directLevel = std::max(0.f, directLevel - step);
                    left[i] = queue[0][size_t(before + i)] * directLevel;
                    right[i] = queue[1][size_t(before + i)] * directLevel;
                }
            }
            fadeStretched(fading, left, right, frames, 0);
            const int needed = preroll(active, r);
            // The rest of the pre-roll once the direct sound has faded (pulling ahead earlier would make it jump).
            if (queued < needed && !(fadeDirect && directLevel > 0)) pullQueued(k, hub, host, tps, std::min(needed - queued, 3 * frames + 64), tempo, loopS, loopE, false);
            if (queued >= needed && stretchLevel <= 0 && (!fadeDirect || directLevel <= 0)) {
                // The pre-roll's input rises over 10 ms: a seek into the middle of a sound starts with a step the
                // stretcher would smear across its window (the kernel alone clicks there).
                for (int i = 0; i < std::min(fadeFrames, needed); i++) {
                    const float g = float(i) / float(fadeFrames);
                    queue[0][size_t(i)] *= g;
                    queue[1][size_t(i)] *= g;
                }
                Stretch &s = stretcher(active);
                s.outputSeek(Planar{queuePointers, 0}, needed);
                consume(needed);
                mode = Mode::Stretch;
                fading = -1;
                stretchLevel = 0;
                accumulator = 0;
            }
            const double resume = queued > 0 || mode == Mode::Stretch ? tickAt(queueStart - (mode == Mode::Stretch ? needed : 0), loopS, loopE) : lg_tick(k);
            heard0 = heard1 = resume;
            latency.store(int(std::lround(stretcher(active).inputLatency() / r + stretcher(active).outputLatency())), std::memory_order_relaxed);
            break;
        }
        case Mode::Stretch: {
            accumulator += double(r) * frames;
            const int input = int(std::floor(accumulator));
            accumulator -= input;
            const int before = queued;
            bool jumped = false;
            if (queued < input) jumped = pullQueued(k, hub, host, tps, input - queued, tempo, loopS, loopE, counting);
            if (jumped) {
                // Keep only what was pulled after the jump: it starts the pre-roll.
                consume(before);
                const int keep = queued;
                restart(false);
                queued = keep;
                queueStart = cursor - keep;
                std::fill(left, left + frames, 0.f);
                std::fill(right, right + frames, 0.f);
                fadeStretched(fading, left, right, frames, 0);
                heard0 = heard1 = -1;
                break;
            }
            const int fed = std::min(input, queued);
            const int lag = preroll(active, r);
            heard0 = tickAt(queueStart - lag, loopS, loopE);
            heard1 = tickAt(queueStart + fed - lag, loopS, loopE);
            float *out[2] = {left, right};
            stretcher(active).process(Planar{queuePointers, 0}, fed, out, frames);
            consume(fed);
            if (stretchLevel < 1) for (int i = 0; i < frames; i++) { stretchLevel = std::min(1.f, stretchLevel + step); left[i] *= stretchLevel; right[i] *= stretchLevel; }
            latency.store(int(std::lround(stretcher(active).inputLatency() / r + stretcher(active).outputLatency())), std::memory_order_relaxed);
            break;
        }
        }
        if (clicking) { scheduleClicks(heard0, heard1, frames, tempo, loopS, loopE); writeClicks(left, right, frames); }
        else clickAge = -1;
        applyGain(left, right, frames);
        heard.store(heard1, std::memory_order_relaxed);
    }
};

extern "C" {

LGRenderFront *lg_render_front_create(double sampleRate, int maxFrames) {
    if (!std::isfinite(sampleRate) || sampleRate < 8000 || sampleRate > 192000 || maxFrames < 1 || maxFrames > 4096) return nullptr;
    std::unique_ptr<LGRenderFront> f(new (std::nothrow) LGRenderFront());
    if (!f) return nullptr;
    try {
        f->sampleRate = sampleRate;
        f->maxFrames = maxFrames;
        f->fadeFrames = std::max(32, int(std::lround(sampleRate * 0.01)));
        f->clickLength = int(std::lround(sampleRate * 0.035));
        for (int index = 0; index < 2; index++) {
            f->stretchers[index].reset(new Stretch(0x4c475246L + index));   // seeded: renders are repeatable
            // Not Signalsmith's own presets: a 0.16 s block (4× overlap) keeps a transpose within ±2 cents on a
            // 440 Hz sine (0.12 s was 4.5 cents off); the cheaper one keeps 3× overlap (presetCheaper's 2.5× moved a
            // stretched 220 Hz sine by 12 cents) and no split computation (its outputSeek pre-roll clicked by 9–11 dB).
            // Measured in render_front_test.
            if (index == 0) f->stretchers[index]->configure(2, int(sampleRate * 0.16), int(sampleRate * 0.04), false);
            else f->stretchers[index]->configure(2, int(sampleRate * 0.12), int(sampleRate * 0.04), false);
            f->stretchers[index]->setTransposeSemitones(0, float(8000 / sampleRate));
            f->prerollCapacity = std::max(f->prerollCapacity, f->stretchers[index]->inputLatency() + f->stretchers[index]->outputLatency() + 2);
        }
        f->queueCapacity = f->prerollCapacity + 5 * maxFrames + 128;
        for (int c = 0; c < 2; c++) {
            f->queue[c].assign(size_t(f->queueCapacity), 0.f);
            f->queuePointers[c] = f->queue[c].data();
            f->scratch[c].assign(size_t(maxFrames), 0.f);
        }
        f->zeros.assign(size_t(maxFrames) + 8, 0.f);
        f->zeroPointers[0] = f->zeroPointers[1] = f->zeros.data();
        // Warm-up on the control thread: every path the render thread takes (process at both ends of the rate
        // range, a transpose, outputSeek) runs once on noise, so any first-use growth happens here.
        uint32_t seed = 0x2545f491u;
        for (int c = 0; c < 2; c++) for (int i = 0; i < f->queueCapacity; i++) { seed = seed * 1664525u + 1013904223u; f->queue[c][size_t(i)] = float(int32_t(seed) >> 8) / 8388608.f * 0.5f; }
        for (int index = 0; index < 2; index++) {
            Stretch &s = *f->stretchers[index];
            float *out[2] = {f->scratch[0].data(), f->scratch[1].data()};
            const int block = std::min(maxFrames, 256);
            for (float r : {0.5f, 1.f}) {
                s.setTransposeSemitones(r < 1 ? 3.f : 0.f, float(8000 / sampleRate));
                s.outputSeek(Planar{f->queuePointers, 0}, f->preroll(index, r));
                for (int pass = 0, at = 0; pass < 16; pass++) {
                    const int input = int(std::lround(r * block));
                    if (at + input > f->queueCapacity) at = 0;
                    s.process(Planar{f->queuePointers, at}, input, out, block);
                    at += input;
                }
                s.process(Planar{f->zeroPointers, 0}, block / 2, out, block);
            }
            s.setTransposeSemitones(0, float(8000 / sampleRate));
            s.reset();
        }
        for (int c = 0; c < 2; c++) std::fill(f->queue[c].begin(), f->queue[c].end(), 0.f);
    } catch (...) {
        return nullptr;
    }
    return f.release();
}

int lg_render_front_schedule(LGRenderFront *f, uint64_t hostTime, double tick, int play) {
    if (!f || hostTime == 0 || !std::isfinite(tick) || tick < 0 || (play != 0 && play != 1)) return 0;
    const uint32_t sequence = f->scheduleSequence.load(std::memory_order_relaxed);
    f->scheduleSequence.store(sequence + 1, std::memory_order_relaxed);
    std::atomic_thread_fence(std::memory_order_release);
    f->scheduleHost.store(hostTime, std::memory_order_relaxed);
    f->scheduleTick.store(tick, std::memory_order_relaxed);
    f->schedulePlay.store(play, std::memory_order_relaxed);
    f->scheduleSequence.store(sequence + 2, std::memory_order_release);
    return 1;
}

int lg_render_front_practice(LGRenderFront *f, float rate, float semitones, int click, int cheaper) {
    if (!f || !std::isfinite(rate) || !std::isfinite(semitones) || rate < 0.5f - 1e-6f || rate > 1.f + 1e-6f || semitones < -6.f - 1e-6f || semitones > 6.f + 1e-6f) return 0;
    f->rate.store(std::clamp(rate, 0.5f, 1.f), std::memory_order_relaxed);
    f->semitones.store(std::clamp(semitones, -6.f, 6.f), std::memory_order_relaxed);
    f->click.store(click ? 1 : 0, std::memory_order_relaxed);
    f->cheaper.store(cheaper ? 1 : 0, std::memory_order_relaxed);
    return 1;
}

int lg_render_front_transport(LGRenderFront *f, double bpm, double loopStartTick, double loopEndTick, int countIn) {
    if (!f || !std::isfinite(bpm) || !std::isfinite(loopStartTick) || !std::isfinite(loopEndTick) || (bpm != 0 && (bpm < 20 || bpm > 400)) || loopStartTick < 0) return 0;
    f->bpm.store(bpm, std::memory_order_relaxed);
    f->loopStart.store(loopEndTick > loopStartTick ? loopStartTick : 0, std::memory_order_relaxed);
    f->loopEnd.store(loopEndTick > loopStartTick ? loopEndTick : 0, std::memory_order_relaxed);
    f->countIn.store(countIn ? 1 : 0, std::memory_order_relaxed);
    return 1;
}

int lg_render_front_seek(LGRenderFront *f, double tick) {
    if (!f || !std::isfinite(tick) || tick < 0) return 0;
    f->seekTick.store(std::floor(tick), std::memory_order_release);
    return 1;
}

int lg_render_front_gain(LGRenderFront *f, float gainDB) {
    if (!f || std::isnan(gainDB) || gainDB > 0) return 0;
    f->gainDB.store(std::max(gainDB, -200.f), std::memory_order_relaxed);
    return 1;
}

double lg_render_front_position(LGRenderFront *f, LGKernel *k) {
    const double heard = f ? f->heard.load(std::memory_order_relaxed) : -1;
    if (heard >= 0) return heard;
    return k ? lg_tick(k) : 0;
}

int lg_render_front_latency(LGRenderFront *f) { return f ? f->latency.load(std::memory_order_relaxed) : 0; }

void lg_render_front_render(LGRenderFront *f, LGKernel *k, LGMIDIHub *hub, uint64_t hostTime, double hostTicksPerSecond, float *left, float *right, int frames) {
    if (!f) { lg_render_midi(k, hub, hostTime, hostTicksPerSecond, left, right, frames); return; }
    if (!k || frames <= 0) return;
    if (f->idle()) {
        // Idle: the build-60 call, whole, so the output is bit-identical.
        lg_render_midi(k, hub, hostTime, hostTicksPerSecond, left, right, frames);
        f->heard.store(-1, std::memory_order_relaxed);
        f->latency.store(0, std::memory_order_relaxed);
        f->clickAge = -1;
        return;
    }
    for (int done = 0; done < frames;) {
        const int piece = std::min(f->maxFrames, frames - done);
        const uint64_t host = hostTime == 0 || hostTicksPerSecond <= 0 ? hostTime : hostTime + uint64_t(double(done) * hostTicksPerSecond / f->sampleRate);
        f->block(k, hub, host, hostTicksPerSecond, left + done, right + done, piece);
        done += piece;
    }
}

void lg_render_front_destroy(LGRenderFront *f) { delete f; }

}
