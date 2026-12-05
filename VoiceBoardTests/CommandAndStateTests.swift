import XCTest
@testable import VoiceBoard

final class CommandAndStateTests: XCTestCase {
	func testNormalizationAndPhrasePredicates() {
		check(VoiceCommandClassifier.normalizedCommand("  WHAT'S   the, SCORE?! ") == "what s the score")
		check(VoiceCommandClassifier.isHelpCommand("List commands."))
		check(VoiceCommandClassifier.isNewGameCommand("start a new game"))
		check(VoiceCommandClassifier.isPuzzleStartCommand("mate in two"))
		check(VoiceCommandClassifier.isCancelPuzzleCommand("quit puzzle"))
		check(VoiceCommandClassifier.isNextPuzzleCommand("another puzzle"))
		check(VoiceCommandClassifier.isRepeatCommand("say again"))
		check(VoiceCommandClassifier.isHintCommand("suggest a move"))
		check(VoiceCommandClassifier.isUndoCommand("take that back"))
		check(!VoiceCommandClassifier.isUndoCommand("show me the moves"))
	}

	@MainActor func testFuzzyGlobalCommandsAreConstrainedToDistinctivePhrases() {
		let matcher = SpokenMoveMatcher(dictionaryURL: repositoryFile("VoiceBoard", "Resources", "cmudict.txt"))

		check(VoiceCommandClassifier.fuzzyGlobalCommand("open setting", matcher: matcher) == .settings)
		check(VoiceCommandClassifier.fuzzyGlobalCommand("say that again please", matcher: matcher) == .repeatLast)
		check(VoiceCommandClassifier.fuzzyGlobalCommand("start a nu game", matcher: matcher) == .newGame)
		check(VoiceCommandClassifier.fuzzyGlobalCommand("pawn to e four", matcher: matcher) == nil)
		check(VoiceCommandClassifier.fuzzyGlobalCommand("undo", matcher: matcher) == nil)
		check(VoiceCommandClassifier.fuzzyGlobalCommand("open settings", matcher: matcher) == nil)
		// "under" is a common mishearing of the one-word undo command.
		check(VoiceCommandClassifier.fuzzyGlobalCommand("under", matcher: matcher) == .undo)
		check(VoiceCommandClassifier.fuzzyGlobalCommand("undue", matcher: matcher) == .undo)
		// Short ordinary words must not borrow a command's other phrases.
		check(VoiceCommandClassifier.fuzzyGlobalCommand("game", matcher: matcher) == nil)
		check(VoiceCommandClassifier.fuzzyGlobalCommand("and", matcher: matcher) == nil)
	}

	func testThemeCommands() {
		check(VoiceCommandClassifier.theme("theme dark") == .dark)
		check(VoiceCommandClassifier.theme("light theme") == .light)
		check(VoiceCommandClassifier.theme("appearance auto") == .auto)
		check(VoiceCommandClassifier.isThemeHelpCommand("theme help"))
		check(VoiceCommandClassifier.theme("theme help") == nil)
	}

	func testPronunciationCommands() {
		check(VoiceCommandClassifier.pronunciation("pronunciation automatic") == .automatic)
		check(VoiceCommandClassifier.pronunciation("pronounce american") == .american)
		check(VoiceCommandClassifier.pronunciation("british pronunciation") == .british)
		check(VoiceCommandClassifier.isPronunciationHelpCommand("pronunciation help"))
		check(VoiceCommandClassifier.pronunciation("pronunciation help") == nil)
		check(VoiceCommandClassifier.pronunciation("auto") == nil)
	}

	func testHesitationMarkerAndLengthLimits() {
		check(VoiceCommandClassifier.withoutHesitationMarker("#hm pawn to E4") == "pawn to E4")
		check(!VoiceCommandClassifier.isOverlongUtterance("pawn to E four", isCrossword: false))
		check(VoiceCommandClassifier.isOverlongUtterance(String(repeating: "word ", count: 15), isCrossword: false))
		check(!VoiceCommandClassifier.isOverlongUtterance(String(repeating: "word ", count: 15), isCrossword: true))
	}

	func testStateMachineRecordsTransitionsAndBoundsHistory() {
		var machine = GameStateMachine()
		machine.transition(to: .listening)
		machine.transition(to: .listening)
		machine.transition(to: .processingPlayerMove("e2e4"))

		check(machine.current == .processingPlayerMove("e2e4"))
		check(machine.history == [.waitingForPlayer, .listening, .processingPlayerMove("e2e4")])

		for index in 0..<70 {
			machine.transition(to: .speakingResponse("\(index)"))
		}
		check(machine.history.count == 64)
		check(machine.history.last == .speakingResponse("69"))
	}

	func testStateMachineFlagsUnexpectedTransitionsWithoutBlockingThem() {
		var machine = GameStateMachine()
		machine.transition(to: .thinking)
		machine.transition(to: .listening)

		check(machine.current == .listening)
		check(machine.invalidTransitions == [GameStateTransition(from: .thinking, to: .listening)])
		check(GameStateMachine.isAllowed(from: .gameOver("Checkmate."), to: .waitingForPlayer))
		check(!GameStateMachine.isAllowed(from: .gameOver("Checkmate."), to: .processingPlayerMove("e2e4")))
	}
}
