import Foundation

nonisolated enum CrosswordSpeech {
	typealias Rules = CrosswordRules
	enum Command: Sendable {
		case place(Rules.Placement), exchange([UInt8]), exchangeAll, pass, yes, no, ready
		case rack, board, lastMove, row(Int), square(Int), score, bag, moves(Int?), check(String)
	}
	static let instructions = "Say play CAT across from H eight, or spell C alpha tango across from H eight. Include existing letters in the full word. To use a blank, add blank at followed by its square. Say yes to confirm, or no to cancel. Say ready after updating your tiles. Ask for my rack, the board, row eight, a square, the score, or tiles left. You can exchange letters or pass."
	static let retryPrompt = "Say play CAT across from H eight, or say help for all commands."
	static let contextualStrings = ["play", "spell", "across", "down", "from", "blank at", "yes", "no", "ready", "read my rack", "show me the board", "read row eight", "what is on H eight", "score", "tiles left", "exchange", "exchange all", "pass", "check word", "show me the moves", "repeat your move"]
	static let phonetics = ["alpha", "bravo", "charlie", "delta", "echo", "foxtrot", "golf", "hotel", "india", "juliet", "kilo", "lima", "mike", "november", "oscar", "papa", "quebec", "romeo", "sierra", "tango", "uniform", "victor", "whiskey", "xray", "yankee", "zulu"]
	static func tokens(_ text: String) -> [String] {
		var words = text.lowercased().matches(of: #/[a-z]+|-?[0-9]+/#).map { String($0.output) }
		if words.first == "please" { words.removeFirst() }
		if words.last == "please" { words.removeLast() }
		return words
	}
	static func letter(_ word: String) -> UInt8? {
		if word == "blank" { return 0 }
		if word.utf8.count == 1, let byte = word.uppercased().utf8.first, (65...90).contains(byte) { return byte }
		if let index = phonetics.firstIndex(of: word) { return UInt8(65 + index) }
		let aliases: [String: UInt8] = ["ay":65,"bee":66,"be":66,"see":67,"sea":67,"dee":68,"ee":69,"eff":70,"gee":71,"aitch":72,"eye":73,"jay":74,"kay":75,"el":76,"em":77,"en":78,"oh":79,"pee":80,"cue":81,"queue":81,"are":82,"ess":83,"tee":84,"tea":84,"you":85,"vee":86,"ex":88,"why":89,"zee":90,"zed":90,"alfa":65,"whisky":87]
		return aliases[word]
	}
	static func number(_ word: String) -> Int? {
		let names = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve", "thirteen", "fourteen", "fifteen"]
		return Int(word) ?? names.firstIndex(of: word) ?? ["won":1,"too":2,"to":2,"for":4,"ate":8][word]
	}
	static func coordinate(_ words: [String]) -> Int? {
		guard words.count == 2, let file = letter(words[0]), (65...79).contains(file),
			  let row = number(words[1]), (1...15).contains(row) else { return nil }
		return (row - 1) * 15 + Int(file - 65)
	}
	static func spelling(_ words: [String]) -> String? {
		if words.count == 1, words[0].utf8.allSatisfy({ (97...122).contains($0) }), (2...15).contains(words[0].count) {
			return words[0].uppercased()
		}
		let letters = words.compactMap(letter)
		guard letters.count == words.count, (2...15).contains(letters.count), !letters.contains(0) else { return nil }
		return Rules.text(letters)
	}
	static func parse(_ text: String) -> Command? {
		let words = tokens(text), phrase = words.joined(separator: " ")
		if ["yes", "yeah", "yep", "confirm", "play it"].contains(phrase) { return .yes }
		if ["no", "nope", "cancel", "cancel move"].contains(phrase) { return .no }
		if ["ready", "done", "i am ready", "i m ready", "continue"].contains(phrase) { return .ready }
		if ["pass", "pass turn", "skip turn"].contains(phrase) { return .pass }
		if ["repeat your move", "what was your move", "repeat computer move"].contains(phrase) { return .lastMove }
		if ["rack", "my rack", "read my rack", "show me my rack", "tell me my letters", "letters"].contains(phrase) { return .rack }
		if ["board", "read the board", "show me the board", "call out the board", "tell me the board"].contains(phrase) { return .board }
		if ["score", "scores", "what is the score", "tell me the score"].contains(phrase) { return .score }
		if ["bag", "tiles left", "how many tiles are left", "how many tiles left"].contains(phrase) { return .bag }
		if ["moves", "show me the moves", "read the moves"].contains(phrase) { return .moves(nil) }
		if words.starts(with: ["call", "out", "the", "last"]), words.last == "moves", words.count == 6,
			let limit = number(words[4]), limit > 0 { return .moves(limit) }
		for prefix in [["row"], ["read", "row"], ["tell", "me", "row"], ["show", "me", "row"], ["rank"], ["tell", "me", "rank"]] {
			if words.starts(with: prefix), words.count == prefix.count + 1, let row = number(words.last!), (1...15).contains(row) { return .row(row) }
		}
		for prefix in [["square"], ["what", "is", "on"], ["what", "s", "on"], ["read", "square"]] {
			if words.starts(with: prefix), let square = coordinate(Array(words.dropFirst(prefix.count))) { return .square(square) }
		}
		if words.starts(with: ["check", "word"]), let word = spelling(Array(words.dropFirst(2))) { return .check(word) }
		if words.first == "exchange" || words.first == "swap" {
			let args = words.dropFirst().filter { $0 != "and" }
			if args == ["all"] { return .exchangeAll }
			let letters = args.compactMap(letter)
			if !letters.isEmpty, letters.count == args.count { return .exchange(letters) }
			return nil
		}
		guard words.first == "play" || words.first == "spell",
			  let directionIndex = words.firstIndex(where: { $0 == "across" || $0 == "down" }),
			  let word = spelling(Array(words[1..<directionIndex])),
			  let direction = Rules.Direction(rawValue: words[directionIndex]) else { return nil }
		var suffix = Array(words.dropFirst(directionIndex + 1))
		if suffix.first == "from" || suffix.first == "at" { suffix.removeFirst() }
		guard suffix.count >= 2, let start = coordinate(Array(suffix.prefix(2))) else { return nil }
		suffix.removeFirst(2)
		var blanks: Set<Int> = []
		while !suffix.isEmpty {
			while ["using", "a", "and", "with"].contains(suffix.first ?? "") { suffix.removeFirst() }
			guard suffix.count >= 4, suffix.starts(with: ["blank", "at"]), let square = coordinate(Array(suffix[2..<4])) else { return nil }
			let distance = square - start
			guard distance >= 0, distance % direction.step == 0 else { return nil }
			let offset = distance / direction.step
			guard offset < word.count, direction == .down || square / 15 == start / 15 else { return nil }
			blanks.insert(offset)
			suffix.removeFirst(4)
		}
		return .place(Rules.Placement(word: word, start: start, direction: direction, blanks: blanks))
	}
}
