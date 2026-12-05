import Foundation
import Speech

@main
struct AppSettingsChecks {
	static func main() {
		let suite = "VoiceBoard.SettingsChecks.\(UUID().uuidString)"
		let defaults = UserDefaults(suiteName: suite)!
		defer { defaults.removePersistentDomain(forName: suite) }
		let settings = AppSettings(defaults: defaults)
		precondition(settings.voiceIdentifier == nil, "Automatic voice must be the default")
		settings.voiceIdentifier = "com.apple.voice.enhanced.en-GB.Kate"
		precondition(AppSettings(defaults: UserDefaults(suiteName: suite)!).voiceIdentifier
			== "com.apple.voice.enhanced.en-GB.Kate")
		settings.voiceIdentifier = nil
		precondition(AppSettings(defaults: UserDefaults(suiteName: suite)!).voiceIdentifier == nil)
		precondition(settings.offlineOnly, "New installs must default to offline")
		settings.offlineOnly = false
		precondition(!AppSettings(defaults: UserDefaults(suiteName: suite)!).offlineOnly,
					 "An explicit online preference must survive reopening settings")
		settings.offlineOnly = true
		precondition(AppSettings(defaults: UserDefaults(suiteName: suite)!).offlineOnly)

		precondition(settings.assistLevel == .auto)
		for level in AssistSetting.allCases {
			settings.assistLevel = level
			precondition(AppSettings(defaults: UserDefaults(suiteName: suite)!).assistLevel == level)
		}
		defaults.set("invalid", forKey: "settings.assistLevel")
		precondition(settings.assistLevel == .auto)

		for offline in [true, false] {
			for supported in [true, false] {
				precondition(AppSettings.allowsLegacyRecognition(offlineOnly: offline, supportsOnDevice: supported)
					== (!offline || supported))
			}
			let request = SFSpeechAudioBufferRecognitionRequest()
			SpeechRecognizerManager.configure(request, contextualStrings: [], offlineOnly: offline)
			precondition(request.requiresOnDeviceRecognition == offline)
		}
		print("Passed offline default, preference persistence, fallback eligibility, and request policy checks.")
	}
}
