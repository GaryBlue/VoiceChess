// With ChessKit built in /tmp, run from the repository root:
// swiftc -module-cache-path /tmp/connect-four-module-cache -I /tmp -L /tmp -lChessKit VoiceChess/{ConnectFourGame,CrosswordGame,CrosswordRules,CrosswordLexicon,CrosswordOpponent,CrosswordSpeech,VoiceGameDifficulty,VoiceGame,CheckersGame,HangmanGame,MoveParser,SpokenMoveMatcher,SpokenReadoutCommand}.swift Tests/ConnectFourChecks.swift -o /tmp/check-connect-four
import Foundation

@main
struct ConnectFourChecks {
	static func main() throws {
		for moves in [[0, 6, 1, 6, 2, 5, 3], [0, 1, 0, 1, 0, 1, 0],
			[0, 1, 1, 2, 4, 2, 2, 3, 4, 3, 5, 3, 3],
			[6, 5, 5, 4, 2, 4, 4, 3, 2, 3, 1, 3, 3]] {
			var game = ConnectFourGame()
			for column in moves { precondition(game.play(column: column)) }
			precondition(game.result == .winner(.red))
			precondition(!game.play(column: 0) && game.computerMove() == nil)
		}
		var drawn = ConnectFourGame()
		for column in [1, 3, 2, 4, 2, 3, 3, 2, 4, 1, 4, 4, 4, 6, 3, 4, 0, 2, 2, 3, 6, 2, 3, 6, 5, 0, 1, 0, 6, 0, 1, 5, 0, 6, 0, 6, 1, 1, 5, 5, 5, 5] { precondition(drawn.play(column: column)) }
		precondition(drawn.result == .draw && drawn.computerMove() == nil)
		var game = ConnectFourGame()
		for _ in 0..<6 { precondition(game.play(column: 0)) }
		precondition(!game.play(column: 0) && !game.play(column: -1) && !game.play(column: 7))
		precondition(game.board[0] == .red && game.board[7] == .yellow)
		let restored = try JSONDecoder().decode(ConnectFourGame.self, from: JSONEncoder().encode(game))
		precondition(restored.board == game.board && restored.turn == game.turn)
		for difficulty in VoiceGameDifficulty.allCases {
			var winning = ConnectFourGame(difficulty: difficulty)
			for column in [6, 0, 6, 1, 5, 2, 5] { precondition(winning.play(column: column)) }
			precondition(winning.computerMove() == 3)
		}
		for difficulty in [VoiceGameDifficulty.normal, .hard] {
			var blocking = ConnectFourGame(difficulty: difficulty)
			for column in [0, 6, 1, 6, 2] { precondition(blocking.play(column: column)) }
			precondition(blocking.computerMove() == 3)
		}
		for phrase in ["four", "column four", "drop in column 4", "please play four", "column for please"] {
			precondition(ConnectFourGame.spokenColumn(phrase) == 3)
		}
		for phrase in ["column eight", "column 0", "column -1", "four five", "restart", "show me column four"] {
			precondition(ConnectFourGame.spokenColumn(phrase) == nil)
		}
		var voice = VoiceGame.connectFour(ConnectFourGame())
		let response = voice.respond(to: ["column four"], history: [])
		precondition(response.history.count == 2)
		let saved = try JSONDecoder().decode(VoiceGame.self, from: JSONEncoder().encode(voice))
		precondition(saved.choice == .connectFour && saved.difficulty == .normal)
		precondition(voice.respond(to: ["show me the board"], history: response.history).message.contains("Column 4"))
		precondition(voice.respond(to: ["show me the moves"], history: response.history).message.contains("You: column 4"))
		print("Connect Four checks passed.")
	}
}
