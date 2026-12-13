# Hybrid symbolic-to-audio pipelines: turning exact MIDI/chords/structure into studio-sounding audio (as of Dec 2026)

Scope note: about 17 search/fetch calls. Primary sources (arXiv papers, vendor docs/blogs) are preferred. Where only resellers or blogs were found, this is flagged. Dates are given for older facts. Statements in "Inferences" are the researcher's reasoning, not sourced facts.

## 1. Per-instrument / multi-instrument MIDI-to-audio neural synthesis: what exists and how realistic is it vs sample libraries?

### Takeaway
Pure "MIDI in → realistic audio out" neural synthesis is still mostly research-grade for open models. Papers beat older neural baselines, but in listening tests they stay well below real recordings. The only commercially shipped, note-exact neural instruments found are cloud-rendered monophonic solo instruments, such as ACE Studio's AI violin/cello/sax/trumpet. Piano is the strongest open-research case (MIDI-VALLE). For an app that already owns exact MIDI, the most practical "neural" step today is a hybrid: render with good samples, then apply generative refinement or full-song re-rendering. A neural instrument does not replace a whole sampler.

### Cited Findings
- **Spectrogram Diffusion (Hawthorne et al., Google Magenta, 2022).** A Transformer maps MIDI note events to spectrograms, a diffusion-trained decoder refines them, and a GAN inverter produces audio. It handles arbitrary combinations of instruments in near-real time, and its code and pretrained models are public — [arXiv 2206.05408](https://arxiv.org/abs/2206.05408)
- Spectrogram Diffusion and MIDI-DDSP are both supervised and depend on paired MIDI–audio data. CoSaRef's authors say this "limits timbre diversity" — [CoSaRef, arXiv 2410.16785v2](https://arxiv.org/html/2410.16785v2)
- **CoSaRef (Take et al.; v1 Oct 2024, v2 June 2025, "work in progress").** It is a hybrid. A concatenative sampler first renders the MIDI with NSynth one-shots. A text-to-audio latent diffusion model (Stable Audio Open) then refines the audio with SDEdit or ZETA (DDPM inversion). It needs no MIDI-annotated audio for training. Timbre is controlled by choosing the samples and editing the MIDI, much like a DAW — [arXiv 2410.16785](https://arxiv.org/html/2410.16785v2)
  - Realism (FAD vs URMP, lower is better): plain concatenation 0.712; MIDI-DDSP 0.526; pretrained ZETA refinement 0.380; URMP-tuned SDEdit 0.235 — [same](https://arxiv.org/html/2410.16785v2)
  - MOS realism (5-point): concatenation 2.53, CoSaRef-SDEdit 2.57, CoSaRef-ZETA 2.84, MIDI-DDSP 3.27, real recordings 3.99. Only the ZETA gain over concatenation was significant (p=0.035). In a separate A/B test (434 responses), listeners preferred URMP-tuned CoSaRef-SDEdit over MIDI-DDSP (p=0.009) — [same](https://arxiv.org/html/2410.16785v2)
  - Note fidelity (MT3 transcription F1): concatenation 0.325; pretrained ZETA 0.375; URMP-tuned SDEdit 0.412; MIDI-DDSP 0.323. Fine-tuning on multiple datasets dropped F1 to 0.256–0.281, which the authors attribute to overfitting — [same](https://arxiv.org/html/2410.16785v2)
  - Limits: monophonic tracks only (polyphony is future work), 200–250 diffusion steps, chunks of up to about 47 s, and real-time use is not addressed — [same](https://arxiv.org/html/2410.16785v2)
- **MIDI-VALLE (ISMIR 2025, arXiv 2507.08530).** It adapts the VALL-E TTS approach into a codec language model for expressive piano. MIDI and audio are both encoded as tokens, and the model is conditioned on a reference performance (audio plus its MIDI). It reports over 75% lower FAD than a state-of-the-art baseline on ATEPP and Maestro, and won a listening test 202 votes to 58. Code and weights are public under CC BY 4.0 — [arXiv 2507.08530](https://arxiv.org/html/2507.08530v1)
  - Per the ISMIR review note, it is mainly classical piano, weak on jazz and generalization, and was not compared against Pianoteq — [ISMIR 2025 poster page](https://ismir2025program.ismir.net/poster_208.html)
- **TokenSynth (Feb 2025, arXiv 2502.08939).** A decoder-only transformer generates audio-codec tokens from MIDI tokens plus a CLAP embedding. It supports instrument cloning, text-to-instrument and timbre manipulation without fine-tuning. Code and weights are public — [arXiv 2502.08939](https://arxiv.org/pdf/2502.08939)
- **ACE Studio AI instruments (commercial).** The AI violin entered beta in May 2025, from about $16.58 per month. The founder says it is a neural-net model deployed server-side rather than a sample library, and that it produces a convincing performance from MIDI alone. The family includes viola, cello, sax, trumpet and duduk. ACE Studio 2.0 (Dec 2025) expanded the lineup — [KVR news](https://www.kvraudio.com/news/ace-studio-introduces-ai-violin-63897); [Mixdown](https://mixdownmag.com.au/news/ace-studio-2-0-expands-ai-music-production-with-new-voices-instruments-and-generative-tools/)
  - On realism: a KVR forum user challenged the launch demo for comparing against a weak sampled violin, and the founder acknowledged "we should've organized the video in a better way" — [KVR forum](https://www.kvraudio.com/forum/viewtopic.php?p=9083778)
  - Sound On Sound notes the selection focuses on non-chordal instruments (violin, cello, trumpet, sax) — [SOS review](https://www.soundonsound.com/reviews/ace-studio-2)
- MIDI-DDSP and Deep Performer appear in the 2025 literature only as baselines or citations. MIDI-DDSP is the "state-of-the-art controllable baseline" that CoSaRef beats on realism with URMP tuning — [CoSaRef](https://arxiv.org/html/2410.16785v2)

### Inferences
- Neural solo instruments (strings, winds, brass) are where neural synthesis clearly beats sample libraries for "realism per MB", because legato and transitions are the hard part for samples. ACE Studio's choice to ship monophonic expressive instruments matches this.
- For drums, piano, pads and guitars, a good multisample library plus humanization is still likely as good as or better than open neural MIDI-synths, with perfect note fidelity. The app's "90s console" sound most likely comes from small or low-velocity-layer sample sets and missing mix/space processing, not from the sampling paradigm itself.
- CoSaRef's design (sampler render, then diffusion refinement at moderate strength) is the research blueprint for "keep the notes, gain realism." Note fidelity can rise slightly at mild refinement strengths, but it collapses if the model is over-tuned or the strength is too high.

### Gaps
- No public 2025–2026 polyphonic, multi-instrument, open MIDI-to-audio model was found that clearly reaches studio realism. A newer Magenta follow-up was not found.
- Native Instruments and Sony research on neural instruments: no primary sources found in this pass (unverified).
- No independent blind test was found comparing ACE Studio instruments against top sample libraries (e.g. Spitfire, Audio Modeling SWAM).

## 2. Conditioning a full-song generator on the app's symbolic content (chords, melody, drums, structure)

### Takeaway
Open models can take chords, drums and melody as time-aligned controls (JASCO, MusiConGen, Coco-Mulla, MuseControlLite), but the adherence metrics are moderate. For example, JASCO's chord IoU is around 0.59, and melody similarity is around 0.42 even in the melody variant. These are "approximately follows" numbers, not note-exact. The strongest practical route in 2026 is audio-conditioned editing or "cover" of a rough render using ACE-Step 1.5 (open; cover, repaint, lego/add-track) or commercial cover features (Suno Cover/Studio, Stable Audio 2.5 audio-to-audio). Structure can be pinned with section-level plans (ElevenLabs composition plans, ACE-Step's LM planner) and by generating section by section.

### Cited Findings
- **Meta JASCO (ISMIR 2024, arXiv 2406.10970).** A flow-matching text-to-music model with local controls (chords, drums as audio, melody) plus a global text prompt. Quality is "comparable to baselines" while it allows "significantly better and more versatile controls." There are 400M and 1B checkpoints, in chords+drums and chords+drums+melody variants — [arXiv](https://arxiv.org/abs/2406.10970); [model card](https://facebookresearch.github.io/audiocraft/model_cards/JASCO_MODEL_CARD.html)
  - Model card: melody similarity is about 0.42 for the 400M melody model, against about 0.10 for chords+drums. With temporal controls dropped it is about 0.09–0.10. Chord IoU is about 0.59. The numbers differ slightly between card versions — [JASCO model card](https://facebookresearch.github.io/audiocraft/model_cards/JASCO_MODEL_CARD.html)
- **MusicGen-Melody** conditions on a 12-pitch-class chromagram, and a later paper describes it as limited to a monophonic melody condition — [arXiv 2410.05151](https://arxiv.org/html/2410.05151v2)
- **Music ControlNet** uses a one-hot 12-pitch-class chromagram that "cannot accurately capture pitch changes across multiple octaves" and struggles with multi-track melody. MusiConGen states Music ControlNet "does not deal with chord conditions" — [arXiv 2410.05151](https://arxiv.org/html/2410.05151v2); [MusiConGen arXiv 2407.15060](https://arxiv.org/html/2407.15060)
- **Coco-Mulla** fine-tunes the 3.3B MusicGen with a LLaMA-adapter for chord and rhythm control. Rhythm control takes drum codec tokens from a reference drum audio, so it needs audio, not MIDI, for drums — [arXiv 2310.17162](https://arxiv.org/html/2310.17162v3)
- **MusiConGen** adds chord and rhythm control on top of MusicGen and reports better alignment with conditions than the base MusicGen — [arXiv 2407.15060](https://arxiv.org/html/2407.15060)
- **MuseControlLite (2025)** reports 4.5% better melody accuracy than ControlNet-based approaches. Rotary embeddings raised control accuracy from 56.6% to 61.1% — [arXiv 2506.18729](https://arxiv.org/html/2506.18729v2)
- **ACE-Step 1.5 (arXiv 2602.00744, early 2026).** A Qwen-based LM planner emits BPM, key, duration and structure as YAML. A DiT of about 2B parameters renders audio through a 1D VAE at 48 kHz stereo. Speed: under 2 s per full song on an A100, under 10 s on an RTX 3090; the distilled 8-step DiT makes a 240 s track in about 1 s on an A100. It runs locally in under 4 GB VRAM. Editing tasks are cover, repaint, track extraction, layering (adding instruments) and completion. There is no explicit chord, melody or MIDI input; cover keeps the "melodic skeleton" through quantized latents. In Music Arena blind tests it ranks between Suno v4.5 and Suno v5 — [arXiv 2602.00744](https://arxiv.org/html/2602.00744v1)
  - Diffusers exposes the tasks "repaint" (regenerate a section, keep the rest), "lego" (generate a specific track from the audio context), "cover", "extract", "complete" and "text2music" — [Diffusers docs](https://huggingface.co/docs/diffusers/v0.39.0/api/pipelines/ace_step)
  - The XL series (4B DiT; xl-base, xl-sft, xl-turbo) was announced on 2026-04-02 — [GitHub ACE-Step-1.5](https://github.com/ACE-Step/ACE-Step-1.5)
- **Suno Studio 2.0 (Aug 13, 2026).** "MIDI clips can also be used as a prompt for new audio generations." Users can import, record and edit MIDI. Multitrack and stem export is 32-bit/48 kHz, unlimited for Premier. No public API is described; the page lists "MCP" and "Bridge (beta)" without details — [Suno blog](https://suno.com/blog/studio-2)
  - Release note of Sep 17, 2026: MIDI transcription is "faster, more musical context, more accurate to the original" — [Suno release note](https://suno.com/release-notes/studio-improved-midi)
  - "Get MIDI" from a stem costs 10 credits — [Suno help](https://help.suno.com/en/articles/13925249)
  - Third-party caution: exported MIDI is a transcription and may contain wrong notes or phantom chords — [community guide](https://steven-ahfu.github.io/suno-to-ableton/suno-export)
- **Suno Cover.** It is described as keeping the melody while changing style. Guides warn it "may interpret your source rather than reproduce every chord, bar, syllable or timing decision exactly," and recommend checking verses and choruses for harmonic drift. Upload length is up to 60 s on Basic and 8 min on Pro/Premier — [jackrighteous v5.5 guide (third-party)](https://jackrighteous.com/de-us/blogs/guides-using-suno-ai-music-creation/suno-v5-review-training-guide); [Suno chord guide (third-party)](https://sunowatermark.com/blog/suno-chord-progression/)
  - Suno has no official public API. sunoapi.org is an unofficial third-party wrapper with an "upload and cover" endpoint; it should not be relied on in production (ToS and legal risk) — [docs.sunoapi.org](https://docs.sunoapi.org/suno-api/upload-and-cover-audio)
- **Stable Audio 2.5 (Stability AI).** It offers text-to-audio, audio-to-audio and inpainting, through the Stability API and partners (fal, Replicate, ComfyUI). Stability claims inference under 2 s on a GPU — [Stability news](https://stability.ai/news/stability-ai-introduces-stable-audio-25-the-first-audio-model-built-for-enterprise-sound-production-at-scale)
  - Reseller prices: fal inpaint $0.20 per generation; Cut.Pro $0.54; EmpirioLabs $0.68. No official per-call price was found — [fal](https://fal.ai/models/fal-ai/stable-audio-25/inpaint/llms.txt); [cut.pro](https://cut.pro/en/models/stability/stable-audio-25-inpaint); [empiriolabs](https://empiriolabs.ai/models/stable-audio-2-5)
- **ElevenLabs Eleven Music API.** It accepts a `composition_plan` with named sections, each with styles, duration (3 s to 2 min) and lyrics. Tracks run 3 s to 10 min. Creating a plan via `/v1/music/plan` costs no credits. A paid plan is required. Music v2 launched around May 2026 with section-level editing (secondary source). It takes no MIDI or chord input — [ElevenLabs composition plans docs](https://elevenlabs.io/docs/eleven-api/guides/how-to/music/composition-plans); [mer.vin (secondary)](https://mer.vin/2026/05/elevenlabs-music-v2-genre-switching-ai-songs-with-section-level-editing/)
- **Adjacent 2026 research:** S2Accompanist (arXiv 2605.17414) distills lead-sheet features into a diffusion accompaniment model's latent space. Stemphonic (arXiv 2602.09891) does all-at-once multi-stem generation — [S2Accompanist](https://arxiv.org/pdf/2605.17414); [Stemphonic](https://arxiv.org/pdf/2602.09891)

### Inferences
- The control signal most likely to survive is the app's own rough audio render, not symbolic tokens. Every strong 2026 system (ACE-Step cover/repaint/lego, Suno Cover/Studio, Stable Audio audio-to-audio) takes audio. So the app's sample-synth render becomes the conditioning input, and its quality matters less than its harmonic and rhythmic clarity.
- Expected failure modes, from the metrics and guides above: chord substitution or drift (IoU around 0.6 means roughly 40% chord-frame mismatch), melody simplification or octave errors (chroma conditioning), loss of exact drum patterns (fills and ghost notes reinterpreted), tempo/beat-grid micro-drift in long generations, and loss of section boundaries in single-shot long generation. Mitigations: generate per section with a fixed BPM, use repaint only on bad sections, keep the drum stem from the app's own render, and run beat/chord tracking on the output to auto-reject takes.
- A useful hybrid is ACE-Step "lego" or layering. Keep the app's exact drums and bass (sample-rendered and humanized), then let the model add realistic pads, guitars or strings on top. The exact parts anchor harmony and timing, and the neural layer adds "studio" texture.

### Gaps
- No published chord-accuracy or tempo-drift benchmark for Suno Cover, Suno Studio MIDI-prompting, Udio or ACE-Step cover was found. Fidelity claims are anecdotal.
- Udio remix and SongBloom were not covered in this pass (not verified).
- Official Stability AI API price per call for audio-to-audio: not found.
- ACE-Step weights license: not stated in the paper. Check the GitHub/HF repo (believed to be Apache-2.0 but unverified here).

## 3. Timbre transfer (DDSP, RAVE, Neutone, Tone Transfer): realism limits

### Takeaway
DDSP and RAVE are real-time and lightweight, but they are confined to monophonic or harmonic sources and lose pitch and loudness accuracy between very different timbres. They are creative effects, not a route to "recording-quality" full arrangements.

### Cited Findings
- DDSP-style models do real-time timbre transfer but "remain constrained by their application to monophonic and harmonic instruments." RAVE has latency issues and weaker pitch and loudness preservation. BRAVE (2025) improves pitch and loudness replication with low latency — [arXiv 2503.11562](https://arxiv.org/html/2503.11562v2)
- RAVE struggles between instruments with very different timbres: pitch instability, inaccurate timbre reproduction and "severe degradation in sound quality" — [Hosei Univ. thesis (PDF)](https://www.slp.k.hosei.ac.jp/~itou/doc/2024/23T0010.pdf)
- Noisy training data can make RAVE simply reconstruct the input rather than transfer it convincingly — [CCRMA 220C project](https://ccrma.stanford.edu/~nshaheed/220c_sp25)
- In the Neutone ecosystem, only DDSP and RAVE have "seen practical use due to their training stability, real-time efficiency" — [APSIPA 2025 paper](https://webdev.apsipa.org/proceedings/2025/papers/APSIPA2025_P071.pdf)

### Inferences
- For an iOS app, DDSP/RAVE models could run on-device (CoreML) as a "make the lead sound more like a real flute/sax" effect on monophonic lines. They will not fix chords, drums or mixing.

### Gaps
- No standardized realism benchmark comparing DDSP, RAVE and Neutone models was found.

## 4. Cheaper intermediate step: humanization (expressive performance rendering) and neural mixing/mastering

### Takeaway
A large part of the "90s console" impression comes from quantized, flat-velocity MIDI and an unmixed sum of dry samples. Expressive-performance models and auto-mix/master can be added without any generative audio model. This keeps 100% note fidelity and is cheap, and it should be step one before any generative re-rendering.

### Cited Findings
- **Pianist Transformer (arXiv 2512.02652, Dec 2025):** self-supervised pre-training on unlabeled MIDI with a unified score/performance tokenization — [arXiv](https://arxiv.org/abs/2512.02652)
- **SyMuPe / PianoFlow (ACM MM '25, arXiv 2511.03425):** a flow-matching performance renderer with text/emotion control. It reports quality "comparable to human-recorded and transcribed MIDI" — [arXiv](https://arxiv.org/html/2511.03425v1)
- **Peransformer (arXiv 2510.10175):** low-information expressive performance rendering with a score-aware discriminator, trained on ASAP — [arXiv](https://arxiv.org/html/2510.10175v1)
- These are mostly piano. No packaged multi-instrument humanization tool was found — [search summary; papers above]
- **Logic Pro Session Players** (Apple's product architecture). Keyboard and Bass players read the global Chord track or region chords; editing chords updates their performances. With no chords, they play the tonic of the key. The Drummer can follow the chord rhythm and other tracks. Bass and Keyboard players ship with Studio Bass and Studio Piano (sampled) instruments — [Apple Logic Pro guide (Mac)](https://support.apple.com/en-lamr/guide/logicpro/lgcp70dd5af3/mac); [Logic Pro for iPad guide](https://support.apple.com/guide/logicpro-ipad/lpip4222465c/ipados)
- **Neural mixing:** Diff-MST (ISMIR 2024) combines a differentiable mixing console, a transformer controller and a style loss. It takes raw tracks plus a reference mix and predicts per-track gain, EQ and other parameters. Code is on GitHub (sai-soum/diff-mst). A 2025 follow-up adds group level balancing, and a Mar 2026 paper (arXiv 2603.15995) uses a transformer+GRU automixer — [Diff-MST arXiv 2407.08889](https://arxiv.org/html/2407.08889v1); [Shi et al. 2025](https://joshreiss.github.io/documents/2025/Shi2025scalable.pdf); [arXiv 2603.15995](https://arxiv.org/html/2603.15995)
- **Automatic Music Mixing using a Generative Model of Effect Embeddings** (Nov 2025) — [HF papers 2511.08040](https://huggingface.co/papers/2511.08040.md)
- **iZotope Ozone Master Assistant** builds an editable mastering chain. A secondhand blind test ranked Ozone's one-click master last among the tools tested (unverified) — [iZotope](https://www.izotope.com/en/learn/ai-mastering); [Future Proof Music School (secondary)](https://futureproofmusicschool.com/blog/best-ai-tools-for-mixing-and-mastering)
- RoEx offers AI mixing/mastering as an API (per lalal.ai). No public LANDR or Ozone API was confirmed — [lalal.ai blog](https://lalal.ai/blog/best-ai-mixing-mastering-tools)

### Inferences
- The Logic Session Players pattern (chord track → rule- or ML-driven player that generates MIDI → high-quality sampled instrument) is exactly the app's current architecture done well. It shows that "studio sound with full musical control" is achievable without generative audio if the sample sets, performance generation and mix are good.
- A deterministic mix chain (per-instrument EQ/compression presets, bus glue, convolution reverb with real IR spaces, a loudness-normalized limiter) gets much of the gain. Diff-MST-style parameter prediction can then tune it against a genre reference track.

### Gaps
- No standardized evaluation of humanization models on non-piano instruments (drums, bass, guitar strumming) was found.
- LANDR API availability and pricing as of Dec 2026: not confirmed.

## 5. Real products using hybrids (2025–2026) and how they are built; recommended pipelines for a SwiftUI iOS app with a server

### Takeaway
Shipping products split into three families. (a) Symbolic-first with high-quality instruments: Logic Session Players, and ACE Studio with server-side neural solo instruments. (b) Audio-generative with MIDI as an import or export side channel: Suno Studio 2.0 accepts MIDI as a prompt and exports transcribed MIDI and stems. (c) Section-planned generators: ElevenLabs composition plans, ACE-Step's LM planner. None offers note-exact rendering of arbitrary user MIDI as a full production via public API. So the app should keep its symbolic engine as the source of truth and use generative audio for re-rendering or layering, with automatic verification.

### Cited Findings
- Logic Pro Session Players: chord-track-driven MIDI performers plus sampled instruments — [Apple guide](https://support.apple.com/en-lamr/guide/logicpro/lgcp70dd5af3/mac)
- ACE Studio: neural instruments run server-side, driven by MIDI, as subscription cloud rendering — [KVR forum, founder statement](https://www.kvraudio.com/forum/viewtopic.php?p=9083778)
- Suno Studio 2.0: MIDI-as-prompt; audio-to-MIDI (10 credits); 48 kHz stems; Premier-only; no documented public API — [Suno blog](https://suno.com/blog/studio-2); [Suno help](https://help.suno.com/en/articles/13925249)
- ACE-Step 1.5: open, under 4 GB VRAM, about 1–10 s per full song depending on GPU and variant, with cover/repaint/lego — [arXiv 2602.00744](https://arxiv.org/html/2602.00744v1); [Diffusers](https://huggingface.co/docs/diffusers/v0.39.0/api/pipelines/ace_step)
- Stable Audio 2.5 audio-to-audio and inpaint via API at about $0.20–0.68 per call through resellers — [fal](https://fal.ai/models/fal-ai/stable-audio-25/audio-to-audio/llms.txt); [empiriolabs](https://empiriolabs.ai/models/stable-audio-2-5)
- ElevenLabs Music API with section composition plans — [ElevenLabs docs](https://elevenlabs.io/docs/eleven-api/guides/how-to/music/composition-plans)

### Inferences (recommended pipelines; latency and cost are rough estimates by the researcher, not quoted figures unless cited)

**Pipeline A — "Exact and studio" (no generative audio; on-device and offline).** MIDI → humanization (rule-based groove templates now; later a small performance-rendering model on the server, or CoreML for timing and velocity) → high-quality multisampled instruments (more velocity layers and round-robins, real drum multitracks, sampled bass and keys; licensed packs streamed from the server) → deterministic mix template per genre (EQ, compression, bus glue, convolution reverb) → auto-master (limiter to about −14 LUFS).
- Notes survive 100%. Latency is near real-time on-device; the cost is sample licensing and storage plus CDN.
- This mirrors the Logic Session Players architecture. Optionally add Diff-MST-style reference matching on the server.

**Pipeline B — "Exact skeleton + neural realism layer" (server GPU, open model).** The app renders stems from Pipeline A → server runs ACE-Step 1.5 (or XL) in "lego"/layering or "cover" mode at moderate strength, conditioned on the full rough mix plus a style text drawn from the app's genre/structure. Generation runs per section, with BPM and key from the app's metadata → automatic verification: beat tracking to check tempo against the app's BPM, chord recognition against the app's chords, and onset and chroma comparison; failed sections go to "repaint" or fall back to the Pipeline A stem → final mix keeps the app's own drums and bass stems and blends in the neural layer.
- Compute: ACE-Step reports under 2 s per full song on an A100 and under 10 s on an RTX 3090 for generation ([arXiv](https://arxiv.org/html/2602.00744v1)). With verification and retries, an estimated 10–40 s end to end per 3-minute song on a single cloud GPU. GPU cost is plausibly a few cents per song at on-demand A10/L4/A100 prices (estimate, not sourced).
- This is a sample-render-then-diffusion-refine design, generalized from monophonic CoSaRef to full songs.
- Risk: chord drift and texture changes. Mitigate with low strength and per-section repaint.

**Pipeline C — "Hosted API re-render" (fastest to ship, least control).** Send the app's rough mix to Stable Audio 2.5 audio-to-audio or inpaint (about $0.20–0.68 per call via resellers) for "make this sound produced," or to ElevenLabs Music with a composition plan derived from the app's sections (structure only, no notes).
- Latency is seconds to tens of seconds. Note fidelity is the lowest; best for "inspiration" or "AI-produced version" A/B alongside the exact version.
- Suno Studio is not usable as a backend because there is no official API. Unofficial wrappers carry ToS risk ([sunoapi.org is third-party](https://docs.sunoapi.org/suno-api/upload-and-cover-audio)).

**Product framing:** always keep the exact Pipeline A render as the source of truth and a fallback. Present neural renders as "studio take" variants with an A/B toggle. Show a fidelity badge computed by the verification step (e.g. "chords match 92%").

### Gaps
- Native Instruments, Output, Splice Create and BandLab architectures (AI features, MIDI handling) were not verified in this pass. No primary sources were collected, so claims about them are omitted.
- No measured end-to-end latency or cost was found for ACE-Step on cloud GPUs beyond the paper's A100/3090 numbers. The GPU cost per song above is an estimate.
- Licensing and commercial-use terms for generated audio (ACE-Step weights, Stable Audio 2.5 enterprise terms, ElevenLabs Music terms) need legal review. The [ElevenLabs model-specific terms](https://elevenlabs.io/eleven-music-model-specific-terms) exist but were not read.
