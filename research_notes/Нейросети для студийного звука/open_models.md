# Open-weight music generation models and self-hosting (as of 13 December 2026)

Scope: open models that could render realistic music audio from an app's chords, melody, tempo, key and structure, on our own GPU server or on an iPhone. Research was done on 2026-12-13 with about 16 tool calls. Many numbers come from the model authors or from secondary blogs and are flagged as such. Licences in particular should be re-checked against each repository's LICENSE file before any product decision.

## Which open models are current and best, and what are their licences and training data?

### Takeaway
As of December 2026 the strongest open song models are **YuE2** (Sept 2026, 48 kHz stereo; claims parity with Suno v5 but only with best-of-8 sampling; weights are non-commercial for companies), **LeVo 2 / SongGeneration 2** (Tencent; best audio in one independent listening test; non-commercial), **MiniMax Music 3** (Aug 2026, 11.1B; commercial use allowed below $20M revenue) and **ACE-Step 1.5 / 1.5 XL** (MIT, fast, best for editing and fine-tuning, but with an audible "metallic shimmer"). For a commercial app, the cleanly licensed options are ACE-Step 1.5 (MIT), HeartMuLa (Apache 2.0), DiffRhythm 2 (Apache 2.0) and MiniMax Music 3 (community licence with conditions). Meta's chord- and melody-conditioned models (MusicGen, JASCO) are CC BY-NC, so they are non-commercial. No open model discloses licensed training data, except Muse, which trained on synthetic Suno output.

### Cited Findings
**YuE2 (M-A-P / HKUST and others)**
- Weights were published on 10 Sept 2026, according to the [RITS/NYU Shanghai article](https://rits.shanghai.nyu.edu/ai/yue2-matches-suno-v5-editable-score/). The [GitHub README](https://github.com/multimodal-art-projection/YuE) dates the technical report to 26 Sept 2026 and the arXiv paper to 29 Sept 2026. The model has about 3.6B parameters.
- Licence: code, the agent skill and the docs are Apache 2.0. Weights are **CC BY-NC 4.0 with an extra creator permission**: individuals, creators and musicians may use YuE2 and monetise the outputs, but **companies must contact the authors for a commercial licence** — [GitHub](https://github.com/multimodal-art-projection/YuE). YuE v1 (2025) was Apache 2.0 for both code and weights — [it-jim](https://www.it-jim.com/blog/best-open-source-ai-music-generator/).

**LeVo 2 / SongGeneration 2 (Tencent AI Lab)**
- The paper ("LeVo 2: Stable and Melodious Song Generation…") was posted on arXiv in June 2026 — [arXiv 2606.30642](https://arxiv.org/html/2606.30642v1).
- The licence is "License Terms of SongGeneration", a custom licence — [HF LICENSE](https://huggingface.co/spaces/tencent/SongGeneration/blob/4b156ad9479fc9a11d2223c0bfd1503646753ff5/LICENSE). Two sources describe it as academic, research and education use only, with **no commercial use**: [vllm-omni issue #3390](https://github.com/vllm-project/vllm-omni/issues/3390) and [it-jim](https://www.it-jim.com/blog/best-open-source-ai-music-generator/). Older HF README snapshots said MIT, and mirror cards say Apache 2.0. These look stale or unofficial and conflict with the above — [HF README snapshot](https://huggingface.co/tencent/SongGeneration/blob/0a227a599fb850ad37b9f26992deda71d1bbc2b3/README.md).
- In it-jim's May 2026 listening test, LeVo 2 had the "best overall audio quality", with "heavy preference optimization" and a maximum song length of 4 min 30 s — [it-jim](https://www.it-jim.com/blog/best-open-source-ai-music-generator/).

**MiniMax Music 3 (MiniMax)**
- The hosted API launched on 16 July 2026. Weights were published on Hugging Face on 13 Aug 2026 under the "MiniMax-Music3 Community License" (effective 6 Aug 2026) — [RITS](https://rits.shanghai.nyu.edu/ai/minimax-opens-music-3-0-weights-no-territorial-carve-out-this-time).
- Architecture, about 11.1B parameters in total: an 8B global LM initialised from Qwen3-8B, a 0.6B local LM over an 8-codebook RVQ, a 2.4B flow-matching module and a 123M Flow-VAE decoder. The repository is about 57.4 GB — [RITS](https://rits.shanghai.nyu.edu/ai/minimax-opens-music-3-0-weights-no-territorial-carve-out-this-time).
- Licence terms: free use, modification and distribution. Companies with yearly revenue above $20M need written authorisation. There is no territorial exclusion. The acceptable-use policy requires prominent disclosure that public content is AI-generated — [RITS](https://rits.shanghai.nyu.edu/ai/minimax-opens-music-3-0-weights-no-territorial-carve-out-this-time). it-jim adds that the licence "requires its name on the product UI" — [it-jim](https://www.it-jim.com/blog/best-open-source-ai-music-generator/). RITS did not mention an attribution clause, so this is unresolved.
- Training data is not specified — [RITS](https://rits.shanghai.nyu.edu/ai/minimax-opens-music-3-0-weights-no-territorial-carve-out-this-time).

**ACE-Step 1.5 / 1.5 XL (ACE Studio + StepFun)**
- Licence: MIT — [GitHub ACE-Step-1.5](https://github.com/ace-step/ACE-Step-1.5). ACE-Step v1 was Apache 2.0 — [it-jim](https://www.it-jim.com/blog/best-open-source-ai-music-generator/).
- Variants: the standard DiT is 2B (base, SFT, and turbo with 8 steps). **XL (4B DiT, about 9 GB in bf16) was released on 2026-04-02**. The planner LMs are Qwen3-based at 0.6B, 1.7B and 4B — [GitHub](https://github.com/ace-step/ACE-Step-1.5).
- The README has no statement about training data — [GitHub](https://github.com/ace-step/ACE-Step-1.5). A review site headline describes it as "MIT-licensed songs, undisclosed sources" — [themusic.tech](https://themusic.tech/company/ace-step).
- The authors claim quality "between Suno v4.5 and Suno v5", with no numeric benchmark on the README — [GitHub](https://github.com/ace-step/ACE-Step-1.5). it-jim's listening test heard an "audible metallic shimmer on vocals and instrumentals" and rated it "best for fine-tuning and editing" — [it-jim](https://www.it-jim.com/blog/best-open-source-ai-music-generator/).

**HeartMuLa (MuLa Labs)**
- Paper: arXiv 2601.10547 (January 2026). The family includes HeartMuLa (a lyric- and tag-conditioned LM), HeartCodec (12.5 Hz), HeartTranscriptor and HeartCLAP — [arXiv](https://arxiv.org/abs/2601.10547), [GitHub heartlib](https://github.com/HeartMuLa/heartlib).
- Code and weights are Apache 2.0. The recommended checkpoint is HeartMuLa-RL-oss-3B-20260123. A 7B version is described in the paper, but only 3B checkpoints are public — [GitHub](https://github.com/HeartMuLa/heartlib), [it-jim](https://www.it-jim.com/blog/best-open-source-ai-music-generator/). In it-jim's test it "sounded like generic pop across all three prompts". The repo also lists MuLaCover, a cover and remix model — [GitHub](https://github.com/HeartMuLa/heartlib).

**DiffRhythm 2 (ASLP-lab / Xiaomi)**
- Code and weights are Apache 2.0. The paper is arXiv 2510.22950 (Oct 2025) and the checkpoints are at HF ASLP-lab/DiffRhythm2 — [HF README](https://huggingface.co/ASLP-lab/DiffRhythm2/blob/main/README.md), [arXiv](https://arxiv.org/abs/2510.22950v1).
- In it-jim's test it had "artificial sound, unstable rhythm, weaker vocals" — [it-jim](https://www.it-jim.com/blog/best-open-source-ai-music-generator/). DiffRhythm v1 is also Apache 2.0 — [it-jim](https://www.it-jim.com/blog/best-open-source-ai-music-generator/).

**Other models**
- **SongBloom** (Tencent; arXiv 2506.07634). A HF mirror says the official GitHub and HF repos were deleted by the authors, and lists the licence as Apache-2.0 "as declared by the original distribution". This is unverified — [HF mirror rtikw/SongBloom](https://huggingface.co/rtikw/SongBloom), [arXiv](https://arxiv.org/html/2506.07634v5).
- **Muse**: MIT code, Apache 2.0 weights and MIT data. It is trained on 7,771 hours of **synthetic Suno V5 output**, which is a provenance risk — [it-jim](https://www.it-jim.com/blog/best-open-source-ai-music-generator/).
- **Khala (now "Shao")**: CC BY-NC 4.0 weights and unstable results — [it-jim](https://www.it-jim.com/blog/best-open-source-ai-music-generator/).
- **MusicGen (Meta)**: MIT code and **CC BY-NC 4.0 weights** — [it-jim](https://www.it-jim.com/blog/best-open-source-ai-music-generator/), [soundgen.ai](https://soundgen.ai/ai-music-models).
- **JASCO (Meta)**: MIT inference code and **non-commercial CC weights** — [JASCO model card](https://facebookresearch.github.io/audiocraft/model_cards/JASCO_MODEL_CARD.html), [Music Business Worldwide](https://www.musicbusinessworldwide.com/metas-new-generative-ai-model-can-take-chords-or-beats-and-turn-them-into-songs). A secondary claim says it was trained on about 16K hours of licensed music. This is unverified.
- **Stable Audio Open 1.0**: MIT code, Stability AI Community License weights, with commercial use allowed under $1M annual revenue — [it-jim](https://www.it-jim.com/blog/best-open-source-ai-music-generator/).
- **Stable Audio Open Small**: 341M parameters versus 1.1B for Open 1.0, released May 2025 — [TechCrunch](https://techcrunch.com/2025/05/14/stability-ai-releases-an-audio-generating-model-that-can-run-on-smartphones), [Stability AI](https://stability.ai/news/stability-ai-and-arm-release-stable-audio-open-small-enabling-real-world-deployment-for-on-device-audio-control).
- **"Stable Audio 3"** (Medium up to 380 s; small-sfx and small-music up to 120 s each): the weights are under the Stability AI Community License plus Gemma Terms, according to a third-party Swift wrapper — [arraypress/swift-stable-audio](https://github.com/arraypress/swift-stable-audio). I did not find an official Stability announcement in this pass, so its release date and details are unverified.
- **OpenAI Jukebox**: the repository was archived in April 2026 — [it-jim](https://www.it-jim.com/blog/best-open-source-ai-music-generator/).

### Inferences
- For a commercial iOS app, the shortlist is ACE-Step 1.5 (MIT), HeartMuLa (Apache 2.0), DiffRhythm 2 (Apache 2.0) and MiniMax Music 3 (if revenue stays below $20M and its attribution and disclosure terms are acceptable). YuE2, LeVo 2, MusicGen, JASCO and Khala are non-commercial for a company unless a separate licence is negotiated.
- A permissive licence on the weights does not clear the training data. ACE-Step, HeartMuLa, DiffRhythm and MiniMax do not disclose their datasets, and Muse is trained on Suno output. This is a legal and reputational risk independent of the licence text.

### Gaps
- Not covered in this pass: InspireMusic (Alibaba), MusicLDM, DiffRhythm+ and the MusicGen-Style licence. DiffRhythm+ and SongBloom licences are unconfirmed from primary sources.
- Not researched: the exact text of MiniMax's attribution requirement, and whether YuE2's "creator permission" covers an app that renders songs for end users.
- No training-data provenance statements were found for ACE-Step 1.5, HeartMuLa, DiffRhythm 2 or MiniMax Music 3.

## What conditioning do they accept (chords, melody, drums, tempo, key, lyrics, reference audio, editing), and how accurately do they follow it?

### Takeaway
Only two families take **explicit, time-aligned harmony and melody**: **YuE2**, through an editable ABC score (beats, key, chords, sections, vocal and instrumental melody), and **JASCO** / MusicGen-Chord / MusicGen-Melody (chords, drums, melody chroma; all non-commercial). **ACE-Step 1.5** takes BPM, key/scale, time signature, duration, structure-tagged lyrics, reference audio and repaint/cover/extract/"lego", but not chord sequences. LeVo 2, HeartMuLa, MiniMax and DiffRhythm 2 take lyrics plus text or style only. Published chord-following metrics are rare: JASCO reports Chord IOU of about 0.59–0.69.

### Cited Findings
- **YuE2**
  - Modes: "full" (an editable melody-and-chord plan), "melody" (a melody plan with free accompaniment, recommended for covers) and "off" (lyrics and style only) — [GitHub](https://github.com/multimodal-art-projection/YuE).
  - Users can supply their own ABC score. Zero-shot covers work by transcribing the source with SheetSage2 and re-rendering it, and agentic editing works by re-rendering an edited score — [GitHub](https://github.com/multimodal-art-projection/YuE).
  - The score encodes beats, downbeats, key, chords, section structure and separate vocal and instrumental melody voices, and the audio follows edits to it — [RITS](https://rits.shanghai.nyu.edu/ai/yue2-matches-suno-v5-editable-score/).
  - Cover CLEWS mAP is 0.647 with a full score versus 0.006 without one. **No chord-accuracy metric is published** — [RITS](https://rits.shanghai.nyu.edu/ai/yue2-matches-suno-v5-editable-score/), [GitHub](https://github.com/multimodal-art-projection/YuE).
- **ACE-Step 1.5**
  - Inputs: metadata control for duration, BPM, key/scale and time signature, and lyrics in 50+ languages with structure and style prompts.
  - Tasks: reference audio, cover, repaint/edit, track separation, multi-track generation and Vocal2BGM. Base and XL-base also support Extract, Lego and Complete.
  - Analysis tools: LRC timestamp generation and audio understanding (BPM, key, time signature, caption).
  - Training: LoRA training is supported.
  - All of the above — [GitHub](https://github.com/ace-step/ACE-Step-1.5).
  - The LM plans BPM, key, duration, structure tags and lyric placement — [it-jim](https://www.it-jim.com/blog/best-open-source-ai-music-generator/).
  - Fal exposes ACE-Step text-to-audio (tags, lyrics, duration) and an audio-to-audio endpoint — [fal](https://fal.ai/models/fal-ai/ace-step), [fal a2a](https://fal.ai/models/fal-ai/ace-step/audio-to-audio).
- **JASCO**
  - Takes a global text description plus time-aligned chords, drums and melody. Checkpoints come in chords+drums and chords+drums+melody variants — [model card](https://facebookresearch.github.io/audiocraft/model_cards/JASCO_MODEL_CARD.html), [arXiv 2406.10970](https://arxiv.org/pdf/2406.10970).
  - The 400M model has Chord IOU of 0.588 (chords-drums) and 0.689 (chords-drums-melody). Melody cosine similarity is about 0.42 with melody conditioning versus about 0.10 without. Without temporal controls, Chord IOU falls to about 0.07–0.10. The scores depend on the guidance settings (all: 1.75, text: 3.5) — [JASCO model card](https://facebookresearch.github.io/audiocraft/model_cards/JASCO_MODEL_CARD.html).
- **MusicGen-Chord**: a community Replicate model by sakemin that adds chord conditioning to MusicGen — [Replicate](https://replicate.com/sakemin/musicgen-chord/readme), [GitHub cog-musicgen-chord](https://www.github.com/sakemin/cog-musicgen-chord).
- **MiniMax Music 3**: a structured caption (global metadata, vocal details, arrangement including instrument entry and exit) plus lyrics with tags (Verse, Chorus, Bridge, Pre-Chorus, Hook, Intro, Outro). Reference audio, BPM and key are not mentioned — [RITS](https://rits.shanghai.nyu.edu/ai/minimax-opens-music-3-0-weights-no-territorial-carve-out-this-time).
- **HeartMuLa**: lyrics and tags, multilingual — [arXiv](https://arxiv.org/html/2601.10547v2).
- **DiffRhythm 2**: phoneme-based lyric conditioning — [it-jim](https://www.it-jim.com/blog/best-open-source-ai-music-generator/).
- **YuE v1**: segment-based text, lyrics and audio per section (about 14 sections of about 30 s) — [it-jim](https://www.it-jim.com/blog/best-open-source-ai-music-generator/).
- **LeVo 2**: lyrics, a prompt and optional audio prompts (audio-prompt runs need more VRAM) — [vllm-omni issue](https://github.com/vllm-project/vllm-omni/issues/3390), [it-jim](https://www.it-jim.com/blog/best-open-source-ai-music-generator/).

### Inferences
- To follow an app's exact chords and melody, the most direct route is to export the app's song as an ABC score and render it with YuE2. Its licence blocks company use without a deal, though.
- The commercially usable alternative is ACE-Step 1.5. The app can pass BPM, key, time signature, duration and structure-tagged lyrics, and use cover or reference-audio mode on a quick render of the app's own MIDI arrangement. Reference audio is the practical way to impose chords, but adherence is not measured.
- Time-aligned chord accuracy should be measured in-house, for example with a chord recogniser on the outputs, because no commercially licensed model publishes it.

### Gaps
- No published chord-accuracy or beat-alignment numbers were found for ACE-Step 1.5, LeVo 2, HeartMuLa, MiniMax Music 3 or DiffRhythm 2.
- Not checked: MusicGen-Melody chroma metrics, the conditioning in Stable Audio Open's audio-to-audio mode, and InspireMusic.

## Quality: sample rate, stereo, vocals, duration, artefacts, and comparisons with Suno and Udio

### Takeaway
Full-song models with vocals now reach 32–48 kHz stereo and 4.5–10 minutes. YuE2's best-of-8 slightly beats Suno v5 on one benchmark, but a single pass is below it. Independent listening (it-jim, May 2026) ranked LeVo 2 best and found shimmer artefacts in ACE-Step 1.5. Udio comparisons were not found.

### Cited Findings
- **YuE2**: 48 kHz stereo without quantisation — [GitHub](https://github.com/multimodal-art-projection/YuE).
  - WildSongBench (192 prompts):

    | Model | SongBench avg | Musicality | PER |
    |---|---|---|---|
    | YuE2 (best-of-8) | 6.9632 | 6.2666 | 9.79% |
    | Suno v5 | 6.8721 | 5.9918 | 8.10% |
    | YuE2 (single pass) | 6.7316 | 5.9075 | 8.44% |

  - MuLan text alignment: Suno v5 0.5428 versus YuE2 0.5068.
  - Source: [RITS](https://rits.shanghai.nyu.edu/ai/yue2-matches-suno-v5-editable-score/). These are authors' numbers.
- **ACE-Step 1.5**: 10 s to 10 min (600 s) per song and up to 8 songs per batch — [GitHub](https://github.com/ace-step/ACE-Step-1.5). An MLX conversion outputs 48 kHz stereo — [HF shanleiguang/ace-step-1.5-mlx-8bit](https://huggingface.co/shanleiguang/ace-step-1.5-mlx-8bit). It has a metallic shimmer on vocals and instruments — [it-jim](https://www.it-jim.com/blog/best-open-source-ai-music-generator/).
- **MiniMax Music 3**: 32 kHz, 16-bit stereo WAV; the hosted API outputs 44.1 kHz MP3. It targets five-minute songs, with a 9,000-frame ceiling at 25 fps (about 6 min). No MOS or listening tests are published — [RITS](https://rits.shanghai.nyu.edu/ai/minimax-opens-music-3-0-weights-no-territorial-carve-out-this-time).
- **HeartMuLa**: long-form songs up to 6 minutes — [arXiv](https://arxiv.org/html/2601.10547v2).
- **LeVo 2**: maximum 4 min 30 s, and best audio in it-jim's test — [it-jim](https://www.it-jim.com/blog/best-open-source-ai-music-generator/).
- **MusicGen** (MLX port): 32 kHz mono — [HF jasonvassallo/mlx-audio-generate](https://huggingface.co/jasonvassallo/mlx-audio-generate).
- **Stable Audio**: Open 1.0 is up to 47 s and Open Small up to 12 s — [swift-stable-audio](https://github.com/arraypress/swift-stable-audio). Open Small produces up to 11 s on a phone — [TechCrunch](https://techcrunch.com/2025/05/14/stability-ai-releases-an-audio-generating-model-that-can-run-on-smartphones).

### Inferences
- Stable Audio Open (Small) and MusicGen produce short clips, or mono in MusicGen's case. They suit loops or stems, not full realistic songs with vocals.
- ACE-Step 1.5's shimmer may matter for a "studio sound" product. LeVo 2 and YuE2 sound better but are non-commercial.

### Gaps
- No independent comparisons against Udio were found.
- There is no independent MOS for MiniMax Music 3 or HeartMuLa.
- I did not get the LeVo 2 paper's own scores versus Suno.

## Inference cost: VRAM, GPU seconds per minute of audio, dollars per song, and hosted endpoints

### Takeaway
Self-hosting is cheap per song. ACE-Step 1.5 renders a full song in under 2 s on an A100, which is a fraction of a cent. YuE2 takes about 71 s on an RTX 4090 for 3.6 min, about one cent. MiniMax Music 3 needs 24 GB or more and has no published speed. The hosted ACE-Step on Fal costs $0.0002 per second of audio, about $0.04 for a 3-minute song. MiniMax's own API is $0.15 per song.

### Cited Findings
- **ACE-Step 1.5 VRAM tiers** — [GitHub](https://github.com/ace-step/ACE-Step-1.5):

  | VRAM | Recommended setup |
  |---|---|
  | ≤6 GB | DiT-only 2B turbo, INT8, CPU offload |
  | 6–8 GB | 2B turbo + 0.6B LM |
  | 8–16 GB | 2B turbo/SFT + 0.6B or 1.7B LM (vLLM) |
  | 16–20 GB | 2B SFT or XL turbo + 1.7B LM |
  | 20–24 GB | XL with no offload |
  | ≥24 GB | XL SFT + 4B LM |

  - XL needs ≥12 GB with offload and quantisation, or ≥20 GB without — [GitHub](https://github.com/ace-step/ACE-Step-1.5).
- **ACE-Step 1.5 speed**: under 2 s per full song on an A100 (0.5–10 s depending on think mode and steps), and under 10 s on an RTX 3090 — [GitHub](https://github.com/ace-step/ACE-Step-1.5). These are the authors' figures.
- **YuE2**: 3.6-minute song in 71 s on an RTX 4090. Peak use is about 11.18 GiB, but the stated requirement is a 24 GB BF16 GPU on Linux — [RITS](https://rits.shanghai.nyu.edu/ai/yue2-matches-suno-v5-editable-score/), [GitHub](https://github.com/multimodal-art-projection/YuE).
- **YuE v1**: about 12× slower than realtime on an RTX 4090 — [it-jim](https://www.it-jim.com/blog/best-open-source-ai-music-generator/).
- **DiffRhythm v1**: RTF 0.034 on an RTX 4090 (about 28× realtime) — [it-jim](https://www.it-jim.com/blog/best-open-source-ai-music-generator/).
- **LeVo / SongGeneration VRAM** (without / with audio prompt): base 10/16 GB, base-full 12/18 GB, large and v2-large 22/28 GB — [vllm-omni issue](https://github.com/vllm-project/vllm-omni/issues/3390), [it-jim](https://www.it-jim.com/blog/best-open-source-ai-music-generator/).
- **MiniMax Music 3 VRAM**: ≥24 GB at full precision, about 22 GB with CPU offload, and as low as 8 GB with layer-by-layer streaming. The reference implementation splits work across two CUDA GPUs. No speed is published — [RITS](https://rits.shanghai.nyu.edu/ai/minimax-opens-music-3-0-weights-no-territorial-carve-out-this-time).
- **MiniMax hosted API**: $0.15 per generation of up to 5 minutes, limited to 120 requests per minute — [RITS](https://rits.shanghai.nyu.edu/ai/minimax-opens-music-3-0-weights-no-territorial-carve-out-this-time).
- **Fal ACE-Step**: $0.0002 per second of audio ($1 buys 5,000 s), with WAV output. Text-to-audio and audio-to-audio share the rate. The page does not say whether this is v1 or 1.5 — [fal](https://fal.ai/models/fal-ai/ace-step). An older gist lists $0.005/s, which looks stale — [gist](https://gist.github.com/azer/6e8ffa228cb5d6f5807cd4d895b191a4).
- **Replicate MusicGen**: about $0.05 per run (about 30 s clips), from a secondary source — [soundgen.ai](https://soundgen.ai/ai-music-models). Venice.ai lists an ACE-Step 1.5 API — [Venice](https://cdn.venice.ai/models/ace-step-15).
- **RunPod rental rates**: per-second billing; listed prices vary by page and tier — [RunPod pricing](https://www.runpod.io/pricing), [Northflank comparison](https://northflank.com/blog/runpod-gpu-pricing):

  | GPU | Price per hour |
  |---|---|
  | H100 | $2.69–4.39 |
  | A100 SXM | $1.39–2.19 |
  | RTX 4090 | $0.34 (community) – $0.69 (secure) |
  | L4 | $0.39–0.43 |

### Inferences
These are my own estimates, not sourced figures:
- **ACE-Step 1.5 on an A100**: about 2–10 s per song at about $2/hr gives roughly **$0.001–0.006 per song** of GPU time.
- **YuE2 on an RTX 4090**: about 71 s at $0.34–0.69/hr gives about **$0.007–0.014 per 3.6-minute song**, which is about 20 s of GPU per minute of audio.
- **Fal ACE-Step**: a 3-minute song costs **about $0.036**.
- **Idle cost dominates**: with per-second billing on serverless GPUs, cold starts and model loading (MiniMax's 57 GB repository, ACE-Step XL at about 9 GB plus the LM) will matter more than generation time. That favours serverless platforms with warm pools, or a hosted endpoint at low volume.

### Gaps
- No primary Replicate or Fal price pages for YuE2, LeVo 2, HeartMuLa or MiniMax Music 3.
- No measured L4 or H100 timings for any model.
- Not checked: Modal, Lambda and Railway GPU pricing or availability.
- ACE-Step speed claims are not independently verified, and its sample rate is not stated in the README (48 kHz comes from the MLX port).

## On-device: can any of them run on an iPhone?

### Takeaway
Yes, with caveats. **Stable Audio Open Small** (341M parameters) generates about 11 s of audio in under 8 s on Arm phones (vendor figures). **ACE-Step 1.5 turbo** has community MLX and MLX-Swift ports. At least one App Store app claims to run it locally on a phone, but memory is tight and there are no independent iPhone benchmarks. MLX, not Core ML, is the practical route today.

### Cited Findings
- **Stable Audio Open Small**: under 8 s for up to 11 s of audio on a smartphone, according to Stability — [TechCrunch](https://techcrunch.com/2025/05/14/stability-ai-releases-an-audio-generating-model-that-can-run-on-smartphones), [Stability AI](https://stability.ai/news/stability-ai-and-arm-release-stable-audio-open-small-enabling-real-world-deployment-for-on-device-audio-control). Arm's demo generated 10 s in about 7 s — [Arm](https://developer.arm.com/community/arm-community-blogs/b/ai-blog/posts/audio-generation-arm-cpus-stable-audio-open-small-kleidiai).
- **Stable Audio Open Small benchmarks** (Google and Arm, single thread): 10 s → 4.3 s on a MacBook M4, and 14 s → 6.6 s on an Arm SME2 Android device — [Google Developers Blog](https://developers.googleblog.com/en/accelerating-on-device-ai-a-look-at-arm-and-google-ai-edge-optimization/). These are vendor numbers.
- **ACE-Step 1.5 MLX 8-bit weights**: aimed at Apple silicon and iOS, 8 diffusion steps, 48 kHz stereo. The core files are enough for instrumentals; the LM is needed for vocals — [HF](https://huggingface.co/shanleiguang/ace-step-1.5-mlx-8bit). There is an MLX Swift port of ACE-Step 1.5 turbo (MIT) — [arraypress/swift-music-generation](https://github.com/arraypress/swift-music-generation).
- **Song Forge**: runs ACE-Step locally and is listed as live on the App Store and Google Play — [GitHub nicedreamzapp/song-forge](https://github.com/nicedreamzapp/song-forge). This is unverified whether it runs fully on the phone or on a paired Mac.
- **Memory pressure on Macs**: a project cut ACE-Step 1.5's peak memory from about 45 GB to about 15 GB on Apple Silicon — [tamoco-mocomoco/local-musicgen](https://github.com/tamoco-mocomoco/local-musicgen). Another port targets MPS/Metal plus MLX — [clockworksquirrel/ace-step-apple-silicon](https://github.com/clockworksquirrel/ace-step-apple-silicon).
- **MusicGen via MLX**: small, medium and large at 32 kHz mono — [HF mlx-audio-generate](https://huggingface.co/jasonvassallo/mlx-audio-generate). On an M1 Mac it took about a minute for 9 s of audio (2024) — [Nat Taylor](https://nattaylor.com/blog/2024/musicgen-via-mlx/). Its weights are non-commercial.
- **"Stable Audio 3" via MLX on iOS 26+**: peak Mac memory was about 1.94 GB for 10 s with small-sfx and about 4.25 GB with medium. On an M3 Max, 10 s took about 1.86 s with small-sfx and 2.2–5.85 s with medium. No iPhone timings are given. Open Small and Open 1.0 are marked "cloud/reference only" in this wrapper — [arraypress/swift-stable-audio](https://github.com/arraypress/swift-stable-audio).

### Inferences
- **Feasible on device today**: short instrumental loops or stems (Stable Audio Open Small or a small "Stable Audio 3" variant), and possibly ACE-Step 1.5 turbo instrumentals (DiT only, 8-bit) on 8 GB-RAM iPhones.
- **Not realistic on device**: full vocal songs that need the LM. The LM and the memory needed make that a server job.
- **Licence differences**: Stable Audio weights carry the Stability Community License ($1M revenue cap). ACE-Step's MIT licence is simpler.

### Gaps
- No independent iPhone benchmarks (seconds, peak RAM, thermals) for ACE-Step 1.5 or Stable Audio on iPhone 16/17-class devices.
- No Core ML conversions found for the full-song models.
- The "Core AI" (iOS 27) path is mentioned only by a third-party repository and is unverified.
