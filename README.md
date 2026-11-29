# VoiceBoard

A voice-controlled game app for Apple platforms. Chess is played by speaking moves; the app also includes checkers, hangman, Connect Four, and a Scrabble-style crossword game. Spoken feedback, earcons, board readouts, and command discovery make the games usable without looking at the screen.

## Requirements

- Xcode 27 or later (the project uses the JSON `.xcproj` format)
- Swift 6 toolchain
- iOS 26 / macOS 26 / visionOS 26 deployment targets (`SpeechTranscriber` baseline; the legacy `SFSpeechRecognizer` path covers unsupported devices)

## Building and testing

From this directory:

```sh
# List targets and schemes
xcodebuild -list -project VoiceBoard.xcodeproj

# Build the app for the native simulator architecture
xcodebuild build -project VoiceBoard.xcodeproj -scheme VoiceBoard \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO

# Run the unit tests on macOS
xcodebuild test -project VoiceBoard.xcodeproj -scheme VoiceBoard \
  -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO
```

The Xcode scheme `VoiceBoard` includes the `VoiceBoardTests` target.

### CI

Workflow: `.github/workflows/ci.yml` (`CI`), triggered by `push` and `pull_request` on `macos-latest` with Xcode 27.2. It runs:

1. `xcodebuild test -project VoiceBoard.xcodeproj -scheme VoiceBoard -configuration Debug -destination 'platform=macOS' -derivedDataPath .build/derived-data CODE_SIGNING_ALLOWED=NO`
2. `bash Tools/check-crossword.sh`
3. Standalone `swiftc` checks from `Tests/AdditionalGameChecks.swift` and `Tests/SpokenMoveMatcherChecks.swift`

Run the same commands from this directory to reproduce CI locally. CI currently does not cover iOS/visionOS simulators, physical devices, signing/release packaging, or on-demand resource delivery.

### Standalone checks

The original check scripts still run without building the app:

```sh
bash Tools/check-crossword.sh

swiftc VoiceBoard/CheckersGame.swift VoiceBoard/HangmanGame.swift \
  VoiceBoard/VoiceGameDifficulty.swift Tests/AdditionalGameChecks.swift \
  -o /tmp/check-additional && /tmp/check-additional

swiftc VoiceBoard/MoveParser.swift VoiceBoard/SpokenMoveMatcher.swift \
  Tests/SpokenMoveMatcherChecks.swift -o /tmp/check-spoken && /tmp/check-spoken
```

See `Tests/SpeechComparison.md` for comparing `SFSpeechRecognizer` with `SpeechTranscriber` on recorded clips.

## Device/test matrix checklist

| Platform | Target | Minimum check | Coverage |
|---|---|---|---|
| macOS | Apple Silicon or Intel, macOS 26+ | `xcodebuild test`, launch smoke test | CI + local |
| iOS Simulator | arm64 iPhone/iPad | Build, launch, speech permission flow, smoke-test all five games | Local; CI TBD |
| iOS device | Physical iPhone/iPad | Microphone and speech recognition, audio-session/earcon behaviour, offline-only speech, large-resource load, save/restore | Manual |
| visionOS / xrOS | Simulator and device, if shipping that target | Build, UI smoke test, speech/audio checks | Manual/TBD |

Release checklist: first-run permissions, offline-only speech on/off, OS speech-language download behaviour, NNUE/Maia/lexicon loading, game checkpoint restore, VoiceOver basics, and signing/profile sanity.

## Architecture

- `VoiceBoard/` — app sources.
  - `GameCoordinator.swift` owns the interaction state and wires speech recognition, synthesis, engines, and game sessions together. Its dependencies are injected through `CoordinatorServices.swift`; `GameStateMachine.swift` records and validates explicit state transitions, and `VoiceCommandClassifier.swift` holds pure command phrase predicates.
  - `VoiceGame.swift` is the enum that dispatches to the non-chess games; `ChessEngineManager.swift` handles chess rules, move parsing, and analysis.
  - `SpeechRecognizerManager.swift` prefers `SpeechTranscriber` and falls back to `SFSpeechRecognizer`. Offline-only recognition is enforced through `AppSettings`.
  - `SpokenMoveMatcher.swift` converts transcripts to phonemes, tolerates ASR errors with weighted edit distance, and shares its thresholds through `SpokenMatchPolicy`. Pronunciation can follow the system locale or be pinned to American or British English from Settings.
  - `VoiceSynthesizer.swift`, `AudioSessionManager.swift`, and the bundled `.aiff` assets provide speech, earcons, and audio-session coordination.
  - `ChessEngineManager`, `StockfishEngineManager`, and `MaiaCoreMLEngineManager` implement difficulty tiers; `PuzzleLibrary.swift` and `GameSessionStore.swift` provide puzzles and checkpointing.
  - `ContentView.swift` presents a single voice-first status card with secondary microphone, transcript, history, and command cards. `VoiceStatusPresentation.swift` maps coordinator state to consistent visual tones and copy.
- `VoiceBoardTests/` — XCTest coverage converted from the standalone scripts.
- `Tests/` — original standalone checks and speech-comparison tooling.
- `Tools/` — lexicon generation, speech comparison, and Maia Core ML export utilities.
- `VoiceBoard/Resources/` — dictionaries, puzzles, Stockfish NNUE, and the Maia Core ML model.

## Resource management

| Resource | Path | Approx. size | Used by | Delivery |
|---|---|---:|---|---|
| Stockfish NNUE | `VoiceBoard/Resources/nn-68752b755c93.nnue` | ~132 MB | Chess evaluation | Bundled |
| Maia Core ML model | `VoiceBoard/Resources/Maia3-5M.mlpackage` | Model package | Maia analysis | Bundled |
| Crossword lexicon | `VoiceBoard/Resources/crossword-lexicon-v1.tsv` | ~2.2 MB | Crossword rules/opponent | Bundled |
| CMUdict | `VoiceBoard/Resources/cmudict.txt` | ~3.5 MB | Spoken move matching | Bundled |
| Britfone | `VoiceBoard/Resources/britfone.csv` | ~423 KB | Optional British pronunciation matching | Bundled |
| Mate puzzles | `VoiceBoard/Resources/mate_puzzles.json` | ~247 KB | Puzzle mode | Bundled |

On-demand resource delivery is **not implemented**. If it is added, document the resource tags, trigger points, offline/failure UX, storage impact, and release verification. These app resources are separate from speech-language assets downloaded by the OS for `SpeechTranscriber`/`SFSpeechRecognizer`.

## Simulator architectures

`EXCLUDED_ARCHS[sdk=iphonesimulator*] = x86_64` is set at project level. The vendored `StockfishEmbedded` package does not compile its NEON paths for the Intel simulator slice with current SDKs; the app builds and tests natively on arm64 and on macOS.

## Licensing

Third-party components, including GPLv3 Stockfish and AGPLv3 Maia assets, are documented in `THIRD_PARTY_NOTICES.md`. Use `LEGAL_REVIEW.md` to record the pre-release compliance review; it is working documentation, not legal advice.
