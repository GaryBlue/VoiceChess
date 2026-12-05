import Foundation

/// Builds the SSML used to speak chess squares.
///
/// In a rapid sequence, a letter needs to be separated from the rank or some
/// names lose their vowel: "B1" can come out like "bwan". The letters are
/// voiced as lowercase so the voice does not announce "capital B", and the
/// letters that still collapse get `say-as interpret-as="characters"` plus a
/// short gap before the rank.
///
/// Inside a move sentence a plain letter can be swallowed by the rank: on the
/// current voice "Knight to A 1." is heard as "Knight to one". Wrapping just
/// the letter in `say-as interpret-as="characters"` keeps its full name
/// ("Knight to ay one") without a pause or a "capital" announcement.
///
/// Phoneme tags are deliberately not used: on the current voice a length mark
/// such as `iː` is voiced as an extra vowel ("bee-ee").
nonisolated enum ChessSpeechSquares {
	/// Every square on the board, in rank-major order.
	static let allSquares: [String] = (1...8).flatMap { rank in
		"abcdefgh".map { "\($0)\(rank)" }
	}

	/// Files whose vowel collapses when the letter is followed by a rank.
	private static let forcedLetters: Set<Character> = ["b", "d", "e", "f", "g", "h"]

	/// A short gap that stops the rank merging into a forced letter.
	private static let rankGap = "<break time=\"0.08s\"/>"

	private static func fileLetter(_ file: Character) -> (letter: Character, upper: String)? {
		let lowered = file.lowercased()
		guard lowered.count == 1, let letter = lowered.first else { return nil }
		return (letter, String(file).uppercased())
	}

	/// An SSML fragment that voices `file` as its full English letter name.
	static func letter(_ file: Character) -> String? {
		guard let (lower, _) = fileLetter(file),
			  "abcdefgh".contains(lower) else { return nil }
		if forcedLetters.contains(lower) {
			// Lowercase stops the voice announcing "capital B".
			return "<say-as interpret-as=\"characters\">\(lower)</say-as>"
		}
		return "<s>\(lower)</s>"
	}

	/// Renders `g4` as an SSML fragment for the rapid sequence sweep.
	static func square(_ notation: String) -> String? {
		guard notation.count == 2,
			  let file = notation.first,
			  let rank = notation.last,
			  "12345678".contains(rank),
			  let (lower, _) = fileLetter(file),
			  let letter = letter(file) else { return nil }
		let gap = forcedLetters.contains(lower) ? rankGap : ""
		return "\(letter)\(gap)\(rank)"
	}

	/// A complete SSML document that speaks each square in order.
	static func sequenceSpeech(_ squares: [String], pauseAfterSquare: Double = 0.3) -> String {
		let spoken = squares
			.compactMap { square($0) }
			.joined(separator: "<break time=\"\(pauseAfterSquare)s\"/>")
		return "<speak>\(spoken)</speak>"
	}

	/// A move sentence for `g4`, such as "Knight to G 4.".
	///
	/// The letter is wrapped in a lowercase `say-as` so it keeps its full
	/// vowel in connected speech. A lowercase letter does not trigger the
	/// "capital B" announcement, and the single space before the rank keeps
	/// the sentence flowing without a conspicuous pause.
	static func sentence(_ notation: String) -> String? {
		guard notation.count == 2,
			  let file = notation.first,
			  let rank = notation.last,
			  "12345678".contains(rank),
			  let (lower, _) = fileLetter(file),
			  "abcdefgh".contains(lower) else { return nil }
		return "Knight to <say-as interpret-as=\"characters\">\(lower)</say-as> \(rank)."
	}

	/// A complete SSML document that speaks each square inside a move sentence.
	static func sentenceSpeech(_ squares: [String]) -> String {
		let spoken = squares.compactMap { sentence($0) }.joined(separator: " ")
		return "<speak>\(spoken)</speak>"
	}
}
