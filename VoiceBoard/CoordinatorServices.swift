import Foundation

/// Preferences used by `GameCoordinator`. Injected so tests do not mutate the
/// process-wide `AppSettings.shared` defaults.
@MainActor
protocol AppSettingsProviding: AnyObject {
	var offlineOnly: Bool { get set }
	var assistLevel: AssistSetting { get set }
	var theme: AppTheme { get set }
	var pronunciation: PronunciationSetting { get set }
}

extension AppSettings: AppSettingsProviding {}

nonisolated enum SpeechBackend: String, Sendable {
	case speechTranscriber = "SpeechTranscriber"
	case legacy = "SFSpeechRecognizer (fallback)"
}

/// The speech surface used by the coordinator. The concrete manager remains
/// responsible for choosing between `SpeechTranscriber` and `SFSpeechRecognizer`.
@MainActor
protocol SpeechServicing: AnyObject {
	var offlineOnly: Bool { get set }
	var microphoneName: String { get }
	var backend: SpeechBackend? { get }

	func requestMicrophonePermission() async -> Bool
	func requestSpeechRecognitionPermission() async -> Bool
	func startListening(
		contextualStrings: [String],
		onLevel: @escaping @MainActor (Float) -> Void,
		onResult: @escaping ([String], Bool, Error?) -> Void
	) async throws
	func finishAudio()
	func fallBackAfterTranscriptionFailure() -> Bool
	func resetCapture()
	func stopListening()
}

/// The spoken-output surface used by the coordinator. Keeping this behind a
/// protocol lets tests observe announcements and earcons without audio hardware.
@MainActor
protocol AudioOutputServicing: AnyObject {
	var onSpeechFinished: (@MainActor @Sendable () -> Void)? { get set }

	func speak(_ text: String)
	func speakReadout(_ text: String)
	func playListeningBeep()
	func playEarcon(_ cue: Earcon, onFinished: (@MainActor @Sendable () -> Void)?)
	func stopSpeaking()
}

extension AudioOutputServicing {
	func playEarcon(_ cue: Earcon) {
		playEarcon(cue, onFinished: nil)
	}
}

@MainActor
protocol GameSessionStoring: AnyObject {
	var completedPuzzleIDs: Set<String> { get }

	func recordCompletedPuzzle(_ id: String)
	func saveCompletedPuzzleIDs(_ ids: Set<String>)

	func saveCheckpoint(_ snapshot: SavedGameSnapshot)
	func saveCheckpoint(_ snapshot: SavedVoiceGameSnapshot)
	func loadCheckpoint() -> SavedGameSnapshot?
	func loadVoiceGameCheckpoint() -> SavedVoiceGameSnapshot?
	func clearCheckpoint()
}

extension GameSessionStore: GameSessionStoring {}
extension SpeechRecognizerManager: SpeechServicing {}
extension VoiceSynthesizer: AudioOutputServicing {}
