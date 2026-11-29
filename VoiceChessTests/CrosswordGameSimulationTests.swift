import XCTest
@testable import VoiceChess

// Compile with the same sources as CrosswordChecks.swift, substituting this test file.
import Foundation


@MainActor
final class CrosswordGameSimulationTests: XCTestCase {
	typealias R = CrosswordRules
	struct Seeded: RandomNumberGenerator {
		var state: UInt64 = 42
		mutating func next() -> UInt64 { state = state &* 6364136223846793005 &+ 1442695040888963407; return state }
	}
	func testChecks() throws {
		let dictionary = CrosswordLexicon(text: try String(contentsOf: repositoryFile("VoiceChess", "Resources", "crossword-lexicon-v1.tsv"), encoding: .utf8))
		var rng = Seeded()
		let initialBag = R.fullBag.shuffled(using: &rng)
		for difficulty in VoiceGameDifficulty.allCases {
			var game = CrosswordGame(difficulty: difficulty, bag: initialBag)
			var history: [String] = []
			let start = Date()
			var turns = 0
			while !game.finished && turns < 120 {
				let position = CrosswordOpponent.Position(board: game.board, rack: game.playerRack, bagCount: game.bag.count, opponentTileCount: game.computerRack.count)
				let action = CrosswordOpponent.choose(position, difficulty: .normal, lexicon: dictionary)
				let command: String
				switch action {
				case .play(let move):
					let p = move.placement
					command = "play \(p.word) \(p.direction.rawValue) from \(R.square(p.start))" + p.blanks.sorted().map { " blank at \(R.square(p.start + $0 * p.direction.step))" }.joined()
				case .exchange(let tiles): command = "exchange " + tiles.map(R.name).joined(separator: " ")
				case .pass: command = "pass"
				}
				let proposal = game.respond(to: command, history: history, lexicon: dictionary)
				check(game.pending != nil, "\(command): \(proposal.message)")
				history += game.respond(to: "yes", history: history, lexicon: dictionary).history
				if !game.finished { history += game.respond(to: "ready", history: history, lexicon: dictionary).history }
				if !game.finished { _ = game.respond(to: "ready", history: history, lexicon: dictionary) }
				let allTiles = game.board.compactMap { $0 }.map { $0.blank ? UInt8(0) : $0.letter } + game.playerRack + game.computerRack + game.bag
				check(allTiles.sorted() == R.fullBag.sorted(), "Tile conservation failed")
				check(game.playerRack.count <= 7 && game.computerRack.count <= 7)
				game = try JSONDecoder().decode(CrosswordGame.self, from: JSONEncoder().encode(game))
				turns += 1
			}
			check(game.finished, "Game did not finish")
			print("Complete \(difficulty) game: \(turns) rounds, scores \(game.scores), \(Date().timeIntervalSince(start)) seconds")
		}
		let blankStart = Date()
		let blankMoves = CrosswordOpponent.moves(board: Array(repeating: nil, count: 225), rack: Array("AEIRS".utf8) + [0, 0], lexicon: dictionary)
		check(!blankMoves.isEmpty)
		print("Two-blank opening: \(blankMoves.count) legal placements in \(Date().timeIntervalSince(blankStart)) seconds")
	}
}
