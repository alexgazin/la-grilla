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

// The hands-free whitelist as the app ranks it (HandsFreeGrammar.whitelist = scripts/speech/candidates-<lang>.txt).
const std::vector<std::string> kRussian = {"Стоп", "Стой", "Пауза", "Играй", "Ещё раз", "Сначала", "Заново", "Запиши", "Отмени", "Верни",
    "Хватит слушать", "Громче барабаны", "Громче бас", "Громче аккорды", "Громче мелодия", "Громче голос",
    "Тише барабаны", "Тише бас", "Тише аккорды", "Тише мелодия", "Тише голос"};
const std::vector<std::string> kEnglish = {"Stop", "Pause", "Play", "Again", "From the top", "One more time", "Record", "Start recording",
    "Undo", "Redo", "Stop listening", "Louder drums", "Louder bass", "Louder chords", "Louder melody", "Louder vocals",
    "Softer drums", "Softer bass", "Softer chords", "Softer melody", "Softer vocals"};

/// What lg_speech_command ranks best by the audio alone (the fixed phrases and the number slots).
struct Command {
    std::string text, best;
    std::vector<float> scores;
    int length = -1;
    LGSpeechResult result{};
};

Command command(LGSpeech *s, const std::vector<float> &pcm, int language, const char *prompt, float accept = 0.0f, float prune = 0.0f) {
    static std::vector<const char *> ru, en;
    if (ru.empty()) { for (const auto &p : kRussian) ru.push_back(p.c_str()); for (const auto &p : kEnglish) en.push_back(p.c_str()); }
    LGSpeechCommandRequest request{};
    request.language = language;
    request.prompt = prompt;
    request.russian = {ru.data(), (int32_t)ru.size(), "Темп "};
    request.english = {en.data(), (int32_t)en.size(), "Tempo "};
    request.numberMin = 40;
    request.numberMax = 240;
    request.acceptConfidence = accept;
    request.pruneMargin = prune;
    Command c;
    c.scores.assign(std::max(kRussian.size(), kEnglish.size()), 0.0f);
    int32_t numbers[4];
    float numberScores[4];
    std::vector<char> text(2048);
    c.length = lg_speech_command(s, pcm.data(), (int)pcm.size(), &request, text.data(), (int)text.size(), &c.result, c.scores.data(),
                                 numbers, numberScores, 4);
    c.text = c.length >= 0 ? std::string(text.data()) : "<error>";
    const auto &list = c.result.language == LG_SPEECH_RU ? kRussian : kEnglish;
    float best = -1e9f;
    for (size_t i = 0; i < list.size(); ++i) if (c.scores[i] > best) { best = c.scores[i]; c.best = list[i]; }
    if (numbers[0] != 0 && numberScores[0] > best) c.best = std::string(c.result.language == LG_SPEECH_RU ? "Темп " : "Tempo ") + std::to_string(numbers[0]);
    for (int i = 0; i < 4; ++i) c.scores.push_back(numberScores[i]);
    return c;
}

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
    {
        std::vector<const char *> ru, en;
        for (const auto &p : kRussian) ru.push_back(p.c_str());
        for (const auto &p : kEnglish) en.push_back(p.c_str());
        LGSpeechCommandRequest request{LG_SPEECH_AUTO, ruPrompt, {en.data(), (int32_t)en.size(), "Tempo "}, {ru.data(), (int32_t)ru.size(), "Темп "}, 40, 240, 0.6f, 4.0f};
        check(lg_speech_command_prepare(speech, &request) == 0, "the near-silence term is measured for both languages");
        check(lg_speech_command_prepare(nullptr, &request) == -1 && lg_speech_command(speech, nullptr, 0, &request, nullptr, 0, nullptr, nullptr, nullptr, nullptr, 0) == -1,
              "lg_speech_command refuses missing arguments");
    }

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
        // The hands-free path (lg_speech_command): the free text as above, and the whole whitelist plus every tempo
        // ranked on the same encoder pass; the right phrase leads by the audio alone.
        Command first1 = command(speech, pcm, language, lang == "ru" ? ruPrompt : enPrompt);
        Command again = command(speech, pcm, language, lang == "ru" ? ruPrompt : enPrompt);
        std::printf("     command → \"%s\", best by audio \"%s\" (%.0f ms)\n", first1.text.c_str(), first1.best.c_str(), first1.result.seconds * 1000);
        check(first1.length >= 0 && first1.text == a, "lg_speech_command decodes as lg_speech_transcribe: " + file);
        check(first1.scores == again.scores && first1.best == again.best, "lg_speech_command is deterministic: " + file);
        check(normalize(first1.best) == normalize(expected), "\"" + expected + "\" ranked first in " + file);
        // Stopping hopeless branches (pruneMargin 4, as the app) keeps the best phrase and its score; a stopped
        // phrase reports a bound at least its true score.
        Command pruned = command(speech, pcm, language, lang == "ru" ? ruPrompt : enPrompt, 0.0f, 4.0f);
        bool bounded = pruned.best == first1.best;
        for (size_t i = 0; i < first1.scores.size() && i < kRussian.size(); ++i)
            bounded = bounded && pruned.scores[i] >= first1.scores[i] - 1e-3f;
        check(bounded, "pruning keeps the best phrase and bounds the rest: " + file);
        // As the app asks (acceptConfidence 0.6): a clear whitelisted free text is taken as it is, unranked.
        Command accepted = command(speech, pcm, language, lang == "ru" ? ruPrompt : enPrompt, 0.6f);
        bool unranked = true;
        for (float score : accepted.scores) unranked = unranked && score <= -1e8f;
        bool clear = first1.result.confidence >= 0.6f && normalize(first1.text) == normalize(expected);
        check(accepted.text == first1.text && (!clear || unranked), "a clear whitelisted phrase is not ranked: " + file);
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
    Command still = command(speech, silence, LG_SPEECH_RU, ruPrompt);
    bool nothingRanked = still.length == 0;
    for (float score : still.scores) nothingRanked = nothingRanked && score <= -1e8f;
    check(nothingRanked, "silence ranks nothing in hands-free (got \"" + still.text + "\")");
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
        // Hands-free ranks only when the free text has words: music with no text ranks nothing.
        Command inMusic = command(speech, music, clip % 2 ? LG_SPEECH_EN : LG_SPEECH_RU, clip % 2 ? enPrompt : ruPrompt);
        if (inMusic.length == 0) for (float score : inMusic.scores) if (score > -1e8f) { check(false, "music with no text ranks nothing"); break; }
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
