nonisolated enum VoiceGameDifficulty: String, CaseIterable, Codable {
	case easy, normal, hard

	static func spokenChoice(from words: Set<String>) -> Self? {
		let choices = allCases.filter {
			words.contains($0.rawValue) || ($0 == .normal && !words.isDisjoint(with: ["medium", "standard"]))
		}
		return choices.count == 1 ? choices.first : nil
	}
}
