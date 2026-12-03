// 61 · Full-model stems parity (group S, architect A1.6 day 7, B2 `stems_parity_test` and `stems_sdr_test`; run by
// scripts/stems/parity.sh and .github/workflows/stems-parity.yml, not by test_audio.sh: minutes of compute).
// For every synthetic clip (StemsLab mix: known stems) that scripts/stems/parity.py separated with PyTorch:
//   - the C++ job's stems against PyTorch's: SNR ≥ 50 dB per stem and clip;
//   - per-stem SDR against the true stems, 10·log10(Σs² / Σ(s − ŝ)²): C++ within 0.1 dB of PyTorch;
//   - the sum of the stems against the mix (the residual): C++ within 0.1 dB of PyTorch (reported).
// Writes report.json beside the clips. GRILLA_STEMS_PARITY: the clips (default ~/.cache/la-grilla/stems/parity);
// GRILLA_STEMS_THREADS: worker threads (2). Skips without the model or clips unless GRILLA_STEMS_REQUIRE=1.
#include "stems_test_support.hpp"
#include <algorithm>
#include <chrono>
#include <dirent.h>
#include <map>
#include <string>

using namespace stemstest;

namespace {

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

std::string readText(const std::string &path) {
    FILE *file = std::fopen(path.c_str(), "rb");
    if (!file) return "";
    std::string text;
    char buffer[4096];
    size_t got;
    while ((got = std::fread(buffer, 1, sizeof buffer, file)) > 0) text.append(buffer, got);
    std::fclose(file);
    return text;
}

double sdr(const float *truth, const float *estimate, size_t n) {
    double signal = 0, error = 0;
    for (size_t i = 0; i < n; i++) {
        const double e = double(truth[i]) - double(estimate[i]);
        signal += double(truth[i]) * truth[i];
        error += e * e;
    }
    return 10 * std::log10((signal + 1e-20) / (error + 1e-20));
}

}  // namespace

int main() {
    const std::string model = fullModelPath();
    std::string dir;
    if (const char *path = std::getenv("GRILLA_STEMS_PARITY")) dir = path;
    else if (const char *home = std::getenv("HOME")) dir = std::string(home) + "/.cache/la-grilla/stems/parity";
    std::vector<std::string> clips;
    if (DIR *handle = opendir(dir.c_str())) {
        while (dirent *entry = readdir(handle)) {
            const std::string clip = dir + "/" + entry->d_name;
            if (entry->d_name[0] != '.' && exists(clip + "/ref.f32") && exists(clip + "/truth.f32")) clips.push_back(clip);
        }
        closedir(handle);
    }
    std::sort(clips.begin(), clips.end());
    if (model.empty() || clips.empty()) {
        std::printf("stems_parity: skipped (model %s, %zu clips in %s)\n", model.empty() ? "missing" : "found", clips.size(), dir.c_str());
        if (fullModelRequired()) { std::printf("stems_parity_test: FAIL (GRILLA_STEMS_REQUIRE=1)\n"); return 1; }
        return 0;
    }
    const char *threadText = std::getenv("GRILLA_STEMS_THREADS");
    const int threads = threadText ? std::atoi(threadText) : 2;
    LGStemsModel *stems = lg_stems_open(model.c_str(), 1);
    CHECK(stems != nullptr, "open %s", model.c_str());
    if (!stems) return 1;
    const char *names[4] = {"drums", "bass", "other", "vocals"};
    std::string report = "{\n \"threads\": " + std::to_string(threads) + ",\n \"clips\": [\n";
    double worstSNR = 1e9, worstDelta = 0, worstResidual = 0, seconds = 0, audio = 0;
    double sdrRef[4] = {0, 0, 0, 0}, sdrCpp[4] = {0, 0, 0, 0};
    for (size_t c = 0; c < clips.size(); c++) {
        std::vector<float> mix, truth, reference;
        CHECK(readFloats(clips[c] + "/mix.f32", mix) && readFloats(clips[c] + "/truth.f32", truth) && readFloats(clips[c] + "/ref.f32", reference),
              "%s: unreadable", clips[c].c_str());
        const int64_t frames = int64_t(mix.size() / 2);
        if (truth.size() != size_t(8 * frames) || reference.size() != size_t(8 * frames)) { CHECK(false, "%s: sizes", clips[c].c_str()); continue; }
        std::map<std::string, lgstems::JSONValue> stamp;
        CHECK(lgstems::parseFlatJSON(readText(clips[c] + "/ref.json"), stamp) && stamp.count("mean") && stamp.count("std"), "%s: ref.json",
              clips[c].c_str());
        const float mean = float(stamp["mean"].number), std = float(stamp["std"].number);
        LGStemsOptions options{threads, 256, 0.25f, 0};
        const auto started = std::chrono::steady_clock::now();
        const std::vector<float> ours = separate(stems, mix, frames, mean, std, options);
        seconds += std::chrono::duration<double>(std::chrono::steady_clock::now() - started).count();
        audio += double(frames) / 44100;
        if (ours.empty()) continue;
        report += std::string(c ? ",\n" : "") + "  {\"clip\": \"" + clips[c].substr(dir.size() + 1) + "\", \"stems\": {";
        const size_t n = size_t(2 * frames);
        for (int s = 0; s < 4; s++) {
            const float *t = truth.data() + size_t(s) * n, *r = reference.data() + size_t(s) * n, *o = ours.data() + size_t(s) * n;
            const Difference d = compare(o, r, n);
            const double a = sdr(t, r, n), b = sdr(t, o, n);
            CHECK(d.snr >= 50, "%s %s: C++ vs PyTorch SNR %.1f dB", clips[c].c_str(), names[s], d.snr);
            CHECK(std::fabs(a - b) <= 0.1, "%s %s: SDR %.3f dB (C++) vs %.3f dB (PyTorch)", clips[c].c_str(), names[s], b, a);
            worstSNR = std::fmin(worstSNR, d.snr);
            worstDelta = std::fmax(worstDelta, std::fabs(a - b));
            sdrRef[s] += a / double(clips.size());
            sdrCpp[s] += b / double(clips.size());
            char line[200];
            std::snprintf(line, sizeof line, "%s\"%s\": {\"snr\": %.2f, \"sdr_pytorch\": %.4f, \"sdr_cpp\": %.4f}", s ? ", " : "", names[s], d.snr, a, b);
            report += line;
        }
        // Σ stems against the mix.
        std::vector<float> sumRef(n, 0.f), sumCpp(n, 0.f);
        for (int s = 0; s < 4; s++)
            for (size_t i = 0; i < n; i++) { sumRef[i] += reference[size_t(s) * n + i]; sumCpp[i] += ours[size_t(s) * n + i]; }
        const double residualRef = -sdr(mix.data(), sumRef.data(), n), residualCpp = -sdr(mix.data(), sumCpp.data(), n);
        CHECK(std::fabs(residualRef - residualCpp) <= 0.1, "%s: residual %.2f dB (C++) vs %.2f dB", clips[c].c_str(), residualCpp, residualRef);
        worstResidual = std::fmax(worstResidual, residualCpp);
        char tail[160];
        std::snprintf(tail, sizeof tail, "}, \"residual_db_pytorch\": %.2f, \"residual_db_cpp\": %.2f}", residualRef, residualCpp);
        report += tail;
        std::printf("stems_parity: %s: worst SNR so far %.1f dB, worst ΔSDR %.4f dB, residual %.1f dB\n", clips[c].c_str(), worstSNR, worstDelta, residualCpp);
    }
    char summary[600];
    std::snprintf(summary, sizeof summary,
                  "\n ],\n \"worst_snr_db\": %.2f,\n \"worst_sdr_delta_db\": %.4f,\n \"worst_residual_db\": %.2f,\n"
                  " \"mean_sdr_pytorch\": [%.3f, %.3f, %.3f, %.3f],\n \"mean_sdr_cpp\": [%.3f, %.3f, %.3f, %.3f],\n"
                  " \"seconds\": %.1f,\n \"audio_seconds\": %.1f\n}\n",
                  worstSNR, worstDelta, worstResidual, sdrRef[0], sdrRef[1], sdrRef[2], sdrRef[3], sdrCpp[0], sdrCpp[1], sdrCpp[2], sdrCpp[3], seconds, audio);
    report += summary;
    if (FILE *file = std::fopen((dir + "/report.json").c_str(), "wb")) {
        std::fwrite(report.data(), 1, report.size(), file);
        std::fclose(file);
    }
    std::printf("stems_parity: %zu clips, worst SNR %.1f dB, worst ΔSDR %.4f dB; mean SDR drums %.2f bass %.2f other %.2f vocals %.2f dB (PyTorch "
                "%.2f %.2f %.2f %.2f); %.1f s for %.0f s of audio at %d threads\n",
                clips.size(), worstSNR, worstDelta, sdrCpp[0], sdrCpp[1], sdrCpp[2], sdrCpp[3], sdrRef[0], sdrRef[1], sdrRef[2], sdrRef[3], seconds, audio,
                threads);
    lg_stems_close(stems);
    if (failures) { std::printf("stems_parity_test: %d failure(s)\n", failures); return 1; }
    std::printf("stems_parity_test: OK\n");
    return 0;
}
