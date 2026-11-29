import Foundation

nonisolated struct CrosswordGame: Codable, Sendable {
	typealias Rules = CrosswordRules
	enum Phase: String, Codable, Sendable { case playing, readyForComputer, updatingBoard }
	enum Pending: Codable, Sendable { case placement(Rules.Placement), exchange([UInt8]), pass }
	struct Response: Sendable {
		let message: String
		var history: [String] = []
		var readAloud = false
	}
	let difficulty: VoiceGameDifficulty
	let dictionaryVersion: String
	private(set) var board: [Rules.Tile?]
	private(set) var playerRack: [UInt8]
	private(set) var computerRack: [UInt8]
	private(set) var bag: [UInt8]
	private(set) var scores: [Int] = [0, 0]
	private(set) var scorelessTurns = 0
	private(set) var phase: Phase = .playing
	private(set) var pending: Pending?
	private(set) var finished = false
	private(set) var lastComputerMove: String?

	init(difficulty: VoiceGameDifficulty = .normal, bag: [UInt8] = Rules.fullBag.shuffled()) {
		self.difficulty = difficulty
		dictionaryVersion = CrosswordLexicon.version
		board = Array(repeating: nil, count: 225)
		playerRack = []
		computerRack = []
		self.bag = bag
		playerRack = draw(7)
		computerRack = draw(7)
	}
	// Explicit position construction for rule/search fixtures; app games use the dealing initializer.
	init(difficulty: VoiceGameDifficulty, board: [Rules.Tile?], playerRack: [UInt8], computerRack: [UInt8], bag: [UInt8], scores: [Int] = [0, 0], scorelessTurns: Int = 0) {
		self.difficulty = difficulty
		dictionaryVersion = CrosswordLexicon.version
		self.board = board; self.playerRack = playerRack; self.computerRack = computerRack
		self.bag = bag; self.scores = scores; self.scorelessTurns = scorelessTurns
	}
	var display: String { "\(difficulty.rawValue.capitalized) · You \(scores[0])   Computer \(scores[1])\nRack: \(playerRack.map(Rules.name).joined(separator: " ")) · Bag: \(bag.count)" }
	var rackReadout: String { "Your rack: \(playerRack.isEmpty ? "empty" : playerRack.map(Self.spokenTile).joined(separator: ", "))." }
	var introduction: String {
		"Crossword. You go first. Keep spare tiles face up and collect only the letters called out. Use your own board or a grid with columns A to O, left to right, and rows one to fifteen, top to bottom. The centre is H eight. Our Wordnik dictionary differs from official Scrabble dictionaries. \(rackReadout) Say play followed by your word, across or down, and its starting square. Say help for more commands."
	}
	var result: String? {
		guard finished else { return nil }
		let winner = scores[0] == scores[1] ? "It is a draw." : scores[0] > scores[1] ? "You win." : "I win."
		return "\(winner) Final score: you \(scores[0]), me \(scores[1])."
	}
	var resumePrompt: String {
		if let result { return result }
		if let pending { return pendingPrompt(pending) }
		switch phase {
		case .playing: return rackReadout + " Your turn."
		case .readyForComputer: return rackReadout + " Say ready when you have collected your tiles."
		case .updatingBoard: return (lastComputerMove ?? "") + " Say ready when your board is updated."
		}
	}
	private static func spokenTile(_ tile: UInt8) -> String {
		tile == 0 ? "blank" : "\(Rules.name(tile)), \(CrosswordSpeech.phonetics[Int(tile - 65)])"
	}
	func boardReadout(row: Int? = nil) -> String {
		let rows = row.map { [$0] } ?? Array(1...15)
		return rows.filter { (1...15).contains($0) }.map { row in
			let tiles = ((row - 1) * 15..<row * 15).compactMap { index -> String? in
				guard let tile = board[index] else { return nil }
				return "\(Rules.square(index)): \(tile.blank ? "blank as " : "")\(Rules.name(tile.letter))"
			}
			return tiles.isEmpty ? "Row \(row) is empty." : "Row \(row). \(tiles.joined(separator: ", "))."
		}.joined(separator: " ")
	}

	mutating func respond(to text: String, history: [String], lexicon: CrosswordLexicon) -> Response {
		guard dictionaryVersion == CrosswordLexicon.version else { return Response(message: "This saved game needs dictionary \(dictionaryVersion). Start a new game to use the installed dictionary.") }
		guard let command = CrosswordSpeech.parse(text) else { return Response(message: CrosswordSpeech.instructions) }
		switch command {
		case .lastMove: return Response(message: lastComputerMove ?? "I have not played yet.", readAloud: true)
		case .rack: return Response(message: rackReadout, readAloud: true)
		case .board: return Response(message: boardReadout(), readAloud: true)
		case .row(let row): return Response(message: boardReadout(row: row), readAloud: true)
		case .square(let square):
			if let tile = board[square] { return Response(message: "\(Rules.square(square)) has \(tile.blank ? "a blank as " : "")\(Rules.name(tile.letter)), worth \(tile.value) points.") }
			let premium = Rules.premium(square)
			let bonus = premium.word > 1 ? "\(premium.word) times word score" : premium.letter > 1 ? "\(premium.letter) times letter score" : "ordinary square"
			return Response(message: "\(Rules.square(square)) is empty, \(bonus).")
		case .score: return Response(message: result ?? "You have \(scores[0]) points. I have \(scores[1]).")
		case .bag: return Response(message: "\(bag.count) tiles left in the bag. I have \(computerRack.count) tiles on my rack.")
		case .moves(let limit): return Response(message: history.isEmpty ? "No moves yet." : history.suffix(limit ?? history.count).joined(separator: ". "), readAloud: true)
		case .check(let word): return Response(message: "\(word) is \(lexicon.contains(word) ? "accepted" : "not accepted") in our Crossword dictionary.")
		default: break
		}
		if let result { return Response(message: result + " Say new game to play again.") }
		if case .no = command {
			guard pending != nil else { return Response(message: "There is no move to cancel. \(resumePrompt)") }
			pending = nil
			return Response(message: "Cancelled. No tiles were drawn. Your turn.")
		}
		if let pending {
			if case .yes = command { return confirm(pending, lexicon: lexicon) }
			return Response(message: pendingPrompt(pending))
		}
		if phase != .playing {
			guard case .ready = command else { return Response(message: resumePrompt) }
			if phase == .updatingBoard { phase = .playing; return Response(message: "Your turn. \(rackReadout)") }
			return computerTurn(lexicon: lexicon)
		}
		switch command {
		case .place(let placement):
			do {
				let move = try Rules.validate(placement, board: board, rack: playerRack, lexicon: lexicon)
				pending = .placement(placement)
				return Response(message: "\(move.description). Add \(move.additions). Say yes to play it, or no to cancel.")
			} catch let error as Rules.InvalidMove { return Response(message: error.message) }
			catch { return Response(message: "That placement is unavailable.") }
		case .exchange(let tiles): return proposeExchange(tiles)
		case .exchangeAll: return proposeExchange(playerRack)
		case .pass:
			pending = .pass
			return Response(message: pendingPrompt(.pass))
		default: return Response(message: "Your turn. \(CrosswordSpeech.instructions)")
		}
	}
	private func pendingPrompt(_ pending: Pending) -> String {
		switch pending {
		case .placement(let p): return "Play \(p.word), \(p.direction.rawValue) from \(Rules.square(p.start))\(p.blanks.isEmpty ? "" : ", using blanks at " + p.blanks.sorted().map { Rules.square(p.start + $0 * p.direction.step) }.joined(separator: ", "))? Say yes or no."
		case .exchange(let tiles): return "Exchange \(tiles.map(Rules.name).joined(separator: ", "))? Say yes or no."
		case .pass: return "Pass your turn? Say yes or no."
		}
	}
	private mutating func proposeExchange(_ tiles: [UInt8]) -> Response {
		guard bag.count >= 7 else { return Response(message: "You can exchange only when at least seven tiles remain in the bag.") }
		var available = playerRack
		for tile in tiles {
			guard let index = available.firstIndex(of: tile) else { return Response(message: "Your rack does not contain those tiles. \(rackReadout)") }
			available.remove(at: index)
		}
		guard !tiles.isEmpty else { return Response(message: "Name the letters to exchange.") }
		pending = .exchange(tiles)
		return Response(message: pendingPrompt(.exchange(tiles)))
	}
	private mutating func confirm(_ action: Pending, lexicon: CrosswordLexicon) -> Response {
		pending = nil
		var message: String, entry: String
		var drawn: [UInt8] = []
		switch action {
		case .placement(let placement):
			guard let move = try? Rules.validate(placement, board: board, rack: playerRack, lexicon: lexicon) else { return Response(message: "That move is no longer available. Please say your placement again.") }
			apply(move, player: 0)
			drawn = draw(7 - playerRack.count)
			playerRack += drawn
			message = "You played \(move.description)."
			entry = "You: \(move.description). Added \(move.additions)"
		case .exchange(let tiles):
			for tile in tiles { if let index = playerRack.firstIndex(of: tile) { playerRack.remove(at: index) } }
			drawn = draw(tiles.count) // Returned tiles cannot be drawn in this exchange.
			playerRack += drawn
			bag += tiles
			bag.shuffle()
			scorelessTurns += 1
			message = "Return \(tiles.map(Rules.name).joined(separator: ", ")) to your spare tiles."
			entry = "You exchanged \(tiles.count) tiles"
		case .pass:
			scorelessTurns += 1
			message = "You passed."
			entry = "You passed"
		}
		finishIfNeeded()
		if let result { return Response(message: message + " " + result, history: [entry]) }
		phase = .readyForComputer
		if !drawn.isEmpty { message += " Draw \(drawn.map(Self.spokenTile).joined(separator: ", "))." }
		message += " Say ready when you have updated your tiles."
		return Response(message: message, history: [entry])
	}
	private mutating func computerTurn(lexicon: CrosswordLexicon) -> Response {
		let position = CrosswordOpponent.Position(board: board, rack: computerRack, bagCount: bag.count, opponentTileCount: playerRack.count)
		let action = CrosswordOpponent.choose(position, difficulty: difficulty, lexicon: lexicon)
		var message: String, entry: String
		switch action {
		case .play(let move):
			apply(move, player: 1)
			computerRack += draw(7 - computerRack.count)
			message = "I play \(move.description). Place \(move.additions)."
			entry = "Computer: \(move.description). Added \(move.additions)"
		case .exchange(let tiles):
			for tile in tiles { if let index = computerRack.firstIndex(of: tile) { computerRack.remove(at: index) } }
			computerRack += draw(tiles.count)
			bag += tiles
			bag.shuffle()
			scorelessTurns += 1
			message = "I exchange \(tiles.count) tiles. You do not need to move any physical tiles."
			entry = "Computer exchanged \(tiles.count) tiles"
		case .pass:
			scorelessTurns += 1
			message = "I pass."
			entry = "Computer passed"
		}
		lastComputerMove = message
		finishIfNeeded()
		if let result { message += " " + result }
		else { phase = .updatingBoard; message += " Say ready when your board is updated." }
		return Response(message: message, history: [entry])
	}
	private mutating func apply(_ move: Rules.Move, player: Int) {
		for item in move.added { board[item.square] = item.tile }
		if player == 0 { playerRack = CrosswordOpponent.remainingRack(playerRack, after: move) }
		else { computerRack = CrosswordOpponent.remainingRack(computerRack, after: move) }
		scores[player] += move.score
		scorelessTurns = move.score == 0 ? scorelessTurns + 1 : 0
	}
	private mutating func draw(_ count: Int) -> [UInt8] {
		var tiles: [UInt8] = []
		for _ in 0..<max(0, count) { if let tile = bag.popLast() { tiles.append(tile) } }
		return tiles
	}
	private mutating func finishIfNeeded() {
		guard !finished, scorelessTurns >= 6 || bag.isEmpty && (playerRack.isEmpty || computerRack.isEmpty) else { return }
		finished = true
		let playerValue = playerRack.reduce(0) { $0 + Rules.value($1) }
		let computerValue = computerRack.reduce(0) { $0 + Rules.value($1) }
		scores[0] -= playerValue
		scores[1] -= computerValue
		if playerRack.isEmpty { scores[0] += computerValue }
		if computerRack.isEmpty { scores[1] += playerValue }
	}
}
