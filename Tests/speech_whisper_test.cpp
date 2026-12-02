// 60 · Voice 2.0 (group G, architect B1 `speech_whisper_test`): the recognizer on the cached base q8_0 model.
// Determinism (same audio, same text), the fixtures' commands come out, grammar mode returns only grammar strings,
// `lg_speech_score` ranks the right phrase, silence and music give no text, the hallucination drop list.
//
//   speech_whisper_test <ggml-base-q8_0.bin> <fixtures dir with fixtures.tsv>
#include "GrillaSpeech.h"

#include <algorithm>
#include <cctype>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <sstream>
#include <string>
#include <vector>

namespace {

// The hands-free whitelist as the app ranks it (scripts/speech/candidates-<lang>.txt).
const std::vector<std::string> kRussian = {"Стоп", "Играй", "Ещё раз", "Сначала", "Запиши", "Отмени", "Верни", "Хватит слушать",
    "Громче барабаны", "Громче бас", "Громче аккорды", "Громче мелодия", "Громче голос",
    "Тише барабаны", "Тише бас", "Тише аккорды", "Тише мелодия", "Тише голос"};
const std::vector<std::string> kEnglish = {"Stop", "Play", "Again", "From the top", "Record", "Undo", "Redo", "Stop listening",
    "Louder drums", "Louder bass", "Louder chords", "Louder melody", "Louder vocals",
    "Softer drums", "Softer bass", "Softer chords", "Softer melody", "Softer vocals"};

constexpr double kPi = 3.14159265358979323846;
int failures = 0;

void check(bool ok, const std::string &what) {
    std::printf("%s %s\n", ok ? "ok  " : "FAIL", what.c_str());
    if (!ok) ++failures;
}

bool readWav16(const std::string &path, std::vector<float> &out) {
    std::ifstream file(path, std::ios::binary);
    std::vector<char> data((std::istreambuf_iterator<char>(file)), std::istreambuf_iterator<char>());
    if (data.size() < 44 || std::memcmp(data.data(), "RIFF", 4) != 0) return false;
    size_t pos = 12;
    while (pos + 8 <= data.size()) {
        uint32_t size;
        std::memcpy(&size, data.data() + pos + 4, 4);
        if (std::memcmp(data.data() + pos, "data", 4) == 0) {
            size_t frames = std::min<size_t>(size, data.size() - pos - 8) / 2;
            out.resize(frames);
            for (size_t i = 0; i < frames; ++i) {
                int16_t v;
                std::memcpy(&v, data.data() + pos + 8 + 2 * i, 2);
                out[i] = v / 32768.0f;
            }
            return true;
        }
        pos += 8 + size + (size & 1);
    }
    return false;
}

/// Lower case (ASCII and Cyrillic А–Я, Ё → е), letters, digits and single spaces.
std::string normalize(const std::string &text) {
    std::string out;
    bool space = true;
    for (size_t i = 0; i < text.size(); ++i) {
        unsigned char c = (unsigned char)text[i];
        if (c < 0x80) {
            if (std::isalnum(c)) { out += (char)std::tolower(c); space = false; }
            else if (!space) { out += ' '; space = true; }
            continue;
        }
        if ((c == 0xD0 || c == 0xD1) && i + 1 < text.size()) {
            unsigned char d = (unsigned char)text[i + 1];
            ++i;
            if (c == 0xD0 && d >= 0x90 && d <= 0x9F) { out += (char)0xD0; out += (char)(d + 0x20); }
            else if (c == 0xD0 && d >= 0xA0 && d <= 0xAF) { out += (char)0xD1; out += (char)(d - 0x20); }
            else if ((c == 0xD0 && d == 0x81) || (c == 0xD1 && d == 0x91)) { out += (char)0xD0; out += (char)0xB5; }
            else { out += (char)c; out += (char)d; }
            space = false;
            continue;
        }
        if (!space) { out += ' '; space = true; }
    }
    while (!out.empty() && out.back() == ' ') out.pop_back();
    return out;
}

std::string transcribe(LGSpeech *s, const std::vector<float> &pcm, int language, const char *prompt, const char *grammar, LGSpeechResult *result) {
    LGSpeechRequest request{};
    request.language = language;
    request.prompt = prompt;
    request.grammar = grammar;
    std::vector<char> text(2048);
    int n = lg_speech_transcribe(s, pcm.data(), (int)pcm.size(), &request, text.data(), (int)text.size(), result);
    return n >= 0 ? std::string(text.data()) : std::string("<error>");
}

} // namespace

int main(int argc, char **argv) {
    if (argc < 3) { std::fprintf(stderr, "usage: speech_whisper_test <model> <fixtures dir>\n"); return 2; }
    // Threads: 4 like the CI runner, fewer on a busy machine (GRILLA_SPEECH_THREADS).
    const char *threadsEnv = std::getenv("GRILLA_SPEECH_THREADS");
    LGSpeechConfig config{threadsEnv ? std::atoi(threadsEnv) : 4, 0};
    LGSpeech *speech = lg_speech_load(argv[1], &config);
    check(speech != nullptr, "the base model loads");
    if (!speech) return 1;
    check(lg_speech_multilingual(speech) == 1, "the model is multilingual (Russian needs it)");
    const char *ruPrompt = "Стоп. Играй. Ещё раз. Запиши. Темп 90. Громче барабаны. Тише бас. Отмени. Верни. Хватит слушать.";
    const char *enPrompt = "Stop. Play. Again. Record. Tempo 90. Louder drums. Softer bass. Undo. Redo. Stop listening.";

    std::string dir = argv[2];
    std::ifstream list(dir + "/fixtures.tsv");
    std::string line;
    int fixtures = 0;
    while (std::getline(list, line)) {
        if (line.empty() || line[0] == '#') continue;
        std::istringstream fields(line);
        std::string file, lang, expected;
        std::getline(fields, file, '\t');
        std::getline(fields, lang, '\t');
        std::getline(fields, expected, '\t');
        std::vector<float> pcm;
        if (!readWav16(dir + "/" + file, pcm)) { check(false, "reads " + file); continue; }
        int language = lang == "ru" ? LG_SPEECH_RU : LG_SPEECH_EN;
        LGSpeechResult first{}, second{};
        std::string a = transcribe(speech, pcm, language, lang == "ru" ? ruPrompt : enPrompt, nullptr, &first);
        std::string b = transcribe(speech, pcm, language, lang == "ru" ? ruPrompt : enPrompt, nullptr, &second);
        std::printf("     %s → \"%s\" (confidence %.2f, %.0f ms)\n", file.c_str(), a.c_str(), first.confidence, first.seconds * 1000);
        check(a == b, "deterministic: " + file);
        // The hands-free path: the free text when it has the command, else the whitelist ranked against the audio
        // (scripts/speech/candidates-<lang>.txt plus the heard tempo).
        std::string heard = a;
        if (normalize(a).find(normalize(expected)) == std::string::npos) {
            std::vector<std::string> candidates = lang == "ru" ? kRussian : kEnglish;
            if (normalize(a).find("90") != std::string::npos) candidates.push_back(lang == "ru" ? "Темп 90" : "Tempo 90");
            std::vector<const char *> pointers;
            for (const auto &c : candidates) pointers.push_back(c.c_str());
            std::vector<float> scores(candidates.size());
            int best = lg_speech_score(speech, pcm.data(), (int)pcm.size(), pointers.data(), (int)pointers.size(), language, scores.data());
            if (best >= 0 && scores[(size_t)best] >= 0.6f) heard = candidates[(size_t)best];
            std::printf("     ranked → \"%s\" (%.2f)\n", heard.c_str(), best >= 0 ? scores[(size_t)best] : 0.0f);
        }
        check(normalize(heard).find(normalize(expected)) != std::string::npos, "\"" + expected + "\" heard in " + file);
        // Auto means Russian or English, never another language.
        LGSpeechResult automatic{};
        transcribe(speech, pcm, LG_SPEECH_AUTO, nullptr, nullptr, &automatic);
        check(automatic.language == LG_SPEECH_RU || automatic.language == LG_SPEECH_EN, "auto language is Russian or English in " + file);
        ++fixtures;
        if (fixtures == 1 && lang == "ru") {
            // Phrase scoring: the right fixed phrase wins, written as Whisper writes it.
            const char *phrases[] = {"Играй", "Стоп", "Запиши", "Отмени", "Хватит слушать"};
            float scores[5] = {};
            int best = lg_speech_score(speech, pcm.data(), (int)pcm.size(), phrases, 5, LG_SPEECH_RU, scores);
            float sum = 0; for (float v : scores) sum += v;
            check(best >= 0 && normalize(phrases[best]) == normalize(expected) && std::fabs(sum - 1.0f) < 1e-3f, "lg_speech_score ranks \"" + expected + "\" first");
            // Grammar mode: only grammar strings or nothing.
            const char *grammar = "root ::= \" стоп\" | \" играй\" | \" запиши\"";
            LGSpeechResult g{};
            std::string constrained = normalize(transcribe(speech, pcm, LG_SPEECH_RU, nullptr, grammar, &g));
            check(constrained.empty() || constrained == "стоп" || constrained == "играй" || constrained == "запиши", "grammar mode returns a grammar string: \"" + constrained + "\"");
        }
    }
    check(fixtures >= 4, "at least four fixtures ran");

    // Silence and music give no text (no command in music).
    std::vector<float> silence(16000 * 3, 0.0f);
    for (size_t i = 0; i < silence.size(); ++i) silence[i] = 0.0003f * (float)std::sin(i * 0.37);
    LGSpeechResult r{};
    std::string quiet = transcribe(speech, silence, LG_SPEECH_RU, ruPrompt, nullptr, &r);
    check(quiet.empty(), "silence gives no text (got \"" + quiet + "\")");
    int commandsInMusic = 0;
    for (int clip = 0; clip < 6; ++clip) {
        std::vector<float> music(16000 * 5);
        const double chords[4][3] = {{261.6, 329.6, 392.0}, {220.0, 261.6, 329.6}, {174.6, 220.0, 261.6}, {196.0, 246.9, 293.7}};
        uint32_t seed = 777u + (uint32_t)clip;
        for (size_t i = 0; i < music.size(); ++i) {
            double t = i / 16000.0;
            int bar = (int)(t / 1.6 + clip) % 4;
            double s = 0;
            for (double f : chords[bar]) for (int h = 1; h < 5; ++h) s += 0.03 / h * std::sin(2 * kPi * f * h * t);
            s += 0.1 * std::sin(2 * kPi * chords[bar][0] / 2 * t);
            double beat = std::fmod(t, 0.4);
            seed = seed * 1664525u + 1013904223u;
            if (beat < 0.1) s += 0.3 * std::sin(2 * kPi * (50 + 70 * std::exp(-beat * 30)) * beat) * std::exp(-beat * 15);
            s += 0.03 * ((double)seed / 4294967296.0 - 0.5) * std::exp(-std::fmod(t, 0.2) * 30);
            music[i] = (float)s;
        }
        LGSpeechResult m{};
        std::string heard = transcribe(speech, music, clip % 2 ? LG_SPEECH_EN : LG_SPEECH_RU, clip % 2 ? enPrompt : ruPrompt, nullptr, &m);
        std::printf("     music %d → \"%s\"\n", clip, heard.c_str());
        std::string n = normalize(heard);
        for (const char *word : {"стоп", "играй", "запиши", "отмени", "stop", "play", "record", "undo", "темп", "tempo"})
            if (!n.empty() && n.find(word) != std::string::npos) { ++commandsInMusic; break; }
    }
    check(commandsInMusic == 0, "no command words in music");
    check(lg_speech_is_hallucination("Продолжение следует...") == 1 && lg_speech_is_hallucination("темп 90") == 0, "hallucination drop list");
    lg_speech_free(speech);
    if (failures) { std::printf("speech_whisper_test: %d failures\n", failures); return 1; }
    std::printf("speech_whisper_test passed\n");
    return 0;
}
