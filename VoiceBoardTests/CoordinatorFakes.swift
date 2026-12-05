import Foundation
@testable import VoiceBoard

@MainActor
final class FakeSettings: AppSettingsProviding {
	var offlineOnly = false
	var assistLevel: AssistSetting = .auto
	var theme: AppTheme = .auto
	var pronunciation: PronunciationSetting = .automatic
	var voiceIdentifier: String?
}

@MainActor
final class FakeSpeechService: SpeechServicing {
	var offlineOnly = false
	var microphoneName = "Fake Microphone"
	var backend: SpeechBackend? = .legacy
	var permissionResult = true
	var speechPermissionResult = true
	var startError: Error?
	private(set) var microphonePermissionCount = 0
	private(set) var speechPermissionCount = 0
	private(set) var startCalls: [[String]] = []
	private(set) var stopCount = 0
	private(set) var finishCount = 0
	private(set) var resetCount = 0
	private(set) var fallbackCount = 0
	private(set) var replayCount = 0
	var replayResult = true

	private var levelSink: (@MainActor (Float) -> Void)?
	private var resultSink: (([String], Bool, Error?) -> Void)?

	func requestMicrophonePermission() async -> Bool {
		microphonePermissionCount += 1
		return permissionResult
	}

	func requestSpeechRecognitionPermission() async -> Bool {
		speechPermissionCount += 1
		return speechPermissionResult
	}

	func startListening(
		contextualStrings: [String],
		onLevel: @escaping @MainActor (Float) -> Void,
		onResult: @escaping ([String], Bool, Error?) -> Void
	) async throws {
		startCalls.append(contextualStrings)
		if let startError { throw startError }
		levelSink = onLevel
		resultSink = onResult
	}

	func emitLevel(_ decibels: Float) { levelSink?(decibels) }

	func emit(_ readings: [String], finished: Bool = false, error: Error? = nil) {
		resultSink?(readings, finished, error)
	}

	func finishAudio() { finishCount += 1 }

	@discardableResult
	func fallBackAfterTranscriptionFailure() -> Bool {
		fallbackCount += 1
		return backend == .speechTranscriber
	}

	func resetCapture() {
		resetCount += 1
		clearSinks()
	}

	@discardableResult
	func replayLastRecording() -> Bool {
		replayCount += 1
		return replayResult
	}

	func stopListening() {
		stopCount += 1
		clearSinks()
	}

	private func clearSinks() {
		levelSink = nil
		resultSink = nil
	}
}

@MainActor
final class FakeAudioOutput: AudioOutputServicing {
	var onSpeechFinished: (@MainActor @Sendable () -> Void)?
	var selectedVoiceIdentifier: String?
	private(set) var spoken: [String] = []
	private(set) var voiceSpoken: [(text: String, identifier: String?)] = []
	private(set) var readouts: [String] = []
	private(set) var earcons: [Earcon] = []
	private(set) var beepCount = 0
	private(set) var stopCount = 0

	func speak(_ text: String) { spoken.append(text) }
	func speak(_ text: String, voiceIdentifier: String?) {
		spoken.append(text)
		voiceSpoken.append((text, voiceIdentifier))
	}
	func speakReadout(_ text: String) { readouts.append(text) }
	func playListeningBeep() { beepCount += 1 }

	func playEarcon(_ cue: Earcon, onFinished: (@MainActor @Sendable () -> Void)?) {
		earcons.append(cue)
		onFinished?()
	}

	func stopSpeaking() { stopCount += 1 }
	func finishSpeech() { onSpeechFinished?() }
}

@MainActor
final class InMemorySessionStore: GameSessionStoring {
	var chessCheckpoint: SavedGameSnapshot?
	var voiceCheckpoint: SavedVoiceGameSnapshot?
	var completedPuzzleIDs: Set<String> = []
	private(set) var saveCount = 0
	private(set) var clearCount = 0

	func recordCompletedPuzzle(_ id: String) { completedPuzzleIDs.insert(id) }
	func saveCompletedPuzzleIDs(_ ids: Set<String>) { completedPuzzleIDs = ids }

	func saveCheckpoint(_ snapshot: SavedGameSnapshot) {
		chessCheckpoint = snapshot
		voiceCheckpoint = nil
		saveCount += 1
	}

	func saveCheckpoint(_ snapshot: SavedVoiceGameSnapshot) {
		voiceCheckpoint = snapshot
		chessCheckpoint = nil
		saveCount += 1
	}

	func loadCheckpoint() -> SavedGameSnapshot? { chessCheckpoint }
	func loadVoiceGameCheckpoint() -> SavedVoiceGameSnapshot? { voiceCheckpoint }

	func clearCheckpoint() {
		chessCheckpoint = nil
		voiceCheckpoint = nil
		clearCount += 1
	}
}
