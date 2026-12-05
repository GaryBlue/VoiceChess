import XCTest
@testable import VoiceBoard

@MainActor
final class VoiceFeatureTests: XCTestCase {
	private func makeCoordinator()
		-> (GameCoordinator, FakeSpeechService, FakeAudioOutput, FakeSettings) {
		let speech = FakeSpeechService()
		let audio = FakeAudioOutput()
		let settings = FakeSettings()
		let coordinator = GameCoordinator(
			speechManager: speech,
			synthesizer: audio,
			sessionStore: InMemorySessionStore(),
			settings: settings
		)
		return (coordinator, speech, audio, settings)
	}

	func testCatalogListsInstalledVoicesAndCurrentLocaleVoices() {
		check(!VoiceCatalog.allVoices.isEmpty)
		check(!VoiceCatalog.currentLocaleVoices.isEmpty)
		check(VoiceCatalog.allVoices.count >= VoiceCatalog.currentLocaleVoices.count)
		check(VoiceCatalog.currentLocaleVoices.allSatisfy { $0.language == VoiceCatalog.currentLanguage })
		check(VoiceCatalog.allVoices.contains(VoiceCatalog.currentLocaleVoices[0]))
	}

	func testSampleSpeechNamesTheVoiceAndSpellsTheSquare() {
		guard let voice = VoiceCatalog.currentLocaleVoices.first else { return }
		let sample = VoiceCatalog.sampleSpeech(for: voice)
		check(sample.hasPrefix("<speak>"))
		check(sample.hasSuffix("</speak>"))
		check(sample.contains("This is \(voice.name), queen to"))
		check(sample.contains("<say-as interpret-as=\"characters\">e</say-as> 2."))
		check(!sample.contains("capital"))
		check(!sample.contains("<break"))
	}

	func testVoiceNameResolutionAcceptsExactAndPartialNames() {
		let options = VoiceCatalog.allVoices
		guard let voice = VoiceCatalog.currentLocaleVoices.last else { return }
		check(VoiceCatalog.resolve(voice.displayName, among: options)?.identifier == voice.identifier)
		check(VoiceCatalog.resolve(voice.name, among: options)?.identifier == voice.identifier)
		if let firstWord = voice.name.split(separator: " ").first {
			let resolved = VoiceCatalog.resolve(String(firstWord), among: options)
			check(resolved?.name.lowercased().contains(firstWord.lowercased()) == true)
		}
	}

	func testClassifierRecognizesListAndChangeCommands() {
		check(VoiceCommandClassifier.isListVoicesCommand("list voices"))
		check(VoiceCommandClassifier.isListVoicesCommand("voice list"))
		check(VoiceCommandClassifier.isListAllVoicesCommand("list all voices"))
		check(VoiceCommandClassifier.isListAllVoicesCommand("show every voice"))
		check(VoiceCommandClassifier.isListVoicesCommand("list the voices"))
		check(!VoiceCommandClassifier.isChangeVoiceCommand("list voices"))
		check(!VoiceCommandClassifier.isChangeVoiceCommand("voice options"))
		check(VoiceCommandClassifier.voiceChangeName("change voice to kate") == "kate")
		check(VoiceCommandClassifier.voiceChangeName("change the voice to kate") == "kate")
		check(VoiceCommandClassifier.voiceChangeName("use voice daniel") == "daniel")
		check(VoiceCommandClassifier.isChangeVoiceCommand("change voice"))
		check(VoiceCommandClassifier.isChangeVoiceCommand("change voice to"))
		check(VoiceCommandClassifier.isChangeVoiceCommand("next voice"))
	}

	func testListVoicesAuditionsEveryCurrentLocaleVoiceInItsOwnVoice() {
		let (coordinator, speech, audio, _) = makeCoordinator()
		coordinator.currentState = .listening
		let voices = VoiceCatalog.currentLocaleVoices

		coordinator.listVoices(.currentLocale)

		check(speech.stopCount == 1)
		check(audio.stopCount >= 1)
		check(coordinator.currentState == .speakingResponse("Listing voices."))
		check(audio.voiceSpoken.count == 1)
		check(audio.voiceSpoken.first?.identifier == voices[0].identifier)
		check(audio.voiceSpoken.first?.text.contains("queen to") == true)

		for _ in 1..<voices.count { audio.finishSpeech() }
		check(audio.voiceSpoken.count == voices.count)
		check(audio.voiceSpoken.last?.identifier == voices.last?.identifier)
	}

	func testListAllVoicesOffersTheAllVoicesOption() {
		let (coordinator, _, audio, _) = makeCoordinator()

		coordinator.listVoices(.all)

		check(audio.voiceSpoken.count == 1)
		check(audio.voiceSpoken.first?.identifier == VoiceCatalog.allVoices.first?.identifier)
		check(VoiceCatalog.allVoices.count > VoiceCatalog.currentLocaleVoices.count)
	}

	func testChangeVoiceByNameIsPersistedAndAppliedToSpeech() {
		let (coordinator, _, audio, settings) = makeCoordinator()
		guard let voice = VoiceCatalog.currentLocaleVoices.last else { return }

		coordinator.changeVoice(to: voice.name)

		check(settings.voiceIdentifier == voice.identifier)
		check(coordinator.selectedVoiceIdentifier == voice.identifier)
		check(audio.selectedVoiceIdentifier == voice.identifier)
		check(audio.spoken.last?.contains(voice.displayName) == true)
	}

	func testChangeVoiceCyclesAndAutomaticRestoresTheSystemVoice() {
		let (coordinator, _, audio, settings) = makeCoordinator()
		let voices = VoiceCatalog.currentLocaleVoices
		guard voices.count > 1 else { return }

		coordinator.changeVoice(to: nil)
		check(coordinator.selectedVoiceIdentifier == voices[0].identifier)

		coordinator.changeVoice(to: nil)
		check(coordinator.selectedVoiceIdentifier == voices[1].identifier)

		coordinator.setVoice(identifier: voices.last?.identifier)
		coordinator.changeVoice(to: nil)
		check(coordinator.selectedVoiceIdentifier == voices[0].identifier)

		coordinator.setVoice(identifier: nil)
		check(settings.voiceIdentifier == nil)
		check(coordinator.selectedVoiceIdentifier == nil)
		check(audio.selectedVoiceIdentifier == nil)
	}

	func testVoiceCommandsWorkWhileSettingsArePresented() {
		let (coordinator, _, audio, _) = makeCoordinator()
		coordinator.openSettings()
		coordinator.currentState = .listening
		coordinator.transcript = "voice options"

		coordinator.confirmPlayerMove()

		check(coordinator.currentState == .speakingResponse("Listing voices."))
		check(audio.voiceSpoken.first?.identifier == VoiceCatalog.currentLocaleVoices.first?.identifier)
	}

	func testSpokenVoiceCommandsAreRoutedThroughCoordinator() {
		let (coordinator, _, audio, settings) = makeCoordinator()
		guard let voice = VoiceCatalog.currentLocaleVoices.last else { return }
		coordinator.currentState = .listening
		coordinator.transcript = "change voice to \(voice.name)"

		coordinator.confirmPlayerMove()

		check(settings.voiceIdentifier == voice.identifier)
		check(audio.selectedVoiceIdentifier == voice.identifier)

		coordinator.currentState = .listening
		coordinator.transcript = "list all voices"
		coordinator.confirmPlayerMove()
		check(audio.voiceSpoken.last?.identifier == VoiceCatalog.allVoices.first?.identifier)
	}
}
