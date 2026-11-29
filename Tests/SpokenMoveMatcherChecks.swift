// From the repository root:
// swiftc VoiceBoard/{MoveParser,SpokenMoveMatcher}.swift Tests/SpokenMoveMatcherChecks.swift -o /tmp/check-spoken-moves && /tmp/check-spoken-moves
import Foundation

@main
struct SpokenMoveMatcherChecks {
	static func main() {
		let url = URL(fileURLWithPath: "VoiceBoard/Resources/cmudict.txt")
		let matcher = SpokenMoveMatcher(dictionaryURL: url)
		let moves = [
			SpokenMoveCandidate(uci: "a1a5", piece: "rook", captures: false),
			SpokenMoveCandidate(uci: "a1a4", piece: "rook", captures: false),
			SpokenMoveCandidate(uci: "b1c3", piece: "knight", captures: false),
			SpokenMoveCandidate(uci: "c1g5", piece: "bishop", captures: false),
			SpokenMoveCandidate(uci: "d1d5", piece: "queen", captures: true),
			SpokenMoveCandidate(uci: "e2e4", piece: "pawn", captures: false)
		]
		let examples = [
			("boot two-eighty-five", "a1a5"), ("boot 285", "a1a5"),
			("root to ay four", "a1a4"), ("nite too see three", "b1c3"),
			("fish up to gee five", "c1g5"), ("clean takes dee five", "d1d5"),
			("prawn two ee four", "e2e4")
		]
		for (text, expected) in examples {
			let scores = matcher.scores(for: text, candidates: moves)
			precondition(scores.min { $0.value < $1.value }?.key == expected, "\(text): \(scores)")
		}
		for (text, san) in [("Castle king side.", "O-O"), ("castle kingside", "O-O"),
							("castle queen side", "O-O-O"), ("castle queen's side", "O-O-O")] {
			precondition(MoveParser.completeLegacySAN(text) == san, text)
		}
		let kingside = SpokenMoveCandidate(uci: "e1g1", piece: "King", captures: false)
		precondition(matcher.scores(for: "castle king sighed", candidates: [kingside])["e1g1"] == 0)
		let uncertain = matcher.scores(for: "boot two-eighty-five", candidates: moves)["a1a5"]!
		precondition(uncertain > SpokenMoveMatcher.automaticCost)
		let exact = matcher.scores(for: "rook to A5", candidates: moves)["a1a5"]!
		precondition(exact + SpokenMoveMatcher.alternativeCost < uncertain)

		let britishDictionary = URL(fileURLWithPath: "VoiceBoard/Resources/britfone.csv")
		let d4 = SpokenMoveCandidate(uci: "d2d4", piece: "pawn", captures: false)
		let a4 = SpokenMoveCandidate(uci: "a2a4", piece: "pawn", captures: false)
		let qe2 = SpokenMoveCandidate(uci: "d1e2", piece: "queen", captures: false)
		precondition(matcher.scores(for: "hint", candidates: [qe2]).isEmpty)
		precondition(matcher.scores(for: "four", candidates: [d4]).isEmpty)
		guard let a4Score = matcher.scores(for: "I fall", candidates: [a4])["a2a4"] else {
			preconditionFailure("Expected an adjacent AY sound and rank to qualify for A4 confirmation.")
		}
		precondition(a4Score > SpokenMoveMatcher.automaticCost)
		precondition(matcher.scores(for: "I bought four", candidates: [a4]).isEmpty)
		guard let defaultScore = matcher.scores(for: "default", candidates: moves + [d4])["d2d4"] else {
			preconditionFailure("Expected default to match D4 for confirmation.")
		}
		precondition(defaultScore > SpokenMatchPolicy.automaticCost)
		guard let connectorScore = matcher.scores(for: "pawn to default please", candidates: [d4])["d2d4"] else {
			preconditionFailure("Expected a move phrase with a connector to qualify for confirmation.")
		}
		precondition(connectorScore > SpokenMatchPolicy.automaticCost)
		precondition(matcher.closestPhrase(to: "default", candidates: ["d4"], maximumCost: SpokenMatchPolicy.wordCost) { [$0] } == nil)
		for localeIdentifier in ["en_GB", "en-GB"] {
			let british = SpokenMoveMatcher(dictionaryURL: url, localeIdentifier: localeIdentifier,
											britishDictionaryURL: britishDictionary)
			precondition(british.closestPhrase(to: "default", candidates: ["d4"], maximumCost: SpokenMatchPolicy.wordCost) { [$0] } == "d4")
			guard let shortPhraseScore = british.scores(for: "default", candidates: [d4])["d2d4"] else {
				preconditionFailure("Expected the four-phoneme UK D4 to qualify for confirmation.")
			}
			precondition(shortPhraseScore > SpokenMatchPolicy.automaticCost)
			precondition(british.scores(for: "d4", candidates: [d4])["d2d4"] == 0)
		}
		precondition(!SpokenMoveMatcher.usesBritishPronunciations(for: "en_US"))

		let secondRook = SpokenMoveCandidate(uci: "h5a5", piece: "rook", captures: false)
		let ambiguous = matcher.scores(for: "boot two-eighty-five", candidates: moves + [secondRook])
		precondition(ambiguous["a1a5"] == ambiguous["h5a5"])
		for text in ["buy me five coffees", "buy me five", "look at five", "take five", "turn off the light", "good morning"] {
			precondition(matcher.scores(for: text, candidates: moves).values.allSatisfy {
				$0 > SpokenMoveMatcher.automaticCost
			}, text)
		}
		let colours = ["black", "white"]
		precondition(matcher.closestWord(to: "back", candidates: colours) { [$0] } == "black")
		precondition(matcher.closestWord(to: "wide", candidates: colours) { [$0] } == "white")
		let pieces = ["pawn", "knight", "bishop", "rook", "queen", "king"]
		precondition(matcher.closestWord(to: "nights", candidates: pieces) { [$0, $0 + "s"] } == "knight")
		precondition(matcher.closestWord(to: "prawns", candidates: pieces) { [$0, $0 + "s"] } == "pawn")
		precondition(matcher.closestWord(to: "unrelated", candidates: pieces) { [$0, $0 + "s"] } == nil)
		precondition(matcher.closestWord(to: "night", candidates: ["knight", "nite"]) { [$0] } == nil)

		let rooks = [
			SpokenMoveCandidate(uci: "a1a5", piece: "rook", captures: false),
			SpokenMoveCandidate(uci: "h1a5", piece: "rook", captures: false)
		]
		for text in ["rook from a1 to a5", "rook form a1 to a5"] {
			let scores = matcher.scores(for: text, candidates: rooks)
			precondition((scores["a1a5"] ?? .infinity) < (scores["h1a5"] ?? .infinity), text)
		}
		precondition(matcher.matchesSpelling("form", "from"))
		precondition(!matcher.matchesSpelling("four", "from"))
		for text in ["pawn to e four please", "um pawn to e four", "flurble pawn to e four"] {
			let score = matcher.scores(for: text, candidates: [SpokenMoveCandidate(uci: "e2e4", piece: "pawn", captures: false)])["e2e4"]
			precondition(score.map { $0 <= SpokenMatchPolicy.automaticCost } == true, text)
		}
		print("Spoken move matching checks passed.")
	}
}
