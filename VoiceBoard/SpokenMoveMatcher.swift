import Foundation

/// Thresholds shared by move matching, readout commands, and coordinator decisions.
enum SpokenMatchPolicy {
	static let maximumCost = 2.0
	static let destinationFileCost = 0.5
	static let destinationRankCost = 0.4
	static let automaticCost = 0.18
	static let alternativeCost = 0.04
	static let comparisonLead = 0.055
	static let decisionLead = 0.08
	static let wordCost = 0.6
	static let connectorCost = 0.55
	static let commandPrefixCost = 0.22
	static let commandTargetCost = 0.30
	// Short, high-impact commands get one extra consonant/vowel of slack, but
	// only through their explicit one-word forms.
	static let shortCommandCost = 0.5
}

enum PronunciationSetting: String, CaseIterable, Identifiable, Sendable {
	case automatic, american, british

	var id: String { rawValue }

	var title: String {
		switch self {
		case .automatic: "Automatic"
		case .american: "American English"
		case .british: "British English"
		}
	}

	var explanation: String {
		switch self {
		case .automatic: "Chooses the pronunciation dictionary from the system speech locale."
		case .american: "Always uses the bundled CMUdict pronunciations, even on a UK locale."
		case .british: "Uses the bundled Britfone pronunciations, with CMUdict as a fallback."
		}
	}
}

/// The phrase grammar describes what a player can say about one legal move.
/// Equivalent moves retain separate identities even when their phrases coincide.
struct SpokenMoveCandidate {
	let uci: String
	let piece: String
	let captures: Bool
	var origin: String { String(uci.prefix(2)) }
	var destination: String { String(uci.dropFirst(2).prefix(2)) }
	var castlingPhrase: String? {
		guard piece.lowercased() == "king", origin.first == "e", origin.last == destination.last,
			  let file = destination.first, file == "c" || file == "g" else { return nil }
		return file == "g" ? "castle king side" : "castle queen side"
	}

	func phrases(includeOrigin: Bool, includePromotion: Bool) -> [String] {
		let square = destination
		var phrases = ["\(piece) to \(square)", "\(piece) \(square)"]
		if piece == "pawn" { phrases.append(square) }
		if captures { phrases.append("\(piece) takes \(square)") }
		if includeOrigin {
			for source in [origin, String(origin.prefix(1)), "rank " + origin.suffix(1)] {
				phrases.append("\(piece) from \(source) to \(square)")
				if captures { phrases.append("\(piece) from \(source) takes \(square)") }
			}
		}
		if let castlingPhrase { phrases.append(castlingPhrase) }
		if uci.count == 5 {
			let promotions: [Character: String] = ["q": "queen", "r": "rook", "b": "bishop", "n": "knight"]
			guard let promoted = promotions[uci.last!] else { return [] }
			if includePromotion { return phrases.map { "\($0) promote to \(promoted)" } }
			if promoted != "queen" { return [] }
		}
		return phrases
	}
}

/// Weighted edit distance on phonemes. Word boundaries disappear after lookup,
/// so merged and split words use the same alignment as ordinary substitutions.
struct SpokenMoveMatcher: Sendable {
	static let shared = SpokenMoveMatcher.configured()

	// Scores are edits per expected phoneme. Transcript rank is a small tie-breaker.
	private static let maximumCost = SpokenMatchPolicy.maximumCost
	private static let destinationFileCost = SpokenMatchPolicy.destinationFileCost
	private static let destinationRankCost = SpokenMatchPolicy.destinationRankCost
	static let automaticCost = SpokenMatchPolicy.automaticCost
	static let minimumLead = SpokenMatchPolicy.comparisonLead
	static let alternativeCost = SpokenMatchPolicy.alternativeCost

	private let pronunciations: [Substring: Substring]
	private let britishPronunciations: [String: String]
	private let cardinals: [Int: String]
	private let digitNames = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine"]
	private static let fillers: Set<String> = [
		"ah", "erm", "er", "like", "now", "ok", "okay", "please", "so", "thank", "thanks", "the", "uh", "um", "well"
	]

	static func configured(
		localeIdentifier: String = Locale.current.identifier,
		pronunciation: PronunciationSetting = .automatic
	) -> SpokenMoveMatcher {
		let useBritish: Bool
		switch pronunciation {
		case .automatic: useBritish = usesBritishPronunciations(for: localeIdentifier)
		case .american: useBritish = false
		case .british: useBritish = true
		}
		return SpokenMoveMatcher(
			dictionaryURL: Bundle.main.url(forResource: "cmudict", withExtension: "txt"),
			localeIdentifier: useBritish ? "en_GB" : "en_US",
			britishDictionaryURL: useBritish ? Bundle.main.url(forResource: "britfone", withExtension: "csv") : nil
		)
	}

	static func usesBritishPronunciations(for localeIdentifier: String) -> Bool {
		localeIdentifier.replacingOccurrences(of: "_", with: "-")
			.lowercased().split(separator: "-").starts(with: ["en", "gb"])
	}

	init(dictionaryURL: URL?, localeIdentifier: String = "en_US", britishDictionaryURL: URL? = nil) {
		let contents = dictionaryURL.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
		var entries = [Substring: Substring]()
		entries.reserveCapacity(130_000)
		for line in contents.split(separator: "\n") {
			guard let space = line.firstIndex(of: " ") else { continue }
			let word = line[..<space]
			if word.last != ")" { entries[word] = line[line.index(after: space)...] }
		}
		pronunciations = entries
		let useBritish = Self.usesBritishPronunciations(for: localeIdentifier)
		britishPronunciations = useBritish ? Self.loadBritishPronunciations(from: britishDictionaryURL) : [:]
		// NumberFormatter is not Sendable, so spellings are generated once here
		// and the matcher stores only an immutable lookup table.
		let formatter = NumberFormatter()
		formatter.numberStyle = .spellOut
		formatter.locale = Locale(identifier: useBritish ? "en_GB" : "en_US")
		var spellings: [Int: String] = [:]
		for value in 0...999 {
			spellings[value] = formatter.string(from: NSNumber(value: value))
		}
		cardinals = spellings
	}

	private static let britishVowels = [
		"iː": "IY", "i": "IY", "ɪ": "IH", "eɪ": "EY", "ɛ": "EH", "æ": "AE",
		"ɐ": "AH", "ə": "AH", "ɑː": "AA", "ɒ": "OH", "ɔː": "AO",
		"aʊ": "AW", "aɪ": "AY", "ʊ": "UH", "uː": "UW", "əʊ": "OW",
		"ɔɪ": "OY", "ɜː": "ER", "ɪə": "IA", "ɛə": "EA", "ʊə": "UA"
	]
	private static let britishConsonants = [
		"p": "P", "b": "B", "t": "T", "d": "D", "k": "K", "g": "G",
		"f": "F", "v": "V", "θ": "TH", "ð": "DH", "s": "S", "z": "Z",
		"ʃ": "SH", "ʒ": "ZH", "tʃ": "CH", "dʒ": "JH", "m": "M", "n": "N",
		"ŋ": "NG", "l": "L", "w": "W", "j": "Y", "h": "HH", "ɹ": "R"
	]

	private static func loadBritishPronunciations(from url: URL?) -> [String: String] {
		guard let url, let text = try? String(contentsOf: url, encoding: .utf8) else { return [:] }
		var entries: [String: String] = [:]
		for line in text.split(whereSeparator: \.isNewline) {
			let fields = line.split(separator: ",", maxSplits: 1)
			guard fields.count == 2 else { continue }
			let word = fields[0].prefix { $0 != "(" }.lowercased()
			guard entries[word] == nil else { continue }
			let sounds = fields[1].split(separator: " ")
			let phones = sounds.compactMap { sound -> String? in
				let symbol = String(sound.drop(while: { $0 == "ˈ" || $0 == "ˌ" }))
				guard let vowel = britishVowels[symbol] else { return britishConsonants[symbol] }
				let stress = sound.first == "ˈ" ? "1" : sound.first == "ˌ" ? "2" : "0"
				return vowel + stress
			}
			if !phones.isEmpty, phones.count == sounds.count { entries[word] = phones.joined(separator: " ") }
		}
		return entries
	}

	private func tokens(_ text: String) -> [String] {
		// Split A5 into A and 5, while keeping a sequence such as 285 intact.
		text.lowercased().matches(of: #/[a-z]+|[0-9]+/#).map { String($0.output) }
	}

	private struct Phone {
		let symbol: Substring
		let family: Int
		var startsWord = false
		var weak = false
		var gapCost: Int { weak ? 1 : 2 }

		func substitutionCost(for other: Phone) -> Int {
			if symbol == other.symbol { return 0 }
			return family == other.family ? 2 : 4
		}
	}

	private func phones(_ words: [String], ignoreUnknown: Bool = false) -> [Phone]? {
		var result = [Phone]()
		for word in words {
			guard !Self.fillers.contains(word) else { continue }
			// A file is read as a letter name, including when dictated in isolation.
			let spelling = word == "a" ? "ay" : word[...]
			let file = MoveParser.fileWords[word]
			guard let pronunciation = britishPronunciations[String(spelling)].map({ $0[...] })
				?? pronunciations[spelling] ?? file.flatMap({ pronunciations[$0[...]] }) else {
				if ignoreUnknown { continue }
				return nil
			}
			var lastVowel: Int?
			let wordStart = result.count
			for token in pronunciation.split(separator: " ") {
				if token.first == "#" { break }
				let symbol = token.prefix(while: { !$0.isNumber })
				guard var phone = Self.phonemes[symbol] else { return nil }
				phone.startsWord = result.count == wordStart
				result.append(phone)
				if token.last?.isNumber == true {
					// A later unstressed syllable is easier to insert or lose in dictation.
					if token.last == "0", let lastVowel {
						for index in (lastVowel + 1)..<result.count { result[index].weak = true }
					}
					lastVowel = result.count - 1
				}
			}
		}
		return result.isEmpty ? nil : result
	}

	private func wordReadings(of words: [String]) -> [[String]] {
		// ASR may print a run of sounds as digits. Read each number as digits,
		// as a cardinal, or as a leading digit followed by a cardinal.
		var variants: [[String]] = [[]]
		for word in words {
			guard let value = Int(word) else {
				let spelling: [String] = switch word {
				case "kingside": ["king", "side"]
				case "queenside": ["queen", "side"]
				default: [word]
				}
				for i in variants.indices { variants[i].append(contentsOf: spelling) }
				continue
			}
			guard word.count <= 3 else { return [] }
			let digits = word.compactMap { $0.wholeNumberValue.map { digitNames[$0] } }
			var options = [digits]
			if word.count > 1, let cardinal = cardinals[value] {
				options.append(tokens(cardinal))
			}
			if word.count == 3, let tail = Int(word.dropFirst()),
			   let cardinal = cardinals[tail] {
				options.append([digits[0]] + tokens(cardinal))
			}
			variants = Array(variants.flatMap { prefix in options.map { prefix + $0 } }.prefix(12))
		}
		return variants
	}

	private func readings(of words: [String], ignoreUnknown: Bool = false) -> [[Phone]] {
		wordReadings(of: words).compactMap { phones($0, ignoreUnknown: ignoreUnknown) }
	}

	/// Recognizes a spoken connector such as "form" for "from" without giving
	/// unrelated words a free pass into the phrase grammar.
	func matchesSpelling(
		_ word: String,
		_ spelling: String,
		maximumCost: Double = SpokenMatchPolicy.connectorCost
	) -> Bool {
		let heard = readings(of: tokens(word), ignoreUnknown: true)
		guard let expected = readings(of: tokens(spelling)).first else { return false }
		return heard.contains { distance($0, expected) <= maximumCost }
	}

	// Related phonemes cost less to substitute. Each other edit costs one.
	private static let soundGroups = ["IY IH EY EH AE IA EA", "AH AA AO AW AY OH", "UH UW OW OY UA", "ER R",
									  "P B T D K G", "F V TH DH", "S Z SH ZH CH JH", "M N NG", "L W Y", "HH"]
	private static let phonemes: [Substring: Phone] = {
		var phones = [Substring: Phone]()
		for (group, sounds) in soundGroups.enumerated() {
			for symbol in sounds.split(separator: " ") {
				phones[symbol] = Phone(symbol: symbol, family: group)
			}
		}
		return phones
	}()

	private func distance(_ heard: some Collection<Phone>, _ expected: [Phone]) -> Double {
		var row = [0]
		for target in expected { row.append(row.last! + target.gapCost) }
		let expectedWeight = row.last!
		for sound in heard {
			var diagonal = row[0]
			row[0] += sound.gapCost
			for (index, target) in expected.enumerated() {
				let above = row[index + 1]
				row[index + 1] = min(diagonal + sound.substitutionCost(for: target),
									 above + sound.gapCost, row[index] + target.gapCost)
				diagonal = above
			}
		}
		return Double(row[expected.count]) / Double(expectedWeight)
	}

	private func containsDestination(in reading: [Phone], file: [Phone], rank: [Phone]) -> Bool {
		let shortestRank = max(2, rank.count - 1)
		let lastRankStart = reading.count - shortestRank
		guard lastRankStart >= file.count else { return false }
		for start in 0...(lastRankStart - file.count) where reading[start].startsWord {
			let end = start + file.count
			let heardIForA = file.count == 1 && file[0].symbol == "EY" && reading[start].symbol == "AY"
			guard heardIForA || distance(reading[start..<end], file) <= Self.destinationFileCost else { continue }
			// A merged square can start the rank mid-word. Allow two intervening
			// sounds for "eighty five", but require adjacency when "I" stands in for A.
			let lastPossibleStart = min(end + (heardIForA ? 0 : 2), lastRankStart)
			for rankStart in end...lastPossibleStart {
				let longestRank = min(rank.count + 1, reading.count - rankStart)
				for length in shortestRank...longestRank {
					if distance(reading[rankStart..<(rankStart + length)], rank) <= Self.destinationRankCost {
						return true
					}
				}
				// A recognizer can run the whole square into one word ("eating"
				// for "E two") or mishear the rank's vowel. The file above still
				// had to match tightly, so let a matching rank onset through and
				// leave the full phrase distance to judge the rest of the sounds.
				if rankStart == end,
				   reading.count - rankStart >= shortestRank,
				   reading[rankStart].symbol == rank.first?.symbol {
					return true
				}
			}
		}
		return false
	}

	func closestWord<Value>(to word: String, candidates: [Value], spellings: (Value) -> [String]) -> Value? {
		closestPhrase(to: word, candidates: candidates, maximumCost: SpokenMatchPolicy.wordCost, spellings: spellings)
	}

	func closestPhrase<Value>(to phrase: String, candidates: [Value], maximumCost: Double, spellings: (Value) -> [String]) -> Value? {
		let heard = readings(of: tokens(phrase), ignoreUnknown: true)
		guard !heard.isEmpty else { return nil }
		let ranked = candidates.compactMap { candidate -> (value: Value, cost: Double)? in
			let cost = spellings(candidate).compactMap { spelling -> Double? in
				guard let expected = readings(of: tokens(spelling)).first else { return nil }
				return heard.map { distance($0, expected) }.min()
			}.min()
			return cost.map { (candidate, $0) }
		}.sorted { $0.cost < $1.cost }
		// A short word offers little evidence, so require a close match with a clear lead.
		guard let best = ranked.first, best.cost <= maximumCost,
			  ranked.dropFirst().first.map({ $0.cost - best.cost > SpokenMatchPolicy.comparisonLead }) ?? true else { return nil }
		return best.value
	}

	func scores(for text: String, candidates: [SpokenMoveCandidate]) -> [String: Double] {
		let words = tokens(text)
		guard !words.isEmpty, words.count <= 14 else { return [:] }
		let heard = readings(of: words, ignoreUnknown: true)
		guard !heard.isEmpty else { return [:] }
		let includeOrigin = words.contains { matchesSpelling($0, "from") }
		let includePromotion = words.contains {
			matchesSpelling($0, "promote") || matchesSpelling($0, "promotion")
		}
		var phraseCosts = [String: Double]()
		var destinationReadings = [String: [[Phone]]]()
		var result = [String: Double]()
		for move in candidates {
			let square = move.destination
			let eligible: [[Phone]]
			if let cached = destinationReadings[square] {
				eligible = cached
			} else {
				if let file = phones([String(square.prefix(1))]),
				   let rank = readings(of: [String(square.suffix(1))]).first {
					eligible = heard.filter { containsDestination(in: $0, file: file, rank: rank) }
				} else {
					eligible = []
				}
				destinationReadings[square] = eligible
			}
			for phrase in move.phrases(includeOrigin: includeOrigin, includePromotion: includePromotion) {
				let cost: Double
				if let cached = phraseCosts[phrase] {
					cost = cached
				} else {
					guard let expected = readings(of: tokens(phrase)).first else { continue }
					// A castling phrase identifies the destination by side.
					let isCastling = phrase == move.castlingPhrase
					let limit = isCastling ? Self.destinationRankCost : Self.maximumCost
					let candidates = isCastling ? heard : eligible
					cost = candidates.compactMap { reading -> Double? in
						guard abs(reading.count - expected.count) <= Int(2 * Double(expected.count) * limit) else { return nil }
						let score = distance(reading, expected)
						return score <= limit ? score : nil
					}.min() ?? .infinity
					phraseCosts[phrase] = cost
				}
				if cost.isFinite { result[move.uci] = min(result[move.uci] ?? .infinity, cost) }
			}
		}
		return result
	}
}
