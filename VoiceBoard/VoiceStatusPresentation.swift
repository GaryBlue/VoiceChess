import SwiftUI

/// Maps the coordinator's interaction state to a single, consistent visual
/// status. The app remains voice-first: this presentation is ambient context,
/// not a second control surface.
enum VoiceStatusPresentation {
	enum Tone: String, Equatable {
		case idle
		case listening
		case working
		case attention
		case complete
	}

	struct Content: Equatable {
		let title: String
		let detail: String
		let tone: Tone
		let symbol: String
	}

	static func content(for state: GameState, setupPrompt: String?) -> Content {
		if let setupPrompt, !setupPrompt.isEmpty {
			switch state {
			case .waitingForPlayer:
				return Content(
					title: "Set up your game",
					detail: setupPrompt,
					tone: .idle,
					symbol: "sparkles"
				)
			case .speakingResponse(let text) where text == setupPrompt:
				return Content(
					title: "Set up your game",
					detail: setupPrompt,
					tone: .idle,
					symbol: "sparkles"
				)
			default:
				break
			}
		}

		return switch state {
		case .waitingForPlayer:
			Content(
				title: "Ready when you are",
				detail: "Say a move, or say “help” for commands.",
				tone: .idle,
				symbol: "mic"
			)
		case .requestingPermission:
			Content(
				title: "Checking access",
				detail: "Allow microphone and speech access when prompted.",
				tone: .working,
				symbol: "mic.circle"
			)
		case .recoveringAudio:
			Content(
				title: "Reconnecting microphone",
				detail: "Give me a moment while I reset the audio session.",
				tone: .working,
				symbol: "waveform"
			)
		case .listening:
			Content(
				title: "Listening",
				detail: "Speak now. Pause when you finish.",
				tone: .listening,
				symbol: "waveform"
			)
		case .finishingRecognition:
			Content(
				title: "Finishing transcription",
				detail: "I’m checking what I heard.",
				tone: .working,
				symbol: "ellipsis.circle"
			)
		case .processingPlayerMove(let move):
			Content(
				title: "Checking move",
				detail: move.isEmpty ? "Reading the move you spoke." : "Parsed “\(move)”.",
				tone: .working,
				symbol: "checkmark.circle"
			)
		case .thinking:
			Content(
				title: "Thinking",
				detail: "Looking for a reply…",
				tone: .working,
				symbol: "hourglass"
			)
		case .moveRejected(let reason):
			Content(
				title: "Try that again",
				detail: reason.isEmpty ? "I didn’t catch a legal move." : reason,
				tone: .attention,
				symbol: "exclamationmark.triangle"
			)
		case .speakingResponse(let text):
			Content(
				title: "Speaking",
				detail: text.isEmpty ? "Announcing…" : text,
				tone: .idle,
				symbol: "speaker.wave.2"
			)
		case .gameOver(let result):
			Content(
				title: "Game over",
				detail: result.isEmpty ? "Say restart to play again." : result,
				tone: .complete,
				symbol: "trophy.fill"
			)
		}
	}
}

extension VoiceStatusPresentation.Tone {
	var color: Color {
		return switch self {
		case .idle: Color.secondary
		case .listening: Color.green
		case .working: Color.orange
		case .attention: Color.red
		case .complete: Color.accentColor
		}
	}
}
