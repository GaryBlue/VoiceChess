import XCTest
@testable import VoiceBoard

import Foundation


@MainActor
final class CrosswordVoiceGameTests: XCTestCase {
	func testChecks() throws {
		let crossword = CrosswordGame(difficulty: .hard)
		let voice = VoiceGame.crossword(crossword)
		check(voice.choice == .crossword && voice.difficulty == .hard)
		check(voice.result == nil && voice.introduction.contains("Wordnik"))
		check(voice.contextualStrings.contains("repeat your move"))
		for command in ["play cat across H8", "read row fifteen", "what is on O fifteen", "read my rack", "ready", "yes", "no", "exchange all"] {
			check(voice.accepts(command), command)
		}
		let saved = try JSONEncoder().encode(voice)
		let restored = try JSONDecoder().decode(VoiceGame.self, from: saved)
		guard case .crossword(let game) = restored else { return XCTFail("precondition failure") }
		check(game.playerRack == crossword.playerRack && game.bag == crossword.bag && game.dictionaryVersion == CrosswordLexicon.version)
		// Older games still decode with the expanded VoiceGame enum.
		for old in [VoiceGame.checkers(CheckersGame()), .hangman(HangmanGame(answer: "APPLE")), .connectFour(ConnectFourGame())] {
			let restored = try JSONDecoder().decode(VoiceGame.self, from: JSONEncoder().encode(old))
			check(restored.choice == old.choice)
		}
		print("Crossword voice-game integration checks passed.")
	}
}
