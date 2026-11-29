import XCTest
@testable import VoiceChess

import Foundation
import Speech


@MainActor
final class AppSettingsTests: XCTestCase {
	func testChecks() {
		let suite = "VoiceChess.SettingsChecks.\(UUID().uuidString)"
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

		for offline in [true, false] {
			for supported in [true, false] {
				check(AppSettings.allowsLegacyRecognition(offlineOnly: offline, supportsOnDevice: supported)
					== (!offline || supported))
			}
			let request = SFSpeechAudioBufferRecognitionRequest()
			SpeechRecognizerManager.configure(request, contextualStrings: [], offlineOnly: offline)
			check(request.requiresOnDeviceRecognition == offline)
		}
		print("Passed offline default, preference persistence, fallback eligibility, and request policy checks.")
	}
}
