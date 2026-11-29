#!/bin/bash
set -euo pipefail

if [[ $# -eq 0 || "$1" == --help ]]; then
    echo "Usage: bash Tools/compare-speech.sh [--validate] manifest.json [report.json]"
    exit 0
fi
if [[ "$1" == --validate && $# -ne 2 ]] || [[ "$1" != --validate && $# -gt 2 ]]; then
    echo "Usage: bash Tools/compare-speech.sh [--validate] manifest.json [report.json]" >&2
    exit 1
fi

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
lockfile="$repo/VoiceBoard.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
index=0
while identity="$(/usr/bin/plutil -extract "pins.$index.identity" raw "$lockfile" 2>/dev/null)"; do
    if [[ "$identity" == chesskit-swift ]]; then
        revision="$(/usr/bin/plutil -extract "pins.$index.state.revision" raw "$lockfile")"
        break
    fi
    index=$((index + 1))
done
if [[ -z "${revision:-}" ]]; then
    echo "Could not find ChessKit in the Xcode project's Package.resolved." >&2
    exit 1
fi

checkout="${CHESSKIT_CHECKOUT:-}"
if [[ -z "$checkout" ]]; then
    for candidate in "$HOME/Library/Developer/Xcode/DerivedData"/VoiceBoard-*/SourcePackages/checkouts/chesskit-swift; do
        if [[ -d "$candidate" && "$(git -C "$candidate" rev-parse HEAD)" == "$revision" ]]; then
            checkout="$candidate"
            break
        fi
    done
fi
if [[ ! -d "$checkout/Sources/ChessKit" || "$(git -C "$checkout" rev-parse HEAD)" != "$revision" ]]; then
    echo "Resolve VoiceBoard's packages in Xcode or set CHESSKIT_CHECKOUT to the pinned ChessKit checkout ($revision)." >&2
    exit 1
fi

build="$(mktemp -d "${TMPDIR:-/tmp}/voicechess-speech.XXXXXX")"
trap 'rm -rf "$build"' EXIT
app="$build/VoiceBoardSpeechComparison.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>VoiceBoardSpeechComparison</string>
    <key>CFBundleIdentifier</key>
    <string>local.voicechess.speech-comparison</string>
    <key>CFBundleName</key>
    <string>VoiceBoard Speech Comparison</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSSpeechRecognitionUsageDescription</key>
    <string>VoiceBoard compares speech recognition on the selected recordings.</string>
</dict>
</plist>
PLIST
cp "$repo/VoiceBoard/Resources/cmudict.txt" "$repo/VoiceBoard/Resources/britfone.csv" "$app/Contents/Resources/"

target="$(uname -m)-apple-macos27.0"
module_cache="$build/modules"
sources=()
while IFS= read -r -d '' file; do sources+=("$file"); done < <(find "$checkout/Sources/ChessKit" -name '*.swift' -print0)
xcrun --sdk macosx swiftc -target "$target" -module-cache-path "$module_cache" \
    -suppress-warnings -emit-library -static -emit-module -module-name ChessKit \
    -emit-module-path "$build/ChessKit.swiftmodule" "${sources[@]}" -o "$build/libChessKit.a"
xcrun --sdk macosx swiftc -target "$target" -module-cache-path "$module_cache" -I "$build" -L "$build" -lChessKit \
    -swift-version 5 -default-isolation MainActor -parse-as-library "$repo/Tests/SpeechComparison.swift" \
    "$repo/VoiceBoard/"{AppSettings,AudioSessionManager,ChessEngineManager,LiveSpeechTranscription,MoveParser,SpeechRecognizerManager,SpokenMoveMatcher}.swift \
    -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker "$app/Contents/Info.plist" \
    -o "$app/Contents/MacOS/VoiceBoardSpeechComparison"

if [[ "$1" == --validate ]]; then
    "$app/Contents/MacOS/VoiceBoardSpeechComparison" "$@"
    exit
fi

# Launch through Launch Services so macOS attributes speech permission to this app.
/usr/bin/codesign --force --sign - "$app"
arguments=()
for path in "$@"; do
    if [[ "$path" == /* ]]; then arguments+=("$path"); else arguments+=("$PWD/$path"); fi
done
touch "$build/stdout" "$build/stderr"
/usr/bin/open -W -n -a "$app" --stdout "$build/stdout" --stderr "$build/stderr" \
    --env "VOICECHESS_COMPARISON_STATUS=$build/status" --args "${arguments[@]}"
cat "$build/stdout"
cat "$build/stderr" >&2
if [[ ! -s "$build/status" ]]; then
    echo "The speech comparison app quit before writing its status." >&2
    exit 1
fi
exit "$(cat "$build/status")"
