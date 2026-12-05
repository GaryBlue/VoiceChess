import XCTest
@testable import VoiceBoard

import Foundation
import Speech


@MainActor
final class AppSettingsTests: XCTestCase {
	func testChecks() {
		let suite = "VoiceBoard.SettingsChecks.\(UUID().uuidString)"
		let defaults = UserDefaults(suiteName: suite)!
		defer { defaults.removePersistentDomain(forName: suite) }
		let settings = AppSettings(defaults: defaults)
		check(settings.offlineOnly, "New installs must default to offline")
		settings.offlineOnly = false
		check(!AppSettings(defaults: UserDefaults(suiteName: suite)!).offlineOnly,
					 "An explicit online preference must survive reopening settings")
		settings.offlineOnly = true
		check(AppSettings(defaults: UserDefaults(suiteName: suite)!).offlineOnly)

		check(settings.assistLevel == .auto)
		for level in AssistSetting.allCases {
			settings.assistLevel = level
			check(AppSettings(defaults: UserDefaults(suiteName: suite)!).assistLevel == level)
		}
		defaults.set("invalid", forKey: "settings.assistLevel")
		check(settings.assistLevel == .auto)

		check(settings.theme == .auto)
		for theme in AppTheme.allCases {
			settings.theme = theme
			check(AppSettings(defaults: UserDefaults(suiteName: suite)!).theme == theme)
		}
		defaults.set("invalid", forKey: "settings.theme")
		check(settings.theme == .auto)

		check(settings.pronunciation == .automatic)
		for setting in PronunciationSetting.allCases {
			settings.pronunciation = setting
			check(AppSettings(defaults: UserDefaults(suiteName: suite)!).pronunciation == setting)
		}
		defaults.set("invalid", forKey: "settings.pronunciation")
		check(settings.pronunciation == .automatic)

		check(settings.voiceIdentifier == nil, "Automatic voice must be the default")
		settings.voiceIdentifier = "com.apple.voice.enhanced.en-GB.Kate"
		check(AppSettings(defaults: UserDefaults(suiteName: suite)!).voiceIdentifier
			== "com.apple.voice.enhanced.en-GB.Kate")
		settings.voiceIdentifier = nil
		check(AppSettings(defaults: UserDefaults(suiteName: suite)!).voiceIdentifier == nil)

		for offline in [true, false] {
			for supported in [true, false] {
				check(AppSettings.allowsLegacyRecognition(offlineOnly: offline, supportsOnDevice: supported)
					== (!offline || supported))
			}
			let request = SFSpeechAudioBufferRecognitionRequest()
			SpeechRecognizerManager.configure(request, contextualStrings: [], offlineOnly: offline)
			check(request.requiresOnDeviceRecognition == offline)
		}
		print("Passed offline default, assist/theme/pronunciation persistence, fallback eligibility, and request policy checks.")
	}
}
