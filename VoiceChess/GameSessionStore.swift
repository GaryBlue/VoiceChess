import Foundation
import ChessKit

enum SavedGameMode: String, Codable {
	case standard
	case puzzle
}

struct SavedGameSnapshot: Codable {
	let mode: SavedGameMode
	let positionFEN: String
	let undoPositionFENs: [String]
	let selectedGameChoice: GameChoice
	let playerColor: PlayerColorChoice
	let difficulty: ChessDifficulty
	let moveHistory: [String]
	let lastComputerAnnouncement: String?
	let lastMoveAnnouncement: String?
	let lastHintAnnouncement: String?
	let announcedDangerSquares: Set<Square>?
	let puzzleID: String?
	let puzzleSolutionIndex: Int
	let puzzleSolved: Bool
	let usedPuzzleIDs: [String]
	let completedPuzzleIDs: [String]
	let gameOverMessage: String?

	var isFinished: Bool { puzzleSolved || gameOverMessage != nil }
}

struct SavedVoiceGameSnapshot: Codable {
	let game: VoiceGame
	let history: [String]
}

final class GameSessionStore {
	static let shared = GameSessionStore()

	private let defaults = UserDefaults.standard
	private let checkpointKey = "voicechess.game.checkpoint.v1"
	private let completedPuzzlesKey = "voicechess.puzzles.completed.v1"

	private init() {}

	var completedPuzzleIDs: Set<String> {
		Set(defaults.stringArray(forKey: completedPuzzlesKey) ?? [])
	}

	func recordCompletedPuzzle(_ id: String) {
		var completed = completedPuzzleIDs
		completed.insert(id)
		saveCompletedPuzzleIDs(completed)
	}

	func saveCompletedPuzzleIDs(_ ids: Set<String>) {
		defaults.set(ids.sorted(), forKey: completedPuzzlesKey)
	}

	func saveCheckpoint(_ snapshot: some Encodable) {
		guard let data = try? JSONEncoder().encode(snapshot) else { return }
		defaults.set(data, forKey: checkpointKey)
	}

	func loadCheckpoint() -> SavedGameSnapshot? {
		guard let data = defaults.data(forKey: checkpointKey) else { return nil }
		return try? JSONDecoder().decode(SavedGameSnapshot.self, from: data)
	}

	func loadVoiceGameCheckpoint() -> SavedVoiceGameSnapshot? {
		guard let data = defaults.data(forKey: checkpointKey) else { return nil }
		return try? JSONDecoder().decode(SavedVoiceGameSnapshot.self, from: data)
	}

	func clearCheckpoint() {
		defaults.removeObject(forKey: checkpointKey)
	}
}
