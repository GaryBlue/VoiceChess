import XCTest
@testable import VoiceBoard

import Foundation

@MainActor
final class SpokenMoveMatcherTests: XCTestCase {
	private func makeMatcher() -> SpokenMoveMatcher {
		SpokenMoveMatcher(dictionaryURL: repositoryFile("VoiceBoard", "Resources", "cmudict.txt"))
	}

	private var moves: [SpokenMoveCandidate] {
		[
			SpokenMoveCandidate(uci: "a1a5", piece: "rook", captures: false),
			SpokenMoveCandidate(uci: "a1a4", piece: "rook", captures: false),
			SpokenMoveCandidate(uci: "b1c3", piece: "knight", captures: false),
			SpokenMoveCandidate(uci: "c1g5", piece: "bishop", captures: false),
			SpokenMoveCandidate(uci: "d1d5", piece: "queen", captures: true),
			SpokenMoveCandidate(uci: "e2e4", piece: "pawn", captures: false)
		]
	}

	func testAsrMisrecognitions() {
		let matcher = makeMatcher()
		let examples = [
			("boot two-eighty-five", "a1a5"), ("boot 285", "a1a5"),
			("root to ay four", "a1a4"), ("nite too see three", "b1c3"),
			("fish up to gee five", "c1g5"), ("clean takes dee five", "d1d5"),
			("prawn two ee four", "e2e4")
		]
		for (text, expected) in examples {
			let scores = matcher.scores(for: text, candidates: moves)
			check(scores.min { $0.value < $1.value }?.key == expected, "\(text): \(scores)")
		}
	}

	func testMergedDestinationWord() {
		let matcher = makeMatcher()
		let qe2 = SpokenMoveCandidate(uci: "d1e2", piece: "queen", captures: false)
		let scores = matcher.scores(for: "queen eating", candidates: [qe2])
		check(scores["d1e2"] != nil, "\(scores)")

		// The relaxed rank onset must not make a different spoken rank fit.
		for wrong in ["queen e three", "queen e four", "queen e eight"] {
			check(matcher.scores(for: wrong, candidates: [qe2]).isEmpty, wrong)
		}
	}

	func testMergedDestinationAsksForConfirmation() {
		let engine = ChessEngineManager()
		check(engine.loadPosition(fen: "4k3/8/8/8/8/8/8/3QK3 w - - 0 1"))
		let match = engine.matchSpokenMove(["queen eating"], matcher: makeMatcher())
		check(match == .confirm(uci: "d1e2", phrase: "Queen to E 2 check"), "\(match)")
	}

	func testCastling() {
		for (text, san) in [("Castle king side.", "O-O"), ("castle kingside", "O-O"),
							("castle queen side", "O-O-O"), ("castle queen's side", "O-O-O")] {
			check(MoveParser.completeLegacySAN(text) == san, text)
		}
		let kingside = SpokenMoveCandidate(uci: "e1g1", piece: "King", captures: false)
		let score = makeMatcher().scores(for: "castle king sighed", candidates: [kingside])["e1g1"]
		check(score.map { $0 <= SpokenMatchPolicy.automaticCost } == true)
	}

	func testConfidenceLevels() {
		let matcher = makeMatcher()
		let uncertain = matcher.scores(for: "boot two-eighty-five", candidates: moves)["a1a5"]
		let exact = matcher.scores(for: "rook to A5", candidates: moves)["a1a5"]
		check(uncertain.map { $0 > SpokenMatchPolicy.automaticCost } == true)
		check(exact.map { $0 + SpokenMatchPolicy.alternativeCost < (uncertain ?? .infinity) } == true)
	}

	func testPromotions() {
		let matcher = makeMatcher()
		let promotions = [
			SpokenMoveCandidate(uci: "e7e8q", piece: "pawn", captures: false),
			SpokenMoveCandidate(uci: "e7e8r", piece: "pawn", captures: false),
			SpokenMoveCandidate(uci: "e7e8n", piece: "pawn", captures: false)
		]
		let queen = matcher.scores(for: "pawn to e eight promote to queen", candidates: promotions)
		check(queen.min { $0.value < $1.value }?.key == "e7e8q")
		let knight = matcher.scores(for: "pawn to ee eight promote to knight", candidates: promotions)
		check(knight.min { $0.value < $1.value }?.key == "e7e8n")
		check(matcher.scores(for: "pawn to e eight", candidates: promotions)["e7e8q"]
			  .map { $0 <= SpokenMatchPolicy.automaticCost } == true)
	}

	func testBritishPronunciations() {
		let matcher = makeMatcher()
		let d4 = SpokenMoveCandidate(uci: "d2d4", piece: "pawn", captures: false)
		let qe2 = SpokenMoveCandidate(uci: "d1e2", piece: "queen", captures: false)
		check(matcher.scores(for: "hint", candidates: [qe2]).isEmpty)
		check(matcher.scores(for: "four", candidates: [d4]).isEmpty)

		let britishDictionary = repositoryFile("VoiceBoard", "Resources", "britfone.csv")
		for localeIdentifier in ["en_GB", "en-GB"] {
			let british = SpokenMoveMatcher(
				dictionaryURL: repositoryFile("VoiceBoard", "Resources", "cmudict.txt"),
				localeIdentifier: localeIdentifier,
				britishDictionaryURL: britishDictionary
			)
			check(british.closestPhrase(to: "default", candidates: ["d4"],
										maximumCost: SpokenMatchPolicy.wordCost) { [$0] } == "d4")
			let score = british.scores(for: "default", candidates: [d4])["d2d4"]
			check(score.map { $0 > SpokenMatchPolicy.automaticCost } == true)
			check(british.scores(for: "d4", candidates: [d4])["d2d4"]
				  .map { $0 <= SpokenMatchPolicy.automaticCost } == true)
		}
		check(!SpokenMoveMatcher.usesBritishPronunciations(for: "en_US"))

		let automaticBritish = SpokenMoveMatcher.configured(localeIdentifier: "en_GB")
		check(automaticBritish.closestPhrase(to: "default", candidates: ["d4"],
											 maximumCost: SpokenMatchPolicy.wordCost) { [$0] } == "d4")
		let pinnedBritish = SpokenMoveMatcher.configured(localeIdentifier: "en_US", pronunciation: .british)
		check(pinnedBritish.closestPhrase(to: "default", candidates: ["d4"],
										  maximumCost: SpokenMatchPolicy.wordCost) { [$0] } == "d4")
		let pinnedAmerican = SpokenMoveMatcher.configured(localeIdentifier: "en_GB", pronunciation: .american)
		check(pinnedAmerican.closestPhrase(to: "default", candidates: ["d4"],
										   maximumCost: SpokenMatchPolicy.wordCost) { [$0] } == nil)
	}

	func testAmbiguousOrigins() {
		let matcher = makeMatcher()
		let secondRook = SpokenMoveCandidate(uci: "h5a5", piece: "rook", captures: false)
		let ambiguous = matcher.scores(for: "boot two-eighty-five", candidates: moves + [secondRook])
		check(ambiguous["a1a5"] == ambiguous["h5a5"])

		let rooks = [
			SpokenMoveCandidate(uci: "a1a5", piece: "rook", captures: false),
			SpokenMoveCandidate(uci: "h1a5", piece: "rook", captures: false)
		]
		for text in ["rook from a1 to a5", "rook form a1 to a5"] {
			let scores = matcher.scores(for: text, candidates: rooks)
			check((scores["a1a5"] ?? .infinity) < (scores["h1a5"] ?? .infinity), text)
		}
	}

	func testNoiseAndUnknownWordsDoNotBlockMatching() {
		let matcher = makeMatcher()
		let e4 = SpokenMoveCandidate(uci: "e2e4", piece: "pawn", captures: false)
		for text in ["pawn to e four please", "um pawn to e four", "flurble pawn to e four"] {
			let score = matcher.scores(for: text, candidates: [e4])["e2e4"]
			check(score.map { $0 <= SpokenMatchPolicy.automaticCost } == true, text)
		}
	}

	func testConnectorFuzziness() {
		let matcher = makeMatcher()
		check(matcher.matchesSpelling("form", "from"))
		check(matcher.matchesSpelling("frum", "from"))
		check(matcher.matchesSpelling("take", "takes"))
		check(matcher.matchesSpelling("promotion", "promote"))
		check(!matcher.matchesSpelling("four", "from"))
		check(!matcher.matchesSpelling("banana", "promote"))
	}

	func testWordMatching() {
		let matcher = makeMatcher()
		let colours = ["black", "white"]
		check(matcher.closestWord(to: "back", candidates: colours) { [$0] } == "black")
		check(matcher.closestWord(to: "wide", candidates: colours) { [$0] } == "white")
		let pieces = ["pawn", "knight", "bishop", "rook", "queen", "king"]
		check(matcher.closestWord(to: "nights", candidates: pieces) { [$0, $0 + "s"] } == "knight")
		check(matcher.closestWord(to: "prawns", candidates: pieces) { [$0, $0 + "s"] } == "pawn")
		check(matcher.closestWord(to: "unrelated", candidates: pieces) { [$0, $0 + "s"] } == nil)
		check(matcher.closestWord(to: "night", candidates: ["knight", "nite"]) { [$0] } == nil)
	}

	func testUnrelatedPhrasesStayBelowAutoPlayConfidence() {
		let matcher = makeMatcher()
		for text in ["buy me five coffees", "buy me five", "look at five", "take five",
					 "turn off the light", "good morning"] {
			check(matcher.scores(for: text, candidates: moves).values.allSatisfy {
				$0 > SpokenMatchPolicy.automaticCost
			}, text)
		}
	}

	func testCrossDestinationTieAsksForSquare() {
		let engine = ChessEngineManager()
		check(engine.loadPosition(fen: "4k3/8/8/8/8/8/8/R3K3 w - - 0 1"))
		let match = engine.matchSpokenMove(["rook a five or six"], matcher: makeMatcher())
		check(match == .chooseDestination(moves: ["a1a4", "a1a5"], piece: "Rook"), "\(match)")
	}

	func testLargeLegalMoveSetRemainsResponsive() {
		let matcher = makeMatcher()
		let candidates = "abcdefgh".flatMap { file in
			(1...8).map { rank in
				SpokenMoveCandidate(uci: "a1\(file)\(rank)", piece: "rook", captures: false)
			}
		}
		measure {
			_ = matcher.scores(for: "rook from a1 to a5", candidates: candidates)
		}
	}
}
