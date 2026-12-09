// 60 · Voice 2.0 (group G, architect A11.2): our speech recognizer, whisper.cpp (MIT) with a multilingual
// Whisper model (MIT weights) on the CPU. Never CoreML, never Apple Speech. It writes text only: the text then
// goes through the same paths as typing. Worker threads only, never the audio thread or the input callback.
#ifndef GRILLA_SPEECH_H
#define GRILLA_SPEECH_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// MARK: Recognizer

typedef struct LGSpeech LGSpeech;
/// threads ≥ 1 (2 while audio runs, 4 when idle on the iPhone); useGPU is 0 in 60 (CPU only).
typedef struct { int32_t threads, useGPU; } LGSpeechConfig;
/// NULL when the file is missing, damaged or not a Whisper model.
LGSpeech *lg_speech_load(const char *modelPath, const LGSpeechConfig *config);
void lg_speech_free(LGSpeech *s);
/// 1 for a multilingual model (RU needs one), 0 for an English-only one or NULL.
int lg_speech_multilingual(const LGSpeech *s);

enum { LG_SPEECH_AUTO = 0, LG_SPEECH_EN = 1, LG_SPEECH_RU = 2 };

/// language: LG_SPEECH_*; AUTO picks Russian or English only (never another language).
/// prompt: a static vocabulary prompt (chord symbols, part names, command words) or NULL.
/// grammar: a GBNF grammar ("root ::= ...") that constrains decoding, or NULL for free text.
/// noSpeechMax: above this no-speech probability the result is empty (0 = 0.6).
/// logprobMin: below this mean token log-probability the result is empty (0 = -1.0).
/// maxTokens: 0 = about six tokens a second of audio. audioCtx: encoder frames (50 a second); 0 = trimmed to the
/// audio (at least 256), N = at least N (dictation uses 768), -1 = the full 30 s window.
typedef struct {
    int32_t language;
    const char *prompt, *grammar;
    float noSpeechMax, logprobMin;
    int32_t maxTokens, audioCtx;
} LGSpeechRequest;

/// confidence: exp(mean token log-probability) of the text, 0…1. noSpeech: the model's no-speech probability.
/// seconds: decoding time. language: the language decoded (LG_SPEECH_EN or LG_SPEECH_RU).
/// dropped: 1 when text was found but refused (silence hallucination, thresholds).
typedef struct { float confidence, noSpeech, seconds; int32_t language, dropped; } LGSpeechResult;

/// 16 kHz mono float PCM (≤ 30 s). Writes NUL-terminated UTF-8 text into `utf8` (empty when nothing was
/// said). Returns the text's byte length, or -1 on error (NULL arguments, no model, decoding failed).
int lg_speech_transcribe(LGSpeech *s, const float *pcm16k, int frames, const LGSpeechRequest *r, char *utf8, int capacity,
                         LGSpeechResult *out);

/// Ranks fixed phrases against the audio the way whisper.cpp's command example does: each phrase's mean
/// token log-probability (with the end of text) after one encoder pass. `scores` receives a softmax over the
/// phrases (sums to 1). language: LG_SPEECH_EN or LG_SPEECH_RU. Returns the best index, or -1 on error.
int lg_speech_score(LGSpeech *s, const float *pcm16k, int frames, const char *const *phrases, int count, int language,
                    float *scores);

/// One language's hands-free whitelist: fixed phrases as Whisper writes them ("Стоп", "Громче бас"), and the number
/// phrase "<numberPrefix>N" ("Темп 120") for every N in the request's numberMin…numberMax (numberPrefix NULL = none).
typedef struct {
    const char *const *phrases;
    int32_t count;
    const char *numberPrefix;
} LGSpeechWhitelist;

/// language: LG_SPEECH_EN, LG_SPEECH_RU or AUTO (decoded freely in Russian or English, then ranked in the language
/// heard). prompt: the command vocabulary, used by the free decoding and the ranking alike. acceptConfidence: a free
/// text that is exactly a whitelisted phrase with at least this confidence is taken as it is and nothing is ranked
/// (the hands-free threshold, 0.6; 0 = always rank). pruneMargin: a branch of phrases whose best possible score
/// trails the best phrase found by more than this is not decoded and reports that bound instead (the most the
/// caller adds afterwards, plus room: the app passes its spelling weight + 1; 0 = rank every phrase fully).
typedef struct {
    int32_t language;
    const char *prompt;
    LGSpeechWhitelist english, russian;
    int32_t numberMin, numberMax;
    float acceptConfidence, pruneMargin;
} LGSpeechCommandRequest;

/// Hands-free (A11.2, 60-G2) in one encoder pass: the phrase is decoded freely (as lg_speech_transcribe, at most 12
/// tokens, into `utf8` and `heard`), then every whitelisted phrase of the language decoded is ranked on the same
/// encoder output, the fixed phrases fully (unless pruneMargin stops a hopeless branch) and the numbers through their
/// 4 likeliest first tokens. A phrase's score is
///   (log P(" phrase." | audio) − ½ log P(" phrase." | near-silence)) / √tokens
/// the second term takes off half of the decoder's own liking for a phrase, measured once per language and prompt on
/// near-silence (lg_speech_command_prepare, or the first call), and the root keeps short phrases from winning by
/// being short. Higher is better; it is not a probability.
/// phraseScores: one per fixed phrase of the language decoded (`heard->language`), room for the longer list;
/// numbers / numberScores: the `numberSlots` best numbers, best first (number 0 = unused slot). Nothing is ranked
/// (phraseScores −1e9, numbers 0) when the free text is empty (nothing said, or refused as noise) or a clear
/// whitelisted phrase (acceptConfidence). Returns the free text's byte length, or -1 on error.
int lg_speech_command(LGSpeech *s, const float *pcm16k, int frames, const LGSpeechCommandRequest *r, char *utf8, int capacity,
                      LGSpeechResult *heard, float *phraseScores, int32_t *numbers, float *numberScores, int32_t numberSlots);

/// Measures the whitelist's near-silence term now, for the request's language (both for Auto), every number phrase
/// included (one encoder pass and a few hundred one-token decodes, once per model load): hands-free calls it when it
/// starts listening, so the first command does not wait for it. Returns 0, or -1 on error.
int lg_speech_command_prepare(LGSpeech *s, const LGSpeechCommandRequest *r);

/// 1 when `utf8` is a known silence hallucination ("Thank you for watching", «Продолжение следует», …).
int lg_speech_is_hallucination(const char *utf8);

// MARK: Front end (own DSP): resampler → VAD → segments. No echo canceller in 60 (headphones only).

typedef struct LGSpeechFront LGSpeechFront;
/// inputRate: the device rate (e.g. 48000). ringSeconds: how much 16 kHz audio is kept (≥ 4).
LGSpeechFront *lg_front_create(double inputRate, int ringSeconds);
/// Mono microphone samples at the input rate. reference must be NULL in 60 (no echo canceller).
/// Returns the frames accepted.
int lg_front_push(LGSpeechFront *f, const float *mic, const float *reference, int frames);
/// Accepted for API stability; there is no echo canceller in 60, so it returns 0.
int lg_front_set_echo_delay(LGSpeechFront *f, float milliseconds);

/// A voiced segment in seconds since the front end was created. quietBefore and quietAfter are the pauses
/// around it (an isolated command needs both; quietAfter grows while the segment is open). closed is 1 when
/// it has ended. wake is 1 when it matches the enrolled wake word (optional setting).
typedef struct { float start, end, confidence, quietBefore, quietAfter; int32_t closed, wake; } LGSpeechSegment;
/// The segments still in the ring, oldest first; returns how many were written.
int lg_front_segments(LGSpeechFront *f, LGSpeechSegment *out, int capacity);
/// 16 kHz audio between two times; returns the frames written (0 when out of the ring).
int lg_front_audio(LGSpeechFront *f, float start, float end, float *pcm16k, int capacity);
/// The 16 kHz level of the last 100 ms in dBFS (for the listening meter).
float lg_front_level(LGSpeechFront *f);
/// Seconds of 16 kHz audio received.
double lg_front_time(LGSpeechFront *f);
/// The optional wake word: three takes of 16 kHz audio, one per call. Returns the takes enrolled so far.
int lg_front_enroll(LGSpeechFront *f, const float *pcm16k, int frames);
typedef struct { float erleDB, delayMs; int32_t converged, doubleTalk; } LGEchoStats;
/// No echo canceller in 60: fills zeros and returns 0.
int lg_front_echo(LGSpeechFront *f, LGEchoStats *out);
void lg_front_destroy(LGSpeechFront *f);

/// Offline helper: resamples mono audio to 16 kHz with the front end's filter. Returns the frames written.
int lg_speech_resample(const float *in, int frames, double inputRate, float *out16k, int capacity);

#ifdef __cplusplus
}
#endif

#endif
