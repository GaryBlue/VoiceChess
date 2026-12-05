import Foundation

enum AssistSetting: String, CaseIterable, Identifiable {
	case auto, full, some, none
	var id: String { rawValue }
	var title: String { rawValue.capitalized }
	var explanation: String {
		switch self {
		case .auto: "Uses the opponent's Elo: Full at 1000 or below, Some above 1000 through 1600, and None above 1600 or at full-strength Stockfish."
		case .full: "Announces the computer's move with its origin square, then repeats it briefly. Warns about immediate captures that would lose material, including pawns."
		case .some: "Announces the computer's move briefly and repeats it. Warns about immediate losses of at least three points, or a threatened rook or queen when material would be lost."
		case .none: "Announces the computer's move once, without extra origin detail or automatic danger warnings. Hints and readouts remain available on request."
		}
	}
}

/// Preferences are independent of saved games and survive starting a new game.
final class AppSettings {
	static let shared = AppSettings()
	private let defaults: UserDefaults
	init(defaults: UserDefaults = .standard) {
		self.defaults = defaults
		defaults.register(defaults: [
			"settings.offlineOnly": true,
			"settings.theme": AppTheme.auto.rawValue,
			"settings.pronunciation": PronunciationSetting.automatic.rawValue,
			"settings.voiceIdentifier": ""
		])
	}

	var offlineOnly: Bool {
		get { defaults.bool(forKey: "settings.offlineOnly") }
		set { defaults.set(newValue, forKey: "settings.offlineOnly") }
	}

	var assistLevel: AssistSetting {
		get { defaults.string(forKey: "settings.assistLevel").flatMap(AssistSetting.init(rawValue:)) ?? .auto }
		set { defaults.set(newValue.rawValue, forKey: "settings.assistLevel") }
	}

	var theme: AppTheme {
		get { defaults.string(forKey: "settings.theme").flatMap(AppTheme.init(rawValue:)) ?? .auto }
		set { defaults.set(newValue.rawValue, forKey: "settings.theme") }
	}

	var pronunciation: PronunciationSetting {
		get { defaults.string(forKey: "settings.pronunciation").flatMap(PronunciationSetting.init(rawValue:)) ?? .automatic }
		set { defaults.set(newValue.rawValue, forKey: "settings.pronunciation") }
	}

	/// nil means the system-preferred voice for the current language.
	var voiceIdentifier: String? {
		get {
			let value = defaults.string(forKey: "settings.voiceIdentifier") ?? ""
			return value.isEmpty ? nil : value
		}
		set { defaults.set(newValue ?? "", forKey: "settings.voiceIdentifier") }
	}

	static func allowsLegacyRecognition(offlineOnly: Bool, supportsOnDevice: Bool) -> Bool {
		!offlineOnly || supportsOnDevice
	}
}
