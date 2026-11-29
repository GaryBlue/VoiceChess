import XCTest
@testable import VoiceChess

@MainActor
final class VoiceStatusPresentationTests: XCTestCase {
	func testSetupPromptDoesNotDuplicateSpokenPrompt() {
		let prompt = "Choose a game."
		let content = VoiceStatusPresentation.content(for: .speakingResponse(prompt), setupPrompt: prompt)

		check(content.title == "Set up your game")
		check(content.detail == prompt)
		check(content.tone == .idle)
	}

	func testStatesMapToDistinctVisualTones() {
		check(VoiceStatusPresentation.content(for: .listening, setupPrompt: nil).tone == .listening)
		check(VoiceStatusPresentation.content(for: .thinking, setupPrompt: nil).tone == .working)
		check(VoiceStatusPresentation.content(for: .moveRejected(reason: "Illegal move."), setupPrompt: nil).tone == .attention)
		check(VoiceStatusPresentation.content(for: .gameOver("Checkmate."), setupPrompt: nil).tone == .complete)
	}

	func testIdleStateOffersVoiceFirstGuidance() {
		let content = VoiceStatusPresentation.content(for: .waitingForPlayer, setupPrompt: nil)

		check(content.detail.localizedCaseInsensitiveContains("help"))
		check(content.symbol == "mic")
	}
}
