# La Grilla privacy policy

Effective December 10, 2026. Applies to the iPhone app published from this repository by alexgazin.

La Grilla does not sell personal data. The app has no account system, advertising, analytics or tracking identifiers, and no third-party SDK receives your projects or recordings. Everything stays on your iPhone unless you share a file or turn on the optional Claude features described below.

Projects, musical notes, controller mappings and voice recordings are stored in the app's local container. iOS device backups may include these files according to your Apple settings. Removing the app deletes its local container; separately exported files and backups follow the storage provider's rules. Delete a project in Projects to remove its local files. Portable project exports contain the original voice recordings saved with that project; choose whom you share them with.

Imported SoundFont banks and pad samples are stored on your iPhone. Assigned sounds can be included when you export and share a portable project. Removing a sample from the shared library leaves project copies available to songs that use it.

Microphone access starts only after you choose to record a melody or a sound, or open the tuner. Recordings are analyzed on the device by La Grilla's own audio code; no speech recognition is used and the app does not ask for speech-recognition permission. Commands are typed. Manage permissions in iOS Settings.

The Assistant's exact commands (tempo, key, chords, transpose, jazz harmony and song-form commands) and the offline arranger run on your iPhone without a network, and nothing is sent. Requests in your own words that need more than those rules (changing the song or the mix, composing a new song, or reading a track description) use the optional Claude features below. Without Claude connected, the Assistant says so and sends nothing.

**Optional Claude features.** Composing a backing or a whole track, the Assistant's edits and new songs in words, reading a track description in the track builder, writing a melody, editing bars with words, lyrics, rhymes, explanations, the arrangement doctor, mixing in words, publishing text, the harmony teacher, reading chords from a photo, tidying sung notes and building a whole song can use Claude, an AI model by Anthropic. They are off until you connect Claude in Settings › Claude (with your own Anthropic API key, or a server address you enter; test builds come connected to the La Grilla test server) and allow each kind of data the first time a feature needs it:

- **Music**: tempo, key or scale, chords, section names and lengths, beat and backing settings, and the instrument names of the tracks.
- **Notes**: the notes of the part or bars you are working on.
- **Lyrics**: the lyrics of the song, only for lyrics features.
- **Photo**: the picture you choose for chord reading, only for that request.
- **Style memory**: a short summary of what you usually pick (tempo range, beats, textures), only when you allow it.
- **Words**: for a whole song, your description, genre, mood and language, so Claude can draft lyrics; your own lyrics are not sent with it.
- With every kind: the words of your request, when you type one.

Never sent: audio or voice recordings, the project name, your name, contacts, location or other projects. Requests go over HTTPS directly to Anthropic's API (or to the server address you entered) and are answered in real time. In test builds they pass through the La Grilla test server, which forwards them to Anthropic without logging or storing their content and only counts requests per access code for the daily limit. Anthropic processes the request under its own commercial terms and privacy policy: it deletes API requests within 30 days (longer only to enforce its usage policy or where the law requires) and does not train its models on them. With your own key, the developer of La Grilla does not receive it. Before the first request of each kind of data, the app shows what is sent, where it goes and these two policies, with "Send to Claude" and "Not now — on this iPhone"; results made by Claude are marked "Claude · Anthropic" and results made on the iPhone are marked "On this iPhone". The data is not linked to your identity by the app and is not used for tracking or advertising. Your API key is kept in the iOS Keychain on this iPhone. The app keeps a local count of requests and approximate cost per day. You can withdraw each kind of data, clear style memory or disconnect Claude in Settings › Claude at any time; every feature still works with its on-device version.

Bluetooth permission supports the MIDI device picker you open. Connected MIDI devices supply musical events and receive events only when you select an output destination. The app does not use Bluetooth to track location. Local instrument audio and effects are processed on your iPhone.

The system share sheet and Files picker send or import files only at your request. Once a file is shared, the recipient or selected provider controls its copy. Opening support or repository links uses your browser; GitHub's own privacy policy applies to that website. Please do not post private recordings or projects in a public support issue.

Appearance settings are stored with UserDefaults. System uptime is used only to align audio and MIDI event times and measure elapsed intervals. These values are not sent off the device or used for fingerprinting.

For privacy questions or deletion help, [open a support issue](https://github.com/alexgazin/la-grilla/issues). This policy will be updated before introducing a feature that changes data handling.

When you create a track from a plan, the app stores its description and arrangement settings in the local project. An exported portable project includes that text.
