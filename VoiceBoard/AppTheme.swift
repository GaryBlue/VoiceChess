import SwiftUI

nonisolated enum AppTheme: String, CaseIterable, Identifiable, Sendable {
	case auto, light, dark

	var id: String { rawValue }

	var title: String { rawValue.capitalized }

	var explanation: String {
		switch self {
		case .auto: "Follows the system appearance and changes with it."
		case .light: "Uses a light appearance at all times."
		case .dark: "Uses a dark appearance at all times."
		}
	}

	var preferredColorScheme: ColorScheme? {
		switch self {
		case .auto: nil
		case .light: .light
		case .dark: .dark
		}
	}
}
