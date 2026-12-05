import XCTest
@testable import VoiceBoard

@MainActor
final class ConfirmationReplacementTests: XCTestCase {
	private func makeGame() async -> (GameCoordinator, FakeSpeechService, FakeAudioOutput) {
		let speech = FakeSpeechService()
		let audio = FakeAudioOutput()
		let store = InMemorySessionStore()
		let coordinator = GameCoordinator(
			speechManager: speech,
			synthesizer: audio,
			sessionStore: store,
			settings: FakeSettings()
		)
		store.chessCheckpoint = SavedGameSnapshot(
			mode: .standard,
			positionFEN: "4k3/8/8/8/8/8/8/3QK3 w - - 0 1",
			undoPositionFENs: [],
			selectedGameChoice: .white,
			playerColor: .white,
			difficulty: .one,
			moveHistory: [],
			lastComputerAnnouncement: nil,
			lastMoveAnnouncement: nil,
			lastHintAnnouncement: nil,
			announcedDangerSquares: [],
			puzzleID: nil,
			puzzleSolutionIndex: 1,
			puzzleSolved: false,
			usedPuzzleIDs: [],
			completedPuzzleIDs: [],
			gameOverMessage: nil
		)
		coordinator.beginVoiceSetup()
		await waitUntil { coordinator.gameStarted }
		audio.finishSpeech()
		await waitUntil { coordinator.currentState == .listening }
		return (coordinator, speech, audio)
	}

	private func waitUntil(
		timeout: Duration = .seconds(3),
		_ condition: @escaping @MainActor () -> Bool
	) async {
		let deadline = ContinuousClock.now + timeout
		while ContinuousClock.now < deadline {
			if condition() { return }
			try? await Task.sleep(for: .milliseconds(10))
		}
	}

	private func askForConfirmation(
		_ coordinator: GameCoordinator,
		_ speech: FakeSpeechService,
		_ audio: FakeAudioOutput
	) async {
		speech.emit(["queen eating"], finished: true)
		await waitUntil { audio.spoken.last?.hasPrefix("Was that") == true }
		check(audio.spoken.last == "Was that queen to E 2 check?")
		audio.finishSpeech()
		await waitUntil { coordinator.currentState == .listening }
	}

	func testReplacementMoveReplacesPendingConfirmation() async {
		let (coordinator, speech, audio) = await makeGame()
		await askForConfirmation(coordinator, speech, audio)

		// This is recognized as a low-confidence queen move, so it would
		// previously be discarded and the old question asked again.
		speech.emit(["queen to d hive"], finished: true)
		await waitUntil { audio.spoken.last?.contains("queen to D 5") == true }

		check(audio.spoken.last == "Was that queen to D 5?")
		check(coordinator.currentState == .speakingResponse("Was that queen to D 5?"))
	}

	func testReplacementCommandRunsWhileConfirmationIsPending() async {
		let (coordinator, speech, audio) = await makeGame()
		await askForConfirmation(coordinator, speech, audio)

		speech.emit(["take back"], finished: true)
		await waitUntil { audio.spoken.last?.contains("complete turn") == true }

		check(audio.spoken.last?.contains("complete turn") == true)
	}

	func testUnrecognizedReplyKeepsPendingConfirmation() async {
		let (coordinator, speech, audio) = await makeGame()
		await askForConfirmation(coordinator, speech, audio)

		speech.emit(["mumble mumble"], finished: true)
		await waitUntil { audio.spoken.count >= 3 }

		check(audio.spoken.last == "Was that queen to E 2 check?")
		check(coordinator.currentState == .speakingResponse("Was that queen to E 2 check?"))
	}
}
