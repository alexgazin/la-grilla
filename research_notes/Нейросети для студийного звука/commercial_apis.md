# Commercial generative-music services and developer APIs (state as of 13 Dec 2026)

Scope: services an iOS app's server (La Grilla: chord grid, song structure, Claude co-writer) could call to turn chords, melody and structure into studio-like audio. Research done 13 Dec 2026. Where only third-party or reseller sources were found, this is flagged. Nothing here was hands-on tested.

## 1. Which services exist and are current (Dec 2026)

### Takeaway
The services with a current, self-serve, official API for full songs with vocals are **ElevenLabs Eleven Music** (v2 / v2.5) and **Google Lyria 3.5** in the Gemini API. **Stability Stable Audio 2.5 / 3.0 Large** has an API too, but it is mainly instrumental and sound-design oriented. **Suno** (v6, Sept 2026) is the quality and feature leader for consumers, but its API is partner-only beta. **Udio** is in a closed, licensed transition with no API found. **Mureka**, **MiniMax Music**, **Soundraw** and **Beatoven** have APIs, mostly sold by contract or through resellers.

### Cited Findings
**Suno**
- v6 launched 9 Sep 2026 as three models: v6 and v6-wild (Pro/Premier) and v6-mini (free). All older models were retired. The author says these facts were checked against suno.com/release-notes, but the source is a third-party newsletter. — [Roo newsletter](https://roo.beehiiv.com/p/suno-v6-features)
- v6 is described as Suno's first model family trained on licensed catalogs (Warner, BMG, Believe/TuneCore). This is a third-party claim. Wikipedia still lists v5.5 (26 Mar 2026) as the stable release, which is likely stale. — [search summary of aimusicpreneur / Wikipedia](https://en.wikipedia.org/wiki/Suno_(platform))
- Suno Studio 2.0 shipped 13 Aug 2026 with MIDI support, stem separation and audio effects. Later updates: faster MIDI-to-audio (17 Sep), better beat-1 detection, clip stretching and fades (8 Oct), clip pitch in semitones and cents (29 Oct), and Edit Lyrics (7 Dec, web only). — [Roo newsletter](https://roo.beehiiv.com/p/suno-v6-features)
- The 17 Sep Studio update reportedly also added "generating new audio stems from MIDI clips". This is the closest any mainstream product comes to "MIDI in → realistic audio out", but it is in the Studio UI, not an API. — [search summary citing aimusicpreneur / siliconsense](https://siliconsense.club/guides/suno-v6)
- Licensing context: Suno settled with WMG in Nov 2025, which included the Songkick acquisition. UMG and Sony were still litigating as of Jul 2026 and sought to add more than 61,000 recordings to their claims. — [Music Business Worldwide, 2 Jul 2026](https://www.musicbusinessworldwide.com/suno-explores-developer-api-seeking-apps-that-unlock-experiences-generative-music-makes-possible-for-the-first-time/)

**Udio**
- UMG and Udio settled in Oct 2025 and agreed to launch a new platform in 2026, trained on licensed music, with opt-in artists. — [Billboard](https://www.billboard.com/pro/ai-music-udio-settles-lawsuit-universal-music-group/); [Music Week](https://www.musicweek.com/labels/read/umg-settles-lawsuit-and-signs-strategic-deal-with-udio-for-licensed-ai-music-platform/092966)
- Downloads are disabled during the transition. A source close to the deal said users will not be able to export works made on the forthcoming platform. Planned features are remixes, mashups, tempo changes and opt-in artist voice swapping. — [Hypebeast](https://hypebeast.com/2025/10/umg-x-udio-settle-launch-licensed-ai-music-platform-in-2026); [justprompt review](https://justprompt.io/review/udio-review)

**ElevenLabs Eleven Music**
- Models: `music_v1` (deprecated, removal 31 Jan 2027), `music_v2`, and `music_v2_5` (the most advanced, with better audio quality and prompt adherence). — [ElevenLabs docs: Music capability](https://elevenlabs.io/docs/overview/capabilities/music)

**Google Lyria**
- Gemini API / AI Studio models:
  - `lyria-3-clip-preview` (fixed 30 s, MP3)
  - `lyria-3.5`, the "Pro" model ("a couple of minutes", controllable via prompt; MP3 or WAV)
  - `lyria-realtime-exp`, deprecated, **shutting down 15 Dec 2026** with no automatic rerouting
  — [Google AI Studio docs: music generation](https://aistudio.google.com/docs/music-generation)
- The pricing page lists `lyria-3-clip-preview` and `lyria-3-pro-preview` as legacy models. — [Gemini API pricing](https://aistudio.google.com/docs/pricing)
- Vertex AI docs still list `lyria-3-clip-preview`, `lyria-3-pro-preview` and `lyria-002` (Lyria 2, 32.8 s instrumental clips). — [Vertex AI Lyria docs](https://docs.cloud.google.com/vertex-ai/generative-ai/docs/music/generate-music)
- Lyria 3 / 3 Pro were launched on Vertex AI earlier in 2026. — [Google Cloud blog](https://cloud.google.com/blog/products/ai-machine-learning/lyria-3-and-lyria-3-pro-on-vertex-ai)

**Stability AI**
- Stable Audio 3.0 was released 20–21 May 2026 as four models: Small SFX, Small, Medium and Large.
  - Small SFX, Small and Medium have open weights.
  - Large is available through the API, or self-hosted for enterprise customers.
  - The top model generates more than 6 minutes (one outlet says up to 6:20).
  - Stability says all models are trained on fully licensed data and support inpainting, continuation and per-second length control.
  — [TechCrunch](https://techcrunch.com/2026/05/20/stability-ai-release-a-new-audio-model-that-can-create-six-minute-songs/); [Stability blog](https://stability.ai/news-updates/meet-stable-audio-3-the-model-family-built-for-artistic-experimentation-with-open-weight-models); [MBW](https://musicbusinessworldwide.com/stability-ai-launches-new-audio-models-that-can-generate-6-minute-music-tracks)
- Stable Audio 2.5 remains in the API, at up to 3 minutes. — [Stability pricing docs](https://docs.stability.ai/pricing)

**Others**
- **Mureka** (Kunlun/Skywork): developer platform at platform.mureka.ai. On AWS Marketplace it is sold only as a private offer. Reported versions are V8 (Jan 2026), API model `mureka-9` (Apr 2026) and V9.5 (via WaveSpeed). These dates come from third-party sources. — [AWS Marketplace](https://aws.amazon.com/marketplace/pp/prodview-auedvqroi77j2); [invideo blog](https://invideo.io/blog/mureka-ai-music-generator/); [WaveSpeed](https://wavespeed.ai/blog/audio-and-voice-models/mureka-v9-5-music-api/)
- **MiniMax Music 2.5**: available through fal.ai and WaveSpeed. Supports lyrics with [Verse]/[Chorus] tags, and a cover endpoint with reference audio of 6 s to 6 min. — [fal.ai](https://fal.ai/models/fal-ai/minimax-music/v2.5/llms.txt)
- **Soundraw** and **Beatoven**: both have B2B APIs, with pricing on request. These target royalty-free background music, not songs from user chords. — [Soundraw API](https://soundraw.io/api); [costbench Beatoven](https://www.costbench.com/software/ai-music-apis/beatoven-ai/)

### Inferences
- For a production server integration, the only low-friction options today are ElevenLabs and Gemini Lyria 3.5. Stable Audio 3.0 Large is a third option, best for instrumental beds and editing (inpainting and continuation).
- Suno is the one to watch. If its partner API opens with Studio-style MIDI→stems, it would fit La Grilla best.

### Gaps
- Could not confirm from Suno's own site whether the 13 Aug and 17 Sep Studio features exist exactly as described. Sources are third-party newsletters.
- Could not confirm whether the Udio relaunch has happened by Dec 2026.

## 2. Conditioning inputs (chords, melody/MIDI, audio, BPM, key, structure) and how precisely they are followed

### Takeaway
No commercial API found accepts an explicit **chord progression or MIDI** as a structured input. In every service, chords, BPM and key are text in the prompt, followed loosely. Structure is the best-supported control: ElevenLabs' composition plan gives per-section durations and lyrics, and Lyria 3.5 supports section tags and timestamps. Audio reference is the strongest lever for matching an existing harmony and groove. The only measured adherence data found (Suno v6) shows BPM usually within 3–4%, but key matched in only 16 of 22 takes.

### Cited Findings
**ElevenLabs (API)**
- Input is either `prompt` or `composition_plan`, never both.
- With `prompt`:
  - `music_length_ms` is 3–600 s, but other docs and the pricing page say the track limit is 5 min.
  - `force_instrumental` is available.
  - `seed` is not allowed with `prompt`.
  — [ElevenLabs compose API](https://elevenlabs.io/docs/api-reference/music/compose)
- The v2/v2.5 `CompositionPlan` is a list of `chunks`. Each chunk has:
  - `text`: section name, lyrics, and inline directions in {braces}
  - `duration_ms`: 3–120 s
  - `positive_styles` and `negative_styles`
  - `context_adherence`: low / medium / high
  - optional `conditioning_ref`: an audio range from a previously generated song_id, with `condition_strength` from low to xhigh

  **There are no BPM or key fields.** Section durations are always enforced on v2. Creating a plan costs no credits. — [create-composition-plan](https://elevenlabs.io/docs/api-reference/music/create-composition-plan.md); [compose](https://elevenlabs.io/docs/api-reference/music/compose)
- Audio Reference (v2/v2.5, paid plans) takes an upload of about 30 s. It guides sound, mood, instrumentation, tempo and production style. It is "not for remixing or genre transformation".
- Finetunes are trained on your own non-copyrighted tracks and are ready in about 5–10 minutes.
- BPM and key are not specified as controls. The docs say tempo is influenced via Audio Reference.
  — [ElevenLabs Music docs](https://elevenlabs.io/docs/overview/capabilities/music)
- Other music endpoints: Upload Music, Video-to-Music, Stem Separation, Stream, compose-detailed, and Finetunes CRUD. — [ElevenLabs music API index](https://elevenlabs.io/docs/api-reference/music/llms.txt)

**Google Lyria 3.5 (Gemini API)**
- Inputs:
  - a text prompt with custom lyrics, using [Verse]/[Chorus]/[Bridge] tags
  - timestamp ranges in the prompt (e.g. `[0:00 - 0:10]`) to control structure
  - up to 10 images
- BPM and key are not parameters. The docs advise writing them into the prompt.
- No audio or MIDI input is listed.
- It is single-turn: no multi-turn editing.
- Results vary between calls, even with the same prompt.
- Artist voices and copyrighted lyrics are blocked.
— [AI Studio music docs](https://aistudio.google.com/docs/music-generation)
- Lyria 2 (`lyria-002`, Vertex) takes text plus a negative prompt and a seed, and is instrumental only. — [Vertex Lyria docs](https://docs.cloud.google.com/vertex-ai/generative-ai/docs/music/generate-music)

**Stable Audio 2.5 / 3.0**
- Text-to-audio and audio-to-audio ("from text prompts or audio samples"). — [Stability pricing docs](https://docs.stability.ai/pricing)
- 3.0 adds inpainting, continuation and per-second length control. Small and Medium can be LoRA fine-tuned. — [The Decoder](https://the-decoder.com/stability-ai-launches-stable-audio-3-0-with-up-to-six-minute-tracks-and-open-weights/); [Stability blog](https://stability.ai/news-updates/meet-stable-audio-3-the-model-family-built-for-artistic-experimentation-with-open-weight-models)
- Audio-to-audio and inpaint are exposed as separate endpoints by resellers. — [cut.pro audio-to-audio](https://cut.pro/en/models/stability/stable-audio-25-audio-to-audio); [cut.pro inpaint](https://cut.pro/en/models/stability/stable-audio-25-inpaint)

**Suno v6 (consumer app; partner API)**
- Multimodal input: text, audio, image and video.
- Section editing, lyric refinement, mashups and sampling (own tracks only).
- Custom Models beta: 6-song minimum, up to 3 per account.
— [Roo newsletter](https://roo.beehiiv.com/p/suno-v6-features)
- Studio has MIDI recording and MIDI clip → new audio stem. This is third-party reported. — [siliconsense](https://siliconsense.club/guides/suno-v6)

**MiniMax**
- Lyrics of up to about 3,000 characters with structure tags.
- Cover endpoint: reference audio of 6 s to 6 min. If lyrics are left empty, they are extracted from the reference automatically.
— [fal.ai](https://fal.ai/models/fal-ai/minimax-music/v2.5/llms.txt)

**Adherence evidence**
- The only controlled measurement found is Chronogram (C. Pape, 16 Nov 2026), testing Suno V6 through a third-party API (APIMart).
- BPM:
  - Folk demo at 92 and rock demo at 128: within 4%.
  - Instrumental beds at 120 and 110: within 3%.
  - Piano ballad requested at 72 came out at **60 and 66**.
- Key: the key estimator matched the requested key on **16 of 22** takes. A G-major request measured closer to D or B♭.
- **Chord accuracy was not measured.**
— [Chronogram](https://www.chronogram.com/?p=80367)
- No published test was found of Suno, Udio, ElevenLabs or Lyria following a specified chord progression. Udio is qualitatively described as introducing tempo changes and syncopation on its own. — [samplefocus](https://samplefocus.com/blog/suno-ai-vs-udio.md)

### Inferences
- For La Grilla, a "render my chords" pipeline using text-only APIs will drift in harmony. Expect key errors in roughly 1 in 4 takes, plus tempo drift on slow ballads.
- More reliable patterns:
  - (a) Send a rendered audio sketch of the app's own arrangement (click plus chords) as reference audio: ElevenLabs `conditioning_ref` / Audio Reference, MiniMax cover, or Stable Audio audio-to-audio. Then verify key and tempo with an analyzer, and re-roll if they are wrong.
  - (b) Use the APIs only for "style" layers or full-song demos, and keep the harmonic ground truth in the app's own engine.
- ElevenLabs' composition plan maps almost 1:1 onto La Grilla's section structure: section name, duration, lyrics and styles per section. That makes it the easiest structural fit.

### Gaps
- None of the APIs documents chord-symbol input. Chord-following quality is unmeasured publicly.
- No adherence measurements were found for ElevenLabs v2.5, Lyria 3.5 or Stable Audio 3.0.

## 3. Output: quality, vocals, length, stems, editing

### Takeaway
All main APIs output 44.1–48 kHz stereo. Full vocal songs come from ElevenLabs, Lyria 3.5, Suno, Mureka and MiniMax. Stem export through an API exists only as ElevenLabs' separate stem-separation endpoint, which works on any audio. Suno has true multitrack and stem export, but only in its Studio UI. The broadest editing APIs are Stable Audio 3.0 (inpaint and continuation) and ElevenLabs (inpainting, enterprise).

### Cited Findings
**ElevenLabs**
- Length: 3 s to 5 min.
- Format: MP3 at 44.1 kHz, 128–192 kbps, or WAV. — [ElevenLabs docs](https://elevenlabs.io/docs/overview/capabilities/music)
- The API default for v2 models is `mp3_48000_192`. PCM and Opus options exist. — [compose API](https://elevenlabs.io/docs/api-reference/music/compose)
- Inpainting:
  - In the UI, you select a section and regenerate it.
  - In the API, `store_for_inpainting` is available, and the v1 `source_from` field.
  — [docs](https://elevenlabs.io/docs/overview/capabilities/music); [compose](https://elevenlabs.io/docs/api-reference/music/compose)
- Inpainting is described as enterprise-only in a marketing page summary. — [ElevenLabs Music API page](https://elevenlabs.io/music-api)
- Stem Separation (`POST /v1/music/stem-separation`) returns a ZIP with one file per stem.
  - PCM 44.1 kHz requires the Pro tier.
  - The stem count is not listed on that page. The pricing page mentions "2 and 4 stems" and "up to 6 stems".
  — [stem separation](https://elevenlabs.io/docs/api-reference/music/separate-stems.md); [search summary of pricing page](https://elevenlabs.io/music-api)

**Google Lyria 3.5**
- 44.1 kHz stereo, MP3 or WAV.
- Vocals with timed lyrics.
- SynthID watermark on all output.
- No editing.
— [AI Studio docs](https://aistudio.google.com/docs/music-generation)
- Vertex adds C2PA Content Credentials. This comes from a third-party source. — [search summary](https://lyria3-pro.com/blog/lyria-3-api)

**Stable Audio**
- 2.5: up to 3 minutes. 3.0 Large: about 6 minutes or more. — [Stability pricing](https://docs.stability.ai/pricing); [TechCrunch](https://techcrunch.com/2026/05/20/stability-ai-release-a-new-audio-model-that-can-create-six-minute-songs/)
- Stable Audio 2.5 was marketed as generating commercial-quality tracks in under 2 seconds (2025 launch coverage). — [livedoor news](https://news.livedoor.com/article/detail/29551888/)
- Vocal or lyric support for 3.0 is not confirmed in the sources fetched.

**Suno**
- Premier Studio exports 32-bit / 48 kHz multitracks and stems without spending a download. — [Roo newsletter](https://roo.beehiiv.com/p/suno-v6-features)
- Every output is watermarked and fingerprinted (Audible Magic and Musixmatch), per Suno as reported. — [Roo newsletter](https://roo.beehiiv.com/p/suno-v6-features)

### Inferences
- If La Grilla needs per-instrument stems from an API today, the pipeline is: ElevenLabs or Lyria → full mix → ElevenLabs stem separation (or a local separator). Native multitrack generation is Suno Studio only.

### Gaps
- Exact number of stems from ElevenLabs separation (2, 4 or 6) per tier is not confirmed in the docs page.
- Lyria 3.5 maximum length is not stated in seconds ("a couple of minutes").
- Suno v6 maximum song length is not found.

## 4. API availability, pricing, rate limits, latency, terms and rights

### Takeaway
The cheapest full-song API calls are **Lyria 3.5 at $0.08 per song** and **Stable Audio 2.5/3.0 at $0.08 per call**. **ElevenLabs is $0.15 per minute** (about $0.30–0.45 for a 2–3 minute song), with plan minimums but the most flexible commercial license. **Suno has no public API.** Third-party "Suno APIs" are unofficial wrappers with ToS, ban and licensing risk.

### Cited Findings
**Google Lyria (Gemini API, paid tier only)**
- `lyria-3.5`: $0.08 per song.
- `lyria-3-clip-preview`: $0.04 (legacy).
- `lyria-3-pro-preview`: $0.08 (legacy).
- No free tier.
- Lyria-specific rate limits are not published.
— [Gemini API pricing](https://aistudio.google.com/docs/pricing)
- Third-party sources also cite Vertex prices of $0.06 for Lyria 2, and clip latency of about 10–20 s. These are unverified. — [invideo](https://invideo.io/blog/lyria-ai-music-generator/); [lyria3-pro.com](https://lyria3-pro.com/blog/lyria-3-api)

**Stability**
- Stable Audio 2.5: 8 credits ($0.08) for up to 3 minutes. Stable Audio 3.0: 8 credits ($0.08) for up to 6 minutes.
- 1 credit = $0.01, and the page says pricing is subject to change.
— [docs.stability.ai/pricing](https://docs.stability.ai/pricing)
- A price cut to 8 credits was reported on 23 Oct 2026. Earlier it was reported as $0.20 per generation. — [usagepricing.com](https://www.usagepricing.com/blueprint/activity/stability-ai-2026-10-23-stable-audio-api-price-cut)
- Resellers mark it up: fal $0.20, cut.pro $0.54, EmpirioLabs $0.68.

**ElevenLabs**
- Music API: $0.15 per minute generated.
- Included minutes by plan: 3, 40, 147, 660, 1,993 and 6,600. These likely map to Free through Business, but the page does not name the tiers.
- Finetune: $1.50.
- Commercial use on Starter and above.
— [ElevenLabs API pricing](https://elevenlabs.io/pricing/api)
- Self-serve commercial use excludes film, TV and studio games. Enterprise covers all uses. This is from a summary of the Music Terms on the marketing page. — [ElevenLabs Music API page](https://elevenlabs.io/music-api)
- The docs claim music is cleared for "nearly all commercial uses". — [docs](https://elevenlabs.io/docs/overview/capabilities/music)
- Zero-retention is enterprise only. Regional endpoints: US, EU, India and Singapore. Plan creation is rate-limited per tier.
- Latency is not documented. A stream endpoint exists. — [compose](https://elevenlabs.io/docs/api-reference/music/compose)

**Suno**
- On 1 Jul 2026, CPO Jack Brody announced Suno is exploring a developer API with a curated partner group. There was no timeline and no pricing. — [MBW](https://www.musicbusinessworldwide.com/suno-explores-developer-api-seeking-apps-that-unlock-experiences-generative-music-makes-possible-for-the-first-time/)
- A competitor page says platform.suno.com showed "Make music with the Suno API" as a partner beta by Nov 2026. This is unverified. — [mozartai](https://mozartai.com/developers/compare/does-suno-have-an-api)
- Consumer plans:
  - Pro: $10/mo, 2,500 credits, 20 downloads/mo.
  - Premier: $30/mo, 10,000 credits, 60 downloads/mo.
  - Extra downloads: $2.99.
  - Commercial rights on Pro/Premier only, and a download must be spent first. Free has no commercial rights.
  - Download caps took effect 3 Sep 2026.
  — [Roo newsletter](https://roo.beehiiv.com/p/suno-v6-features)
- Terms of Service were revised 10 Aug 2026, effective 3 Sep 2026. — [Suno terms](https://suno.com/terms)
- Unofficial wrappers:
  - Examples: the `suno-api` npm package, Malith-Rukshan/Suno-API, PiAPI "Host-Your-Account", sunoapi.com and APIMart.
  - They work through the user's session or cookies against internal endpoints. Commentators say this likely violates Suno's ToS, including the anti-reverse-engineering clause, risks account termination, breaks when Suno updates its web app, and may not carry commercial rights.
  - Note that the cited commentators include competitors (Mubert, Sonilo).
  — [npm suno-api](https://npmjs.com/package/suno-api); [PiAPI](https://github.com/PiAPI-1/Suno-API); [AIMLAPI](https://aimlapi.com/blog/the-suno-api-reality); [Mubert](https://mubert.com/blog/suno-api-official-status-wrappers-licensed-alternative)

**Mureka**
- Official pricing is by private or prepaid contract. — [AWS Marketplace](https://aws.amazon.com/marketplace/pp/prodview-auedvqroi77j2)
- The reseller WaveSpeed lists V8 at $0.045 per run. — [WaveSpeed](https://wavespeed.ai/ko/models/mureka-ai/mureka-v8/generate-song)

**MiniMax Music 2.5**
- About $0.075–0.15 per song through resellers. No official per-song price was found. — [fal.ai](https://fal.ai/models/fal-ai/minimax-music/v2.5/llms.txt); [WaveSpeed](https://wavespeed.ai/models/minimax/music-2.5)

**Soundraw / Beatoven**
- Contact-sales pricing. A Soundraw-authored blog cites a $29.99/mo Starter tier of about 100 songs. — [Soundraw API](https://soundraw.io/api); [Soundraw blog](https://soundraw.io/blog/post/ai-music-api-under-50-dollars-indie-developers)

### Inferences
- Approximate cost per 3-minute song:

  | Service | Cost per 3-min song |
  |---|---|
  | Lyria 3.5 | $0.08 |
  | Stable Audio 3.0 | $0.08 |
  | ElevenLabs | ~$0.45 (plus a separate stem-separation charge) |

- All three main APIs watermark output or offer C2PA signing, so La Grilla should disclose AI-generated audio.
- Embedding in a third-party app via the vendor's server API is the intended use for ElevenLabs, Google and Stability. Suno does not permit it outside its partner programme.
- Do not ship on unofficial Suno wrappers. The risks are a ToS breach, account bans, broken endpoints, and unclear commercial rights to the output.

### Gaps
- No published rate limits or RPM were found for Lyria, ElevenLabs Music or Stable Audio. Real 2–3 minute generation latency is undocumented by all vendors; the only figure is a third-party estimate of 10–20 s for Lyria clips.
- The exact Google and Stability terms for embedding outputs in a consumer app were not fetched.
- The ElevenLabs stem-separation price is not shown on the API pricing page.
