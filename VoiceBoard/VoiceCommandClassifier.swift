import Foundation

/// Pure phrase recognition shared by the coordinator's command router.
/// Keeping these predicates isolated makes command precedence testable without
/// constructing speech, audio, or engine dependencies.
/// Commands that are distinctive enough to tolerate phonetic error. Short,
/// high-impact commands stay exact-only in `VoiceCommandClassifier`.
nonisolated enum FuzzyGlobalCommand: String, CaseIterable, Equatable, Sendable {
	case help
	case newGame
	case settings
	case repeatLast
	case hint
	case undo
	case cancelPuzzle
	case nextPuzzle
	case themeHelp
	case pronunciationHelp
	case backToGame

	var phrases: [String] {
		switch self {
		case .help: ["what can i say", "list commands", "show commands", "what are the commands"]
		case .newGame: ["start a new game", "start new game", "play a new game", "begin a new game"]
		case .settings: ["open settings", "show settings", "go to settings", "open preferences"]
		case .repeatLast: ["say that again", "repeat that please", "what was that", "one more time"]
		case .hint: ["give me a hint", "suggest a move", "what should i play", "what move should i play"]
		case .undo: ["undo last move", "take back move", "take that back please"]
		case .cancelPuzzle: ["cancel puzzle mode", "stop puzzle mode", "quit puzzle mode", "exit puzzle mode"]
		case .nextPuzzle: ["next puzzle please", "give me another puzzle", "show another puzzle"]
		case .themeHelp: ["theme options", "appearance options"]
		case .pronunciationHelp: ["pronunciation options", "accent options"]
		case .backToGame: ["back to game", "return to game", "close settings", "go back to game"]
		}
	}

	/// One-word forms that are safe to fuzzy-match. Only commands whose single
	/// word cannot be confused with ordinary speech get an entry here.
	var shortForms: [String] {
		switch self {
		case .undo: ["undo"]
		default: []
		}
	}
}

nonisolated enum VoiceCommandClassifier {
	static func normalizedCommand(_ text: String) -> String {
		words(in: text).joined(separator: " ")
	}

	static func words(in text: String) -> [String] {
		text.lowercased()
			.components(separatedBy: CharacterSet.alphanumerics.inverted)
			.filter { !$0.isEmpty }
	}

	static func withoutHesitationMarker(_ text: String) -> String {
		text.replacingOccurrences(of: #"(?<![\p{L}\p{N}_#])#hm\b[.,!?]*"#, with: "",
								  options: [.regularExpression, .caseInsensitive])
			.trimmingCharacters(in: .whitespacesAndNewlines)
	}

	static func isHelpCommand(_ text: String) -> Bool {
		["help", "commands", "list commands", "what can i say", "what are the commands"]
			.contains(normalizedCommand(text))
	}

	static func isNewGameCommand(_ text: String) -> Bool {
		["new game", "start new game", "start a new game", "restart", "restart game", "new chess game"]
			.contains(normalizedCommand(text))
	}

	static func isPuzzleStartCommand(_ text: String) -> Bool {
		["puzzle", "puzzle mode", "start puzzle", "start puzzles", "mate in one", "mate in two", "mate in three"]
			.contains(normalizedCommand(text))
	}

	static func isCancelPuzzleCommand(_ text: String) -> Bool {
		["cancel puzzle", "stop puzzle", "quit puzzle"].contains(normalizedCommand(text))
	}

	static func isNextPuzzleCommand(_ text: String) -> Bool {
		["next", "next puzzle", "another puzzle", "new puzzle"].contains(normalizedCommand(text))
	}

	static func isRepeatCommand(_ text: String) -> Bool {
		[
			"repeat", "repeat that", "say again", "what was that", "what did you say",
			"come again", "one more time"
		].contains(normalizedCommand(text))
	}

	static func isHintCommand(_ text: String) -> Bool {
		[
			"hint", "give me a hint", "suggest a move", "suggest move",
			"what should i play", "what move should i play"
		].contains(normalizedCommand(text))
	}

	static func isUndoCommand(_ text: String) -> Bool {
		["undo", "undo that", "take back", "takeback", "take that back"]
			.contains(normalizedCommand(text))
	}

	static func isListVoicesCommand(_ text: String) -> Bool {
		[
			"list voices", "list voice", "list the voices", "voice list", "show voices",
			"show voice", "show the voices", "read voices", "name the voices",
			"voice options", "what voices", "which voices", "what voices are available",
			"which voices are available"
		].contains(normalizedCommand(text))
	}

	static func isListAllVoicesCommand(_ text: String) -> Bool {
		[
			"list all voices", "list all voice", "list every voice", "show all voices",
			"show every voice", "all voices", "all voice options"
		].contains(normalizedCommand(text))
	}

	/// Extracts a requested voice name from phrases such as "change voice to
	/// Kate" or "use voice Daniel". Returns nil when no name was supplied.
	static func voiceChangeName(_ text: String) -> String? {
		let words = self.words(in: text)
		let prefixes: [[String]] = [
			["change", "voice"], ["change", "the", "voice"],
			["switch", "voice"], ["switch", "the", "voice"],
			["set", "voice"], ["set", "the", "voice"],
			["select", "voice"], ["select", "the", "voice"],
			["use", "voice"], ["use", "the", "voice"]
		]
		for prefix in prefixes where words.starts(with: prefix) {
			let name = words.dropFirst(prefix.count)
				.filter { !["to", "too", "the", "with", "into"].contains($0) }
				.joined(separator: " ")
			return name.isEmpty ? nil : name
		}
		if words.first == "voice", words.count > 1 {
			return words.dropFirst().joined(separator: " ")
		}
		return nil
	}

	static func isChangeVoiceCommand(_ text: String) -> Bool {
		let phrase = normalizedCommand(text)
		if isListVoicesCommand(text) || isListAllVoicesCommand(text) { return false }
		if ["change voice", "change the voice", "change voice to", "switch voice",
			"switch the voice", "next voice", "another voice", "choose a voice",
			"pick a voice", "set voice", "set the voice"].contains(phrase) { return true }
		return voiceChangeName(text) != nil
	}

	static func theme(_ text: String) -> AppTheme? {
		let phrase = normalizedCommand(text)
		for theme in AppTheme.allCases {
			let forms = [
				theme.rawValue,
				"theme \(theme.rawValue)",
				"\(theme.rawValue) theme",
				"appearance \(theme.rawValue)",
				"\(theme.rawValue) appearance"
			]
			if forms.contains(phrase) { return theme }
		}
		return nil
	}

	static func isThemeHelpCommand(_ text: String) -> Bool {
		["theme help", "appearance help", "themes help", "theme options", "appearance options"]
			.contains(normalizedCommand(text))
	}

	static func pronunciation(_ text: String) -> PronunciationSetting? {
		let phrase = normalizedCommand(text)
		let aliases: [PronunciationSetting: [String]] = [
			.automatic: ["automatic", "auto", "system"],
			.american: ["american", "us", "usa", "american english"],
			.british: ["british", "uk", "british english"]
		]
		for (setting, names) in aliases {
			let forms = names.flatMap { name in
				["pronunciation \(name)", "\(name) pronunciation", "pronounce \(name)"]
			}
			if forms.contains(phrase) { return setting }
		}
		return nil
	}

	static func isPronunciationHelpCommand(_ text: String) -> Bool {
		["pronunciation help", "pronunciations help", "pronunciation options", "accent help", "accent options"]
			.contains(normalizedCommand(text))
	}

	/// Exact forms are handled by the dedicated predicates first. This is only a
	/// fallback for distinctive phrases with minor recognition errors. Multiword
	/// commands use the normal threshold; a one-word utterance can only match a
	/// command's explicit short form.
	@MainActor static func fuzzyGlobalCommand(_ text: String, matcher: SpokenMoveMatcher = .shared) -> FuzzyGlobalCommand? {
		let phrase = normalizedCommand(text)
		let words = phrase.split(separator: " ")
		guard !words.isEmpty else { return nil }
		guard !FuzzyGlobalCommand.allCases.contains(where: {
			$0.phrases.contains(phrase) || $0.shortForms.contains(phrase)
		}) else { return nil }
		if words.count == 1 {
			// Require enough phonetic evidence for a whole-word correction.
			guard phrase.count >= 4 else { return nil }
			return matcher.closestPhrase(to: phrase,
										 candidates: FuzzyGlobalCommand.allCases,
										 maximumCost: SpokenMatchPolicy.shortCommandCost) { $0.shortForms }
		}
		return matcher.closestPhrase(to: phrase,
									 candidates: FuzzyGlobalCommand.allCases,
									 maximumCost: SpokenMatchPolicy.commandPrefixCost) { $0.phrases }
	}

	static func isOverlongUtterance(_ text: String, isCrossword: Bool) -> Bool {
		let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
		let wordCount = trimmed.components(separatedBy: .whitespacesAndNewlines)
			.filter { !$0.isEmpty }.count
		// A spelled fifteen-letter word plus two explicit blank squares is longer than a chess move.
		if isCrossword { return wordCount > 40 || trimmed.count > 300 }
		return wordCount > 14 || trimmed.count > 100
	}
}
