# Tympan

Local speech-to-text for the Mac. Tympan turns speech into text with the Phonon-2.5 model running
on the Apple Neural Engine. No audio or text leaves the machine; the network is only used to
download the models and to look for a new version.

![The main window of Tympan: the history on the left, a meeting transcript with its speakers named, and a player under it](docs/images/main-window.png)

- **Dictation anywhere.** Hold a global shortcut, speak, release: the text is pasted at the cursor
  of the active application.
- **Files.** Audio and video files are transcribed one after the other and exported as text,
  SubRip, WebVTT or JSON.
- **Other applications.** Tympan records the sound of an application, or of the whole system, and
  transcribes it.
- **Speakers.** In a file or a recording, Tympan tells the speakers apart. Name them, correct a
  passage, and listen to the recording again while the transcript follows.
- **Subtitle editor.** A video gets its subtitles written into its picture: an editor with a
  timeline sets their text, their timing and their look, and exports an MP4.
- **Glossary.** Names, acronyms and words of your trade are written your way.
- **Translation.** A transcript is translated on the Mac, by macOS, and exported in either
  language.
- **Live translation.** A window that stays above the others shows what is being said, in a
  meeting, a video or your own talk, translated about a second and a half behind the speaker.
- **History.** Every transcription is kept on the Mac, with full-text search, translations
  included, under a title you can change.
- **25 European languages**, recognised as you speak.
- **Command line.** The `tympan` tool transcribes files too.

Tympan is free and open source.

## Install

Tympan needs a Mac with Apple silicon, on macOS 15 or later.

1. Download `Tympan.dmg` from the [latest release](https://github.com/GurYN/tympan/releases/latest),
   or from [tympan.vincidev.com](https://tympan.vincidev.com).
2. Open it and drag Tympan to Applications.
3. Launch Tympan: the welcome window downloads the model (346 MB), sets the shortcut and asks for
   the permissions.

The first time, the Neural Engine prepares the model for the Mac. Dictation is ready after a
minute or two, and the rest is prepared in the background for a few more minutes. Keep Tympan open
until then: a preparation interrupted by quitting starts over at the next launch.

## Privacy

Speech is recognised on the Mac. Tympan has no account, no telemetry and no server. It makes
three kinds of network requests, and none of them carries anything you said:

- the speech model is downloaded from Hugging Face at first launch, and every file is checked
  against its checksum;
- the speaker models (about 20 MB) are downloaded from Hugging Face the first time speakers are
  told apart, at a fixed revision, and checked the same way;
- once a day, Tympan reads the current version number from `tympan.vincidev.com/latest.json`, to
  say when a new version exists. Nothing is sent, nothing is installed by itself, and Settings
  turns it off.

A transcript is translated by macOS, on the Mac. The first time a language is used macOS may
download it, after asking: a fourth kind of request, made by the system, that carries no text
either.

The history is a file on the Mac, readable by its owner only, and can be turned off. Sound is
thrown away once transcribed, except when speakers are told apart: the recording then stays
beside the history, readable by its owner only, and is deleted with its transcript. A video is
never copied: Tympan keeps where its file is, to play it and to subtitle it.

## Building from source

- A Mac with Apple silicon, on macOS 15 or later.
- Xcode 26 or later. The tests use Swift Testing, which the Command Line Tools alone cannot run.
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) to build the app: `brew install xcodegen`.

## Model

Tympan looks for the model in `~/Library/Application Support/Tympan/models/Phonon-2.5-CoreML`.
Download the Hugging Face repository
[FermionResearch/Phonon-2.5-CoreML](https://huggingface.co/FermionResearch/Phonon-2.5-CoreML)
into that folder; `manifest.json`, `decoder.bin` and `Phonon-2.5.mlpackage` are the files Tympan
needs. The app downloads the model itself on first launch and checks every file against its
checksum. For the command-line tool, the `TYMPAN_MODEL_DIR` variable or the `--model-dir` option
point to another folder.

The first time a Mac uses the model, the Neural Engine prepares it, which takes a minute or two
before the first transcription. A first run that seems stuck is in that preparation. It is kept
from one launch to the next and across updates, and done again after an update of macOS.

## The app

```bash
xcodegen generate
xcodebuild -project Tympan.xcodeproj -scheme Tympan -configuration Release \
  -derivedDataPath .build/xcode build
open .build/xcode/Build/Products/Release/Tympan.app
```

Tympan lives in the menu bar. By default it shows in the Dock only while one of its windows is
open; Settings can make that always or never. Hold Option-Space, speak, release: the text is
pasted at the cursor of the active application. Escape cancels. The shortcut, the mode (hold, or
press to start and stop), the microphone and the insertion mode are in Settings.

macOS asks for permissions, each the first time it is needed: Microphone for dictation,
Accessibility to paste the text, and Screen & System Audio Recording to listen to another
application. Without Accessibility, Tympan copies the text and leaves the pasting to you.

Tympan has one main window, opened by "Transcribe a File…" or "History": the files in progress
and the history in one list, the chosen transcription on the right. Files can also be dropped on
that window or on the menu bar icon, or opened with Tympan from the Finder. They are transcribed
one after the other, with a progress bar, and the result can be copied or exported as text,
SubRip, WebVTT or JSON.

Every transcription goes to the history, a SQLite file in
`~/Library/Application Support/Tympan/history.sqlite`, with full-text search. Settings chooses
how long entries are kept, or turns the history off.

"Transcribe an Application…" lets you choose a running application, or the entire system, and
records its sound. The applications that are playing sound at that moment come first. A pill at
the bottom of the screen shows the recording and carries a Stop button. The speech is transcribed
while it is recorded; on Stop the transcript opens in the main window and joins the history. Only
sound is recorded, never the image, and Tympan's own sound is left out.

"Tell speakers apart", offered when a recording starts and when files are chosen, says who talks
once the transcription is done. The voices are numbered; the Speakers panel of the main window
names them, gives each a color and merges two that are one person, and a click on a speaker's
name in the transcript gives the passage to someone else. Short replies of a second or less are sometimes given to the
previous speaker, which is what the corrections are for. The recording is kept, as a small AAC
file in `~/Library/Application Support/Tympan/audio/`, so that the player under the transcript
can play it back, from half to twice the speed, while the line being heard is lit. For a video
file the player plays the video itself: its picture is at the end of the bar, and a click takes
it out into a small window that floats above the others.

A transcript made from a video file offers "Subtitle Video", which opens the subtitle editor:
the video with its subtitles in the picture, a timeline under it and the settings of their look
beside it. The subtitles start from the transcript and the timing of its words, and are then
kept apart from it, with the entry: changing them leaves the transcript as it is. On the
timeline a subtitle is moved, trimmed, split, merged with the next, added or removed, over the
sound of the video, and its edges snap to the words. The look is one for the whole video: the
font, its size and color, an outline, a shadow, a box or a band behind the text with its
opacity and its blur, the place of the subtitle, which can be dragged in the picture, and the
name or a color for each speaker. The Picture tab sets the brightness, the contrast, the light
and dark parts, the saturation and the warmth of the video, and makes a wide video of an
upright one, over its own picture enlarged and blurred. The subtitles are shown in the language
spoken or in a translation already made.

"Export Video…" writes a new MP4 file: H.264, with the sound as it was when it is AAC, at the
original size or at a smaller one among 2160p, 1440p, 1080p, 720p and 480p, in three qualities,
and the size of the file is estimated first. The preview and the export are drawn by the same
code. The video itself is neither changed nor copied: Tympan keeps where its file is, follows it
when it is moved or renamed, and asks for it when it cannot be found. The exported video ends
with a short "Made with Tympan" card, which the Ending line under the settings switches off.

Current limits of the editor: an HDR video is exported in standard colors (Rec. 709, 8-bit
H.264); one look serves the whole video, not one per subtitle; one language is shown at a time.

The Glossary tab of Settings lists the terms to write your way, such as "Kubernetes" or "PRD".
The model takes no hint about the words to expect, so the glossary corrects what it wrote, in
dictations, files and recordings alike: a term is recognised whatever its case, an acronym also
letter by letter, and each term can list what the model writes instead when it hears it ("cube
and at ease"). Whole words only, compared without case, accents or punctuation. In the
history, the book button of a line, or a right click, adds a term from the words that came out
wrong, and corrects that transcript.

The Translate button above a transcript of the history lists the languages macOS translates
into. The language of the transcript is recognised from its text, sentence by sentence, so a
meeting held in several languages is translated from each, and what is already in the language
asked for stays as it is. The translation is shown under each sentence, kept with the
transcript, and offered by the Export menu beside the original; a translation has no word
timings, so a long sentence becomes subtitles that share its time. Several transcripts are
translated one after the other, and the list says which one is at work and which ones wait.
The search of the history also finds a transcript by what its translations say, and shows it
in that language; what was searched is lit in the transcript, and brought into view.
The terms of the glossary are left untranslated from macOS 26.4. macOS translates 13 of the
model's 25 languages: not Bulgarian, Croatian, Czech, Estonian, Greek, Hungarian, Latvian,
Lithuanian, Maltese, Romanian, Slovak or Slovenian. From macOS 26 a translation goes on with
the window closed; on macOS 15, closing the window stops it.

Live Translation, in the menu, opens a window that floats above the others, full-screen ones
included. It listens to the microphone, to an application or to the whole system, and shows
what is said translated into the language chosen, with the original above it if wanted. The
sound being said is read again about three times a second: a word is kept, and translated,
once two readings agree on it, and the words still in doubt are shown fainter after it. Words
follow the speaker by about a second and a half, and the language spoken is recognised
sentence by sentence, so a speaker who changes language is followed. While words come the
controls leave the window with the pointer, so a shared screen shows nothing but the text.
Its Appearance panel sets the size of the text, the width of the window, how see-through it
is and how much it blurs what lies behind.
When it stops, what was said is kept in the history like any transcription, without its
sound, unless Settings says otherwise; its translation is made again from there in a click.
Live translation needs macOS 26, and languages macOS has already downloaded.

Settings also offers Phonon-2.5 English, an English-only model downloaded on demand, and can
unload the model after a time without use.

The Xcode project is generated from `project.yml` and is not versioned: change `project.yml`, never
the project. By default the app is signed to run locally, and macOS then forgets its permissions
at every rebuild. To keep them, create `App/Config/Local.xcconfig`, which is not versioned either:

```
DEVELOPMENT_TEAM = <your team identifier>
CODE_SIGN_IDENTITY = Apple Development
```

A debug build is a separate application, Tympan Dev (`com.vincidev.tympan.dev`), so that it can
run beside an installed Tympan: it has its own permissions, settings and history
(`~/Library/Application Support/Tympan Dev/`), and shares only the downloaded models.

## Command line

```bash
swift build -c release

.build/release/tympan transcribe recording.m4a
.build/release/tympan transcribe talk.mp4 --format srt -o talk.srt
.build/release/tympan bench one-hour-file.m4a
```

`transcribe` reads wav, mp3, m4a, aac, flac and aiff files, and the audio track of mp4 and mov
videos. It writes plain text, `.srt` or `.vtt` subtitles, or JSON with a start and end time for
every word. `bench` times a 10-second utterance and a whole file. Run `tympan help <command>` for
the options.

## Development

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer

swift build
swift test
swift format lint --strict -r App Package.swift Sources Tests scripts

# Tests against the real model; skipped when the variable is not set
TYMPAN_MODEL_DIR="$HOME/Library/Application Support/Tympan/models/Phonon-2.5-CoreML" \
  swift test --filter TympanEngineTests
```

| Module | Role |
|---|---|
| `TympanCore` | The `SpeechEngine` protocol, silence chunking, transcript assembly, exports, progress estimate and the priority queue. No UI, no model. |
| `TympanAudio` | Audio sources: files, the microphone and application audio. Each delivers 16 kHz mono float PCM. |
| `TympanEngine` | `PhononEngine`, built on the PhononCoreML package, the model catalog and the model download. |
| `TympanHistory` | The transcription history: SQLite through GRDB, full-text search, retention. |
| `TympanDiarization` | Tells the speakers of a recording apart. |
| `TympanSubtitles` | Draws subtitles over the pictures of a video, for the preview and for the export, and writes the exported video. |
| `tympan` | The command-line tool: `transcribe` and `bench`. |
| `App/` | Tympan.app: menu bar icon, global shortcut, windows, settings, text insertion, file queue. |

Conventions:

- Swift 6 with strict concurrency, typed errors, no `try!` or force unwrap outside tests.
- One engine call at a time, through `TranscriptionQueue`; dictation goes first.
- Every source goes through `ChunkedTranscriber`, which cuts audio at silences into chunks the
  engine takes in one call.

`phonon-coreml` 1.1.2 was written for Phonon 2. It loads the Phonon-2.5 folder but ignores the
manifest's `leading_pad_s` field, so `PhononEngine` prepends that quarter second of silence to
each utterance and shifts the word timings back. Without it, Fermion Research's check texts are
not reproduced.

The model has four encoder windows (5, 10, 15 and 35 seconds), each prepared separately by the
Neural Engine, about 90 seconds apiece on an M1 Pro. The app is ready as soon as the 15-second
window is, and prepares the others in the background. `PhononEngine` sizes its chunks to the
largest window ready (14.5 seconds at first, 30 once the 35-second window is ready), so an
utterance never waits for a window that is still being prepared. The command-line tool loads the
15-second window only.

The app icon is drawn by `scripts/make-icon.swift`, which writes the icon set in
`App/Resources/Assets.xcassets`. Change the script and run it again rather than editing the images.

The checks that need a person at the Mac are listed in `docs/checklist.md`.

The test fixtures in `Tests/TympanEngineTests/Fixtures` are two 10-second clips in a synthetic
voice, French and English, with their text, and a LibriSpeech clip (CC-BY-4.0) taken from Fermion
Research's checks.

## Releasing

`scripts/release.sh` builds the app for distribution. It needs a "Developer ID Application"
certificate in the keychain.

```bash
scripts/release.sh                                # signed disk image in dist/
scripts/release.sh --notarize PROFILE             # also notarized by Apple and stapled
scripts/release.sh --notarize PROFILE --publish   # also published as a GitHub release
```

The first form sends nothing to Apple; the image opens on the Mac that built it, and Gatekeeper
warns on any other. `--notarize` sends the image to Apple's notary service, with a keychain
profile made once with `xcrun notarytool store-credentials`. Only a notarized image installs
without a warning.

Every form leaves four files in `dist/`: `Tympan-<version>.dmg`, the same image as `Tympan.dmg`,
the name the permanent download link expects, `latest.json`, which tells the website the
version, the build, the size and the checksum, and `Tympan-<version>.dSYM.zip`. `--site DIR`
copies `latest.json` into the website's folder.

A release does not carry the names of its functions, which halves its size. The dSYM archive
holds them: keep it, since a crash report of that version cannot be read without it. It is not
part of the GitHub release. The running app also reads `latest.json` from the website to say
when a new version exists, so the website is updated only once the release is public. The file
names the page of the release, which the notice of a new version opens as "What's New": the
notes of a release are what its users read.

`--publish` creates the release `v<version>` with `Tympan.dmg`. It asks for a clean working tree
on the commit of `origin/main`, and refuses a version that already has a release: raise
`MARKETING_VERSION` first.

The version comes from `App/Config/Base.xcconfig`. The build number is the date and time of the
commit being built, in UTC, such as `20261219.1604`.

The app runs under the hardened runtime with a single entitlement, the microphone
(`App/Config/Tympan.entitlements`). It is not sandboxed: pasting into other applications and
recording their sound are not possible from the sandbox.

## Contributing

Bug reports and ideas are welcome in the [issues](https://github.com/GurYN/tympan/issues). For a
change to the code, open an issue first when it is more than a small fix, so that we agree on the
direction. A pull request passes `swift format lint --strict` and `swift test`.

## Support

Tympan is free. If it saves you some typing, you can
[buy me a coffee](https://buymeacoffee.com/vincidev).

## License

The code is released under the MIT License; see `LICENSE`. The Phonon-2.5 weights are not part of
this repository and keep their CC-BY-4.0 license. Phonon-2.5 is made by Fermion Research and
derives from NVIDIA's Parakeet TDT 0.6B v3.

The licences of the libraries shipped in the app are in `App/Resources/Acknowledgements.txt`,
shown in the About window.
