import XCTest
@testable import VoiceBoard

final class ChessSpeechSquaresTests: XCTestCase {
	func testLettersThatNeedItUseCharacterPronunciation() {
		check(ChessSpeechSquares.letter("B") == "<say-as interpret-as=\"characters\">b</say-as>")
		check(ChessSpeechSquares.letter("G") == "<say-as interpret-as=\"characters\">g</say-as>")
		check(ChessSpeechSquares.letter("z") == nil)
	}

	func testLettersThatSoundCorrectUseTheirOwnSentence() {
		check(ChessSpeechSquares.letter("a") == "<s>a</s>")
		check(ChessSpeechSquares.letter("C") == "<s>c</s>")
	}

	func testSquareSeparatesForcedLettersFromTheRank() {
		check(ChessSpeechSquares.square("g4")
			== "<say-as interpret-as=\"characters\">g</say-as><break time=\"0.08s\"/>4")
		check(ChessSpeechSquares.square("b1")
			== "<say-as interpret-as=\"characters\">b</say-as><break time=\"0.08s\"/>1")
		check(ChessSpeechSquares.square("a1") == "<s>a</s>1")
		check(ChessSpeechSquares.square("c2") == "<s>c</s>2")
	}

	func testInvalidNotationIsRejected() {
		check(ChessSpeechSquares.square("z4") == nil)
		check(ChessSpeechSquares.square("a9") == nil)
		check(ChessSpeechSquares.square("e2e4") == nil)
		check(ChessSpeechSquares.square("") == nil)
	}

	func testAllSquaresCoversTheWholeBoard() {
		check(ChessSpeechSquares.allSquares.count == 64)
		check(ChessSpeechSquares.allSquares.first == "a1")
		check(ChessSpeechSquares.allSquares.last == "h8")
		check(ChessSpeechSquares.allSquares.contains("a8"))
		check(ChessSpeechSquares.allSquares.contains("h1"))
	}

	func testSequenceIsAWellFormedSSMLDocumentWithEverySquare() {
		let speech = ChessSpeechSquares.sequenceSpeech(ChessSpeechSquares.allSquares)
		check(speech.hasPrefix("<speak>"))
		check(speech.hasSuffix("</speak>"))
		check(speech.components(separatedBy: "<break time=\"0.3s\"/>").count - 1 == 63)
		check(speech.contains("<s>a</s>1"))
		check(speech.contains("<s>c</s>1"))
		check(speech.contains("<say-as interpret-as=\"characters\">g</say-as><break time=\"0.08s\"/>7"))
		check(speech.contains("<say-as interpret-as=\"characters\">h</say-as><break time=\"0.08s\"/>8"))
		check(!speech.contains("capital"))
		check(!speech.contains("<phoneme"))
		check(!speech.contains("ː"))
	}

	func testSentenceKeepsSquaresInConnectedSpeech() {
		check(ChessSpeechSquares.sentence("g4")
			== "Knight to <say-as interpret-as=\"characters\">g</say-as> 4.")
		check(ChessSpeechSquares.sentence("b2")
			== "Knight to <say-as interpret-as=\"characters\">b</say-as> 2.")
		check(ChessSpeechSquares.sentence("a1")
			== "Knight to <say-as interpret-as=\"characters\">a</say-as> 1.")
		check(ChessSpeechSquares.sentence("C2")
			== "Knight to <say-as interpret-as=\"characters\">c</say-as> 2.")
		check(ChessSpeechSquares.sentence("z4") == nil)
		check(ChessSpeechSquares.sentence("a9") == nil)
	}

	func testSentenceSpeechUsesSentencesForEverySquare() {
		let speech = ChessSpeechSquares.sentenceSpeech(ChessSpeechSquares.allSquares)
		check(speech.hasPrefix("<speak>"))
		check(speech.hasSuffix("</speak>"))
		check(speech.components(separatedBy: "Knight to ").count - 1 == 64)
		check(speech.contains("Knight to <say-as interpret-as=\"characters\">a</say-as> 1."))
		check(speech.contains("Knight to <say-as interpret-as=\"characters\">h</say-as> 8."))
		check(!speech.contains("<break"))
		check(!speech.contains("capital"))
		check(!speech.contains("<phoneme"))
		check(!speech.contains("ː"))
	}
}
