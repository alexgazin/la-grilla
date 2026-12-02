# AI backing composer (Claude), build 56

## What it does
The musician describes a style and a mood in Russian or English. They can keep the key, the tempo, their parts and the chords they wrote. Claude replies with a compact **plan**, not audio:
- parts and bars;
- chords, with the length of each in beats;
- for each part, a drum beat, a bass style, a chord texture and an energy level (calm, as written or dense).

Everything in the plan comes from the same lists the **Backing** sheet offers by hand. That means every choice can be changed afterwards in the tables, and the app's own engines play the result. The preview shows each part, the explanation, the cost and any corrections. **Apply** is one Undo.

What makes it "Suno with key and chord control":
- **Locked chords** are written back exactly as they were, whatever the answer says. This is enforced in `ClaudeBacking.candidate`, not left to the prompt.
- Melody, lyrics and recordings are never touched.
- When the song has its own melody or audio, Claude can't rewrite the form. It can only fill your parts or add new ones after them.

## Privacy (App Store guideline 5.1.2(i))
Before the first request, a consent screen explains what goes to Claude (Anthropic) and what never does.

**Sent:**
- your text;
- key and tempo;
- part names and bars;
- chords;
- styles.

**Never sent:**
- audio;
- lyrics;
- the project name;
- your name or contacts.

Consent can be withdrawn in Settings → AI composer (Claude).

**Build 60: "Whole song" and the "Words" consent.** "Whole song" makes three heavy requests: a song plan, guide melodies and a lyrics draft. Sound, mix, master and the guide are rules on the iPhone. Claude now also *writes* words, so consent has a separate kind, **Words**: Claude writes a lyrics draft from your description, genre, mood and language. Your own lyrics are a different kind. They go to Claude only when you ask a feature that reads them (form from lyrics, rhymes, publishing). The draft is yours to change. "Whole song" asks once for music, melody notes and Words. It never sends audio, recordings, take ids, other projects or the project's name; a sung idea goes only as notes. A domain test checks the request bodies for this. The price is shown before the run (≈ $0.08–0.14 a song with the best model, under $0.30 with one retry), summed from `ClaudeUsage` while it runs, and shown after. A free "On this iPhone" version (rules, no words) sits next to it.

## Two ways to reach Claude
- **My Claude key** (for testing): paste a Console key in Settings → AI composer. It is stored only in this iPhone's Keychain and never in a project, export or IPA. Requests go straight to `api.anthropic.com`.
- **La Grilla server** (for production): `server/claude-proxy` is a Cloudflare Worker.
  - It holds the key and checks an access code per tester.
  - It can enforce a daily limit per code (KV namespace).
  - It accepts only the composer's request shape: allowed models, bounded `max_tokens`, no tools.
  - Deploy and secrets: see `server/claude-proxy/wrangler.toml`.

Offline, or without a key, the **offline composer** (`RulesBackingComposer`) writes the same kind of plan from rules, for free.

## Request
- **Format:** Messages API with structured outputs (`output_config.format` = JSON schema of `BackingPlan`, with the beat, bass, texture and energy values as enums).
- **Fallbacks:** server-side fallbacks (`fallbacks: "default"`).
- **Prompt caching:** the ~4.4K-token instructions block is cached.
- **Effort:** `low` for Opus and Sonnet, `medium` for Haiku.

## Live check (owner's key, 1 Dec 2026)
Eight requests: six musician-style cases on Opus 5.5 and two of them on Haiku 5.5.

| Case | Model | Time | Cost | Result |
|---|---|---|---|---|
| "calm handpan backing, verse–chorus–verse, denser chorus" (D minor, free form) | Opus | 6.4 s | $0.028 | 3 parts, handpan texture, ostinato bass in the chorus, chorus dense |
| same | Haiku | 7.1 s | $0.0011 | same idea, harmonic-minor A in the verse |
| lo-fi "night city", verse C Am F G locked | Opus | 4.2 s | $0.023 | chords kept, Lo-fi Chill, broken texture |
| same | Haiku | 4.8 s | $0.0007 | chords kept, root–fifth bass |
| pop "add a chorus and a bridge" (append) | Opus | 5.9 s | $0.028 | Chorus starting on IV, dense; Bridge with a borrowed B♭, calm |
| reggae one drop, "sunny, lazy" (free) | Opus | 9.8 s | $0.040 | 8 parts, 52 bars, One Drop, offbeat stabs, minor bridge |
| bossa nova, "gentle, for the evening" (A minor) | Opus | 11.9 s | $0.045 | ii–V Bm7♭5→E7, broken/strum, walking bass in the bridge |
| handpan ambient, verse locked, empty chorus | Opus | 5.8 s | $0.027 | verse kept, chorus F C/E Am G F Am B♭ Gsus4, ostinato |

- **Plans:** every plan was valid, with **no corrections** needed. Explanations came back in the language of the request.
- **Caching:** a repeat request read 4,379 instruction tokens from the cache. A repeated Opus generation then costs about **$0.007**.

## Cost guide (first-party prices)
| Model | Per generation, first | Repeat (cached) | 100 generations |
|---|---|---|---|
| Opus 5.5 (best, default) | ≈ $0.02–0.045 | ≈ $0.007–0.02 | ≈ $1–4 |
| Haiku 5.5 (fast) | ≈ $0.001 | ≈ $0.0005 | ≈ $0.10 |

At "$5 per 100 generations", either model leaves margin after Apple's 15%. Haiku leaves almost all of it.

## Live check of every build 57 task (owner's key, 1 Dec 2026)
One request per task on the demo song "Two choruses" (A minor, 92 BPM, intro–verse–chorus–verse–chorus, a "Bass" and a "Flute" melody track, Russian lyrics), language Russian, default models: heavy tasks on Opus 5.5 (effort low/medium), light ones on Haiku 5.5. All requests ran at once, so each wrote its cache (no cache reads); a repeat of the same task reads the primer and task block from the cache and costs about a quarter.

| Task | Model | Time | Cost (first) | What came back |
|---|---|---|---|---|
| Backing (handpan ambient, keep form) | Opus | 7.6 s | $0.042 | handpan ripple, ostinato in verses, arpeggio in choruses; the song's own drums kept |
| Melody in the scale (bars 3–6) | Opus | 7.2 s | $0.035 | chord tones on strong beats, two-bar phrases, peak in bar 5 |
| Ostinato | Opus | 8.1 s | $0.038 | repeating figure following each chord |
| Backing under a phrase | Opus | 4.0 s | $0.031 | Am under E5, F leading to E |
| Part variants: chords / backing / melody | Opus | 6.0 / 4.0 / 13.0 s | $0.037 / $0.032 / $0.053 | three different choruses; boom-bap, lo-fi and acoustic grooves; three melodies |
| Continue the idea | Opus | 6.3 s | $0.044 | third verse and last chorus, motifs reused, sequence up in the chorus |
| Change bars with words ("darker, more tension at the end") | Opus | 4.1 s | $0.027 | minor chords, E7 at the end, pulse, eighth bass, riser |
| Song form from lyrics | Opus | 8.2 s | $0.044 | 5 parts, last chorus repeats lines 7–8 |
| Rhymes for "лета" | Haiku | 6 s | $0.0009 | планета, комета, поэта… (after raising the limit, see below) |
| Explain my song | Opus | 17.8 s | $0.054 | plain-words walk through the key, cadences and why the chorus lifts |
| Arrangement doctor | Opus | 19.0 s | $0.062 | "all parts sit at one level": contrast, transitions and an ending |
| Mix in words ("bass deeper, drums softer, flute left") | Haiku | 5.1 s | $0.0009 | melody 1 (Bass) +2 dB, drums −2 dB, melody 2 (Flute) to the left |
| Title, description, hashtags (with / without lyrics) | Haiku | 3.0 s | $0.0006 | |
| Harmony teacher | Opus | 8.3 s | $0.036 | verdict agrees with the rules check, praise for F–G–Am |
| Band sheet notes | Haiku | 7.8 s | $0.0011 | 17 role notes |
| Chords from a photo | Opus | 4.5 s | $0.029 | 2 parts, 8 bars read correctly from a printed chord sheet |

**Fixed after the check**
- **Rhymes ran out of tokens.** Haiku at medium effort spent all 1,000 tokens thinking. Limits were raised: rhymes and mix in words 4,000, publishing 3,000, band notes 5,000, teacher 3,000.
- **"The flute" moved the wrong track.** Requests named tracks only by role, so Claude panned "melody", the Bass line. Now:
  - requests carry the musician's track names (`melody 2 (Flute)`);
  - melody numbers count only melody tracks;
  - actions find a track by id or by name, and a melody track named "Bass" stands in for the bass.
