import XCTest
@testable import VoiceBoard

@MainActor
final class ChessSpeechFormattingTests: XCTestCase {
	func testSquareIsSpokenAsUppercaseFileSpaceRank() {
		check(ChessSpeechFormatting.square("a4") == "A 4")
		check(ChessSpeechFormatting.square("E4") == "E 4")
		check(ChessSpeechFormatting.square("h8") == "H 8")
		check(ChessSpeechFormatting.square("A 4") == "A 4")
		check(ChessSpeechFormatting.square("e2e4") == "e2e4")
	}

	func testSynthesizerNormalizesEveryStandaloneSquare() {
		let text = "Knight from G1 to F3; pawn on e4, A4 and d7 plus e2e4."
		check(VoiceSynthesizer.spokenChessSquares(in: text)
			== "Knight from G 1 to F 3; pawn on E 4, A 4 and D 7 plus e2e4.")
	}

	func testSynthesizerBuildsSSMLThatSpellsEverySquare() {
		let ssml = VoiceSynthesizer.ssmlForSquares(in: "You played Knight from G1 to F3. The opponent plays Pawn to E4.")
		check(ssml?.hasPrefix("<speak>") == true)
		check(ssml?.hasSuffix("</speak>") == true)
		check(ssml?.contains("<say-as interpret-as=\"characters\">g</say-as> 1") == true)
		check(ssml?.contains("<say-as interpret-as=\"characters\">f</say-as> 3") == true)
		check(ssml?.contains("<say-as interpret-as=\"characters\">e</say-as> 4") == true)
		check(ssml?.contains("capital") != true)
		check(ssml?.contains("<break") != true)
	}

	func testSynthesizerLeavesTextWithoutSquaresOnThePlainPath() {
		check(VoiceSynthesizer.ssmlForSquares(in: "Your move.") == nil)
	}

	func testHintPhraseSpellsOutSquares() {
		let engine = ChessEngineManager()
		check(engine.spokenRepresentation(for: "Ng1f3") == "Knight from G 1 to F 3")
		check(engine.spokenRepresentation(for: "e4") == "Pawn to E 4")
	}

	func testIllegalMoveExplanationSpellsOutSquares() {
		let engine = ChessEngineManager()
		let explanation = engine.illegalMoveExplanation(for: "e7e5")
		check(explanation?.contains("E 7") == true, explanation ?? "no explanation")
		check(explanation?.contains("E7") != true, explanation ?? "no explanation")
	}
}
