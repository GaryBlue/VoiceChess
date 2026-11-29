import Foundation

nonisolated enum CrosswordOpponent {
	typealias Rules = CrosswordRules
	/// Deliberately excludes the opponent's actual rack and the bag's draw order.
	struct Position: Sendable {
		let board: [Rules.Tile?]
		let rack: [UInt8]
		let bagCount: Int
		let opponentTileCount: Int
	}
	enum Action: Sendable {
		case play(Rules.Move)
		case exchange([UInt8])
		case pass
	}

	static func moves(board: [Rules.Tile?], rack: [UInt8], lexicon: CrosswordLexicon,
					  deadline: Date? = nil) -> [Rules.Move] {
		guard board.count == 225 else { return [] }
		let empty = board.allSatisfy { $0 == nil }
		let anchors = Set((0..<225).filter { square in
			guard board[square] == nil else { return false }
			if empty { return square == 112 }
			return [Rules.Direction.across, .down].contains { direction in
				[true, false].contains { Rules.next(square, direction, backwards: $0).map { board[$0] != nil } ?? false }
			}
		})
		var counts = [Int](repeating: 0, count: 27)
		for tile in rack { counts[tile == 0 ? 26 : Int(tile - 65)] += 1 }
		var found: [Rules.Move] = []
		for direction in [Rules.Direction.across, .down] {
			var crossMasks = [UInt32](repeating: (1 << 26) - 1, count: 225)
			for square in 0..<225 where board[square] == nil {
				let cross = Rules.crossLetters(board: board, square: square, direction: direction.perpendicular)
				if cross.before.isEmpty && cross.after.isEmpty { continue }
				crossMasks[square] = 0
				for letter: UInt8 in 65...90 {
					if lexicon.tier(cross.before.map(\.letter) + [letter] + cross.after.map(\.letter)) != nil {
						crossMasks[square] |= 1 << (letter - 65)
					}
				}
			}
			for start in 0..<225 {
				if Task.isCancelled || deadline.map({ Date() >= $0 }) == true { return found }
				if let before = Rules.next(start, direction, backwards: true), board[before] != nil { continue }
				// A word must reach an anchor before it runs out of rack tiles.
				var cursor: Int? = start, spaces = 0, reachable = false
				while let square = cursor {
					if board[square] == nil { spaces += 1 }
					if spaces > rack.count { break }
					if anchors.contains(square) { reachable = true; break }
					cursor = Rules.next(square, direction)
				}
				if !reachable { continue }
				var letters: [UInt8] = [], blanks: Set<Int> = []
				func search(_ square: Int?, node: Int, used: Int, connected: Bool) {
					if Task.isCancelled { return }
					if lexicon.nodes[node].tier != nil, used > 0, connected,
						square == nil || board[square!] == nil {
						let placement = Rules.Placement(word: Rules.text(letters), start: start, direction: direction, blanks: blanks)
						if let move = try? Rules.validate(placement, board: board, rack: rack, lexicon: lexicon) { found.append(move) }
					}
					guard let square else { return }
					if let tile = board[square] {
						guard let child = lexicon.nodes[node].children[tile.letter] else { return }
						letters.append(tile.letter)
						search(Rules.next(square, direction), node: child, used: used, connected: connected)
						letters.removeLast()
					} else if used < rack.count {
						for (letter, child) in lexicon.nodes[node].children {
							let index = Int(letter - 65)
							guard crossMasks[square] & (1 << index) != 0 else { continue }
							for blank in [false, true] {
								let token = blank ? 26 : index
								guard counts[token] > 0 else { continue }
								counts[token] -= 1
								if blank { blanks.insert(letters.count) }
								letters.append(letter)
								search(Rules.next(square, direction), node: child, used: used + 1, connected: connected || anchors.contains(square))
								letters.removeLast()
								if blank { blanks.remove(letters.count) }
								counts[token] += 1
							}
						}
					}
				}
				search(start, node: 0, used: 0, connected: false)
			}
		}
		return found
	}

	static func remainingRack(_ rack: [UInt8], after move: Rules.Move) -> [UInt8] {
		var remaining = rack
		for item in move.added {
			if let index = remaining.firstIndex(of: item.tile.blank ? 0 : item.tile.letter) { remaining.remove(at: index) }
		}
		return remaining
	}
	static func rackValue(_ rack: [UInt8]) -> Double {
		let vowels: Set<UInt8> = [65, 69, 73, 79, 85]
		let vowelCount = rack.count { vowels.contains($0) }
		var value = -Double(abs(vowelCount * 2 - rack.filter { $0 != 0 }.count)) * 1.5
		for tile in rack {
			value += tile == 0 ? 12 : tile == 83 ? 5 : [69, 82, 84, 78].contains(tile) ? 1 : -Double(Rules.value(tile)) * 0.5
		}
		for tile in Set(rack) where tile != 0 { value -= Double(max(0, rack.count { $0 == tile } - 1)) * 2 }
		if rack.contains(81) && !rack.contains(85) { value -= 7 }
		return value
	}
	static func unseenTiles(_ position: Position) -> [UInt8] {
		var unseen = Rules.fullBag
		let visible = position.board.compactMap { $0 }.map { $0.blank ? 0 : $0.letter } + position.rack
		for token in visible { if let index = unseen.firstIndex(of: token) { unseen.remove(at: index) } }
		return unseen
	}
	static func choose(_ position: Position, difficulty: VoiceGameDifficulty, lexicon: CrosswordLexicon) -> Action {
		let legal = moves(board: position.board, rack: position.rack, lexicon: lexicon)
		if Task.isCancelled { return .pass }
		let familiar = legal.filter { $0.tier <= (difficulty == .easy ? 0 : 1) }
		let straightforward = familiar.filter { $0.added.count <= 4 && $0.placement.word.count <= 5 }
		// Avoid artificial passes when the only legal continuation is unfamiliar.
		let candidates = difficulty == .easy && !straightforward.isEmpty ? straightforward
			: difficulty == .hard || familiar.isEmpty ? legal : familiar
		func equity(_ move: Rules.Move) -> Double {
			let remaining = remainingRack(position.rack, after: move)
			if position.bagCount == 0 && remaining.isEmpty {
				return Double(move.score + 2 * unseenTiles(position).reduce(0) { $0 + Rules.value($1) })
			}
			return Double(move.score) + (difficulty == .easy ? 0 : rackValue(remaining))
		}
		let ranked = candidates.map { (move: $0, value: equity($0)) }.sorted {
			if $0.value != $1.value { return $0.value > $1.value }
			return $0.move.description < $1.move.description
		}.map(\.move)
		guard let best = ranked.first else { return fallback(position) }
		if position.bagCount >= 7, difficulty != .easy, equity(best) < rackValue(position.rack) - 2 {
			return fallback(position)
		}
		if difficulty == .easy {
			return .play(ranked.prefix(12).filter { $0.score >= best.score - 8 }.randomElement() ?? best)
		}
		if difficulty == .normal { return .play(best) }
		// Common sampled racks make candidate comparisons fair. No private state enters this search.
		let unseen = unseenTiles(position)
		let samples = (0..<(position.bagCount == 0 ? 1 : 2)).map { _ in Array(unseen.shuffled().prefix(position.opponentTileCount)) }
		var chosen = best, bestValue = -Double.infinity
		for move in ranked.prefix(4) {
			if Task.isCancelled { break }
			var board = position.board
			for item in move.added { board[item.square] = item.tile }
			let goingOut = position.bagCount == 0 && move.added.count == position.rack.count
			var replyValue = 0.0
			if !goingOut {
				for rack in samples {
					let replies = moves(board: board, rack: rack, lexicon: lexicon, deadline: Date().addingTimeInterval(0.2))
					replyValue += replies.map { reply in
						if position.bagCount == 0, reply.added.count == rack.count {
							return Double(reply.score + 2 * remainingRack(position.rack, after: move).reduce(0) { $0 + Rules.value($1) })
						}
						return Double(reply.score) + rackValue(remainingRack(rack, after: reply))
					}.max() ?? 0
				}
			}
			let value = equity(move) - 0.65 * replyValue / Double(samples.count)
			if value > bestValue { chosen = move; bestValue = value }
		}
		return .play(chosen)
	}
	private static func fallback(_ position: Position) -> Action {
		guard position.bagCount >= 7, !position.rack.isEmpty else { return .pass }
		let unwanted = position.rack.filter { $0 != 0 && $0 != 83 }
		return unwanted.isEmpty ? .pass : .exchange(unwanted)
	}
}
