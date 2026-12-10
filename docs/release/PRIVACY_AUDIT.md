# Privacy and content audit

Re-audited for build 66 (December 10, 2026) against the binary's sources. The App Store answers, the age-rating
answers and the review notes that follow from it are in `docs/store/APP_STORE_COMPLIANCE_2026_RU.md`; the user-facing
text is `docs/privacy/en.md` and `docs/privacy/ru.md`.

## Network clients

| Client | Where | What leaves the device |
| --- | --- | --- |
| Claude (`AudioRuntime/ClaudeConnection.swift`) | The La Grilla server on Railway (`server/claude-proxy`), or `api.anthropic.com` with the user's own key, or a server the user enters | Only after per-kind consent: music, notes, lyrics, words, a chosen photo, style memory and the request text. Never audio, project name, user name, contacts, location or identifiers. |
| Sound packs (`URLSessionPackSource`, `PackManager`) | The pack server on Railway (dufs, anonymous GET) | Standard HTTP request data (IP, file path). No account, no project data. |
| Room nearby (Network.framework, `RoomProtocol`) | Local network only, Bonjour `_lagrilla-room._tcp`, encrypted with a key from the room code | Song data, edits, the chosen display name, optionally sounds, to participants the host admits. The advert (host name, song name, seats) is visible to La Grilla devices nearby. |
| Links (`Link`) | GitHub (support, privacy policy, content reports) in the user's browser | Only what the user submits there. |

No advertising, analytics, attribution or crash-reporting SDK. SwiftPM dependencies are the local MusicDomain products.

## The La Grilla server (repository facts, not the live host)

- Never logs request or response bodies; the only log line is the startup line (`server/claude-proxy/src/node.js`).
- Forwards only `model`, `max_tokens`, `system`, `messages`, `output_config` and server-side fallbacks; no user
  metadata, so Anthropic sees the server's key and IP, not the user's.
- Keeps counters `code:day`, `code:images:day` and `_all:day` in `/data/usage.json` with a 48-hour TTL. The IPA code is
  shared by every install, so its counters are not personal. Personal tester codes (`t1-…`) map to named testers in the
  owner's notes; their counters are linkable to a person while they exist (TestFlight only, not the App Store build).
- Railway's own HTTP/edge logs and the dufs access log may record client IP addresses. Their retention is set by the
  host, not the repository: the owner verifies it (compliance doc, section "Ручные шаги").

## App Store privacy answers (App Privacy in App Store Connect)

| Data type | Collected by | Linked | Tracking | Purpose |
| --- | --- | --- | --- | --- |
| Other User Content (prompts, lyrics, descriptions, notes and chords sent to Claude) | Anthropic via the La Grilla server; kept up to 30 days, up to 2 years if flagged | No | No | App Functionality |
| Photos or Videos (the chord photo) | Same | No | No | App Functionality |
| Product Interaction (style memory, opt-in) | Same | No | No | Product Personalization |

Not collected: Audio Data (speech is recognised on the device and its audio is never sent; recordings go nowhere unless
the user shares them), Contact Info, Identifiers, Location, Diagnostics (MetricKit reports stay on the device and are
shared only by the user through the share sheet), Usage Data other than the above, Purchases. IP addresses in hosting
logs are not used to identify, derive location or link anything; they are not declared as a data type, and the privacy
policy discloses them. Content reports are typed by the user on GitHub (optional, user-initiated, clearly labelled), so
they meet Apple's optional-disclosure criteria.

## Required-reason APIs (`Resources/PrivacyInfo.xcprivacy`)

| Category | Use | Reason |
| --- | --- | --- |
| UserDefaults / AppStorage | The app's own settings | CA92.1 |
| System boot time / `mach_absolute_time`, `systemUptime` | Audio and MIDI timestamp alignment, elapsed intervals, tap tempo | 35F9.1 |
| Disk space | Free space before a pack download (E174.1) and on the packs screen (85F4.1) | E174.1, 85F4.1 |
| File timestamp (`fstat`) | Our C++ checks size and type of packs, takes and stems in the app's container (`AudioDSP/StreamEngine.cpp`, `TakeFile.cpp`, `PackDecode.cpp`; `StemsDSP/CAF.cpp`, `LGDM.cpp`) | C617.1 |

`FileManager.attributesOfItem` is read only for `.size`. The vendored ggml `stat()` call is compiled only on Linux
(`__gnu_linux__`). If code ever calls `fstat`/`stat` on a file straight from the document picker (not a copy in the
container), add 3B52.1. `scripts/release/audit_release.py` pins this table and the collected types.

## Purpose strings

| Key | EN (Info.plist) / RU (`ru.lproj/InfoPlist.strings`) | Check |
| --- | --- | --- |
| Microphone | Names every use: vocals, a sung melody, samples, the tuner, the latency check, voice commands; speech audio never leaves the device; recordings only when shared | Updated in 66: the old text omitted vocals and the latency check, and "never leave it" read as if the recognised text never went to Claude |
| Bluetooth (Always) | Bluetooth MIDI picker | Accurate |
| Local Network | Room nearby, nothing to the internet | Accurate |
| Motion | Tilt controls the live filter or master volume when enabled | Accurate |
| Face ID | Hidden projects | Accurate |

No camera, photo-library, contacts, location, speech-recognition, tracking or notification-at-launch prompts: chord
photos use `PhotosPicker` (no permission), QR codes are scanned by the system Camera. `scripts/release/audit_release.py`
forbids the Speech key and Apple speech frameworks.

## Content shown from other people (Guideline 1.2)

Remix links show another person's title, name, part names and lyrics; the room nearby shows names and live edits. Build
66 adds the minimum: on-device filtering of received remix text and names, blocking by name (remix links, room joins,
Nearby), reports to the published support page, and Settings › Shared songs and rooms (`Features/SharedContentSafetyViews.swift`,
`Packages/MusicDomain/Sources/MusicDomain/SharedContentSafety.swift`).

## Other facts

`ITSAppUsesNonExemptEncryption = false`: the room's CryptoKit encryption and HTTPS are exempt (manager decision D7);
SHA-256 asset integrity is a hash. Instrument audio is synthesized or comes from the app's own packs; the credit lines
the recordings ask for are in Settings › About. The OpenArt icon's records are in `Design/`. No OpenArt SDK is embedded.

## History

Builds 46–59 had no network client and answered **Data Not Collected**; build 57 added Claude (Other User Content,
Photos or Videos), build 59 the La Grilla server and packs, build 60 on-device speech (whisper.cpp, no Apple Speech),
build 61 the room nearby. The earlier text of this file ("no file timestamp API", "Speech purpose string present",
"no user-generated content") no longer described the app and was replaced in build 66.
