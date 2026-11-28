import ChessKit

enum SpokenReadoutCommand: Equatable {
	case board
	case rank(Int)
	case pieces(Piece.Color, Piece.Kind)
	case moves
	case invalidRank
	case invalidPieces

	private static let questionPrefixes = [
		"where is", "where are", "where s", "where re", "what is", "what are", "what s", "what re", "where", "what"
	].map { $0.split(separator: " ") }

	private static let prefixes = [
		"tell me about", "describe to me", "read out", "read me", "read off", "call out", "tell me", "show me",
		"give me", "callout", "describe", "read", "list", "locate"
	].map { $0.split(separator: " ") } + questionPrefixes

	private static let rankNames = [
		"zero", "one", "two", "three", "four", "five", "six", "seven", "eight",
		"nine", "ten", "eleven", "twelve"
	]

	static func match(
		_ transcripts: [String],
		matcher: SpokenMoveMatcher = .shared,
		allowIncomplete: Bool = false
	) -> Self? {
		let readings = transcripts.prefix(8).map {
			trimmed($0.lowercased().matches(of: #/-?[0-9]+|[a-z]+/#).map(\.output), of: "please")
		}
		// Prefer a literal command from any transcription before making phonetic guesses.
		if let exact = readings.lazy.compactMap({ command(in: $0) }).first { return exact }
		if let phonetic = readings.lazy.compactMap({ command(in: $0, matcher: matcher) }).first { return phonetic }
		guard allowIncomplete, let words = readings.first, let prefix = prefixes.first(where: { words.starts(with: $0) })
		else { return nil }
		let arguments = words.dropFirst(prefix.count)
		let question = questionPrefixes.first { arguments.starts(with: $0) }
		if arguments.dropFirst(question?.count ?? 0).drop(while: { $0 == "the" }).first == "rank" { return .invalidRank }
		if question?.first == "where" || prefix.first == "where" { return .invalidPieces }
		return nil
	}

	private static func command(in words: ArraySlice<Substring>, matcher: SpokenMoveMatcher? = nil) -> Self? {
		if words.elementsEqual(["board", "position"]) { return .board }
		for length in prefixLengths(in: words, candidates: prefixes, matcher: matcher) {
			let arguments = words.dropFirst(length)
			if let result = target(withoutTrailingVerb(arguments), matcher: matcher) { return result }
			for questionLength in prefixLengths(in: arguments, candidates: questionPrefixes, matcher: matcher) {
				if let result = target(withoutTrailingVerb(arguments.dropFirst(questionLength)), matcher: matcher) {
					return result
				}
			}
		}
		return nil
	}

	private static func prefixLengths(
		in words: ArraySlice<Substring>, candidates: [[Substring]], matcher: SpokenMoveMatcher?
	) -> [Int] {
		guard words.count >= 2 else { return [] }
		let exact = candidates.filter { $0.count < words.count && words.starts(with: $0) }.map(\.count)
		guard let matcher else { return exact }
		let phonetic = stride(from: min(3, words.count - 1), through: 1, by: -1).filter { length in
			guard !exact.contains(length) else { return false }
			let phrase = words.prefix(length).joined(separator: " ")
			return matcher.closestPhrase(to: phrase, candidates: candidates, maximumCost: 0.22) {
				[$0.joined(separator: " ")]
			} != nil
		}
		return exact + phonetic
	}

	private static func withoutTrailingVerb(_ words: ArraySlice<Substring>) -> ArraySlice<Substring> {
		guard let last = words.last, last == "is" || last == "are" else { return words }
		return words.dropLast()
	}

	private static func trimmed(_ words: [Substring], of word: Substring) -> ArraySlice<Substring> {
		let start = words.first == word ? 1 : 0
		let rest = words.dropFirst(start)
		return rest.last == word ? rest.dropLast() : rest
	}

	private static func target(_ arguments: ArraySlice<Substring>, matcher: SpokenMoveMatcher? = nil) -> Self? {
		let words = arguments.first == "the" ? arguments.dropFirst() : arguments
		guard let first = words.first else { return nil }
		let names: [(command: Self, spellings: [String])] = [
			(.board, ["board", "board position"]), (.moves, ["moves", "move history"])
		]
		let phrase = words.joined(separator: " ")
		if let name = names.first(where: { $0.spellings.contains(phrase) }) { return name.command }

		let isRank = first == "rank"
			|| matcher?.closestPhrase(to: String(first), candidates: ["rank"], maximumCost: 0.30) { [$0] } != nil
		if isRank {
			var number = words.dropFirst()
			if number.first == "number" { number = number.dropFirst() }
			guard number.count == 1, let word = number.first,
				  let rank = rankNumber(word, matcher: matcher), (1...8).contains(rank) else { return nil }
			return .rank(rank)
		}

		if let name = matcher?.closestPhrase(to: phrase, candidates: names, maximumCost: 0.30, spellings: { $0.spellings }) {
			return name.command
		}
		guard words.count == 2, let last = words.last,
			  let colour = matchWord(first, against: Piece.Color.allCases, matcher: matcher, spellings: { [$0.description.lowercased()] }),
			  let kind = matchWord(last, against: Piece.Kind.allCases, matcher: matcher, spellings: pieceNames) else { return nil }
		return .pieces(colour, kind)
	}

	private static func rankNumber(_ word: Substring, matcher: SpokenMoveMatcher?) -> Int? {
		if let number = Int(word) { return number }
		if let rank = rankNames.firstIndex(of: String(word)) { return rank }
		guard let matcher else { return nil }
		let homophones: [Substring: Int] = ["won": 1, "to": 2, "too": 2, "for": 4, "ate": 8]
		if let rank = homophones[word] { return rank }
		return matcher.closestPhrase(to: String(word), candidates: Array(rankNames.indices), maximumCost: 0.30) {
			[rankNames[$0]]
		}
	}

	private static func matchWord<Value>(
		_ word: Substring, against candidates: [Value], matcher: SpokenMoveMatcher?, spellings: (Value) -> [String]
	) -> Value? {
		candidates.first { spellings($0).contains(String(word)) }
			?? matcher?.closestWord(to: String(word), candidates: candidates, spellings: spellings)
	}

	private static func pieceNames(_ kind: Piece.Kind) -> [String] {
		let name = kind.description.lowercased()
		return kind == .pawn ? [name, "pawns", "paws"] : [name, name + "s"]
	}
}
