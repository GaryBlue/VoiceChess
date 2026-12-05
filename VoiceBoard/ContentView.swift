import SwiftUI

private enum VoiceCardLayout {
	static let statusHeight: CGFloat = 150
	static let microphoneHeight: CGFloat = 104
	static let transcriptHeight: CGFloat = 112
}

struct ContentView: View {
	@Environment(\.scenePhase) private var scenePhase
	@StateObject private var coordinator = GameCoordinator()

	private var gameType: String {
		coordinator.voiceGame?.choice.rawValue ?? "Chess"
	}

	private var titleView: some View {
		HStack(alignment: .firstTextBaseline, spacing: 6) {
			Text("VoiceBoard")
				.font(.headline.weight(.semibold))
			Text("·")
				.font(.headline)
				.foregroundStyle(.tertiary)
			Text(gameType)
				.font(.subheadline)
				.foregroundStyle(.secondary)
		}
		.lineLimit(1)
		.minimumScaleFactor(0.85)
		.accessibilityElement(children: .combine)
		.accessibilityLabel("VoiceBoard, \(gameType)")
	}

	private var isListening: Bool {
		if case .listening = coordinator.currentState { return true }
		return false
	}

	private var settingsBinding: Binding<Bool> {
		Binding(
			get: { coordinator.settingsPresented },
			set: { presented in
				if !presented { coordinator.closeSettings() }
			}
		)
	}

	private var permissionAlertBinding: Binding<Bool> {
		Binding(get: { coordinator.permissionIssue != nil }, set: { _ in })
	}

	var body: some View {
		NavigationStack {
			ScrollView {
				VStack(spacing: 18) {
					StatusCard(
						state: coordinator.currentState,
						setupPrompt: coordinator.permissionIssue?.explanation
							?? (coordinator.gameStarted ? nil : coordinator.setupMessage)
					)
					sessionCard
					microphoneCard
					transcriptCard
					if coordinator.gameStarted {
						historyCard
					}
					commandsCard
				}
				.padding(20)
				.frame(maxWidth: 880)
				.frame(maxWidth: .infinity, alignment: .top)
			}
			.background(VoiceBackground())
#if os(iOS)
			.navigationTitle("")
			.navigationBarTitleDisplayMode(.inline)
#endif
			.toolbar {
#if os(macOS)
				ToolbarItem(placement: .navigation) {
					titleView
				}
#else
				ToolbarItem(placement: .title) {
					titleView
						.frame(maxWidth: .infinity, alignment: .leading)
				}
#endif
#if DEBUG
				ToolbarItem(placement: .primaryAction) {
					Button {
						coordinator.debugSpeakChessSquares()
					} label: {
						Label("Speak chess squares", systemImage: "speaker.wave.2")
					}
					.help("Speak every chess square with full letter names")
				}
				ToolbarItem(placement: .primaryAction) {
					Button {
						coordinator.debugSpeakChessSquareSentences()
					} label: {
						Label("Speak chess squares in sentences", systemImage: "text.bubble")
					}
					.help("Speak every chess square inside a move sentence")
				}
				ToolbarItem(placement: .primaryAction) {
					Button {
						coordinator.replayLastRecording()
					} label: {
						Label("Replay last recording", systemImage: "play.circle")
					}
					.disabled(!coordinator.canReplayLastRecording)
					.help("Replay the last microphone recording")
				}
				ToolbarItem(placement: .primaryAction) {
					Button {
						coordinator.listVoices(.currentLocale)
					} label: {
						Label("List voices", systemImage: "waveform")
					}
					.help("Hear each voice in the current language")
				}
				ToolbarItem(placement: .primaryAction) {
					Button {
						coordinator.listVoices(.all)
					} label: {
						Label("List all voices", systemImage: "waveform.badge.plus")
					}
					.help("Hear every installed voice")
				}
#endif
				ToolbarItem(placement: .primaryAction) {
					Button {
						coordinator.openSettings()
					} label: {
						Label("Settings", systemImage: "gearshape")
					}
					.disabled(!coordinator.canOpenSettings)
					.help("Open settings")
				}
			}
		}
		.sheet(isPresented: settingsBinding) {
			settingsView
		}
		.alert("Voice setup", isPresented: permissionAlertBinding) {
			Button("Open System Settings") { coordinator.openSystemSettings() }
			Button("Try Again") { coordinator.retryVoiceSetup() }
		} message: {
			Text(coordinator.permissionIssue?.explanation ?? "")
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
		.preferredColorScheme(coordinator.theme.preferredColorScheme)
	}

	private var sessionCard: some View {
		HStack(spacing: 14) {
			Image(systemName: "gamecontroller.fill")
				.font(.title3)
				.foregroundStyle(Color.accentColor)
			VStack(alignment: .leading, spacing: 2) {
				Text(sessionTitle)
					.font(.headline)
				Text(sessionDetail)
					.font(.subheadline)
					.foregroundStyle(.secondary)
			}
			Spacer(minLength: 0)
		}
		.padding(16)
		.frame(maxWidth: .infinity, alignment: .leading)
		.background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
		.accessibilityElement(children: .combine)
	}

	private var sessionTitle: String {
		coordinator.voiceGame?.choice.rawValue ?? "Chess"
	}

	private var sessionDetail: String {
		if let game = coordinator.voiceGame {
			return game.display
		}
		return "Level \(coordinator.selectedDifficulty.rawValue) · Assist \(coordinator.assistLevel.title)"
	}

	private var microphoneCard: some View {
		VStack(alignment: .leading, spacing: 10) {
			HStack(spacing: 8) {
				Circle()
					.fill(isListening ? Color.green : Color.secondary.opacity(0.5))
					.frame(width: 8, height: 8)
				Text(isListening ? "Microphone live" : "Microphone idle")
					.font(.subheadline.weight(.medium))
				Spacer(minLength: 0)
				Text(coordinator.microphoneName)
					.font(.caption)
					.foregroundStyle(.secondary)
					.lineLimit(1)
			}
			ProgressView(value: isListening ? coordinator.inputLevel : 0)
				.progressViewStyle(MicrophoneLevelStyle())
				.accessibilityHidden(true)
			Text(coordinator.recognitionBackendName ?? "Speech backend unavailable")
				.font(.caption2)
				.foregroundStyle(.secondary)
				.lineLimit(1)
		}
		.padding(16)
		.frame(height: VoiceCardLayout.microphoneHeight, alignment: .top)
		.frame(maxWidth: .infinity)
		.background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
		.opacity(isListening ? 1 : 0.75)
		.accessibilityElement(children: .ignore)
		.accessibilityLabel([
			"Microphone input",
			isListening ? "live" : "idle",
			coordinator.microphoneName,
			coordinator.recognitionBackendName
		].compactMap { $0 }.joined(separator: ", "))
	}

	private var transcriptCard: some View {
		VStack(alignment: .leading, spacing: 8) {
			Label("Heard", systemImage: "text.quote")
				.font(.caption.weight(.semibold))
				.foregroundStyle(.secondary)
			Text(coordinator.transcript.isEmpty ? "Nothing yet — speak naturally." : coordinator.transcript)
				.font(.body)
				.foregroundStyle(coordinator.transcript.isEmpty ? Color.secondary : Color.primary)
				.lineLimit(3)
				.frame(maxWidth: .infinity, minHeight: 54, alignment: .topLeading)
		}
		.padding(16)
		.frame(height: VoiceCardLayout.transcriptHeight, alignment: .top)
		.frame(maxWidth: .infinity)
		.background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
		.accessibilityElement(children: .combine)
		.accessibilityLabel(coordinator.transcript.isEmpty ? "Nothing heard yet" : "Heard \(coordinator.transcript)")
	}

	private var historyCard: some View {
		VStack(alignment: .leading, spacing: 12) {
			HStack {
				Label(historyTitle, systemImage: "list.bullet")
					.font(.headline)
				Spacer(minLength: 0)
				Text("\(coordinator.moveHistory.count) total")
					.font(.caption)
					.foregroundStyle(.secondary)
			}
			if recentHistory.isEmpty {
				Text(historyEmptyText)
					.font(.subheadline)
					.foregroundStyle(.secondary)
			} else {
				VStack(alignment: .leading, spacing: 8) {
					ForEach(recentHistory) { entry in
						HStack(alignment: .firstTextBaseline, spacing: 8) {
							Text("\(entry.number).")
								.font(.caption.monospacedDigit())
								.foregroundStyle(Color.secondary.opacity(0.7))
							Text(entry.text)
								.font(.subheadline)
								.fixedSize(horizontal: false, vertical: true)
						}
						.frame(maxWidth: .infinity, alignment: .leading)
					}
				}
			}
			Text("Say “show me the moves” to hear the full history.")
				.font(.caption2)
				.foregroundStyle(.secondary)
		}
		.padding(18)
		.frame(maxWidth: .infinity, alignment: .leading)
		.background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
	}

	private var historyTitle: String {
		coordinator.voiceGame?.choice == .hangman ? "Guesses" : "Move history"
	}

	private var historyEmptyText: String {
		coordinator.voiceGame?.choice == .hangman ? "No guesses yet." : "No moves yet."
	}

	private var recentHistory: [HistoryEntry] {
		let entries = Array(coordinator.moveHistory.enumerated())
		guard !entries.isEmpty else { return [] }
		let first = max(0, entries.count - 6)
		return entries[first...].map { entry in
			HistoryEntry(number: entry.offset + 1, text: entry.element)
		}
	}

	private var commandsCard: some View {
		VStack(alignment: .leading, spacing: 10) {
			DisclosureGroup {
				Text(commandReference)
					.font(.footnote)
					.foregroundStyle(.secondary)
					.fixedSize(horizontal: false, vertical: true)
					.frame(maxWidth: .infinity, alignment: .leading)
			} label: {
				VStack(alignment: .leading, spacing: 2) {
					Label("Voice commands", systemImage: "questionmark.circle")
						.font(.headline)
					Text("Say “help” to hear the full list.")
						.font(.caption)
						.foregroundStyle(.secondary)
				}
			}
		}
		.padding(18)
		.frame(maxWidth: .infinity, alignment: .leading)
		.background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
	}

	private var commandReference: String {
		if let game = coordinator.voiceGame {
			return game.instructions + "\n\nUniversal commands: help, repeat, restart, settings, theme, pronunciation."
		}
		return "Say a move such as “pawn to E four”. For promotion, say “promote to queen” (queen is the default).\n\n" +
			"Commands: help, hint, repeat, undo, settings, restart, list voices, change voice.\n" +
			"Readouts: call out the board, tell me rank four, show me the moves, call out the last three moves, find pieces by colour and type.\n" +
			"History edits: revert to move N."
	}

	private var settingsView: some View {
		NavigationStack {
			Form {
				Section {
					Toggle("Offline-only speech recognition", isOn: Binding(
						get: { coordinator.offlineOnly },
						set: { coordinator.setOfflineOnly($0) }
					))
				} footer: {
					Text("When on, your voice stays on this device. Language models may need an initial download. If offline recognition is unavailable, the app will tell you instead of sending audio online. When off, fallback recognition may send audio to Apple.")
				}
				Section("Chess assist level") {
					Picker("Assist level", selection: Binding(
						get: { coordinator.assistLevel },
						set: { coordinator.setAssistLevel($0) }
					)) {
						ForEach(AssistSetting.allCases) { level in
							Text(level.title).tag(level)
						}
					}
					ForEach(AssistSetting.allCases) { level in
						VStack(alignment: .leading, spacing: 4) {
							Text(level.title)
								.font(.headline)
							Text(level.explanation)
								.font(.footnote)
								.foregroundStyle(.secondary)
						}
					}
					Text("Full and Some give at most one new danger warning per turn. This setting applies to chess and does not change the opponent's strength.")
						.font(.caption)
						.foregroundStyle(.secondary)
				}
				Section("Pronunciation") {
					Picker("Pronunciation", selection: Binding(
						get: { coordinator.pronunciation },
						set: { coordinator.setPronunciation($0) }
					)) {
						ForEach(PronunciationSetting.allCases) { setting in
							Text(setting.title).tag(setting)
						}
					}
					Text(coordinator.pronunciation.explanation)
						.font(.caption)
						.foregroundStyle(.secondary)
				}
				Section("Appearance") {
					Picker("Theme", selection: Binding(
						get: { coordinator.theme },
						set: { coordinator.setTheme($0) }
					)) {
						ForEach(AppTheme.allCases) { theme in
							Text(theme.title).tag(theme)
						}
					}
					Text(coordinator.theme.explanation)
						.font(.caption)
						.foregroundStyle(.secondary)
				}
				Section("Voice") {
					Picker("Speech voice", selection: Binding(
						get: { coordinator.selectedVoiceIdentifier ?? "" },
						set: { coordinator.setVoice(identifier: $0.isEmpty ? nil : $0) }
					)) {
						Text("Automatic").tag("")
						ForEach(VoiceCatalog.currentLocaleVoices) { voice in
							Text(voice.displayName).tag(voice.identifier)
						}
					}
					Text("Say ‘list voices’ to hear the voices in this language, ‘list all voices’ for every installed voice, or ‘change voice to Kate’ to choose one.")
						.font(.caption)
						.foregroundStyle(.secondary)
				}
				Section("Voice controls") {
					Text("Say ‘assist auto/full/some/none’, ‘theme auto/light/dark’, ‘pronunciation automatic/american/british’, ‘pronunciation help’, or ‘offline only on/off’. Say ‘back to game’ to return.")
					Button("Back to game") { coordinator.closeSettings() }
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

	private struct HistoryEntry: Identifiable {
		let number: Int
		let text: String
		var id: Int { number }
	}
}

private struct VoiceBackground: View {
	var body: some View {
		ZStack {
			LinearGradient(
				colors: [Color.accentColor.opacity(0.14), Color.clear],
				startPoint: .topLeading,
				endPoint: .bottomTrailing
			)
			RadialGradient(
				colors: [Color.accentColor.opacity(0.08), Color.clear],
				center: .bottomTrailing,
				startRadius: 0,
				endRadius: 600
			)
		}
		.ignoresSafeArea()
	}
}

private struct MicrophoneLevelStyle: ProgressViewStyle {
	func makeBody(configuration: Configuration) -> some View {
		GeometryReader { geometry in
			let fraction = CGFloat(configuration.fractionCompleted ?? 0)
			ZStack(alignment: .leading) {
				Capsule()
					.fill(Color.secondary.opacity(0.18))
				Capsule()
					.fill(Color.accentColor)
					.frame(width: geometry.size.width * fraction)
			}
		}
		.frame(height: 6)
	}
}

struct StatusCard: View {
	let state: GameState
	let setupPrompt: String?

	private var presentation: VoiceStatusPresentation.Content {
		VoiceStatusPresentation.content(for: state, setupPrompt: setupPrompt)
	}

	var body: some View {
		HStack(alignment: .top, spacing: 14) {
			ZStack {
				Circle()
					.fill(presentation.tone.color.opacity(0.12))
				Circle()
					.stroke(presentation.tone.color.opacity(0.35), lineWidth: 1.5)
				Image(systemName: presentation.symbol)
					.font(.system(size: 21, weight: .semibold))
					.foregroundStyle(presentation.tone.color)
			}
			.frame(width: 44, height: 44)
			.accessibilityHidden(true)

			VStack(alignment: .leading, spacing: 4) {
				Text(presentation.title)
					.font(.headline)
					.lineLimit(1)
				Text(presentation.detail)
					.font(.subheadline)
					.foregroundStyle(.secondary)
					.lineLimit(5)
					.minimumScaleFactor(0.92)
					.frame(maxWidth: .infinity, minHeight: 88, alignment: .topLeading)
			}
			.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
			.multilineTextAlignment(.leading)
		}
		.padding(18)
		.frame(height: VoiceCardLayout.statusHeight, alignment: .top)
		.frame(maxWidth: .infinity)
		.background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24))
		.overlay {
			RoundedRectangle(cornerRadius: 24)
				.stroke(presentation.tone.color.opacity(0.22), lineWidth: 1)
		}
		.shadow(color: .black.opacity(0.05), radius: 12, y: 4)
		.accessibilityElement(children: .combine)
		.accessibilityLabel("\(presentation.title). \(presentation.detail)")
	}
}
