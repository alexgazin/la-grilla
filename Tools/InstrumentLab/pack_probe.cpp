// La Grilla pack probe (build 65): one instrument of a full pack through the app's own install and
// playback code on Linux, for before/after reports (scripts/instruments/probe_packs.py).
//
//   pack_probe audio.flac zones.json cache.lgs3 pitch [seconds=14]
//
// 1. lg_pack_decode: FLAC + zone table → .lgs3 cache, exactly as the iPhone installs a lossless pack
//    (an AAC pack is decoded by ffmpeg and re-encoded to FLAC first, so both go through one path);
// 2. the stream itself, read with dr_flac: stereo width as side/mid energy (dB; −inf for mono) and the
//    L/R correlation over every zone;
// 3. lg_pack_load + the kernel's offline streaming render: a phrase (chords and a melody across the
//    range at several velocities) and a velocity sweep on `pitch` (8 notes, 16…127), with loudness
//    (K-weighted, as lgs_lab measure), peak, the render's own side/mid and the stream underruns.
// Prints one JSON object. Plain C++17; links GrillaKernel.cpp, StreamEngine.cpp and PackDecode.cpp
// (which holds the dr_flac implementation).
#include "GrillaKernel.h"
#include "GrillaPack.h"
#include "GrillaStream.h"
#include "InstrumentMetrics.hpp"
#include "ThirdParty/dr_flac.h"
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <string>
#include <vector>

namespace {
constexpr int Rate = 48000;
constexpr int TicksPerSecond = 1920;   // 960 per quarter at 120 bpm

double db(double v) { return v > 0 ? 20 * std::log10(v) : -200.0; }

struct Width { double sideDB = -200, correlation = 1; };

Width streamWidth(const char *path, int &channels) {
    Width out;
    drflac *flac = drflac_open_file(path, nullptr);
    if (!flac) return out;
    channels = int(flac->channels);
    if (channels == 2) {
        std::vector<int16_t> buffer(8192 * 2);
        double mid = 0, side = 0, ll = 0, rr = 0, lr = 0;
        for (;;) {
            const auto got = drflac_read_pcm_frames_s16(flac, 8192, buffer.data());
            if (got == 0) break;
            for (size_t i = 0; i < size_t(got); i++) {
                const double l = buffer[i * 2], r = buffer[i * 2 + 1];
                mid += (l + r) * (l + r) / 4; side += (l - r) * (l - r) / 4; ll += l * l; rr += r * r; lr += l * r;
            }
        }
        out.sideDB = mid > 0 && side > 0 ? 10 * std::log10(side / mid) : -200;
        out.correlation = ll > 0 && rr > 0 ? lr / std::sqrt(ll * rr) : 1;
    }
    drflac_close(flac);
    return out;
}

struct Render { std::vector<float> stereo; uint64_t underruns = 0; };

Render render(LGSampleBank *bank, const std::vector<LGNote> &notes, double seconds) {
    Render out;
    auto *k = lg_create(Rate);
    if (!k) return out;
    if (lg_stream_config(k, 48, 32768, 8192) != 1 || lg_stream_start(k, 0) != 1) { lg_destroy(k); return out; }
    std::array<LGSampleBank *, 8> instruments{};
    std::array<LGSampleBank *, 16> pads{};
    instruments[0] = bank;
    std::array<LGProjectTrack, 1> tracks = {{{{0, 0, 1}, 2, 0, 0, 77}}};
    // When the kernel has per-track realism (lg_track_realism, build 65, engineer T), a width of 1 here
    // makes the render carry the recorded side; without it a stereo bank plays as the mean of L and R.
    if (!lg_submit_project_samples(k, notes.data(), int(notes.size()), 120, 0, 3840 * 64, 0, 1, 1, tracks.data(), 1, 0, 0, 0,
                                   instruments.data(), pads.data())) { lg_destroy(k); return out; }
    LGTrackFeel feel{};
    feel.releaseSeconds = 0.3f; feel.velocityCurve = 1.2f; feel.identity = 77;
    lg_track_feel(k, &feel, 1);
    lg_seek(k, 0);
    std::array<float, 1> a{}, c{};
    lg_render(k, a.data(), c.data(), 1);
    lg_play(k, 1);
    const int frames = int(seconds * Rate);
    std::vector<float> l(static_cast<size_t>(frames)), r(static_cast<size_t>(frames));
    for (int pos = 0; pos < frames; pos += 512) lg_render(k, l.data() + pos, r.data() + pos, std::min(512, frames - pos));
    LGStreamStats stats{};
    if (lg_stream_stats(k, &stats) == 1) out.underruns = stats.underruns;
    lg_destroy(k);
    out.stereo.resize(size_t(frames) * 2);
    for (int i = 0; i < frames; i++) { out.stereo[size_t(i) * 2] = l[size_t(i)]; out.stereo[size_t(i) * 2 + 1] = r[size_t(i)]; }
    return out;
}

void measure(const std::vector<float> &x, double &peak, double &sideDB) {
    peak = 0; double mid = 0, side = 0;
    for (size_t i = 0; i + 1 < x.size(); i += 2) {
        peak = std::max({peak, double(std::abs(x[i])), double(std::abs(x[i + 1]))});
        mid += double(x[i] + x[i + 1]) * double(x[i] + x[i + 1]) / 4; side += double(x[i] - x[i + 1]) * double(x[i] - x[i + 1]) / 4;
    }
    sideDB = mid > 0 && side > 0 ? 10 * std::log10(side / mid) : -200;
}

LGNote note(double at, double length, int pitch, int velocity) {
    LGNote n{};
    n.tick = int(at * TicksPerSecond); n.duration = int(length * TicksPerSecond); n.pitch = pitch; n.velocity = velocity;
    n.track = 0; n.pad = -1; n.instrument = 0;
    return n;
}
}  // namespace

int main(int argc, char **argv) {
    if (argc < 5) { std::fprintf(stderr, "usage: pack_probe audio.flac zones.json cache.lgs3 pitch [seconds=14]\n"); return 2; }
    const int pitch = std::atoi(argv[4]);
    double seconds = 14;
    for (int i = 5; i < argc; i++) { std::string arg = argv[i]; if (arg.rfind("seconds=", 0) == 0) seconds = std::atof(arg.c_str() + 8); }
    char sha[65] = {0};
    if (!lg_pack_decode(argv[1], argv[2], argv[3], 200, sha)) { std::printf("{\"error\":\"lg_pack_decode refused the pack\"}\n"); return 3; }
    LGPackInfo info{};
    if (!lg_pack_check(argv[3], &info)) { std::printf("{\"error\":\"lg_pack_check refused the cache\"}\n"); return 3; }
    int channels = 1;
    const Width width = streamWidth(argv[1], channels);
    LGSampleBank *bank = lg_pack_load(argv[3], 0);
    if (!bank) { std::printf("{\"error\":\"lg_pack_load refused the cache\"}\n"); return 3; }
    // The phrase: I–vi–IV–V triads around `pitch` (mf, p, f, ff), then a melody up two octaves at rising velocity.
    std::vector<LGNote> phrase;
    const int chords[4][3] = {{0, 4, 7}, {-3, 0, 4}, {-7, -3, 0}, {-5, -1, 2}};
    const int velocities[4] = {80, 45, 105, 127};
    for (int c = 0; c < 4; c++)
        for (int n = 0; n < 3; n++) phrase.push_back(note(c * 1.5, 1.3, pitch + chords[c][n] - 12, velocities[c]));
    const int scale[8] = {0, 2, 4, 5, 7, 9, 11, 12};
    for (int i = 0; i < 16; i++) phrase.push_back(note(6.0 + i * 0.25, 0.22, pitch + scale[i % 8] + 12 * (i / 8), 30 + i * 6));
    phrase.push_back(note(10.2, 2.5, pitch - 12, 100));
    const Render song = render(bank, phrase, seconds);
    std::vector<LGNote> sweep;
    const int steps[8] = {16, 32, 48, 64, 80, 96, 112, 127};
    for (int i = 0; i < 8; i++) sweep.push_back(note(i * 2.0, 1.5, pitch, steps[i]));
    const Render swept = render(bank, sweep, 16.5);
    lg_sample_release(bank);
    if (song.stereo.empty() || swept.stereo.empty()) { std::printf("{\"error\":\"the kernel refused the bank\"}\n"); return 3; }
    double peak = 0, renderSide = 0;
    measure(song.stereo, peak, renderSide);
    const double lufs = lgmetrics::loudness(song.stereo, 2, Rate, 0, song.stereo.size() / 2);
    std::printf("{\"pcmSha256\":\"%s\",\"rate\":%d,\"channels\":%d,\"zones\":%d,\"headFrames\":%d,\"pcmFrames\":%lld,\"cacheBytes\":%lld,"
                "\"streamSideDB\":%.2f,\"streamCorrelation\":%.4f,\"renderLufs\":%.2f,\"renderPeakDB\":%.2f,\"renderSideDB\":%.2f,"
                "\"underruns\":%llu,\"velocity\":[",
                sha, info.rate, info.channels, info.zoneCount, info.headFrames, (long long)info.pcmFrames, (long long)info.fileBytes,
                width.sideDB, width.correlation, lufs, db(peak), renderSide, (unsigned long long)(song.underruns + swept.underruns));
    for (int i = 0; i < 8; i++) {
        const double v = lgmetrics::loudness(swept.stereo, 2, Rate, size_t(i * 2.0 * Rate), size_t(1.0 * Rate));
        std::printf("%s{\"velocity\":%d,\"lufs\":%.2f}", i ? "," : "", steps[i], v);
    }
    std::printf("]}\n");
    return 0;
}
