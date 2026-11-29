nonisolated struct CheckersGame: Codable {
	enum Side: String, Codable {
		case red, white

		var opponent: Self { self == .red ? .white : .red }
		var forward: Int { self == .red ? 1 : -1 }
		var kingRank: Int { self == .red ? 7 : 0 }
	}

	struct Checker: Codable {
		let side: Side
		var isKing = false
	}

	struct Move: Equatable {
		let path: [Int]
		let captures: [Int]

		var notation: String { path.map(CheckersGame.squareName).joined(separator: captures.isEmpty ? "–" : "×") }
		var spoken: String { path.map(CheckersGame.spokenSquare).joined(separator: captures.isEmpty ? " to " : " jumps to ") }
	}

	enum Result: Equatable {
		case winner(Side)
		case draw
	}

	private(set) var board: [Checker?]
	private(set) var turn: Side
	// Checkpoints without a difficulty used the three-ply search.
	private let savedDifficulty: VoiceGameDifficulty?
	private var reversibleTurns = 0
	private var positionCounts: [String: Int] = [:]

	init(difficulty: VoiceGameDifficulty = .normal) {
		let board: [Checker?] = (0..<64).map { square in
			let rank = square / 8
			guard (square % 8 + rank).isMultiple(of: 2) else { return nil }
			if rank < 3 { return Checker(side: .red) }
			if rank > 4 { return Checker(side: .white) }
			return nil
		}
		self.init(board: board, turn: .red, difficulty: difficulty)
	}

	init(board: [Checker?], turn: Side, difficulty: VoiceGameDifficulty = .normal) {
		self.board = board
		self.turn = turn
		self.savedDifficulty = difficulty
		positionCounts[positionKey] = 1
	}

	var difficulty: VoiceGameDifficulty { savedDifficulty ?? .normal }

	var legalMoves: [Move] {
		let pieces = board.indices.filter { board[$0]?.side == turn }
		let captures = pieces.flatMap { start in
			capturePaths(on: board, checker: board[start]!, path: [start], captured: [])
		}
		if !captures.isEmpty { return captures }
		return pieces.flatMap { start in
			destinations(from: start, checker: board[start]!, distance: 1).compactMap { end in
				board[end] == nil ? Move(path: [start, end], captures: []) : nil
			}
		}
	}

	var result: Result? {
		if legalMoves.isEmpty { return .winner(turn.opponent) }
		return isDrawn ? .draw : nil
	}

	@discardableResult
	mutating func play(_ move: Move) -> Bool {
		guard result == nil, legalMoves.contains(move) else { return false }
		apply(move)
		return true
	}

	func computerMove() -> Move? {
		guard !isDrawn else { return nil }
		let depth = switch difficulty {
		case .easy: 1
		case .normal: 3
		case .hard: 5
		}
		var bestMove: Move?
		var bestScore = -Self.searchBound
		// Shuffle once so equally strong moves can vary from game to game.
		for move in legalMoves.shuffled() {
			var next = self
			next.apply(move)
			let score = -next.score(depth: depth - 1, alpha: -Self.searchBound, beta: -bestScore)
			if score > bestScore {
				bestMove = move
				bestScore = score
			}
		}
		return bestMove
	}

	func boardReadout(rank: Int? = nil) -> String {
		let ranks = rank.map { [$0] } ?? Array((1...8).reversed())
		return ranks.map { rank in
			let squares = ((rank - 1) * 8)..<(rank * 8)
			let pieces = squares.compactMap { square -> String? in
				guard let checker = board[square] else { return nil }
				let kind = checker.isKing ? "king" : "checker"
				return "\(checker.side.rawValue) \(kind) on \(Self.spokenSquare(square))"
			}
			return pieces.isEmpty ? "Rank \(rank) is empty." : "Rank \(rank). \(pieces.joined(separator: ", "))."
		}.joined(separator: " ")
	}

	static func squareName(_ square: Int) -> String {
		"\(files[square % 8])\(square / 8 + 1)"
	}

	static func spokenSquare(_ square: Int) -> String {
		"\(files[square % 8]) \(square / 8 + 1)"
	}

	private static let files = Array("ABCDEFGH")
	private static let searchBound = 20_000

	private var isDrawn: Bool {
		reversibleTurns >= 80 || positionCounts[positionKey, default: 0] >= 3
	}

	private var positionKey: String {
		let pieces = board.map { checker -> Character in
			guard let checker else { return "." }
			switch (checker.side, checker.isKing) {
			case (.red, false): return "r"
			case (.red, true): return "R"
			case (.white, false): return "w"
			case (.white, true): return "W"
			}
		}
		return turn.rawValue + String(pieces)
	}

	private mutating func apply(_ move: Move) {
		let start = move.path[0]
		let end = move.path[move.path.count - 1]
		var checker = board[start]!
		if checker.isKing && move.captures.isEmpty {
			reversibleTurns += 1
		} else {
			reversibleTurns = 0
			positionCounts.removeAll()
		}
		checker.isKing = checker.isKing || end / 8 == turn.kingRank
		board[start] = nil
		for square in move.captures { board[square] = nil }
		board[end] = checker
		turn = turn.opponent
		positionCounts[positionKey, default: 0] += 1
	}

	private func score(depth: Int, alpha: Int, beta: Int) -> Int {
		let moves = legalMoves
		if moves.isEmpty { return -10_000 - depth }
		if isDrawn { return 0 }
		if depth == 0 {
			return board.enumerated().reduce(0) { value, entry in
				let (square, checker) = entry
				guard let checker else { return value }
				let advance = checker.side == .red ? square / 8 : 7 - square / 8
				let material = checker.isKing ? 180 : 100 + advance * 4
				return value + (checker.side == turn ? material : -material)
			}
		}
		var best = alpha
		for move in moves {
			var next = self
			next.apply(move)
			let score = -next.score(depth: depth - 1, alpha: -beta, beta: -best)
			if score >= beta { return score }
			best = max(best, score)
		}
		return best
	}

	private func destinations(from start: Int, checker: Checker, distance: Int) -> [Int] {
		let directions = checker.isKing ? [-1, 1] : [checker.side.forward]
		return directions.flatMap { vertical in
			[-1, 1].compactMap { horizontal in
				let file = start % 8 + horizontal * distance
				let rank = start / 8 + vertical * distance
				guard (0..<8).contains(file), (0..<8).contains(rank) else { return nil }
				return rank * 8 + file
			}
		}
	}

	private func capturePaths(on position: [Checker?], checker: Checker, path: [Int], captured: [Int]) -> [Move] {
		let start = path[path.count - 1]
		if !captured.isEmpty, !checker.isKing, start / 8 == checker.side.kingRank {
			return [Move(path: path, captures: captured)]
		}
		let continuations = destinations(from: start, checker: checker, distance: 2).flatMap { end -> [Move] in
			let jumped = (start + end) / 2
			guard position[end] == nil, position[jumped]?.side == checker.side.opponent else { return [] }
			var next = position
			next[start] = nil
			next[jumped] = nil
			next[end] = checker
			return capturePaths(on: next, checker: checker, path: path + [end], captured: captured + [jumped])
		}
		if continuations.isEmpty, !captured.isEmpty { return [Move(path: path, captures: captured)] }
		return continuations
	}
}
