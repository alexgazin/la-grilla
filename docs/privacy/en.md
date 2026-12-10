# La Grilla privacy policy

Effective December 10, 2026. Applies to the iPhone and iPad app published from this repository by alexgazin.

La Grilla does not sell or share personal data for advertising. The app has no accounts, advertising, analytics or tracking identifiers, and no third-party SDK receives your projects or recordings. Everything stays on your device unless you share a file or a link, play together in a room, or use the optional Claude features described below.

## What stays on your device

Projects, musical notes, lyrics, controller mappings, voice and audio recordings, imported SoundFont banks and samples are stored in the app's local container. iOS device backups may include these files according to your Apple settings. Removing the app deletes its local container; files you exported and backups follow the storage provider's rules. Delete a project in Projects to remove its local files. Portable project exports contain the original recordings saved with that project; choose whom you share them with.

Also kept only on this device: your style memory (a summary of your usual choices), the list of people you blocked, a daily count of Claude requests with their approximate cost, appearance settings (UserDefaults), and crash and hang reports from iOS (MetricKit), at most 20 files, which leave the device only if you share one from Settings. System uptime is used only to align audio and MIDI event times; it is not sent off the device or used for fingerprinting.

## Microphone and voice

The microphone turns on only when you start it: recording vocals, a melody you sing or a sound to sample, the tuner, the audio latency check, a voice command or hands-free mode. Voice commands are recognised on your device by La Grilla's own speech engine (a downloaded open-source model running offline); the app uses no Apple or cloud speech service and does not ask for speech-recognition permission. Voice audio is neither stored nor sent anywhere. If you then send the recognised text to Claude (for example a request in your own words), only that text goes, as described below. Recordings you make stay on the device unless you export or share them. Manage permissions in iOS Settings.

## What works without a network

The Assistant's exact commands (tempo, key, chords, transpose, harmony and song-form commands), the offline planner and arranger, templates, instruments and effects run on your device without a network, and nothing is sent. Requests in your own words that need more than these rules use the optional Claude features below. Without Claude connected, or without your permission, the Assistant says so and sends nothing.

## Optional Claude features

Composing a backing, a melody or a whole song, edits and new songs in words, reading a track description, editing bars with words, lyrics and lyric drafts, rhymes, explanations, the arrangement doctor, mixing in words, publishing text, the harmony teacher, reading chords from a photo and tidying sung notes can use Claude, an AI model made by Anthropic. The app shows when a result comes from Claude: results made by Claude are marked "Claude · Anthropic", results made on the device "On this iPhone".

**Permission first.** Nothing is sent to Claude until you allow each kind of data, the first time a feature needs it. Before that first request the app shows what is sent and never sent, where it goes, how long Anthropic keeps it and both privacy policies, with two choices: "Send to Claude" or "Not now — on this iPhone", which makes the device's own version instead. Each kind can be switched off again in Settings › Claude.

- **Music**: tempo, key or scale, chords, section names and lengths, beat, backing and mix settings, and the instrument names of the tracks.
- **Notes**: the notes of the part or bars you are working on.
- **Lyrics**: the song's lyrics, only for a feature you ask that reads them.
- **Words**: your description, genre, mood and language, when Claude writes a lyrics draft for you (your own lyrics are not sent with it).
- **Photo**: the picture you choose for chord reading, only for that request.
- **Style memory**: a short summary of what you usually pick (tempo range, beats, textures, chord moves, words you use), only when you allow it.
- The text of your request, typed or recognised from your voice.

**Never sent**: audio or voice recordings, the project name, your name, contacts, location, device identifiers or other projects.

**How it travels.** The App Store version comes connected to the La Grilla server, so you do not need your own key. Your request goes over HTTPS to the La Grilla server (hosted on Railway), which checks the app's access code and daily limits and forwards the request to Anthropic's API. The La Grilla server does not log or store the content of requests or answers. It keeps only request counters per access code and day, which expire after 48 hours; the access code built into the App Store version is shared by everyone who installed it, so these counters say nothing about you. Like any website, the hosting provider's infrastructure sees your device's IP address and may record it with the time and status of each request in its own short-lived logs; we do not use these logs to identify anyone. Anthropic receives the request from the La Grilla server, not from your device, together with no identifier of you.

If you choose **your own Anthropic API key** in Settings › Claude, requests go directly from your device to Anthropic under your Anthropic account and the developer of La Grilla never receives them; your key is kept in the iOS Keychain on this device. If you enter **another server address**, its operator's terms apply.

**What Anthropic does with it.** Anthropic processes requests under its commercial terms and privacy policy. According to Anthropic's published policies (privacy.claude.com): inputs and outputs of API requests are deleted within 30 days; content flagged as violating Anthropic's Usage Policy may be kept for up to 2 years, and safety classification scores for up to 7 years; and data sent through the API is not used to train Anthropic's models unless the customer explicitly opts in or sends feedback. La Grilla does not opt in and does not send feedback to Anthropic. These periods are Anthropic's; we will update this policy if they change in a way that matters to you.

**Linked to you or used for tracking?** No. The data is not linked to your identity by the app or the La Grilla server and is not used for tracking, advertising or profiling.

**Withdrawing.** In Settings › Claude you can withdraw your permission to send requests at any time, clear or edit style memory, or disconnect Claude; every feature still has its on-device version. Because requests carry no identifier of you, neither we nor Anthropic can find them by your name afterwards; they are deleted on Anthropic's schedule above.

## Sharing with other people

**Remix links.** A remix link carries the song's notes, chords, beat and mix, its title, the license you chose and, if you type it, your name. Nothing is uploaded: the song travels inside the link to whoever you send it to. Opening someone's link creates a new song on your device with their credit.

**Room nearby.** Rooms connect up to four devices directly on the local network, with no internet and no accounts; the connection is encrypted with a key from the room's code. While you host a room, La Grilla devices nearby can see your room name (the name you chose in Settings) and the song's name. Participants you let in receive the song's notes, edits and, if you choose, its sounds, and see the names of the others.

**Filtering, blocking and reports.** Strong words in the names other people use, and in songs that arrive by remix link, are masked on your device. You can block a person by the name they use: their remix links stop opening, they cannot join your rooms, and their rooms are hidden. The block list stays on this device; manage it in Settings › Shared songs and rooms. Reporting a song, a person or a Claude answer opens our support page on GitHub with the reason, the names and title you saw and your note filled in; it never includes recordings, projects or links. The support page is public, so do not add private details.

## Other services

Sound packs download from La Grilla's pack server (hosted on Railway) without an account; the server receives standard request information such as your IP address and the file requested. The system share sheet and Files picker send or import files only at your request; once a file is shared, the recipient or provider controls its copy. Bluetooth is used only for the MIDI device picker you open, not for location. Opening support or repository links uses your browser, and GitHub's privacy policy applies to that website. Please do not post private recordings or projects in a public support issue.

## Age

La Grilla is a music app for a general audience and is not directed to children under 13. The Claude features are optional; their answers are labeled as AI, and anything in the app can be reported.

## Contact and changes

For privacy questions or deletion help, [open a support issue](https://github.com/alexgazin/la-grilla/issues). We store no personal data on our side that we could delete for you, other than the expiring counters described above. This policy will be updated before a feature that changes data handling is introduced.

When you create a track from a plan, the app stores its description and arrangement settings in the local project; an exported portable project includes that text.
