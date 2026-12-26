// La Grilla instrument lab (build 59): the DSP half of scripts/instruments.
//
// Plain C++17, no dependencies; `render` links the app's GrillaKernel.cpp so previews and contract
// renders go through the same sampler the iPhone uses. Python drives it with raw little-endian
// int16 interleaved PCM files and reads one JSON object per command from stdout.
//
//   lgs_lab prep    in.s16 out.s16 channels rate [key=value …]   trim, tail, loop search, crossfade
//   lgs_lab concat  list.txt out.s16 channels [gap=2048]           zones + gain + gaps → one stream
//   lgs_lab compare orig.s16 decoded.s16 channels zones.txt rate   AAC round trip and loop seams
//   lgs_lab render  stream.s16 rate zones.txt notes.txt out.s16 [key=value …]   kernel render
//   lgs_lab measure in.s16 channels rate [from=s] [seconds=s]      peak, K-weighted loudness, DC
//   lgs_lab partials in.s16|- channels rate zones.txt              84: the harmonics of each take's key in its sound
#include "GrillaKernel.h"
#include "InstrumentMetrics.hpp"
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <iostream>
#include <limits>
#include <map>
#include <numeric>
#include <sstream>
#include <string>
#include <vector>

namespace {
constexpr double Pi = 3.14159265358979323846;
constexpr long KernelCrossfade = 256;   // GrillaKernel.cpp sampleFrame `crossfade`

std::vector<int16_t> readPCM(const std::string &path) {
    std::ifstream in(path, std::ios::binary);
    if (!in) { std::fprintf(stderr, "cannot read %s\n", path.c_str()); std::exit(2); }
    in.seekg(0, std::ios::end);
    const auto bytes = size_t(in.tellg());
    in.seekg(0);
    std::vector<int16_t> data(bytes / 2);
    in.read(reinterpret_cast<char *>(data.data()), std::streamsize(data.size() * 2));
    return data;
}

void writePCM(const std::string &path, const std::vector<int16_t> &data) {
    std::ofstream out(path, std::ios::binary);
    out.write(reinterpret_cast<const char *>(data.data()), std::streamsize(data.size() * 2));
}

std::map<std::string, std::string> options(int argc, char **argv, int from) {
    std::map<std::string, std::string> result;
    for (int i = from; i < argc; i++) {
        const std::string arg = argv[i];
        const auto eq = arg.find('=');
        if (eq != std::string::npos) result[arg.substr(0, eq)] = arg.substr(eq + 1);
    }
    return result;
}

double opt(const std::map<std::string, std::string> &o, const char *key, double fallback) {
    const auto it = o.find(key);
    return it == o.end() ? fallback : std::atof(it->second.c_str());
}

using lgmetrics::loudness;
using lgmetrics::db;

std::vector<float> toFloat(const std::vector<int16_t> &pcm) {
    std::vector<float> out(pcm.size());
    for (size_t i = 0; i < pcm.size(); i++) out[i] = float(pcm[i]) / 32768.f;
    return out;
}

std::vector<float> mono(const std::vector<float> &x, int channels) {
    if (channels == 1) return x;
    const size_t frames = x.size() / size_t(channels);
    std::vector<float> m(frames);
    for (size_t i = 0; i < frames; i++) {
        float s = 0;
        for (int c = 0; c < channels; c++) s += x[i * size_t(channels) + size_t(c)];
        m[i] = s / float(channels);
    }
    return m;
}

// YIN on `count` frames from `from`; returns f0 in Hz or 0 when unvoiced.
double yin(const std::vector<float> &m, size_t from, double rate, double fmin = 27, double fmax = 4200) {
    const int window = 2048;
    const int maxLag = std::min(int(rate / fmin), 4096), minLag = std::max(2, int(rate / fmax));
    if (from + size_t(window + maxLag) > m.size()) {
        if (m.size() < size_t(window + maxLag + 1)) return 0;
        from = m.size() - size_t(window + maxLag + 1);
    }
    std::vector<double> d(size_t(maxLag + 1), 0);
    for (int tau = 1; tau <= maxLag; tau++) {
        double s = 0;
        for (int j = 0; j < window; j++) { const double diff = m[from + size_t(j)] - m[from + size_t(j + tau)]; s += diff * diff; }
        d[size_t(tau)] = s;
    }
    std::vector<double> cmnd(size_t(maxLag + 1), 1);
    double running = 0;
    for (int tau = 1; tau <= maxLag; tau++) { running += d[size_t(tau)]; cmnd[size_t(tau)] = running > 0 ? d[size_t(tau)] * tau / running : 1; }
    int best = -1;
    for (int tau = minLag; tau < maxLag; tau++) {
        if (cmnd[size_t(tau)] < 0.15) { while (tau + 1 < maxLag && cmnd[size_t(tau + 1)] < cmnd[size_t(tau)]) tau++; best = tau; break; }
    }
    if (best < 0) {
        double lowest = 1e9;
        for (int tau = minLag; tau < maxLag; tau++) if (cmnd[size_t(tau)] < lowest) { lowest = cmnd[size_t(tau)]; best = tau; }
        if (lowest > 0.4) return 0;
    }
    double refined = best;
    if (best > 1 && best < maxLag) {
        const double a = cmnd[size_t(best - 1)], b = cmnd[size_t(best)], c = cmnd[size_t(best + 1)];
        const double denom = a - 2 * b + c;
        if (std::abs(denom) > 1e-12) refined = best + 0.5 * (a - c) / denom;
    }
    return rate / refined;
}

// Normalized cross-correlation of m[a-w, a) with m[b-w, b) plus m[a, a+w) with m[b, b+w).
double similarity(const std::vector<float> &m, long a, long b, int w, int step = 1) {
    double ab = 0, aa = 0, bb = 0;
    for (int j = -w; j < w; j += step) {
        const long ia = a + j, ib = b + j;
        if (ia < 0 || ib < 0 || size_t(ia) >= m.size() || size_t(ib) >= m.size()) continue;
        ab += double(m[size_t(ia)]) * m[size_t(ib)]; aa += double(m[size_t(ia)]) * m[size_t(ia)]; bb += double(m[size_t(ib)]) * m[size_t(ib)];
    }
    return (aa > 0 && bb > 0) ? ab / std::sqrt(aa * bb) : 0;
}

struct Loop { long start = 0, end = 0; double score = -1; };

// Loop points on the steady part [lo, hi): end near hi, length between minLen and maxLen.
// Coarse search on every 4th frame, then a fine search around the best pair.
Loop findLoop(const std::vector<float> &m, long lo, long hi, long minLen, long maxLen, int w) {
    Loop best;
    if (hi - lo < minLen + 2 * w) return best;
    const long endFrom = std::max(lo + minLen, hi - std::max(long(w * 4), (hi - lo) / 6));
    for (long e = endFrom; e < hi - w; e += std::max(16L, (hi - endFrom) / 48)) {
        const long sFrom = std::max(lo + w, e - maxLen), sTo = e - minLen;
        for (long s = sFrom; s <= sTo; s += 4) {
            const double score = similarity(m, e, s, w / 2, 4);
            if (score > best.score) { best.score = score; best.start = s; best.end = e; }
        }
    }
    if (best.score < 0) return best;
    Loop fine = best;
    for (long e = best.end - 24; e <= best.end + 24; e++) {
        for (long s = best.start - 12; s <= best.start + 12; s++) {
            if (e - s < minLen || s < lo + w || e >= hi) continue;
            const double score = similarity(m, e, s, w);
            if (score > fine.score) { fine.score = score; fine.start = s; fine.end = e; }
        }
    }
    return fine;
}

int cmdPrep(int argc, char **argv) {
    if (argc < 6) return 2;
    const auto pcm = readPCM(argv[2]);
    const std::string outPath = argv[3];
    const int channels = std::atoi(argv[4]);
    const double rate = std::atof(argv[5]);
    const auto o = options(argc, argv, 6);
    const bool sustain = o.count("mode") && o.at("mode") == "sustain";
    const double maxSeconds = opt(o, "max", 4.0), fadeMs = opt(o, "fade", 30), threshold = opt(o, "threshold", -50);
    const double preroll = opt(o, "preroll", 2) / 1000, tailDB = opt(o, "tail", -60);
    const bool trim = opt(o, "trim", 1) > 0;
    auto x = toFloat(pcm);
    const size_t frames = x.size() / size_t(channels);
    // DC blocker (one-pole high-pass at 5 Hz): AAC cannot carry a DC offset, so an offset in a
    // DI recording would make the round trip look broken; 5 Hz is far below any note.
    if (opt(o, "dcblock", 1) > 0) {
        const double R = 1 - 2 * Pi * 5 / rate;
        for (int c = 0; c < channels; c++) {
            double px = 0, py = 0;
            for (size_t i = 0; i < frames; i++) {
                float &v = x[i * size_t(channels) + size_t(c)];
                const double y = v - px + R * py;
                px = v; py = y; v = float(y);
            }
        }
    }
    auto m = mono(x, channels);
    double peak = 0;
    for (float v : x) peak = std::max(peak, double(std::abs(v)));
    // Onset: the first frame above the threshold (or 40 dB under the peak, whichever is higher).
    const double gate = std::max(std::pow(10.0, threshold / 20), peak * std::pow(10.0, -40.0 / 20));
    size_t onset = 0;
    if (trim) {
        while (onset < frames) {
            bool above = false;
            for (int c = 0; c < channels; c++) above |= std::abs(x[onset * size_t(channels) + size_t(c)]) > gate;
            if (above) break;
            onset++;
        }
        onset = onset > size_t(preroll * rate) ? onset - size_t(preroll * rate) : 0;
        if (onset >= frames) onset = 0;
    }
    // Tail: the last frame above tailDB relative to the peak, plus 50 ms, capped at max.
    const double tailGate = peak * std::pow(10.0, tailDB / 20);
    size_t last = frames;
    while (last > onset + 1 && std::abs(m[last - 1]) < tailGate) last--;
    size_t length = std::min(frames - onset, size_t(maxSeconds * rate));
    length = std::min(length, std::max(size_t(0.05 * rate), last - onset + size_t(0.05 * rate)));
    length = std::min(length, frames - onset);
    long loopStart = 0, loopEnd = 0;
    double seam = -1;
    if (sustain) {
        const long attack = long(std::max(opt(o, "attack", 0.25) * rate, double(length) * 0.12));
        const long minLen = long(opt(o, "minLoop", 0.35) * rate), maxLen = long(opt(o, "maxLoop", 2.5) * rate);
        const double xfade = opt(o, "xfade", 120) / 1000;
        std::vector<float> zone(m.begin() + long(onset), m.begin() + long(onset + length));
        long hint0 = long(opt(o, "loopStart", -1)), hint1 = long(opt(o, "loopEnd", -1));
        Loop loop;
        if (hint0 > 0 && hint1 > hint0 && hint1 - long(onset) <= long(length) && hint0 > long(onset)) {
            loop.start = hint0 - long(onset); loop.end = hint1 - long(onset); loop.score = similarity(zone, loop.end, loop.start, 512);
        } else {
            loop = findLoop(zone, attack, long(length) - 64, std::min(minLen, long(length) / 3), maxLen, 1024);
        }
        if (loop.score > 0 && loop.end - loop.start >= 1100 && loop.start > KernelCrossfade + 1) {
            const long X = std::min({long(xfade * rate), (loop.end - loop.start) / 3, loop.start});
            for (long i = 0; i < X; i++) {
                const double theta = Pi / 2 * double(i) / double(X);
                const double keep = std::cos(theta), mix = std::sin(theta);
                for (int c = 0; c < channels; c++) {
                    const size_t dst = (onset + size_t(loop.end - X + i)) * size_t(channels) + size_t(c);
                    const size_t src = (onset + size_t(loop.start - X + i)) * size_t(channels) + size_t(c);
                    x[dst] = float(x[dst] * keep + x[src] * mix);
                }
            }
            // The kernel's loop convention (GrillaKernel.cpp sampleFrame): the last KernelCrossfade
            // frames before the zone end blend into [loopStart, loopStart + KernelCrossfade) and
            // playback goes on from loopStart + KernelCrossfade. The search found x[end + j] ≈
            // x[start + j], so the matching material for the zone's last frames sits just before
            // `start`: loopStart = start − KernelCrossfade.
            loopStart = loop.start - KernelCrossfade; loopEnd = loop.end; seam = loop.score;
            length = size_t(loop.end);
        }
    }
    // A 30 ms fade at a truncated end (never on a loop: the loop continues).
    std::vector<int16_t> out(length * size_t(channels));
    const size_t fade = loopEnd > 0 ? 0 : std::min(length / 2, size_t(fadeMs / 1000 * rate));
    double outPeak = 0;
    for (size_t i = 0; i < length; i++) {
        const double g = (fade > 0 && i + fade >= length) ? double(length - i - 1) / double(fade) : 1.0;
        for (int c = 0; c < channels; c++) {
            const double v = x[(onset + i) * size_t(channels) + size_t(c)] * g;
            outPeak = std::max(outPeak, std::abs(v));
            out[i * size_t(channels) + size_t(c)] = int16_t(std::clamp(std::lround(v * 32768), -32768L, 32767L));
        }
    }
    writePCM(outPath, out);
    // Loudness of the first second (K-weighted), f0 on the early sustain, DC.
    auto outF = toFloat(out);
    const double lufs = loudness(outF, channels, rate, 0, size_t(opt(o, "window", 1.0) * rate));
    auto outM = mono(outF, channels);
    double dc = 0;
    for (float v : outM) dc += v;
    dc = outM.empty() ? 0 : dc / double(outM.size());
    double f0 = 0;
    if (opt(o, "pitch", 1) > 0 && outM.size() > 8192) {
        std::vector<double> estimates;
        for (double at : {0.08, 0.2, 0.35}) {
            const size_t from = size_t(at * rate);
            if (from + 6200 < outM.size()) { const double f = yin(outM, from, rate); if (f > 0) estimates.push_back(f); }
        }
        if (!estimates.empty()) { std::sort(estimates.begin(), estimates.end()); f0 = estimates[estimates.size() / 2]; }
    }
    double rms = 0;
    for (float v : outM) rms += double(v) * v;
    rms = outM.empty() ? 0 : std::sqrt(rms / double(outM.size()));
    std::printf("{\"onset\":%zu,\"frames\":%zu,\"loopStart\":%ld,\"loopEnd\":%ld,\"seam\":%.4f,\"peakDB\":%.2f,\"sourcePeakDB\":%.2f,"
                "\"rmsDB\":%.2f,\"lufs\":%.2f,\"f0\":%.3f,\"dc\":%.6f,\"sourceFrames\":%zu}\n",
                onset, length, loopStart, loopEnd, seam, db(outPeak), db(peak), db(rms), lufs, f0, dc, frames);
    return 0;
}

int cmdConcat(int argc, char **argv) {
    if (argc < 5) return 2;
    std::ifstream list(argv[2]);
    const std::string outPath = argv[3];
    const int channels = std::atoi(argv[4]);
    const auto o = options(argc, argv, 5);
    const size_t gap = size_t(opt(o, "gap", 2048));
    std::vector<int16_t> stream(gap * size_t(channels), 0);
    std::string line;
    std::printf("{\"starts\":[");
    bool first = true;
    long clipped = 0;
    while (std::getline(list, line)) {
        if (line.empty()) continue;
        std::istringstream fields(line);
        std::string path; double gain = 1;
        fields >> path >> gain;
        const auto zone = readPCM(path);
        const size_t start = stream.size() / size_t(channels);
        for (int16_t v : zone) {
            const long scaled = std::lround(double(v) * gain);
            if (scaled > 32767 || scaled < -32768) clipped++;
            stream.push_back(int16_t(std::clamp(scaled, -32768L, 32767L)));
        }
        stream.insert(stream.end(), gap * size_t(channels), 0);
        std::printf("%s%zu", first ? "" : ",", start);
        first = false;
    }
    writePCM(outPath, stream);
    std::printf("],\"frames\":%zu,\"clipped\":%ld}\n", stream.size() / size_t(channels), clipped);
    return 0;
}

int cmdCompare(int argc, char **argv) {
    if (argc < 7) return 2;
    const auto orig = toFloat(readPCM(argv[2]));
    const auto back = toFloat(readPCM(argv[3]));
    const int channels = std::atoi(argv[4]);
    std::ifstream zones(argv[5]);
    const double rate = std::atof(argv[6]);
    const auto om = mono(orig, channels), bm = mono(back, channels);
    std::printf("{\"zones\":[");
    std::string line;
    bool first = true;
    while (std::getline(zones, line)) {
        if (line.empty()) continue;
        std::istringstream f(line);
        long start, frames, loopStart, loopEnd;
        f >> start >> frames >> loopStart >> loopEnd;
        double signal = 0, noise = 0;
        for (long i = start; i < start + frames && size_t(i) < om.size() && size_t(i) < bm.size(); i++) {
            signal += double(om[size_t(i)]) * om[size_t(i)];
            const double d = double(om[size_t(i)]) - bm[size_t(i)];
            noise += d * d;
        }
        const double error = 10 * std::log10(std::max(noise, 1e-12) / std::max(signal, 1e-12));
        double burst = 0, jump = 0, dip = 0;
        if (loopEnd > loopStart && loopStart > 0) {
            const std::vector<float> zone(bm.begin() + start, bm.begin() + start + frames);
            const auto s = lgmetrics::seam(zone, loopStart, loopEnd);
            burst = s.burstDB; jump = s.jump; dip = s.dipDB;
        }
        std::printf("%s{\"errorDB\":%.1f,\"seamBurstDB\":%.2f,\"seamJump\":%.2f,\"seamDipDB\":%.2f}", first ? "" : ",", error, burst, jump, dip);
        first = false;
    }
    (void)rate;
    std::printf("]}\n");
    return 0;
}

int cmdMeasure(int argc, char **argv) {
    if (argc < 5) return 2;
    const auto x = toFloat(readPCM(argv[2]));
    const int channels = std::atoi(argv[3]);
    const double rate = std::atof(argv[4]);
    const auto o = options(argc, argv, 5);
    const size_t total = x.size() / size_t(channels);
    const size_t from = size_t(opt(o, "from", 0) * rate);
    const size_t count = o.count("seconds") ? size_t(opt(o, "seconds", 1) * rate) : (total > from ? total - from : 0);
    double peak = 0, dc = 0;
    for (float v : x) peak = std::max(peak, double(std::abs(v)));
    const auto m = mono(x, channels);
    for (float v : m) dc += v;
    std::printf("{\"peakDB\":%.2f,\"lufs\":%.2f,\"dc\":%.6f,\"frames\":%zu}\n", db(peak), loudness(x, channels, rate, from, count),
                m.empty() ? 0.0 : dc / double(m.size()), m.size());
    return 0;
}

// zones.txt: start frames hertz (the key's frequency in the recording), one line per take. The stream is read once from
// front to back and only the part under measurement is kept, so a pack's hours of audio can come through a pipe ("-").
int cmdPartials(int argc, char **argv) {
    if (argc < 6) return 2;
    const std::string path = argv[2];
    const size_t channels = size_t(std::atoi(argv[3]));
    const double rate = std::atof(argv[4]);
    struct Take { size_t from, to; double hertz; };
    std::vector<Take> takes;
    std::ifstream list(argv[5]);
    std::string line;
    while (std::getline(list, line)) {
        if (line.empty()) continue;
        std::istringstream f(line);
        double start = 0, frames = 0, hertz = 0;
        f >> start >> frames >> hertz;
        const double skip = std::min(lgmetrics::PartialsFrom * rate, frames / 4);
        takes.push_back({size_t(start + skip), size_t(start + std::min(frames, skip + lgmetrics::PartialsSeconds * rate)), hertz});
    }
    std::vector<size_t> order(takes.size());
    std::iota(order.begin(), order.end(), size_t(0));
    std::sort(order.begin(), order.end(), [&](size_t a, size_t b) { return takes[a].from < takes[b].from; });
    std::ifstream file;
    if (path != "-") file.open(path, std::ios::binary);
    std::istream &in = path == "-" ? std::cin : file;
    if (!in) { std::fprintf(stderr, "cannot read %s\n", path.c_str()); return 2; }
    std::vector<lgmetrics::Partials> found(takes.size());
    std::vector<int16_t> held;   // frames [base, base + held.size() / channels) of the stream
    size_t base = 0;
    for (size_t index : order) {
        const Take &take = takes[index];
        const size_t past = std::min(take.from - std::min(base, take.from), held.size() / channels);
        held.erase(held.begin(), held.begin() + long(past * channels));
        base += past;
        if (base < take.from) { in.ignore(std::streamsize((take.from - base) * channels * 2)); base = take.from; }   // `held` is empty here
        const size_t have = held.size(), need = (take.to - take.from) * channels;
        if (have < need) {
            held.resize(need);
            in.read(reinterpret_cast<char *>(held.data() + have), std::streamsize((need - have) * 2));
            held.resize(have + size_t(in.gcount()) / 2 / channels * channels);
        }
        std::vector<float> x(std::min(need, held.size()));
        for (size_t i = 0; i < x.size(); i++) x[i] = float(held[i]) / 32768.f;
        found[index] = lgmetrics::partials(x, int(channels), rate, take.hertz);
    }
    in.ignore(std::numeric_limits<std::streamsize>::max());   // the program at the other end of the pipe finishes in peace
    std::printf("{\"takes\":[");
    for (size_t i = 0; i < found.size(); i++) {
        std::printf("%s{\"levels\":[", i ? "," : "");
        for (size_t k = 0; k < found[i].level.size(); k++) std::printf("%s%.1f", k ? "," : "", found[i].level[k]);
        std::printf("],\"between\":[");
        for (size_t k = 0; k < found[i].between.size(); k++) std::printf("%s%.1f", k ? "," : "", found[i].between[k]);
        std::printf("],\"strongest\":%.2f,\"db\":%.1f}", found[i].at, found[i].strongestDB);
    }
    std::printf("]}\n");
    return 0;
}

// Renders notes through the kernel with an LGS3 bank made from `stream` + zones, as the app loads a bundled bank:
// every zone at its own tuning and gain (84: LGS2 banks have neither, so previews played untuned takes).
// zones.txt: pitch top variant offset frames loopStart loopEnd tuneCents gainDB   notes.txt: tick duration pitch velocity pad
int cmdRender(int argc, char **argv) {
    if (argc < 7) return 2;
    const auto stream = readPCM(argv[2]);
    const int rate = std::atoi(argv[3]);
    std::ifstream zoneFile(argv[4]), noteFile(argv[5]);
    const std::string outPath = argv[6];
    const auto o = options(argc, argv, 7);
    const double seconds = opt(o, "seconds", 4), outRate = opt(o, "rate", 48000), bpm = opt(o, "bpm", 120);
    const int flags = int(opt(o, "flags", 0));   // LG_V3_*
    const bool kit = (flags & LG_V3_KIT) != 0;
    std::vector<LGSampleZone3> zones;
    std::string line;
    while (std::getline(zoneFile, line)) {
        if (line.empty()) continue;
        std::istringstream f(line);
        LGSampleZone3 z{};
        f >> z.pitch >> z.velocityTop >> z.variant >> z.offset >> z.frames >> z.loopStart >> z.loopEnd >> z.tuneCents >> z.gainDB;
        z.kind = LG_ZONE_NOTE;
        z.residentFrames = z.frames;
        zones.push_back(z);
    }
    std::vector<LGNote> notes;
    while (std::getline(noteFile, line)) {
        if (line.empty()) continue;
        std::istringstream f(line);
        LGNote n{};
        f >> n.tick >> n.duration >> n.pitch >> n.velocity >> n.pad;
        n.track = 0; n.instrument = kit ? 1 : 0;
        notes.push_back(n);
    }
    int16_t *pcm = nullptr;
    auto *bank = lg_sample_alloc_v3(rate, zones.data(), int(zones.size()), int(stream.size()), flags, &pcm);
    if (!bank) { std::printf("{\"error\":\"bank refused\"}\n"); return 3; }
    std::copy(stream.begin(), stream.end(), pcm);
    if (!lg_sample_seal(bank)) { std::printf("{\"error\":\"bank not sealed\"}\n"); return 3; }
    auto *k = lg_create(outRate);
    std::array<LGSampleBank *, 8> instruments{};
    std::array<LGSampleBank *, 16> pads{};
    if (kit) pads.fill(bank); else instruments[0] = bank;
    std::array<LGProjectTrack, 1> tracks = {{{{0, 0, 1}, 2, kit ? 1 : 0, 0, 77}}};
    if (!lg_submit_project_samples(k, notes.data(), int(notes.size()), bpm, 0, 3840 * 64, 0, 1, 1, tracks.data(), 1, 0, 0, 0,
                                   instruments.data(), pads.data())) { std::printf("{\"error\":\"submit refused\"}\n"); return 3; }
    LGTrackFeel feel{};
    feel.releaseSeconds = float(opt(o, "release", 0.3));
    feel.velocityCurve = float(opt(o, "curve", 1.2));
    feel.identity = 77;
    if (opt(o, "feel", 1) > 0) lg_track_feel(k, &feel, 1);
    lg_seek(k, 0);
    std::array<float, 1> a{}, c{};
    lg_render(k, a.data(), c.data(), 1);
    lg_play(k, 1);
    const int frames = int(seconds * outRate);
    std::vector<float> l(static_cast<size_t>(frames)), r(static_cast<size_t>(frames));
    for (int pos = 0; pos < frames; pos += 512) lg_render(k, l.data() + pos, r.data() + pos, std::min(512, frames - pos));
    lg_destroy(k);
    lg_sample_release(bank);
    std::vector<float> stereo(size_t(frames) * 2);
    double peak = 0;
    for (int i = 0; i < frames; i++) {
        stereo[size_t(i) * 2] = l[size_t(i)]; stereo[size_t(i) * 2 + 1] = r[size_t(i)];
        peak = std::max({peak, double(std::abs(l[size_t(i)])), double(std::abs(r[size_t(i)]))});
    }
    std::vector<int16_t> out(stereo.size());
    const double gain = opt(o, "gain", 1);
    for (size_t i = 0; i < stereo.size(); i++) out[i] = int16_t(std::clamp(std::lround(stereo[i] * gain * 32767), -32768L, 32767L));
    writePCM(outPath, out);
    const size_t from = size_t(opt(o, "from", 0) * outRate), count = size_t(opt(o, "window", seconds) * outRate);
    std::printf("{\"peakDB\":%.2f,\"lufs\":%.2f,\"frames\":%d}\n", db(peak), loudness(stereo, 2, outRate, from, count), frames);
    return 0;
}
}  // namespace

int main(int argc, char **argv) {
    if (argc < 2) { std::fprintf(stderr, "usage: lgs_lab prep|concat|compare|render|measure|partials …\n"); return 2; }
    const std::string command = argv[1];
    if (command == "prep") return cmdPrep(argc, argv);
    if (command == "concat") return cmdConcat(argc, argv);
    if (command == "compare") return cmdCompare(argc, argv);
    if (command == "render") return cmdRender(argc, argv);
    if (command == "measure") return cmdMeasure(argc, argv);
    if (command == "partials") return cmdPartials(argc, argv);
    std::fprintf(stderr, "unknown command %s\n", command.c_str());
    return 2;
}
