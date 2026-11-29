import XCTest
@testable import VoiceBoard

// From the repository root:
// swiftc -O -module-cache-path /tmp/crossword-module-cache VoiceBoard/{CrosswordLexicon,CrosswordRules,CrosswordSpeech,CrosswordGame,CrosswordOpponent,VoiceGameDifficulty}.swift Tests/CrosswordChecks.swift -o /tmp/check-crossword && /tmp/check-crossword
import Foundation


@MainActor
final class CrosswordTests: XCTestCase {
	typealias R = CrosswordRules
	static let words = ["CAT", "CATS", "AT", "TA", "AA", "IT", "IN", "AN", "TIN", "RETINAS", "AAAAAAA", "AAAAAAAA", "ZA"]
	static let lexicon = CrosswordLexicon(text: words.enumerated().map { "\($0.element)\t\($0.offset < 9 ? 0 : 2)" }.joined(separator: "\n"))
	static func letters(_ text: String) -> [UInt8] { Array(text.utf8) }
	static func emptyBoard() -> [R.Tile?] { Array(repeating: nil, count: 225) }
	static func reject(_ p: R.Placement, board: [R.Tile?], rack: [UInt8]) {
		check((try? R.validate(p, board: board, rack: rack, lexicon: lexicon)) == nil, "Illegal placement accepted")
	}
	func testChecks() throws {
		try Self.scoring(); try Self.generation(); try Self.conversation(); Self.endgames(); try Self.bundledDictionary()
		print("Crossword checks passed.")
	}
	static func scoring() throws {
		check(R.fullBag.count == 100 && R.fullBag.filter { $0 == 0 }.count == 2)
		check(R.fullBag.reduce(0) { $0 + R.value($1) } == 187)
		let premiums = (0..<225).map(R.premium)
		check(premiums.filter { $0.word == 3 }.count == 8)
		check(premiums.filter { $0.word == 2 }.count == 17)
		check(premiums.filter { $0.letter == 3 }.count == 12)
		check(premiums.filter { $0.letter == 2 }.count == 24)
		var board = emptyBoard()
		let opening = R.Placement(word: "CAT", start: 112, direction: .across)
		let first = try R.validate(opening, board: board, rack: letters("CAT"), lexicon: lexicon)
		check(first.score == 10 && first.added.count == 3)
		reject(.init(word: "CAT", start: 0, direction: .across), board: board, rack: letters("CAT"))
		reject(.init(word: "CAT", start: 224, direction: .across), board: board, rack: letters("CAT"))
		reject(opening, board: board, rack: letters("CA"))
		reject(.init(word: "DOG", start: 112, direction: .across), board: board, rack: letters("DOG"))
		for item in first.added { board[item.square] = item.tile }
		let extended = try R.validate(.init(word: "CATS", start: 112, direction: .across), board: board, rack: letters("S"), lexicon: lexicon)
		check(extended.score == 6 && extended.added.count == 1)
		reject(opening, board: board, rack: letters("CAT"))
		reject(.init(word: "AT", start: 113, direction: .across), board: board, rack: letters("AT"))
		reject(.init(word: "CAT", start: 0, direction: .across), board: board, rack: letters("CAT"))
		let cross = try R.validate(.init(word: "AT", start: 113, direction: .down), board: board, rack: letters("T"), lexicon: lexicon)
		check(cross.score == 3)
		board = emptyBoard(); board[97] = .init(letter: 65, blank: false); board[98] = .init(letter: 73, blank: false)
		let parallel = try R.validate(.init(word: "AT", start: 112, direction: .across), board: board, rack: letters("AT"), lexicon: lexicon)
		check(parallel.score == 10 && Set(parallel.words) == ["AT", "AA", "IT"])
		let blank = try R.validate(.init(word: "AT", start: 112, direction: .across, blanks: [0]), board: board, rack: [0, 84], lexicon: lexicon)
		check(blank.score == 6 && blank.added[0].tile.value == 0)
		board[98] = .init(letter: 90, blank: false)
		reject(.init(word: "AT", start: 112, direction: .across), board: board, rack: letters("AT"))
		let bingo = try R.validate(.init(word: "RETINAS", start: 112, direction: .across), board: emptyBoard(), rack: letters("RETINAS"), lexicon: lexicon)
		check(bingo.score == 66)
		board = emptyBoard(); board[15] = .init(letter: 65, blank: false); board[1] = .init(letter: 65, blank: false)
		let triples = try R.validate(.init(word: "AAAAAAAA", start: 0, direction: .across), board: board, rack: letters("AAAAAAA"), lexicon: lexicon)
		check(triples.score == 137)
		board = emptyBoard(); board[112] = .init(letter: 65, blank: true)
		let existingBlank = try R.validate(.init(word: "AT", start: 112, direction: .across), board: board, rack: letters("T"), lexicon: lexicon)
		check(existingBlank.score == 1)
	}
	static func generation() throws {
		func key(_ p: R.Placement) -> String { "\(p.word):\(p.start):\(p.direction):\(p.blanks.sorted())" }
		for occupied in [false, true] {
			var board = emptyBoard()
			if occupied { board[112] = .init(letter: 65, blank: false) }
			let rack = letters("CATSIN") + [0]
			let generated = CrosswordOpponent.moves(board: board, rack: rack, lexicon: lexicon)
			var exhaustive: Set<String> = []
			for word in words {
				for start in 0..<225 {
					for direction in [R.Direction.across, .down] {
						for blank in -1..<word.count {
							let p = R.Placement(word: word, start: start, direction: direction, blanks: blank < 0 ? [] : [blank])
							if (try? R.validate(p, board: board, rack: rack, lexicon: lexicon)) != nil { exhaustive.insert(key(p)) }
						}
					}
				}
			}
			check(Set(generated.map { key($0.placement) }) == exhaustive)
		}
		let position = CrosswordOpponent.Position(board: emptyBoard(), rack: letters("CATZAAA"), bagCount: 86, opponentTileCount: 7)
		for _ in 0..<8 {
			guard case .play(let move) = CrosswordOpponent.choose(position, difficulty: .easy, lexicon: lexicon) else { return XCTFail("precondition failure") }
			check(move.tier == 0)
		}
		for difficulty in [VoiceGameDifficulty.normal, .hard] {
			guard case .play(let move) = CrosswordOpponent.choose(position, difficulty: difficulty, lexicon: lexicon) else { return XCTFail("precondition failure") }
			check((try? R.validate(move.placement, board: position.board, rack: position.rack, lexicon: lexicon)) != nil)
		}
		check(CrosswordOpponent.unseenTiles(position).count == 93)
	}
	static func conversation() throws {
		for text in ["play cat across from H eight", "spell charlie alpha tango across H8", "play C A T across at hotel eight"] {
			guard case .place(let p) = CrosswordSpeech.parse(text) else { preconditionFailure(text) }
			check(p.word == "CAT" && p.start == 112 && p.direction == .across)
		}
		guard case .place(let blank) = CrosswordSpeech.parse("play CAT down from H8 using a blank at H9") else { return XCTFail("precondition failure") }
		check(blank.blanks == [1])
		for invalid in ["play cat across P1", "play cat across H sixteen", "play cat across H minus one", "play cat across H -1", "play cat across H8 blank at H9"] {
			check(CrosswordSpeech.parse(invalid) == nil, invalid)
		}
		var game = CrosswordGame(difficulty: .normal, board: emptyBoard(), playerRack: letters("CATXXXX"), computerRack: letters("TINAAAA"), bag: letters("EEEEEEEEEE"))
		let rack = game.playerRack
		check(game.respond(to: "play cat across H8", history: [], lexicon: lexicon).history.isEmpty)
		check(game.board.allSatisfy { $0 == nil } && game.bag.count == 10)
		game = try JSONDecoder().decode(CrosswordGame.self, from: JSONEncoder().encode(game))
		check(game.pending != nil && game.resumePrompt.contains("CAT"))
		_ = game.respond(to: "no", history: [], lexicon: lexicon)
		check(game.playerRack == rack && game.bag.count == 10)
		_ = game.respond(to: "play cat across H8", history: [], lexicon: lexicon)
		let confirm = game.respond(to: "yes", history: [], lexicon: lexicon)
		check(confirm.history.count == 1 && game.scores[0] == 10 && game.bag.count == 7 && game.phase == .readyForComputer)
		let bag = game.bag
		_ = game.respond(to: "yes", history: confirm.history, lexicon: lexicon)
		check(game.bag == bag && game.scores[0] == 10)
		game = try JSONDecoder().decode(CrosswordGame.self, from: JSONEncoder().encode(game))
		check(game.phase == .readyForComputer)
		let reply = game.respond(to: "ready", history: confirm.history, lexicon: lexicon)
		check(reply.history.count == 1 && game.phase == .updatingBoard)
		let scores = game.scores
		_ = game.respond(to: "ready", history: [], lexicon: lexicon)
		check(game.phase == .playing && game.scores == scores)
		var exchange = CrosswordGame(difficulty: .easy, board: emptyBoard(), playerRack: letters("AAAAAAA"), computerRack: letters("BBBBBBB"), bag: letters("EEEEEEE"))
		_ = exchange.respond(to: "exchange A A", history: [], lexicon: lexicon)
		check(exchange.bag.count == 7)
		_ = exchange.respond(to: "yes", history: [], lexicon: lexicon)
		check(exchange.playerRack.filter { $0 == 69 }.count == 2 && exchange.bag.count == 7)
		check(exchange.bag.filter { $0 == 65 }.count == 2)
		check(exchange.respond(to: "read row eight", history: [], lexicon: lexicon).message.contains("empty"))
		let total = game.board.compactMap { $0 }.count + game.playerRack.count + game.computerRack.count + game.bag.count
		check(total == 24)
	}
	static func endgames() {
		var game = CrosswordGame(difficulty: .normal, board: emptyBoard(), playerRack: letters("CAT"), computerRack: letters("Q"), bag: [])
		_ = game.respond(to: "play cat across H8", history: [], lexicon: lexicon)
		_ = game.respond(to: "yes", history: [], lexicon: lexicon)
		check(game.finished && game.scores == [20, -10])
		let scores = game.scores
		_ = game.respond(to: "ready", history: [], lexicon: lexicon)
		check(game.scores == scores)
		var scoreless = CrosswordGame(difficulty: .normal, board: emptyBoard(), playerRack: letters("Q"), computerRack: letters("Z"), bag: [], scores: [20, 30], scorelessTurns: 5)
		_ = scoreless.respond(to: "pass", history: [], lexicon: lexicon)
		_ = scoreless.respond(to: "yes", history: [], lexicon: lexicon)
		check(scoreless.finished && scoreless.scores == [10, 20])
	}
	static func bundledDictionary() throws {
		let text = try String(contentsOf: repositoryFile("VoiceBoard", "Resources", "crossword-lexicon-v1.tsv"), encoding: .utf8)
		let start = Date(), dictionary = CrosswordLexicon(text: text)
		check(dictionary.wordCount == 194_152)
		for word in ["CAT", "COLOUR", "COLOR", "QUIZ", "AT", "QI"] { check(dictionary.contains(word), word) }
		check(!dictionary.contains("ZZZZZZ") && dictionary.tier(letters("CAT")) == 0)
		print("Loaded \(dictionary.wordCount) words in \(Date().timeIntervalSince(start)) seconds.")
		let position = CrosswordOpponent.Position(board: emptyBoard(), rack: letters("RETINAS"), bagCount: 86, opponentTileCount: 7)
		for difficulty in VoiceGameDifficulty.allCases {
			let start = Date()
			guard case .play(let move) = CrosswordOpponent.choose(position, difficulty: difficulty, lexicon: dictionary) else { return XCTFail("precondition failure") }
			check((try? R.validate(move.placement, board: position.board, rack: position.rack, lexicon: dictionary)) != nil)
			print("\(difficulty): \(move.description), \(Date().timeIntervalSince(start)) seconds")
		}
	}
}
