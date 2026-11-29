import Foundation

nonisolated struct HangmanGame: Codable {
	enum Guess {
		case letter(String)
		case word(String)

		var text: String {
			switch self {
			case .letter(let letter): letter
			case .word(let word): word
			}
		}
	}

	enum Feedback {
		case correct, incorrect, repeated
	}

	private let answer: String
	// Checkpoints written before difficulty was introduced used six misses.
	private let savedDifficulty: VoiceGameDifficulty?
	private var guessedLetters: [String] = []
	private var guessedWords: [String] = []
	private(set) var misses = 0

	init(difficulty: VoiceGameDifficulty) {
		self.init(answer: Self.words.randomElement()!, difficulty: difficulty)
	}

	init(answer: String, difficulty: VoiceGameDifficulty = .normal) {
		self.answer = answer.uppercased()
		self.savedDifficulty = difficulty
	}

	private static let words: [String] = {
		let dictionary = Bundle.main.url(forResource: "hangman-words", withExtension: "txt")
			.map { playableWords(from: $0) } ?? []
		return dictionary.isEmpty
			? ["ANCHOR", "BAMBOO", "BUTTON", "CANYON", "DRAGON", "FLOWER", "MAGNET", "PEPPER", "ROCKET", "VELVET"]
			: dictionary
	}()

	static func playableWords(from dictionary: URL) -> [String] {
		guard let entries = try? String(contentsOf: dictionary, encoding: .utf8) else { return [] }
		return entries.split(whereSeparator: \.isNewline).compactMap { entry in
			guard (5...8).contains(entry.utf8.count),
				  entry.utf8.allSatisfy({ (97...122).contains($0) }) else { return nil }
			return entry.uppercased()
		}
	}

	static func allowedMisses(for difficulty: VoiceGameDifficulty) -> Int {
		switch difficulty {
		case .easy: 8
		case .normal: 6
		case .hard: 4
		}
	}

	var difficulty: VoiceGameDifficulty { savedDifficulty ?? .normal }
	var remaining: Int { Self.allowedMisses(for: difficulty) - misses }

	private var solved: Bool {
		guessedWords.contains(answer) || answer.allSatisfy { guessedLetters.contains(String($0)) }
	}

	private var visibleLetters: [String?] {
		answer.map { letter in
			let text = String(letter)
			return solved || guessedLetters.contains(text) ? text : nil
		}
	}

	var display: String {
		let pattern = visibleLetters.map { $0 ?? "_" }.joined(separator: " ")
		return "\(pattern)  ·  \(remaining) \(remaining == 1 ? "miss" : "misses") left"
	}

	var status: String {
		let pattern = visibleLetters.map { $0 ?? "blank" }.joined(separator: "; ")
		return "\(pattern)... \(remaining) \(remaining == 1 ? "miss" : "misses") left."
	}

	var introduction: String {
		"I picked a word with \(answer.count) letters. You can miss \(remaining) times. Say letter A, or guess word followed by your guess."
	}

	var result: String? {
		if solved { return "You win. The word was \(answer)." }
		if remaining == 0 { return "Out of guesses. The word was \(answer)." }
		return nil
	}

	mutating func guess(_ guess: Guess) -> Feedback {
		let correct: Bool
		switch guess {
		case .letter(let letter):
			guard !guessedLetters.contains(letter) else { return .repeated }
			guessedLetters.append(letter)
			correct = answer.contains(letter)
		case .word(let word):
			guard !guessedWords.contains(word) else { return .repeated }
			guessedWords.append(word)
			correct = word == answer
		}
		if !correct { misses += 1 }
		return correct ? .correct : .incorrect
	}
}
