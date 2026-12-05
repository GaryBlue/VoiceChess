import AVFoundation
import Foundation

/// Which set of installed voices to audition.
nonisolated enum VoiceListScope: Sendable {
	case currentLocale
	case all
}

/// A value describing an installed speech voice. Keeping identifiers alongside
/// names lets a spoken name be resolved to a stable voice after a restart.
nonisolated struct VoiceOption: Identifiable, Hashable, Sendable {
	let identifier: String
	let name: String
	let language: String

	var id: String { identifier }
	var displayName: String { "\(name) (\(language))" }
}

/// Installed voices and the SSML used to audition them. The sample deliberately
/// includes a chess square because that is what the voices are for.
nonisolated enum VoiceCatalog {
	static var currentLanguage: String {
		Locale.current.identifier.replacing("_", with: "-")
	}

	private static let cachedAllVoices = installedOptions()

	static var currentLocaleVoices: [VoiceOption] {
		cachedAllVoices.filter { $0.language == currentLanguage }
	}

	static var allVoices: [VoiceOption] {
		cachedAllVoices
	}

	static func voices(_ scope: VoiceListScope) -> [VoiceOption] {
		switch scope {
		case .currentLocale: currentLocaleVoices
		case .all: allVoices
		}
	}

	static func option(for identifier: String?) -> VoiceOption? {
		guard let identifier else { return nil }
		return allVoices.first { $0.identifier == identifier }
	}

	/// "This is Kate, queen to E 2." with the square spelled out so the sample
	/// is useful for judging how a voice handles chess notation.
	static func sampleSpeech(for option: VoiceOption) -> String {
		let name = escaped(option.name)
		return "<speak>This is \(name), queen to <say-as interpret-as=\"characters\">e</say-as> 2.</speak>"
	}

	static func announceSample(for option: VoiceOption) -> String {
		"This is \(option.name), queen to E 2."
	}

	/// Resolves a spoken voice name against the installed voices. Exact and
	/// substring matches win; a short token match handles names such as
	/// "Voice 1" being heard as "voice one".
	static func resolve(_ phrase: String, among options: [VoiceOption]) -> VoiceOption? {
		let query = spokenWords(phrase)
		guard !query.isEmpty else { return nil }

		let ranked = options.compactMap { option -> (option: VoiceOption, score: Int)? in
			let forms = spokenForms(of: option)
			if forms.contains(where: { $0 == query }) { return (option, 0) }
			let contained = forms.indices.compactMap { index -> Int? in
				let form = forms[index]
				if form.contains(query) { return 1 + form.count - query.count }
				if query.contains(form) { return 2 + query.count - form.count }
				let shared = zip(form, query).prefix(while: ==).count
				return shared >= min(3, form.count) ? 4 + form.count - shared : nil
			}.min()
			return contained.map { (option, $0) }
		}
		return ranked
			.sorted {
				if $0.score != $1.score { return $0.score < $1.score }
				let leftIsCurrent = $0.option.language == currentLanguage
				let rightIsCurrent = $1.option.language == currentLanguage
				if leftIsCurrent != rightIsCurrent { return leftIsCurrent }
				return qualityRank($0.option) > qualityRank($1.option)
			}
			.first?.option
	}

	private static func installedOptions() -> [VoiceOption] {
		AVSpeechSynthesisVoice.speechVoices()
			.map { VoiceOption(identifier: $0.identifier, name: $0.name, language: $0.language) }
			.sorted {
				if $0.language != $1.language { return $0.language < $1.language }
				if $0.name != $1.name { return $0.name < $1.name }
				return $0.identifier < $1.identifier
			}
	}

	private static func spokenForms(of option: VoiceOption) -> [[String]] {
		let all = [option.displayName, option.name]
		return all.map(spokenWords) + [spokenWords(option.name) + spokenWords(option.language)]
	}

	private static func spokenWords(_ text: String) -> [String] {
		let digits: [Character: String] = ["0": "zero", "1": "one", "2": "two", "3": "three",
										   "4": "four", "5": "five", "6": "six", "7": "seven",
										   "8": "eight", "9": "nine"]
		return text.lowercased()
			.map { digits[$0] ?? String($0) }
			.joined()
			.components(separatedBy: CharacterSet.alphanumerics.inverted)
			.filter { !$0.isEmpty }
	}

	private static func qualityRank(_ option: VoiceOption) -> Int {
		guard let voice = AVSpeechSynthesisVoice(identifier: option.identifier) else { return 0 }
		switch voice.quality {
		case .default: return 0
		case .enhanced: return 1
		case .premium: return 2
		@unknown default: return 0
		}
	}

	private static func escaped(_ text: String) -> String {
		text.replacingOccurrences(of: "&", with: "&amp;")
			.replacingOccurrences(of: "<", with: "&lt;")
			.replacingOccurrences(of: ">", with: "&gt;")
	}
}
