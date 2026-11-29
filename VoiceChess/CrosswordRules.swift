import Foundation

nonisolated enum CrosswordRules {
	static let values = [1, 3, 3, 2, 1, 4, 2, 4, 1, 8, 5, 1, 3, 1, 1, 3, 10, 1, 1, 1, 1, 4, 4, 8, 4, 10]
	static let quantities = [9, 2, 2, 4, 12, 2, 3, 2, 9, 1, 1, 4, 2, 6, 8, 2, 1, 6, 4, 6, 4, 2, 2, 1, 2, 1]
	static var fullBag: [UInt8] { quantities.enumerated().flatMap { Array(repeating: UInt8(65 + $0.offset), count: $0.element) } + [0, 0] }
	static func value(_ letter: UInt8) -> Int { (65...90).contains(letter) ? values[Int(letter) - 65] : 0 }
	static func text(_ letters: [UInt8]) -> String { String(bytes: letters, encoding: .utf8) ?? "" }
	static func name(_ letter: UInt8) -> String { letter == 0 ? "blank" : text([letter]) }
	static func square(_ index: Int) -> String { "\(text([UInt8(65 + index % 15)])) \(index / 15 + 1)" }

	enum Direction: String, Codable, Sendable { case across, down
		var step: Int { self == .across ? 1 : 15 }
		var perpendicular: Self { self == .across ? .down : .across }
	}
	struct Tile: Codable, Equatable, Sendable {
		let letter: UInt8
		let blank: Bool
		var value: Int { blank ? 0 : CrosswordRules.value(letter) }
	}
	struct Placement: Codable, Equatable, Sendable {
		let word: String
		let start: Int
		let direction: Direction
		/// Offsets in the complete word, not just the newly placed tiles.
		var blanks: Set<Int> = []
	}
	struct AddedTile: Codable, Equatable, Sendable { let square: Int; let tile: Tile }
	struct Move: Sendable {
		let placement: Placement
		let added: [AddedTile]
		let score: Int
		let words: [String]
		let tier: Int
		var description: String { "\(placement.word), \(placement.direction.rawValue) from \(square(placement.start)), \(score) points" }
		var additions: String {
			added.map { "\($0.tile.blank ? "blank as " : "")\(name($0.tile.letter)) at \(square($0.square))" }.joined(separator: ", ")
		}
	}
	struct InvalidMove: Error { let message: String }

	static func next(_ square: Int, _ direction: Direction, backwards: Bool = false) -> Int? {
		let destination = square + (backwards ? -direction.step : direction.step)
		guard (0..<225).contains(destination), direction == .down || destination / 15 == square / 15 else { return nil }
		return destination
	}

	static func premium(_ square: Int) -> (letter: Int, word: Int) {
		let row = square / 15, col = square % 15
		if [0, 7, 14].contains(row), [0, 7, 14].contains(col), square != 112 { return (1, 3) }
		if square == 112 || ((1...4).contains(row) || (10...13).contains(row)) && (row == col || row + col == 14) { return (1, 2) }
		if [1, 13].contains(row), [5, 9].contains(col) { return (3, 1) }
		if [5, 9].contains(row), [1, 5, 9, 13].contains(col) { return (3, 1) }
		let doubles: Set<Int> = [3,11,36,38,45,52,59,92,96,98,102,108,116,122,126,128,132,165,172,179,186,188,213,221]
		return doubles.contains(square) ? (2, 1) : (1, 1)
	}

	static func validate(_ placement: Placement, board: [Tile?], rack: [UInt8], lexicon: CrosswordLexicon) throws -> Move {
		func fail(_ message: String) throws -> Never { throw InvalidMove(message: message) }
		let letters = Array(placement.word.utf8)
		guard board.count == 225, (0..<225).contains(placement.start), (2...15).contains(letters.count),
			letters.allSatisfy({ (65...90).contains($0) }), placement.blanks.allSatisfy({ letters.indices.contains($0) }) else {
			try fail("Say a word of two to fifteen letters and a square from A one to O fifteen.")
		}
		if let before = next(placement.start, placement.direction, backwards: true), board[before] != nil {
			try fail("Include the letters before that square in the full word.")
		}
		var squares = [placement.start]
		for _ in letters.dropFirst() {
			guard let square = next(squares.last!, placement.direction) else { try fail("That word goes beyond the edge of the board.") }
			squares.append(square)
		}
		if let after = next(squares.last!, placement.direction), board[after] != nil { try fail("Include the existing letters after your word.") }
		var remaining = rack
		var added: [AddedTile] = []
		for (offset, square) in squares.enumerated() {
			if let existing = board[square] {
				guard existing.letter == letters[offset], !placement.blanks.contains(offset) else { try fail("Your word conflicts with the tile at \(self.square(square)).") }
			} else {
				let blank = placement.blanks.contains(offset)
				let token: UInt8 = blank ? 0 : letters[offset]
				guard let index = remaining.firstIndex(of: token) else {
					try fail("Your rack does not have \(name(token)). To use a blank, say blank at followed by its square.")
				}
				remaining.remove(at: index)
				added.append(AddedTile(square: square, tile: Tile(letter: letters[offset], blank: blank)))
			}
		}
		guard !added.isEmpty else { try fail("Place at least one new tile.") }
		guard added.count <= 7 else { try fail("Place no more than seven tiles in one turn.") }
		let empty = board.allSatisfy { $0 == nil }
		if empty {
			guard squares.contains(112) else { try fail("The first word must cover H eight, the centre square.") }
		} else {
			let connected = squares.contains { board[$0] != nil } || added.contains { item in
				[Direction.across, .down].contains { direction in
					[false, true].contains { back in next(item.square, direction, backwards: back).map { board[$0] != nil } ?? false }
				}
			}
			guard connected else { try fail("Connect your word to a tile already on the board.") }
		}
		guard let mainTier = lexicon.tier(letters) else { try fail("\(placement.word) is not in our Crossword dictionary.") }
		var total = 0, wordMultiplier = 1, tier = mainTier
		var words = [placement.word]
		for (offset, square) in squares.enumerated() {
			if let existing = board[square] { total += existing.value }
			else {
				let multiplier = premium(square)
				total += (placement.blanks.contains(offset) ? 0 : value(letters[offset])) * multiplier.letter
				wordMultiplier *= multiplier.word
			}
		}
		total *= wordMultiplier
		for item in added {
			let cross = crossLetters(board: board, square: item.square, direction: placement.direction.perpendicular)
			guard !cross.before.isEmpty || !cross.after.isEmpty else { continue }
			let letters = cross.before.map(\.letter) + [item.tile.letter] + cross.after.map(\.letter)
			guard let crossTier = lexicon.tier(letters) else { try fail("That also makes \(text(letters)), which is not in our dictionary.") }
			tier = max(tier, crossTier)
			words.append(text(letters))
			let multiplier = premium(item.square)
			total += ((cross.before + cross.after).reduce(0) { $0 + $1.value } + item.tile.value * multiplier.letter) * multiplier.word
		}
		if added.count == 7 { total += 50 }
		return Move(placement: placement, added: added, score: total, words: words, tier: tier)
	}

	static func crossLetters(board: [Tile?], square: Int, direction: Direction) -> (before: [Tile], after: [Tile]) {
		var before: [Tile] = [], after: [Tile] = []
		var cursor = next(square, direction, backwards: true)
		while let index = cursor, let tile = board[index] { before.append(tile); cursor = next(index, direction, backwards: true) }
		cursor = next(square, direction)
		while let index = cursor, let tile = board[index] { after.append(tile); cursor = next(index, direction) }
		return (before.reversed(), after)
	}
}
