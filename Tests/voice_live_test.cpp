// 59 · Live voice follower ("Hear the instrument while I sing", GrillaVoice.h): causal YIN at
// 16 kHz with hysteresis onsets. Checks the algorithmic latency from a sung onset to its note-on
// (architect §B5 budget), that the sounding pitch (note + bend) reaches the sung pitch, hysteresis
// against level wobble, note-off on silence, re-attack on jumps but bends through slides and
// vibrato, a monophonic event stream, chunk-size independence and no allocation while pushing.
#include "GrillaVoice.h"
#include "GrillaVoiceCorpus.h"
#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <new>
#include <vector>

static std::atomic<uint64_t> allocations{0};
static std::atomic<bool> countAllocations{false};
[[gnu::noinline]] void *operator new(std::size_t count) {
    if (countAllocations.load()) ++allocations;
    if (void *p = std::malloc(count ? count : 1)) return p;
    throw std::bad_alloc();
}
[[gnu::noinline]] void *operator new[](std::size_t count) { return ::operator new(count); }
[[gnu::noinline]] void *operator new(std::size_t count, const std::nothrow_t &) noexcept {
    if (countAllocations.load()) ++allocations;
    return std::malloc(count ? count : 1);
}
[[gnu::noinline]] void *operator new[](std::size_t count, const std::nothrow_t &tag) noexcept { return ::operator new(count, tag); }
[[gnu::noinline]] void operator delete(void *p) noexcept { std::free(p); }
[[gnu::noinline]] void operator delete[](void *p) noexcept { std::free(p); }
[[gnu::noinline]] void operator delete(void *p, std::size_t) noexcept { std::free(p); }
[[gnu::noinline]] void operator delete[](void *p, std::size_t) noexcept { std::free(p); }

static int failures = 0;
#define CHECK(cond, ...)                                                   \
    do {                                                                   \
        if (!(cond)) {                                                     \
            std::printf("FAIL %s:%d: %s — ", __FILE__, __LINE__, #cond);   \
            std::printf(__VA_ARGS__);                                      \
            std::printf("\n");                                             \
            ++failures;                                                    \
        }                                                                  \
    } while (0)

static const double kPi = 3.14159265358979323846;

static std::vector<LGVoiceEvent> follow(const std::vector<float> &x, double rate, int chunk) {
    std::vector<LGVoiceEvent> all;
    LGVoiceFollower *f = lg_voice_follow_create(rate);
    if (!f) return all;
    LGVoiceEvent buffer[64];
    for (size_t i = 0; i < x.size(); i += size_t(chunk)) {
        int n = lg_voice_follow_push(f, x.data() + i, int(std::min<size_t>(size_t(chunk), x.size() - i)), buffer, 64);
        all.insert(all.end(), buffer, buffer + n);
    }
    lg_voice_follow_destroy(f);
    return all;
}

// Sounding pitch (MIDI + bend) at time t, or 0 when no note sounds.
static double sounding(const std::vector<LGVoiceEvent> &ev, double t) {
    double pitch = 0;
    for (const LGVoiceEvent &e : ev) {
        if (e.time > t) break;
        if (e.kind == LG_VOICE_EVENT_ON) pitch = e.pitch + e.cents / 100.0;
        else if (e.kind == LG_VOICE_EVENT_BEND) pitch = e.pitch + e.cents / 100.0;
        else pitch = 0;
    }
    return pitch;
}

static std::vector<float> tone(double rate, double seconds, const std::vector<double> &midiAt, double amp, int harmonics = 4) {
    // midiAt: control points every 1 ms (0 = silence).
    std::vector<float> x(static_cast<size_t>(seconds * rate), 0.0f);
    double phase = 0, env = 0;
    for (size_t i = 0; i < x.size(); ++i) {
        double t = double(i) / rate;
        size_t c = std::min(midiAt.size() - 1, size_t(t * 1000));
        double m = midiAt[c];
        double target = m > 0 ? 1.0 : 0.0;
        env += (target - env) * (1.0 - std::exp(-1.0 / (0.004 * rate)));
        if (m > 0) phase += 440.0 * std::pow(2.0, (m - 69) / 12.0) / rate;
        double v = 0;
        for (int h = 1; h <= harmonics; ++h) v += std::sin(2 * kPi * phase * h) / h;
        x[i] = float(amp * env * v);
    }
    return x;
}

int main() {
    CHECK(!lg_voice_follow_create(7000) && !lg_voice_follow_create(100000) && !lg_voice_follow_create(NAN), "bad rates");
    CHECK(lg_voice_follow_push(nullptr, nullptr, 0, nullptr, 0) == 0, "NULL follower");
    lg_voice_follow_destroy(nullptr);

    // Latency and pitch on the synthetic sung corpus: notes after silence (/t/, /s/, /m/, breath).
    std::vector<double> latencies;
    int notes = 0, converged = 0, monophonic = 1;
    for (uint32_t seed = 1; seed <= 6; ++seed) {
        LGCorpusSpec spec{};
        spec.kind = seed % 3 == 0 ? LG_CORPUS_HUM : LG_CORPUS_SUNG;
        spec.seed = seed; spec.sampleRate = 48000; spec.seconds = 20; spec.voice = int(seed & 1);
        std::vector<float> x(static_cast<size_t>(lg_corpus_length(&spec)));
        int count = 0;
        lg_corpus_render(&spec, nullptr, 0, nullptr, 0, &count, nullptr, 0);
        std::vector<LGCorpusEvent> truth(static_cast<size_t>(count));
        lg_corpus_render(&spec, x.data(), int(x.size()), truth.data(), count, &count, nullptr, 0);
        std::vector<LGVoiceEvent> ev = follow(x, 48000, 192);  // a 4 ms worker cadence
        bool on = false;
        for (const LGVoiceEvent &e : ev) {
            if (e.kind == LG_VOICE_EVENT_ON) { if (on) monophonic = 0; on = true; }
            else if (e.kind == LG_VOICE_EVENT_OFF) { if (!on) monophonic = 0; on = false; }
            else if (!on) monophonic = 0;
        }
        for (size_t i = 0; i < truth.size(); ++i) {
            const LGCorpusEvent &n = truth[i];
            bool afterSilence = n.label == LG_CORPUS_ART_T || n.label == LG_CORPUS_ART_S || n.label == LG_CORPUS_ART_M || n.label == LG_CORPUS_ART_BREATH;
            if (!afterSilence || n.offset - n.onset < 0.2f) continue;
            ++notes;
            for (const LGVoiceEvent &e : ev) {
                if (e.kind != LG_VOICE_EVENT_ON || e.time < n.onset - 0.02f) continue;
                if (e.time < n.onset + 0.15f) latencies.push_back(e.time - n.onset);
                break;
            }
            // The sounding pitch is within 50 cents of the sung note 120 ms after its onset
            // (scoops start up to 150 cents low and settle within ≈ 100 ms).
            double p = sounding(ev, n.onset + 0.12);
            if (p > 0 && std::fabs(p - n.pitch) <= 0.5) ++converged;
        }
    }
    std::sort(latencies.begin(), latencies.end());
    double median = latencies.empty() ? 1 : latencies[latencies.size() / 2];
    double p95 = latencies.empty() ? 1 : latencies[std::min(latencies.size() - 1, size_t(0.95 * double(latencies.size())))];
    std::printf("voice_live: %zu of %d onsets followed; algorithmic latency median %.1f ms, p95 %.1f ms, max %.1f ms; pitch settled on %d\n",
                latencies.size(), notes, median * 1000, p95 * 1000, latencies.empty() ? 0.0 : latencies.back() * 1000, converged);
    CHECK(latencies.size() >= size_t(0.97 * notes), "onsets followed %zu of %d", latencies.size(), notes);
    CHECK(median <= 0.025 && p95 <= 0.035, "latency median %.1f ms p95 %.1f ms", median * 1000, p95 * 1000);
    CHECK(converged >= int(0.95 * notes), "sounding pitch settled on %d of %d notes", converged, notes);
    CHECK(monophonic, "the event stream is monophonic (ON … OFF, bends only while on)");

    // Hysteresis: a held note with ±2 dB level wobble and a 4 dB dip stays one note; silence ends it.
    {
        std::vector<double> midi(3000, 0.0);
        for (int c = 300; c < 2300; ++c) midi[size_t(c)] = 57;
        std::vector<float> x = tone(44100, 3.0, midi, 0.2);
        for (size_t i = 0; i < x.size(); ++i) {
            double t = double(i) / 44100;
            double wobble = std::pow(10.0, 2.0 / 20.0 * std::sin(2 * kPi * 3 * t));
            if (t > 1.2 && t < 1.3) wobble *= std::pow(10.0, -4.0 / 20.0);
            x[i] = float(x[i] * wobble);
        }
        std::vector<LGVoiceEvent> ev = follow(x, 44100, 176);
        int ons = 0, offs = 0;
        double offTime = 0;
        for (const LGVoiceEvent &e : ev) {
            ons += e.kind == LG_VOICE_EVENT_ON;
            if (e.kind == LG_VOICE_EVENT_OFF) { ++offs; offTime = e.time; }
        }
        CHECK(ons == 1 && offs == 1, "one held note: %d on, %d off", ons, offs);
        CHECK(offTime > 2.3 && offTime < 2.36, "note off %.3f s after the tone stops at 2.3 s", offTime);
        CHECK(!ev.empty() && ev[0].pitch == 57 && ev[0].velocity >= 30 && ev[0].velocity <= 127, "note on A3, velocity %d", ev.empty() ? 0 : ev[0].velocity);
    }

    // Abrupt jumps re-attack; a 250 ms slide bends; vibrato bends ±depth.
    {
        std::vector<double> midi(4000, 0.0);
        for (int c = 200; c < 900; ++c) midi[size_t(c)] = 60;          // C4
        for (int c = 900; c < 1600; ++c) midi[size_t(c)] = 64;         // jump to E4
        for (int c = 1600; c < 1850; ++c) midi[size_t(c)] = 64 + 5.0 * (c - 1600) / 250.0;  // slide to A4
        for (int c = 1850; c < 2600; ++c) midi[size_t(c)] = 69;
        for (int c = 2600; c < 3600; ++c) midi[size_t(c)] = 67 + 0.6 * std::sin(2 * kPi * 5.5 * (c - 2600) / 1000.0);  // vibrato ±60 cents on G4
        std::vector<float> x = tone(48000, 4.0, midi, 0.25);
        std::vector<LGVoiceEvent> ev = follow(x, 48000, 192);
        std::vector<int> ons;
        double lastBendTime = -1, minGap = 1;
        float bendMin = 1e9f, bendMax = -1e9f;
        for (const LGVoiceEvent &e : ev) {
            if (e.kind == LG_VOICE_EVENT_ON) ons.push_back(e.pitch);
            if (e.kind == LG_VOICE_EVENT_BEND) {
                if (lastBendTime >= 0) minGap = std::min(minGap, double(e.time) - lastBendTime);
                lastBendTime = e.time;
                if (e.time > 2.9 && e.time < 3.55 && e.pitch == 67) { bendMin = std::min(bendMin, e.cents); bendMax = std::max(bendMax, e.cents); }
            }
        }
        std::printf("voice_live: notes on");
        for (int p : ons) std::printf(" %d", p);
        std::printf("; vibrato bends %.0f…%.0f cents; shortest bend gap %.1f ms\n", bendMin, bendMax, minGap * 1000);
        CHECK(ons.size() >= 3 && ons[0] == 60 && ons[1] == 64, "C4 then a re-attacked E4");
        CHECK(std::count(ons.begin(), ons.end(), 69) == 0, "the slide to A4 bends instead of re-attacking");
        CHECK(std::fabs(sounding(ev, 2.3) - 69) < 0.3, "after the slide the sounding pitch is A4 (%.2f)", sounding(ev, 2.3));
        CHECK(!ons.empty() && ons.back() == 67, "vibrato on G4 is one note");
        CHECK(bendMin < -45 && bendMax > 45 && bendMin > -75 && bendMax < 75, "vibrato bends %.0f…%.0f", bendMin, bendMax);
        CHECK(minGap >= 0.0075, "bends at most every 8 ms (%.1f ms)", minGap * 1000);
    }

    // Chunking does not change the events; pushing never allocates.
    {
        LGCorpusSpec spec{};
        spec.kind = LG_CORPUS_VIBRATO; spec.seed = 12; spec.sampleRate = 48000; spec.seconds = 8; spec.snrDB = 30;
        std::vector<float> x(static_cast<size_t>(lg_corpus_length(&spec)));
        lg_corpus_render(&spec, x.data(), int(x.size()), nullptr, 0, nullptr, nullptr, 0);
        std::vector<LGVoiceEvent> a = follow(x, 48000, 192), b = follow(x, 48000, 37), c = follow(x, 48000, 4096);
        bool same = a.size() == b.size() && a.size() == c.size() && !a.empty();
        for (size_t i = 0; same && i < a.size(); ++i)
            same = a[i].time == b[i].time && a[i].kind == b[i].kind && a[i].pitch == b[i].pitch && a[i].cents == b[i].cents &&
                   a[i].time == c[i].time && a[i].kind == c[i].kind && a[i].cents == c[i].cents;
        CHECK(same, "chunk-size independence (%zu / %zu / %zu events)", a.size(), b.size(), c.size());
        LGVoiceFollower *f = lg_voice_follow_create(48000);
        LGVoiceEvent buffer[8];
        allocations = 0;
        countAllocations = true;
        int dropped = 0;
        for (size_t i = 0; i + 192 <= x.size(); i += 192) dropped += lg_voice_follow_push(f, x.data() + i, 192, buffer, 8) > 8;
        countAllocations = false;
        CHECK(allocations == 0 && dropped == 0, "%llu allocations while following", (unsigned long long)allocations.load());
        lg_voice_follow_destroy(f);
    }

    if (failures) {
        std::printf("voice_live: %d failure(s)\n", failures);
        return 1;
    }
    std::printf("voice_live: ok\n");
    return 0;
}
