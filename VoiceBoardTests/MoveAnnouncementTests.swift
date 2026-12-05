import XCTest
@testable import VoiceBoard

@MainActor
final class MoveAnnouncementTests: XCTestCase {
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

	func testPlayerMoveIsAnnouncedBeforeTheAIStartsThinking() async {
		let (coordinator, speech, audio) = await makeGame()

		speech.emit(["queen to d five"], finished: true)
		await waitUntil { audio.spoken.last?.hasPrefix("You played") == true }

		check(audio.spoken.last?.hasPrefix("You played Queen to D 5") == true,
			  "\(audio.spoken)")
		check(coordinator.currentState == .speakingResponse(audio.spoken.last ?? ""))
		check(audio.spoken.contains { $0.contains("I play") } == false,
			  "AI move must wait for the player announcement: \(audio.spoken)")

		audio.finishSpeech()

		check(coordinator.currentState == .thinking)
		check(audio.spoken.contains { $0.contains("I play") } == false,
			  "AI move must not be mixed into the player announcement: \(audio.spoken)")
	}
}
