import SwiftUI

struct ContentView: View {
	@Environment(\.scenePhase) private var scenePhase
	@StateObject private var coordinator = GameCoordinator()

	private var isListening: Bool {
		if case .listening = coordinator.currentState { return true }
		return false
	}

	var body: some View {
		VStack(spacing: 20) {
			Button("Settings", systemImage: "gearshape") { coordinator.openSettings() }
				.disabled(!coordinator.canOpenSettings)
				.frame(maxWidth: .infinity, alignment: .trailing)
			Text(coordinator.voiceGame?.choice.rawValue ?? "Voice Chess")
				.font(.largeTitle)
				.bold()
			if let game = coordinator.voiceGame {
				Text(game.display)
					.font(.headline.monospaced())
					.multilineTextAlignment(.center)
			}
			StatusCard(state: coordinator.currentState, setupPrompt: coordinator.gameStarted ? nil : coordinator.setupMessage)
			microphoneMeter
			transcriptDisplay
			if coordinator.gameStarted {
				commandsDisplay
				movesList
			}
		}
		.padding()
		.sheet(isPresented: Binding(get: { coordinator.settingsPresented }, set: {
			if !$0 { coordinator.closeSettings() }
		})) {
			NavigationStack {
				Form {
					Section {
						Toggle("Offline-only speech recognition", isOn: Binding(
							get: { coordinator.offlineOnly }, set: { coordinator.setOfflineOnly($0) }))
					} footer: {
						Text("When on, your voice stays on this device. Language models may need an initial download. If offline recognition is unavailable, the app will tell you instead of sending audio online. When off, fallback recognition may send audio to Apple.")
					}
					Section("Chess assist level") {
						Picker("Assist level", selection: Binding(get: { coordinator.assistLevel }, set: { coordinator.setAssistLevel($0) })) {
							ForEach(AssistSetting.allCases) { level in Text(level.title).tag(level) }
						}
						ForEach(AssistSetting.allCases) { level in
							VStack(alignment: .leading, spacing: 4) {
								Text(level.title).font(.headline)
								Text(level.explanation).font(.subheadline).foregroundStyle(.secondary)
							}
						}
						Text("Full and Some give at most one new danger warning per turn. A continuing threat is not repeated. This setting applies to chess and does not change the opponent's strength.")
							.font(.footnote).foregroundStyle(.secondary)
					}
					Section("Voice controls") {
						Text("Say ‘assist auto’, ‘assist full’, ‘assist some’, ‘assist none’, or ‘assist help’. You can also say ‘offline only on/off’ or ‘back to game’.")
						StatusCard(state: coordinator.currentState, setupPrompt: nil)
						transcriptDisplay
					}
				}
				.navigationTitle("Settings")
				.toolbar {
					ToolbarItem(placement: .confirmationAction) {
						Button("Done") { coordinator.closeSettings() }
					}
				}
			}
		}
		.task {
			coordinator.beginVoiceSetup()
		}
		.onChange(of: scenePhase) { _, phase in
			switch phase {
			case .background:
				coordinator.stopForBackground()
			case .active:
				coordinator.resumeAfterForeground()
			default:
				break
			}
		}
	}

	private var commandsDisplay: some View {
		let txt = if let game = coordinator.voiceGame {
			game.instructions + "\nSay help, repeat, restart, or settings."
		} else {
			"Speak a move\nWhen promoting add 'promote to' followed by\n   queen, rook, bishop or knight (queen is default)\n" +
			"Commands:\n" +
			" • help - announce command help\n" +
			" • settings - change speech recognition and chess assistance\n" +
			" • hint - get a move suggestion\n" +
			" • repeat - hear the current hint or last move again\n" +
			" • undo - undo the last pair of moves\n" +
			" • call out the board, tell me rank four, or show me the moves\n" +
			" • call out the last three moves\n" +
			" • tell me where the black bishops are - locate pieces by colour and type\n" +
			" • revert to move N - ask before discarding moves after N\n" +
			" • restart - choose play again, new game type, or back to game\n"
		}
		return Text(txt).font(.caption2).multilineTextAlignment(.leading).foregroundStyle(.secondary)
	}

	private var movesList: some View {
		VStack(alignment: .leading, spacing: 2) {
			Text(coordinator.voiceGame?.choice == .hangman ? "Guesses" : "Moves")
				.font(.caption)
				.foregroundStyle(.secondary)
			ScrollView {
				VStack(alignment: .leading, spacing: 0) {
					if coordinator.moveHistory.isEmpty {
						Text(coordinator.voiceGame?.choice == .hangman ? "No guesses yet" : "No moves yet")
							.foregroundStyle(.secondary)
					} else {
						ForEach(Array(coordinator.moveHistory.enumerated()), id: \.offset) { _, entry in
							Text(entry)
								.font(.caption)
								.frame(maxWidth: .infinity, alignment: .leading)
						}
					}
				}
			}
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
		.opacity(coordinator.moveHistory.isEmpty ? 0.35 : 1)
	}

	private var microphoneMeter: some View {
		ProgressView(value: isListening ? coordinator.inputLevel : 0) {
			VStack(spacing: 2) {
				Text(coordinator.microphoneName)
				if let recognizer = coordinator.recognitionBackendName {
					Text(recognizer)
						.font(.caption)
						.foregroundStyle(.secondary)
				}
			}
		}
		.progressViewStyle(CenteredMicrophoneProgressStyle())
		.accessibilityLabel(["Microphone input level", coordinator.microphoneName, coordinator.recognitionBackendName]
			.compactMap { $0 }.joined(separator: ", "))
		.opacity(isListening ? 1 : 0.35)
		.frame(minHeight: 24)
	}

	private var transcriptDisplay: some View {
		Text(coordinator.transcript.isEmpty ? "Heard: —" : "Heard: \(coordinator.transcript)")
			.multilineTextAlignment(.center)
			.foregroundStyle(coordinator.transcript.isEmpty ? .secondary : .primary)
			.opacity(coordinator.transcript.isEmpty ? 0.45 : 1)
			.frame(maxWidth: .infinity, minHeight: 36)
	}
}

private struct CenteredMicrophoneProgressStyle: ProgressViewStyle {
	func makeBody(configuration: Configuration) -> some View {
		VStack(spacing: 6) {
			configuration.label
				.font(.subheadline)
				.multilineTextAlignment(.center)
				.frame(maxWidth: .infinity)
			GeometryReader { geometry in
				ZStack {
					Capsule().fill(.quaternary)
					Capsule()
						.fill(.tint)
						.frame(width: geometry.size.width * (configuration.fractionCompleted ?? 0))
				}
			}
			.frame(height: 4)
		}
	}
}

struct StatusCard: View {
	let state: GameState
	let setupPrompt: String?

	var body: some View {
		VStack(spacing: 8) {
			if let setupPrompt, !setupPrompt.isEmpty {
				Text(setupPrompt)
					.font(.headline)
					.fixedSize(horizontal: false, vertical: true)
			}
			status
				.lineLimit(3)
		}
		.multilineTextAlignment(.center)
		.frame(maxWidth: .infinity)
		.frame(height: setupPrompt == nil ? 72 : nil)
	}

	@ViewBuilder
	private var status: some View {
		Group {
			switch state {
			case .waitingForPlayer where setupPrompt != nil:
				EmptyView()
			case .waitingForPlayer:
				Text("Your turn. Speak a move or say a command.")
			case .recoveringAudio:
				Text("Resetting microphone…")
			case .requestingPermission:
				Text("Checking microphone and speech access…")
			case .listening:
				Text("Listening…")
					.foregroundColor(.red)
			case .finishingRecognition:
				Text("Finishing transcription…")
			case .processingPlayerMove(let move):
				Text("Parsed: \(move)")
			case .thinking:
				Text("Thinking…")
					.foregroundColor(.orange)
			case .moveRejected(let reason):
				Text(reason)
					.foregroundColor(.red)
			case .speakingResponse(let text) where text == setupPrompt:
				EmptyView()
			case .speakingResponse(let text):
				Text(text)
					.foregroundColor(.blue)
			case .gameOver(let result):
				Text("Game Over: \(result)")
			}
		}
	}
}
