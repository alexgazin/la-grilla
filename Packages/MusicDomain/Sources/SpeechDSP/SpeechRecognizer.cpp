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
#include <map>
#include <mutex>
#include <tuple>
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
    bool unfinished = start < text.size() && !trimmed(text.substr(start)).empty();
    if (start < text.size()) sentences.push_back(trimmed(text.substr(start)));
    std::string out, previous;
    for (size_t index = 0; index < sentences.size(); ++index) {
        const std::string &sentence = sentences[index];
        if (sentence.empty()) continue;
        std::string key = loweredRussian(lowered(sentence.c_str()));
        while (!key.empty() && std::ispunct((unsigned char)key.back())) key.pop_back();
        if (key == previous) continue;
        // A loop cut by the token cap ends in the start of the sentence it repeats ("Стоп. Стоп. Ст"): drop it.
        if (unfinished && index + 1 == sentences.size() && !previous.empty() && previous.compare(0, key.size(), key) == 0) continue;
        previous = key;
        if (!out.empty()) out += ' ';
        out += sentence;
    }
    return out;
}

/// Lower case, ё → е, letters and digits with single spaces: how a free text is compared with a whitelisted phrase.
std::string phraseKey(const std::string &text) {
    std::string lower = loweredRussian(lowered(text.c_str())), out;
    bool space = true;
    for (size_t i = 0; i < lower.size(); ++i) {
        unsigned char c = (unsigned char)lower[i];
        if (c == 0xD1 && i + 1 < lower.size() && (unsigned char)lower[i + 1] == 0x91) { out += "\xD0\xB5"; ++i; space = false; continue; }
        bool letter = c >= 0x80 || std::isalnum(c);
        if (letter) { out += (char)c; space = false; }
        else if (!space) { out += ' '; space = true; }
    }
    while (!out.empty() && out.back() == ' ') out.pop_back();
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

/// The decoder's start as whisper_full builds it: the vocabulary prompt after <|startofprev|> (when there is one), then
/// <|startoftranscript|>, the language and <|transcribe|> (multilingual models), and <|notimestamps|>.
std::vector<whisper_token> decoderPrefix(whisper_context *ctx, int language, const char *prompt) {
    std::vector<whisper_token> prefix;
    if (prompt && *prompt) {
        std::vector<whisper_token> tokens(512);
        int n = whisper_tokenize(ctx, prompt, tokens.data(), (int)tokens.size());
        if (n > 0) {
            // whisper_full keeps at most n_text_ctx / 2 prompt tokens, the most recent ones.
            int keep = std::min(n, whisper_n_text_ctx(ctx) / 2);
            prefix.push_back(whisper_token_prev(ctx));
            prefix.insert(prefix.end(), tokens.begin() + (n - keep), tokens.begin() + n);
        }
    }
    prefix.push_back(whisper_token_sot(ctx));
    if (whisper_is_multilingual(ctx)) {
        prefix.push_back(whisper_token_lang(ctx, whisper_lang_id(languageCode(language))));
        prefix.push_back(whisper_token_transcribe(ctx));
    }
    prefix.push_back(whisper_token_not(ctx));
    return prefix;
}

/// log Σ exp(row): the normaliser of a logits row (log-probability = logit − normaliser).
double logNormaliser(const float *row, int n) {
    float peak = *std::max_element(row, row + n);
    double sum = 0.0;
    for (int v = 0; v < n; ++v) sum += std::exp((double)(row[v] - peak));
    return std::log(sum) + peak;
}

/// Phrases as token sequences (each ending with its closing period) in a prefix tree, so a shared beginning
/// ("Громче …", "Темп …") is decoded once.
struct PhraseTree {
    struct Node {
        whisper_token token = 0;
        std::vector<std::pair<whisper_token, int>> children;
        int phrase = -1;          // the phrase that ends here (on its last token)
        bool prunable = true;     // only number phrases below: only the likeliest few children are followed
        std::vector<int> leaves;  // the phrases that end here or below
    };
    std::vector<Node> nodes = std::vector<Node>(1);

    void add(const std::vector<whisper_token> &tokens, int phrase, bool prunable) {
        int node = 0;
        for (whisper_token token : tokens) {
            int next = -1;
            for (const auto &child : nodes[(size_t)node].children)
                if (child.first == token) { next = child.second; break; }
            if (next < 0) {
                next = (int)nodes.size();
                Node created;
                created.token = token;
                nodes.push_back(created);
                nodes[(size_t)node].children.push_back({token, next});
            }
            if (!prunable) nodes[(size_t)next].prunable = false;
            nodes[(size_t)next].leaves.push_back(phrase);
            node = next;
        }
        nodes[(size_t)node].phrase = phrase;
    }
};

/// What lets the ranking stop a branch early (60-G2): a phrase's score is (log P − weight × prior) / √tokens, and log P
/// only falls as tokens are added, so (log P so far − weight × prior) / √tokens bounds every phrase below a node. A
/// branch whose best bound trails the best finished phrase by more than `margin` (what the free text's spelling can
/// still add on the Swift side, plus room) can never be chosen: it is not decoded, and its phrases report their bounds
/// (higher than their true scores, so the posterior Swift computes stays on the cautious side).
struct Pruning {
    const std::vector<double> *priors = nullptr; // per phrase; nullptr: rank every phrase
    const std::vector<int> *tokens = nullptr;
    double weight = 0.5, margin = 0.0;
    std::vector<double> *bounds = nullptr;       // per phrase, filled for the phrases of stopped branches
};

/// Sums each phrase's token log-probabilities after `prefix`, on the encoder output the state holds. whisper_decode
/// gives the last row only, so the tree is walked depth first, one decode per token that has tokens after it; a decode
/// at position n drops the cache cells after n, which belong to the branch just finished. The end of text after the
/// period is not scored: the gate measured the same accuracy without it, and it would cost a decode per phrase. Under
/// a node with only number phrases below, only the `keep` likeliest children are followed (the others keep −inf).
/// False on a decode error.
struct TreeRanker {
    whisper_context *ctx;
    int threads, past, keep, vocabulary;
    const PhraseTree &tree;
    std::vector<double> &totals;
    Pruning pruning;
    double best = -1e18;

    double score(int phrase, double logprob) const {
        return (logprob - pruning.weight * (*pruning.priors)[(size_t)phrase]) / std::sqrt((double)std::max(1, (*pruning.tokens)[(size_t)phrase]));
    }
    double bound(int node, double logprob) const {
        double top = -1e18;
        for (int leaf : tree.nodes[(size_t)node].leaves) top = std::max(top, score(leaf, logprob));
        return top;
    }

    bool visit(int node, double logprob, int depth, const float *logits) {
        const double norm = logNormaliser(logits, vocabulary);
        const bool prune = pruning.priors != nullptr;
        const auto &children = tree.nodes[(size_t)node].children;
        // (log-probability so far, bound, node): the most promising child first, so the best phrase is finished early.
        std::vector<std::tuple<double, double, int>> scored;
        scored.reserve(children.size());
        for (const auto &child : children) {
            double next = logprob + (double)logits[child.first] - norm;
            scored.push_back({next, prune ? bound(child.second, next) : next, child.second});
        }
        // The numbers followed are the `keep` likeliest by the audio alone (by the bound, a rare number's small
        // near-silence term would win it a place it has not earned).
        std::vector<std::pair<double, int>> numbers;
        for (const auto &entry : scored)
            if (tree.nodes[(size_t)std::get<2>(entry)].prunable) numbers.push_back({std::get<0>(entry), std::get<2>(entry)});
        std::sort(numbers.begin(), numbers.end(), [](const auto &a, const auto &b) { return a.first > b.first; });
        if ((int)numbers.size() > keep) numbers.resize((size_t)keep);
        std::sort(scored.begin(), scored.end(), [](const auto &a, const auto &b) { return std::get<1>(a) > std::get<1>(b); });
        std::vector<float> row;
        for (const auto &entry : scored) {
            const double next = std::get<0>(entry);
            const int index = std::get<2>(entry);
            const PhraseTree::Node &child = tree.nodes[(size_t)index];
            if (child.prunable && std::none_of(numbers.begin(), numbers.end(), [index](const auto &n) { return n.second == index; })) continue;
            if (prune && std::get<1>(entry) + pruning.margin < best) {
                for (int leaf : child.leaves) (*pruning.bounds)[(size_t)leaf] = std::max((*pruning.bounds)[(size_t)leaf], score(leaf, next));
                continue;
            }
            if (child.phrase >= 0) {
                totals[(size_t)child.phrase] = next;
                if (prune) best = std::max(best, score(child.phrase, next));
            }
            if (child.children.empty()) continue; // a phrase's last token needs no decode of its own
            if (whisper_decode(ctx, &child.token, 1, past + depth, threads) != 0) return false;
            const float *following = whisper_get_logits(ctx);
            row.assign(following, following + vocabulary); // the next decode overwrites the logits
            if (!visit(index, next, depth + 1, row.data())) return false;
        }
        return true;
    }
};

/// The logits after the last token of a decode: a batch writes token i's row at offset i (whisper_decode only
/// computes the last one), so after a prefix of n tokens the row is n − 1, not 0 (row 0 is stale).
const float *lastLogits(whisper_context *ctx, int tokens) {
    return whisper_get_logits(ctx) + (size_t)(tokens - 1) * (size_t)whisper_n_vocab(ctx);
}

bool rankTree(whisper_context *ctx, int threads, const std::vector<whisper_token> &prefix, const PhraseTree &tree, int keep,
              std::vector<double> &totals, const Pruning &pruning = Pruning()) {
    if (whisper_decode(ctx, prefix.data(), (int)prefix.size(), 0, threads) != 0) return false;
    const int vocabulary = whisper_n_vocab(ctx);
    const float *logits = lastLogits(ctx, (int)prefix.size());
    std::vector<float> row(logits, logits + vocabulary);
    TreeRanker ranker{ctx, threads, (int)prefix.size(), keep, vocabulary, tree, totals, pruning};
    return ranker.visit(0, 0.0, 0, row.data());
}

} // namespace

struct LGSpeech {
    whisper_context *context = nullptr;
    int threads = 2;
    std::mutex lock;
    /// log P(phrase | near-silence) per language, prompt and phrase: the decoder's own liking for a phrase, which
    /// hands-free ranking takes half off (computed once, on first use).
    std::map<std::string, double> priors;
};

namespace {

/// Free decoding of one phrase; the caller holds the lock. The text comes back after the repeat collapse and the
/// refusals, and the encoder's output stays in the state (hands-free ranks the whitelist on it). False on an error.
bool decodeFree(LGSpeech *s, const float *pcm16k, int frames, const LGSpeechRequest *r, std::string &text, LGSpeechResult &result);

/// Copies text into a C buffer without cutting a UTF-8 sequence in half; returns the byte length.
int copyText(const std::string &text, char *utf8, int capacity) {
    int length = (int)std::min(text.size(), (size_t)capacity - 1);
    while (length > 0 && length < (int)text.size() && ((unsigned char)text[(size_t)length] & 0xC0) == 0x80) --length;
    std::memcpy(utf8, text.data(), (size_t)length);
    utf8[length] = 0;
    return length;
}

} // namespace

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
    std::string text;
    if (!decodeFree(s, pcm16k, frames, r, text, result)) return -1;
    int length = copyText(text, utf8, capacity);
    result.seconds = (float)(now() - start);
    if (out) *out = result;
    return length;
}

} // extern "C"

namespace {

bool decodeFree(LGSpeech *s, const float *pcm16k, int frames, const LGSpeechRequest *r, std::string &text, LGSpeechResult &result) {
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
        if (grammar.rules.empty() || grammar.symbol_ids.find("root") == grammar.symbol_ids.end()) return false;
        rules = grammar.c_rules();
        p.grammar_rules = rules.data();
        p.n_grammar_rules = rules.size();
        p.i_start_rule = grammar.symbol_ids.at("root");
        p.grammar_penalty = 100.0f;
    }

    if (whisper_full(s->context, p, pcm16k, frames) != 0) return false;
    int detected = languageOf(whisper_full_lang_id(s->context));
    if (language == LG_SPEECH_AUTO && detected == LG_SPEECH_AUTO) {
        // Auto means Russian or English: decode again in the likelier of the two.
        std::vector<float> probabilities((size_t)whisper_lang_max_id() + 1, 0.0f);
        whisper_lang_auto_detect(s->context, 0, s->threads, probabilities.data());
        float ru = probabilities[(size_t)whisper_lang_id("ru")], en = probabilities[(size_t)whisper_lang_id("en")];
        p.language = ru > en ? "ru" : "en";
        if (whisper_full(s->context, p, pcm16k, frames) != 0) return false;
        detected = ru > en ? LG_SPEECH_RU : LG_SPEECH_EN;
    }
    result.language = language == LG_SPEECH_AUTO ? detected : language;

    text.clear();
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
    return true;
}

} // namespace

extern "C" {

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
    logSoftmax(lastLogits(ctx, (int)prefix.size()), afterPrefix); // 60-G2: row 0 was stale (round 1 read it)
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

namespace {

/// The near-silence term weight and how many first tokens of the numbers are followed (A11.2, 60-G2 speech gate).
constexpr double kPriorWeight = 0.5;
constexpr int kNumberBranches = 4;
/// A whitelisted phrase is at most 8 tokens with its period («Тише аккорды.»): a longer free decoding is no command,
/// and the cap ends a repeating loop ("Play. Play. Play. …") early.
constexpr int kCommandTokens = 12;
/// One-token decodes are too small to share between threads: one thread ranks faster on a busy CPU (measured).
constexpr int kRankThreads = 1;

std::string priorKey(int language, const char *prompt, const std::string &phrase) {
    return std::string(languageCode(language)) + '\x1f' + (prompt ? prompt : "") + '\x1f' + phrase;
}

/// " Стоп." as Whisper writes a short phrase: a leading space and a closing period.
std::vector<whisper_token> phraseTokens(whisper_context *ctx, const std::string &phrase) {
    std::string text = " " + phrase;
    char last = text.back();
    if (last != '.' && last != '!' && last != '?') text += '.';
    std::vector<whisper_token> tokens(128);
    int n = whisper_tokenize(ctx, text.c_str(), tokens.data(), (int)tokens.size());
    if (n <= 0) return {};
    tokens.resize((size_t)n);
    return tokens;
}

const LGSpeechWhitelist &whitelist(const LGSpeechCommandRequest *r, int language) {
    return language == LG_SPEECH_RU ? r->russian : r->english;
}

std::string numberPhrase(const char *prefix, int number) { return std::string(prefix) + std::to_string(number); }

/// Every phrase of a language's whitelist, every number phrase included: the near-silence term is measured for each
/// (one number in the prompt, "Темп 90", is liked far more than the others).
std::vector<std::string> priorPhrases(const LGSpeechCommandRequest *r, int language) {
    const LGSpeechWhitelist &list = whitelist(r, language);
    std::vector<std::string> phrases;
    for (int i = 0; i < list.count; ++i)
        if (list.phrases && list.phrases[i] && *list.phrases[i]) phrases.push_back(list.phrases[i]);
    if (list.numberPrefix)
        for (int number = r->numberMin; number <= r->numberMax && number - r->numberMin < 1000; ++number)
            phrases.push_back(numberPhrase(list.numberPrefix, number));
    return phrases;
}

/// Measures log P(phrase | near-silence) for the phrases not measured yet (the caller holds the lock): one encoder
/// pass over 2 s of very quiet noise, then the phrases ranked on it. This overwrites the encoder output in the state.
bool measurePriors(LGSpeech *s, int language, const char *prompt, const std::vector<std::string> &phrases) {
    std::vector<std::string> missing;
    for (const auto &phrase : phrases)
        if (s->priors.find(priorKey(language, prompt, phrase)) == s->priors.end()) missing.push_back(phrase);
    if (missing.empty()) return true;
    whisper_context *ctx = s->context;
    // −62 dBFS of noise (the corpus' floor), deterministic.
    std::vector<float> quiet(2 * 16000);
    uint32_t seed = 60u;
    for (size_t i = 0; i < quiet.size(); i += 2) {
        seed = seed * 1664525u + 1013904223u;
        double u1 = ((seed >> 8) + 1.0) / 16777217.0;
        seed = seed * 1664525u + 1013904223u;
        double u2 = (seed >> 8) / 16777216.0;
        double radius = std::sqrt(-2.0 * std::log(u1)) * 0.000794;
        quiet[i] = (float)(radius * std::cos(6.283185307179586 * u2));
        if (i + 1 < quiet.size()) quiet[i + 1] = (float)(radius * std::sin(6.283185307179586 * u2));
    }
    whisper_full_params p = whisper_full_default_params(WHISPER_SAMPLING_GREEDY);
    p.n_threads = s->threads;
    p.no_context = true;
    p.no_timestamps = true;
    p.single_segment = true;
    p.print_special = p.print_progress = p.print_realtime = p.print_timestamps = false;
    p.max_tokens = 1;
    p.temperature_inc = 0.0f;
    p.audio_ctx = trimmedAudioContext((int)quiet.size(), 0);
    p.language = whisper_is_multilingual(ctx) ? languageCode(language) : "en";
    if (whisper_full(ctx, p, quiet.data(), (int)quiet.size()) != 0) return false;
    PhraseTree tree;
    for (size_t i = 0; i < missing.size(); ++i) {
        std::vector<whisper_token> tokens = phraseTokens(ctx, missing[i]);
        if (tokens.empty()) continue;
        tree.add(tokens, (int)i, false);
    }
    std::vector<double> totals(missing.size(), -1e9);
    if (!rankTree(ctx, kRankThreads, decoderPrefix(ctx, language, prompt), tree, 1 << 20, totals)) return false;
    for (size_t i = 0; i < missing.size(); ++i) s->priors[priorKey(language, prompt, missing[i])] = totals[i];
    return true;
}

/// True when the free text is exactly a whitelisted phrase (case, ё and punctuation aside), a number phrase included.
bool isWhitelisted(const std::string &text, const LGSpeechCommandRequest *r, const LGSpeechWhitelist &list) {
    const std::string key = phraseKey(text);
    if (key.empty()) return false;
    for (int i = 0; i < list.count; ++i)
        if (list.phrases && list.phrases[i] && phraseKey(list.phrases[i]) == key) return true;
    if (!list.numberPrefix) return false;
    const std::string prefix = phraseKey(list.numberPrefix) + " ";
    if (key.compare(0, prefix.size(), prefix) != 0 || key.size() == prefix.size() || key.size() - prefix.size() > 4) return false;
    int number = 0;
    for (size_t i = prefix.size(); i < key.size(); ++i) {
        if (key[i] < '0' || key[i] > '9') return false;
        number = number * 10 + (key[i] - '0');
    }
    return number >= r->numberMin && number <= r->numberMax;
}

int commandLanguages(const LGSpeech *s, const LGSpeechCommandRequest *r, int out[2]) {
    if (!whisper_is_multilingual(s->context)) { out[0] = LG_SPEECH_EN; return 1; }
    if (r->language == LG_SPEECH_EN || r->language == LG_SPEECH_RU) { out[0] = r->language; return 1; }
    out[0] = LG_SPEECH_RU;
    out[1] = LG_SPEECH_EN;
    return 2;
}

} // namespace

extern "C" {

int lg_speech_command_prepare(LGSpeech *s, const LGSpeechCommandRequest *r) {
    if (!s || !s->context || !r) return -1;
    std::lock_guard<std::mutex> guard(s->lock);
    int languages[2];
    int n = commandLanguages(s, r, languages);
    for (int i = 0; i < n; ++i)
        if (!measurePriors(s, languages[i], r->prompt, priorPhrases(r, languages[i]))) return -1;
    return 0;
}

int lg_speech_command(LGSpeech *s, const float *pcm16k, int frames, const LGSpeechCommandRequest *r, char *utf8, int capacity,
                      LGSpeechResult *heard, float *phraseScores, int32_t *numbers, float *numberScores, int32_t numberSlots) {
    if (!s || !s->context || !pcm16k || frames <= 0 || !r || !utf8 || capacity <= 0) return -1;
    if (numberSlots > 0 && (!numbers || !numberScores)) return -1;
    std::lock_guard<std::mutex> guard(s->lock);
    whisper_context *ctx = s->context;
    double start = now();
    utf8[0] = 0;
    const int longest = std::max(r->english.count, r->russian.count);
    if (phraseScores) for (int i = 0; i < longest; ++i) phraseScores[i] = -1e9f;
    for (int i = 0; i < numberSlots; ++i) { numbers[i] = 0; numberScores[i] = -1e9f; }
    // The near-silence term first: measuring it overwrites the encoder output.
    int languages[2];
    int n = commandLanguages(s, r, languages);
    for (int i = 0; i < n; ++i)
        if (!measurePriors(s, languages[i], r->prompt, priorPhrases(r, languages[i]))) return -1;

    LGSpeechRequest request{};
    request.language = r->language;
    request.prompt = r->prompt;
    request.maxTokens = kCommandTokens;
    LGSpeechResult result{};
    std::string text;
    if (!decodeFree(s, pcm16k, frames, &request, text, result)) return -1;
    int length = copyText(text, utf8, capacity);
    const int language = whisper_is_multilingual(ctx) ? result.language : LG_SPEECH_EN;
    const LGSpeechWhitelist &list = whitelist(r, language);
    // A clear whitelisted phrase needs no ranking (it is what the ranking would choose; the gate measured no loss).
    const bool clear = r->acceptConfidence > 0 && result.confidence >= r->acceptConfidence && isWhitelisted(text, r, list);
    if (!text.empty() && !clear) {
        PhraseTree tree;
        std::vector<std::string> phrases;
        std::vector<int> tokenCounts, numberOf;
        for (int i = 0; i < list.count; ++i) {
            std::string phrase = list.phrases && list.phrases[i] ? list.phrases[i] : "";
            std::vector<whisper_token> tokens = phrase.empty() ? std::vector<whisper_token>() : phraseTokens(ctx, phrase);
            if (!tokens.empty()) tree.add(tokens, (int)phrases.size(), false);
            phrases.push_back(phrase);
            tokenCounts.push_back((int)tokens.size());
            numberOf.push_back(0);
        }
        if (list.numberPrefix && numberSlots > 0) {
            for (int number = r->numberMin; number <= r->numberMax; ++number) {
                std::vector<whisper_token> tokens = phraseTokens(ctx, numberPhrase(list.numberPrefix, number));
                if (!tokens.empty()) tree.add(tokens, (int)phrases.size(), true);
                phrases.push_back(numberPhrase(list.numberPrefix, number));
                tokenCounts.push_back((int)tokens.size());
                numberOf.push_back(number);
            }
        }
        // Every phrase's near-silence term (measured above), for the scores and for stopping hopeless branches.
        std::vector<double> priors(phrases.size(), 0.0), totals(phrases.size(), -1e9), bounds(phrases.size(), -1e9);
        for (size_t i = 0; i < phrases.size(); ++i) {
            auto prior = s->priors.find(priorKey(language, r->prompt, phrases[i]));
            if (prior != s->priors.end()) priors[i] = prior->second;
        }
        Pruning pruning;
        if (r->pruneMargin > 0) {
            pruning.priors = &priors;
            pruning.tokens = &tokenCounts;
            pruning.weight = kPriorWeight;
            pruning.margin = r->pruneMargin;
            pruning.bounds = &bounds;
        }
        if (!rankTree(ctx, kRankThreads, decoderPrefix(ctx, language, r->prompt), tree, kNumberBranches, totals, pruning)) return -1;
        std::vector<std::pair<double, int>> rankedNumbers;
        for (size_t i = 0; i < phrases.size(); ++i) {
            if (tokenCounts[i] == 0) continue;
            // A stopped branch reports its bound (above its true score: the posterior stays cautious).
            double score = totals[i] > -1e8 ? (totals[i] - kPriorWeight * priors[i]) / std::sqrt((double)tokenCounts[i]) : bounds[i];
            if (score <= -1e8) continue;
            if (numberOf[i]) rankedNumbers.push_back({score, numberOf[i]});
            else if (phraseScores) phraseScores[i] = (float)score;
        }
        std::sort(rankedNumbers.begin(), rankedNumbers.end(), [](const auto &a, const auto &b) { return a.first > b.first; });
        for (int i = 0; i < numberSlots && i < (int)rankedNumbers.size(); ++i) {
            numbers[i] = rankedNumbers[(size_t)i].second;
            numberScores[i] = (float)rankedNumbers[(size_t)i].first;
        }
    }
    result.seconds = (float)(now() - start);
    if (heard) *heard = result;
    return length;
}

} // extern "C"
