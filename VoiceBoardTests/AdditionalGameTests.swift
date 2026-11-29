import XCTest
@testable import VoiceBoard

// From the repository root:
// swiftc VoiceBoard/{CheckersGame,HangmanGame,VoiceGameDifficulty}.swift Tests/AdditionalGameChecks.swift -o /tmp/check-additional-games && /tmp/check-additional-games
import Foundation


@MainActor
final class AdditionalGameTests: XCTestCase {
	func testChecks() throws {
		try Self.checkersRules()
		try Self.checkersDifficulty()
		try Self.hiddenWord()
		try Self.hangmanDifficulty()
		Self.hangmanDictionary()
		print("Checkers and hangman checks passed.")
	}

	private static func checkersRules() throws {
		let opening = CheckersGame()
		check(opening.turn == .red && opening.legalMoves.count == 7)
		check(opening.computerMove().map(opening.legalMoves.contains) == true)

		var board = [CheckersGame.Checker?](repeating: nil, count: 64)
		board[0] = .init(side: .red)
		board[18] = .init(side: .red)
		board[27] = .init(side: .white)
		board[45] = .init(side: .white)
		var game = CheckersGame(board: board, turn: .red)
		let fullJump = CheckersGame.Move(path: [18, 36, 54], captures: [27, 45])
		check(game.legalMoves == [fullJump])
		check(!game.play(.init(path: [18, 36], captures: [27])))
		check(game.play(fullJump))
		check(game.board[27] == nil && game.board[45] == nil)
		check(game.result == .winner(.red))

		board = [CheckersGame.Checker?](repeating: nil, count: 64)
		board[41] = .init(side: .red)
		board[50] = .init(side: .white)
		board[52] = .init(side: .white)
		game = CheckersGame(board: board, turn: .red)
		let crowningJump = CheckersGame.Move(path: [41, 59], captures: [50])
		check(game.legalMoves == [crowningJump] && game.play(crowningJump))
		check(game.board[59]?.isKing == true && game.board[52] != nil)
		check(game.boardReadout(rank: 8).contains("red king on D 8"))

		board = [CheckersGame.Checker?](repeating: nil, count: 64)
		board[0] = .init(side: .red, isKing: true)
		board[63] = .init(side: .white, isKing: true)
		game = CheckersGame(board: board, turn: .red)
		for _ in 0..<2 {
			for path in [[0, 9], [63, 54], [9, 0], [54, 63]] {
				check(game.play(.init(path: path, captures: [])))
			}
			game = try JSONDecoder().decode(CheckersGame.self, from: JSONEncoder().encode(game))
		}
		check(game.result == .draw)
	}

	private static func hiddenWord() throws {
		var game = HangmanGame(answer: "pepper")
		check(game.result == nil && game.remaining == 6)
		check(game.display.hasPrefix("_ _ _ _ _ _"))
		check(!game.introduction.uppercased().contains("PEPPER"))
		guard case .correct = game.guess(.letter("P")) else { return XCTFail("precondition failure") }
		check(game.display.hasPrefix("P _ P P _ _"))
		guard case .incorrect = game.guess(.letter("Z")) else { return XCTFail("precondition failure") }
		guard case .repeated = game.guess(.letter("Z")) else { return XCTFail("precondition failure") }
		check(game.remaining == 5)

		game = try JSONDecoder().decode(HangmanGame.self, from: JSONEncoder().encode(game))
		check(game.display.hasPrefix("P _ P P _ _") && game.remaining == 5)
		guard case .correct = game.guess(.word("PEPPER")) else { return XCTFail("precondition failure") }
		check(game.result == "You win. The word was PEPPER.")

		game = HangmanGame(answer: "moon")
		for letter in ["A", "B", "C", "D", "E", "F"] {
			guard case .incorrect = game.guess(.letter(letter)) else { return XCTFail("precondition failure") }
		}
		check(game.result == "Out of guesses. The word was MOON.")
	}

	private static func checkersDifficulty() throws {
		var board = [CheckersGame.Checker?](repeating: nil, count: 64)
		board[16] = .init(side: .white, isKing: true)
		board[31] = .init(side: .white)
		board[41] = .init(side: .white)
		board[47] = .init(side: .white, isKing: true)
		board[27] = .init(side: .red)
		board[34] = .init(side: .red, isKing: true)
		board[45] = .init(side: .red)
		board[48] = .init(side: .red)

		let expectedMoves: [(VoiceGameDifficulty, [[Int]])] = [
			(.easy, [[31, 22], [41, 32]]),
			(.normal, [[47, 38]]),
			(.hard, [[16, 9]])
		]
		for (difficulty, expectedPaths) in expectedMoves {
			let game = CheckersGame(board: board, turn: .white, difficulty: difficulty)
			let data = try JSONEncoder().encode(game)
			let restored = try JSONDecoder().decode(CheckersGame.self, from: data)
			check(restored.difficulty == difficulty)
			guard let move = restored.computerMove() else { return XCTFail("precondition failure") }
			check(expectedPaths.contains(move.path) && restored.legalMoves.contains(move))
		}

		let data = try JSONEncoder().encode(CheckersGame(difficulty: .hard))
		var checkpoint = try JSONSerialization.jsonObject(with: data) as! [String: Any]
		checkpoint.removeValue(forKey: "savedDifficulty")
		let oldCheckpoint = try JSONSerialization.data(withJSONObject: checkpoint)
		let restored = try JSONDecoder().decode(CheckersGame.self, from: oldCheckpoint)
		check(restored.difficulty == .normal)
	}

	private static func hangmanDifficulty() throws {
		check(VoiceGameDifficulty.spokenChoice(from: ["hangman", "easy"]) == .easy)
		check(VoiceGameDifficulty.spokenChoice(from: ["medium"]) == .normal)
		check(VoiceGameDifficulty.spokenChoice(from: ["hard", "please"]) == .hard)
		check(VoiceGameDifficulty.spokenChoice(from: ["easy", "hard"]) == nil)

		let limits: [(VoiceGameDifficulty, Int)] = [(.easy, 8), (.normal, 6), (.hard, 4)]
		for (difficulty, limit) in limits {
			var game = HangmanGame(answer: "plant", difficulty: difficulty)
			check(game.remaining == limit && game.introduction.contains("miss \(limit) times"))
			let wrongLetters = ["B", "C", "D", "E", "F", "G", "H", "I"]
			for letter in wrongLetters.prefix(limit - 1) {
				guard case .incorrect = game.guess(.letter(letter)) else { return XCTFail("precondition failure") }
			}
			game = try JSONDecoder().decode(HangmanGame.self, from: JSONEncoder().encode(game))
			check(game.difficulty == difficulty && game.remaining == 1 && game.result == nil)
			guard case .incorrect = game.guess(.letter(wrongLetters[limit - 1])) else { return XCTFail("precondition failure") }
			check(game.remaining == 0 && game.result == "Out of guesses. The word was PLANT.")
		}

		let oldCheckpoint = Data(#"{"answer":"PLANT","guessedLetters":["B"],"guessedWords":[],"misses":1}"#.utf8)
		let restored = try JSONDecoder().decode(HangmanGame.self, from: oldCheckpoint)
		check(restored.difficulty == .normal && restored.remaining == 5)
	}

	private static func hangmanDictionary() {
		let dictionary = repositoryFile("VoiceBoard", "Resources", "hangman-words.txt")
		let words = HangmanGame.playableWords(from: dictionary)
		check(words.count > 1_000 && Set(words).count == words.count)
		check(words.allSatisfy { (5...8).contains($0.count) })
		check(words.contains("APPLE") && words.contains("PUZZLE") && words.contains("UMBRELLA"))
		check(Set(words).isDisjoint(with: ["ADULT", "TOBACCO", "QUANTUM", "SATOSHI"]))
	}
}
