# Legal and licensing landscape for AI-generated music (iOS song-generation app), as of 13 Dec 2026

> This is not legal advice. These are research notes compiled 13 Dec 2026 from public web sources, many of them secondary (trade blogs and trackers). Each fact is dated where the source allowed it. Anything marked "secondary" or "unverified" should be checked against primary documents (court dockets, company press releases, licence files) before you rely on it. Get advice from qualified counsel in the US, the EU/Germany and Russia before launch.

## 1. Lawsuits, settlements and licensing deals (Suno, Udio, GEMA, others)

### Takeaway
As of Dec 2026 the majors are split. Warner has settled with and licensed both Suno and Udio. UMG has settled with and licensed Udio but is still suing Suno. Sony has settled with neither and filed new suits in 2026. Each settlement changed the product: Udio became a "walled garden" with no downloads, and Suno moved to licensed V6 models with capped downloads for paid tiers only. In Germany, Munich Regional Court I ruled against OpenAI (Nov 2025, lyrics) and against Suno (31 Jul 2026, training and outputs). Neither ruling is final. Training on unlicensed recordings and serving outputs that echo them is now a concrete legal risk in the EU.

### Cited Findings
- **Jun 2024:** UMG, Sony and Warner filed coordinated suits against Udio (S.D.N.Y.) and Suno (D. Mass.). — [Lawfold tracker, Dec 2026](https://lawfold.com/ai-music-lawsuit-news/)
- **Oct 2025:** UMG settled with Udio and signed a licensing deal. **Nov 2025:** Warner settled with Udio and signed a licensing deal. The NMPA also signed a licensing agreement with Udio (date not given). Terms were not disclosed. — [Lawfold](https://lawfold.com/ai-music-lawsuit-news/); [AI Law Wiki](https://ailawwiki.com/News_Major_Labels_Settle_Suno_Udio_2026)
- **25 Nov 2025:** Warner settled with Suno and announced a licensing partnership; Suno also bought Songkick from Warner. Under the announced framework, downloads require a paid account with monthly caps, free-tier songs can be played and shared but not downloaded, Suno "Studio" keeps unlimited downloads, and licensed models were planned for 2026. — [Digital Music News, 25 Nov 2025](https://www.digitalmusicnews.com/2025/11/25/warner-music-suno-licensing-deal/); [Music Ally, 25 Nov 2025](https://musically.com/2025/11/25/ai-music-firm-suno-strikes-first-licensing-deal-with-warner-music-group/); [Engadget](https://www.engadget.com/entertainment/music/warner-music-drops-lawsuit-against-ai-music-platform-suno-in-exchange-for-licensing-agreement-224619025.html)
- **3 Sep 2026 (secondary):** Suno download caps started: up to 7 lifetime trial downloads on Free, 20 a month on Pro, 60 a month on Premier. **9 Sep 2026 (secondary):** Suno launched the V6 model family, built with Warner, BMG and Believe data, and retired its older models the same day. These come from blogs, not Suno or Warner. — [Mubert blog, Nov 2026](https://mubert.com/blog/suno-commercial-use-plans-downloads); [Tech-Insider](https://tech-insider.org/suno-v6-warner-bmg-licensing-deal-2026/); [ValueAdd VC](https://valueaddvc.com/pulse/suno-v6-licensed-music-2026)
- **Udio after the UMG settlement (Oct 2025 onward):** download of audio, video and stems is disabled on every plan (Udio help centre, as reported). A roundup citing Billboard says Udio's licensed relaunch appears to have slipped to 2027. — [Veena Studio](https://www.veena.studio/blog/udio-walled-garden); [Artifactr](https://artifactr.net/udio-download/); [themusic.tech, Dec 2026](https://themusic.tech/news/state-of-ai-music-generation-december-2026)
- **US litigation in 2026:**
  - **Apr 2026:** a magistrate judge refused UMG and Sony access to the Warner–Suno settlement terms. — [web search summary of trackers](https://settlementinsight.com/suno-lawsuit)
  - **Jun 2026:** the American Federation of Musicians sued UMG and Warner over money from the Suno and Udio settlements. — [settlementinsight](https://settlementinsight.com/suno-lawsuit)
  - **29 Jun 2026:** the court denied Sony's request to add 30,000+ recordings to its Udio case. **20 Jul 2026:** Sony filed a new suit against Udio covering 30,117 recordings. — [Lawfold](https://lawfold.com/ai-music-lawsuit-news/)
  - **18 Aug 2026:** Judge Saylor (D. Mass.) said summary judgment on Suno's fair-use defence will likely decide the main issue, and allowed the labels to add a DMCA §1201 stream-ripping claim. In 2026 filings Suno acknowledged obtaining YouTube audio for training. **25 Aug 2026:** the labels filed an amended complaint. — [Lawfold](https://lawfold.com/ai-music-lawsuit-news/)
  - **20 Aug 2026:** in *Justice v. Suno* (No. 25-cv-11739, D. Mass.), a proposed artist class action, the main claims survived dismissal. — [Lawfold](https://lawfold.com/ai-music-lawsuit-news/)
  - **18 Sep 2026:** UMG and Sony filed a second suit against Suno (No. 1:26-cv-14275) covering 60,202 recordings. **30 Sep 2026:** fact discovery closed except for the stream-ripping claim. **9 Apr 2027:** dispositive motions, including fair use, are reported due. No trial date is set. — [Lawfold](https://lawfold.com/ai-music-lawsuit-news/)
  - Sources disagree on the schedule: one secondary source mentions a July 2026 summary-judgment hearing. — [OpusClip/aggregators](https://www.opus.pro/blog/ai-music-news-april-2026)
- **Sony:** as of ~5 Dec 2026 there was no announced settlement with Suno or Udio. The only major-label AI deal attributed to Sony is with KLAY. Secondary sources say UMG, Sony and Warner all invested in a Stability AI Series B. — [Chartlex deals tracker](https://www.chartlex.com/blog/business/ai-music-licensing-deals-tracker-2026); [Soundverse](https://www.soundverse.ai/blog/article/universal-sony-warner-ai-music-2026)
- **ElevenLabs (Eleven Music):** launched with licences from Merlin and Kobalt. A UMG–ElevenLabs deal on 10 Sep (year implied 2026) is reported by one source only and is unverified. — [Chartlex](https://www.chartlex.com/blog/business/ai-music-licensing-deals-tracker-2026)
- **GEMA v Suno:**
  - **31 Jul 2026:** Munich Regional Court I, 42nd Civil Chamber (case 42 O 763/25, per CMS) ruled largely for GEMA. Suno infringed by training on GEMA works in the US and by storing and reproducing them in Europe. The system stores and outputs content closely matching originals in melody, harmony and rhythm. Use requires a licence and remuneration. — [GEMA press release](https://www.gema.de/en/w/gema-prevails-over-suno)
  - Remedies were an injunction, disclosure and damages. The judgment is not final. — [CMS case tracker](https://cms.law/en/int/publication/artificial-intelligence-and-copyright-case-tracker/germany-gema-v.-suno-31-july-2026); [CMS legal update](https://cms.law/en/deu/legal-updates/ai-music-generators-suno-judgment-strengthens-rights-holders-position)
  - The court found Suno got training songs by stream-ripping YouTube and circumventing its "rolling cipher". — [CMS](https://cms.law/en/int/publication/artificial-intelligence-and-copyright-case-tracker/germany-gema-v.-suno-31-july-2026)
  - Accounts conflict on how the court handled US fair use. A LinkedIn hearing note says it was rejected; CMS says the court held it lacked jurisdiction to assess it. Unresolved.
- **GEMA v OpenAI:**
  - **Nov 2025:** the same Munich court ruled that OpenAI stored and reproduced song lyrics without a licence.
  - OpenAI has appealed to the Munich Higher Regional Court, and the appeal is pending. — [GEMA](https://www.gema.de/en/w/gema-prevails-over-suno)

### Inferences
- Since Nov 2025 the market norm has been licensed models, limited or paid-only downloads, and attribution and fingerprinting. A small app that offers unrestricted downloadable songs from an unlicensed model sits exactly where the majors are still suing (Suno and Sony).
- The Munich reasoning that memorised works inside model weights count as reproduction in Germany creates EU exposure even when training happened in the US. Distributing or serving an unlicensed model to EU users could carry similar risk.
- The fair-use question for music training in the US will not be decided before about Apr 2027 at the earliest.

### Gaps
- Official text and terms of the Warner–Suno, UMG–Udio and Warner–Udio deals were not found and are confidential.
- Whether Suno appealed the GEMA ruling was not confirmed.
- Exact Suno download caps and V6 dates come from secondary blogs only.
- Russia: I found no Russian court cases or rights-society (RAO/VOIS) actions on AI music.

## 2. Ownership and copyright of AI-generated music; EU AI Act; vendor terms

### Takeaway
- **US:** music produced from prompts alone is not copyrightable. Protection is available only for human contributions such as lyrics, edits and selection or arrangement.
- **EU:** from 2 Aug 2026 the AI Act's Article 50 requires machine-readable marking of AI-generated audio by providers. The voluntary Code (10 Jun 2026) expects two layers: signed metadata and an imperceptible watermark. Deployers must disclose deepfakes.
- **Vendor terms:** commercial rights generally attach only to paid tiers, and the terms forbid using outputs to train or build competing generators.

### Cited Findings
- **29 Jan 2025:** the US Copyright Office released Part 2 of its AI report (Copyrightability). "Given current generally available technology, prompts alone do not provide sufficient human control to make users of an AI system the authors of the output." Human selection, arrangement or modification can be protected. The Office will decide case by case, and future tools giving more control could change the answer. — [copyright.gov NewsNet 1060](https://copyright.gov/newsnet/2025/1060.html); [IPWatchdog, 29 Jan 2025](https://ipwatchdog.com/2025/01/29/part-two-copyright-office-ai-report-says-creative-prompting-doesnt-constitute-authorship/)
- **May 2025:** the Copyright Office issued a pre-publication Part 3 report on training. It is non-binding, and the final version is unconfirmed. — [Lawfold](https://lawfold.com/ai-music-lawsuit-news/)
- **EU AI Act Article 50:**
  - Providers must apply machine-readable marking (Art. 50(2)), and deployers must disclose deepfakes (Art. 50(4)). — [EC FAQ](https://digital-strategy.ec.europa.eu/en/faqs/transparency-obligations-under-article-50-ai-act); [AI Act Art. 50](https://artificialintelligenceact.eu/article/50/)
  - **10 Jun 2026:** the Commission published the final voluntary Code of Practice on marking and labelling. For audio it expects at least two layers: digitally signed, time-stamped metadata and an imperceptible watermark. Provider marking does not discharge the deployer's own disclosure duty. — [Lexology](https://www.lexology.com/library/detail.aspx?g=f7b2a1c6-c053-45e5-b5d6-83411c67b0d9); [EC Code page](https://digital-strategy.ec.europa.eu/en/policies/code-practice-ai-generated-content)
  - Most sources give **2 Aug 2026** as the application date; one gives 2 Dec 2026 (unverified). Content published before 2 Aug 2026 reportedly needs no retroactive marking. — [artificialintelligenceact.eu guide](https://artificialintelligenceact.eu/transparency-rules-article-50/); [Tecyfy](https://tecyfy.com/blog/eu-ai-act-ai-content-labels)
  - One source says the Digital Omnibus (Reg. (EU) 2026/1744, Recital 41) gives Art. 50(7) and 56(6) codes only "limited legal effect" with no presumption of conformity. Single source. — [EU AI Act guide](https://europeancompliancesuite.com/eu-ai-act-article-50-labelling/)
- **Suno Terms (effective 3 Sep 2026, revised 10 Aug 2026):**
  - Free/Basic outputs are for "lawful, personal and non-commercial purposes" only.
  - On Pro/Premier, Suno "assigns to you all of its right, title and interest in and to any Output owned by Suno", subject to its commercial-use restrictions. Commercial use requires a permitted download, and Suno gives no warranty that copyright vests.
  - Remixes are personal and non-commercial only.
  - Outputs may not be used to "power, enable or train other artificial intelligence" or to build a competing music-generation product. — [suno.com/terms](https://suno.com/terms)
- **ElevenLabs Eleven Music:**
  - On the Free plan, commercial rights are "No" and downloads are not permitted. Paid plans get commercial rights.
  - Attribution ("Eleven Music") is required when distributing.
  - Terms changed for customers enrolling on or after 21 Nov 2025. The earlier free plan barred distribution to Spotify, Apple Music and similar services. — [Eleven Music model terms](https://elevenlabs.io/eleven-music-model-specific-terms); [archived v1 terms](https://elevenlabs.io/archived-eleven-music-v1-terms)
- **Stability AI Community Licence (updated 5 Jul 2024):** as between the user and Stability, the user owns outputs "to the extent applicable law permits". — [Stability licence](https://stability.ai/community-license-agreement)

### Inferences
- The app should not promise users that they "own the copyright" in a generated song. A safer formulation is: "As far as our licence allows, we grant you the rights we have; copyright may not exist in purely AI output."
- An app that wraps Suno or Udio output would breach their terms: no competing generators, free-tier outputs are non-commercial, and Udio allows no downloads. There is also no official public Suno API.
- If the app generates audio itself and serves EU users, it likely acts as a "provider" under Art. 50(2) and needs machine-readable marking (C2PA-style metadata plus a watermark) from Aug 2026.

### Gaps
- I did not retrieve the GPAI Code of Practice copyright chapter or the Art. 53 training-data summary template (both from Jul 2025), nor the text applying them to music models.
- Udio, Google (Lyria / ProducerAI) and Stability API output terms were not fetched.
- Russian law: no source on authorship of AI output under Civil Code Part IV or on labelling rules. Treat this as unresolved and ask Russian counsel.

## 3. Open-weight music model licences: commercial use in a paid app

### Takeaway
The cleanest options for commercial use are ACE-Step 1.5 (MIT per its model card, but see caveats) and YuE v1 (Apache-2.0 weights). Avoid these for a paid app unless you obtain a separate licence:
- MusicGen weights (CC-BY-NC 4.0)
- YuE2 weights (CC-BY-NC 4.0 with a carve-out for individuals only)
- Stable Audio Open and its derivatives, such as the DiffRhythm VAE (free only under USD 1M annual revenue, with registration and "Powered by Stability AI")
- SongBloom (licence unclear)

For every model, the provenance of the training data is a separate risk from the weight licence.

### Cited Findings
- **ACE-Step 1.5 (paper Feb 2026):**
  - The model card and README say MIT and state that generated music can be used commercially. They ask users to check originality and disclose AI involvement. — [HF model card](https://huggingface.co/ACE-Step/acestep-v15-base/blob/main/README.md); [arXiv 2602.00744](https://arxiv.org/abs/2602.00744)
  - A Hugging Face discussion notes the weights repo has no LICENSE file, some code carries Apache-2.0 headers, and a bundled Qwen2.5-Omni component is Apache-2.0 at 7B but under a non-commercial research licence at 3B. — [HF discussion #27](https://huggingface.co/ACE-Step/Ace-Step1.5/discussions/27)
- **YuE v1:** weights moved to Apache-2.0 on 30 Jan 2025. — [muzer.ai YuE page](https://muzer.ai/company/yue)
- **YuE2:**
  - Code is Apache-2.0 and weights are CC BY-NC 4.0. An added permission (16 Sep 2026) lets people "acting in an individual capacity" monetise outputs, but it "does not authorize commercial use of the model weights by companies". — [muzer.ai](https://muzer.ai/company/yue)
  - A GitHub issue reading says the NC clause depends on the nature of the use. Community view, not official. — [YuE issue #189](https://github.com/multimodal-art-projection/YuE/issues/189)
- **MusicGen (Meta):** "Code is released under MIT, model weights are released under CC-BY-NC 4.0." It was trained on licensed data (Meta Music Initiative, Shutterstock, Pond5). — [HF facebook/musicgen-large](https://huggingface.co/facebook/musicgen-large)
- **Stability AI Community Licence (5 Jul 2024), covering Stable Audio Open:**
  - Free for research and non-commercial use. Commercial use requires registration, and the licence terminates above USD 1M annual revenue, after which you need an enterprise licence at Stability's discretion.
  - You must display "Powered by Stability AI" and include a Notice file.
  - Outputs may not be used to create or improve other foundational generative models. Licences are revocable. — [stability.ai licence](https://stability.ai/community-license-agreement)
- **DiffRhythm:** the GitHub repo says code and DiT weights are Apache-2.0, but a Hugging Face README commit says the VAE was fine-tuned from Stable Audio Open and is therefore under the Stability Community Licence. The sources conflict. Secondary sources say DiffRhythm 2 is Apache-2.0. — [GitHub ASLP-lab/DiffRhythm](https://github.com/ASLP-lab/DiffRhythm); [HF commit](https://www.huggingface.co/ASLP-lab/DiffRhythm-base/commit/6cb11765c53bd4c7548f40d9e43588e508c2ec6f); [muzer.ai DiffRhythm](https://muzer.ai/company/diffrhythm)
- **SongBloom (Tencent AI Lab):**
  - Official repo text says code and weights are "released under the LICENSE", but the terms were not retrieved (the GitHub page returned 404).
  - Mirrors disagree: apache-2.0 (third-party mirror), "other" (author's long-checkpoint card), cc-by-nc-sa-4.0 (ComfyAudio re-upload). — [ecosyste.ms](https://awesome.ecosyste.ms/projects/github.com%2Ftencent-ailab%2FSongBloom); [HF CypressYang/SongBloom_long](https://huggingface.co/CypressYang/SongBloom_long); [HF ComfyAudio](https://huggingface.co/ComfyAudio/SongBloom-Source/blob/main/README.md)
  - Tencent SongGeneration bundles stable_audio_tools licences. — [HF tencent/SongGeneration](https://huggingface.co/tencent/SongGeneration/tree/main/third_party/stable_audio_tools/LICENSES)
- **MiniMax Music 3.0:** weights were reportedly opened "with no territorial carve-out this time" (headline only; licence not checked). — [NYU Shanghai RITS](https://rits.shanghai.nyu.edu/ai/minimax-opens-music-3-0-weights-no-territorial-carve-out-this-time/)

### Inferences
- A permissive weight licence (MIT or Apache) only covers the copyright in the weights. It does not indemnify against claims that the training data was unlicensed. Under the Munich Suno reasoning, a model that memorised protected songs could itself be an infringing copy in the EU.
- MusicGen is the only model above with clearly licensed training data, but its NC weights block a paid app.
- Pin exact model versions and archive their LICENSE files and model cards at the moment of adoption, because licences change between versions (as YuE v1 → YuE2 did).

### Gaps
- The official SongBloom LICENSE text was not retrieved.
- Training-data disclosure was not verified for ACE-Step, YuE or DiffRhythm.
- Stable Audio 2.5 / enterprise terms and the Google Lyria RealTime / Magenta RT licences were not checked.

## 4. Streaming platform and distributor policies; voice cloning and likeness

### Takeaway
- Spotify and Deezer do not ban AI music, but they penalise spam and impersonation.
- Deezer tags fully AI-generated tracks, keeps them out of recommendations and demonetises fraudulent streams.
- Spotify requires artist authorisation for voice clones and supports DDEX AI-disclosure credits.
- Free-tier outputs from vendors are often barred from streaming altogether.

### Cited Findings
- **Spotify (Sep 2025):**
  - Stronger impersonation rules: vocal impersonation and voice clones are allowed only with the artist's authorisation.
  - A music spam filter targets mass uploads, duplicates, SEO tricks and very short tracks. Spotify said it removed 75M+ spammy tracks in the prior 12 months (all spam, not only AI).
  - Support for DDEX AI-disclosure credits covering vocals, instrumentation and post-production. — [Consequence, Sep 2025](https://consequence.net/2025/09/spotify-ai-protections/); [Narracomm](https://www.narracomm.com/spotify-announces-stronger-impersonation-rules-new-music-spam-filter-and-support-for-ddex-ai-disclosure-credits/)
  - Secondary and unverified: DDEX AI credits entered beta in Apr 2026, and an "AI Persona" label rolled out from mid-Sep 2026. — [Dynamoi](https://dynamoi.com/learn/ai-music-distribution/spotify-ai-music-policy)
- **Deezer:**
  - Began tagging fully AI-generated tracks in Jun 2025. Tagged tracks are excluded from algorithmic and editorial recommendations. — [TechCrunch, 20 Apr 2026](https://www.techcrunch.com/2026/04/20/deezer-says-44-of-songs-uploaded-to-its-platform-daily-are-ai-generated/); [TechRepublic](https://www.techrepublic.com/article/news-deezer-ai-music/)
  - AI share of daily uploads: 44% in Apr 2026, and more than 50% (about 90,000 a day) by Jun–Jul 2026. AI tracks are 1–3% of streams, and 85% of those streams are detected as fraudulent and demonetised. — [TechCrunch, 21 Jul 2026](https://techcrunch.com/2026/07/21/music-streamer-deezer-says-more-than-50-of-daily-uploads-are-ai-generated/); [DJMag](https://djmag.com/news/ai-generated-music-surpasses-50-of-daily-uploads-deezer)
- **Vendor terms restricting streaming:**
  - The earlier Eleven Music free plan barred distribution to Spotify, Apple Music, Amazon Music and Pandora. — [ElevenLabs archived terms](https://elevenlabs.io/archived-eleven-music-v1-terms)
  - Suno says use outside its service is subject to third-party platform rules. — [suno.com/terms](https://suno.com/terms)
- **DistroKid:** it was subpoenaed in the Suno litigation, with subpoena fights running through Nov 2026. — [Lawfold](https://lawfold.com/ai-music-lawsuit-news/)

### Inferences
- An "export to Spotify" feature makes the app a funnel into stores that police spam and impersonation. Add friction: no bulk export, AI-disclosure metadata embedded in exports, and no artist-name or voice prompts.
- Voice cloning of real artists without written authorisation is the highest-risk feature. It breaks platform rules and creates right-of-publicity exposure in US states (e.g. Tennessee's ELVIS Act, not verified here).

### Gaps
- Official DistroKid, TuneCore and Apple Music AI policies were not retrieved.
- I did not verify the ELVIS Act, the NO FAKES Act status or the EU/Russian personality-rights position on voice.

## 5. Apple App Store Review Guidelines relevant to an AI music generator

### Takeaway
- **1.2 (user-generated content):** names "AI content creation apps" explicitly. It requires filtering, reporting, blocking and published contact details.
- **1.2.1(a):** creator apps need age restriction for over-age content.
- **5.1.2(i) (since 13 Nov 2025):** requires clear disclosure and explicit permission before sending personal data to third-party AI.
- **5.2.1, 5.2.2 and 5.2.3:** forbid using unlicensed IP, using third-party services against their terms, and downloading media from sources like YouTube.

### Cited Findings
- **1.2:** "Apps that enable users to create, generate, upload, share, or otherwise contribute content... This includes social media, user-generated content platforms, and AI content creation apps." Such apps must have filtering, a reporting mechanism with timely response, user blocking and published contact information. Developers who fail to remediate may be in violation of the Developer Code of Conduct. — [Apple App Review Guidelines](https://developer.apple.com/app-store/review/guidelines/) (fetched 13 Dec 2026)
- **1.2.1(a):** "Creator apps must provide a way for users to identify content that exceeds the app's age rating, and use an age restriction mechanism based on verified or declared age to limit access by underage users." **2.3.6:** answer the age-rating questions honestly. — [Apple guidelines](https://developer.apple.com/app-store/review/guidelines/)
- **4.1:** don't copy popular apps; no impersonating other apps or services; no other developer's icon, brand or name without approval. This matters for names like "Suno-like". — [Apple guidelines](https://developer.apple.com/app-store/review/guidelines/)
- **5.1.2(i):** "You must clearly disclose where personal data will be shared with third parties, including with third-party AI, and obtain explicit permission before doing so." This wording was added on 13 Nov 2025. — [Apple guidelines](https://developer.apple.com/app-store/review/guidelines/); [Apple developer news](https://developer.apple.com/news/?id=ey6d8onl); [TechCrunch, 13 Nov 2025](https://techcrunch.com/2025/11/13/apples-new-app-review-guidelines-clamp-down-on-apps-sharing-personal-data-with-third-party-ai)
  - Developer-forum rejections ask apps to request the user's permission before sharing personal data with third-party AI. Whether a privacy-policy update alone is enough is unanswered officially. — [Apple forums 815109](https://developer.apple.com/forums/thread/815109); [816140](https://developer.apple.com/forums/thread/816140)
- **5.2.1:** don't use copyrighted works without permission; apps should be submitted by whoever owns or has licensed the IP. **5.2.2:** you must be specifically permitted under a third-party service's terms, and authorisation must be provided on request. **5.2.3:** no saving, converting or downloading media from third-party sources such as Apple Music, YouTube or SoundCloud without authorisation. — [Apple guidelines](https://developer.apple.com/app-store/review/guidelines/)
- The guidelines page does not use the phrase "generative AI". The AI references are "AI content creation apps" in 1.2 and "third-party AI" in 5.1.2(i). — [Apple guidelines](https://developer.apple.com/app-store/review/guidelines/)

### Inferences
- If the app sends prompts, lyrics, voice recordings or uploaded audio to Claude or any cloud music model, it needs a just-in-time consent screen that names the provider before the first send. This is beyond the privacy policy. Voice and audio uploads likely count as personal data.
- If generated songs can be shared publicly (feeds, remix links, challenges), the full 1.2 kit is required: content filter, report button, block user and contact details. If audio is generated in-app, a filter on prompts and lyrics plus an audio-fingerprint check against known works is prudent.
- 5.2.2 means using a vendor API (ElevenLabs, Stability, etc.) needs a commercial plan whose terms allow embedding in a third-party app, with documentation ready for App Review.

### Gaps
- The rest of section 5 after 5.2.3 was not read (page truncated). The page's last-updated date was not shown.
- I found no Apple-specific rule on AI-music labelling.

## 6. Practical do's and don'ts for La Grilla (synthesis of the above)

### Takeaway
The lowest-risk path:
- Use a model with a clearly commercial licence and, ideally, known or licensed training data, or a vendor API on a commercial plan whose terms allow app integration.
- Disclose and mark AI output: EU Art. 50 metadata plus a watermark, and a visible label.
- Take explicit 5.1.2(i) consent before any cloud AI call.
- Block artist-name, voice-clone and "in the style of [artist]" prompts. Run a similarity or fingerprint check.
- Make no copyright-ownership promises.
- Ship the full UGC moderation kit if there is any sharing.

### Cited Findings
- **Model licence:**
  - MusicGen weights are NC, so not for a paid app. — [HF](https://huggingface.co/facebook/musicgen-large)
  - Stable Audio Open is capped at USD 1M revenue and requires attribution. — [Stability](https://stability.ai/community-license-agreement)
  - ACE-Step 1.5 is MIT per its card, with caveats. — [HF](https://huggingface.co/ACE-Step/acestep-v15-base/blob/main/README.md); [HF discussion](https://huggingface.co/ACE-Step/Ace-Step1.5/discussions/27)
  - YuE2 bars commercial use of the weights by companies. — [muzer.ai](https://muzer.ai/company/yue)
- **Do not wrap Suno or Udio:** Suno's terms bar competing products and free-tier commercial use. — [suno.com/terms](https://suno.com/terms). Udio has no downloads. — [Veena](https://www.veena.studio/blog/udio-walled-garden)
- **Training-data risk is real in the EU:** see the GEMA v Suno ruling of 31 Jul 2026. — [GEMA](https://www.gema.de/en/w/gema-prevails-over-suno)
- **Lyrics are a separate risk:** GEMA v OpenAI (Nov 2025) found infringement for reproducing lyrics. — [GEMA](https://www.gema.de/en/w/gema-prevails-over-suno)
- **Labelling and marking:** Art. 50 Code (10 Jun 2026) expects two-layer marking for audio. — [Lexology](https://www.lexology.com/library/detail.aspx?g=f7b2a1c6-c053-45e5-b5d6-83411c67b0d9)
- **No US copyright in prompt-only output:** — [copyright.gov](https://copyright.gov/newsnet/2025/1060.html)
- **Voice clones need artist authorisation on Spotify:** — [Consequence](https://consequence.net/2025/09/spotify-ai-protections/)
- **Consent and UGC under the Apple guidelines:** 5.1.2(i), 1.2 and 1.2.1(a). — [Apple](https://developer.apple.com/app-store/review/guidelines/)

### Inferences

**Do:**
- Keep a licence register: model, version, licence, archived file, date and training-data notes.
- Show a "Made with AI" label in the app and in exported files (ID3/metadata). Embed C2PA-style signed metadata and a watermark for EU users.
- Show consent sheets that name the AI provider before sending lyrics, voice or audio.
- Filter prompts and lyrics for real artist names, song titles and copyrighted lyrics.
- Offer an in-app report flow, user blocking and a takedown/DMCA contact address.
- Write terms that grant users whatever rights the app holds, with no warranty that copyright exists. Prohibit uploading others' recordings as conditioning audio.
- Age-gate public sharing.
- Make melody, harmony and chord editing human-driven. This is La Grilla's strength, and it increases human authorship for users who want copyright.

**Don't:**
- Use NC-licensed weights (MusicGen, YuE2, likely SongBloom variants) in a paid app.
- Scrape or stream-rip YouTube or Spotify for training or reference audio (DMCA §1201 claim in the Suno case; Apple 5.2.3).
- Offer voice cloning of real artists or "sound like [artist]" presets.
- Market outputs as "copyright-free" or "100% yours".
- Auto-publish to DSPs in bulk.
- Use competitor names in the app name or icon (4.1).

**Russia:** the Russian rules below could not be researched in this pass and remain gaps. Keep the same conservative defaults, and check sanctions and payment constraints on US vendor APIs separately.

### Gaps
- Russia-specific rules were not researched: AI-output authorship under Civil Code Part IV, RAO/VOIS positions, labelling bills and data-localisation law 152-FZ as it applies to sending voice to foreign AI.
- No primary source was found on mandatory watermark technology for audio, such as an EU-endorsed scheme.
- Insurance and indemnity options (e.g., vendor IP indemnities from ElevenLabs or Stability enterprise) were not researched.
