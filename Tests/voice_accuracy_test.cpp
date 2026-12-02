// 59 · Voice → MIDI v2 accuracy on the synthetic corpus (GrillaVoiceCorpus.h) against the CI
// thresholds of BUILD59 §6 and architect §B6: note F1 (onset ±50 ms, pitch ±50 cents), raw pitch
// accuracy and octave errors, repeated-note splits, vibrato and slides, noisy/reverberant takes
// with beat bleed, beatbox class accuracy and onset F1, chord accuracy from beat-synchronous chroma,
// the Klapuri poly draft, v2 ≥ v1 (a C++ replica of the build-58 VoiceAnalyzer) and speed.
// Set GRILLA_VOICE_METRICS (CI) to also write voice-metrics-v2.json next to that file.
#include "GrillaVoice.h"
#include "GrillaVoiceCorpus.h"
#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <ctime>
#include <string>
#include <vector>

static int failures = 0;
static std::string json = "{\n";
#define CHECK(cond, ...)                                                   \
    do {                                                                   \
        if (!(cond)) {                                                     \
            std::printf("FAIL %s:%d: %s — ", __FILE__, __LINE__, #cond);   \
            std::printf(__VA_ARGS__);                                      \
            std::printf("\n");                                             \
            ++failures;                                                    \
        }                                                                  \
    } while (0)

static void metric(const char *name, double value, const char *op, double threshold) {
    std::printf("  %-34s %8.4f  (%s %.3f)\n", name, value, op, threshold);
    char line[256];
    std::snprintf(line, sizeof line, "  \"%s\": {\"value\": %.4f, \"threshold\": \"%s %.3f\"},\n", name, value, op, threshold);
    json += line;
}

struct Clip {
    LGCorpusSpec spec{};
    std::vector<float> audio, f0;
    std::vector<LGCorpusEvent> truth;
};

static Clip render(int kind, uint32_t seed, int rate, float seconds, float snr = 0, int reverb = 0, int bleed = 0, float level = 0, int highPass = 0) {
    Clip c;
    c.spec.kind = kind; c.spec.seed = seed; c.spec.sampleRate = rate; c.spec.seconds = seconds; c.spec.snrDB = snr;
    c.spec.reverb = reverb; c.spec.bleed = bleed; c.spec.levelDB = level; c.spec.highPass = highPass; c.spec.voice = int(seed & 1);
    c.audio.resize(static_cast<size_t>(lg_corpus_length(&c.spec)));
    c.f0.resize(static_cast<size_t>(lg_corpus_f0_frames(&c.spec)));
    int count = 0;
    lg_corpus_render(&c.spec, nullptr, 0, nullptr, 0, &count, nullptr, 0);
    c.truth.resize(static_cast<size_t>(count));
    lg_corpus_render(&c.spec, c.audio.data(), int(c.audio.size()), c.truth.data(), count, &count, c.f0.data(), int(c.f0.size()));
    return c;
}

struct Analysis {
    std::vector<LGVoiceFrame> frames;
    std::vector<LGVoiceNote> notes, poly;
    std::vector<LGVoiceOnset> onsets;
    std::vector<float> chroma;
    std::vector<float> syncBounds, sync;
};

static Analysis analyze(const Clip &c, int mode, const std::vector<float> &bounds = {}) {
    Analysis r;
    LGVoiceAnalyzer *a = lg_voice_create(c.spec.sampleRate, mode, int(std::ceil(c.spec.seconds)) + 1);
    for (size_t i = 0; i < c.audio.size(); i += 1024) lg_voice_push(a, c.audio.data() + i, int(std::min<size_t>(1024, c.audio.size() - i)));
    lg_voice_finish(a);
    r.frames.resize(static_cast<size_t>(lg_voice_frames(a, nullptr, 0)));
    lg_voice_frames(a, r.frames.data(), int(r.frames.size()));
    r.notes.resize(static_cast<size_t>(lg_voice_notes(a, nullptr, 0)));
    lg_voice_notes(a, r.notes.data(), int(r.notes.size()));
    r.onsets.resize(static_cast<size_t>(lg_voice_onset_features(a, nullptr, 0)));
    lg_voice_onset_features(a, r.onsets.data(), int(r.onsets.size()));
    r.poly.resize(static_cast<size_t>(lg_voice_poly_notes(a, nullptr, 0)));
    lg_voice_poly_notes(a, r.poly.data(), int(r.poly.size()));
    if (bounds.size() >= 2) {
        r.sync.resize((bounds.size() - 1) * 12);
        lg_voice_chroma_sync(a, bounds.data(), int(bounds.size()), r.sync.data());
    }
    lg_voice_destroy(a);
    return r;
}

static std::vector<LGCorpusEvent> asEvents(const std::vector<LGVoiceNote> &notes, bool round = true) {
    std::vector<LGCorpusEvent> out;
    for (const LGVoiceNote &n : notes) {
        LGCorpusEvent e{};
        e.onset = n.onset; e.offset = n.onset + n.duration; e.pitch = round ? std::round(n.pitch) : n.pitch; e.type = LG_CORPUS_EVENT_NOTE;
        out.push_back(e);
    }
    return out;
}

struct Totals {
    int ref = 0, est = 0, matched = 0;
    void add(const LGCorpusScore &s) { ref += s.reference; est += s.estimate; matched += s.matched; }
    double precision() const { return est ? double(matched) / est : 0; }
    double recall() const { return ref ? double(matched) / ref : 0; }
    double f1() const { double p = precision(), r = recall(); return p + r > 0 ? 2 * p * r / (p + r) : 0; }
};

// --- The build-58 analyzer (VoiceAnalyzer.swift, v1), replicated for the v2 ≥ v1 check ---------
static std::vector<LGCorpusEvent> v1Notes(const std::vector<float> &input, double sampleRate) {
    const double rate = 8000; const int window = 512, hop = 80, minLag = 8, maxLag = 123;
    double peak = 0;
    for (float v : input) peak = std::max(peak, double(std::fabs(v)));
    double gain = peak < 0.005 ? 1 : std::min(8.0, 0.8 / std::max(0.01, peak));
    std::vector<double> filtered(input.size());
    double alpha = 1 - std::exp(-2 * M_PI * 1600 / sampleRate), a = 0, b = 0;
    for (size_t i = 0; i < input.size(); ++i) { a += alpha * (input[i] * gain - a); b += alpha * (a - b); filtered[i] = b; }
    int count = std::max(1, int(double(input.size()) / sampleRate * rate));
    std::vector<double> samples(static_cast<size_t>(std::max(window, count)), 0.0);
    for (int i = 0; i < count; ++i) {
        double pos = double(i) * sampleRate / rate;
        size_t j = std::min(filtered.size() - 1, size_t(pos)), next = std::min(filtered.size() - 1, j + 1);
        samples[size_t(i)] = filtered[j] + (filtered[next] - filtered[j]) * (pos - double(j));
    }
    struct F { double time, midi, confidence, rms; bool voiced; };
    std::vector<F> frames;
    std::vector<double> frame(window), diff(maxLag + 2);
    for (int start = 0; start <= int(samples.size()) - window; start += hop) {
        double mean = 0;
        for (int i = 0; i < window; ++i) { frame[size_t(i)] = samples[size_t(start + i)]; mean += frame[size_t(i)]; }
        mean /= window;
        double ss = 0;
        for (double &v : frame) { v -= mean; ss += v * v; }
        double rms = std::sqrt(ss / window);
        F f{double(start + window / 2) / rate, 0, 0, rms, false};
        if (rms >= 0.008) {
            double running = 0;
            for (int lag = 1; lag <= maxLag + 1; ++lag) {
                double sum = 0;
                for (int j = 0; j < window - lag; ++j) { double d = frame[size_t(j)] - frame[size_t(j + lag)]; sum += d * d; }
                sum /= double(window - lag);
                running += sum;
                diff[size_t(lag)] = running > 1e-14 ? sum * lag / running : 1;
            }
            int chosen = -1;
            for (int lag = minLag; lag <= maxLag; ++lag) {
                if (diff[size_t(lag)] < 0.15) { while (lag < maxLag && diff[size_t(lag + 1)] < diff[size_t(lag)]) ++lag; chosen = lag; break; }
            }
            if (chosen < 0) { chosen = minLag; for (int lag = minLag; lag <= maxLag; ++lag) if (diff[size_t(lag)] < diff[size_t(chosen)]) chosen = lag; }
            if (diff[size_t(chosen)] < 0.25) {
                double l = diff[size_t(chosen - 1)], c = diff[size_t(chosen)], r = diff[size_t(chosen + 1)], den = l - 2 * c + r;
                double refined = chosen + (std::fabs(den) > 1e-12 ? std::min(0.5, std::max(-0.5, 0.5 * (l - r) / den)) : 0);
                f.midi = 69 + 12 * std::log2(rate / refined / 440);
                f.confidence = std::max(0.0, std::min(1.0, 1 - c));
                f.voiced = true;
            }
        }
        frames.push_back(f);
    }
    std::vector<int> pitches(frames.size(), -1000), original;
    for (size_t i = 0; i < frames.size(); ++i) if (frames[i].voiced && frames[i].confidence >= 0.72) pitches[i] = int(std::lround(frames[i].midi));
    original = pitches;
    for (size_t i = 0; i < pitches.size(); ++i) {
        if (original[i] == -1000) continue;
        std::vector<int> nb;
        for (size_t j = i >= 2 ? i - 2 : 0; j <= std::min(original.size() - 1, i + 2); ++j) if (original[j] != -1000) nb.push_back(original[j]);
        std::sort(nb.begin(), nb.end());
        if (nb.size() >= 3) pitches[i] = nb[nb.size() / 2];
    }
    for (size_t i = 1; i + 1 < pitches.size(); ++i) if (pitches[i] == -1000 && pitches[i - 1] != -1000 && pitches[i - 1] == pitches[i + 1]) pitches[i] = pitches[i - 1];
    std::vector<LGCorpusEvent> out;
    double duration = double(input.size()) / sampleRate;
    size_t start = 0;
    while (start < pitches.size()) {
        if (pitches[start] == -1000) { ++start; continue; }
        size_t end = start + 1;
        while (end < pitches.size() && pitches[end] == pitches[start]) ++end;
        double first = std::max(0.0, frames[start].time - window / 2 / rate + 0.015);
        double last = std::min(duration, frames[end - 1].time - window / 2 / rate + hop / rate + 0.035);
        if (last - first >= 0.08) {
            LGCorpusEvent e{};
            e.onset = float(first); e.offset = float(last); e.pitch = float(pitches[start]); e.type = LG_CORPUS_EVENT_NOTE;
            out.push_back(e);
        }
        start = end;
    }
    return out;
}

// Vibrato from an f0 track: least-squares sinusoid over rates 3–9 Hz (0.02 Hz grid) on the
// detrended cents; found when it explains ≥ 50 % of the variance. depth = fitted amplitude.
static bool vibrato(const std::vector<LGVoiceFrame> &frames, double from, double to, double &rate, double &depth) {
    std::vector<double> c, t;
    for (const LGVoiceFrame &f : frames) if (f.time >= from && f.time < to && f.f0 > 0) { c.push_back(1200.0 * std::log2(f.f0 / 440.0)); t.push_back(f.time); }
    if (c.size() < 30) return false;
    double n = double(c.size()), sx = 0, sy = 0, sxx = 0, sxy = 0;
    for (size_t i = 0; i < c.size(); ++i) { sx += t[i]; sy += c[i]; sxx += t[i] * t[i]; sxy += t[i] * c[i]; }
    double slope = (n * sxy - sx * sy) / (n * sxx - sx * sx), icpt = (sy - slope * sx) / n;
    double var = 0;
    for (size_t i = 0; i < c.size(); ++i) { c[i] -= icpt + slope * t[i]; var += c[i] * c[i]; }
    double bestPower = 0, bestRate = 0, bestA = 0, bestB = 0;
    for (double r = 3.0; r <= 9.0; r += 0.02) {
        // Two-regressor least squares (cos, sin) — exact for non-integer periods.
        double cc = 0, ss = 0, cs = 0, yc = 0, ys = 0;
        for (size_t i = 0; i < c.size(); ++i) {
            double co = std::cos(2 * M_PI * r * t[i]), si = std::sin(2 * M_PI * r * t[i]);
            cc += co * co; ss += si * si; cs += co * si; yc += c[i] * co; ys += c[i] * si;
        }
        double det = cc * ss - cs * cs;
        if (std::fabs(det) < 1e-9) continue;
        double A = (yc * ss - ys * cs) / det, B = (ys * cc - yc * cs) / det;
        double explained = A * yc + B * ys;
        if (explained > bestPower) { bestPower = explained; bestRate = r; bestA = A; bestB = B; }
    }
    if (var <= 0 || bestPower < 0.5 * var) return false;
    rate = bestRate;
    depth = std::sqrt(bestA * bestA + bestB * bestB);
    return true;
}

// Chords from beat-synchronous chroma: 24 major/minor templates, cosine, 3-beat median smoothing.
static std::vector<LGCorpusEvent> chords(const std::vector<float> &sync, const std::vector<float> &bounds) {
    int beats = int(bounds.size()) - 1;
    std::vector<int> label(static_cast<size_t>(beats), -1);
    for (int b = 0; b < beats; ++b) {
        const float *v = &sync[size_t(b) * 12];
        double norm = 0;
        for (int i = 0; i < 12; ++i) norm += double(v[i]) * v[i];
        if (norm <= 0) continue;
        double best = -1;
        for (int chord = 0; chord < 24; ++chord) {
            int root = chord % 12, third = chord < 12 ? 4 : 3;
            double t[12] = {};
            t[root] = 1; t[(root + third) % 12] = 0.8; t[(root + 7) % 12] = 0.8;
            double dot = 0, tn = 0;
            for (int i = 0; i < 12; ++i) { dot += t[i] * v[i]; tn += t[i] * t[i]; }
            double score = dot / std::sqrt(norm * tn);
            if (score > best) { best = score; label[size_t(b)] = chord; }
        }
    }
    std::vector<int> smooth = label;
    for (int b = 1; b + 1 < beats; ++b) if (label[size_t(b - 1)] == label[size_t(b + 1)] && label[size_t(b)] != label[size_t(b - 1)]) smooth[size_t(b)] = label[size_t(b - 1)];
    std::vector<LGCorpusEvent> out;
    for (int b = 0; b < beats; ++b) {
        if (smooth[size_t(b)] < 0) continue;
        LGCorpusEvent e{};
        e.onset = bounds[size_t(b)]; e.offset = bounds[size_t(b + 1)]; e.pitch = float(smooth[size_t(b)] % 12); e.label = smooth[size_t(b)] < 12 ? 0 : 1;
        e.type = LG_CORPUS_EVENT_CHORD;
        out.push_back(e);
    }
    return out;
}

int main() {
    const int seeds = 8;
    std::printf("voice_accuracy: synthetic corpus v%d, %d clips per set\n", lg_corpus_version(), seeds);

    // Melody sets (48 kHz, 20 s clips, low and high voices).
    struct Set { const char *name; int kind; float snr; int reverb, bleed; float level; int highPass; double f1Min; };
    const Set sets[] = {
        {"melody_clean", LG_CORPUS_SUNG, 0, 0, 0, 0, 0, 0.95},
        {"repeated_notes", LG_CORPUS_REPEATED, 0, 0, 0, 0, 0, 0.95},
        {"vibrato", LG_CORPUS_VIBRATO, 0, 0, 0, 0, 0, 0.90},
        {"slides", LG_CORPUS_SLIDES, 0, 0, 0, 0, 0, 0.90},
        {"hum", LG_CORPUS_HUM, 0, 0, 0, 0, 0, 0.90},
        {"whistle", LG_CORPUS_WHISTLE, 0, 0, 0, 0, 0, 0.90},
        {"quiet_phone_mic", LG_CORPUS_SUNG, 0, 0, 0, -30, 1, 0.95},
        {"snr20_reverb_bleed", LG_CORPUS_SUNG, 20, 1, 1, 0, 0, 0.85},
        {"vibrato_snr20_reverb_bleed", LG_CORPUS_VIBRATO, 20, 1, 1, 0, 0, 0.85},
        {"snr10_reverb_bleed", LG_CORPUS_SUNG, 10, 1, 1, 0, 0, 0.70},
    };
    for (const Set &set : sets) {
        Totals notes, v1;
        int pitchFrames = 0;
        double rpaSum = 0, octaveSum = 0;
        int vibratoNotes = 0, vibratoFound = 0;
        double rateErr = 0, depthErr = 0;
        int rateCount = 0;
        double slideSq = 0;
        int slideFrames = 0;
        for (int s = 0; s < seeds; ++s) {
            Clip c = render(set.kind, uint32_t(100 + s), s % 3 == 2 ? 44100 : 48000, 20, set.snr, set.reverb, set.bleed, set.level, set.highPass);
            Analysis a = analyze(c, LG_VOICE_MELODY);
            std::vector<LGCorpusEvent> est = asEvents(a.notes);
            notes.add(lg_corpus_note_score(c.truth.data(), int(c.truth.size()), est.data(), int(est.size()), 0.05f, 50, 0));
            std::vector<float> f0(a.frames.size());
            for (size_t i = 0; i < f0.size(); ++i) f0[i] = a.frames[i].f0;
            int n = int(std::min(f0.size(), c.f0.size()));
            LGCorpusPitchScore ps = lg_corpus_pitch_score(c.f0.data(), f0.data(), n, 50);
            rpaSum += ps.rawPitchAccuracy * ps.voicedFrames;
            octaveSum += ps.octaveErrors * ps.voicedFrames;
            pitchFrames += ps.voicedFrames;
            if (set.snr == 0 && set.level == 0 && (set.kind == LG_CORPUS_SUNG || set.kind == LG_CORPUS_REPEATED)) {
                std::vector<LGCorpusEvent> old = v1Notes(c.audio, c.spec.sampleRate);
                v1.add(lg_corpus_note_score(c.truth.data(), int(c.truth.size()), old.data(), int(old.size()), 0.05f, 50, 0));
            }
            for (const LGCorpusEvent &e : c.truth) {
                if (e.type != LG_CORPUS_EVENT_NOTE) continue;
                if (e.vibratoCents >= 30 && e.offset - e.onset >= 0.9) {
                    ++vibratoNotes;
                    double rate = 0, depth = 0;
                    // Vibrato delay ≤ 0.3 s plus a 0.15 s fade-in.
                    if (vibrato(a.frames, e.onset + 0.45, e.offset - 0.06, rate, depth)) {
                        ++vibratoFound;
                        rateErr += std::fabs(rate - e.vibratoRate);
                        depthErr += std::fabs(depth - e.vibratoCents);
                        ++rateCount;
                    }
                }
                if (e.label == LG_CORPUS_ART_SLIDE) {
                    for (int k = int((e.onset - 0.15f) * 100); k <= int((e.onset + 0.15f) * 100); ++k) {
                        if (k < 0 || k >= n || c.f0[size_t(k)] <= 0 || f0[size_t(k)] <= 0) continue;
                        double d = 1200.0 * std::log2(f0[size_t(k)] / c.f0[size_t(k)]);
                        slideSq += d * d;
                        ++slideFrames;
                    }
                }
            }
        }
        std::printf("%s: notes %d/%d matched of %d estimated\n", set.name, notes.matched, notes.ref, notes.est);
        std::string base = set.name;
        metric((base + ".note_f1").c_str(), notes.f1(), ">=", set.f1Min);
        CHECK(notes.f1() >= set.f1Min, "%s note F1 %.4f", set.name, notes.f1());
        double rpa = pitchFrames ? rpaSum / pitchFrames : 0, octave = pitchFrames ? octaveSum / pitchFrames : 0;
        if (set.snr == 0 && set.kind != LG_CORPUS_SLIDES) {
            metric((base + ".raw_pitch_accuracy").c_str(), rpa, ">=", 0.98);
            CHECK(rpa >= 0.98, "%s RPA %.4f", set.name, rpa);
        } else {
            metric((base + ".raw_pitch_accuracy").c_str(), rpa, ">=", 0.95);
            CHECK(rpa >= 0.95, "%s RPA %.4f", set.name, rpa);
        }
        metric((base + ".octave_errors").c_str(), octave, "<=", 0.005);
        CHECK(octave <= 0.005, "%s octave errors %.4f", set.name, octave);
        if (set.kind == LG_CORPUS_REPEATED && set.snr == 0) {
            metric("repeated_notes.split_recall", notes.recall(), ">=", 0.95);
            CHECK(notes.recall() >= 0.95, "repeated-note split recall %.4f", notes.recall());
        }
        if (v1.ref > 0) {
            metric((base + ".v1_note_f1").c_str(), v1.f1(), "<=", notes.f1());
            CHECK(notes.f1() >= v1.f1(), "%s: v2 %.4f < v1 %.4f", set.name, notes.f1(), v1.f1());
        }
        if (set.kind == LG_CORPUS_VIBRATO && set.snr == 0) {
            double found = vibratoNotes ? double(vibratoFound) / vibratoNotes : 0;
            metric("vibrato.found", found, ">=", 0.90);
            CHECK(found >= 0.90, "vibrato found %.3f (%d notes)", found, vibratoNotes);
            metric("vibrato.rate_error_hz", rateCount ? rateErr / rateCount : 9, "<=", 0.5);
            CHECK(rateCount && rateErr / rateCount <= 0.5, "vibrato rate error");
            metric("vibrato.depth_error_cents", rateCount ? depthErr / rateCount : 999, "<=", 15);
            CHECK(rateCount && depthErr / rateCount <= 15, "vibrato depth error");
        }
        if (set.kind == LG_CORPUS_SLIDES) {
            double rms = slideFrames ? std::sqrt(slideSq / slideFrames) : 999;
            metric("slides.rms_cents", rms, "<=", 25);
            CHECK(rms <= 25, "slide RMS %.2f cents over %d frames", rms, slideFrames);
        }
    }

    // Beatbox: class accuracy and onset F1, clean and at 20 dB with room reverb.
    for (int noisy = 0; noisy <= 1; ++noisy) {
        int ref = 0;
        double correct = 0;
        Totals onsets;
        int confusion[30] = {};
        for (int s = 0; s < seeds; ++s) {
            Clip c = render(LG_CORPUS_BEATBOX, uint32_t(200 + s), s % 2 ? 44100 : 48000, 20, noisy ? 20.0f : 0.0f, noisy);
            Analysis a = analyze(c, LG_VOICE_BEATBOX);
            std::vector<LGCorpusEvent> hits;
            std::vector<float> rt, et;
            for (const LGVoiceOnset &o : a.onsets) { LGCorpusEvent e{}; e.onset = o.time; e.type = LG_CORPUS_EVENT_HIT; e.label = o.kind; hits.push_back(e); et.push_back(o.time); }
            for (const LGCorpusEvent &e : c.truth) rt.push_back(e.onset);
            int conf[30];
            float acc = lg_corpus_class_accuracy(c.truth.data(), int(c.truth.size()), hits.data(), int(hits.size()), 0.05f, conf);
            for (int i = 0; i < 30; ++i) confusion[i] += conf[i];
            correct += acc * double(rt.size());
            ref += int(rt.size());
            onsets.add(lg_corpus_onset_score(rt.data(), int(rt.size()), et.data(), int(et.size()), 0.05f));
        }
        double accuracy = ref ? correct / ref : 0;
        const char *name = noisy ? "beatbox_snr20_reverb" : "beatbox_clean";
        std::printf("%s confusion (rows kick/snare/closed/open; cols + missed):\n", name);
        for (int r = 0; r < 4; ++r) std::printf("    %4d %4d %4d %4d %4d | %d\n", confusion[r * 6], confusion[r * 6 + 1], confusion[r * 6 + 2], confusion[r * 6 + 3], confusion[r * 6 + 4], confusion[r * 6 + 5]);
        metric((std::string(name) + ".class_accuracy").c_str(), accuracy, ">=", noisy ? 0.90 : 0.95);
        CHECK(accuracy >= (noisy ? 0.90 : 0.95), "%s accuracy %.4f", name, accuracy);
        metric((std::string(name) + ".onset_f1").c_str(), onsets.f1(), ">=", noisy ? 0.90 : 0.95);
        CHECK(onsets.f1() >= (noisy ? 0.90 : 0.95), "%s onset F1 %.4f", name, onsets.f1());
    }

    // Chords from beat-synchronous chroma (piano and guitar renders), and the poly note drafts:
    // Basic Pitch (LG_VOICE_CHORDS) and the non-NN Klapuri fallback (LG_VOICE_CHORDS_LITE).
    {
        double agree = 0, total = 0;
        Totals basic, klapuri;
        for (int s = 0; s < seeds; ++s) {
            Clip c = render(LG_CORPUS_POLY, uint32_t(300 + s), 48000, 20);
            std::vector<float> bounds;
            for (float t = 0; t < c.spec.seconds; t += 0.25f) bounds.push_back(t);
            Analysis lite = analyze(c, LG_VOICE_CHORDS_LITE, bounds);
            std::vector<LGCorpusEvent> est = chords(lite.sync, bounds);
            double len = 0;
            for (const LGCorpusEvent &e : c.truth) if (e.type == LG_CORPUS_EVENT_CHORD) len += e.offset - e.onset;
            agree += lg_corpus_chord_overlap(c.truth.data(), int(c.truth.size()), est.data(), int(est.size())) * len;
            total += len;
            std::vector<LGCorpusEvent> notes = asEvents(lite.poly);
            klapuri.add(lg_corpus_note_score(c.truth.data(), int(c.truth.size()), notes.data(), int(notes.size()), 0.05f, 50, 0));
            if (lg_basic_pitch_available() && s < 2) {  // basic_pitch_test covers more
                Analysis full = analyze(c, LG_VOICE_CHORDS);
                std::vector<LGCorpusEvent> bp = asEvents(full.poly);
                basic.add(lg_corpus_note_score(c.truth.data(), int(c.truth.size()), bp.data(), int(bp.size()), 0.05f, 50, 0));
            }
        }
        metric("chords.majmin", total > 0 ? agree / total : 0, ">=", 0.85);
        CHECK(total > 0 && agree / total >= 0.85, "chord majmin %.4f", agree / total);
        metric("poly.klapuri_note_f1", klapuri.f1(), ">=", 0.70);
        CHECK(klapuri.f1() >= 0.70, "Klapuri poly note F1 %.4f", klapuri.f1());
        if (lg_basic_pitch_available()) {
            metric("poly.basic_pitch_note_f1", basic.f1(), ">=", 0.80);
            CHECK(basic.f1() >= 0.80, "Basic Pitch poly note F1 %.4f", basic.f1());
        }
    }

    // Speed: a 120 s melody take at 48 kHz (CPU time, analysis only).
    {
        Clip c = render(LG_CORPUS_VIBRATO, 77, 48000, 120);
        std::clock_t t0 = std::clock();
        LGVoiceAnalyzer *a = lg_voice_create(48000, LG_VOICE_MELODY, 120);
        for (size_t i = 0; i < c.audio.size(); i += 4800) lg_voice_push(a, c.audio.data() + i, int(std::min<size_t>(4800, c.audio.size() - i)));
        lg_voice_finish(a);
        std::vector<LGVoiceNote> notes(4000);
        lg_voice_notes(a, notes.data(), 4000);
        double seconds = double(std::clock() - t0) / CLOCKS_PER_SEC;
        lg_voice_destroy(a);
        metric("speed.melody_120s_48k_cpu_seconds", seconds, "<=", 2.5);
        CHECK(seconds <= 2.5, "120 s analysed in %.2f s of CPU", seconds);
    }

    if (const char *path = std::getenv("GRILLA_VOICE_METRICS")) {
        std::string out = path;
        size_t slash = out.find_last_of('/');
        out = (slash == std::string::npos ? std::string() : out.substr(0, slash + 1)) + "voice-metrics-v2.json";
        json += "  \"corpus_version\": " + std::to_string(lg_corpus_version()) + "\n}\n";
        if (FILE *f = std::fopen(out.c_str(), "w")) { std::fputs(json.c_str(), f); std::fclose(f); }
    }
    if (failures) {
        std::printf("voice_accuracy: %d failure(s)\n", failures);
        return 1;
    }
    std::printf("voice_accuracy: ok\n");
    return 0;
}
