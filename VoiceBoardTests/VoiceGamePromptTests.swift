import XCTest
@testable import VoiceBoard

@MainActor
final class VoiceGamePromptTests: XCTestCase {
	private func makeGame(
		_ game: VoiceGame,
		history: [String] = []
	) async -> (GameCoordinator, FakeSpeechService, FakeAudioOutput) {
		let speech = FakeSpeechService()
		let audio = FakeAudioOutput()
		let store = InMemorySessionStore()
		store.voiceCheckpoint = SavedVoiceGameSnapshot(game: game, history: history)
		let coordinator = GameCoordinator(
			speechManager: speech,
			synthesizer: audio,
			sessionStore: store,
			settings: FakeSettings()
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

	private func finishAnnouncement(
		_ coordinator: GameCoordinator,
		_ speech: FakeSpeechService,
		_ audio: FakeAudioOutput
	) async {
		audio.finishSpeech()
		await waitUntil { coordinator.currentState == .listening }
	}

	func testConnectFourSilenceResumesWithoutSpeaking() async {
		let (coordinator, speech, audio) = await makeGame(.connectFour(ConnectFourGame()))
		let spokenBefore = audio.spoken.count

		speech.emit([], finished: true)
		await waitUntil { coordinator.currentState == .listening }

		check(audio.spoken.count == spokenBefore, "\(audio.spoken)")
		check(speech.startCalls.count >= 2)
	}

	func testConnectFourShortNoiseResumesWithoutSpeaking() async {
		let (coordinator, speech, audio) = await makeGame(.connectFour(ConnectFourGame()))
		let spokenBefore = audio.spoken.count

		speech.emit(["um"], finished: true)
		await waitUntil { coordinator.currentState == .listening }

		check(audio.spoken.count == spokenBefore, "\(audio.spoken)")
	}

	func testConnectFourUnrecognizedSpeechUsesBriefReminder() async {
		let (coordinator, speech, audio) = await makeGame(.connectFour(ConnectFourGame()))

		speech.emit(["mumble mumble"], finished: true)
		await waitUntil { audio.spoken.last != nil }

		check(audio.spoken.last == "Say column one through column seven.")
		await finishAnnouncement(coordinator, speech, audio)

		speech.emit(["help"], finished: true)
		await waitUntil { audio.spoken.last?.contains("show me the board") == true }

		check(audio.spoken.last?.contains("Say column one through column seven. Say show me the board") == true)
	}

	func testConnectFourValidColumnStillPlays() async {
		let (coordinator, speech, audio) = await makeGame(.connectFour(ConnectFourGame()))

		speech.emit(["column four"], finished: true)
		await waitUntil { audio.spoken.last?.hasPrefix("You played column 4") == true }

		check(audio.spoken.last?.hasPrefix("You played column 4") == true, "\(audio.spoken)")
		check(audio.spoken.last?.contains("I play column") == true, "\(audio.spoken)")
	}

	func testHangmanSilenceResumesWithoutSpeaking() async {
		let (coordinator, speech, audio) = await makeGame(.hangman(HangmanGame(answer: "APPLE")))
		let spokenBefore = audio.spoken.count

		speech.emit([], finished: true)
		await waitUntil { coordinator.currentState == .listening }

		check(audio.spoken.count == spokenBefore, "\(audio.spoken)")
	}

	func testHangmanUnrecognizedSpeechUsesBriefReminder() async {
		let (coordinator, speech, audio) = await makeGame(.hangman(HangmanGame(answer: "APPLE")))

		speech.emit(["mumble mumble"], finished: true)
		await waitUntil { audio.spoken.last != nil }

		check(audio.spoken.last == "Say letter A, or guess word apple.")
	}

	func testHangmanValidLetterStillPlays() async {
		let (coordinator, speech, audio) = await makeGame(.hangman(HangmanGame(answer: "APPLE")))

		speech.emit(["letter A"], finished: true)
		await waitUntil { audio.spoken.last?.hasPrefix("Yes, A is in my word") == true }

		check(audio.spoken.last?.hasPrefix("Yes, A is in my word") == true, "\(audio.spoken)")
	}
}
