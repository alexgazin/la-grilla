# Physical release acceptance record

## Build 61 on a physical iPhone · mastering 2.0, MIDI matrix, old-iPhone profiling, permissions (group M)

Software under test: mastering 2.0 (Mixer › master menu › Mastering…; Export's master line), the kernel's master stage (`Master2.cpp`: 3-band glue, character, width with mono bass, the C++ true-peak ceiling, `lg_master2_meter`), the measurement (`MasteringAnalysis.swift`: two offline renders, then the stage alone per target). On Linux: `Tests/master2_test.cpp` (crossover flat within 0.023 dB; 12 target runs within 0.27 LU; true peak −1.40 dBTP by the meter, at most −1.03 dBTP by an 8× reference; letting go and "A" equal the classic master bit for bit; 0 allocations) and `Mastering2Tests`, `TruePeakParityTests` (the C++ ceiling equals the Swift export stage sample for sample). Every cell is **Pending** until an identified device session is recorded.

| Check | Evidence to collect | Status |
| --- | --- | --- |
| Each target on three real songs (a sparse ballad, a dense beat, a song with audio tracks) | Measure, Apply, export WAV; the exported file measured by an external BS.1770-4 meter: within ±0.5 LU of −14 / −16 / −9 / −16 LUFS (or the "too loud" advice shown), true peak ≤ −1.0 dBTP | Pending |
| Live equals export | Record the iPhone's output (wired, or the screen recording's internal audio) while the mastered song plays; null it against the export after aligning: residual ≤ −60 dB outside the first 20 ms | Pending |
| A/B at equal loudness | "A · Before" and "B · After" switch without a click (30 ms); with "Compare at equal loudness" the louder side comes down by the shown amount (external meter on the output within 0.5 LU); "Listen in mono" sums both | Pending |
| Apply, Undo, letting go while playing | Apply and one Undo while the song plays: no click or dropout when the stage engages or lets go (20 ms); the master fader still moves the level and the peak stays ≤ −1 dBTP after it | Pending |
| Meters | Song loudness, loudest moment, range and width update at 30 Hz while listening, from the measurement otherwise; VoiceOver reads each meter as one element with words | Pending |
| CPU on an iPhone 11 or SE 2 | Dense song (8 tracks, studio mix) with mastering for 10 minutes at a 256-frame buffer: 0 overloads; render callback p99 ≤ 60 % of the buffer with mastering on (see docs/release/PERFORMANCE_PLAN.md) | Pending |
| MIDI device matrix | docs/MIDI_QA.md, build 61 matrix: USB, BLE, MPE, MIDI out, plug-in tracks, room rows filled in with evidence files | Pending |
| Profiling plan on the iPhone 11 / SE 2 and an A15+ iPhone | Every scenario of docs/release/PERFORMANCE_PLAN.md recorded with `scripts/device/profile.sh` and its budget verdict | Pending |
| Permissions only when needed | Fresh install: launch, the first screen, What's New and the studio show no system prompt (`Build61WelcomeUITests.testNoPermissionPrompts` on the simulator); the microphone is asked on the first Record, the local network after "Continue" on the room's explainer, notifications on the first "Minimize" of a separation, each with its explanation | Pending |

## Build 60 on a physical iPhone · latency lab, low-latency mode, Bluetooth, MIDI devices

Software under test (group L): the latency lab (Settings › Timing › Latency check; the route alert's "Check latency"; Jam's route badge), its GCC-PHAT analysis (`Tests/latency_lab_test.cpp` on Linux: ±0.1 ms clean, ±0.5 ms with noise or a room, 0.0015 ms spread over 16 repeats), the per-route calibration it writes (`studio.routeLatency`), the touch → sound test, the verify step and the low-latency mode (64 frames on iPhone 13 and newer, 128 on the iPhone 11 family and SE 2, fallback when blocks run over budget). The probe and its host-time stamps come from the kernel (group K, `lg_latency_probe`); before that lands the lab can only show "The check was interrupted". Every cell is **Pending** until an identified device session is recorded.

**Reference.** For each route, compare the lab with an external measurement of the same round trip: a loopback cable (wired or USB) or an external microphone recording the speaker and an independent click, analysed with `scripts/device/pad_latency.py`. Record model, iOS, route, sample rate, the I/O buffer the lab reports and the low-latency mode's state.

| Check | Evidence to collect | Status |
| --- | --- | --- |
| Loopback, iPhone speaker, phone on a table | 5 measurements: values, spread, "iOS says" difference; external reference; accepted within 1 ms of the reference | Pending |
| Loopback, wired headphones (earbud on the mic) and USB interface (output looped to input) | Same as speaker, per route; the saved list shows one value per output | Pending |
| Bluetooth headphones | The lab shows the Bluetooth explanation, Measure is disabled, "Tap it in by hand" still works; the route alert says "Check latency" and opens the lab | Pending |
| Noisy room, covered mic, a call during the check, microphone denied | "Noisy", "silent", "interrupted" and "microphone" notices; nothing is saved | Pending |
| Recording after calibration | Verify passes (within ±5 ms); a real take against the metronome lands within ±5 ms of the beat on each route | Pending |
| Touch → sound in the lab against `pad_latency.py --single-mic` | 3 × 16 taps: lab median/p95 within 2 ms of the external analysis; touch → engine from the kernel stamps | Pending |
| Low-latency mode: actual buffer read back | iPhone 13 or newer (64 frames ≈ 1.3 ms), iPhone 11 and SE 2 (128 frames ≈ 2.7 ms): the lab's "Buffer" value, `ioBufferDuration` in the diagnostics | Pending |
| Low-latency mode in Jam, Perform and while recording | Pad touch → sound with the mode off and on (lab touch test); no click or dropout when entering and leaving Jam; normal buffer elsewhere | Pending |
| Fallback under load | 8 audio chains, 2 tuned lanes and harmonies on an iPhone 11 with the mode on: either no over-budget blocks, or the toast "The iPhone couldn't keep up…" and the switch off; playback continues | Pending |
| MIDI devices (docs/MIDI_QA.md, build 60 plan) | USB keyboard, BLE controller, MPE controller rows filled in | Pending |

## Build 44 on a physical iPhone · pads, keys and note resize

Software changes under test: one gain structure for the built-in keybed (live = recorded = WAV, `Tests/keyboard_level_test.cpp`), one attack per pad/step when recording over a sounding step (`SingleAttackRecordingTests`) and a resize readout that stays above or beside the finger (`NoteGesturePreviewTests`). No physical result exists yet; every cell below is **Pending** until an identified device session is recorded.

**Protocol for each route (speaker, wired/USB, Bluetooth).** Record three series of 32 hits per route. Use a shared time reference: a contact microphone or piezo on the glass on channel 1 and the output (line or acoustic microphone) on channel 2. Alternatively, one external microphone can hear both the finger click and the sound. Record the model, iOS, route, sample rate, I/O buffer, tempo, quantization and recording method with every take. Analyse each WAV with `python3 scripts/device/pad_latency.py take.wav --route … --model … --ios … --rate … --buffer … --bpm … --quantize … --build 44 --method … --json take.json`. The script reports the median, p95, IQR/min/max, misses, duplicate attacks and the measurement uncertainty. Measure build 43 under the same conditions and compare the two builds with `--compare 43.json 44.json`. Measure the first hit after opening and after a pause separately from a warmed-up series.

| Check | Evidence to collect | Status |
| --- | --- | --- |
| Pad touch → sound, speaker | 3 × 32 hits, 43 vs 44, median/p95/spread/misses/duplicates | Pending |
| Pad touch → sound, wired or USB | Same as speaker | Pending |
| Pad touch → sound, Bluetooth | Same, with this route's own results | Pending |
| First hit after launch and after pause | Separate series of single hits | Pending |
| Four bars with and without quantization | Recorded events vs played; no missed or repeated attacks at the loop edge or while monitoring | Pending |
| Two fingers, fast alternation, chord hold, slide off, system gesture cancel | No stuck or doubled notes | Pending |
| Keys: one phrase live / recorded / WAV | Piano, soft-attack timbre, bass, imported instrument; alone and with the beat; peaks match (host result 0.000 dB, `docs/evidence/44/`) | Pending (host PASS) |
| Note resize on a small screen, long note, while playing | Readout visible above/beside the finger, saved note equals the preview, one Undo | Pending (host PASS) |

## Build 43 on a physical iPhone

Use the [current IPA and installation steps](../../Builds/Testing/README.md). Record the device, iOS version, audio route and build alongside each take. Portable projects from this build use schema 15.

| Producer task | Evidence to collect on hardware | Status |
| --- | --- | --- |
| Play a four-bar beat | Compare live hits on the phone speaker, wired or USB output, then Bluetooth headphones. Record touch and acoustic output together. Report median and 95th-percentile onset latency and timing scatter for each route. Repeat with quantization on and compare the recorded notes. | Awaiting physical iPhone |
| Choose and edit a kit by ear | Compare Dusty and Coast on the same two bars. Trim the kick, adjust gain, correct clipping, apply and undo. Save the kit, load it in a second project and reopen the waveform. Note missed touches, level jumps and any clicks at the trimmed edges. | Awaiting musician session |
| Reopen the project and finish elsewhere | Reopen the portable project on a second phone, audition the edited pad and export aligned stems. Open them together with MIDI in the musician’s usual DAW and record any manual tempo or marker setup. | MIDI verified in Ardour 8.12 and LMMS 1.2.2, and six aligned stems verified in Ardour. Transfer between two physical iPhones remains pending. |
| Keep a session through an interruption | During playback and during a voice recording, disconnect and reconnect the audio route. Lock and unlock the phone, then return from an interruption. Check the project, transport, microphone and actual sound. | Awaiting physical iPhone |

[Reference audio and Ardour import results](../../Media/Grooves/Producer43/README.md)

## Candidate 31 on a physical iPhone

Use the [build 31 IPA and signing instructions](../../Builds/Testing/README.md). Record the signed build, device model, iOS version, audio route and evidence identifiers. Save a portable copy before upgrading projects. The build uses schema 12.

| Workflow | Required device observation | Result |
| --- | --- | --- |
| Song Form while playing | Move two unequal-length sections with the card grip, switch playback to a new section, then undo. Confirm the groove continues and Assistant shows the new order. | Pending |
| SoundFont on a track | Import a permitted SF2, preview piano and guitar, assign on Harmony and edit notes while playing. Record assignment duration, output peak, bar change, CPU and audible dropouts. | Pending |
| Sample kit and one-shot | Load Pocket Kit, import a short WAV or AIFF on a pad and record a quantized loop. Compare the immediate hit, sequencer output, audition and loop playback on the speaker and a USB route. Record touch-to-audio measurements with the existing pad protocol. | Pending |
| Editable song from Perform | Record a take with section launches, a pad hit and a filter change. Create the editable song, modify its chords and verify the original project and exact take export are available. | Pending |
| Reopen and publish audio | Undo and redo a sound change, force-quit and reopen, export WAV and aligned stems. Open a `.grillapack` copy on a second install and compare the sound even with only the portable project available. Verify the files in two DAWs. | Pending |

Windows and Mac DAW checks can use the same files and signed iPhone build. Preserve each device and audio-route result with its own evidence. [Current software results](CURRENT.md)

## Historical candidate 23

**Downloadable app source: main `8bc7866c0da5ecf330deaafeaf107ac2b881ec79`, 1.0.0 (23), schema11. Formal physical acceptance: Pending. Last full run:73 observed / 71 PASS / 2 FAIL / 0 case allowance, with a global3600s supervisor timeout before xcresult finalization. Next coherent full73: Pending.** All four SDK/archive/compatibility jobs passed in [run44140208148/attempt1](https://github.com/alexgazin/la-grilla/actions/runs/44140208148/attempts/1); elapsed3621.266s, exit124/subprocess−15. The software gate failed. Two Arrangement observer corrections and finalization margin have no new runtime result yet. Previous82e4/7564/0cfd evidence stays source-bound. The owner has tried an installed app, but exact model/iOS/source/build have not been recorded. Feedback likes the night theme and chord/parallel-melody editing, while reporting uncertain pad onset, unclear resizing and hard-to-find sounds. That is defect feedback on an unidentified installed build, not acceptance of23. This environment has no connected physical iPhone, USB/BLE controller or two DAWs. All65 formal hardware result cells below remain **Pending**.

Use the [package identities and signing instructions](../../Builds/Testing/README.md); [CURRENT](CURRENT.md) separates exact app/test sources and outcomes. Current manual download: fresh exact-main8bc original unsigned IPA, **3,693,136bytes**, SHA-256 `3836ee877d766d3fa5288997e3e76e3788b4a59a62ba83c689ca1efa8893e748`, [artifact14355166108 from run44140208148](https://github.com/alexgazin/la-grilla/actions/runs/44140208148/artifacts/14355166108). Source/receipt binding, ZIP/IPA CRC, all16 app files against the original app archive and matching dSYM passed independent static verification; [public receipt](../../Builds/Testing/candidate23-main-8bc7866-verification.json). Its hash differs from82e4/7564/db8. This is a separately verified manual-alpha package with an unaccepted native gate; tester signing and physical acceptance remain required. Historical82e4 keeps its own [artifact14346460625](https://github.com/alexgazin/la-grilla/actions/runs/44120318741/artifacts/14346460625), IPA3,693,136bytes/SHA-256 `93de06cf30a23acf186dd9a2427e98c2097136a0f53c671789cb8612662245a8`, SDK4/static PASS and full73 71/2/0 without global timeout. Candidate7564 retains its own [archive attempt2 artifact14342868829](https://github.com/alexgazin/la-grilla/actions/runs/44112860068/artifacts/14342868829), strict4 and SDK4 history. No result fills a physical field.

Historical pre-Assistant-fix main `0cfd12e3e1a821d50c7a1502f627329b7d60ff02` passed SDK4 and independent static IPA audits. [Full native73 44083683395](https://github.com/alexgazin/la-grilla/actions/runs/44083683395) observed all73: **70 PASS / 2 FAIL / 1 allowance**, exit65, no supervisor timeout. All five prior regressions and ten touch/sound/recording/landscape cases passed there; this is historical evidence with incomplete software acceptance. Its separately downloaded IPA bytes match prior c9 because those app sources were unchanged; no native outcome transfers to current8bc.

Historical results stay source-bound: e2ec/576 each passed full transpose118.102s/115.086s and failed Flats81.171s/111.366s without allowance. Source66 passed transpose100.510s but failed Flats90.890s and Bass→Melody (assertion then original120s allowance). C9 focused3 ended0 PASS/1 assertion FAIL/2 original120s allowances. SDK4 for those sources passed; failed native scopes remain failed. Db8 Assistant3 passed Jazz77.591s/Composition45.288s but reached the original Speech120s allowance. Source6504 passed Composition84.779s/Speech94.857s but failed Jazz48.698s before generation on actual `unsupportedLanguage`. Source7564 [strict4 run44112860068](https://github.com/alexgazin/la-grilla/actions/runs/44112860068) passed Jazz46.884s, setup/recheck43.305s, Composition36.929s and Speech74.992s. RU request status was `unsupportedLanguage`, real UI-selected EN was `available`; no global-model or real-generation claim follows. Historical82e4 full73 remains71/2/0, exit65,3227.618s without global timeout; current8bc has its own71/2/0 plus global timeout. Selected4, old native runs and static receipts do not combine into full acceptance. [Assistant evidence](../review/2026-11-17/ASSISTANT23.md). None fills a physical field.

Historical82e4 failed the retained KVC PLAYING observation despite original in-window PLAYING/order, then failed to terminate PID49770 at the next Pad launch before contact assertions. The fresh `playing(_:)` observation kept the same5s checks and180s LiveEditing budget. In the full8bc run, that exact consecutive pair completely passed: LiveEditing83.255s, Pad13.483s, including Stop/hold/timing/counter. Both old82 failures remain unchanged; UI status does not prove acoustic zero-gap behavior. [SECTION23](../review/2026-11-17/SECTION23.md).

Current8bc failures are Arrangement AX observations: Pinch cached Clips readiness exceeded6s before any Play/pan/pinch despite original in-window Clips; WideClip returned correct x155/`4.00 bars` inside6s after a real drag, then a redundant value query was interrupted. Inspector/Undo tail did not run, so both whole cases remain FAIL. All73 finished only0.385s before the global deadline; interruption left xcresult without final Info.plist. [GRID23 evidence](../review/2026-11-17/GRID23.md).

One next coherent full73 `[ui-only]` run will check two corrected Arrangement observers with one fresh full app.snapshot per poll, actual type/id/value/frame, unchanged6s/3pt/exact length/120s and every original action/assertion. App/Pad/gesture code is unchanged. Full command3900s/step70min/shared deadline80min inside job90min leaves10min for diagnostics; every case budget,600s ceiling and focused1500s remain unchanged. No extra focused run or reclassification is added. Runtime status is **Pending**; all65 hardware result cells remain Pending.

Record actual installed source, signed IPA hash, build, device and date. Export important projects as portable bundles before upgrading: 23 reads schemas 1…11 and saves schema 11; older apps cannot open a saved schema 11 project. Every formal hardware evidence field below remains **Pending** until that identified device session is recorded.

## Preliminary owner report — 16 November 2026

| Reported observation | Acceptance status |
| --- | --- |
| Audio banner/alert shows `com.apple.coreaudio.avfaudio`, code `2003329396` (`what`); playback is unavailable. | Pending: repeat cold launch, Play and route recovery on installed candidate 23. |
| Tapping Dictate reportedly terminates the app; no crash stack or exact installed build is recorded. | Closed by removal: build 59 has no dictation and no Apple Speech. Microphone capture for voice to MIDI is covered by the next row. |
| New screenshots show Mic and Speech permissions granted, but capture still reports `LiveInputError.unavailable`. | Pending: repeat authorized capture, record actual route/formats and retain sanitized audio diagnostics; permission alone does not establish usable input. |
| Build 59 replaced the system model with Claude. No real Claude answer on the owner's phone is recorded yet. | Pending: connect Claude in Settings › Claude, record an Assistant edit, a new-song request and a track description, and verify local Commands separately. |
| New projects/tracks reportedly do not work. | Pending: distinguish empty content from audio failure; repeat create → add content → save → reopen → export. |

These observations are defect reports, not completed hardware measurements or proof of a specific crash cause. Exact `main` 16 source `9dfec7e117ef768c28cdfe12f342baf466f55682` passed [43858734785](https://github.com/alexgazin/la-grilla/actions/runs/43858734785): all three jobs SUCCESS, 51 functional native PASS / 0 FAIL / 1 diagnostic SKIP. Earlier `01fb8b7` / `224e248` failures remain recorded in the [implementation log](../IMPLEMENTATION_LOG.md); neither an earlier failure nor this later Simulator pass determines the owner's phone result.

Historical repair candidate 17 ([PR #20](https://github.com/alexgazin/la-grilla/pull/20), schema 8) added controlled authorized-input preparation and retirement of input-using I/O, retaining DSP/kernel/music/MIDI state while permitting a new input-free engine identity after Stop. Transitions may interrupt output; physical zero-gap behavior and the mic indicator are unmeasured. Partial native results already prove actual host PCM, retirement and the splash component on their own sources, but incomplete Speech/AI methods are not marked passed. These historical partial results do not accept 23; current code and exact-source software outcomes are recorded separately in [CURRENT](CURRENT.md).

AI has independent request/dictation languages and Recheck. Per-app Siri controls do not establish global model readiness. Static launch and animated loading are implemented; a held QA preview of the same component is explicitly distinguished from actual cold-launch timing. No software result populates a physical evidence field below.

## Formal acceptance record

Software-only evidence stays separate: [C1–C7](C7_ACCEPTANCE.md) preserves historical version 14 source `77fb72a`; version 15 full regression is source `838b4847`, [run 43812214574](https://github.com/alexgazin/la-grilla/actions/runs/43812214574), with 46 functional native methods and 623 EN/RU keys. The later appearance fix has only the recorded [two-method focused verification](https://github.com/alexgazin/la-grilla/actions/runs/43819149979), source `014a00b9`. Neither substitutes for exact-final-main verification or any field in this physical matrix. The [professional finishing checklist](../PRODUCT_FINISHING.md), [original welcome/settings frames](../../Screenshots/ProfessionalShell/README.md) and [132.2-second real working-app video](../../Media/WorkingDemo/README.md) document separate Simulator/software scopes; none establishes C8 device/model/signing acceptance.

Copy this record per tested release candidate. Keep the source SHA, version/build and installation method together; record a TestFlight build identifier only when TestFlight was actually used. An unsigned IPA signed locally with a Personal Team is a valid manual-test route, not App Store distribution.

| Field | Recorded result |
| --- | --- |
| Source SHA / installed build | Pending |
| iPhone / iOS / audio route / interface firmware | Pending |
| MIDI controller / firmware / USB or BLE | Pending |
| DAW 1 / DAW 2 / versions | Pending |
| 30-minute P1/P2/P3 CPU, memory, thermal and dropout observations | Pending |
| Touch-to-sound measurement method, median/p95 and route latency | Pending |
| MIDI timestamp/reference method, median/p95 and stuck-note checks | Pending |
| Screen lock/background/remote Stop; unplug/call/Siri/media reset | Pending |
| Microphone denied/revoked, count-in cancel | Pending |
| Typed commands only: no microphone or speech-recognition prompt from the Assistant or the action search (build 59) | Pending |
| Save/kill/reopen, backup recovery and full-storage behavior | Pending |
| VoiceOver / Dynamic Type / language / orientation | Pending |
| MIDI/WAV/stem/project imports; source audio retained | Pending |
| Defects / evidence links / tester / date | Pending |

P1: 3 tracks / sparse 64 bars. P2: 8 tracks / 8,192 events. P3: 8 tracks / 16,384 events, live pads, filter/delay and repeated section/transport actions. Use the real instrument/mix presets and export/import the same project between tests. Keep audio recordings or Instruments traces where they substantiate timing or dropout claims. Repeat failed cases after fixes on the new build.

## Build 23 touch, sound and tilt retest

Run these cases on the identified installed 23 in the night theme, portrait and landscape, using the same saved project. Retain original screenshots and captured audio where needed; record what was heard as well as what the UI showed. New video production is cancelled. For timing, declare the contact/audio reference, sample count and threshold before testing, and record median/p95 plus the spread for each route. Do not infer zero latency from contact-triggered code or from a screen recording. Keep Bluetooth device/model/codec or the unavailable field with its result.

| Area / device action | Required observed result and evidence | Recorded result |
| --- | --- | --- |
| Pads: alternating two fingers on different pads; both contacts together; hold, release, slide across a boundary and repeat quickly | Each new contact sounds once without waiting for finger-up; holding/sliding does not add unintended retriggers; two fingers do not suppress each other. Record missed/extra hits and contact-to-audio onset for speaker, wired/USB and Bluetooth separately. | Pending |
| Pads while the loop plays: record the same rhythm with Q Off, 1/8 and 1/16; inspect and replay the stored events; Undo | Live audition remains responsive; quantization affects stored positions rather than delaying the heard hit. Compare actual saved tick positions with the intended grid, repeat at loop edges, and verify Undo removes the recorded change. Route latency and jitter remain measured, not assumed. | Pending |
| Piano roll: select a note, drag its end with a real finger, pause while holding, then release | The note draft, endpoint guide and musical-length readout track the drag before release, with the grip usable under a finger. The committed duration matches the last preview; one Undo restores the prior note length, and Redo restores the edit. Retain held and released frames plus the musical/tick values. | Pending |
| Piano roll at clip/start/end edges and different zoom levels; move a note; scroll/pinch; cancel a held edit by backgrounding or changing editing context | Bounds and snap remain predictable. Changing zoom, snap or editing context during a held edit cancels the draft without committing; a fresh gesture aligns to the grid at the new zoom and snap. Scrolling does not cause a phantom edit. An interrupted/stale edit leaves no committed partial change; returning permits a fresh gesture. Check a long note near the visible edge on the smallest tested display. | Pending |
| Jam/Mixer → Sound: compare Classic/Warm/Bright with Preview, Cancel and Apply while the backing loop plays | The previews produce audibly distinct actual instruments/kits; Cancel restores the original sound and Apply keeps only the selected track's intended change. The backing loop remains musically continuous; retain any gap/dropout rather than accepting only a playing indicator. | Pending |
| Sound after Apply: one Undo/Redo, save/kill/reopen, portable export/import and audio export | The correct kit/preset returns after Undo/Redo and reopen; the loaded project and audio export use that sound. Capture before/after preset values and a short audible reference. | Pending |
| Assistant and action search after a fresh install (build 59: no dictation) | No microphone button and no microphone or speech-recognition prompt; a typed command reviews, applies and undoes once. The microphone indicator stays off until a voice recording or the tuner starts. | Pending |
| Assistant: switch the examples language, then review a typed local command | Input and project music stay unchanged until Apply; local Commands remain usable. Record Apply/one Undo separately from real Claude answers. | Pending |
| Perform: start playback with Tilt control off; choose Filter, enable while holding comfortably, use Set neutral, tilt gently and disable | Explicit opt-in only; enabling/calibrating holds the current filter at neutral, with a visible live-input response and bounded smooth changes. Disable stops sensor control; manual filter adjustment/reset takes control without motion fighting it. Observe clipping/dropouts and unintended parameter jumps. | Pending |
| Perform → Volume: record the actual master dB, switch target, explicitly enable, tilt, Set neutral and adjust the master manually | Changing target stops tilt and requires re-enabling. Volume starts from the current master, recalibration retains its current value, and gentle tilt stays bounded. Manual master/MIDI adjustment takes over; phone system-volume buttons remain independent. Test initially at a comfortable listening level and record actual dB values. | Pending |
| Both tilt targets: Stop, replay, Done/dismiss, background/lock, interruption and portrait↔landscape rotation; return to Perform | Tilt becomes inactive, does not wake audio or change a parameter after leaving, and never resumes automatically. Rotation requires explicit enabling and a new neutral position. Recheck Filter and Volume after returning; retain sensor/parameter traces where available. | Pending |
| Record a Perform take with filter and volume gestures, replay and export it; Undo the completed take | Heard/recorded parameter changes agree with replay and exported audio; take Undo restores the prior project/take state. This verifies the actual performance/mix paths rather than merely the moving input indicator. | Pending |

These cases supplement the existing 30-minute P1/P2/P3, voice/model, USB/BLE MIDI and two-DAW gates below; they do not replace them. Use the [blank device receipt](newdevice-receipt-template.json) with evidence IDs and SHA-256 files; all current hardware outcomes remain Pending.

## Minimum iOS 26 startup and compatibility

Since build 58 the oldest supported system is iOS 26.0 (it was iOS 18 up to build 57).

| Required evidence | Recorded result |
| --- | --- |
| Oldest supported available iPhone, exact iOS 26 build, installed signed candidate/version/source and installation method | Pending |
| Cold launch, relaunch after kill and opening a schema 7 project; console/crash/launch trace | Pending |
| Demo Play/Jam/Mixer/clip editing/save/export and local Commands without Claude | Pending |
| "Connect Claude" card without a key on iOS 26; no dyld missing-framework/symbol crash | Pending |
| Newest available iOS iPhone comparison; matching submitted source and build | Pending |

The arm64 binary audit is static evidence only. Record an actual installed launch on iOS 26; do not copy the unsigned archive audit into these fields. Keep the original legacy project and compare its compiled music after migration, save and reopen.

## Human voice over the shared backing loop

The reproducible [recorded-human development baseline](../VOICE_HUMAN_BASELINE.md) is separate algorithm evidence. It reports 95.88% confidence-qualified F0 accuracy and 60.28% / 54.95% onset/pitch note F1; it does not populate any installed-device field below.

| Required evidence | Recorded result |
| --- | --- |
| Singer/corpus ID, original CAF/WAV SHA-256, sample rate, duration, room/noise conditions, monitoring route | Pending |
| Expected MIDI pitches/onsets/durations and reference method/DAW; sustained notes, short notes, silence and a monophonic phrase | Pending |
| Declared pitch/onset/false-positive acceptance thresholds before the session | Pending |
| Headphone clean reference and speaker/backing-loop bleed trial; register, articulation and repeat counts | Pending |
| Correct pitches within ±50 cents, octave errors, false voiced notes, onset/offset error and confidence/manual corrections against the reference | Pending |
| Target track/section, BPM, loop range, capture request/ready/first-frame/end times and resulting placement/offset/duration | Pending |
| Backing audio before/during/after capture; engine/kernel identity or continuity trace, musical/sample-clock progression, observed gaps | Pending |
| Source recording retained after review/correction/Apply, Undo/Redo, save/reopen and portable export/import | Pending |
| Draft reviewed after a live project edit; original audio/manual corrections retained; stale Apply rejected until review | Pending |
| Cancel, second microphone consumer, permission denial/revocation, background/interruption, route/sample-rate change and count-in/loop-edge cancellation | Pending |

Use the same referenced human take for comparisons; generated tones and the CI virtual microphone are separate fixtures. Distinguish capture request time from the fresh clock sampled after route preparation. Check that normal capture/review does not stop the backing loop, that capture is bounded to its target, and that an interrupted capture does not resume automatically. Record system-forced route/interruption behavior separately from normal shared-graph continuity. Mark diagnostic builds explicitly and repeat user-facing checks on the installed release candidate.

## Actual Claude answers on a physical iPhone

| Required evidence | Recorded result |
| --- | --- |
| Physical iPhone, exact iOS build, connection route (own key or La Grilla server), chosen model and consent state | Pending |
| Exact prompts and the resulting previews; distinguish real Claude answers from the `--ai-fixture` canned answers and from the rules on this iPhone | Pending |
| Assistant: an edit in words (bar edit), mix words and a new-song request opening the composer with the words; before/after scope and musical review | Pending |
| Track builder: a description read by Claude, every correction listed, Listen and Create | Pending |
| Latency samples, first/warm run, failures, timeout and "Claude is busy" retry | Pending |
| Cancel while Claude works; project unchanged after cancellation/error; a stale Apply is refused | Pending |
| Listen while the loop plays, Apply as one Undo, save/reopen and MIDI/WAV agreement for the accepted answer | Pending |
| No key, no server, offline and daily cap: the "Connect Claude" card or a clear message, and working local Commands | Pending |
| Withdrawn consent: nothing is sent until allowed again | Pending |

Record language support for the UI and Commands separately from Claude's answers. A canned fixture answer is not evidence of a real answer or of its musical quality.

## Live structure, mix, MIDI and touch ergonomics

| Required evidence | Recorded result |
| --- | --- |
| Signed candidate, project fixture/hash, P1/P2/P3 preset/layout, route, connected USB/BLE endpoint and firmware | Pending |
| During playback: add/duplicate/delete melody tracks; clip move/copy/resize/offset and section duplicate/reorder/delete | Pending |
| Before/pending/after revision, boundary adoption time, track identity/preset/mix/FX state and continuous clock/audio trace | Pending |
| Held/sustained external notes across layout changes; correct new bus, current input Off/output None, reconnect and Panic | Pending |
| Simultaneous fader/FX/preset changes and structural edits; no partial generation, unintended restart, stale MIDI delivery or stuck notes | Pending |
| Undo/Redo, sourceAsset association, save/reopen and actual MIDI/WAV/stem imports in both recorded DAWs | Pending |
| Actual finger long-press drag/drop, resizing, incompatible drop rejection, pinch/scroll arbitration and clip-specific editor selection | Pending |
| Smallest tested display, regular/large text, one/two-handed reach, track/section switches, visible 44-point controls and VoiceOver adjustment | Pending |
| 30-minute repeated edits/pads/capture/section/FX session; CPU/memory/thermal/dropouts and touch-to-sound/MIDI measurements | Pending |

Record the heard and captured result, not only a playing indicator. Musical changes must adopt as one generation at the intended boundary; immediate controls must target the currently adopted layout. Compare exported events with the expected arrangement, including offsets/repeats and incompatible drops. An actual external device/DAW trace is required for physical MIDI timing; virtual CoreMIDI and host PCM evidence stays separate.

## Installed signing and distribution receipt

| Required evidence | Recorded result |
| --- | --- |
| Apple team/profile/certificate expiry, signed IPA/archive source/version and successful exact-main verification run | Pending |
| App Store Connect processing/TestFlight build identifier and installed candidate matching that source | Pending |
| Completion of the device/model matrix above, defects/retest evidence and release decision | Pending |
| Store listing/privacy/age-rating/export compliance/support URLs and App Review submission receipt | Pending |
| Approved production build installation and post-release smoke result | Pending |

Record identifiers and expiry dates without recording private keys, certificate passwords or API credentials. Signing, upload, installation and review are distinct actions; none is established by an unsigned archive or a prepared workflow.
