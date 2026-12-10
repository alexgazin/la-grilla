# Market leaders in mobile music creation: what they shipped and how they look and work (snapshot as of 10 December 2026)

Scope: GarageBand for iOS, Logic Pro for iPad (and the Logic Pro 13 Mac context), BandLab, Koala Sampler, FL Studio Mobile, Ableton Note (plus Move and Live), Suno, Udio, Endlesss, Splice Mobile, Moises, Hookpad/Aria and Chord ai, and 2025–2026 newcomers (ElevenMusic and others).
Date conventions: every fact carries its date where one was found. Anything from before 2025 is marked **[pre-2025]**. Third-party, aggregator or single-source claims are marked **[unverified]**.
Method note: research ran on 10 Dec 2026 using web search and page fetches. Several vendor pages (Apple release-notes archives, Ableton Note release notes) list versions without dates, so some dates are inferred and flagged as such.

---

## Q1. What did each app ship in 2025–2026, and did it adopt Liquid Glass / iOS 26 design, iPad windowing, App Intents, Live Activities or widgets?

### Takeaway
Among the market leaders, Logic Pro for iPad 4.0 (release-notes page dated 18 Nov 2026) is the only full Liquid Glass redesign found. It has a floating control bar at the bottom of the screen, glass faders and pan knobs, translucent channel strips, and glass popovers, sheets and number pads. GarageBand for iOS got only a Liquid Glass *icon* (v2.3.18, 3 Nov 2025), with no redesign inside the app through v2.3.19. No Liquid Glass mention turned up in release notes for BandLab, FL Studio Mobile 5, Koala, Ableton Note, Suno or Moises. The 2026 platform-integration moves found were Suno's: iMessage keyboard, a Share extension from Notes and Voice Memos, CarPlay, and AirPlay. I found no confirmed Live Activities or widgets in any of these apps.

### Cited Findings

#### GarageBand for iOS (Apple, free)
- **v2.3.18, 3 Nov 2025.** Apple updated GarageBand for iOS 26 with a new Liquid Glass-style icon (also used on the Mac). The release notes say only "stability improvements and bug fixes". — [MacRumors, 3 Nov 2025](https://www.macrumors.com/2025/11/03/garageband-liquid-glass-update/); [9to5Mac, 3 Nov 2025](https://9to5mac.com/2025/11/03/apple-just-updated-garageband-for-ios-26-including-new-app-icon/); [AppleInsider, 3 Nov 2025 ("minor iOS update")](https://appleinsider.com/articles/25/11/03/garageband-gets-a-minor-ios-update-iwork-still-unupdated)
- Liquid Glass did not reach the inside of the app. A MacRumors forum commenter said GarageBand's keyboard was still the iOS 18-style keyboard **[unverified user comment]**. — [MacRumors forum thread](https://forums.macrumors.com/threads/three-more-apple-apps-just-got-liquid-glass-updates.2470367/)
- Apple's GarageBand iOS release-notes page (page published 13 Aug 2026) runs to **v2.3.19**. That version fixes a crash on iPadOS 26.1 when the app is deployed through MDM with a Managed Apple Account. The 2.3.15–2.3.19 notes are all fixes: Drummer "Swing None", Undo after Drummer edits, Beat Sequencer lanes that can be reordered, and a fix so that a three-finger chord tap no longer triggers an Undo prompt. They do not mention Liquid Glass, Session Players, Stem Splitter or AI. — [Apple Support: GarageBand for iOS and iPadOS release notes](https://support.apple.com/en-us/106346)
- WebProNews ran the headline "Apple Updates GarageBand for iOS with Liquid Glass Design and MIDI Boost". Apple's own notes do not support it **[unverified aggregator]**. — [WebProNews](https://www.webpronews.com/apple-updates-garageband-for-ios-with-liquid-glass-design-and-midi-boost)
- The Mac app (10.4.14, 22 Apr 2026) also got only the Tahoe icon and bug fixes. — [9to5Mac, 22 Apr 2026](https://9to5mac.com/2026/04/22/apple-releases-garageband-update-with-macos-tahoe-app-icon/)
- Some pages show 2026 dates for GarageBand stories about "AirDrop, enhanced multitouch" (iClarified, comment page dated 5 Oct 2026) and "new Sound Library, Beat Sequencer" (appleworld.today, 15 Jul 2026). These features date from earlier GarageBand 2.x releases, so the dates are probably page labels, not release dates **[likely pre-2025; unverified]**. — [iClarified](https://www.iclarified.com/55228/apple-updates-garageband-for-ios-with-airdrop-enhanced-multitouch-more/comments); [appleworld.today](https://appleworld.today/?p=31013)

#### Logic Pro for iPad (Apple; subscription only)
- **v2.1** (date not shown; probably late 2024 **[pre-2025 likely]**): Quantec Room Simulator, mixer channel reordering, Recent Lessons row. **v2.2** (date not shown on Apple's page; covered by CDM, probably mid-2025): Learn MIDI, **Flashback Capture** ("Recover and save a spontaneous performance that otherwise may have been lost"), "Enhanced Stem Splitter", Drum and Bass Pack. — [Apple Support: release notes 1.0–3.4](https://support.apple.com/149608); [CDM: Flashback Capture](https://cdm.link/logic-pro-for-ipad-mac-flashback-capture/)
- **v3.0** (no date on Apple's page; the features match coverage of the Apple Creator Studio launch on **28 Jan 2026**, so 3.0 probably shipped then **[date inferred]**): "the all-new **Synth Player**" for keyboard and bass performances, "**Chord ID** to identify chords from any part of your song", "search for loops in the Browser using **natural language** phrases", and **Quick Swipe Comping**. — [Apple Support: release notes 1.0–3.4](https://support.apple.com/149608); [Engadget, Creator Studio available](https://www.engadget.com/apps/apple-creator-studio-is-now-available-for-13-per-month-whats-included-and-what-it-means-for-creators-130000475.html)
- Synth Player styles include Modulated Pad and Rhythmic Chords for the Keyboard Player, and Pump Bass, 808 Bass and Sequenced Bass for the Bass Player. Chord ID works on audio and MIDI regions. You can apply chords from the Chord track to a region, or region chords to the Chord track. In 3.3, Chord ID improved for single instruments and full mixes, and an active cycle area limits analysis to the cycled part of the region. — [Apple Logic Pro for iPad User Guide](https://support.apple.com/guide/logicpro-ipad/lpipc9ddd617/ipados)
- **v3.3** (no date shown): Beat Breaker filter, resonance and pan modes; Alchemy Granular Sync and formant shift; new sound pack; redesigned Flex & Follow UI. **v3.4**: bug fixes. — [Apple Support: release notes 1.0–3.4](https://support.apple.com/149608)
- **v4.0** (release-notes page "published 18 Nov 2026"): "Logic Pro for iPad has a new design built with **Liquid Glass**." The redesign covers:
  - the tracks area, track headers and ruler, and Live Loops
  - the **Mixer, with translucent channel strips and new glass faders and pan knobs**
  - the Piano Roll and Audio Editor
  - control bar buttons and window controls, plus **a new floating control bar at the bottom of the screen** and menu bar controls
  - **popovers, sheets and number pads**
  - the project browser, Sound Library, lessons and settings
  - **Play Surfaces (keyboard, Chord Strips, Guitar Strips, drum pads)** and the Step Sequencer

  4.0 also adds **Stem Splitter "Drums (Individual Kit Pieces)"**, which splits drums into kick, snare, hi-hat, toms, cymbals and other drums and percussion, grouped in a summing Track Stack. Stems now follow the original region's gain. It adds **Audio Quick Look** in the Files app (touch and hold a project to hear a preview) and a Multiple Selection button for users without a keyboard. Studio Voice is renamed Studio Sound. — [Apple Support: Logic Pro for iPad release notes](https://support.apple.com/101628)
- The App Store listing says the app requires iPadOS 26.0 or later and an A12 Bionic or later; some features need an A17 Pro or later. — [App Store: Logic Pro for iPad](https://apps.apple.com/app/logic-pro-for-ipad/id1615087040)
- Context, **Logic Pro 13 for Mac (CDM, 9 Nov 2026)**:
  - a dark theme that ignores the system setting, translucent Liquid Glass menus, and toolbar changes
  - expanded multitouch, a new Play Surface, and Sidecar to iPad
  - natural-language search and "Find Similar" in the Unified Browser
  - drum stem splitting
  - a **Gemini-powered "intelligent assistant" (beta)** that answers help questions, analyses chords, makes region and project edits, and creates Session Player regions. It needs a subscription and has usage limits.

  The iPad 4.0 notes do not mention the assistant. — [CDM, 9 Nov 2026](https://cdm.link/logic-pro-13-touch-and-intelligence/)

#### BandLab (free + Membership)
- **18 Jun 2026:** BandLab for Education 2.0 is a separate, new platform; schools are not upgraded automatically. **15 Jul 2026:** BandLab Technologies acquired **Aiode**, an "AI-powered digital music studio". **13 Aug 2026:** **Retune**, a note-level vocal editing tool. **15 Sep 2026:** mastering revamp. Every preset now has 11 intensity levels, there are 4 member-exclusive presets, and BandLab Max adds a 3-band mastering EQ. — [BandLab Technologies: Education 2.0](https://bandlabtechnologies.com/news/bandlab-for-education-2-0-launch/); [MusicTech: Education 2.0](https://musictech.com/news/music/bandlab-for-education-2/); [BandLab Technologies: Aiode acquisition](https://bandlabtechnologies.com/news/bandlab-technologies-announces-acquisition-ai-powered-digital-music-studio-aiode/); [SonicState, 13 Aug 2026](https://sonicstate.com/news/2026/08/13/bandlab-introduces-more-precise-vocal-tuning/); [AI Musicpreneur](https://www.aimusicpreneur.com/ai-tools-news/bandlab-mastering-intensity-presets-update/); [Magnetic Mag, Sep 2026](https://magneticmag.com/2026/09/bandlab-mastering-update-gives-artists-more-control-before-release/)
- **v11.36.0, 5 Nov 2026:** redesigned social post composer, several text overlays in Video Mix, unified search. The same release put effect-dial adjustments behind Membership (see Q4) **[mwm.ai; unverified]**. — [mwm.ai, 15 Nov 2026](https://mwm.ai/articles/app-updates/bandlab-music-maker-beats-v11-36-0-locks-audio-effects-behind-15-paywall-november-2026)
- A recent App Store note says volume, pan and FX Blend controls now animate "so it's easier to follow". — [App Store: BandLab](https://apps.apple.com/app/968585775)
- I found no Liquid Glass or iOS 26 design notes for BandLab.

#### Koala Sampler (elf audio; paid app + IAPs)
- **v1.4162, about May 2026:** AUv3 hosting for instruments and effects (e.g. FabFilter, Eventide), in the standalone app only. It needs the Mixer in-app purchase. — [Synth Anatomy, May 2026](https://synthanatomy.com/2026/05/koala-sampler-you-can-now-mix-your-tracks-with-auv3-effects-plugins.html); [RouteNote](https://create.routenote.com/blog/koala-sampler-update-offers-auv3-support-heralding-in-a-whole-new-world-of-plugin-possibilities/)
- The App Store listing still says "Requires iOS 13.0 or later". I found no Liquid Glass or iOS 26 redesign. — [App Store: Koala Sampler](https://apps.apple.com/us/app/koala-sampler-beat-maker/id1449584007)

#### FL Studio Mobile (Image-Line; paid app, lifetime free updates)
- **4.10, Apr 2026:** Arpeggiator note effect, SoundFont Player, Browser search. **4.10.19:** 5 Aug 2026. — [Image-Line: What's new in 4.10](https://www.image-line.com/news/whats-new-in-fl-studio-mobile-4-10-0); [Image-Line forum: 4.10.19](https://forum.image-line.com/viewtopic.php?p=1638298)
- **FL Studio Mobile 5, Oct 2026.** Image-Line calls it the biggest update since the app launched ten years ago. It adds:
  - a **Sounds tab** with thousands of free FL Cloud sounds and **no account needed**, or 2M+ sounds with an FL Cloud plan; previews stream
  - a **portrait mode** (the app rotates with the phone, with a lock option)
  - a **redesigned Playlist, editors, Channel Rack and transport bar**, a zoom-out view, faster split-screen editing, UI scaling without a restart, and a **reduced-animations mode**
  - drag and drop, paste previews, Burn Notes to Track, and Smart Solo

  The article does not mention AI or Liquid Glass. — [Image-Line: What's new in FL Studio Mobile 5](https://www.image-line.com/news/whats-new-fl-mobile-5); [DJ Mag](https://djmag.com/tech/fl-studio-announces-major-updates-fl-studio-mobile-version-5); [Rekkerd](https://rekkerd.org/fl-studio-mobile-5-brings-fl-cloud-sounds-to-your-phone/)
- **Date conflict:** the fetched Image-Line page gives **26 Oct 2026** for v5. The forum thread title gives **5.0.1 on 15 Oct 2026** (minor UI fixes and a better FL Cloud sign-in on iOS). Both cannot be right; v5 probably shipped in early or mid October 2026. — [Image-Line forum: 5.0.1](https://forum.image-line.com/viewtopic.php?f=1964&t=260871)

#### Ableton Note, Move and Live
- **Live 12.4:** public beta 10 Feb 2026, released **5 May 2026**, free for Live 12 owners. **Move 2.0 and Note 2.0** shipped with it:
  - audio clips from the library and microphone recording (Move also takes line-in or USB-C)
  - the Auto Shift and Erosion effects
  - multichannel audio from Move and Note into Live or Push Standalone
  - **Link Audio**, which can only send audio over the local network, not receive it

  — [Ableton: Live 12.4 is out now](https://www.ableton.com/en/blog/live-12-4-is-out-now/); [Ableton: Live 12.4 is coming](https://www.ableton.com/en/blog/live-12-4-is-coming)
- **Note 2.0.1:** audio tracks with loop recording and warping, input monitoring, audio-interface input selection, new add-track buttons, **piano layout as the default for melodic tracks, and C Major as the default key**. **Note 2.1.0:** warp markers, a playable piano roll, arbitrary time signatures, MIDI clips copied onto audio tracks, and **landscape on iPhone**. 2.1.1 and 2.1.2 are fixes. The notes mention iOS 26 and iPadOS 26 fixes and **iOS 27 beta** fixes, but not Liquid Glass. The page gives no dates. — [Ableton: Note release notes](https://www.ableton.com/en/release-notes/note/)
- Live's later 12.4.x builds run to 12.4.16 (30 Oct 2026) and are mostly fixes. — [Ableton: Live 12 release notes](https://www.ableton.com/de/release-notes/live-12/)

#### Suno (iOS app; requires iOS 18+)
- Mobile-tagged release notes for 2026 (newest first):
  - **2 Dec:** holiday remix
  - **17 Nov:** Visuals (song to video or lyric video)
  - **6 Nov:** Daily Song Challenge, with a Calendar in the Library
  - **23 Oct:** "built to fit the iPhone Duo screen" and AirPlay
  - **5 Oct:** Albums
  - **1 Oct:** Speech (beta)
  - **20 Aug:** offline playlists
  - **7 Aug:** Voices (record your voice once, use it on any song)
  - **15 Jul:** **iMessage keyboard integration** (make and send songs by voice or typed lyrics)
  - **7 Jul:** soccer-anthem wizard (four questions)
  - **4 Jun:** **Share from iOS Notes (as lyrics) and Voice Memos (as audio)**
  - **14 May:** "Modernized UI", Explore refresh, Vocal Gender, Memory, profile updates
  - **13 May:** **CarPlay** and Android Auto

  Earlier: **6 Feb 2025:** Extend on iOS. **[pre-2025]:** iOS launch 1 Jul 2024, Suno Scenes 16 Oct 2024. — [Suno release notes (iOS filter)](https://suno.com/release-notes?products=ios); [Suno: Updates for Suno on iOS](https://suno.com/release-notes/suno-on-ios-update)
- The 14 May 2026 "Modernized UI" note gives no detail on navigation or tab bar. It lists Create **Memory** ("remembers your last prompt"), a **Lyrics Model Selector**, Vocal Gender, pinned favourites with captions, and profile cover and bio. — [Suno: Mobile App Improvements, 14 May 2026](https://suno.com/release-notes/mobile-app-improvements)
- **v6 models, 9 Sep 2026.** WMG, BMG and Believe are named as co-developers. v6 and v6-wild are for Pro and Premier only; v6-mini is free. The models offer partial song editing, mashups, audio isolation, sampling, and prompts from text, audio, images or video. Older models are being retired. — [The Next Web, 9 Sep 2026](https://thenextweb.com/news/suno-v6-warner-bmg-believe-licensed-models)
- **Suno Studio 2.0**, a browser DAW, was announced 13 Aug 2026 and is included with Premier **[from search snippet of Suno blog; not fetched]**. It is web, not iOS. — [Suno blog](https://suno.com/blog?tag=v4)
- No Liquid Glass, widgets or Live Activities appear in Suno's notes. — [Suno release notes (iOS filter)](https://suno.com/release-notes?products=ios)

#### Udio
- **29 Oct 2025:** UMG settlement and a plan for a new licensed platform in 2026, trained only on licensed songs, with artists opting in. The current app stays up during the transition as a "walled garden" with fingerprinting and filtering, and **downloads were disabled**. — [UMG/Udio press release](https://tools.prnewswire.com/en-us/live/20813/release/20251029EN10848); [Digital Music News](https://www.digitalmusicnews.com/2025/10/29/umg-udio-deal-everything-we-know/)
- **Nov 2025:** WMG settled with Udio for a licensed service "set to launch in 2026". — [MBW](https://www.musicbusinessworldwide.com/warner-music-settles-udio-lawsuit-strikes-licensing-deal-with-ai-platform)
- I found **no confirmation that the licensed platform launched by Dec 2026** (see Gaps).

#### Endlesss
- Discontinued in May 2024 **[pre-2025]**. Wikipedia says the site later read "now in the care of HabLab". I found no successor app. — [CDM, 24 May 2024](https://cdm.link/endlesss-discontinued/); [Wikipedia: Tim Exile](https://en.wikipedia.org/wiki/Tim_Exile)

#### Splice Mobile
- The mobile app centres on **Create mode**: generate a "Stack" from 1.4M+ loops, "find your spark in seconds". It also has Splice Mic (record ideas over a Stack) and exclusive Serum 2 presets. A developer reply says Beatmaker was "temporarily removed" to make room for Create. The listing requires iOS 13.6+. I found no dated 2025–2026 changelog. — [App Store: Splice](https://apps.apple.com/app/id1108532275); [Splice blog: how to use the mobile app](https://splice.com/blog/how-to-use-splice-mobile-app/)

#### Moises
- **AI Studio, 20 Aug 2025:** generates AI "bandmates" (bass, drums and other parts) that match a single recorded instrument. — [9to5Mac, 20 Aug 2025](https://9to5mac.com/2025/08/20/moises-app-can-now-generate-ai-bandmates-based-on-a-single-instrument-recording); [MusicTech first impression](https://musictech.com/news/gear/moises-ai-studio-daw-first-impression/)
- **Jun 2026:** Moises tools built into Fender Studio Pro 8.1. — [Moises newsroom](https://moises.ai/newsroom/partnerships/moises-fender-studio-launch-integration-studio-pro); [Sound On Sound: Fender Studio Pro 8.1](https://www.soundonsound.com/news/fender-studio-pro-81-arrives)
- **Moises Studio, 2 Sep 2026:** a browser-based, real-time collaborative workspace with:
  - stem separation retrained on larger licensed datasets, covering 30+ categories
  - AI session musicians that match key, tempo and genre
  - Auto-Mixing across 20+ genres, and mastering
  - **"Agentic Mode": plain-language requests where "every step [is] visible and reversible"**
  - link sharing with live cursors and timeline comments

  Moises was Apple's 2024 iPad App of the Year **[pre-2025]**. — [Moises newsroom, Sep 2026](https://moises.ai/newsroom/product-announcements/moises-launches-studio-collaborative-workspace)

#### Hookpad / Aria and Chord ai
- Hookpad **Aria** (an AI co-writer for chords and melody, using infill) launched in **March 2024 [pre-2025]**. A Feb 2025 paper reports 318k suggestions to 3k users, of which 74k were accepted into songs. Aria is built on the Anticipatory Music Transformer, fine-tuned on 50k TheoryTab lead sheets. I found no 2026 Hookpad update. — [arXiv 2502.08122](https://arxiv.org/abs/2502.08122); [Hooktheory blog](https://www.hooktheory.com/blog/generative-ai-songwriting/)
- **Chord ai** (Nomad AI OU, © 2026 listing) offers chord recognition, beat tracking, voicings and lyrics for any song, and a real-time microphone mode. The listing requires iOS 17+. I found no dated 2026 changelog. — [App Store: Chord ai](https://apps.apple.com/app/id1446177109)

#### Newcomers in 2025–2026
- **ElevenMusic (ElevenLabs), 1 Apr 2026:** a standalone iOS app for prompt-based song creation and discovery, bringing the Eleven Music web product (Aug 2025) to the phone. Users set length, lyrics on or off, and style. They can remix other users' songs by text prompt. Stations and moods (Focus, Energy, Relax, Late Night, Cosmic, Chill), charts and trending lists come in a layout that "mirrors conventional streaming apps". — [MBW](https://www.musicbusinessworldwide.com/elevenlabs-launches-elevenmusic-ios-app-taking-on-suno-and-udio-on-mobile); [Dataconomy, 3 Apr 2026](https://dataconomy.com/2026/04/03/elevenlabs-launches-elevenmusic-for-ai-song-creation-on-iphone/)
- Smaller 2026 App Store entrants, found only through their listings **[unverified]**:
  - **Mozart AI** (idea to song plus music videos; free and paid plans with monthly credits) — [App Store: Mozart AI](https://apps.apple.com/us/app/id6758667169)
  - **MRT2 Studio** ("on-device AI instrument" for evolving instrumental music in real time) — [App Store: MRT2 Studio](https://apps.apple.com/us/app/mrt2-studio/id6790902875)

#### Third-party Liquid Glass context
- 9to5Mac's list of the first 30 Liquid Glass apps (26 Sep 2025) and BGR's roundup centre on non-music apps. Shazam got a "sleek, new Liquid Glass look". A Loopy Pro forum thread reports Liquid Glass motion and transparency glitches on iOS 26 **[user report]**. — [9to5Mac, 26 Sep 2025](https://9to5mac.com/2025/09/26/these-30-apps-feature-a-new-liquid-glass-design-for-ios-26/); [BGR](https://bgr.com/1969287/best-ios-26-apps-updated-liquid-glass-design); [Loopy Pro forum](https://forum.loopypro.com/discussion/comment/1455557/)

### Inferences
- Logic Pro for iPad 4.0 is now the **reference Liquid Glass music UI**. It keeps dense pro surfaces (tracks, mixer, piano roll) and pushes glass into the **chrome**: a floating bottom control bar, popovers, sheets, number pads, and faders and knobs as glass controls. For a chord-grid app, the matching move is glass on transport, toolbars and sheets, with the grid itself kept opaque and high-contrast.
- GarageBand's icon-only update (Nov 2025 → Aug 2026) shows that even Apple has not given its consumer music app a glass interior. A fully native iOS 26 SwiftUI songwriting app on iPhone therefore faces little direct design competition.
- Platform integration in this category goes to the **capture and share surfaces**: Suno's iMessage keyboard, Share sheet from Notes and Voice Memos, and CarPlay; Logic's Files Quick Look. It does not go to Live Activities or widgets, which none of the leaders shipped according to the sources found.
- Ableton's defaults (C Major, piano layout, add-track buttons) and landscape on iPhone in Note 2.x, plus FL Mobile 5's portrait mode and reduced-animations mode, show phone ergonomics and orientation flexibility getting real attention in 2026.

### Gaps
- No source states whether BandLab, Koala, FL Studio Mobile 5, Ableton Note, Suno, Moises or Splice use iOS 26 glass tab bars or toolbars; release notes are silent. App Store screenshots or hands-on checks would be needed.
- No evidence was found for App Intents/Shortcuts, Live Activities or Home Screen widgets in any of the listed apps. This is an absence of evidence, not proof that they lack them.
- Exact release dates for Logic Pro for iPad 2.2, 3.0, 3.3 and 3.4, and for Ableton Note 2.1.x, are not on the vendor pages.
- I found nothing on iPadOS 26 windowing (resizable windows, menu bar) beyond Logic 4.0's mention of "window controls" and "menu bar controls".
- I could not confirm whether Logic Pro for iPad 4.0 includes the Gemini intelligent assistant that ships in Logic 13 for Mac.

---

## Q2. AI features and how the AI is presented (chat vs buttons vs inline), plus provenance, undo and consent

### Takeaway
Three patterns dominate in 2026:
- **One-tap tools**: stem split, auto-mix, mastering with an intensity control, Chord ID.
- **Generators that fill a part or region**: Logic Session and Synth Players, Moises AI bandmates, Hookpad Aria infill.
- **Prompt boxes**: Suno and ElevenMusic for whole songs.

Chat or agent assistants appeared in late 2026: Logic 13's Gemini assistant (beta, Mac) and Moises Studio's Agentic Mode. Logic's assistant was harshly reviewed. Moises is the only vendor found that explicitly promises visible, reversible agent steps. Provenance in 2026 is shaped mostly by label deals: licensed models, download caps, commercial rights reserved for paid tiers, and fingerprinting. Few UI-level disclosures were found.

### Cited Findings

#### Apple (Logic Pro)
- Logic Pro for iPad 3.0 added Synth Player (AI keyboard and bass performances), Chord ID (detects chords from audio or MIDI and writes them to the Chord track) and natural-language loop search. 4.0 added Stem Splitter's per-drum-piece extraction, with results grouped in a summing Track Stack, which is non-destructive and keeps the original. — [Apple: release notes 1.0–3.4](https://support.apple.com/149608); [Apple: release notes 4.0](https://support.apple.com/101628); [Apple User Guide (Chord ID, Synth Player)](https://support.apple.com/guide/logicpro-ipad/lpipc9ddd617/ipados)
- Session Players are edited through a pattern picker and a "Follow" menu: the player follows a chosen track. 4.0 fixes include VoiceOver announcing the selected pattern's position in the picker. — [Apple: release notes 4.0](https://support.apple.com/101628)
- **Logic Pro 13 (Mac) intelligent assistant (beta, Gemini-powered, 9 Nov 2026):** a chat-style helper that answers help questions, analyses chords, edits regions and projects, and creates Session Player regions. It needs a subscription and has usage limits. CDM wrote: "the functionality gets in the way far more than it helps"; "I never did find a single task that worked effectively"; "Ask for musical advice, and you got typical, boring AI slop"; "Maybe just let us use the thing." — [CDM, 9 Nov 2026](https://cdm.link/logic-pro-13-touch-and-intelligence/)

#### BandLab
- BandLab's AI tools are **buttons and presets**. **AutoMix** (members-only) adjusts volume and panning automatically. **Voice Changer** has 17 AI voices. **SongStarter** generates song ideas, and SongStarter 2.0 runs on tokens. **Splitter** does stem separation. Mastering has 11 intensity levels per preset (Sep 2026). — [App Store: BandLab](https://apps.apple.com/app/968585775); [BandLab Help: Tokens/Credits](https://help.bandlab.com/hc/en-us/articles/55199825610777-Credits-and-Claims); [AI Musicpreneur](https://www.aimusicpreneur.com/ai-tools-news/bandlab-mastering-intensity-presets-update/)
- The acquisition of **Aiode**, an "AI-powered digital music studio" (15 Jul 2026), points to more generative features; none were announced as shipped. — [BandLab Technologies](https://bandlabtechnologies.com/news/bandlab-technologies-announces-acquisition-ai-powered-digital-music-studio-aiode/)

#### Suno
- Suno uses a **prompt and settings** form: Vocal Gender, a lyrics-model selector, and Memory of the last prompt (14 May 2026). It adds **input-modality shortcuts**: voice or typed lyrics in the iMessage keyboard (15 Jul 2026), Notes text as lyrics, and Voice Memos audio as input (4 Jun 2026). "Voices" (7 Aug 2026) records the user's voice once for reuse. Guided **wizards** include the soccer anthem from four questions (7 Jul 2026) and the Daily Song Challenge (6 Nov 2026). — [Suno release notes (iOS)](https://suno.com/release-notes?products=ios); [Suno: Mobile App Improvements](https://suno.com/release-notes/mobile-app-improvements)
- v6 (9 Sep 2026) offers partial song editing, mashups, audio isolation, sampling, and prompts from text, audio, image or video. — [The Next Web](https://thenextweb.com/news/suno-v6-warner-bmg-believe-licensed-models)
- **Provenance and consent:**
  - Suno's download policy changed on 3 Sep 2026: free songs can be played and shared but not downloaded, with 7 lifetime trial downloads that are not for commercial use. — [MBW: 5 things about Suno's BMG deal, download caps, watermarks](https://musicbusinessworldwide.com/5-things-to-know-about-sunos-bmg-licensing-deal-download-caps-watermarks-and-more); [Suno blog: downloads policy and ToS](https://suno.com/blog/suno-updates-tos)
  - Commercial rights come only with paid plans. — [Suno pricing](https://suno.com/pricing)
  - Watermarking and fingerprinting were added during litigation. — [The Next Web](https://thenextweb.com/news/suno-v6-warner-bmg-believe-licensed-models)

#### Udio
- The planned licensed platform requires **artists to opt in**. It uses fingerprinting and filtering, inputs are limited to pre-approved licensed sources, and downloads are restricted. — [Digital Music News](https://www.digitalmusicnews.com/2025/10/29/umg-udio-deal-everything-we-know/); [Digital Music News, 20 Nov 2025](https://www.digitalmusicnews.com/2025/11/20/will-udio-still-exist-in-2026/)

#### Moises
- AI Studio (Aug 2025) generates parts that match a recording. Moises Studio (Sep 2026) adds:
  - **Agentic Mode**: plain-language comping, cleanup and effect chains, "every step visible and reversible"
  - 30+ stem categories, AI session musicians, Auto-Mix and mastering
- **Consent statements:** "We don't train on anything our users upload." Training uses licensed content only. Custom Voice Models are private by default and not used without permission. — [Moises newsroom, Sep 2026](https://moises.ai/newsroom/product-announcements/moises-launches-studio-collaborative-workspace); [9to5Mac, Aug 2025](https://9to5mac.com/2025/08/20/moises-app-can-now-generate-ai-bandmates-based-on-a-single-instrument-recording)

#### Hookpad Aria
- **Inline infill** inside the chord and melody editor: select a region and Aria writes chords, melody or both, which the user accepts or rejects. 74k of 318k suggestions were accepted, about 23% **[my calculation from the paper's figures]**. Aria's ToS says user data is shared "to improve Aria". — [arXiv 2502.08122](https://arxiv.org/abs/2502.08122); [Hookpad Aria ToS](https://hooktheory.com/hookpad/aria-tos); [Hookpad Plus](https://www.hooktheory.com/hookpad/plus)

#### Chord ai
- **Recognition-only AI:** chords, beats, voicings and lyrics from any song or the live microphone. Advanced chord types, slash chords and voicing recognition are Pro-only. — [App Store: Chord ai](https://apps.apple.com/app/id1446177109)

#### Splice
- **Create mode** generates a loop Stack from the catalogue with AI. Some reviewers objected and asked for the classic version back. — [App Store: Splice](https://apps.apple.com/app/id1108532275)

#### ElevenMusic
- **Prompt-based** creation with toggles (length, lyrics, style) and text-prompt remixing of other users' songs. Its licensing (Merlin, Kobalt) is positioned against Suno and Udio. — [MBW](https://www.musicbusinessworldwide.com/elevenlabs-launches-elevenmusic-ios-app-taking-on-suno-and-udio-on-mobile)

### Inferences
- Users and press tolerate **scoped, single-purpose AI actions** (split, detect chords, generate a bass part that follows a track, master at intensity N) and **inline suggestions you can accept or reject** (Aria). **Open-ended chat assistants** attached to a DAW were the most criticised AI presentation of 2026 (Logic 13). For a Claude co-author this argues for these UI choices:
  - suggestions anchored to grid cells, sections or bars, with preview, accept and reject
  - visible step lists and one-tap revert, as in Moises's "every step visible and reversible"
  - chat as a secondary surface, not the main one
- Consent and training statements are now a **differentiator** (Moises: "we don't train on uploads"; ElevenMusic and Udio: licensed, opt-in). A Claude-based app should say plainly what is sent to the model, whether it is used for training, and who owns the output.
- Non-destructive AI output is the norm among pro tools: Logic's Track Stack for stems and Session Player regions that stay editable. Generated chords and parts should land as normal editable cells or regions, not baked audio.

### Gaps
- No source describes **visual provenance markers** (badges such as "AI-generated" on regions or clips) in any of these apps.
- I could not confirm whether Logic for iPad has any chat assistant, or how Session Player generation is undone beyond standard Undo.
- I found no source on how Suno's iOS app presents watermark or commercial-rights status in the UI.
- Voice-to-instrument (hum to MIDI) features in these apps in 2025–2026 were not found, apart from Suno's voice and lyrics capture and Voices.

---

## Q3. Core UX: first sound, navigation, chords and song structure, mixer and editors on phone, collaboration and sharing, export

### Takeaway
In 2026 leaders shorten the time to a first sound with **defaults and catalogues**:
- Note: C Major, piano layout, add-track buttons.
- FL Mobile 5: free sounds with no account.
- Splice: Create mode stacks "in seconds".
- Suno: Memory, daily challenges, wizards.

Chords and structure are handled best by Apple: Chord track, Chord ID, Chord Strips and Guitar Strips, and Session Players that follow a track. Collaboration moved to **browser real-time workspaces** (Moises Studio, Suno Studio) and **local-network audio** (Ableton Link Audio). Endlesss-style live jamming has no successor.

### Cited Findings
- **First sound and onboarding:**
  - Ableton Note 2.0.1 made "piano layout the default for melodic tracks" and "C Major the default key" and added "new add-track buttons". — [Ableton Note release notes](https://www.ableton.com/en/release-notes/note/)
  - FL Studio Mobile 5's Sounds tab gives all users thousands of sounds "without an account", plus a free FL Cloud trial in the app. — [Image-Line](https://www.image-line.com/news/whats-new-fl-mobile-5)
  - Splice's Create mode builds a Stack from 1.4M loops and promises "find your spark in seconds". — [App Store: Splice](https://apps.apple.com/app/id1108532275); [Splice blog](https://splice.com/blog/how-to-use-splice-mobile-app/)
  - Suno Create "remembers your last prompt" (May 2026). Daily Song Challenge prompts (Nov 2026) and the four-question anthem wizard (Jul 2026) act as guided starts. — [Suno release notes](https://suno.com/release-notes?products=ios)
  - ElevenMusic gives 7 free songs a day from a prompt with length, lyrics and style options. — [MBW](https://www.musicbusinessworldwide.com/elevenlabs-launches-elevenmusic-ios-app-taking-on-suno-and-udio-on-mobile)
- **Navigation:**
  - Logic for iPad 4.0 has a **floating bottom control bar**, menu bar controls and window controls. — [Apple: release notes 4.0](https://support.apple.com/101628)
  - ElevenMusic's layout "mirrors conventional streaming apps", with discovery stations and charts. — [MBW](https://www.musicbusinessworldwide.com/elevenlabs-launches-elevenmusic-ios-app-taking-on-suno-and-udio-on-mobile)
  - Suno's May 2026 refresh reworked Explore, profiles and playlists. — [Suno: Mobile App Improvements](https://suno.com/release-notes/mobile-app-improvements)
  - FL Mobile 5 redesigned the Playlist, Channel Rack and transport bar, and added a zoom-out view and faster split-screen editing. — [Image-Line](https://www.image-line.com/news/whats-new-fl-mobile-5)
- **Chords and song structure:**
  - Logic for iPad: a Chord track and Chord ID, applied in either direction between regions and the track, with cycle-limited analysis since 3.3. Play Surfaces include **Chord Strips and Guitar Strips** (glass in 4.0). Session Players follow tracks and the chord progression. — [Apple User Guide](https://support.apple.com/guide/logicpro-ipad/lpipc9ddd617/ipados); [Apple: release notes 4.0](https://support.apple.com/101628)
  - Note 2.1.0 added arbitrary time signatures and a playable piano roll. — [Ableton Note release notes](https://www.ableton.com/en/release-notes/note/)
  - Hookpad edits chords and melody in Roman-numeral, key-aware form, with Aria infill. — [arXiv 2502.08122](https://arxiv.org/abs/2502.08122)
  - Chord ai detects chords from songs or the microphone, with a library of 100k+ guitar and 10k+ ukulele positions. — [App Store: Chord ai](https://apps.apple.com/app/id1446177109)
- **Mixer and editors:**
  - Logic for iPad 4.0 mixer: translucent channel strips, glass faders and pan knobs. Number pads for value entry are glass too. — [Apple: release notes 4.0](https://support.apple.com/101628)
  - BandLab's volume, pan and FX Blend controls now animate so changes are easier to follow. — [App Store: BandLab](https://apps.apple.com/app/968585775)
  - FL Mobile 5 has UI scaling without a restart and a reduced-animations mode. — [Image-Line](https://www.image-line.com/news/whats-new-fl-mobile-5)
  - Logic for iPad 4.0 has a Multiple Selection button for users without a keyboard. — [Apple: release notes 4.0](https://support.apple.com/101628)
- **Collaboration and sharing:**
  - Moises Studio (Sep 2026): link-shared projects, simultaneous editing, live cursors, timeline comments. — [Moises](https://moises.ai/newsroom/product-announcements/moises-launches-studio-collaborative-workspace)
  - Ableton Link Audio sends Note or Move audio to Live or Push on the local network (send only). — [Ableton](https://www.ableton.com/en/blog/live-12-4-is-coming)
  - BandLab announced collaboration tools (undated Rekkerd report). — [Rekkerd](https://rekkerd.org/bandlab-launches-new-collaboration-tools/)
  - Suno added Albums, Visuals, profile pins that others can play and remix, and the iMessage keyboard. — [Suno release notes](https://suno.com/release-notes?products=ios)
  - Endlesss, the main real-time mobile jam app, shut in May 2024 **[pre-2025]**. — [CDM](https://cdm.link/endlesss-discontinued/)
- **Export and handoff:**
  - Note and Move send multichannel audio to Live and Push, and Note sets can be shared with Move (Note 1.2, **[likely pre-2025]**). — [Ableton](https://www.ableton.com/en/blog/live-12-4-is-out-now/); [Ableton Note release notes](https://www.ableton.com/en/release-notes/note/)
  - Logic 4.0 offers Audio Quick Look of projects in Files. — [Apple: release notes 4.0](https://support.apple.com/101628)
  - Suno downloads are capped by plan (Free 0, Pro 20/month, Premier 60, Platinum 120). — [Suno pricing](https://suno.com/pricing)
  - BandLab has a Distribution & Opportunities offering. — [App Store: BandLab](https://apps.apple.com/app/968585775)

### Inferences
- Opinionated defaults (key, layout, add-track buttons) plus an account-free sound catalogue are the 2026 baseline for a first sound. A chord-grid app should open on a playable grid in a sensible key with sound loaded, before sign-in or any paywall.
- Apple's model (Chord track, Chord Strips and Guitar Strips, players that follow the chords) is the closest analogue to a chord-grid songwriting app. Its AI (Chord ID, Session Players) is presented as **structure-aware tools**, not chat. That is the bar for a Claude co-author working on sections and chords.
- Social and discovery surfaces (profiles, albums, challenges, remixes) now come standard in AI-generation apps. Pro DAWs avoid them.

### Gaps
- No 2025–2026 source describes GarageBand's or BandLab's current first-run flow in detail; GarageBand's pre-2025 instrument-browser launch screen presumably still applies.
- I found no detailed description of phone-sized mixer UIs in BandLab, Note or FL Mobile 5 beyond the release-note bullets.
- I found no information on DAWproject or MIDI export changes in these apps in 2025–2026.

---

## Q4. Monetisation and paywalls: free-tier limits, price points, trials, and how and when the paywall appears

### Takeaway
The market splits into:
- **Free, subsidised by the platform**: GarageBand.
- **Premium one-off purchase plus add-ons**: Koala, FL Studio Mobile, Ableton Note.
- **Subscription bundles**: Logic via Apple Creator Studio at $12.99/month or $129/year since 28 Jan 2026.
- **Freemium membership with tokens**: BandLab at about $14.95/month.
- **Credit and download-capped AI subscriptions**:
  - Suno Pro $10, Premier $30, Platinum $120 per month (lower per month on annual billing)
  - ElevenMusic $9.99/month
  - Moises from $5.99/month
  - Hookpad Aria +$14.99/month

The most visible paywall controversy of 2026 is BandLab moving effect-parameter controls behind Membership in Nov 2026.

### Cited Findings
- **GarageBand:** free on the App Store. — [9to5Mac](https://9to5mac.com/2025/11/03/apple-just-updated-garageband-for-ios-26-including-new-app-icon/)
- **Logic Pro for iPad / Apple Creator Studio:**
  - Announced 13 Jan 2026, available **28 Jan 2026** at **$12.99/month or $129/year (US)**. It bundles Final Cut Pro, Logic Pro, Pixelmator Pro, Motion, Compressor and MainStage.
  - Logic for iPad is subscription-only and previously cost $4.99/month on its own. AppleInsider notes the iPad price "more than doubled". Existing subscribers keep their plans. Mac one-time purchases remain ($199 Logic Pro).
  - Logic 13's Gemini assistant needs a subscription and has usage limits (Nov 2026).

  — [MacRumors, 28 Jan 2026](https://macrumors.com/2026/01/28/apple-creator-studio-now-available); [TechCrunch, 13 Jan 2026](https://techcrunch.com/2026/01/13/apple-launches-creator-studio-bundle-of-apps-for-12-99-per-month); [AppleInsider, 13 Jan 2026](https://appleinsider.com/articles/26/01/13/apple-creator-studio-brings-new-apps-features-and-subscription-pricing-to-mac-and-ipad); [Engadget](https://www.engadget.com/apps/apple-creator-studio-is-now-available-for-13-per-month-whats-included-and-what-it-means-for-creators-130000475.html); [CDM](https://cdm.link/logic-pro-13-touch-and-intelligence/)
- **BandLab:**
  - **Membership pricing:** $14.95/month, or $99 for the first year on the annual plan, renewing at $149.50. Students get 40% off the annual plan through Student Beans. — [BandLab Help: Membership FAQ](https://help.bandlab.com/hc/en-us/articles/20758981227033-BandLab-Membership-FAQ)
  - **Tiers and Splitter:** BandLab's blog (updated 16 Nov 2026) refers to **Pro and Max** tiers, with a 7-stem Splitter (guitar, strings, piano) on Pro and Max; the FAQ lists 6-track Splitter. The two sources may be from different times. — [BandLab blog: Membership](https://blog.bandlab.com/bandlab-membership/); [BandLab Help: Membership FAQ](https://help.bandlab.com/hc/en-us/articles/20758981227033-BandLab-Membership-FAQ)
  - **SongStarter 2.0 tokens:** $8.99 for 2,000, $19.99 for 5,000, $79.99 for 20,000. — [BandLab Help: Credits and Claims](https://help.bandlab.com/hc/en-us/articles/55199825610777-Credits-and-Claims)
  - **v11.36.0 (5 Nov 2026):** One Knob processors, Visual EQ and Vocal Verb adjustments, and effect chains of more than 10 modules now require Membership Pro, listed at $14.99/month or $149.99/year. Presets that use restricted modules became read-only for free users. A Reddit thread reports "recurring billing popups when adjusting dials" **[mwm.ai; unverified]**. — [mwm.ai, 15 Nov 2026](https://mwm.ai/articles/app-updates/bandlab-music-maker-beats-v11-36-0-locks-audio-effects-behind-15-paywall-november-2026)
  - Earlier 2026 mwm.ai headlines: "v11.22.1 adds aggressive new membership tier sparking user backlash" (Apr 2026) and "v11.23.0 paywalls beat samples and adds aggressive ads" (May 2026) **[unverified; not fetched]**. — [mwm.ai, Apr 2026](https://mwm.ai/articles/bandlab-v11-22-1-adds-aggressive-new-membership-tier-sparking-user-backlash-in-april-2026); [mwm.ai, May 2026](https://mwm.ai/articles/bandlab-v11-23-0-paywalls-beat-samples-and-adds-aggressive-ads-may-2026)
- **Suno** (pricing page fetched 10 Dec 2026):

  | Plan | Price per month (monthly / annual billing) | Song credits | Downloads per month | Models | Studio | Commercial rights | Stem separation |
  |---|---|---|---|---|---|---|---|
  | Free | $0 | 50 per day | none | v6-mini | no | no | none |
  | Pro | $10 / $8 ($96 a year) | 2,500 | 20 | v6 and v6-wild | no | yes | 2 types |
  | Premier | $30 / $24 ($288 a year) | 10,000 | 60 | v6 and v6-wild | yes | yes | 3 types |
  | Platinum | $120 / $100 | 15,000 + 20,000 visual credits | 120 | v6 and v6-wild | yes | yes | 3 types |

  Extra credits and downloads can be bought, and credits do not roll over. — [Suno pricing](https://suno.com/pricing)
  - Free users had a one-time allowance of 7 lifetime trial downloads under the Sep 2026 policy. MBW reported Premier users of Suno Studio have no download limits **[reported; not shown on the pricing page]**. — [MBW](https://musicbusinessworldwide.com/5-things-to-know-about-sunos-bmg-licensing-deal-download-caps-watermarks-and-more)
- **ElevenMusic:** free, 7 songs a day (remixes count). Pro is **$9.99/month or $95.90/year** for up to 500 tracks a month and 500+ GB of storage. — [MBW](https://www.musicbusinessworldwide.com/elevenlabs-launches-elevenmusic-ios-app-taking-on-suno-and-udio-on-mobile)
- **Moises:** free to start; paid plans from **$5.99/month (US)**, which raise AI usage and storage. — [Moises newsroom, Sep 2026](https://moises.ai/newsroom/product-announcements/moises-launches-studio-collaborative-workspace)
  - Third-party figures: Premium $5.99/month or $39.99/year, Pro $29.99/month; free tier of 5 songs a month up to 5 minutes each, plus 60 AI Studio credits **[unverified]**. — [lilachbullock.com](https://www.lilachbullock.com/is-moises-free/)
- **Hookpad Aria:** add-on at **+$14.99/month**; free Hookpad includes 10 Aria infills a day. — [Hookpad Plus](https://www.hooktheory.com/hookpad/plus)
- **Chord ai:** Pro at $10.99/month or $69.99/year (US listing), plus family tiers. One reviewer says the free tier is limited to 40 downloaded songs **[user review]**. — [App Store: Chord ai](https://apps.apple.com/app/id1446177109)
- **Ableton Note:** $9.99 (US) / £8.99 (UK) as a paid upfront app, up from $5.99 at launch in 2022 **[launch price pre-2025]**. — [App Store UK: Ableton Note](https://apps.apple.com/gb/app/ableton-note/id1633243177); [Engadget, 2022](https://www.engadget.com/ableton-note-iphone-ios-app-082733958.html)
- **Koala Sampler:** a paid app. AUv3 hosting needs the Mixer IAP, $4.99 per Synth Anatomy; one US listing snapshot showed $9.99 **[price inconsistent]**. — [Synth Anatomy](https://synthanatomy.com/2026/05/koala-sampler-you-can-now-mix-your-tracks-with-auv3-effects-plugins.html)
- **FL Studio Mobile:** "Lifetime Free Updates" for owners (v5 free to existing users). The FL Cloud subscription unlocks the 2M+ sound library and has a free trial in the app. — [Image-Line](https://www.image-line.com/news/whats-new-fl-mobile-5)

### Inferences
- The two models users accept without backlash are **upfront purchase plus free updates** (FL Studio Mobile, Note, Koala) and **clear AI usage tiers** (Suno, ElevenMusic). **Retroactively gating controls that used to be free** (BandLab, Nov 2026) produced the year's biggest rating drop, if the mwm.ai figures hold.
- Paywalls in 2026 increasingly sit at the **point of export or commercial use** (Suno download caps and commercial rights) or on **AI usage volume** (credits, tokens, daily limits). Basic creation stays free. For a Claude co-author this suggests free manual chord-grid writing plus a generous daily AI allowance, with paid tiers for volume or export, and no locks on parameters users already have.
- Apple's $12.99/month bundle sets the price ceiling for "pro" music on iPad. A focused songwriting app likely has to price well below it, in the $5–10/month range of Moises, ElevenMusic and Suno Pro.

### Gaps
- Exact BandLab tier structure as of Dec 2026 (Pro vs Max prices and features) is not confirmed from an official page; the blog page fetch returned empty.
- I did not determine *when* paywalls appear in the flow (on launch, after first export, or on first AI use) for Suno, BandLab, Moises or ElevenMusic; no source described paywall timing.
- I could not verify Koala Sampler and FL Studio Mobile base prices in Dec 2026.

---

## Q5. What users praise and complain about in 2025–2026

### Takeaway
Complaints cluster around:
- **paywall creep and ads** (BandLab)
- **AI replacing manual tools users liked** (Splice Create replacing Beatmaker)
- **AI assistants that get in the way** (Logic 13)
- **download and ownership restrictions** in licensed AI (Udio, and Suno's caps)
- **price increases** (Logic for iPad via Creator Studio)
- **latency** (Ableton Note pads)

Praise goes to fast touch workflows, modest one-off prices, and free updates.

### Cited Findings
- **BandLab:**
  - The Nov 2026 effect paywall dropped the average rating from 4.22 to 3.42. Quoted 1-star review: "Why did you have to make it so I have to buy the membership to adjust almost every effect?" Another review says "years of music" were lost to creeping paywalls **[mwm.ai; unverified]**. — [mwm.ai](https://mwm.ai/articles/app-updates/bandlab-music-maker-beats-v11-36-0-locks-audio-effects-behind-15-paywall-november-2026)
  - App Store reviews mention crashes when starting or opening projects, and ads that get in the way. — [App Store: BandLab](https://apps.apple.com/app/968585775)
- **Splice Mobile:** reviewers objected to the AI-driven Create mode replacing Beatmaker and asked for "the classic version back". — [App Store: Splice](https://apps.apple.com/app/id1108532275)
- **Logic Pro 13 assistant:** "the functionality gets in the way far more than it helps". CDM praised the touch features as "really good". — [CDM, 9 Nov 2026](https://cdm.link/logic-pro-13-touch-and-intelligence/)
- **Apple Creator Studio:** the iPad Logic price "more than doubled" ($4.99 → $12.99, bundled). AppleInsider called the bundle "a boon and a bargain, but far from being for everyone". — [AppleInsider](https://appleinsider.com/articles/26/01/13/apple-creator-studio-brings-new-apps-features-and-subscription-pricing-to-mac-and-ipad); [AppleInsider opinion](https://appleinsider.com/articles/26/01/13/apple-creator-studio-is-a-boon-and-a-bargain----but-is-far-from-being-for-everyone)
- **Udio:** the user "mutiny" after downloads were disabled (Nov 2025) forced a brief 48-hour download window. Commentators asked whether creators would leave for unrestricted platforms. — [Digital Music News, 20 Nov 2025](https://www.digitalmusicnews.com/2025/11/20/will-udio-still-exist-in-2026/); [Yahoo/AP](https://www.yahoo.com/news/articles/ai-song-generator-udio-offers-132621881.html)
- **Ableton Note:** opinions on value are split. One reviewer called it "leagues above similar apps especially for such a minimal price"; another said it "doesn't seem worth it even for $7". One user reports "so much latency on the pads, that it is barely usable" **[App Store user reviews]**. — [App Store UK: Ableton Note](https://apps.apple.com/gb/app/ableton-note/id1633243177)
- **GarageBand:** users noticed that the iOS 26 update changed only the icon, and the keyboard stayed iOS 18-style **[forum comment]**. — [MacRumors forum](https://forums.macrumors.com/threads/three-more-apple-apps-just-got-liquid-glass-updates.2470367/)
- **Liquid Glass in pro audio apps:** a Loopy Pro forum user reported motion and transparency issues under iOS 26 **[user report]**. — [Loopy Pro forum](https://forum.loopypro.com/discussion/comment/1455557/)

### Inferences
- Users punish **taking away manual control** (BandLab parameter locks, Splice removing Beatmaker) more than they reward new AI. AI should be added as an extra path, and the manual chord-grid workflow should stay complete and free.
- Glass-heavy UI in audio apps carries real risks for legibility and motion (Loopy Pro report). This supports a Reduce Transparency / Reduce Motion-aware design and keeping data surfaces opaque, in line with FL Mobile 5's reduced-animations mode.

### Gaps
- I could not fetch Reddit threads directly. Reddit sentiment comes second-hand through mwm.ai and the press.
- I found no 2025–2026 user-review summaries for Suno's iOS app, ElevenMusic, Moises mobile, Koala or FL Studio Mobile 5.
- No reviews of Logic Pro for iPad 4.0's Liquid Glass redesign were found yet (it is about three weeks old).

---

## Q6. Industry trend pieces on 2026 mobile music app trends

### Takeaway
Few rigorous trend pieces exist. Market reports and vendor blogs point to four trends: **mobile-to-desktop hybrid workflows**, **AI-assisted creation**, **pro-level features on phones**, and **collaboration and sharing**. The primary sources above add four 2026-specific shifts: **licensed AI models** (Suno v6 with WMG, BMG and Believe; Udio opt-in; ElevenMusic with Merlin and Kobalt; Moises licensed-only), **agentic assistants inside DAWs** (Logic 13 with Gemini; Moises Agentic Mode), **browser real-time collaborative DAWs** (Moises Studio, Suno Studio 2.0), and **social and discovery layers in AI apps**.

### Cited Findings
- Coherent Market Insights names the "rising interconnectivity between mobile music applications and desktop DAWs" and "rapid expansion of AI-driven creation tools" as top trends. It sizes the smartphone music production software market at about USD 98M (2025), with a 10.3% CAGR for 2026–2034 **[vendor market report; figures vary between firms]**. — [Coherent Market Insights](https://www.coherentmarketinsights.com/industry-reports/smartphone-music-production-software-market)
- SOUNDRAW's blog says mobile apps "made a solid comeback in 2024 and 2025" thanks to more computing power **[vendor blog]**. — [SOUNDRAW blog](https://soundraw.io/blog/post/why-more-musicians-are-turning-to-mobile-apps-for-music-production)
- Rokform: "iOS is still the king of low latency and app variety, but Android is finally catching up" **[retail blog]**. — [Rokform](https://www.rokform.com/blogs/rokform-blog/best-music-making-apps)
- Roundups: Splice's "The best mobile music production apps and gear (2026)" and Thomann's "Best Apps for Musicians in 2026". Some pages carry 2026 headers over older content. — [Splice blog](https://splice.com/blog/?p=31360); [Thomann](https://www.thomannmusic.com/blog/inspire/best-apps-for-musicians/)
- **Licensing shift:**
  - WMG settled with Suno in Nov 2025, and Suno launched v6 co-developed with WMG, BMG and Believe on 9 Sep 2026. — [MBW](https://www.musicbusinessworldwide.com/warner-music-group-settles-with-suno-strikes-first-of-its-kind-deal-with-ai-song-generator/); [The Next Web](https://thenextweb.com/news/suno-v6-warner-bmg-believe-licensed-models)
  - UMG and WMG settled with Udio (Oct and Nov 2025). — [UMG/Udio press release](https://tools.prnewswire.com/en-us/live/20813/release/20251029EN10848); [MBW](https://www.musicbusinessworldwide.com/warner-music-settles-udio-lawsuit-strikes-licensing-deal-with-ai-platform)
  - ElevenMusic launched with Merlin and Kobalt deals in place. — [MBW](https://www.musicbusinessworldwide.com/elevenlabs-launches-elevenmusic-ios-app-taking-on-suno-and-udio-on-mobile)
- **Agentic assistants:** Logic 13's Gemini assistant (Nov 2026) and Moises Agentic Mode (Sep 2026). — [CDM](https://cdm.link/logic-pro-13-touch-and-intelligence/); [Moises](https://moises.ai/newsroom/product-announcements/moises-launches-studio-collaborative-workspace)
- **Hybrid and handoff:** Ableton Link Audio and multichannel streaming from Note and Move into Live (May 2026). FL Cloud Sounds shared between desktop and mobile (Oct 2026). — [Ableton](https://www.ableton.com/en/blog/live-12-4-is-out-now/); [Image-Line](https://www.image-line.com/news/whats-new-fl-mobile-5)
- **Subscription consolidation:** Apple Creator Studio (Jan 2026). — [TechCrunch](https://techcrunch.com/2026/01/13/apple-launches-creator-studio-bundle-of-apps-for-12-99-per-month)

### Inferences
- The 2026 field splits into **(a) pro touch DAWs** that add scoped AI (Logic, FL, Note, Koala, BandLab) and **(b) AI-first song generators** that add social and remix features (Suno, ElevenMusic, Udio). A chord-grid app with a Claude co-author sits between them: songwriting structure (chords, sections, lyrics) is the gap neither side covers well on iPhone. Hookpad Aria is the closest analogue but is web-centred with an older UI.
- Design differentiation on iOS 26 is open. Apart from Logic for iPad 4.0, none of the leaders shows evidence of a native Liquid Glass phone UI, so a fully native SwiftUI iOS 26 app has visible headroom.

### Gaps
- I found no independent trend report (Midia, Goldman "Music in the Air", or similar) covering 2026 mobile creation apps specifically.
- I found no app-ranking or download data for 2025–2026 (Sensor Tower, Appfigures) comparing these apps.
- I found no confirmation of the Udio licensed platform launch by Dec 2026, so its 2026 status is unknown (the current app runs in "walled garden" transition mode, per Oct 2025 sources).
