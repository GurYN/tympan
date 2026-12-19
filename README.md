# Tympan

Local speech-to-text for macOS, written in Swift. Tympan turns speech into text on the Mac with
the Phonon-2.5 model running on the Apple Neural Engine. No audio or text leaves the machine; the
network is only used to download the model.

The engine, the file pipeline and the command-line tool work. The menu bar app, dictation and
application audio capture are not built yet.

## Requirements

- A Mac with Apple silicon, on macOS 15 or later.
- Xcode 16 or later. The tests use Swift Testing, which the Command Line Tools alone cannot run.

## Model

Tympan looks for the model in `~/Library/Application Support/Tympan/models/Phonon-2.5-CoreML`.
Download the Hugging Face repository
[FermionResearch/Phonon-2.5-CoreML](https://huggingface.co/FermionResearch/Phonon-2.5-CoreML)
into that folder; `manifest.json`, `decoder.bin` and `Phonon-2.5.mlpackage` are the files Tympan
needs. The `TYMPAN_MODEL_DIR` variable or the `--model-dir` option point to another folder.

The first time a Mac uses the model, the Neural Engine prepares each of its four windows (5, 10,
15 and 35 seconds) separately: about 90 seconds each on an M1 Pro, six minutes for all four. A
first run that seems stuck is in that preparation. It may happen again after a rebuild.

## Usage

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
swift format lint --strict -r Package.swift Sources Tests

# Tests against the real model; skipped when the variable is not set
TYMPAN_MODEL_DIR="$HOME/Library/Application Support/Tympan/models/Phonon-2.5-CoreML" \
  swift test --filter TympanEngineTests
```

| Module | Role |
|---|---|
| `TympanCore` | The `SpeechEngine` protocol, silence chunking, transcript assembly and exports. No UI, no model. |
| `TympanAudio` | Audio sources. Each delivers 16 kHz mono float PCM, block by block. |
| `TympanEngine` | `PhononEngine`, built on the PhononCoreML package, and the model location. |
| `tympan` | The command-line tool: `transcribe` and `bench`. |

Conventions:

- Swift 6 with strict concurrency, typed errors, no `try!` or force unwrap outside tests.
- One engine call at a time.
- Every source goes through `ChunkedTranscriber`, so no chunk longer than 30 seconds reaches the
  engine.

`phonon-coreml` 1.1.2 was written for Phonon 2. It loads the Phonon-2.5 folder but ignores the
manifest's `leading_pad_s` field, so `PhononEngine` prepends that quarter second of silence to
each utterance and shifts the word timings back. Without it, Fermion Research's check texts are
not reproduced.

The test fixtures in `Tests/TympanEngineTests/Fixtures` are two 10-second clips in a synthetic
voice, French and English, with their text, and a LibriSpeech clip (CC-BY-4.0) taken from Fermion
Research's checks.

## License

The code is released under the MIT License; see `LICENSE`. The Phonon-2.5 weights are not part of
this repository and keep their CC-BY-4.0 license. Phonon-2.5 is made by Fermion Research and
derives from NVIDIA's Parakeet TDT 0.6B v3.
