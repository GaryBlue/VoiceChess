/// A single observed state transition. Transitions are recorded for diagnostics
/// even when they violate the expected flow; the coordinator keeps applying
/// them so the policy cannot change runtime behavior while it is being refined.
nonisolated struct GameStateTransition: Equatable, Sendable {
	let from: GameState
	let to: GameState
}

/// Owns the coordinator's explicit interaction state and keeps a bounded
/// transition history for diagnostics and tests. Effects stay in the
/// coordinator; this type deliberately models only state, not side effects.
nonisolated struct GameStateMachine {
	private(set) var current: GameState = .waitingForPlayer
	private(set) var history: [GameState] = [.waitingForPlayer]
	private(set) var invalidTransitions: [GameStateTransition] = []

	private static let historyLimit = 64
	private static let invalidHistoryLimit = 32

	mutating func transition(to next: GameState) {
		guard current != next else { return }
		let transition = GameStateTransition(from: current, to: next)
		if !Self.isAllowed(transition) {
			invalidTransitions.append(transition)
			if invalidTransitions.count > Self.invalidHistoryLimit {
				invalidTransitions.removeFirst(invalidTransitions.count - Self.invalidHistoryLimit)
			}
		}
		current = next
		history.append(next)
		if history.count > Self.historyLimit {
			history.removeFirst(history.count - Self.historyLimit)
		}
	}

	static func isAllowed(_ transition: GameStateTransition) -> Bool {
		isAllowed(from: transition.from, to: transition.to)
	}

	static func isAllowed(from source: GameState, to destination: GameState) -> Bool {
		switch source {
		case .gameOver:
			// A finished game must return to idle before another capture or turn begins.
			switch destination {
			case .requestingPermission, .recoveringAudio, .listening, .finishingRecognition,
				 .processingPlayerMove, .thinking: return false
			default: return true
			}
		case .thinking:
			// Engine work resolves to speech, a rejection, game over, or idle state.
			switch destination {
			case .requestingPermission, .recoveringAudio, .listening, .finishingRecognition: return false
			default: return true
			}
		case .requestingPermission, .recoveringAudio:
			// Audio acquisition resolves before a move can be processed.
			switch destination {
			case .processingPlayerMove, .thinking, .finishingRecognition: return false
			default: return true
			}
		default:
			return true
		}
	}
}
