# Legal / licensing review notes

Working notes for release review; not legal advice. Confirm decisions with project counsel or the maintainer before distribution.

## Release checklist

- [ ] `THIRD_PARTY_NOTICES.md` matches bundled assets, package revisions, and generated artifacts.
- [ ] Stockfish / StockfishEmbedded (GPLv3): confirm exact source revision, build flags, corresponding source offer or delivery process, and inclusion of license text.
- [ ] Maia3-5M / Core ML export: confirm obligations for distributed weights and conversion output; reconcile the AGPLv3 upstream repository notice with the model card's CC BY 4.0 paper reference. Retain `Tools/export_maia3_coreml.py` and provenance notes.
- [ ] `nn-68752b755c93.nnue`: confirm compatibility with the bundled Stockfish revision and GPLv3 notice.
- [ ] Dictionaries and data (CMUdict, Britfone, Hangman words, Wordnik, ESDB): verify license texts, attribution, filtering descriptions, and source revisions.
- [ ] App Store / distribution: record the decision on GPL/AGPL compatibility with the chosen distribution model.
- [ ] Update notices when resource versions, scripts, or package pins change.

## Review log

| Date | Release / commit | Reviewer | Findings | Decision | Follow-up |
|---|---|---|---|---|---|
| | | | | | |
