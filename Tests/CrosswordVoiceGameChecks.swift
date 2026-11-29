import Foundation

@main
struct CrosswordVoiceGameChecks {
	static func main() throws {
		let crossword = CrosswordGame(difficulty: .hard)
		let voice = VoiceGame.crossword(crossword)
		precondition(voice.choice == .crossword && voice.difficulty == .hard)
		precondition(voice.result == nil && voice.introduction.contains("Wordnik"))
		precondition(voice.contextualStrings.contains("repeat your move"))
		for command in ["play cat across H8", "read row fifteen", "what is on O fifteen", "read my rack", "ready", "yes", "no", "exchange all"] {
			precondition(voice.accepts(command), command)
		}
		let saved = try JSONEncoder().encode(voice)
		let restored = try JSONDecoder().decode(VoiceGame.self, from: saved)
		guard case .crossword(let game) = restored else { preconditionFailure() }
		precondition(game.playerRack == crossword.playerRack && game.bag == crossword.bag && game.dictionaryVersion == CrosswordLexicon.version)
		// Older games still decode with the expanded VoiceGame enum.
		for old in [VoiceGame.checkers(CheckersGame()), .hangman(HangmanGame(answer: "APPLE")), .connectFour(ConnectFourGame())] {
			let restored = try JSONDecoder().decode(VoiceGame.self, from: JSONEncoder().encode(old))
			precondition(restored.choice == old.choice)
		}
		print("Crossword voice-game integration checks passed.")
	}
}
