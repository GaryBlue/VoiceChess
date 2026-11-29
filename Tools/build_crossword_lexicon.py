#!/usr/bin/env python3
"""Build offline Crossword data from pinned, separately downloaded upstreams.

Wordnik: https://github.com/wordnik/wordlist/tree/46e6215d0f90356afe9c8ba4be347e7e98cb425c
ESDB: https://github.com/en-wl/wordlist/tree/1e5b7d3a72f47a71da5d28686c1dd4b397178485
Usage: python3 Tools/build_crossword_lexicon.py WORDNIK_FILE ESDB_DIRECTORY
Run `make` in ESDB_DIRECTORY first. No network access is performed by this script.
"""
import hashlib
import json
import pathlib
import re
import subprocess
import sys

wordnik, esdb = map(pathlib.Path, sys.argv[1:])
resources = pathlib.Path(__file__).resolve().parents[1] / 'VoiceChess/Resources'
expected = 'bfd1b4eb4ade1ba81e84c7e24248b9a1aecec9d9baa427453b367a83e30e0451'
if hashlib.sha256(wordnik.read_bytes()).hexdigest() != expected:
    raise SystemExit('Wordnik source differs from the pinned revision; review and version the lexicon before updating.')
words = sorted({w for line in wordnik.read_text().splitlines()
                if re.fullmatch('[a-z]{2,15}', w := line.strip().strip('"'))})
# Familiarity only: acceptance always comes exclusively from Wordnik.
# Include US and UK forms; exclude abbreviations, proper names and special categories.
tiers = []
for size in (60, 70):
    result = subprocess.run([str(esdb.resolve() / 'scowl'), '--db', str(esdb.resolve() / 'scowl.db'),
                             'word-list', str(size), 'A,B,Z', '1', '--categories=',
                             '--wo-poses=abbr', '--nosuggest', ''],
                            cwd=esdb, check=True, capture_output=True, text=True)
    tiers.append({w for w in result.stdout.splitlines() if re.fullmatch('[a-z]{2,15}', w)})
text = ''.join(f'{w.upper()}\t{0 if w in tiers[0] else 1 if w in tiers[1] else 2}\n' for w in words)
output = resources / 'crossword-lexicon-v1.tsv'
output.write_text(text)
(resources / 'Crossword-ESDB-LICENSE.txt').write_text((esdb / 'Copyright').read_text())
manifest = {
    'version': 'crossword-v1',
    'wordnikRevision': '46e6215d0f90356afe9c8ba4be347e7e98cb425c',
    'esdbRevision': '1e5b7d3a72f47a71da5d28686c1dd4b397178485',
    'wordnikSourceSHA256': hashlib.sha256(wordnik.read_bytes()).hexdigest(),
    'outputSHA256': hashlib.sha256(output.read_bytes()).hexdigest(),
    'acceptedWords': len(words),
    'familiarityCounts': [sum(w in tiers[0] for w in words),
                          sum(w in tiers[1] and w not in tiers[0] for w in words),
                          sum(w not in tiers[1] and w not in tiers[0] for w in words)],
    'policy': 'Wordnik lowercase ASCII words, lengths 2–15. ESDB 60/70 US and UK tiers affect AI preference only. Not an official Scrabble lexicon. No content-safety filtering is claimed.'
}
(resources / 'crossword-lexicon-v1.json').write_text(json.dumps(manifest, indent=2) + '\n')
print(json.dumps(manifest, indent=2))
