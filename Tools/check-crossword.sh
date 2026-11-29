#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
# A temporary directory keeps compiler products and module caches out of the repository.
check_dir=$(mktemp -d /tmp/voicechess-crossword-checks.XXXXXX)
sources=(VoiceBoard/CrosswordLexicon.swift VoiceBoard/CrosswordRules.swift
  VoiceBoard/CrosswordSpeech.swift VoiceBoard/CrosswordGame.swift
  VoiceBoard/CrosswordOpponent.swift VoiceBoard/VoiceGameDifficulty.swift)
for check in CrosswordChecks CrosswordGameSimulation; do
  swiftc -O -module-cache-path "$check_dir/modules" "${sources[@]}" "Tests/$check.swift" -o "$check_dir/$check"
  "$check_dir/$check"
done
