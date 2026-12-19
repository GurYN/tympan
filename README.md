# Tympan

Local speech-to-text for macOS, written in Swift. Tympan turns speech into text on the Mac with
the Phonon-2.5 model running on the Apple Neural Engine. No audio or text leaves the machine; the
network is only used to download the model.

The menu bar app dictates into any application with a global shortcut, transcribes audio and
video files, transcribes the sound of another application, and keeps a searchable history.
The command-line tool transcribes files too.

## Requirements

- A Mac with Apple silicon, on macOS 15 or later.
- Xcode 16 or later. The tests use Swift Testing, which the Command Line Tools alone cannot run.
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
before the first transcription. A first run that seems stuck is in that preparation. It may
happen again after a rebuild.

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

Settings also offers Phonon-2.5 English, an English-only model downloaded on demand, and can
unload the model after a time without use.

The Xcode project is generated from `project.yml` and is not versioned: change `project.yml`, never
the project. By default the app is signed to run locally, and macOS then forgets its permissions
at every rebuild. To keep them, create `App/Config/Local.xcconfig`, which is not versioned either:

```
DEVELOPMENT_TEAM = <your team identifier>
CODE_SIGN_IDENTITY = Apple Development
```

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
swift format lint --strict -r App Package.swift Sources Tests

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
scripts/release.sh                      # signed disk image in dist/
scripts/release.sh --notarize PROFILE   # also notarized by Apple and stapled
```

The first form sends nothing to Apple; the image opens on the Mac that built it, and Gatekeeper
warns on any other. The second form sends the image to Apple's notary service, with a keychain
profile made once with `xcrun notarytool store-credentials`. Only a notarized image installs
without a warning.

The app runs under the hardened runtime with a single entitlement, the microphone
(`App/Config/Tympan.entitlements`). It is not sandboxed: pasting into other applications and
recording their sound are not possible from the sandbox.

## License

The code is released under the MIT License; see `LICENSE`. The Phonon-2.5 weights are not part of
this repository and keep their CC-BY-4.0 license. Phonon-2.5 is made by Fermion Research and
derives from NVIDIA's Parakeet TDT 0.6B v3.

The licences of the libraries shipped in the app are in `App/Resources/Acknowledgements.txt`,
shown in the About window.
