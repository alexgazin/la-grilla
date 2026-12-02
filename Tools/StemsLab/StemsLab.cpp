// 61 · StemsLab (group S): the stems gate's tool, built by scripts/stems/build_lab.sh (never part of the app).
//
//   StemsLab mix <dir> <clips> <seconds>      synthetic songs with known stems: drums, bass and keys rendered by
//                                             our kernel's built-in voices, vocals by the 59 VoiceCorpus singer;
//                                             each clip is <dir>/clipNN/{mix,truth}.f32 (planar float32)
//   StemsLab separate <model> <clip dir> [threads]
//                                             runs the C++ job on mix.f32 (separate.py normalisation), writes
//                                             cpp.f32 ([4 stems × 2][frames]) and prints the timing
//   StemsLab bench <model> [threads] [segments]
//                                             wall and CPU time per segment and per minute of audio, GFLOP per
//                                             segment and the job's peak memory (A1.4, gate day 10's
//                                             `--stems-bench` numbers, measured here on Linux)
#include "GrillaKernel.h"
#include "GrillaStems.h"
#include "GrillaVoiceCorpus.h"
#include "HTDemucs.hpp"
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <ctime>
#include <string>
#include <sys/stat.h>
#include <vector>

namespace {

const int kRate = 44100;

uint32_t hashMix(uint32_t x) {
    x ^= x >> 16; x *= 0x7FEB352Du; x ^= x >> 15; x *= 0x846CA68Bu; x ^= x >> 16;
    return x;
}

bool writeFloats(const std::string &path, const std::vector<float> &values) {
    FILE *file = std::fopen(path.c_str(), "wb");
    if (!file) return false;
    const bool ok = std::fwrite(values.data(), sizeof(float), values.size(), file) == values.size();
    return std::fclose(file) == 0 && ok;
}

bool readFloats(const std::string &path, std::vector<float> &values) {
    FILE *file = std::fopen(path.c_str(), "rb");
    if (!file) return false;
    std::fseek(file, 0, SEEK_END);
    const long bytes = std::ftell(file);
    std::fseek(file, 0, SEEK_SET);
    values.resize(size_t(bytes) / sizeof(float));
    const bool ok = std::fread(values.data(), sizeof(float), values.size(), file) == values.size();
    std::fclose(file);
    return ok;
}

// One instrument's notes through a fresh kernel: stereo planar [2][frames].
std::vector<float> renderNotes(const std::vector<LGNote> &notes, double bpm, int64_t frames) {
    std::vector<float> out(size_t(2 * frames), 0.f);
    LGKernel *k = lg_create(kRate);
    const int end = 3840 * 64;
    lg_submit(k, notes.data(), int(notes.size()), bpm, 0, end, 0, 0);
    lg_seek(k, 0);
    lg_play(k, 1);
    std::vector<float> left(512), right(512);
    for (int64_t at = 0; at < frames; at += 512) {
        const int n = int(std::min<int64_t>(512, frames - at));
        lg_render(k, left.data(), right.data(), n);
        for (int i = 0; i < n; i++) {
            out[size_t(at + i)] = left[size_t(i)];
            out[size_t(frames + at + i)] = right[size_t(i)];
        }
    }
    lg_destroy(k);
    return out;
}

int mix(const std::string &dir, int clips, double seconds) {
    mkdir(dir.c_str(), 0755);
    const int64_t frames = int64_t(seconds * kRate);
    const int progressions[4][4] = {{0, 9, 5, 7}, {0, 5, 7, 5}, {9, 5, 0, 7}, {2, 7, 0, 5}};
    for (int clip = 0; clip < clips; clip++) {
        const uint32_t seed = hashMix(uint32_t(clip) * 977u + 61u);
        const double bpm = 88 + (seed % 40);
        const int key = 40 + int((seed >> 8) % 7);  // E2…A#2
        const int *chords = progressions[(seed >> 12) % 4];
        const int bars = int(seconds * bpm / 240.0) + 1;
        std::vector<LGNote> drums, bass, keys;
        for (int bar = 0; bar < bars; bar++) {
            const int t = bar * 3840;
            const int root = key + chords[bar % 4];
            const bool minor = chords[bar % 4] == 9 || chords[bar % 4] == 2;
            for (int beat = 0; beat < 4; beat++) {
                drums.push_back({t + beat * 960, 120, 36, 110, 1, beat % 2 == 0 ? 0 : 1, 1});        // kick, snare
                drums.push_back({t + beat * 960 + 480, 60, 42, 70, 1, 2, 1});                          // hat
                if ((hashMix(seed + uint32_t(bar * 4 + beat)) & 3) == 0) drums.push_back({t + beat * 960 + 720, 60, 42, 55, 1, 2, 1});
            }
            for (int eighth = 0; eighth < 8; eighth++) {
                const int pitch = root + ((eighth == 3 || eighth == 7) ? 7 : 0);
                bass.push_back({t + eighth * 480, 400, pitch, 100, 2, -1, 2});
            }
            for (int half = 0; half < 2; half++) {
                const int base = root + 24;
                keys.push_back({t + half * 1920, 1800, base, 80, 0, -1, 0});
                keys.push_back({t + half * 1920, 1800, base + (minor ? 3 : 4), 75, 0, -1, 0});
                keys.push_back({t + half * 1920, 1800, base + 7, 75, 0, -1, 0});
            }
            if (bar % 2 == 1) keys.push_back({t + 960, 900, root + 36 + (minor ? 3 : 4), 70, 3, -1, 3});  // a melody line
        }
        std::vector<float> stems[4];
        stems[0] = renderNotes(drums, bpm, frames);
        stems[1] = renderNotes(bass, bpm, frames);
        stems[2] = renderNotes(keys, bpm, frames);
        // Vocals: the synthetic singer, mono in the centre.
        LGCorpusSpec spec{};
        spec.kind = (seed >> 16) % 2 == 0 ? LG_CORPUS_SUNG : LG_CORPUS_VIBRATO;
        spec.seed = seed;
        spec.sampleRate = kRate;
        spec.seconds = float(seconds);
        spec.levelDB = -8;
        spec.voice = int((seed >> 20) % 2);
        std::vector<float> voice(size_t(lg_corpus_length(&spec)) + 1, 0.f);
        const int voiced = lg_corpus_render(&spec, voice.data(), int(voice.size()), nullptr, 0, nullptr, nullptr, 0);
        stems[3].assign(size_t(2 * frames), 0.f);
        for (int64_t n = 0; n < frames && n < voiced; n++) stems[3][size_t(n)] = stems[3][size_t(frames + n)] = voice[size_t(n)];
        // Balance: every stem at the same RMS, the mix peaking at −3 dBFS.
        double rms[4];
        for (int s = 0; s < 4; s++) {
            double sum = 0;
            for (float v : stems[s]) sum += double(v) * v;
            rms[s] = std::sqrt(sum / double(stems[s].size())) + 1e-12;
        }
        std::vector<float> truth(size_t(8 * frames)), mixed(size_t(2 * frames), 0.f);
        for (int s = 0; s < 4; s++)
            for (size_t i = 0; i < size_t(2 * frames); i++) mixed[i] += float(stems[s][i] * (0.1 / rms[s]));
        float peak = 0;
        for (float v : mixed) peak = std::max(peak, std::fabs(v));
        const float scale = 0.708f / std::max(peak, 1e-6f);
        for (auto &v : mixed) v *= scale;
        for (int s = 0; s < 4; s++)
            for (size_t i = 0; i < size_t(2 * frames); i++) truth[size_t(s) * size_t(2 * frames) + i] = float(stems[s][i] * (0.1 / rms[s])) * scale;
        char name[32];
        std::snprintf(name, sizeof name, "/clip%02d", clip);
        const std::string clipDir = dir + name;
        mkdir(clipDir.c_str(), 0755);
        if (!writeFloats(clipDir + "/mix.f32", mixed) || !writeFloats(clipDir + "/truth.f32", truth)) {
            std::fprintf(stderr, "cannot write %s\n", clipDir.c_str());
            return 1;
        }
        std::printf("%s: %.0f BPM, rms drums %.3f bass %.3f keys %.3f vocals %.3f\n", clipDir.c_str(), bpm, rms[0], rms[1], rms[2], rms[3]);
    }
    return 0;
}

double cpuSeconds() {
    timespec ts;
    clock_gettime(CLOCK_PROCESS_CPUTIME_ID, &ts);
    return double(ts.tv_sec) + double(ts.tv_nsec) * 1e-9;
}

// separate.py: mean and unbiased std of the mono mix.
void monoStats(const std::vector<float> &planar, int64_t frames, float &mean, float &std) {
    double sum = 0, squares = 0;
    for (int64_t n = 0; n < frames; n++) {
        const double m = (double(planar[size_t(n)]) + double(planar[size_t(frames + n)])) / 2;
        sum += m;
        squares += m * m;
    }
    const double mu = sum / double(frames);
    mean = float(mu);
    std = float(std::sqrt(std::max(0.0, (squares - double(frames) * mu * mu) / double(frames - 1))));
}

int separate(const std::string &modelPath, const std::string &clipDir, int threads) {
    std::vector<float> planar;
    if (!readFloats(clipDir + "/mix.f32", planar)) { std::fprintf(stderr, "no mix in %s\n", clipDir.c_str()); return 1; }
    const int64_t frames = int64_t(planar.size() / 2);
    LGStemsModel *model = lg_stems_open(modelPath.c_str(), 0);
    if (!model) { std::fprintf(stderr, "cannot open %s\n", modelPath.c_str()); return 1; }
    LGStemsModelInfo info{};
    lg_stems_info(model, &info);
    float mean = 0, std = 1;
    monoStats(planar, frames, mean, std);
    LGStemsOptions options{threads, 256, 0.25f, 0};
    LGStemsJob *job = lg_stems_job_create(model, frames, mean, std, &options);
    const int L = info.segmentFrames;
    std::vector<float> input(size_t(2 * L)), out(size_t(8) * size_t(L)), stems(size_t(8 * frames));
    const auto started = std::chrono::steady_clock::now();
    const double cpu = cpuSeconds();
    for (int index = 0; index < lg_stems_job_segments(job); index++) {
        const int64_t start = lg_stems_job_segment_start(job, index);
        for (int64_t n = 0; n < L; n++)
            for (int c = 0; c < 2; c++) {
                const int64_t f = start + n;
                input[size_t(2 * n + c)] = (f >= 0 && f < frames) ? planar[size_t(c * frames + f)] : 0.f;
            }
        int64_t first = 0;
        const int64_t count = lg_stems_job_run(job, index, input.data(), out.data(), L, &first);
        if (count < 0) { std::fprintf(stderr, "segment %d failed: %lld\n", index, (long long)count); return 1; }
        for (int s = 0; s < 4; s++)
            for (int c = 0; c < 2; c++)
                for (int64_t n = 0; n < count; n++)
                    stems[size_t((s * 2 + c) * frames + first + n)] = out[size_t(s) * size_t(L) * 2 + size_t(2 * n + c)];
    }
    const double wall = std::chrono::duration<double>(std::chrono::steady_clock::now() - started).count();
    LGStemsStats stats{};
    lg_stems_job_stats(job, &stats);
    std::printf("%s: %d segments, %.1f s wall, %.1f s CPU, peak %.1f MB\n", clipDir.c_str(), lg_stems_job_segments(job), wall, cpuSeconds() - cpu,
                stats.peakBytes / 1e6);
    lg_stems_job_destroy(job);
    lg_stems_close(model);
    return writeFloats(clipDir + "/cpp.f32", stems) ? 0 : 1;
}

int bench(const std::string &modelPath, int threads, int segments) {
    std::string error;
    auto file = lgstems::LGDMFile::open(modelPath.c_str(), false, &error);
    lgstems::Spec spec;
    if (!file || !spec.bind(*file, &error)) { std::fprintf(stderr, "%s: %s\n", modelPath.c_str(), error.c_str()); return 1; }
    LGStemsModel *model = lg_stems_open(modelPath.c_str(), 0);
    LGStemsModelInfo info{};
    lg_stems_info(model, &info);
    const int L = info.segmentFrames;
    const int64_t stride = int64_t(0.75 * L);
    const int64_t frames = stride * (segments - 1) + L;
    std::vector<float> input(size_t(2 * L)), out(size_t(8) * size_t(L));
    for (int64_t n = 0; n < L; n++)
        for (int c = 0; c < 2; c++) input[size_t(2 * n + c)] = float(0.3 * std::sin(0.002 * double(n) * (c + 1)) + 0.1 * std::sin(0.31 * double(n)));
    LGStemsOptions options{threads, 256, 0.25f, 0};
    LGStemsJob *job = lg_stems_job_create(model, frames, 0.f, 0.2f, &options);
    double wallTotal = 0, cpuTotal = 0;
    int counted = 0;
    for (int index = 0; index < segments; index++) {
        const double cpu = cpuSeconds();
        int64_t first = 0;
        if (lg_stems_job_run(job, index, input.data(), out.data(), L, &first) < 0) { std::fprintf(stderr, "segment failed\n"); return 1; }
        LGStemsStats stats{};
        lg_stems_job_stats(job, &stats);
        const double used = cpuSeconds() - cpu;
        std::printf("segment %d: %.2f s wall, %.2f s CPU%s\n", index, stats.lastSegmentSeconds, used, index == 0 ? " (records the arena plan)" : "");
        if (index > 0) { wallTotal += stats.lastSegmentSeconds; cpuTotal += used; counted++; }
    }
    LGStemsStats stats{};
    lg_stems_job_stats(job, &stats);
    const double perMinute = 60.0 * kRate / double(stride);
    const double wall = wallTotal / std::max(1, counted), cpu = cpuTotal / std::max(1, counted);
    std::printf("threads %d: %.2f s wall / %.2f s CPU per segment; %.1f s wall per minute of audio (%.2f × real time); peak %.1f MB "
                "(estimate %.1f MB + job buffers)\n",
                threads, wall, cpu, wall * perMinute, wall * perMinute / 60.0, stats.peakBytes / 1e6,
                lgstems::estimatePeakBytes(spec, threads, 256) / 1e6);
    // FLOPs per segment from one forward.
    {
        lgstems::Pool pool(threads);
        lgstems::Arena arena(0);
        lgstems::Work work;
        work.pool = &pool;
        work.arena = &arena;
        lgstems::FFT fft(spec.config.nfft);
        const std::vector<double> window = lgstems::hannWindow(spec.config.nfft);
        std::vector<float> planar(size_t(2 * L)), result(size_t(8) * size_t(L));
        for (int64_t n = 0; n < L; n++) { planar[size_t(n)] = input[size_t(2 * n)]; planar[size_t(L + n)] = input[size_t(2 * n + 1)]; }
        lgstems::FlushDenormals flush;
        lgstems::forwardSegment(spec, fft, window, planar.data(), result.data(), work);
        std::printf("matrix products: %.1f GFLOP per segment, %.0f GFLOP/s at the measured wall time\n", work.flops / 1e9, work.flops / 1e9 / wall);
    }
    lg_stems_job_destroy(job);
    lg_stems_close(model);
    return 0;
}

}  // namespace

int main(int argc, char **argv) {
    if (argc >= 5 && std::strcmp(argv[1], "mix") == 0) return mix(argv[2], std::atoi(argv[3]), std::atof(argv[4]));
    if (argc >= 4 && std::strcmp(argv[1], "separate") == 0) return separate(argv[2], argv[3], argc > 4 ? std::atoi(argv[4]) : 2);
    if (argc >= 3 && std::strcmp(argv[1], "bench") == 0) return bench(argv[2], argc > 3 ? std::atoi(argv[3]) : 2, argc > 4 ? std::atoi(argv[4]) : 4);
    std::fprintf(stderr, "usage: StemsLab mix <dir> <clips> <seconds> | separate <model> <clip dir> [threads] | bench <model> [threads] [segments]\n");
    return 2;
}
