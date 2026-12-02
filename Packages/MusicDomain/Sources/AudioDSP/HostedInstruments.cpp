// Bit-identical arithmetic on every platform (Linux tests, macOS, iPhone): no fused multiply-add contraction,
// which arm64 clang otherwise applies (audio_lanes and basic_pitch differed on Apple silicon).
#if defined(__clang__)
#pragma clang fp contract(off)
#endif
// 61 · Hosted instrument slots (BUILD61_ARCHITECT §A3.2; HostedInstruments.hpp has the per-sample order).
//
// A slot is Free, Waiting (attached on the control thread, not yet seen by the render thread), Playing or
// Leaving (detached; its strip fades out over 10 ms while its unit still renders, then it is Free again and
// lg_hosted_released answers 1). The control thread moves Free → Waiting (attach), Waiting → Free (a detach
// before the render thread saw it) and Playing → Leaving (detach); the render thread moves Waiting → Playing
// and Leaving → Free. Everything else a slot holds after Waiting is render-owned.
//
// D = LG_HOSTED_SUBBLOCK + the largest latency of the slots that play. A slot's output for sub-block n is
// rendered after its last frame and read 128 + Lmax − L frames late, so a note sequenced at frame t sounds at
// t + D on every slot, and the internal sum waits exactly D frames. A change of D (and a slot that needs one)
// is adopted while the transport is stopped, at a seek or at a loop seam, with a 10 ms crossfade between the
// two delays; a slot whose latency fits under the D in force starts at once. The internal line (the mix before the
// room: reverb tails are not in it) is written from the block a slot is first waiting, as a transparent pass-through
// while D is 0. A larger D is adopted once the line holds that many frames, or at once when the mix has been exactly
// silent since the line started (nothing to lose: an export's warm-up, a stopped studio), so the crossfade is
// between two real copies of the mix, never into a gap. While stopped this is checked every frame, so a slot starts
// on an exact frame whatever the block size.
#include "HostedInstruments.hpp"
#include <algorithm>
#include <array>
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstring>
#include <memory>
#include <new>

namespace grilla::hosted {

namespace {
constexpr int Sub = LG_HOSTED_SUBBLOCK;
constexpr int Slots_ = LG_HOSTED_SLOTS;
constexpr int Tracks = 8;                      // the kernel's MaxTracks
constexpr int Ring = 16384, Mask = Ring - 1;   // ≥ 2 × (128 + LG_HOSTED_MAX_LATENCY); a multiple of 128
constexpr int OffTable = 256;                  // pending note-offs per slot
constexpr int Queue = LG_HOSTED_EVENTS;        // events queued per sub-block
constexpr int Reserve = 34;                    // kept for all notes off: CC64 and CC123 on 16 channels, 2 spare
constexpr int Lines = 5;                       // left, right, room send, delay send, metronome cue
constexpr int IdleMinimum = 2048;              // frames of silence before an idle unit sleeps (at least)
constexpr float SilentLevel = 1e-6f;           // −120 dBFS
constexpr int GM[16] = {36, 38, 42, 46, 39, 37, 45, 47, 50, 49, 51, 54, 56, 75, 70, 82};
enum : int { Free = 0, Waiting = 1, Playing = 2, Leaving = 3 };

struct Event { int64_t frame; uint8_t status, data1, data2; };
struct Off { int64_t frame; uint8_t channel, pitch; };

struct Slot {
    std::atomic<int> state{Free};
    // Written by attach before `state` becomes Waiting (release); read by the render thread after acquiring it.
    uint64_t identity = 0; int32_t latency = 0, tail = 0; LGHostedRender render = nullptr; void *context = nullptr;
    std::unique_ptr<float[]> ring;             // left then right, Ring frames each (made by the first attach)
    // Render-owned.
    int track = -1, offset = 0, offsetOld = 0, fadeOut = 0;
    int64_t validFrom = 0, silent = 0;
    bool leaving = false, fresh = true;
    std::array<Event, Queue> queue{}; int queued = 0;
    std::array<Off, OffTable> offs{}; int offCount = 0;
    std::array<int16_t, 16 * 128> offAt{};     // key (channel × 128 + pitch) → index in offs, −1 = none
    std::array<uint8_t, 16 * 128> held{}; int heldCount = 0;
    uint16_t channels = 0;
    int bend = 8192, modulation = 0;
    // Stats: render thread writes, control thread reads.
    std::atomic<uint64_t> calls{0}, failures{0}, events{0}, dropped{0}, sleeps{0}, slow{0}, total{0};
    std::atomic<uint32_t> worst{0};
};
}

struct Slots {
    explicit Slots(double rate) : sr(rate), fadeFrames(std::max(1, int(std::lround(rate * 0.01)))),
        slowNanoseconds(int64_t(0.5 * Sub / rate * 1e9)) { trackSlot.fill(-1); }
    double sr; int fadeFrames; int64_t slowNanoseconds;
    std::array<Slot, Slots_> slot;
    // Control-owned: what is attached, and the D it asks for (lg_hosted_compensation).
    std::array<bool, Slots_> wanted{}; std::array<int32_t, Slots_> wantedLatency{}; std::array<uint64_t, Slots_> wantedIdentity{};
    std::atomic<int> target{0};
    // lg_hosted_tracks (a sequence lock: odd while the control thread writes).
    std::atomic<uint32_t> tableSequence{0}; std::array<std::atomic<uint64_t>, Tracks> table{}; std::atomic<int> tableCount{0};
    // Render-owned.
    std::array<int8_t, Tracks> trackSlot{};    // track → Playing slot, −1 = none
    bool on = false, stopped = false, waiting = false; int d = 0, dOld = 0, fade = 0; int64_t lineFrom = 0, quietSince = -1;
    const uint64_t *keys = nullptr; int keyCount = 0;   // the identities of the block (nullptr: the table)
    std::unique_ptr<float[]> line, envelope;   // Lines × Ring and Ring (made by the first attach)
    LGHostedTransport captured{}; int64_t capturedAt = -1;
    bool lastValid = false; int32_t lastPlaying = 0; double lastBeat = 0;
    std::array<LGHostedEvent, Queue> out{};
    std::array<Off, OffTable> due{};
};

namespace {
bool sounding(const Slot &s) { const int st = s.state.load(std::memory_order_acquire); return st == Playing || st == Leaving; }

bool push(Slot &s, int64_t frame, uint8_t status, uint8_t data1, uint8_t data2, int limit) {
    if (s.queued >= limit) { s.dropped.fetch_add(1, std::memory_order_relaxed); return false; }
    s.queue[size_t(s.queued++)] = {frame, status, data1, data2};
    return true;
}

void removeOff(Slot &s, int index) {
    const Off gone = s.offs[size_t(index)];
    s.offAt[size_t(gone.channel * 128 + gone.pitch)] = -1;
    if (index != --s.offCount) {
        s.offs[size_t(index)] = s.offs[size_t(s.offCount)];
        const Off &moved = s.offs[size_t(index)];
        s.offAt[size_t(moved.channel * 128 + moved.pitch)] = int16_t(index);
    }
}

// Note-offs at `frame` for every pending sequenced note; with `everything` also the sustain pedal, CC123 and an
// explicit off for every key the unit holds (live notes included) or is about to get in this sub-block.
void release(Slot &s, bool everything, int64_t frame) {
    if (everything) {
        const uint16_t channels = uint16_t(s.channels | 1u);
        for (int c = 0; c < 16; c++) if (channels & (1u << c)) {
            push(s, frame, uint8_t(0xB0 | c), 64, 0, Queue);
            push(s, frame, uint8_t(0xB0 | c), 123, 0, Queue);
        }
    }
    while (s.offCount > 0) {
        const Off off = s.offs[size_t(s.offCount - 1)];
        push(s, frame, uint8_t(0x80 | off.channel), off.pitch, 0, Queue);
        removeOff(s, s.offCount - 1);
    }
    if (!everything) return;
    if (s.heldCount > 0) for (int key = 0; key < 16 * 128; key++) if (s.held[size_t(key)]) push(s, frame, uint8_t(0x80 | (key >> 7)), uint8_t(key & 127), 0, Queue);
    const int queued = s.queued;
    for (int i = 0; i < queued; i++) {
        const Event e = s.queue[size_t(i)];
        if ((e.status & 0xF0) == 0x90 && e.data2 > 0) push(s, frame, uint8_t(0x80 | (e.status & 15)), e.data1, 0, Queue);
    }
}

// What the unit holds after an event it was given (an off ends the key, as MIDI does).
void follow(Slot &s, const LGHostedEvent &e) {
    const int kind = e.status & 0xF0, channel = e.status & 15;
    if (kind == 0x90 || kind == 0x80) {
        uint8_t &h = s.held[size_t(channel * 128 + (e.data1 & 127))];
        const bool on = kind == 0x90 && e.data2 > 0;
        if (on && !h) { h = 1; s.heldCount++; } else if (!on && h) { h = 0; s.heldCount--; }
    } else if (kind == 0xB0 && (e.data1 == 123 || e.data1 == 120)) {
        for (int p = 0; p < 128; p++) { uint8_t &h = s.held[size_t(channel * 128 + p)]; if (h) { h = 0; s.heldCount--; } }
    }
}

void reset(Slot &s, int64_t rendered) {
    s.track = -1; s.offset = s.offsetOld = 0; s.fadeOut = 0; s.leaving = false; s.fresh = true;
    s.validFrom = rendered - rendered % Sub; s.silent = 0;
    s.queued = 0; s.offCount = 0; s.offAt.fill(-1); s.held.fill(0); s.heldCount = 0; s.channels = 0;
    s.bend = 8192; s.modulation = 0;
}

int computeTarget(const Slots &s) {
    int largest = -1;
    for (int i = 0; i < Slots_; i++) if (s.wanted[size_t(i)]) largest = std::max(largest, int(s.wantedLatency[size_t(i)]));
    return largest < 0 ? 0 : Sub + largest;
}

// A new D (crossfade from the one in force; a crossfade still running is cut short at its newer delay).
void startFade(Slots &s, int next) {
    s.dOld = s.d; s.d = next; s.fade = s.fadeFrames;
    // A slot that has not rendered yet has nothing at its old delay: it starts at the new one.
    for (auto &slot : s.slot) if (sounding(slot)) { slot.offsetOld = slot.fresh ? next - slot.latency : slot.offset; slot.offset = next - slot.latency; }
}

// Waiting slots start (all of them at a safe point once the line holds the D they need, else those that fit under
// the D in force) and D follows at a safe point.
void adopt(Slots &s, bool safe, int64_t rendered) {
    int largest = -1, wanted = -1;
    for (const auto &slot : s.slot) {
        const int st = slot.state.load(std::memory_order_acquire);
        if (st == Playing || st == Leaving) largest = std::max(largest, int(slot.latency));
        if (st != Free) wanted = std::max(wanted, int(slot.latency));
    }
    const int need = wanted < 0 ? 0 : Sub + wanted;
    const bool silent = s.quietSince >= 0 && s.quietSince <= s.lineFrom && rendered >= s.lineFrom;
    const bool all = safe && (need <= s.d || rendered - s.lineFrom >= need || silent);
    for (auto &slot : s.slot) {
        if (slot.state.load(std::memory_order_acquire) != Waiting) continue;
        if (!all && !(s.d > 0 && Sub + slot.latency <= s.d)) continue;
        int expected = Waiting;
        if (!slot.state.compare_exchange_strong(expected, Playing, std::memory_order_acq_rel)) continue;
        reset(slot, rendered);
        slot.offset = slot.offsetOld = s.d - slot.latency;
        largest = std::max(largest, int(slot.latency));
    }
    const int next = largest < 0 ? 0 : Sub + largest;
    if (safe && next != s.d) startFade(s, next);
}

// While a slot is attached (waiting included) or D is not yet back to 0, the hosted branches run.
bool active(const Slots &s) {
    if (s.d != 0 || s.fade > 0) return true;
    for (const auto &slot : s.slot) if (slot.state.load(std::memory_order_acquire) != Free) return true;
    return false;
}

bool anyWaiting(const Slots &s) {
    for (const auto &slot : s.slot) if (slot.state.load(std::memory_order_acquire) == Waiting) return true;
    return false;
}

// The internal line starts filling the first block the hosted branches run again.
void begin(Slots &s, int64_t rendered) { if (!s.on && active(s)) { s.lineFrom = rendered; s.quietSince = -1; } }

// Leaving slots release their notes and begin their fade-out.
void beginLeaving(Slots &s, int64_t rendered) {
    for (auto &slot : s.slot) {
        if (slot.leaving || slot.state.load(std::memory_order_acquire) != Leaving) continue;
        slot.leaving = true; slot.fadeOut = s.fadeFrames;
        release(slot, true, rendered);
    }
}
}

// MARK: - Control thread

Slots *create(double sampleRate) { return new (std::nothrow) Slots(sampleRate); }

void destroy(Slots *slots) { delete slots; }

int attach(Slots *s, int32_t index, uint64_t identity, int32_t latencyFrames, int32_t tailFrames, LGHostedRender render, void *context) {
    if (!s || index < 0 || index >= Slots_ || identity == 0 || !render || latencyFrames < 0 || latencyFrames > LG_HOSTED_MAX_LATENCY || tailFrames < 0) return 0;
    auto &slot = s->slot[size_t(index)];
    if (s->wanted[size_t(index)] || slot.state.load(std::memory_order_acquire) != Free) return 0;   // busy or still leaving
    for (int i = 0; i < Slots_; i++) if (s->wanted[size_t(i)] && s->wantedIdentity[size_t(i)] == identity) return 0;   // one slot per track
    if (!s->line) s->line.reset(new (std::nothrow) float[size_t(Lines) * Ring]());
    if (!s->envelope) s->envelope.reset(new (std::nothrow) float[size_t(Ring)]());
    if (!slot.ring) slot.ring.reset(new (std::nothrow) float[size_t(2) * Ring]());
    if (!s->line || !s->envelope || !slot.ring) return 0;
    slot.identity = identity; slot.latency = latencyFrames;
    slot.tail = int32_t(std::min<int64_t>(tailFrames, int64_t(s->sr * 60)));
    slot.render = render; slot.context = context;
    for (auto *counter : {&slot.calls, &slot.failures, &slot.events, &slot.dropped, &slot.sleeps, &slot.slow, &slot.total}) counter->store(0, std::memory_order_relaxed);
    slot.worst.store(0, std::memory_order_relaxed);
    s->wanted[size_t(index)] = true; s->wantedLatency[size_t(index)] = latencyFrames; s->wantedIdentity[size_t(index)] = identity;
    s->target.store(computeTarget(*s), std::memory_order_relaxed);
    slot.state.store(Waiting, std::memory_order_release);
    return 1;
}

int detach(Slots *s, int32_t index) {
    if (!s || index < 0 || index >= Slots_ || !s->wanted[size_t(index)]) return 0;
    s->wanted[size_t(index)] = false;
    s->target.store(computeTarget(*s), std::memory_order_relaxed);
    auto &slot = s->slot[size_t(index)];
    int expected = Waiting;
    if (slot.state.compare_exchange_strong(expected, Free, std::memory_order_acq_rel)) return 1;   // never played: released now
    expected = Playing;
    slot.state.compare_exchange_strong(expected, Leaving, std::memory_order_acq_rel);
    return 1;
}

int released(const Slots *s, int32_t index) {
    if (!s || index < 0 || index >= Slots_) return 0;
    return !s->wanted[size_t(index)] && s->slot[size_t(index)].state.load(std::memory_order_acquire) == Free ? 1 : 0;
}

int compensation(const Slots *s) { return s ? s->target.load(std::memory_order_relaxed) : 0; }

int stats(const Slots *s, int32_t index, LGHostedStats *out) {
    if (!out) return 0;
    std::memset(out, 0, sizeof(*out));
    if (!s || index < 0 || index >= Slots_) return 0;
    const auto &slot = s->slot[size_t(index)];
    out->calls = slot.calls.load(std::memory_order_relaxed); out->failures = slot.failures.load(std::memory_order_relaxed);
    out->events = slot.events.load(std::memory_order_relaxed); out->dropped = slot.dropped.load(std::memory_order_relaxed);
    out->sleeps = slot.sleeps.load(std::memory_order_relaxed); out->worstMicroseconds = slot.worst.load(std::memory_order_relaxed);
    out->slow = slot.slow.load(std::memory_order_relaxed); out->totalMicroseconds = slot.total.load(std::memory_order_relaxed);
    return 1;
}

int tracks(Slots *s, const uint64_t *identities, int32_t count) {
    if (!s || count < 0 || count > Tracks || (count > 0 && !identities)) return 0;
    const uint32_t sequence = s->tableSequence.load(std::memory_order_relaxed);
    s->tableSequence.store(sequence + 1, std::memory_order_relaxed);
    std::atomic_thread_fence(std::memory_order_release);
    for (int t = 0; t < Tracks; t++) s->table[size_t(t)].store(t < count ? identities[t] : 0, std::memory_order_relaxed);
    s->tableCount.store(count, std::memory_order_relaxed);
    s->tableSequence.store(sequence + 2, std::memory_order_release);
    return 1;
}

// MARK: - Render thread

void remap(Slots *s, const uint64_t *identities, int count) {
    s->keys = identities; s->keyCount = count;
    bool any = false;
    for (const auto &slot : s->slot) if (sounding(slot)) any = true;
    if (!any) { s->trackSlot.fill(-1); for (auto &slot : s->slot) slot.track = -1; return; }
    std::array<uint64_t, Tracks> table{};
    if (!identities) {
        bool read = false;
        for (int attempt = 0; attempt < 4 && !read; attempt++) {
            const uint32_t before = s->tableSequence.load(std::memory_order_acquire);
            if (before & 1u) continue;
            count = s->tableCount.load(std::memory_order_relaxed);
            for (int t = 0; t < Tracks; t++) table[size_t(t)] = s->table[size_t(t)].load(std::memory_order_relaxed);
            std::atomic_thread_fence(std::memory_order_acquire);
            read = s->tableSequence.load(std::memory_order_relaxed) == before;
        }
        if (!read) return;   // the control thread is writing it: keep the map until the next block
        identities = table.data();
    }
    count = std::clamp(count, 0, Tracks);
    s->trackSlot.fill(-1);
    for (int i = 0; i < Slots_; i++) {
        auto &slot = s->slot[size_t(i)];
        slot.track = -1;
        const int st = slot.state.load(std::memory_order_acquire);
        if (st != Playing && st != Leaving) continue;
        if (st == Leaving && slot.leaving && slot.fadeOut <= 0) continue;
        for (int t = 0; t < count; t++) if (identities[t] == slot.identity) { slot.track = t; break; }
        if (st == Playing && slot.track >= 0) s->trackSlot[size_t(slot.track)] = int8_t(i);
    }
}

bool blockStart(Slots *s, const uint64_t *identities, int count, bool stopped, bool seek, int64_t rendered) {
    if (!s) return false;
    beginLeaving(*s, rendered);
    begin(*s, rendered);
    adopt(*s, stopped || seek, rendered);
    remap(s, identities, count);
    s->stopped = stopped; s->waiting = anyWaiting(*s);
    return s->on = active(*s);
}

bool safePoint(Slots *s, const uint64_t *identities, int count, int64_t rendered) {
    if (!s) return false;
    begin(*s, rendered);
    adopt(*s, true, rendered);
    remap(s, identities, count);
    s->waiting = anyWaiting(*s);
    return s->on = active(*s);
}

bool owns(const Slots *s, int track) { return track >= 0 && track < Tracks && s->trackSlot[size_t(track)] >= 0; }

void noteOn(Slots *s, int track, int pitch, int pad, int velocity, double durationSeconds, int64_t rendered) {
    if (!owns(s, track)) return;
    auto &slot = s->slot[size_t(s->trackSlot[size_t(track)])];
    const uint8_t channel = pad >= 0 ? 9 : 0;
    const uint8_t note = uint8_t(pad >= 0 ? GM[pad & 15] : std::clamp(pitch, 0, 127));
    const int key = channel * 128 + note;
    const double seconds = std::isfinite(durationSeconds) ? std::clamp(durationSeconds, 0.0, 1e6) : 1e6;
    const int64_t off = rendered + std::max<int64_t>(1, int64_t(std::llround(seconds * s->sr)));
    if (slot.queued + 2 > Queue - Reserve) { slot.dropped.fetch_add(1, std::memory_order_relaxed); return; }
    int index = slot.offAt[size_t(key)];
    if (index >= 0) push(slot, rendered, uint8_t(0x80 | channel), note, 0, Queue - Reserve);   // the key again: end it first
    else {
        if (slot.offCount >= OffTable) { slot.dropped.fetch_add(1, std::memory_order_relaxed); return; }
        index = slot.offCount++;
        slot.offAt[size_t(key)] = int16_t(index);
    }
    slot.offs[size_t(index)] = {off, channel, note};
    push(slot, rendered, uint8_t(0x90 | channel), note, uint8_t(std::clamp(velocity, 1, 127)), Queue - Reserve);
    slot.channels |= uint16_t(1u << channel);
}

void midi(Slots *s, int track, uint8_t status, uint8_t data1, uint8_t data2, int64_t rendered) {
    if (!owns(s, track)) return;
    auto &slot = s->slot[size_t(s->trackSlot[size_t(track)])];
    if (push(slot, rendered, status, data1, data2, Queue - Reserve)) slot.channels |= uint16_t(1u << (status & 15));
}

void control(Slots *s, int track, int bend, int modulation, int64_t rendered) {
    if (!owns(s, track)) return;
    auto &slot = s->slot[size_t(s->trackSlot[size_t(track)])];
    bend = std::clamp(bend, 0, 16383); modulation = std::clamp(modulation, 0, 127);
    if (bend != slot.bend && push(slot, rendered, 0xE0, uint8_t(bend & 127), uint8_t(bend >> 7), Queue - Reserve)) slot.bend = bend;
    if (modulation != slot.modulation && push(slot, rendered, 0xB0, 1, uint8_t(modulation), Queue - Reserve)) slot.modulation = modulation;
}

void allNotesOff(Slots *s, bool everything, int64_t rendered) {
    for (auto &slot : s->slot) {
        if (slot.state.load(std::memory_order_acquire) != Playing) continue;   // a leaving slot already let go
        release(slot, everything, rendered);
    }
}

bool wantsTransport(const Slots *s, int64_t rendered) { return s->capturedAt < rendered - rendered % Sub; }

void transport(Slots *s, const LGHostedTransport &t, int64_t rendered) { s->captured = t; s->capturedAt = rendered; }

int strips(Slots *s, float *buses, float *side, int64_t rendered) {
    int mask = 0;
    const float weight = s->fade > 0 ? 1 - float(s->fade) / float(s->fadeFrames) : 1.f;
    for (auto &slot : s->slot) {
        if (slot.track < 0 || !sounding(slot)) continue;
        if (slot.leaving && slot.fadeOut <= 0) continue;
        const float *ring = slot.ring.get();
        const auto at = [&](int channel, int offset) {
            const int64_t frame = rendered - offset;
            return frame < slot.validFrom ? 0.f : ring[size_t(channel) * Ring + size_t(frame & Mask)];
        };
        float left = at(0, slot.offset), right = at(1, slot.offset);
        if (s->fade > 0 && slot.offsetOld != slot.offset) {
            left = at(0, slot.offsetOld) * (1 - weight) + left * weight;
            right = at(1, slot.offsetOld) * (1 - weight) + right * weight;
        }
        if (slot.leaving) { const float gain = float(slot.fadeOut) / float(s->fadeFrames); left *= gain; right *= gain; }
        buses[slot.track] += 0.5f * (left + right);
        side[slot.track] = 0.5f * (left - right);
        mask |= 1 << slot.track;
    }
    return mask;
}

float sidechain(Slots *s, float envelope, int64_t rendered) {
    float *history = s->envelope.get();
    history[size_t(rendered & Mask)] = envelope;
    if (s->d == 0) return envelope;
    const int64_t frame = rendered - s->d;
    return frame < s->lineFrom ? 0.f : history[size_t(frame & Mask)];
}

void mix(Slots *s, float &left, float &right, float &send, float &delaySend, float &cue,
         float hostedLeft, float hostedRight, float hostedSend, int64_t rendered) {
    float *line = s->line.get();
    float value[Lines] = {left, right, send, delaySend, cue};
    const size_t write = size_t(rendered & Mask);
    bool sound = false;
    for (int c = 0; c < Lines; c++) { line[size_t(c) * Ring + write] = value[c]; sound = sound || value[c] != 0; }
    if (sound) s->quietSince = -1; else if (s->quietSince < 0) s->quietSince = rendered;
    // Stopped: a waiting slot starts on the frame it can (its D crossfade begins with this frame).
    if (s->waiting && s->stopped) { adopt(*s, true, rendered); remap(s, s->keys, s->keyCount); s->waiting = anyWaiting(*s); }
    if (s->d == 0 && s->fade == 0) return;   // filling while a slot waits: the mix passes untouched (no slot sounds)
    const auto delayed = [&](int c, int d) {
        if (d == 0) return value[c];
        const int64_t frame = rendered - d;
        return frame < s->lineFrom ? 0.f : line[size_t(c) * Ring + size_t(frame & Mask)];
    };
    float result[Lines];
    if (s->fade > 0) {
        const float weight = 1 - float(s->fade) / float(s->fadeFrames);
        for (int c = 0; c < Lines; c++) result[c] = delayed(c, s->dOld) * (1 - weight) + delayed(c, s->d) * weight;
    } else for (int c = 0; c < Lines; c++) result[c] = delayed(c, s->d);
    left = result[0] + hostedLeft; right = result[1] + hostedRight; send = result[2] + hostedSend;
    delaySend = result[3]; cue = result[4];
    // Per frame, after the strips and the line read this frame's crossfades.
    if (s->fade > 0) s->fade--;
    for (auto &slot : s->slot) {
        if (!slot.leaving || slot.fadeOut <= 0) continue;
        if (--slot.fadeOut == 0) {   // a leaving slot owns no track (trackSlot maps playing slots only)
            slot.track = -1; slot.leaving = false;
            slot.state.store(Free, std::memory_order_release);   // the render thread is done with its context
        }
    }
}

void subBlock(Slots *s, int64_t rendered) {
    if ((rendered + 1) % Sub != 0) return;
    const int64_t start = rendered + 1 - Sub;
    // The transport at the sub-block's first frame (captured after its sequencer; a slot that started mid-way
    // captured it later, so step the beat back).
    LGHostedTransport t{};
    if (s->capturedAt >= start && s->capturedAt <= rendered) {
        t = s->captured;
        if (t.playing && s->capturedAt > start) t.beat -= double(s->capturedAt - start) * t.bpm / (60 * s->sr);
    }
    if (!(t.bpm > 0)) t.bpm = 120;
    t.sampleTime = start;
    const double expected = s->lastBeat + (s->lastPlaying ? double(Sub) * t.bpm / (60 * s->sr) : 0.0);
    const bool changed = !s->lastValid || t.playing != s->lastPlaying || std::abs(t.beat - expected) > 1.0 / 960;
    s->lastValid = true; s->lastPlaying = t.playing; s->lastBeat = t.beat;
    for (int i = 0; i < Slots_; i++) {
        auto &slot = s->slot[size_t(i)];
        if (!sounding(slot) || (slot.leaving && slot.fadeOut <= 0)) continue;
        // The sub-block's events: the note-offs due in it first at a frame, then what the kernel queued.
        int dueCount = 0;
        for (int j = 0; j < slot.offCount;) {
            if (slot.offs[size_t(j)].frame < start + Sub) { s->due[size_t(dueCount++)] = slot.offs[size_t(j)]; removeOff(slot, j); }
            else j++;
        }
        for (int a = 1; a < dueCount; a++) for (int b = a; b > 0 && s->due[size_t(b - 1)].frame > s->due[size_t(b)].frame; b--) std::swap(s->due[size_t(b - 1)], s->due[size_t(b)]);
        int count = 0, budget = Queue - dueCount, q = 0, o = 0;
        const auto relative = [&](int64_t frame) { return int32_t(std::clamp<int64_t>(frame - start, 0, Sub - 1)); };
        while (q < slot.queued || o < dueCount) {
            if (o < dueCount && (q >= slot.queued || s->due[size_t(o)].frame <= slot.queue[size_t(q)].frame)) {
                const Off &off = s->due[size_t(o++)];
                s->out[size_t(count++)] = {relative(off.frame), uint8_t(0x80 | off.channel), off.pitch, 0, 0};
            } else {
                const Event &e = slot.queue[size_t(q++)];
                if (budget <= 0) { slot.dropped.fetch_add(1, std::memory_order_relaxed); continue; }
                budget--;
                s->out[size_t(count++)] = {relative(e.frame), e.status, e.data1, e.data2, 0};
            }
        }
        slot.queued = 0;
        for (int e = 0; e < count; e++) follow(slot, s->out[size_t(e)]);
        t.changed = changed || slot.fresh ? 1 : 0;
        slot.fresh = false;
        float *left = slot.ring.get() + size_t(start & Mask), *right = left + Ring;
        const bool idle = count == 0 && slot.heldCount == 0 && slot.offCount == 0 && !t.changed && slot.silent >= std::max<int64_t>(slot.tail, IdleMinimum);
        if (idle) {
            std::memset(left, 0, sizeof(float) * Sub); std::memset(right, 0, sizeof(float) * Sub);
            slot.sleeps.fetch_add(1, std::memory_order_relaxed);
            continue;
        }
        const auto begin = std::chrono::steady_clock::now();
        const int ok = slot.render(slot.context, i, &t, s->out.data(), count, left, right, Sub);
        const int64_t nanoseconds = int64_t(std::chrono::duration_cast<std::chrono::nanoseconds>(std::chrono::steady_clock::now() - begin).count());
        slot.calls.fetch_add(1, std::memory_order_relaxed);
        slot.events.fetch_add(uint64_t(count), std::memory_order_relaxed);
        const uint32_t microseconds = uint32_t(std::clamp<int64_t>(nanoseconds / 1000, 0, int64_t(UINT32_MAX)));
        slot.total.fetch_add(microseconds, std::memory_order_relaxed);
        if (microseconds > slot.worst.load(std::memory_order_relaxed)) slot.worst.store(microseconds, std::memory_order_relaxed);
        if (nanoseconds > s->slowNanoseconds) slot.slow.fetch_add(1, std::memory_order_relaxed);
        float peak = 0; bool finite = ok != 0;
        for (int f = 0; f < Sub && finite; f++) {
            if (!std::isfinite(left[f]) || !std::isfinite(right[f])) finite = false;
            else peak = std::max(peak, std::max(std::abs(left[f]), std::abs(right[f])));
        }
        if (!finite) {   // a failed call or a broken buffer: silence, counted
            std::memset(left, 0, sizeof(float) * Sub); std::memset(right, 0, sizeof(float) * Sub);
            slot.failures.fetch_add(1, std::memory_order_relaxed);
            peak = 0;
        }
        slot.silent = peak <= SilentLevel ? slot.silent + Sub : 0;
    }
}

}
