// 60 · Voice 2.0 (group G, architect A11.2, B1 `speech_bench`): the speech gate's measuring tool. Loads a model,
// transcribes every item of a corpus manifest through our recognizer (GrillaSpeech.h, the same code the app runs)
// and writes one JSON line per item plus a summary line: load time, peak RSS, decode times. The metrics (WER,
// intent accuracy) are computed in Swift by SpeechCorpusTests with the app's own normaliser and parsers.
//
//   speech_bench <model.bin> <corpus dir> <out.jsonl> [threads] [forced|auto] [limit] [grammar dir]
#include "GrillaSpeech.h"

#include <sys/resource.h>

#include <chrono>
#include <ctime>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <sstream>
#include <string>
#include <vector>

namespace {

double now() {
    using namespace std::chrono;
    return duration<double>(steady_clock::now().time_since_epoch()).count();
}

/// Process CPU seconds (all threads): with a busy machine the wall time inflates, CPU time per thread does not.
double cpu() {
    timespec t{};
    clock_gettime(CLOCK_PROCESS_CPUTIME_ID, &t);
    return t.tv_sec + t.tv_nsec * 1e-9;
}

double loadAverage() {
    double load[1] = {0};
    return getloadavg(load, 1) == 1 ? load[0] : -1;
}

bool readWav(const std::string &path, std::vector<float> &out, int &rate) {
    FILE *f = std::fopen(path.c_str(), "rb");
    if (!f) return false;
    std::vector<unsigned char> data;
    unsigned char buffer[65536];
    size_t n;
    while ((n = std::fread(buffer, 1, sizeof buffer, f)) > 0) data.insert(data.end(), buffer, buffer + n);
    std::fclose(f);
    if (data.size() < 44 || std::memcmp(data.data(), "RIFF", 4) != 0 || std::memcmp(data.data() + 8, "WAVE", 4) != 0) return false;
    size_t pos = 12;
    int channels = 1, bits = 16;
    rate = 16000;
    while (pos + 8 <= data.size()) {
        uint32_t size = (uint32_t)data[pos + 4] | ((uint32_t)data[pos + 5] << 8) | ((uint32_t)data[pos + 6] << 16) | ((uint32_t)data[pos + 7] << 24);
        if (std::memcmp(data.data() + pos, "fmt ", 4) == 0 && pos + 24 <= data.size()) {
            channels = data[pos + 10] | (data[pos + 11] << 8);
            rate = (int)((uint32_t)data[pos + 12] | ((uint32_t)data[pos + 13] << 8) | ((uint32_t)data[pos + 14] << 16) | ((uint32_t)data[pos + 15] << 24));
            bits = data[pos + 22] | (data[pos + 23] << 8);
        } else if (std::memcmp(data.data() + pos, "data", 4) == 0) {
            if (bits != 16 || channels < 1) return false;
            size_t frames = std::min<size_t>(size, data.size() - pos - 8) / (2 * (size_t)channels);
            out.resize(frames);
            for (size_t i = 0; i < frames; ++i) {
                const unsigned char *p = data.data() + pos + 8 + i * 2 * (size_t)channels;
                out[i] = (float)(int16_t)(p[0] | (p[1] << 8)) / 32768.0f;
            }
            return true;
        }
        pos += 8 + size + (size & 1);
    }
    return false;
}

std::string escape(const std::string &s) {
    std::string out;
    for (unsigned char c : s) {
        if (c == '"' || c == '\\') { out += '\\'; out += (char)c; }
        else if (c == '\n') out += "\\n";
        else if (c == '\t') out += "\\t";
        else if (c < 0x20) { char b[8]; std::snprintf(b, sizeof b, "\\u%04x", c); out += b; }
        else out += (char)c;
    }
    return out;
}

std::vector<std::string> split(const std::string &line, char sep) {
    std::vector<std::string> parts;
    std::string part;
    std::istringstream stream(line);
    while (std::getline(stream, part, sep)) parts.push_back(part);
    return parts;
}

} // namespace

int main(int argc, char **argv) {
    if (argc < 4) {
        std::fprintf(stderr, "usage: speech_bench <model> <corpus dir> <out.jsonl> [threads] [forced|auto] [limit] [grammar dir]\n");
        return 2;
    }
    std::string model = argv[1], corpus = argv[2], output = argv[3];
    int threads = argc > 4 ? std::atoi(argv[4]) : 4;
    bool autoLanguage = argc > 5 && std::strcmp(argv[5], "auto") == 0;
    int limit = argc > 6 ? std::atoi(argv[6]) : 0;
    // With the candidates dir (scripts/speech), command items take the hands-free path: lg_speech_command decodes
    // freely and ranks the whitelist (candidates-<lang>.txt, the app's HandsFreeGrammar.whitelist, plus "Темп N" /
    // "Tempo N" for N in 40…240) on the same encoder pass; the choice is made in Swift (HandsFreeGrammar.choose).
    std::vector<std::string> candidates[2];
    if (argc > 7) {
        for (int i = 0; i < 2; ++i) {
            std::ifstream g(std::string(argv[7]) + (i == 0 ? "/candidates-ru.txt" : "/candidates-en.txt"));
            std::string phrase;
            while (std::getline(g, phrase)) if (!phrase.empty()) candidates[i].push_back(phrase);
        }
    }
    std::vector<const char *> pointers[2];
    for (int i = 0; i < 2; ++i) for (const auto &p : candidates[i]) pointers[i].push_back(p.c_str());
    // GRILLA_SPEECH_ONLY=<lang>-<kind> runs a subset ("ru-dictation"); GRILLA_SPEECH_CONDITIONS=clean,music+5 skips
    // the other conditions (the gate holds clean and music 5 dB under the speech).
    const char *only = std::getenv("GRILLA_SPEECH_ONLY");
    const char *conditions = std::getenv("GRILLA_SPEECH_CONDITIONS");

    double start = now();
    LGSpeechConfig config{threads, 0};
    LGSpeech *speech = lg_speech_load(model.c_str(), &config);
    double loadSeconds = now() - start;
    if (!speech) { std::fprintf(stderr, "cannot load %s\n", model.c_str()); return 1; }
    auto commandRequest = [&](int language, const char *prompt) {
        LGSpeechCommandRequest r{};
        r.language = language;
        r.prompt = prompt;
        r.russian = {pointers[0].data(), (int32_t)pointers[0].size(), "Темп "};
        r.english = {pointers[1].data(), (int32_t)pointers[1].size(), "Tempo "};
        r.numberMin = 40;
        r.numberMax = 240;
        r.acceptConfidence = 0.6f; // HandsFreePolicy.confidence, as the app sends it
        r.pruneMargin = std::getenv("GRILLA_SPEECH_PRUNE") ? (float)std::atof(std::getenv("GRILLA_SPEECH_PRUNE")) : 4.0f; // spellingWeight + 1
        return r;
    };

    std::ifstream manifest(corpus + "/manifest.tsv");
    std::ofstream out(output);
    std::string line;
    int count = 0;
    double decodeTotal = 0, audioTotal = 0;
    std::vector<char> text(4096);
    while (std::getline(manifest, line)) {
        auto f = split(line, '\t');
        if (f.size() < 7) continue;
        if (limit > 0 && count >= limit) break;
        if (only && (f[1] + "-" + f[2]) != only) continue;
        if (conditions && ("," + std::string(conditions) + ",").find("," + f[3] + ",") == std::string::npos) continue;
        std::vector<float> pcm;
        int rate = 16000;
        if (!readWav(corpus + "/wav/" + f[4], pcm, rate) || rate != 16000) { std::fprintf(stderr, "bad wav %s\n", f[4].c_str()); continue; }
        const int language = autoLanguage ? LG_SPEECH_AUTO : (f[1] == "ru" ? LG_SPEECH_RU : LG_SPEECH_EN);
        LGSpeechResult result{};
        std::string freeText, ranked;
        double cpuStart = cpu();
        if (f[2] == "command" && !candidates[0].empty() && !candidates[1].empty()) {
            LGSpeechCommandRequest request = commandRequest(language, f[5].c_str());
            if (count == 0) lg_speech_command_prepare(speech, &request); // the app does this when hands-free starts
            cpuStart = cpu();
            std::vector<float> scores(std::max(candidates[0].size(), candidates[1].size()));
            int32_t numbers[4];
            float numberScores[4];
            int length = lg_speech_command(speech, pcm.data(), (int)pcm.size(), &request, text.data(), (int)text.size(), &result,
                                           scores.data(), numbers, numberScores, 4);
            freeText = length >= 0 ? std::string(text.data()) : std::string();
            const std::vector<std::string> &list = candidates[result.language == LG_SPEECH_RU ? 0 : 1];
            for (size_t i = 0; i < list.size(); ++i) {
                if (scores[i] <= -1e8f) continue;
                ranked += std::string(ranked.empty() ? "" : ",") + "{\"phrase\":\"" + escape(list[i]) + "\",\"score\":" + std::to_string(scores[i]) + "}";
            }
            for (int i = 0; i < 4; ++i) {
                if (numbers[i] == 0) continue;
                std::string phrase = std::string(result.language == LG_SPEECH_RU ? "Темп " : "Tempo ") + std::to_string(numbers[i]);
                ranked += std::string(ranked.empty() ? "" : ",") + "{\"phrase\":\"" + escape(phrase) + "\",\"score\":" + std::to_string(numberScores[i]) + "}";
            }
        } else {
            LGSpeechRequest request{};
            request.language = language;
            request.prompt = f[5].c_str();
            // As the app: dictation with at least a 768-frame window, commands trimmed to the audio.
            // GRILLA_SPEECH_AUDIO_CTX overrides it (-1 full 30 s window, N frames, 0 trimmed).
            request.audioCtx = std::getenv("GRILLA_SPEECH_AUDIO_CTX") ? std::atoi(std::getenv("GRILLA_SPEECH_AUDIO_CTX")) : (f[2] == "dictation" ? 768 : 0);
            int length = lg_speech_transcribe(speech, pcm.data(), (int)pcm.size(), &request, text.data(), (int)text.size(), &result);
            freeText = length >= 0 ? std::string(text.data()) : std::string();
        }
        double cpuSeconds = cpu() - cpuStart;
        double seconds = pcm.size() / 16000.0;
        decodeTotal += result.seconds;
        audioTotal += seconds;
        out << "{\"id\":\"" << escape(f[0]) << "\",\"lang\":\"" << f[1] << "\",\"kind\":\"" << f[2] << "\",\"condition\":\"" << f[3]
            << "\",\"reference\":\"" << escape(f[6]) << "\",\"text\":\"" << escape(freeText) << "\"";
        if (f[2] == "command") out << ",\"ranked\":[" << ranked << "]";
        out << ",\"confidence\":" << result.confidence << ",\"noSpeech\":" << result.noSpeech << ",\"decodeSeconds\":" << result.seconds
            << ",\"cpuSeconds\":" << cpuSeconds << ",\"load\":" << loadAverage()
            << ",\"audioSeconds\":" << seconds << ",\"language\":" << result.language << ",\"dropped\":" << result.dropped << "}\n" << std::flush;
        ++count;
    }
    struct rusage usage{};
    getrusage(RUSAGE_SELF, &usage);
    double peakMB = usage.ru_maxrss / 1024.0; // KB on Linux
    out << "{\"summary\":true,\"model\":\"" << escape(model) << "\",\"threads\":" << threads << ",\"items\":" << count
        << ",\"loadSeconds\":" << loadSeconds << ",\"peakRSSMB\":" << peakMB << ",\"decodeSeconds\":" << decodeTotal
        << ",\"audioSeconds\":" << audioTotal << ",\"language\":\"" << (autoLanguage ? "auto" : "forced") << "\"}\n";
    lg_speech_free(speech);
    std::printf("%d items, load %.3f s, peak RSS %.1f MB, RTF %.3f\n", count, loadSeconds, peakMB, audioTotal > 0 ? decodeTotal / audioTotal : 0.0);
    return 0;
}
