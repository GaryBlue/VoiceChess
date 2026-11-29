import Foundation
import ChessKit
import os

nonisolated enum SavedGameMode: String, Codable {
	case standard
	case puzzle
}

nonisolated struct SavedGameSnapshot: Codable {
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

nonisolated struct SavedVoiceGameSnapshot: Codable {
	let game: VoiceGame
	let history: [String]
}

private enum CheckpointKind: String, Codable {
	case chess
	case voiceGame
}

/// Versioned wrapper so an old checkpoint cannot be decoded as the wrong game
/// type, and so schema changes can be handled explicitly instead of silently
/// discarding the saved session.
private struct CheckpointEnvelope: Codable {
	let schemaVersion: Int
	let kind: CheckpointKind
	let payload: Data
}

final class GameSessionStore {
	static let shared = GameSessionStore()

	private static let schemaVersion = 1
	private let defaults: UserDefaults
	private let checkpointKey = "voicechess.game.checkpoint.v1"
	private let completedPuzzlesKey = "voicechess.puzzles.completed.v1"

	init(defaults: UserDefaults = .standard) { self.defaults = defaults }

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

	func saveCheckpoint(_ snapshot: SavedGameSnapshot) {
		save(snapshot, kind: .chess)
	}

	func saveCheckpoint(_ snapshot: SavedVoiceGameSnapshot) {
		save(snapshot, kind: .voiceGame)
	}

	func loadCheckpoint() -> SavedGameSnapshot? {
		load(.chess)
	}

	func loadVoiceGameCheckpoint() -> SavedVoiceGameSnapshot? {
		load(.voiceGame)
	}

	func clearCheckpoint() {
		defaults.removeObject(forKey: checkpointKey)
	}

	private func save(_ payload: some Encodable, kind: CheckpointKind) {
		do {
			let payloadData = try JSONEncoder().encode(payload)
			let envelope = CheckpointEnvelope(schemaVersion: Self.schemaVersion, kind: kind, payload: payloadData)
			defaults.set(try JSONEncoder().encode(envelope), forKey: checkpointKey)
		} catch {
			VoiceChessLog.session.error("Failed to save \(kind.rawValue, privacy: .public) checkpoint: \(error.localizedDescription, privacy: .public)")
		}
	}

	private func load<T: Codable>(_ kind: CheckpointKind) -> T? {
		guard let data = defaults.data(forKey: checkpointKey) else { return nil }
		do {
			let envelope = try JSONDecoder().decode(CheckpointEnvelope.self, from: data)
			guard envelope.schemaVersion == Self.schemaVersion else {
				VoiceChessLog.session.notice("Discarding checkpoint schema \(envelope.schemaVersion, privacy: .public); app expects \(Self.schemaVersion, privacy: .public)")
				defaults.removeObject(forKey: checkpointKey)
				return nil
			}
			guard envelope.kind == kind else { return nil }
			return try JSONDecoder().decode(T.self, from: envelope.payload)
		} catch {
			// Checkpoints written before the envelope need a one-time migration.
			if let legacy = try? JSONDecoder().decode(T.self, from: data) {
				VoiceChessLog.session.info("Migrating legacy \(kind.rawValue, privacy: .public) checkpoint")
				save(legacy, kind: kind)
				return legacy
			}
			VoiceChessLog.session.error("Failed to load \(kind.rawValue, privacy: .public) checkpoint: \(error.localizedDescription, privacy: .public)")
			defaults.removeObject(forKey: checkpointKey)
			return nil
		}
	}
}
