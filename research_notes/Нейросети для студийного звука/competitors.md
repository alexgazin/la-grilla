# Competitive map: AI audio generation in music-creation apps (as of December 2026)

Research date: 2026-12-13. About 15 searches and fetches. Many 2026 sources are secondary blogs or SEO review sites. Where something rests on only one secondary source, it is marked **[unverified]**.

## Q1. Product by product: control, output type, stems, mobile, pricing, model source, reception

### Takeaway
The market has split into two camps. The first is prompt-to-song generators that produce realistic audio (Suno, Udio, Google Flow Music, ElevenLabs Music). In these, the user controls text, lyrics and style, and editability comes afterwards through stems or MIDI. The second is DAWs that add AI players (Logic, GarageBand, BandLab, Splice Create). These keep chords and MIDI under the musician's control, but they render with samples or MIDI instruments rather than generated audio. In December 2026 Suno Studio 2.0 is the closest convergence of the two. It runs on the web only, needs a $30/mo subscription and has no phone support.

### Cited Findings

**Suno (the market leader)**
- Funding: Series D of more than $400M led by Bond Capital, announced June 3, 2026, at a $5.4B post-money valuation. The previous round was a $250M Series C in November 2025 at $2.45B. — [Built In](https://builtin.com/articles/suno-raises-400m-series-d-54b-valuation-20260603); [MusicTech](https://musictech.com/news/industry/suno-series-d-funding-round/); [TNW](https://thenextweb.com/news/suno-5-4-billion-valuation-raise)
- Users: more than 100M people have made music on Suno, and paid subscribers passed 2M in February 2026. ARR was about $300M at the time of the raise. Forbes estimated about $150M revenue for 2025. — [Tribune/Reuters](https://tribune.com.pk/story/2611286/ai-music-company-suno-raises-400-million-at-54-billion-valuation); [Forbes AU](https://www.forbes.com.au/news/investing/ai-music-generator-suno-eyes-5-billion-valuation-after-latest-funding-round/)
- Legal and licensing: Warner settled with Suno in November 2025. Sony had not settled. On May 21, 2026, the labels asked the court to add 61,026 recordings to the case. — [The Decoder](https://the-decoder.com/ai-music-startup-suno-doubles-its-valuation-to-5-4-billion-while-fighting-major-record-labels-in-court/); [Suno/WMG blog](https://about.suno.com/blog/wmg-partnership)
- Models: v5.5 (March 2026) added personalized models and generation with the user's own voice. v6 launched September 9, 2026, on licensed material from WMG, BMG and Believe. Suno says it is not trained on the earlier data and that older models will be retired. — [TNW](https://thenextweb.com/news/suno-v6-warner-bmg-believe-licensed-models); [eesel review](https://www.eesel.ai/blog/suno-review)
- Download caps from September 3, 2026: Free gets 7 lifetime downloads, Pro 20/mo and Premier 60/mo. Suno Studio exports are uncapped, and extra downloads can be bought. — [Suno blog](https://suno.com/blog/suno-updates-tos); [MBW](https://www.musicbusinessworldwide.com/suno-limits-subscribers-downloads-per-month/)
- Pricing: Free; Pro at $10/mo ($8 billed annually), with commercial rights, Auto Split into 12 stems for 50 credits, Split from Mix at 10 credits, and Lyrics Co-Writer; Premier at $30/mo ($24 billed annually), which adds Advanced Split (regenerates each instrument, about 100 instrument types), MIDI export and Studio. — [Roo/beehiiv, Jul 2026](https://roo.beehiiv.com/p/suno-ai-new-features-2026)
- Suno Studio 2.0 (August 13, 2026), a browser DAW:
  - MIDI import, record and edit; a MIDI clip can prompt audio generation; dragging audio onto a MIDI track transcribes it.
  - Wavetable synth, and a beta chat bar that builds instruments, plugins and MIDI clips and arranges sections.
  - Stem export at 32-bit/48kHz, uncapped.
  - Musical typing has a chord mode and arpeggiator.
  - Web only (Chrome recommended), no phones, minimum 768px width, no VST/AU hosting.
  - Known issue: some generations drift slightly off the beat.
  - The reviewer's verdict: "first Studio release that behaves like a small DAW" but "still not a replacement" for Ableton or Logic.
  - [Dubspot](https://blog.dubspot.com/suno-studio-2-0)
- MIDI from stems costs 10 credits per stem ("Get MIDI"). Studio exports are WAV. — [Suno Help](https://help.suno.com/en/articles/13925249)
- Mobile app (all tiers): Screenshot to Song, sharing from iOS Notes and Voice Memos into Create, and vocal gender preferences. CarPlay and Android Auto support playback only. — [Roo/beehiiv](https://roo.beehiiv.com/p/suno-ai-new-features-2026)
- Reception:
  - Reddit backlash after v6. Users call it "muffled, generic and soulless", and some say they have cancelled. — [AI Musicpreneur](https://www.aimusicpreneur.com/ai-tools-news/suno-v6-user-backlash-cancellations-licensed-training-data/); [Undetectr](https://undetectr.com/blog/suno-v6-reactions)
  - Trustpilot reviews are mostly negative. Complaints include ignored prompts, over-processed sound and instruments that "sound like a synthesizer" in metal and DnB. App reviews call it a "Great music engine, terrible app, greedy business model". — [Trustpilot](https://www.trustpilot.com/review/www.suno.ai); [appsupports](https://appsupports.co/6480136315/suno-ai-songs/negative-reviews)
  - The current App Store star rating was not found.

**Udio**
- Settled with UMG in October 2025 to build a licensed platform "in 2026", trained on authorized music. UMG artists opt in. Creations are kept in a "walled garden". — [MBW](https://www.musicbusinessworldwide.com/universal-music-settles-udio-lawsuit-strikes-deal-for-licensed-ai-music-platform/); [PR Newswire](https://www.prnewswire.com/news-releases/universal-music-group-and-udio-announce-udios-first-strategic-agreements-for-new-licensed-ai-music-creation-platform-302599129.html)
- Downloads of audio, video and stems were disabled on October 29, 2025, and Warner settled later. As of late September 2026, downloads had not been restored and the licensed platform had not launched. — [loop.fans](https://music.loop.fans/ai/what-happened-to-udio)
- Pricing as of October 2026: Free gets 10 credits/day; Standard $10/mo; Pro $30/mo. Downloads are disabled on every plan. — [loop.fans](https://music.loop.fans/ai/what-happened-to-udio)

**Google Flow Music (formerly Riffusion, then Producer.ai)**
- Riffusion relaunched as Producer.ai in July 2025 with a chat interface. Google acquired it into Google Labs. — [MBW](https://www.musicbusinessworldwide.com/google-acquires-ai-music-platform-and-suno-challenger-producerai/)
- Renamed Google Flow Music in April 2026; the old domains redirect to flowmusic.app. It runs on Lyria 3, and possibly Lyria 3.5 since July 29, 2026 **[unverified]**. It is reportedly included with Google AI plans. The Gemini API price is said to be $0.08 per song **[unverified]**. — [sunowatermark](https://sunowatermark.com/blog/producer-ai-review-2026/); [sunowatermarkremover](https://sunowatermarkremover.com/blog/google-flow-music-review/)
- Lyria 3 has been in the Gemini app since February 2026. — [same](https://sunowatermark.com/blog/producer-ai-review-2026/)

**ElevenLabs Music**
- Launched April 2026, from $9.99/mo **[unverified, secondary]**. — [fast.io review](https://fast.io/resources/producer-ai-review-2026/)

**Apple Logic Pro and GarageBand**
- Logic Pro for iPad 3 / Mac 12 added:
  - Synth Session Players, alongside the existing Drummer, Bass and Keyboard Players.
  - Chord ID, which detects chords from audio or MIDI, writes them to the Chord track and drives the Players.
  - Natural-language loop search.
  - Apple says MIDI stays "the bedrock" of Session Players. Session Players output MIDI that plays Apple's sampled instruments; they do not generate audio.
  - [MusicRadar](https://www.musicradar.com/music-tech/apple-expands-logic-pros-ai-features-with-a-synth-player-and-a-personal-music-theory-expert-that-can-generate-chord-progressions-from-any-audio-or-midi-recording-that-you-play-it); [MusicRadar interview](https://www.musicradar.com/music-tech/artists-dont-want-this-type-of-technology-to-replace-their-creativity-they-love-the-notion-of-it-helping-them-when-they-need-it-apple-explains-its-approach-to-implementing-ai-in-logic-pro-and-why-midi-is-still-the-bedrock-of-its-session-players); [MusicRadar review](https://www.musicradar.com/music-tech/daws/experienced-producers-might-feel-uneasy-about-the-focus-being-put-so-heavily-on-ai-and-the-session-players-but-its-still-an-instant-recommendation-apple-logic-pro-for-mac-12-and-logic-pro-for-ipad-3-review)
- Logic Pro 13 (announced October 27, released November 5, 2026):
  - Beta AI assistant that sets up tracks and vocal chains from natural language.
  - Stem Splitter now splits drums into 6 parts (kick, snare, hi-hat, toms, cymbals, other).
  - Conflicting reports:
    - Whether the assistant needs a Creator Studio subscription (one report mentions "$49.99 usage packs").
    - Whether it runs on Gemini or OpenAI.
    - Which macOS version it requires.
  - [Dubspot](https://blog.dubspot.com/logic-pro-ai-update-2026); [GarageBand Guide](https://thegaragebandguide.com/logic-pro-november-2026-update); [Yahoo Tech](https://tech.yahoo.com/ai/apple-intelligence/articles/apple-november-creator-studio-rollout-182734095.html); [Mubert blog](https://mubert.com/blog/logic-pro-ai-assistant-creator-studio-update)

**BandLab (mobile-first, free)**
- SongStarter: pick a genre, mood, tempo and key, regenerate ideas, then open them in BandLab Studio. Sources disagree on whether SongStarter 2.0 is free or token-based. BandLab's terms say the user does not own the generated track but may use it royalty-free. AutoMix, Voice Cleaner and the AI FX preset generator are behind Membership. — [jackrighteous](https://jackrighteous.com/en-us/blogs/bandlab-guides/bandlab-ai-tools-explained-songstarter-splitter-automix-more); [doldurmusic](https://www.doldurmusic.com/post/kickstart-your-songwriting-with-bandlab-songstarter-the-ultimate-ai-music-generator/); [beatstorapon](https://beatstorapon.com/blog/bandlab-review-2026/)
- Users: "60M+" according to Wikipedia, against "100M+ registered" according to another source; the current figure is unverified. — [Wikipedia](https://en.wikipedia.org/wiki/BandLab)

**Splice Create**
- Free AI DAW, in Mac beta since November 5, 2026, with more than 3M samples built in. Its AI assistant "Rheo" takes voice or text commands. Exporting needs a subscription. Create Pro is $9.99/mo (introductory) and includes Rheo. There is no mobile version. Sample-based, not generative audio. **[secondary source]** — [Mubert blog](https://mubert.com/blog/splice-create-ai-daw)

**Moises (mobile)**
- Stem separation, chord detection (Chord Finder with Easy, Medium and Advanced voicings), key and BPM detection, and pitch and tempo changes. Free gets 5 separations/mo. Premium is about $3.99/mo. Pro price conflicts: $9.99, $24.99 or $29.99. Analysis and practice only, no generation. — [Moises Chord Finder](https://moises.ai/features/chord-finder/); [stemsplit](https://stemsplit.io/blog/moises-ai-review); [chartlex](https://www.chartlex.com/blog/marketing/moises-ai-review-2026)

**ACE Studio 2 (desktop)**
- MIDI in, realistic performed audio out. AI singers, plus AI instruments: strings (EASTWEST partnership January 2026, Chorus25 model), sax, trumpet and duduk. No guitar at the time of review. Works through the ACE Bridge plugin in a DAW. The company says its models are fully licensed and royalty-free. The "40+ instruments" claim conflicts with the shorter lists. — [acestudio.ai](https://acestudio.ai/ai-instruments/); [sleepfreaks](https://sleepfreaks-dtm.com/en/ace-studio/ace-studio/); [MIDI.org](https://midi.org/innovation-award/ace-studio-2); [RouteNote](https://create.routenote.com/blog/ace-studio-2-0-ai-music-tool/)

**Royalty-free and functional generators (prompt, mood or genre in; audio out)**
- AIVA: from €11–15/mo, Pro €49/mo.
- Mubert: from $14/mo, up to $199/mo.
- Boomy: $0–29.99/mo.
- Loudly: Basic $10, Pro $25/mo.
- Soundful: $5–249.99/mo.
- Free plans are often non-commercial. All prices come from aggregators. — [toolradar](https://toolradar.com/compare/aiva-vs-mubert); [costbench](https://costbench.com/stats/ai-music-generators-pricing-2026/)

**Chord apps with band playback (mobile; not generative audio)**
- iReal Pro: chords played back by a rule-based "realistic band", no recorded performances. — [App Store](https://apps.apple.com/us/app/ireal-pro/id298206806)
- Horucco: new engine with "realistic musician-style patterns", AI chord detection and next-chord suggestions. — [App Store](https://apps.apple.com/us/app/horucco-chord-progressions/id1538776364)
- Guitar Progression Generator: beta AI backing-track generation. — [App Store](https://apps.apple.com/ai/app/guitar-progression-generator/id6747004878)

### Inferences
- Model source is splitting. Suno v6 (WMG, BMG, Believe), Udio (UMG, WMG), ACE (licensed) and Google (in-house Lyria) now advertise licensed or in-house training. Label settlements came with download restrictions: Suno caps downloads and Udio has none at all. Getting the audio out has become the premium feature.
- Musician control is strongest in Logic and GarageBand (Chord track to Session Players), but their sound is sampled MIDI. Generative realism is strongest in Suno and Flow, but harmonic control there is indirect: MIDI clips prompt the generation, and the chord grid is not authoritative.
- Mobile gap: Suno's mobile app is prompt-only. Studio, with its MIDI and stems, does not work on phones. BandLab's SongStarter makes loops, not chord-faithful realistic renders. Logic for iPad is the only mobile chord-to-Players tool, and it runs on iPad only, not iPhone.

### Gaps
- Not verified at all: Koala Sampler, FL Studio Mobile, Ableton Note, Endlesss (believed shut down in 2024; not checked here), Tad AI, Samplab, and GarageBand iOS 2026 AI features.
- No current App Store ratings for Suno, BandLab or Moises.
- Udio's status after September 2026 is unknown. The Logic 13 assistant's provider and paywall are unconfirmed.
- No user numbers or revenue for Udio, BandLab (2026), Moises or Splice.

## Q2. Which products come closest to "chord grid + AI co-writer + realistic render" (La Grilla), and where is the gap?

### Takeaway
No product found in December 2026 combines all three on a phone. Suno Studio 2.0 (MIDI-conditioned generation plus a chat co-writer plus realistic audio) comes closest in function, but it is web and desktop only, Premier-only and reportedly rhythmically loose. Logic for iPad has chords and AI players but sampled sound. ACE Studio has the most faithful MIDI-to-realistic render, but only for a few instruments on desktop. The niche: an iPhone-first chord grid in which the musician's chords stay authoritative, the AI writes parts, and the output is realistic audio with exportable stems and MIDI.

### Cited Findings
- Suno Studio 2.0: a MIDI clip can prompt audio generation; a beta chat bar arranges sections; no phones; some drift off the beat. — [Dubspot](https://blog.dubspot.com/suno-studio-2-0)
- Logic Chord ID writes to the Chord track to guide Session Players; Apple says MIDI is "the bedrock". — [MusicRadar](https://www.musicradar.com/music-tech/apple-expands-logic-pros-ai-features-with-a-synth-player-and-a-personal-music-theory-expert-that-can-generate-chord-progressions-from-any-audio-or-midi-recording-that-you-play-it); [MusicRadar interview](https://www.musicradar.com/music-tech/artists-dont-want-this-type-of-technology-to-replace-their-creativity-they-love-the-notion-of-it-helping-them-when-they-need-it-apple-explains-its-approach-to-implementing-ai-in-logic-pro-and-why-midi-is-still-the-bedrock-of-its-session-players)
- ACE Studio renders "performance audio from MIDI"; the instrument set is limited. — [sleepfreaks](https://sleepfreaks-dtm.com/en/ace-studio/ace-studio/)
- A search for mobile chord-to-band apps found only pattern-based engines (iReal Pro, Horucco). — [iReal Pro](https://apps.apple.com/us/app/ireal-pro/id298206806); [Horucco](https://apps.apple.com/us/app/horucco-chord-progressions/id1538776364)
- The main user complaints about prompt generators are generic or soulless output and ignored prompts. This argues for a musician-controlled grid. — [AI Musicpreneur](https://www.aimusicpreneur.com/ai-tools-news/suno-v6-user-backlash-cancellations-licensed-training-data/)

### Inferences
- Possible positioning for La Grilla:
  - "Your chords, real players" on iPhone.
  - Deterministic harmony (unlike Suno).
  - More realistic than iReal Pro or Horucco.
  - Cheaper and more mobile than Logic iPad or Suno Premier ($30/mo).
  - Free, uncapped export of stems and MIDI as a differentiator, given Suno's caps and Udio's lack of downloads.
- Risks:
  - Apple could bring Session Players and Chord track to GarageBand on iPhone.
  - Suno could ship Studio on mobile.
  - Google Flow Music could add chord conditioning.

### Gaps
- Did not check whether Suno, Flow or ElevenLabs accept an explicit chord-progression input in their mobile apps.
- No search was done on Apple's GarageBand iPhone roadmap.

## Q3. Market signals: users, funding, revenue

### Takeaway
Suno dominates in capital and scale: $5.4B valuation, about $300M ARR, 2M+ paid subscribers and 100M+ creators. Big tech has entered: Google bought Producer.ai to make Flow Music, and Apple has put AI into Logic 13, possibly as a paid add-on. Labels now set the terms through licensing deals.

### Cited Findings
- Suno: Series D of more than $400M at $5.4B (June 3, 2026), about $300M ARR, 2M paid subscribers (February 2026), 100M+ users. — [Built In](https://builtin.com/articles/suno-raises-400m-series-d-54b-valuation-20260603); [Tribune](https://tribune.com.pk/story/2611286/ai-music-company-suno-raises-400-million-at-54-billion-valuation)
- Google acquired ProducerAI (Riffusion). — [MBW](https://www.musicbusinessworldwide.com/google-acquires-ai-music-platform-and-suno-challenger-producerai/)
- Udio's licensed platform with UMG had not launched by late September 2026. — [loop.fans](https://music.loop.fans/ai/what-happened-to-udio)
- Logic 13 AI assistant tied to Creator Studio subscription or usage packs **[conflicting]**. — [Mubert blog](https://mubert.com/blog/logic-pro-ai-assistant-creator-studio-update); [Yahoo Tech](https://tech.yahoo.com/ai/apple-intelligence/articles/apple-november-creator-studio-rollout-182734095.html)
- BandLab: 60M+ users (Wikipedia), or 100M+ according to another source; the figure conflicts. — [Wikipedia](https://en.wikipedia.org/wiki/BandLab)

### Inferences
- The price anchors for a consumer AI music subscription are $8–10/mo for the entry tier and $24–30/mo for "pro control" (Suno Premier, Udio Pro). Creator tools such as Moises Premium and Splice Create Pro sit at $4–10/mo.

### Gaps
- No 2026 funding or revenue data for BandLab, Moises, ACE Studio, Soundful, AIVA, Mubert or Loudly.
- No public usage numbers for Google Flow Music or ElevenLabs Music.
