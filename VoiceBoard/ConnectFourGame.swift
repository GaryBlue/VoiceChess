import Foundation

nonisolated struct ConnectFourGame: Codable {
	enum Side: String, Codable {
		case red, yellow
		var opponent: Self { self == .red ? .yellow : .red }
	}
	enum Result: Equatable { case winner(Side), draw }

	// Row zero is the bottom of the board; columns are zero based internally.
	private(set) var board: [Side?] = Array(repeating: nil, count: 42)
	private(set) var turn: Side = .red
	let difficulty: VoiceGameDifficulty

	init(difficulty: VoiceGameDifficulty = .normal) { self.difficulty = difficulty }

	var legalColumns: [Int] { (0..<7).filter { board[35 + $0] == nil } }
	private static let lines: [[Int]] = (0..<42).flatMap { start in
		[(1, 0), (0, 1), (1, 1), (1, -1)].compactMap { dx, dy in
			let x = start % 7, y = start / 7
			guard (0..<7).contains(x + 3 * dx), (0..<6).contains(y + 3 * dy) else { return nil }
			return (0..<4).map { (y + $0 * dy) * 7 + x + $0 * dx }
		}
	}
	var result: Result? {
		for line in Self.lines {
			if let side = board[line[0]], line.allSatisfy({ board[$0] == side }) { return .winner(side) }
		}
		return legalColumns.isEmpty ? .draw : nil
	}
	@discardableResult
	mutating func play(column: Int) -> Bool {
		guard result == nil, legalColumns.contains(column) else { return false }
		let row = (0..<6).first { board[$0 * 7 + column] == nil }!
		board[row * 7 + column] = turn
		turn = turn.opponent
		return true
	}
	func computerMove() -> Int? {
		guard result == nil else { return nil }
		let depth = switch difficulty { case .easy: 1; case .normal: 3; case .hard: 5 }
		var best = -100_000
		var choice: Int?
		for column in orderedColumns {
			var next = self
			next.play(column: column)
			let value = -next.score(depth: depth - 1, alpha: -100_000, beta: -best)
			if value > best { best = value; choice = column }
		}
		return choice
	}
	private var orderedColumns: [Int] { [3, 2, 4, 1, 5, 0, 6].filter { legalColumns.contains($0) } }
	private func score(depth: Int, alpha: Int, beta: Int) -> Int {
		if let result {
			switch result {
			case .winner(let side): return (side == turn ? 1 : -1) * (10_000 + depth)
			case .draw: return 0
			}
		}
		if depth == 0 {
			let weights = [0, 1, 8, 40, 0]
			return Self.lines.reduce(0) { value, line in
				let mine = line.count { board[$0] == turn }
				let theirs = line.count { board[$0] == turn.opponent }
				return value + (theirs == 0 ? weights[mine] : 0) - (mine == 0 ? weights[theirs] : 0)
			}
		}
		var best = alpha
		for column in orderedColumns {
			var next = self
			next.play(column: column)
			let value = -next.score(depth: depth - 1, alpha: -beta, beta: -best)
			if value >= beta { return value }
			best = max(best, value)
		}
		return best
	}
	func boardReadout() -> String {
		(0..<7).map { column in
			let pieces = (0..<6).compactMap { board[$0 * 7 + column]?.rawValue }
			return pieces.isEmpty ? "Column \(column + 1) is empty." : "Column \(column + 1), bottom to top: \(pieces.joined(separator: ", "))."
		}.joined(separator: " ")
	}
	static func spokenColumn(_ text: String) -> Int? {
		var words = text.lowercased().matches(of: #/[a-z]+|-?[0-9]+/#).map { String($0.output) }
		if words.first == "please" { words.removeFirst() }
		if words.last == "please" { words.removeLast() }
		for prefix in [["drop", "in", "column"], ["drop", "in"], ["play", "column"], ["column"], ["drop"], ["play"]] {
			if words.starts(with: prefix) { words.removeFirst(prefix.count); break }
		}
		guard words.count == 1 else { return nil }
		let numbers = ["one": 1, "won": 1, "two": 2, "too": 2, "to": 2, "three": 3, "four": 4, "for": 4, "five": 5, "six": 6, "seven": 7]
		guard let number = numbers[words[0]] ?? Int(words[0]), (1...7).contains(number) else { return nil }
		return number - 1
	}
}
