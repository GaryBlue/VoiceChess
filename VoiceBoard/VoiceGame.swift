import Foundation

enum GameChoice: String, CaseIterable, Identifiable, Codable {
	case white = "White"
	case black = "Black"
	case random = "Random"
	case puzzle = "Puzzle"
	case checkers = "Checkers"
	case hangman = "Hangman"
	case connectFour = "Connect Four"
	case crossword = "Crossword"
	var id: String { rawValue }
}

enum VoiceGame: Codable {
	case checkers(CheckersGame)
	case hangman(HangmanGame)
	case connectFour(ConnectFourGame)
	case crossword(CrosswordGame)

	struct Response {
		let message: String
		var history: [String] = []
		var readAloud = false
		var checkersMoves: [CheckersGame.Move] = []
	}

	var choice: GameChoice {
		switch self {
		case .checkers: .checkers
		case .hangman: .hangman
		case .connectFour: .connectFour
		case .crossword: .crossword
		}
	}

	var difficulty: VoiceGameDifficulty {
		switch self {
		case .checkers(let game): game.difficulty
		case .hangman(let game): game.difficulty
		case .connectFour(let game): game.difficulty
		case .crossword(let game): game.difficulty
		}
	}

	var introduction: String {
		switch self {
		case .crossword(let game): game.introduction
		case .connectFour:
			"You are Red and go first. I am Yellow. Connect four horizontally, vertically, or diagonally. Columns run from one on the left to seven on the right. Say column four to drop a disc."
		case .checkers:
			"You are Red and you move first. Say both squares, for example C three to D four. You must jump if you can. Say show me the board for a readout."
		case .hangman(let game):
			game.introduction
		}
	}

	var instructions: String {
		switch self {
		case .crossword: CrosswordSpeech.instructions
		case .connectFour:
			"Say column one through column seven. Say show me the board to hear each column from bottom to top, or show me the moves."
		case .checkers:
			"Say a move such as C three to D four. For multiple jumps, say every landing square in order. You can ask for the board, a rank, or the moves. Try call out the last three moves."
		case .hangman:
			"Say letter A to guess a letter, or guess word apple to guess a word. Say show me the word to hear the pattern, or show me my guesses."
		}
	}

	/// A brief reminder for input that was heard but not understood. Keeping this
	/// separate from `instructions` avoids re-reading the full rules every turn.
	var retryPrompt: String {
		switch self {
		case .crossword: CrosswordSpeech.retryPrompt
		case .connectFour: "Say column one through column seven."
		case .checkers: "Say a move such as C three to D four."
		case .hangman: "Say letter A, or guess word apple."
		}
	}

	var result: String? {
		switch self {
		case .crossword(let game): game.result
		case .checkers(let game):
			switch game.result {
			case .winner(.red): "You win. White has no legal move."
			case .winner(.white): "I win. Red has no legal move."
			case .draw: "The game is drawn."
			case nil: nil
			}
		case .connectFour(let game):
			switch game.result {
			case .winner(.red): "You win. Four red discs in a row."
			case .winner(.yellow): "I win. Four yellow discs in a row."
			case .draw: "The board is full. The game is drawn."
			case nil: nil
			}
		case .hangman(let game):
			game.result
		}
	}

	var contextualStrings: [String] {
		let common = ["help", "repeat", "new game", "yes", "no"]
		switch self {
		case .crossword: return common + CrosswordSpeech.contextualStrings + CrosswordSpeech.phonetics
		case .checkers(let game):
			return common + ["move", "jump", "show me the board", "tell me rank four", "show me the moves", "call out the last"]
				+ game.legalMoves.map(\.spoken)
		case .connectFour:
			return common + ["show me the board", "show me the moves", "call out the last three moves"] + (1...7).map { "column \($0)" }
		case .hangman:
			return common + ["letter", "guess word", "show me the word", "show me my guesses"]
				+ Self.phoneticAlphabet.map { "letter \($0)" }
		}
	}

	var display: String {
		switch self {
		case .crossword(let game): return game.display
		case .checkers(let game):
			let red = game.board.compactMap { $0 }.count { $0.side == .red }
			let white = game.board.compactMap { $0 }.count { $0.side == .white }
			return "\(game.difficulty.rawValue.capitalized) · Red \(red)   White \(white)"
		case .hangman(let game): return game.display
		case .connectFour(let game): return "\(game.difficulty.rawValue.capitalized) · You: Red   Me: Yellow"
		}
	}

	mutating func respond(to readings: [String], history: [String], matcher: SpokenMoveMatcher = .shared) -> Response {
		guard let heard = readings.first else { return Response(message: instructions) }
		switch self {
		case .crossword(var game):
			guard let lexicon = CrosswordLexicon.shared else { return Response(message: "The Crossword dictionary is missing. Please reinstall the app.") }
			let response = game.respond(to: heard, history: history, lexicon: lexicon)
			self = .crossword(game)
			return Response(message: response.message, history: response.history, readAloud: response.readAloud)
		case .checkers(var game):
			if let request = SpokenReadoutCommand.match(readings, matcher: matcher) {
				switch request {
				case .board: return Response(message: game.boardReadout(), readAloud: true)
				case .rank(let rank): return Response(message: game.boardReadout(rank: rank), readAloud: true)
				case .moves(let limit):
					let spokenMoves = history.indices.suffix(limit ?? history.count).map { index in
						let move = history[index].replacingOccurrences(of: "–", with: " to ")
							.replacingOccurrences(of: "×", with: " jumps to ")
						return limit == nil ? move : "Move \(index + 1), \(move)"
					}
					return Self.readHistory(spokenMoves, empty: "No moves yet.")
				default: break
				}
			}
			if let result { return Response(message: result + " Say new game to play again.") }
			let choices = game.legalMoves
			let paths = readings.prefix(8).compactMap { Self.checkersPath($0) }
			let literal = paths.lazy.compactMap { path in choices.first { $0.path == path } }.first
			let move = literal ?? (paths.isEmpty ? Self.phoneticMove(readings, legal: choices, matcher: matcher) : nil)
			guard let move, game.play(move) else {
				if paths.contains(where: { path in choices.contains { $0.path.starts(with: path) } }) {
					return Response(message: "Keep jumping with the same checker. Say the full path, including every landing square.")
				}
				let message = choices.first?.captures.isEmpty == false
					? "A jump is required. Say the starting square and each landing square."
					: "That move is unavailable. Say the starting square and its destination."
				return Response(message: message)
			}
			var announcement = "You played \(move.spoken)."
			var entries = ["You: \(move.notation)"]
			var moves = [move]
			if let reply = game.computerMove(), game.play(reply) {
				announcement += " I play \(reply.spoken)."
				entries.append("White: \(reply.notation)")
				moves.append(reply)
			}
			self = .checkers(game)
			if let result { announcement += " \(result) Say new game to play again." }
			return Response(message: announcement, history: entries, checkersMoves: moves)
		case .connectFour(var game):
			if let request = SpokenReadoutCommand.match(readings, matcher: matcher) {
				switch request {
				case .board: return Response(message: game.boardReadout(), readAloud: true)
				case .moves(let limit): return Self.readHistory(Array(history.suffix(limit ?? history.count)), empty: "No moves yet.")
				default: return Response(message: "Say show me the board to hear the columns from bottom to top.")
				}
			}
			if let result { return Response(message: result + " Say new game to play again.") }
			guard let column = readings.prefix(8).lazy.compactMap({ ConnectFourGame.spokenColumn($0) }).first else {
				return Response(message: retryPrompt)
			}
			guard game.play(column: column) else { return Response(message: "Column \(column + 1) is full. Choose another column.") }
			var message = "You played column \(column + 1)."
			var entries = ["You: column \(column + 1)"]
			if let reply = game.computerMove(), game.play(column: reply) {
				message += " I play column \(reply + 1)."
				entries.append("Yellow: column \(reply + 1)")
			}
			self = .connectFour(game)
			if let result { message += " \(result) Say new game to play again." }
			return Response(message: message, history: entries)
		case .hangman(var game):
			let phrase = Self.words(heard).joined(separator: " ")
			if ["status", "word", "show me the word", "tell me the word", "read the word", "what is the word"].contains(phrase) {
				return Response(message: result ?? game.status)
			}
			if ["guesses", "show me my guesses", "tell me my guesses", "read my guesses"].contains(phrase) {
				return Self.readHistory(history, empty: "No guesses yet.")
			}
			if let result { return Response(message: result + " Say new game to play again.") }
			guard let guess = readings.prefix(8).lazy.compactMap({ Self.hangmanGuess($0) }).first else {
				return Response(message: retryPrompt)
			}
			let feedback = game.guess(guess)
			self = .hangman(game)
			let message: String
			switch feedback {
			case .repeated:
				return Response(message: "You already guessed \(guess.text). \(game.status)")
			case .correct: message = "Yes, \(guess.text) is in my word..."
			case .incorrect: message = "No \(guess.text) in my word..."
			}
			let summary = result.map { $0 + " Say new game to play again." } ?? game.status
			return Response(message: "\(message) \(summary)", history: [guess.text])
		}
	}

	func accepts(_ text: String, matcher: SpokenMoveMatcher = .shared) -> Bool {
		switch self {
		case .crossword: return CrosswordSpeech.parse(text) != nil
		case .checkers(let game):
			if case .moves = SpokenReadoutCommand.match([text], matcher: matcher) { return true }
			guard let path = Self.checkersPath(text) else { return false }
			return game.legalMoves.contains { $0.path == path }
		case .connectFour:
			return ConnectFourGame.spokenColumn(text) != nil
		case .hangman:
			return Self.hangmanGuess(text) != nil
		}
	}

	private static func readHistory(_ history: [String], empty: String) -> Response {
		guard !history.isEmpty else { return Response(message: empty) }
		return Response(message: history.joined(separator: ". ") + ".", readAloud: true)
	}

	private static func words(_ text: String) -> [String] {
		text.lowercased().matches(of: #/[a-z]+|[0-9]+/#).map { String($0.output) }
	}

	private static func checkersPath(_ text: String) -> [Int]? {
		var words = words(text)[...]
		while let first = words.first, ["please", "move", "from", "jump"].contains(first) { words = words.dropFirst() }
		if words.last == "please" { words = words.dropLast() }
		var path = [Int]()
		let files = Array("abcdefgh")
		while !words.isEmpty {
			guard words.count >= 2, let file = MoveParser.fileWords[words.removeFirst()]?.first,
				  let column = files.firstIndex(of: file) else { return nil }
			let rankWord = words.removeFirst()
			guard let rank = Int(MoveParser.numberWords[rankWord] ?? rankWord), (1...8).contains(rank) else { return nil }
			path.append((rank - 1) * 8 + column)
			if let connector = words.first, ["jump", "jumps", "takes", "take", "then"].contains(connector) {
				words = words.dropFirst()
				if words.isEmpty { return nil }
			}
			if let connector = words.first, ["to", "too", "two"].contains(connector) {
				words = words.dropFirst()
				if words.isEmpty { return nil }
			}
		}
		return path.count >= 2 ? path : nil
	}

	private static func phoneticMove(
		_ readings: [String], legal: [CheckersGame.Move], matcher: SpokenMoveMatcher
	) -> CheckersGame.Move? {
		readings.prefix(8).lazy.compactMap { text in
			matcher.closestPhrase(to: text, candidates: legal, maximumCost: SpokenMatchPolicy.automaticCost) { move in
				let squares = move.path.map(CheckersGame.spokenSquare)
				return [move.spoken, squares.joined(separator: " to "), squares.joined(separator: " ")]
			}
		}.first
	}

	private static let phoneticAlphabet = [
		"alpha", "bravo", "charlie", "delta", "echo", "foxtrot", "golf", "hotel", "india", "juliet",
		"kilo", "lima", "mike", "november", "oscar", "papa", "quebec", "romeo", "sierra", "tango",
		"uniform", "victor", "whiskey", "xray", "yankee", "zulu"
	]

	private static let letterHomophones = [
		"alfa": "A", "ay": "A", "bee": "B", "be": "B", "see": "C", "sea": "C", "dee": "D", "ee": "E", "eff": "F",
		"gee": "G", "aitch": "H", "eye": "I", "jay": "J", "kay": "K", "el": "L", "em": "M", "en": "N",
		"oh": "O", "pee": "P", "cue": "Q", "queue": "Q", "are": "R", "ess": "S", "tee": "T", "tea": "T",
		"you": "U", "vee": "V", "double u": "W", "whisky": "W", "ex": "X", "why": "Y", "zee": "Z", "zed": "Z"
	]

	private static func hangmanGuess(_ text: String) -> HangmanGame.Guess? {
		var words = words(text)[...]
		if words.first == "please" { words = words.dropFirst() }
		if words.last == "please" { words = words.dropLast() }
		guard let first = words.first else { return nil }
		if first == "guess" {
			words = words.dropFirst()
			if words.first == "the" { words = words.dropFirst() }
		} else if first == "the" {
			guard words.starts(with: ["the", "word", "is"]) else { return nil }
			words = words.dropFirst()
		} else if first != "letter" {
			return nil
		}
		let letter = words.first == "letter"
		let completeWord = words.first == "word"
		if letter || completeWord { words = words.dropFirst() }
		if words.first == "is" { words = words.dropFirst() }
		if words.first == "the" { words = words.dropFirst() }
		let argument = words.joined(separator: " ")
		if !completeWord {
			if argument.count == 1, argument.first?.isASCII == true, argument.first?.isLetter == true {
				return .letter(argument.uppercased())
			}
			if let alias = letterHomophones[argument] { return .letter(alias) }
			let spelling = argument == "x ray" ? "xray" : argument
			if let index = phoneticAlphabet.firstIndex(of: spelling) {
				return .letter(String(Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")[index]))
			}
		}
		guard !letter, words.count == 1, argument.count > 1, argument.allSatisfy(\.isLetter) else { return nil }
		return .word(argument.uppercased())
	}
}
