# Comparing speech recognizers

On macOS 27 or later with Xcode, record separate clips of chess moves and list them in a JSON manifest. Use short square names and full move phrases, including cases that the app gets wrong. Both recognizers process each file from the manifest.

```json
[
  { "file": "recordings/d-four.m4a", "expectedUCI": "d2d4" },
  { "file": "recordings/b-four.m4a", "expectedUCI": "b2b4" },
  { "file": "recordings/pawn-to-d-four.m4a", "expectedUCI": "d2d4" }
]
```

Paths can be absolute or relative to the manifest. Each expected move is in UCI notation, with a source and destination. Add a `fen` field for a position other than the initial board.

From the VoiceChess repository root, run the comparison in Terminal. macOS may ask for Speech Recognition permission, and SpeechTranscriber can download its language assets on the first run.

```sh
bash Tools/compare-speech.sh /path/to/manifest.json /path/to/report.json
```

Use `--validate /path/to/manifest.json` to check files and moves without invoking either recognizer. The script uses the ChessKit revision resolved by Xcode. If your checkout is outside Xcode's default DerivedData directory, set `CHESSKIT_CHECKOUT` to its path.

The comparison sends the app's current recognition settings and legal-move hints to `SFSpeechRecognizer`. It collects text alternatives from both recognizers and runs them through the same production chess move matcher without applying the move. Results include the ranked transcripts, proposed moves, correct and wrong automatic moves, confirmations, and recognition errors. The timing measures file processing through the final transcript with language assets installed. Live microphone timing will differ.

With a recognizer locale of `en_GB` or `en-GB`, the harness also scores the same ranked transcripts using Britfone, with CMUdict as a fallback for missing words. The JSON report records those decisions in `ukLookup` alongside the US-English decisions.
