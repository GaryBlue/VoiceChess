import Foundation
import XCTest
@testable import VoiceBoard

@MainActor
final class GameSessionStoreTests: XCTestCase {
	private let checkpointKey = "voicechess.game.checkpoint.v1"
	private let startFEN = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"

	private func makeStore() -> (GameSessionStore, UserDefaults, String) {
		let suite = "VoiceBoard.SessionTests.\(UUID().uuidString)"
		let defaults = UserDefaults(suiteName: suite)!
		defaults.removePersistentDomain(forName: suite)
		return (GameSessionStore(defaults: defaults), defaults, suite)
	}

	private func chessSnapshot() -> SavedGameSnapshot {
		SavedGameSnapshot(
			mode: .standard,
			positionFEN: startFEN,
			undoPositionFENs: [],
			selectedGameChoice: .white,
			playerColor: .white,
			difficulty: .one,
			moveHistory: ["e2e4", "e7e5"],
			lastComputerAnnouncement: nil,
			lastMoveAnnouncement: "E seven five.",
			lastHintAnnouncement: nil,
			announcedDangerSquares: nil,
			puzzleID: nil,
			puzzleSolutionIndex: 0,
			puzzleSolved: false,
			usedPuzzleIDs: [],
			completedPuzzleIDs: ["mate-in-one"],
			gameOverMessage: nil
		)
	}

	func testCheckpointIsVersionedAndKindSafe() throws {
		let (store, defaults, suite) = makeStore()
		defer { defaults.removePersistentDomain(forName: suite) }

		store.saveCheckpoint(chessSnapshot())
		check(store.loadCheckpoint()?.positionFEN == startFEN)
		check(store.loadVoiceGameCheckpoint() == nil)

		let envelope = try XCTUnwrap(defaults.data(forKey: checkpointKey))
		let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: envelope) as? [String: Any])
		check(json["schemaVersion"] as? Int == 1)
		check(json["kind"] as? String == "chess")

		store.saveCheckpoint(SavedVoiceGameSnapshot(game: .checkers(CheckersGame()), history: ["ready"]))
		check(store.loadCheckpoint() == nil)
		check(store.loadVoiceGameCheckpoint()?.history == ["ready"])
	}

	func testLegacyCheckpointIsMigratedOnce() throws {
		let (store, defaults, suite) = makeStore()
		defer { defaults.removePersistentDomain(forName: suite) }

		defaults.set(try JSONEncoder().encode(chessSnapshot()), forKey: checkpointKey)
		check(store.loadCheckpoint()?.moveHistory == ["e2e4", "e7e5"])

		let migrated = try XCTUnwrap(defaults.data(forKey: checkpointKey))
		let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: migrated) as? [String: Any])
		check(json["schemaVersion"] as? Int == 1)
		check(json["kind"] as? String == "chess")
	}

	func testUnknownSchemaIsDiscarded() throws {
		let (store, defaults, suite) = makeStore()
		defer { defaults.removePersistentDomain(forName: suite) }

		struct Envelope: Codable {
			let schemaVersion: Int
			let kind: String
			let payload: Data
		}
		let future = Envelope(
			schemaVersion: 99,
			kind: "chess",
			payload: try JSONEncoder().encode(chessSnapshot())
		)
		defaults.set(try JSONEncoder().encode(future), forKey: checkpointKey)

		check(store.loadCheckpoint() == nil)
		check(defaults.data(forKey: checkpointKey) == nil)
	}

	func testCompletedPuzzleIDsPersist() {
		let (store, defaults, suite) = makeStore()
		defer { defaults.removePersistentDomain(forName: suite) }

		store.recordCompletedPuzzle("mate-in-two")
		store.recordCompletedPuzzle("mate-in-one")
		check(store.completedPuzzleIDs == ["mate-in-one", "mate-in-two"])
		check(GameSessionStore(defaults: defaults).completedPuzzleIDs == ["mate-in-one", "mate-in-two"])
	}
}
