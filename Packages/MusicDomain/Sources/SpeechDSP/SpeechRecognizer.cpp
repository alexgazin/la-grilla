// 60 · Voice 2.0 (group G, architect A11.2): the recognizer over whisper.cpp. CPU only (no CoreML, no Metal).
// Worker threads only. It returns text; nothing here composes anything.
#include "GrillaSpeech.h"

#include "whisper.h"
#include "ggml.h"
#include "ThirdParty/whisper.cpp/examples/grammar-parser.h"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstring>
#include <mutex>
#include <string>
#include <vector>

namespace {

void quietLog(enum ggml_log_level, const char *, void *) {}

std::once_flag logOnce;

void silenceLogs() {
    std::call_once(logOnce, [] {
        whisper_log_set(quietLog, nullptr);
        ggml_log_set(quietLog, nullptr);
    });
}

const char *languageCode(int language) {
    switch (language) {
    case LG_SPEECH_EN: return "en";
    case LG_SPEECH_RU: return "ru";
    default: return "auto";
    }
}

int languageOf(int whisperID) {
    if (whisperID == whisper_lang_id("ru")) return LG_SPEECH_RU;
    if (whisperID == whisper_lang_id("en")) return LG_SPEECH_EN;
    return LG_SPEECH_AUTO;
}

std::string lowered(const char *text) {
    std::string out;
    for (const char *p = text; *p; ++p) {
        unsigned char c = (unsigned char)*p;
        out.push_back((c < 128) ? (char)std::tolower(c) : (char)c);
    }
    return out;
}

/// Lower-cases the Cyrillic letters we care about (UTF-8 two-byte forms of А–Я and Ё).
std::string loweredRussian(const std::string &text) {
    std::string out;
    out.reserve(text.size());
    for (size_t i = 0; i < text.size(); ++i) {
        unsigned char c = (unsigned char)text[i];
        if (c == 0xD0 && i + 1 < text.size()) {
            unsigned char d = (unsigned char)text[i + 1];
            if (d >= 0x90 && d <= 0x9F) { out.push_back((char)0xD0); out.push_back((char)(d + 0x20)); ++i; continue; }
            if (d >= 0xA0 && d <= 0xAF) { out.push_back((char)0xD1); out.push_back((char)(d - 0x20)); ++i; continue; }
            if (d == 0x81) { out.push_back((char)0xD1); out.push_back((char)0x91); ++i; continue; }
        }
        out.push_back((char)c);
    }
    return out;
}

/// Known texts Whisper writes over silence and music (subtitle credits and sign-offs from its training data).
const char *const kHallucinations[] = {
    "thank you for watching", "thanks for watching", "subtitles by", "please subscribe", "like and subscribe",
    "amara.org", "[music]", "(music)", "[blank_audio]", "(silence)", "[silence]",
    "продолжение следует", "субтитры", "спасибо за просмотр", "редактор субтитров", "корректор", "подписывайтесь",
    "ставьте лайк", "[музыка]", "(музыка)", "музыкальная заставка", "dimatorzok", "торжок",
};

std::string trimmed(const std::string &text) {
    size_t a = 0, b = text.size();
    while (a < b && (unsigned char)text[a] <= ' ') ++a;
    while (b > a && (unsigned char)text[b - 1] <= ' ') --b;
    return text.substr(a, b - a);
}

/// True when the text has no letter or digit (punctuation, music notes, nothing).
bool hasNoWords(const std::string &text) {
    for (unsigned char c : text) {
        if (c < 0x80) { if (std::isalnum(c)) return false; continue; }
        if (c >= 0xC3 && c <= 0xDF) return false;          // Latin-1 letters, Cyrillic (0xD0, 0xD1)…
        if (c >= 0xE3 && c <= 0xEF) return false;          // other scripts
        // 0xC2 (« » ° …), 0xE2 (dashes, quotes, ♪) and continuation bytes are not letters
    }
    return true;
}

/// A degenerate loop Whisper writes over near-silence ("Та-а-а-а-а-а…"): a short piece repeated five times or more.
bool isDegenerate(const std::string &text) {
    const size_t n = text.size();
    for (size_t unit = 1; unit <= 6; ++unit) {
        for (size_t start = 0; start + unit * 5 <= n; ++start) {
            int repeats = 1;
            while (start + unit * (size_t)(repeats + 1) <= n &&
                   text.compare(start + unit * (size_t)repeats, unit, text, start, unit) == 0) ++repeats;
            if (repeats >= 5 && text.find_first_not_of(' ', start) < start + unit) return true;
        }
    }
    return false;
}

double now() {
    using namespace std::chrono;
    return duration<double>(steady_clock::now().time_since_epoch()).count();
}

/// Whisper sometimes loops on a phrase ("Stop. Stop. Stop. …"). Consecutive repeats of a sentence collapse to one.
std::string collapseRepeats(const std::string &text) {
    std::vector<std::string> sentences;
    size_t start = 0;
    for (size_t i = 0; i < text.size(); ++i) {
        char c = text[i];
        if (c == '.' || c == '!' || c == '?') {
            sentences.push_back(trimmed(text.substr(start, i + 1 - start)));
            start = i + 1;
        }
    }
    if (start < text.size()) sentences.push_back(trimmed(text.substr(start)));
    std::string out, previous;
    for (const auto &sentence : sentences) {
        if (sentence.empty()) continue;
        std::string key = loweredRussian(lowered(sentence.c_str()));
        while (!key.empty() && std::ispunct((unsigned char)key.back())) key.pop_back();
        if (key == previous) continue;
        previous = key;
        if (!out.empty()) out += ' ';
        out += sentence;
    }
    return out;
}

/// About six tokens a second of speech, plus room for punctuation: a cap that ends a decoding loop early.
int tokenCap(int frames) { return 10 + (int)std::ceil(frames / 16000.0 * 6.0); }

int trimmedAudioContext(int frames, int request) {
    if (request < 0) return 0; // full 30 s window
    // 50 encoder frames a second, plus a cushion; never below 256 (very small windows make Whisper ramble). A
    // request is a floor: the speech gate measured Russian dictation clearly better with a 768-frame window.
    int ctx = (int)std::ceil(frames / 16000.0 * 50.0) + 64;
    ctx = std::max({ctx, 256, request});
    ctx = (ctx + 31) / 32 * 32;
    return std::min(ctx, 1500);
}

} // namespace

struct LGSpeech {
    whisper_context *context = nullptr;
    int threads = 2;
    std::mutex lock;
};

extern "C" {

LGSpeech *lg_speech_load(const char *modelPath, const LGSpeechConfig *config) {
    if (!modelPath || !*modelPath) return nullptr;
    silenceLogs();
    FILE *probe = std::fopen(modelPath, "rb");
    if (!probe) return nullptr;
    uint32_t magic = 0;
    size_t read = std::fread(&magic, 1, sizeof magic, probe);
    std::fclose(probe);
    if (read != sizeof magic || magic != 0x67676d6c) return nullptr; // "ggml": a whisper.cpp model file
    whisper_context_params params = whisper_context_default_params();
    params.use_gpu = false; // 60: CPU only, whatever the config says
    params.flash_attn = true;
    whisper_context *context = whisper_init_from_file_with_params(modelPath, params);
    if (!context) return nullptr;
    auto *speech = new LGSpeech;
    speech->context = context;
    speech->threads = config && config->threads > 0 ? std::min(config->threads, 8) : 2;
    return speech;
}

void lg_speech_free(LGSpeech *s) {
    if (!s) return;
    whisper_free(s->context);
    delete s;
}

int lg_speech_multilingual(const LGSpeech *s) {
    return s && s->context ? whisper_is_multilingual(s->context) : 0;
}

int lg_speech_is_hallucination(const char *utf8) {
    if (!utf8) return 0;
    std::string text = loweredRussian(lowered(utf8));
    if (hasNoWords(trimmed(text))) return trimmed(text).empty() ? 0 : 1;
    for (const char *phrase : kHallucinations)
        if (text.find(phrase) != std::string::npos) return 1;
    return 0;
}

int lg_speech_transcribe(LGSpeech *s, const float *pcm16k, int frames, const LGSpeechRequest *r, char *utf8, int capacity,
                         LGSpeechResult *out) {
    if (!s || !s->context || !pcm16k || frames <= 0 || !r || !utf8 || capacity <= 0) return -1;
    std::lock_guard<std::mutex> guard(s->lock);
    utf8[0] = 0;
    LGSpeechResult result{};
    double start = now();
    frames = std::min(frames, 30 * 16000);

    whisper_full_params p = whisper_full_default_params(WHISPER_SAMPLING_GREEDY);
    p.n_threads = s->threads;
    p.no_context = true;
    p.no_timestamps = true;
    p.single_segment = true;
    p.print_special = p.print_progress = p.print_realtime = p.print_timestamps = false;
    p.suppress_blank = true;
    p.suppress_nst = true;
    p.temperature = 0.0f;
    p.temperature_inc = 0.0f; // deterministic: no sampling fallback
    p.max_tokens = r->maxTokens > 0 ? r->maxTokens : tokenCap(frames);
    p.audio_ctx = trimmedAudioContext(frames, r->audioCtx);
    p.initial_prompt = (r->prompt && *r->prompt) ? r->prompt : nullptr;
    int multilingual = whisper_is_multilingual(s->context);
    int language = multilingual ? r->language : LG_SPEECH_EN;
    p.language = languageCode(language);
    p.detect_language = false;

    grammar_parser::parse_state grammar;
    std::vector<const whisper_grammar_element *> rules;
    if (r->grammar && *r->grammar) {
        grammar = grammar_parser::parse(r->grammar);
        if (grammar.rules.empty() || grammar.symbol_ids.find("root") == grammar.symbol_ids.end()) return -1;
        rules = grammar.c_rules();
        p.grammar_rules = rules.data();
        p.n_grammar_rules = rules.size();
        p.i_start_rule = grammar.symbol_ids.at("root");
        p.grammar_penalty = 100.0f;
    }

    if (whisper_full(s->context, p, pcm16k, frames) != 0) return -1;
    int detected = languageOf(whisper_full_lang_id(s->context));
    if (language == LG_SPEECH_AUTO && detected == LG_SPEECH_AUTO) {
        // Auto means Russian or English: decode again in the likelier of the two.
        std::vector<float> probabilities((size_t)whisper_lang_max_id() + 1, 0.0f);
        whisper_lang_auto_detect(s->context, 0, s->threads, probabilities.data());
        float ru = probabilities[(size_t)whisper_lang_id("ru")], en = probabilities[(size_t)whisper_lang_id("en")];
        p.language = ru > en ? "ru" : "en";
        if (whisper_full(s->context, p, pcm16k, frames) != 0) return -1;
        detected = ru > en ? LG_SPEECH_RU : LG_SPEECH_EN;
    }
    result.language = language == LG_SPEECH_AUTO ? detected : language;

    std::string text;
    double logprobSum = 0.0;
    int tokenCount = 0;
    float noSpeech = 0.0f;
    const whisper_token eot = whisper_token_eot(s->context);
    int segments = whisper_full_n_segments(s->context);
    for (int i = 0; i < segments; ++i) {
        text += whisper_full_get_segment_text(s->context, i);
        noSpeech = std::max(noSpeech, whisper_full_get_segment_no_speech_prob(s->context, i));
        int tokens = whisper_full_n_tokens(s->context, i);
        for (int t = 0; t < tokens; ++t) {
            whisper_token_data data = whisper_full_get_token_data(s->context, i, t);
            if (data.id >= eot) continue; // special and timestamp tokens
            logprobSum += data.plog;
            ++tokenCount;
        }
    }
    text = collapseRepeats(trimmed(text));
    double meanLogprob = tokenCount > 0 ? logprobSum / tokenCount : -10.0;
    result.confidence = (float)std::exp(meanLogprob);
    result.noSpeech = noSpeech;
    float noSpeechMax = r->noSpeechMax > 0 ? r->noSpeechMax : 0.6f;
    float logprobMin = r->logprobMin < 0 ? r->logprobMin : -1.0f;
    bool refused = !text.empty() && (lg_speech_is_hallucination(text.c_str()) || hasNoWords(text) || isDegenerate(text) ||
                                     (noSpeech > noSpeechMax && meanLogprob < logprobMin) || meanLogprob < logprobMin - 1.0);
    if (refused) { result.dropped = 1; text.clear(); }
    int length = (int)std::min(text.size(), (size_t)capacity - 1);
    // Never cut a UTF-8 sequence in half.
    while (length > 0 && length < (int)text.size() && ((unsigned char)text[(size_t)length] & 0xC0) == 0x80) --length;
    std::memcpy(utf8, text.data(), (size_t)length);
    utf8[length] = 0;
    result.seconds = (float)(now() - start);
    if (out) *out = result;
    return length;
}

int lg_speech_score(LGSpeech *s, const float *pcm16k, int frames, const char *const *phrases, int count, int language,
                    float *scores) {
    if (!s || !s->context || !pcm16k || frames <= 0 || !phrases || count <= 0 || !scores) return -1;
    if (language != LG_SPEECH_EN && language != LG_SPEECH_RU) return -1;
    std::lock_guard<std::mutex> guard(s->lock);
    whisper_context *ctx = s->context;
    frames = std::min(frames, 30 * 16000);
    // One encoder pass with the trimmed window: a full decode limited to one token leaves the encoder's
    // output in the state for the phrase decodes below.
    whisper_full_params p = whisper_full_default_params(WHISPER_SAMPLING_GREEDY);
    p.n_threads = s->threads;
    p.no_context = true;
    p.no_timestamps = true;
    p.single_segment = true;
    p.print_special = p.print_progress = p.print_realtime = p.print_timestamps = false;
    p.max_tokens = 1;
    p.temperature_inc = 0.0f;
    p.audio_ctx = trimmedAudioContext(frames, 0);
    p.language = whisper_is_multilingual(ctx) ? languageCode(language) : "en";
    if (whisper_full(ctx, p, pcm16k, frames) != 0) return -1;

    const int vocabulary = whisper_n_vocab(ctx);
    std::vector<whisper_token> prefix = {whisper_token_sot(ctx)};
    if (whisper_is_multilingual(ctx)) {
        prefix.push_back(whisper_token_lang(ctx, whisper_lang_id(languageCode(language))));
        prefix.push_back(whisper_token_transcribe(ctx));
    }
    prefix.push_back(whisper_token_not(ctx));
    // whisper_decode hands out the last row only, so the prefix is decoded once and each phrase token by token
    // after it (a decode at n_past drops the cache cells of the previous phrase).
    auto logSoftmax = [vocabulary](const float *row, std::vector<double> &out) {
        float peak = *std::max_element(row, row + vocabulary);
        double sum = 0.0;
        for (int v = 0; v < vocabulary; ++v) sum += std::exp((double)(row[v] - peak));
        double norm = std::log(sum) + peak;
        out.resize((size_t)vocabulary);
        for (int v = 0; v < vocabulary; ++v) out[(size_t)v] = (double)row[v] - norm;
    };
    if (whisper_decode(ctx, prefix.data(), (int)prefix.size(), 0, s->threads) != 0) return -1;
    std::vector<double> afterPrefix, row;
    logSoftmax(whisper_get_logits(ctx), afterPrefix);
    const int past = (int)prefix.size();
    const whisper_token eot = whisper_token_eot(ctx);
    std::vector<double> totals((size_t)count, -1e9);
    std::vector<whisper_token> tokens(128);
    for (int i = 0; i < count; ++i) {
        if (!phrases[i] || !*phrases[i]) continue;
        // As Whisper writes a short phrase: a leading space and a closing period, then the end of text.
        std::string text = std::string(" ") + phrases[i];
        char last = text.back();
        if (last != '.' && last != '!' && last != '?') text += '.';
        int n = whisper_tokenize(ctx, text.c_str(), tokens.data(), (int)tokens.size());
        if (n <= 0) continue;
        double total = afterPrefix[(size_t)tokens[0]];
        for (int k = 0; k < n; ++k) {
            if (whisper_decode(ctx, &tokens[(size_t)k], 1, past + k, s->threads) != 0) return -1;
            logSoftmax(whisper_get_logits(ctx), row);
            total += row[(size_t)(k + 1 < n ? tokens[(size_t)k + 1] : eot)];
        }
        // Mean per token (with the end of text), so short phrases do not win by being short; scaled so the
        // softmax below separates a clear match.
        totals[(size_t)i] = total / (double)(n + 1) * 8.0;
    }
    double best = *std::max_element(totals.begin(), totals.end());
    double sum = 0.0;
    for (int i = 0; i < count; ++i) sum += std::exp(totals[(size_t)i] - best);
    int bestIndex = 0;
    for (int i = 0; i < count; ++i) {
        scores[i] = (float)(std::exp(totals[(size_t)i] - best) / sum);
        if (totals[(size_t)i] > totals[(size_t)bestIndex]) bestIndex = i;
    }
    return bestIndex;
}

} // extern "C"
