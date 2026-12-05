import XCTest
@testable import VoiceBoard

@MainActor
final class GameCoordinatorBehaviorTests: XCTestCase {
	private func makeCoordinator()
		-> (GameCoordinator, FakeSpeechService, FakeAudioOutput, InMemorySessionStore, FakeSettings) {
		let speech = FakeSpeechService()
		let audio = FakeAudioOutput()
		let store = InMemorySessionStore()
		let settings = FakeSettings()
		let coordinator = GameCoordinator(
			speechManager: speech,
			synthesizer: audio,
			sessionStore: store,
			settings: settings
		)
		return (coordinator, speech, audio, store, settings)
	}

	func testSettingsChangesAreAppliedToServicesAndAnnounced() {
		let (coordinator, speech, audio, _, settings) = makeCoordinator()

		coordinator.setOfflineOnly(true)
		check(settings.offlineOnly)
		check(speech.offlineOnly)
		check(audio.spoken.last?.localizedCaseInsensitiveContains("offline-only speech recognition is on") == true)

		coordinator.setAssistLevel(.none)
		check(settings.assistLevel == .none)
		check(coordinator.assistLevel == .none)
		check(audio.spoken.last?.contains("Assist level is None") == true)
	}

	func testThemeChangesArePersistedAndAnnounced() {
		let (coordinator, _, audio, _, settings) = makeCoordinator()

		coordinator.setTheme(.dark)

		check(settings.theme == .dark)
		check(coordinator.theme == .dark)
		check(audio.spoken.last?.localizedCaseInsensitiveContains("theme is dark") == true)
	}

	func testPronunciationChangesArePersistedAndAnnounced() {
		let (coordinator, _, audio, _, settings) = makeCoordinator()

		coordinator.setPronunciation(.british)

		check(settings.pronunciation == .british)
		check(coordinator.pronunciation == .british)
		check(audio.spoken.last?.localizedCaseInsensitiveContains("pronunciation is british english") == true)
	}

	func testStopForBackgroundStopsServicesAndResetsListeningState() {
		let (coordinator, speech, audio, _, _) = makeCoordinator()
		coordinator.currentState = .listening

		coordinator.stopForBackground()

		check(speech.stopCount == 1)
		check(audio.stopCount == 1)
		check(coordinator.currentState == .waitingForPlayer)
		check(coordinator.stateHistory.contains(.listening))
	}

	func testCancelRecordingIsIgnoredOutsideListening() {
		let (coordinator, speech, _, _, _) = makeCoordinator()
		coordinator.transcript = "pawn to E four"

		coordinator.cancelRecording()

		check(coordinator.transcript == "pawn to E four")
		check(speech.stopCount == 0)
	}

	func testCancelRecordingClearsTranscriptAndStopsCapture() {
		let (coordinator, speech, _, _, _) = makeCoordinator()
		coordinator.currentState = .listening
		coordinator.transcript = "pawn to E four"

		coordinator.cancelRecording()

		check(coordinator.transcript.isEmpty)
		check(coordinator.currentState == .waitingForPlayer)
		check(speech.stopCount == 1)
	}

	func testVoiceSetupChecksPermissionsBeforeStartingGameSelection() async {
		let (coordinator, speech, audio, _, _) = makeCoordinator()

		coordinator.beginVoiceSetup()
		await Task.yield()
		await Task.yield()

		check(speech.microphonePermissionCount == 1)
		check(speech.speechPermissionCount == 1)
		check(coordinator.permissionIssue == nil)
		check(audio.spoken.last?.localizedCaseInsensitiveContains("voice check passed") == true)
		check(speech.startCalls.isEmpty)
	}

	func testOfflineOnlySetupDoesNotRequestSpeechAuthorization() async {
		let (coordinator, speech, audio, _, _) = makeCoordinator()
		coordinator.setOfflineOnly(true)

		coordinator.beginVoiceSetup()
		await Task.yield()
		await Task.yield()

		check(speech.microphonePermissionCount == 1)
		check(speech.speechPermissionCount == 0)
		check(coordinator.permissionIssue == nil)
		check(audio.spoken.last?.localizedCaseInsensitiveContains("voice check passed") == true)
		check(speech.startCalls.isEmpty)
	}

	func testDeniedMicrophonePermissionIsSpokenAndBlocksListening() async {
		let (coordinator, speech, audio, _, _) = makeCoordinator()
		speech.permissionResult = false

		coordinator.beginVoiceSetup()
		await Task.yield()
		await Task.yield()

		check(coordinator.permissionIssue == .microphone)
		check(audio.spoken.last?.localizedCaseInsensitiveContains("microphone access") == true)
		check(speech.startCalls.isEmpty)
	}

	func testDeniedSpeechPermissionIsSpokenAndBlocksListening() async {
		let (coordinator, speech, audio, _, _) = makeCoordinator()
		speech.speechPermissionResult = false

		coordinator.beginVoiceSetup()
		await Task.yield()
		await Task.yield()

		check(coordinator.permissionIssue == .speechRecognition)
		check(audio.spoken.last?.localizedCaseInsensitiveContains("speech recognition") == true)
		check(speech.startCalls.isEmpty)
	}

	func testSpeechFinishedStartsTheNextListeningTurn() async {
		let (coordinator, speech, audio, _, _) = makeCoordinator()
		coordinator.currentState = .speakingResponse("Hello.")

		audio.finishSpeech()
		await Task.yield()

		check(speech.startCalls.count == 1)
		check(speech.startCalls.first?.contains("open settings") == true)
		check(coordinator.currentState == .listening)
		check(audio.beepCount == 1)
	}

	func testReplayLastRecordingDelegatesToSpeechService() {
		let (coordinator, speech, _, _, _) = makeCoordinator()

		coordinator.replayLastRecording()

		check(speech.replayCount == 1)
	}

	func testReplayLastRecordingWithoutRecordingSpeaksFallback() {
		let (coordinator, speech, audio, _, _) = makeCoordinator()
		speech.replayResult = false

		coordinator.replayLastRecording()

		check(speech.replayCount == 1)
		check(audio.spoken.last == "No recording to replay.")
	}

	func testReplayLastRecordingIsIgnoredWhileListening() {
		let (coordinator, speech, _, _, _) = makeCoordinator()
		coordinator.currentState = .listening

		coordinator.replayLastRecording()

		check(speech.replayCount == 0)
	}

	func testDebugSquareSpeechUsesForcedLetterNames() {
		let (coordinator, _, audio, _, _) = makeCoordinator()

		coordinator.debugSpeakChessSquares()

		let speech = audio.spoken.last ?? ""
		check(speech.hasPrefix("<speak>"))
		check(speech.hasSuffix("</speak>"))
		check(speech.contains("<say-as interpret-as=\"characters\">g</say-as><break time=\"0.08s\"/>7"))
		check(speech.contains("<s>a</s>1"))
		check(speech.components(separatedBy: "<break time=\"0.3s\"/>").count - 1 == 63)
		check(!speech.contains("capital"))
		check(!speech.contains("<phoneme"))
	}

	func testDebugSentenceSpeechUsesFullLetterNames() {
		let (coordinator, _, audio, _, _) = makeCoordinator()

		coordinator.debugSpeakChessSquareSentences()

		let speech = audio.spoken.last ?? ""
		check(speech.hasPrefix("<speak>"))
		check(speech.hasSuffix("</speak>"))
		check(speech.contains("Knight to <say-as interpret-as=\"characters\">a</say-as> 1."))
		check(speech.contains("Knight to <say-as interpret-as=\"characters\">g</say-as> 7."))
		check(speech.components(separatedBy: "Knight to ").count - 1 == 64)
		check(!speech.contains("<break"))
		check(!speech.contains("capital"))
	}

	func testDebugSquareSpeechStopsListeningBeforeSpeaking() {
		let (coordinator, speech, audio, _, _) = makeCoordinator()
		coordinator.currentState = .listening

		coordinator.debugSpeakChessSquares()

		check(speech.stopCount == 1)
		check(audio.stopCount >= 1)
		check(coordinator.currentState == .speakingResponse("Checking square pronunciation."))
		check(audio.spoken.last?.hasPrefix("<speak>") == true)
	}
}
