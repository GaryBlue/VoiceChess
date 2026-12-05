import Foundation

/// Speaks chess coordinates as "A 4". Some voices pronounce "a 4" and "A4"
/// unintelligibly, so every spoken message goes through this helper.
/// `ChessSpeechSquares` builds the SSML form used when a file letter must be
/// unmistakable.
nonisolated enum ChessSpeechFormatting {
	static func square(_ notation: String) -> String {
		guard notation.count == 2,
			  let file = notation.first,
			  let rank = notation.last,
			  "abcdefgh".contains(file.lowercased()),
			  "12345678".contains(rank) else { return notation }
		return "\(String(file).uppercased()) \(rank)"
	}
}
