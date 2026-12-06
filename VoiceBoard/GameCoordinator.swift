import Foundation
import Combine
import ChessKit
import os
#if os(macOS)
import AppKit
#elseif os(iOS) || os(visionOS)
import UIKit
#endif

private extension Move {
	var earcon: Earcon {
		if case .capture = result { return .pieceCaptured }
		if case .castle = result { return .castling }
		switch piece.kind {
		case .pawn: return .pawnMoved
		case .queen, .king: return .queenOrKingMoved
		default: return .pieceMoved
		}
	}
}

private extension CheckersGame.Move {
	var earcon: Earcon { captures.isEmpty ? .pieceMoved : .pieceCaptured }
}

enum PlayerColorChoice: String, Codable {
	case white = "White"
	case black = "Black"
	case random = "Random"

	var pieceColor: Piece.Color? {
		switch self {
		case .white: .white
		case .black: .black
		case .random: nil
		}
	}
}

enum PuzzleMateChoice: String, CaseIterable, Identifiable, Codable {
	case one = "Mate in 1"
	case two = "Mate in 2"
	case three = "Mate in 3"
	var id: String { rawValue }
	var mateCount: Int {
		switch self {
		case .one: 1
		case .two: 2
		case .three: 3
		}
	}
}

private enum GameSetupStage {
	case game
	case chessMode
	case chessDifficulty
	case voiceGameDifficulty
	case puzzleMate
	case confirmation
}

private enum SetupGame {
	case chess
	case checkers
	case hangman
	case connectFour
	case crossword
}

private enum BoardReadPurpose {
	case callout
	case puzzle
}

private enum SessionConfirmation {
	case restart
	case revert(toMove: Int)

	var prompt: String {
		switch self {
		case .restart:
			"Say play again, new game type, or back to game."
		case .revert(let number):
			"Revert to move \(number) and discard the later moves? Say yes or no."
		}
	}
}

private enum RestartChoice: CaseIterable, Hashable {
	case playAgain, newGameType, backToGame

	var phrases: [String] {
		switch self {
		case .playAgain: ["play again", "another game", "rematch", "play it again", "play another game", "let's play again"]
		case .newGameType: ["new game type"]
		case .backToGame: ["back to game", "keep playing"]
		}
	}
}

private enum MoveAuthor: String {
	case player = "Player"
	case computer = "AI"
	case opponent = "Opponent"
	case opening = "Position"

	var spokenPrefix: String {
		switch self {
		case .player: "You played"
		case .computer: "I played"
		case .opponent: "The opponent played"
		case .opening: "The opening move was"
		}
	}
}

nonisolated enum VoicePermissionIssue: Equatable, Sendable {
	case microphone
	case speechRecognition

	var explanation: String {
		switch self {
		case .microphone:
			"VoiceBoard needs microphone access to hear you. Open System Settings, allow Microphone for VoiceBoard, then return here."
		case .speechRecognition:
			"VoiceBoard needs speech recognition to understand your words. Open System Settings, allow Speech Recognition for VoiceBoard, then return here."
		}
	}

	var statusTitle: String {
		switch self {
		case .microphone: "Microphone access needed"
		case .speechRecognition: "Speech recognition access needed"
		}
	}
}

nonisolated enum GameState: Equatable, Sendable {
	case waitingForPlayer
	case requestingPermission
	case recoveringAudio
	case listening
	case finishingRecognition
	case processingPlayerMove(String)
	case moveRejected(reason: String)
	case thinking
	case speakingResponse(String)
	case gameOver(String)
}

final class GameCoordinator: ObservableObject {
	@Published private(set) var settingsPresented = false
	@Published private(set) var offlineOnly: Bool
	@Published private(set) var assistLevel: AssistSetting
	@Published private(set) var theme: AppTheme
	@Published private(set) var pronunciation: PronunciationSetting
	@Published private(set) var selectedVoiceIdentifier: String?
	var effectiveAssistance: AssistanceLevel { assistLevel.resolved(for: selectedDifficulty) }

	func setAssistLevel(_ level: AssistSetting) {
		stopForBackground()
		settings.assistLevel = level
		assistLevel = level
		if pendingDangerAnnouncement != nil {
			pendingDangerAnnouncement = currentDangers().first { !announcedDangerSquares.contains($0.square) }
		}
		speakSettings(detail: level.explanation)
	}

	func setTheme(_ theme: AppTheme) {
		stopForBackground()
		settings.theme = theme
		self.theme = theme
		speakSettings(detail: theme.explanation)
	}

	func setPronunciation(_ setting: PronunciationSetting) {
		stopForBackground()
		settings.pronunciation = setting
		pronunciation = setting
		matcher = .configured(pronunciation: setting)
		speakSettings(detail: setting.explanation)
	}

	private struct VoiceSample {
		let identifier: String
		let text: String
	}

	private var voiceSamples: [VoiceSample] = []

	/// Speaks each voice saying its own name and a chess square. Capture is
	/// stopped first so the recognizer cannot hear the audition and cut it off.
	func listVoices(_ scope: VoiceListScope = .currentLocale) {
		let options = VoiceCatalog.voices(scope)
		voiceSamples = []
		guard let first = options.first else {
			speakSettings(detail: "No speech voices are installed.")
			return
		}
		stopForBackground()
		shouldResumeListeningAfterBackground = false
		currentState = .speakingResponse("Listing voices.")
		voiceSamples = options.dropFirst().map {
			VoiceSample(identifier: $0.identifier, text: VoiceCatalog.sampleSpeech(for: $0))
		}
		synthesizer.speak(VoiceCatalog.sampleSpeech(for: first), voiceIdentifier: first.identifier)
	}

	/// Changes the saved speech voice. With no name, advances to the next voice
	/// for the current locale; pass "automatic" to restore the system voice.
	func changeVoice(to phrase: String?) {
		voiceSamples = []
		let options = VoiceCatalog.allVoices
		guard !options.isEmpty else {
			speakSettings(detail: "No speech voices are installed.")
			return
		}
		let target: VoiceOption?
		if let phrase {
			let query = VoiceCommandClassifier.normalizedCommand(phrase)
			if ["automatic", "auto", "system", "default"].contains(query) {
				target = nil
			} else {
				guard let found = VoiceCatalog.resolve(phrase, among: options) else {
					speakSettings(detail: "I didn't recognize that voice. Say list voices to hear the names.")
					return
				}
				target = found
			}
		} else {
			let localeOptions = VoiceCatalog.currentLocaleVoices
			guard !localeOptions.isEmpty else {
				speakSettings(detail: "No speech voices are installed for this language.")
				return
			}
			let current = localeOptions.firstIndex { $0.identifier == selectedVoiceIdentifier }
			let next = current.map { ($0 + 1) % localeOptions.count } ?? 0
			target = localeOptions[next]
		}
		stopForBackground()
		settings.voiceIdentifier = target?.identifier
		selectedVoiceIdentifier = target?.identifier
		synthesizer.selectedVoiceIdentifier = target?.identifier
		let detail = target.map { "Voice is now \($0.displayName)." } ?? "Voice is now automatic."
		speakSettings(detail: detail)
	}

	/// Direct selection used by the settings picker. A nil identifier restores
	/// the automatic voice for the current language.
	func setVoice(identifier: String?) {
		voiceSamples = []
		stopForBackground()
		settings.voiceIdentifier = identifier
		selectedVoiceIdentifier = identifier
		synthesizer.selectedVoiceIdentifier = identifier
		let detail = VoiceCatalog.option(for: identifier).map { "Voice is now \($0.displayName)." }
			?? "Voice is now automatic."
		speakSettings(detail: detail)
	}

	private func handleVoiceCommandIfNeeded(_ text: String) -> Bool {
		if VoiceCommandClassifier.isListAllVoicesCommand(text) {
			listVoices(.all)
			return true
		}
		if VoiceCommandClassifier.isListVoicesCommand(text) {
			listVoices(.currentLocale)
			return true
		}
		if let name = VoiceCommandClassifier.voiceChangeName(text) {
			changeVoice(to: name)
			return true
		}
		if VoiceCommandClassifier.isChangeVoiceCommand(text) {
			changeVoice(to: nil)
			return true
		}
		return false
	}

	private var stateBeforeSettings: GameState?

	var canOpenSettings: Bool {
		switch currentState {
		case .thinking, .processingPlayerMove, .recoveringAudio: false
		default: true
		}
	}

	var canReplayLastRecording: Bool {
		switch currentState {
		case .requestingPermission, .recoveringAudio, .listening, .finishingRecognition,
			 .processingPlayerMove, .thinking:
			false
		default:
			true
		}
	}

	/// Debug-only: replays the audio of the most recent microphone capture.
	func replayLastRecording() {
		guard canReplayLastRecording else { return }
		synthesizer.stopSpeaking()
		guard speechManager.replayLastRecording() else {
			currentState = .speakingResponse("No recording to replay.")
			synthesizer.speak("No recording to replay.")
			return
		}
	}

	#if DEBUG
	/// Debug-only: speaks every square with full letter names so the
	/// pronunciations can be checked by ear (or by the microphone).
	func debugSpeakChessSquares() {
		speakDebugSquares(ChessSpeechSquares.sequenceSpeech(ChessSpeechSquares.allSquares))
	}

	/// Debug-only: speaks every square inside a move sentence, which is how the
	/// app normally announces a move. Connected speech can change how a letter
	/// sounds, so this is the form to check for live announcements.
	func debugSpeakChessSquareSentences() {
		speakDebugSquares(ChessSpeechSquares.sentenceSpeech(ChessSpeechSquares.allSquares))
	}

	/// Stops capture before a debug sweep. Otherwise the recognizer can hear the
	/// sweep, treat it as speech, and start a turn that cuts playback off.
	private func speakDebugSquares(_ text: String) {
		switch currentState {
		case .thinking, .processingPlayerMove, .recoveringAudio:
			// Leave the turn machinery alone; the sweep simply speaks over it.
			synthesizer.stopSpeaking()
			synthesizer.speak(text)
		default:
			stopForBackground()
			shouldResumeListeningAfterBackground = false
			currentState = .speakingResponse("Checking square pronunciation.")
			synthesizer.speak(text)
		}
	}
	#endif

	func openSettings() {
		guard !settingsPresented else { speakSettings(); return }
		stateBeforeSettings = currentState
		stopForBackground()
		settingsPresented = true
		speakSettings()
	}

	func setOfflineOnly(_ enabled: Bool) {
		stopForBackground()
		settings.offlineOnly = enabled
		offlineOnly = enabled
		speechManager.offlineOnly = enabled
		speakSettings()
	}

	func closeSettings() {
		guard settingsPresented else { return }
		stopForBackground()
		settingsPresented = false
		currentState = .waitingForPlayer
		shouldResumeListeningAfterBackground = true
		let previous = stateBeforeSettings
		stateBeforeSettings = nil
		if let confirmation = pendingSessionConfirmation {
			askForSessionConfirmation(confirmation)
		} else if let moveQuestion {
			askMoveQuestion(moveQuestion.question, moveQuestion.prompt)
		} else if case .speakingResponse(let message) = previous {
			currentState = .speakingResponse(message)
			synthesizer.speak(message)
		} else {
			resumeAfterForeground()
		}
	}

	private func speakSettings(detail: String? = nil) {
		let voice = VoiceCatalog.option(for: selectedVoiceIdentifier)?.displayName ?? "automatic"
		let message = "Settings. Offline-only speech recognition is \(offlineOnly ? "on" : "off"). Assist level is \(assistLevel.title). Theme is \(theme.title). Pronunciation is \(pronunciation.title). Voice is \(voice). Say assist auto, assist full, assist some, assist none, assist help, theme auto, theme light, theme dark, theme help, pronunciation automatic, pronunciation american, pronunciation british, pronunciation help, offline only on, offline only off, list voices, list all voices, change voice to a voice name, change voice for the next voice, or back to game. \(detail ?? "")"
		currentState = .speakingResponse(message)
		synthesizer.speak(message)
	}

	private func isSettingsCommand(_ text: String) -> Bool {
		["settings", "open settings", "show settings", "theme", "appearance", "theme settings", "display settings",
		 "pronunciation", "pronunciation settings", "accent", "accent settings"]
			.contains(normalizedCommand(text))
	}

	private func handleSettingsCommand(_ text: String) {
		if handleVoiceCommandIfNeeded(text) { return }
		let phrase = normalizedCommand(text)
		if let level = AssistSetting.allCases.first(where: {
			["assist \($0.rawValue)", "assist level \($0.rawValue)", "assistance \($0.rawValue)", $0.rawValue].contains(phrase)
		}) { setAssistLevel(level); return }
		if VoiceCommandClassifier.isThemeHelpCommand(text) {
			speakSettings(detail: AppTheme.allCases.map { "\($0.title). \($0.explanation)" }.joined(separator: " "))
			return
		}
		if let theme = VoiceCommandClassifier.theme(text) { setTheme(theme); return }
		if VoiceCommandClassifier.isPronunciationHelpCommand(text) {
			speakSettings(detail: PronunciationSetting.allCases.map { "\($0.title). \($0.explanation)" }.joined(separator: " "))
			return
		}
		if let pronunciation = VoiceCommandClassifier.pronunciation(text) { setPronunciation(pronunciation); return }
		if ["assist help", "assistance help", "help"].contains(phrase) {
			speakSettings(detail: AssistSetting.allCases.map { "\($0.title). \($0.explanation)" }.joined(separator: " "))
			return
		}
		switch phrase {
		case "offline only on", "turn offline only on", "enable offline only": setOfflineOnly(true)
		case "offline only off", "turn offline only off", "disable offline only": setOfflineOnly(false)
		case "done", "back", "back to game", "close settings", "cancel": closeSettings()
		default: speakSettings()
		}
	}

	private var stateMachine = GameStateMachine()
	var currentState: GameState {
		get { stateMachine.current }
		set {
			guard stateMachine.current != newValue else { return }
			objectWillChange.send()
			stateMachine.transition(to: newValue)
		}
	}
	var stateHistory: [GameState] { stateMachine.history }
	var invalidStateTransitions: [GameStateTransition] { stateMachine.invalidTransitions }
	@Published var moveHistory: [String] = []
	@Published private(set) var gameStarted = false
	@Published private(set) var voiceGame: VoiceGame?
	@Published var selectedGameChoice: GameChoice = .white
	@Published var selectedDifficulty: ChessDifficulty = .one
	@Published var selectedPuzzleMate: PuzzleMateChoice = .one
	private var selectedVoiceGameDifficulty: VoiceGameDifficulty = .normal
	@Published private(set) var setupMessage = ""
	@Published private(set) var permissionIssue: VoicePermissionIssue?
	private var setupListeningStarted = false
	private var setupStage: GameSetupStage = .game
	private var pendingSessionConfirmation: SessionConfirmation?
	private var playerColor: PlayerColorChoice = .white
	@Published private(set) var lastComputerAnnouncement: String?
	private var lastMoveAnnouncement: String?
	private var lastHintAnnouncement: String?
	
	@Published var transcript = ""
	private var alternativeTranscripts: [String] = []
	private enum MoveQuestion {
		case confirm(String)
		case origin([String])
		case destination([String])
	}
	private static let affirmativeMoveReplies: Set<String> = ["yes", "yeah", "yep", "correct"]
	private static let negativeMoveReplies: Set<String> = ["no", "nope", "cancel"]
	private var moveQuestion: (question: MoveQuestion, prompt: String)?
	/// The player's move whose announcement is still speaking. The AI turn
	/// starts when that announcement finishes, so its reply is never mixed into
	/// the same utterance or spoken over the player's move.
	private var pendingAITurnAfterPlayerAnnouncement: String?
	@Published private(set) var inputLevel: Float = 0
	private var peakDecibels: Float?
	var microphoneName: String { speechManager.microphoneName }
	var recognitionBackendName: String? { speechManager.backend?.rawValue }
	private var contextualStrings: [String] {
		["settings", "open settings", "list voices", "list all voices", "show voices",
		 "voice options", "change voice", "change the voice", "next voice"] + gameContextualStrings
	}
	private var gameContextualStrings: [String] {
		if settingsPresented {
			return ["assist auto", "assist full", "assist some", "assist none", "assist help",
					"theme auto", "theme light", "theme dark", "theme help",
					"pronunciation automatic", "pronunciation american", "pronunciation british", "pronunciation help",
					"offline only on", "offline only off", "list voices", "list all voices", "show voices",
					"voice options", "change voice", "change the voice", "next voice",
					"back to game", "close settings", "repeat", "done"]
		}
		if case .restart = pendingSessionConfirmation { return RestartChoice.allCases.flatMap(\.phrases) }
		if let voiceGame { return ["restart"] + voiceGame.contextualStrings }
		if moveQuestion != nil {
			return ["yes", "no", "repeat", "cancel", "restart"] + engine.speechContextualStrings
		}
		if gameStarted { return ["restart"] + engine.speechContextualStrings }
		let currentChoices: [String] = switch setupStage {
		case .game: []
		case .chessMode: ["white", "black", "random", "puzzle"]
		case .chessDifficulty: ChessDifficulty.allCases.map { "level \($0.rawValue)" }
		case .voiceGameDifficulty: VoiceGameDifficulty.allCases.map(\.rawValue)
		case .puzzleMate: ["mate in one", "mate in two", "mate in three"]
		case .confirmation: ["yes", "no", "start"]
		}
		return ["chess", "checkers", "draughts", "hangman", "connect four", "connect 4", "crossword", "help", "repeat", "back", "new game"] + currentChoices
	}

	private func unheardMoveMessage(_ error: Error? = nil) -> String {
		let microphoneName = self.microphoneName
		if peakDecibels == nil || (peakDecibels ?? 0) <= -119 {
			speechManager.resetCapture()
		}
		let cause = error as NSError?
		if let cause, !(cause.domain == "kAFAssistantErrorDomain" && cause.code == 1110) {
			return cause.localizedDescription
		}
		guard let peakDecibels else { return "No microphone samples received from \(microphoneName). Check the audio input and try again." }
		if peakDecibels <= -119 {
			return "\(microphoneName) delivered silent audio. Check the microphone with Voice Memos."
		}
		if peakDecibels < -55 {
			return "Low input from \(microphoneName) (\(Int(peakDecibels.rounded())) dBFS). Compare with a Voice Memos recording."
		}
		let example = switch voiceGame {
		case .checkers: "C three to D four"
		case .hangman: "letter A"
		case .connectFour: "column four"
		case .crossword: "play cat across from H eight"
		case nil: "pawn to E four"
		}
		return "\(microphoneName) picked up sound, but no words were recognized. Try saying “\(example).”"
	}

	private var permissionTask: Task<Void, Never>?
	private var recognitionTimeout: Task<Void, Never>?
	private var pauseTask: Task<Void, Never>?
	private var transcriptStabilityTask: Task<Void, Never>?
	private var stableTranscriptCandidate: String?
	private var speechDetected = false
	private var previousSampleAboveSpeechThreshold = false
	private var latestDecibels: Float = -120
	private var ambientNoiseSamples: [Float] = []
	private var ambientNoiseLevel: Float = -60
	private var hasAmbientNoiseEstimate = false
	private var listeningStartedAt = Date.distantPast
	private var initialSquareFileHint: String?
	private var shouldResumeListeningAfterBackground = false
	private var startGameAfterColorAnnouncement = false
	private var pendingDangerAnnouncement: ChessEngineManager.ImmediateDanger?
	private var announcedDangerSquares: Set<Square> = []
	private var pendingAIMoveEarcon: Earcon?
	private var boardReadRows: [String] = []
	private var boardReadIndex = 0
	private var boardReadActive = false
	private var boardCommandReminderPending = false
	private var boardReadPurpose: BoardReadPurpose?
	private var boardReadMateCount: Int?
	private var boardReadAfterPuzzleRestore = false
	private var puzzleSelectionPending = false
	private var puzzleModeActive = false
	private var activePuzzle: ChessPuzzle?
	private var puzzleSolutionIndex = 1
	private var puzzleSolved = false
	private var usedPuzzleIDs: Set<String> = []
	private var completedPuzzleIDs: Set<String>
	private let sessionStore: any GameSessionStoring
	private let settings: any AppSettingsProviding
	private var startupRestoreChecked = false
	private var resumeAITurnAfterAnnouncement = false
	private let speechManager: any SpeechServicing
	let synthesizer: any AudioOutputServicing
	let engine = ChessEngineManager()
	private let stockfish = StockfishEngineManager()
	private let maia = MaiaCoreMLEngineManager()
	private var matcher: SpokenMoveMatcher

	init(
		speechManager: any SpeechServicing = SpeechRecognizerManager(),
		synthesizer: any AudioOutputServicing = VoiceSynthesizer(),
		sessionStore: any GameSessionStoring = GameSessionStore.shared,
		settings: any AppSettingsProviding = AppSettings.shared,
		matcher: SpokenMoveMatcher? = nil
	) {
		self.speechManager = speechManager
		self.synthesizer = synthesizer
		self.sessionStore = sessionStore
		self.settings = settings
		self.matcher = matcher ?? .configured(pronunciation: settings.pronunciation)
		self.completedPuzzleIDs = sessionStore.completedPuzzleIDs
		self.offlineOnly = settings.offlineOnly
		self.assistLevel = settings.assistLevel
		self.theme = settings.theme
		self.pronunciation = settings.pronunciation
		self.selectedVoiceIdentifier = settings.voiceIdentifier
		self.synthesizer.selectedVoiceIdentifier = settings.voiceIdentifier
		self.synthesizer.onSpeechFinished = { [weak self] in
			self?.handleSpeechFinished()
		}
	}

	private func startNewGame(replaying: Bool = false) {
		guard !gameStarted else { return }
		if selectedGameChoice == .crossword {
			startVoiceGame(.crossword(CrosswordGame(difficulty: selectedVoiceGameDifficulty)))
			return
		}
		if selectedGameChoice == .connectFour {
			startVoiceGame(.connectFour(ConnectFourGame(difficulty: selectedVoiceGameDifficulty)))
			return
		}
		if selectedGameChoice == .checkers {
			startVoiceGame(.checkers(CheckersGame(difficulty: selectedVoiceGameDifficulty)))
			return
		}
		if selectedGameChoice == .hangman {
			startVoiceGame(.hangman(HangmanGame(difficulty: selectedVoiceGameDifficulty)))
			return
		}
		if selectedGameChoice == .puzzle {
			startPuzzleMode(mateIn: selectedPuzzleMate.mateCount)
			return
		}
		clearPuzzleMode()
		let choseRandomColor = selectedGameChoice == .random
		startGameAfterColorAnnouncement = false
		speechManager.stopListening()
		setupListeningStarted = false
		gameStarted = true
		if choseRandomColor {
			playerColor = Bool.random() ? .white : .black
		} else {
			playerColor = selectedGameChoice == .black ? .black : .white
		}
		engine.resetGame()
		moveHistory = []
		transcript = ""
		lastComputerAnnouncement = nil
		lastMoveAnnouncement = nil
		pendingDangerAnnouncement = nil
		announcedDangerSquares = []
		persistCheckpoint()
		if replaying || choseRandomColor {
			announceChessStart(replaying: replaying)
		} else if playerColor == .white {
			startPlayerTurn()
		} else {
			processAITurn(playerSan: nil)
		}
	}

	private func startVoiceGame(_ game: VoiceGame, history: [String] = [], restoring: Bool = false) {
		clearPuzzleMode()
		speechManager.stopListening()
		voiceGame = game
		selectedGameChoice = game.choice
		selectedVoiceGameDifficulty = game.difficulty
		setupListeningStarted = false
		gameStarted = true
		moveHistory = history
		transcript = ""
		persistCheckpoint()
		if restoring, case .crossword(let crossword) = game {
			announce("Crossword restored. " + crossword.resumePrompt)
		} else {
			announce(restoring ? "\(game.choice.rawValue) restored. \(game.instructions)" : game.introduction)
		}
	}

	private func announceChessStart(replaying: Bool) {
		let colorAnnouncement = playerColor == .white
			? "You are playing White."
			: "You are playing Black. I will move first."
		startGameAfterColorAnnouncement = true
		announce(replaying ? "Starting another game. \(colorAnnouncement)" : colorAnnouncement)
	}

	func beginVoiceSetup() {
		guard !gameStarted, !setupListeningStarted else { return }
		setupListeningStarted = true
		Task { @MainActor [self] in
			guard await prepareVoicePermissions() else { return }
			continueVoiceSetup()
		}
	}

	func retryVoiceSetup() {
		guard !gameStarted else { return }
		setupListeningStarted = false
		beginVoiceSetup()
	}

	func openSystemSettings() {
		#if os(macOS)
		let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy")!
		NSWorkspace.shared.open(url)
		#elseif os(iOS) || os(visionOS)
		guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
		UIApplication.shared.open(url)
		#endif
	}

	private func prepareVoicePermissions() async -> Bool {
		guard await speechManager.requestMicrophonePermission() else {
			reportPermissionIssue(.microphone)
			return false
		}
		// The Speech framework authorization prompt mentions Apple processing even
		// when recognition stays on-device. Offline-only mode never uses the
		// server-backed fallback, so don't request that authorization up front.
		if !offlineOnly {
			guard await speechManager.requestSpeechRecognitionPermission() else {
				reportPermissionIssue(.speechRecognition)
				return false
			}
		}
		permissionIssue = nil
		return true
	}

	private func reportPermissionIssue(_ issue: VoicePermissionIssue) {
		permissionIssue = issue
		setupListeningStarted = false
		synthesizer.stopSpeaking()
		currentState = .speakingResponse(issue.explanation)
		synthesizer.speak(issue.explanation)
	}

	private func continueVoiceSetup() {
		guard !gameStarted else { return }
		setupListeningStarted = true
		if !startupRestoreChecked {
			startupRestoreChecked = true
			if let snapshot = sessionStore.loadVoiceGameCheckpoint() {
				if snapshot.game.result == nil {
					startVoiceGame(snapshot.game, history: snapshot.history, restoring: true)
					return
				}
				sessionStore.clearCheckpoint()
			} else if let snapshot = sessionStore.loadCheckpoint() {
				if restore(snapshot) { return }
				sessionStore.clearCheckpoint()
			}
		}
		askForSetupGame()
	}

	private func askForSetupGame() {
		speakSetupPrompt("Voice check passed. Choose a game. Say chess, checkers, hangman, connect four, or crossword.", stage: .game)
	}

	private func speakSetupPrompt(_ message: String, stage: GameSetupStage) {
		setupStage = stage
		setupMessage = message
		announce(message)
	}

	private func askForSessionConfirmation(_ confirmation: SessionConfirmation) {
		pendingSessionConfirmation = confirmation
		let message = confirmation.prompt
		currentState = .speakingResponse(message)
		synthesizer.speak(message)
	}

	private func handleSessionConfirmation(_ confirmation: SessionConfirmation, reply text: String) {
		switch confirmation {
		case .restart:
			let alternatives = Set(alternativeTranscripts.compactMap(restartChoice(from:)))
			let choice = restartChoice(from: text) ?? (alternatives.count == 1 ? alternatives.first : nil)
			switch choice {
			case .playAgain: playAgain()
			case .newGameType: beginNewGameSetup()
			case .backToGame: resumeCurrentGame()
			case nil: askForSessionConfirmation(confirmation)
			}
		case .revert(let number):
			switch normalizedCommand(text) {
			case "yes", "yeah", "yep":
				pendingSessionConfirmation = nil
				revertToMove(number)
			case "no", "nope", "cancel": resumeCurrentGame()
			default: askForSessionConfirmation(confirmation)
			}
		}
	}

	private func restartChoice(from text: String) -> RestartChoice? {
		var words = normalizedCommand(text).split(separator: " ")
		if words.first == "please" { words.removeFirst() }
		if words.last == "please" { words.removeLast() }
		let phrase = words.joined(separator: " ")
		return RestartChoice.allCases.first { $0.phrases.contains { normalizedCommand($0) == phrase } }
	}

	private func resumeCurrentGame() {
		pendingSessionConfirmation = nil
		if boardReadActive {
			speakBoardReadRow()
		} else {
			startPlayerTurn()
		}
	}

	private func playAgain() {
		if puzzleModeActive {
			pendingSessionConfirmation = nil
			if let mateIn = activePuzzleMateCount {
				loadNextPuzzle(mateIn: mateIn)
			} else {
				startPuzzleMode(mateIn: nil)
			}
		} else {
			resetGameSession()
			startNewGame(replaying: true)
		}
	}

	private func beginNewGameSetup() {
		resetGameSession()
		selectedGameChoice = .white
		selectedDifficulty = .one
		selectedPuzzleMate = .one
		selectedVoiceGameDifficulty = .normal
		engine.resetGame()
		setupListeningStarted = true
		askForSetupGame()
	}

	private func resetGameSession() {
		cancelCrosswordResponse()
		pendingSessionConfirmation = nil
		pendingAIMoveEarcon = nil
		pendingAITurnAfterPlayerAnnouncement = nil
		resumeAITurnAfterAnnouncement = false
		speechManager.stopListening()
		permissionTask?.cancel()
		recognitionTimeout?.cancel()
		pauseTask?.cancel()
		transcriptStabilityTask?.cancel()
		transcriptStabilityTask = nil
		stableTranscriptCandidate = nil
		synthesizer.stopSpeaking()
		clearPuzzleMode()
		sessionStore.clearCheckpoint()
		voiceGame = nil
		startGameAfterColorAnnouncement = false
		gameStarted = false
		moveHistory = []
		lastComputerAnnouncement = nil
		lastMoveAnnouncement = nil
		pendingDangerAnnouncement = nil
		announcedDangerSquares = []
		transcript = ""
	}
	
	func startPlayerTurn() {
		guard canStart else { return }
		voiceSamples = []
		pendingAIMoveEarcon = nil
		synthesizer.stopSpeaking()
		recognitionTimeout?.cancel()
		pauseTask?.cancel()
		pauseTask = nil
		transcriptStabilityTask?.cancel()
		transcriptStabilityTask = nil
		stableTranscriptCandidate = nil
		inputLevel = 0
		peakDecibels = nil
		speechDetected = false
		previousSampleAboveSpeechThreshold = false
		latestDecibels = -120
		ambientNoiseSamples = []
		ambientNoiseLevel = -60
		hasAmbientNoiseEstimate = false
		initialSquareFileHint = nil
		alternativeTranscripts = []
		currentState = .requestingPermission
		transcript = ""
		permissionTask = Task { @MainActor [self] in
			let granted = await speechManager.requestMicrophonePermission()
			guard !Task.isCancelled else { return }
			guard granted else {
				reportPermissionIssue(.microphone)
				return
			}
			do {
				try await speechManager.startListening(contextualStrings: contextualStrings, onLevel: { [weak self] decibels in
					guard let self else { return }
					peakDecibels = max(peakDecibels ?? decibels, decibels)
					inputLevel = min(1, max(0, (decibels + 60) / 60))
					latestDecibels = decibels
					if case .listening = currentState {
						updateAmbientNoiseEstimate(decibels)
						let noiseLevel = hasAmbientNoiseEstimate ? ambientNoiseLevel : -55
						if !speechDetected {
							let aboveThreshold = decibels > noiseLevel + 9
							if speechManager.backend == .speechTranscriber {
								// Ignore the listening beep and isolated peaks before ending on silence.
								let afterBeep = Date().timeIntervalSince(listeningStartedAt) >= 0.2
								speechDetected = afterBeep && aboveThreshold && previousSampleAboveSpeechThreshold
								previousSampleAboveSpeechThreshold = afterBeep && aboveThreshold
							} else {
								speechDetected = aboveThreshold
							}
						}
						if canEndRecordingAfterPause {
							if decibels <= noiseLevel + 5 {
								if pauseTask == nil { scheduleMoveAfterPause() }
							} else {
							pauseTask?.cancel()
							pauseTask = nil
						}
						}
					}
				}) { [weak self] readings, finished, error in
					guard let self else { return }
					let primary = readings.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
					let text = withoutHesitationMarker(primary)
					let markerOnly = text != primary && text.rangeOfCharacter(from: .alphanumerics) == nil
					if !text.isEmpty, !markerOnly {
						let updatedTranscript = gameStarted && voiceGame == nil && pendingSessionConfirmation == nil
							? preservingInitialSquareFile(in: text) : text
						alternativeTranscripts = readings.map(withoutHesitationMarker)
							.filter { $0 != updatedTranscript && $0.rangeOfCharacter(from: .alphanumerics) != nil }
						let transcriptChanged = updatedTranscript != transcript
						transcript = updatedTranscript
						if case .listening = currentState, !speechDetected {
							speechDetected = true
						}
						if case .listening = currentState {
							if transcriptChanged {
								scheduleStableMoveSubmission(for: updatedTranscript)
							}
							let noiseLevel = hasAmbientNoiseEstimate ? ambientNoiseLevel : -55
							if speechDetected, latestDecibels <= noiseLevel + 5, pauseTask == nil {
								scheduleMoveAfterPause()
							}
						}
					} else if speechManager.backend == .speechTranscriber || markerOnly {
						transcript = ""
						alternativeTranscripts = []
						initialSquareFileHint = nil
						pauseTask?.cancel()
						pauseTask = nil
						transcriptStabilityTask?.cancel()
						transcriptStabilityTask = nil
						stableTranscriptCandidate = nil
					}
					if finished {
						finishRecognizedMove(error: error, ignoredMarker: markerOnly)
					}
				}
				try Task.checkCancellation()
				listeningStartedAt = Date()
				currentState = .listening
				synthesizer.playListeningBeep()
				// Partial transcripts can continue arriving in noise, so the deadline
				// runs for the entire capture.
				scheduleRecognitionTimeout(after: .seconds(voiceGame?.choice == .crossword ? 30 : 10))
			} catch is CancellationError {
				return
			} catch {
				let message = error.localizedDescription
				if message.localizedCaseInsensitiveContains("speech recognition") {
					reportPermissionIssue(.speechRecognition)
				} else {
					currentState = .moveRejected(reason: message)
				}
			}
		}
	}

	private func withoutHesitationMarker(_ text: String) -> String {
		VoiceCommandClassifier.withoutHesitationMarker(text)
	}

	private func updateAmbientNoiseEstimate(_ decibels: Float) {
		guard transcript.isEmpty, Date().timeIntervalSince(listeningStartedAt) >= 0.18 else { return }
		ambientNoiseSamples.append(decibels)
		if ambientNoiseSamples.count > 24 {
			ambientNoiseSamples.removeFirst(ambientNoiseSamples.count - 24)
		}
		let orderedLevels = ambientNoiseSamples.sorted()
		let lowerQuartileIndex = Int(Float(orderedLevels.count - 1) * 0.25)
		let estimate = orderedLevels[lowerQuartileIndex]
		if hasAmbientNoiseEstimate {
			ambientNoiseLevel += (estimate - ambientNoiseLevel) * 0.25
		} else {
			ambientNoiseLevel = estimate
			hasAmbientNoiseEstimate = true
		}
	}

	private func preservingInitialSquareFile(in text: String) -> String {
		let words = text.lowercased()
			.components(separatedBy: CharacterSet.alphanumerics.inverted)
			.filter { !$0.isEmpty }
		if initialSquareFileHint == nil, words.count == 1,
		   let file = MoveParser.fileWords[words[0]] {
			initialSquareFileHint = file
		}
		guard let initialSquareFileHint, words.count <= 2 else { return text }
		let parsed = MoveParser.parseSan(from: text).lowercased()
		guard parsed.count == 2,
			  "abcdefgh".contains(parsed.first!),
			  "12345678".contains(parsed.last!),
			  parsed.first != initialSquareFileHint.first else { return text }
		return "\(initialSquareFileHint)\(parsed.last!)"
	}

	func recoverAudio() {
		guard case .recoveringAudio = currentState else {
			currentState = .recoveringAudio
			permissionTask?.cancel()
			recognitionTimeout?.cancel()
			transcriptStabilityTask?.cancel()
			transcriptStabilityTask = nil
			stableTranscriptCandidate = nil
			speechManager.resetCapture()
			synthesizer.stopSpeaking()
			Task { @MainActor [weak self] in
				try? await Task.sleep(for: .milliseconds(800))
				guard let self, case .recoveringAudio = currentState else { return }
				do {
					try await speechManager.startListening(contextualStrings: contextualStrings, onLevel: { [weak self] level in
						guard let self else { return }
						inputLevel = min(1, max(0, (level + 60) / 60))
					}) { [weak self] _, finished, error in
						guard finished, let self else { return }
						speechManager.stopListening()
						currentState = .waitingForPlayer
						if let error { VoiceBoardLog.audio.error("Audio recovery probe: \(error.localizedDescription, privacy: .public)") }
					}
					currentState = .listening
					try? await Task.sleep(for: .milliseconds(600))
					speechManager.stopListening()
					currentState = .waitingForPlayer
				} catch is CancellationError {
					return
				} catch {
					speechManager.resetCapture()
					currentState = .moveRejected(reason: "Audio recovery failed: \(error.localizedDescription)")
				}
			}
			return
		}
	}

	var canCancelRecording: Bool {
		switch currentState {
		case .listening, .finishingRecognition: return true
		default: return false
		}
	}

	func stopForBackground() {
		if crosswordTask != nil {
			cancelCrosswordResponse()
			currentState = .speakingResponse("Crossword paused. Say ready to continue.")
		}
		voiceSamples = []
		pendingAIMoveEarcon = nil
		persistCheckpoint()
		switch currentState {
		case .requestingPermission, .recoveringAudio, .listening, .finishingRecognition,
			 .speakingResponse, .moveRejected, .gameOver:
			shouldResumeListeningAfterBackground = true
		default:
			shouldResumeListeningAfterBackground = false
		}
		permissionTask?.cancel()
		recognitionTimeout?.cancel()
		pauseTask?.cancel()
		pauseTask = nil
		transcriptStabilityTask?.cancel()
		transcriptStabilityTask = nil
		stableTranscriptCandidate = nil
		speechManager.stopListening()
		synthesizer.stopSpeaking()
		switch currentState {
		case .requestingPermission, .recoveringAudio, .listening, .finishingRecognition,
			 .speakingResponse, .moveRejected, .gameOver:
			currentState = .waitingForPlayer
			transcript = ""
		default: break
		}
	}

	func resumeAfterForeground() {
		if permissionIssue != nil {
			Task { @MainActor [self] in
				guard await prepareVoicePermissions() else { return }
				if gameStarted { startPlayerTurn() } else { continueVoiceSetup() }
			}
			return
		}
		guard shouldResumeListeningAfterBackground else { return }
		shouldResumeListeningAfterBackground = false
		guard case .waitingForPlayer = currentState else { return }
		if settingsPresented { speakSettings(); return }
		if let confirmation = pendingSessionConfirmation {
			askForSessionConfirmation(confirmation)
			return
		}
		if let moveQuestion {
			askMoveQuestion(moveQuestion.question, moveQuestion.prompt)
			return
		}
		if let playerSan = pendingAITurnAfterPlayerAnnouncement {
			pendingAITurnAfterPlayerAnnouncement = nil
			processAITurn(playerSan: playerSan)
			return
		}
		if startGameAfterColorAnnouncement || resumeAITurnAfterAnnouncement,
		   let announcement = lastComputerAnnouncement {
			currentState = .speakingResponse(announcement)
			synthesizer.speak(announcement)
			return
		}
		if announcePendingDanger() { return }
		if case .crossword(let game) = voiceGame {
			announce(game.resumePrompt)
			return
		}
		startPlayerTurn()
	}

	func cancelRecording() {
		guard canCancelRecording else { return }
		recognitionTimeout?.cancel()
		pauseTask?.cancel()
		pauseTask = nil
		transcriptStabilityTask?.cancel()
		transcriptStabilityTask = nil
		stableTranscriptCandidate = nil
		speechManager.stopListening()
		transcript = ""
		currentState = .waitingForPlayer
	}

	func finishRecording() {
		guard case .listening = currentState else { return }
		pauseTask?.cancel()
		pauseTask = nil
		transcriptStabilityTask?.cancel()
		transcriptStabilityTask = nil
		stableTranscriptCandidate = nil
		currentState = .finishingRecognition
		speechManager.finishAudio()
		if speechDetected || !transcript.isEmpty {
			synthesizer.playEarcon(.speechCaptured)
		}
		scheduleRecognitionTimeout(after: .seconds(4))
	}

	private func scheduleRecognitionTimeout(after duration: Duration) {
		recognitionTimeout?.cancel()
		recognitionTimeout = Task { @MainActor [weak self] in
			do { try await Task.sleep(for: duration) } catch { return }
			guard let self, !Task.isCancelled else { return }
			switch currentState {
			case .listening:
				finishRecording()
			case .finishingRecognition:
				if speechManager.fallBackAfterTranscriptionFailure() {
					transcript = ""
					alternativeTranscripts = []
					finishRecognizedMove(error: RecordingError("SpeechTranscriber timed out. Switching to the fallback recognizer."))
				} else {
					finishRecognizedMove(error: nil)
				}
			default: break
			}
		}
	}

	private func finishRecognizedMove(error: Error?, ignoredMarker: Bool = false) {
		if case .listening = currentState { finishRecording() }
		switch currentState {
		case .finishingRecognition: break
		default: return
		}
		recognitionTimeout?.cancel()
		if transcript.isEmpty {
			if error == nil, ignoredMarker || moveQuestion != nil {
				speechManager.stopListening()
				currentState = .waitingForPlayer
				startPlayerTurn()
				return
			}
			// A pause in a voice game should quietly resume listening. Reading a
			// microphone diagnostic or the game prompt after every silence makes
			// the game feel like it is nagging the player.
			if error == nil, voiceGame != nil {
				transcript = ""
				alternativeTranscripts = []
				speechManager.stopListening()
				currentState = .waitingForPlayer
				startPlayerTurn()
				return
			}
			let message = unheardMoveMessage(error)
			speechManager.stopListening()
			currentState = .moveRejected(reason: message)
			Task { @MainActor [weak self] in
				try? await Task.sleep(for: .milliseconds(250))
				guard let self, case .moveRejected = currentState else { return }
				startPlayerTurn()
			}
			return
		}
		currentState = .processingPlayerMove(MoveParser.parseSan(from: transcript))
		confirmPlayerMove()
	}

	private var stateIsAwaitingFinalTranscript: Bool {
		if case .listening = currentState { return true }
		return false
	}

	private var canEndRecordingAfterPause: Bool {
		speechDetected && (!transcript.isEmpty || speechManager.backend == .speechTranscriber)
	}

	private func scheduleMoveAfterPause() {
		let pauseMilliseconds = voiceGame?.choice == .crossword ? 2500 : 1500
		pauseTask = Task { @MainActor [weak self] in
			do {
				try await Task.sleep(for: .milliseconds(pauseMilliseconds))
			} catch {
				return
			}
			guard let self, canEndRecordingAfterPause,
				  case .listening = currentState else {
				self?.pauseTask = nil
				return
			}
			pauseTask = nil
			finishRecording()
		}
	}

	private func scheduleStableMoveSubmission(for text: String) {
		transcriptStabilityTask?.cancel()
		transcriptStabilityTask = nil
		stableTranscriptCandidate = nil
		guard isStableSubmissionCandidate(text) else { return }
		stableTranscriptCandidate = text
		let stableMilliseconds = voiceGame?.choice == .crossword ? 1800 : 900
		transcriptStabilityTask = Task { @MainActor [weak self] in
			do {
				try await Task.sleep(for: .milliseconds(stableMilliseconds))
			} catch {
				return
			}
			guard let self, case .listening = currentState,
				  transcript == text, stableTranscriptCandidate == text,
				  isStableSubmissionCandidate(transcript) else { return }
			transcriptStabilityTask = nil
			stableTranscriptCandidate = nil
			if case .restart = pendingSessionConfirmation {
				confirmPlayerMove()
			} else {
				finishRecording()
			}
		}
	}

	private func isStableSubmissionCandidate(_ text: String) -> Bool {
		if settingsPresented {
			return ["assist auto", "assist full", "assist some", "assist none", "assist help", "auto", "full", "some", "none", "offline only on", "turn offline only on", "enable offline only",
					"offline only off", "turn offline only off", "disable offline only",
					"done", "back", "back to game", "close settings", "cancel", "repeat", "help"]
				.contains(normalizedCommand(text)) || isSettingsCommand(text)
				|| VoiceCommandClassifier.isListAllVoicesCommand(text)
				|| VoiceCommandClassifier.isListVoicesCommand(text)
				|| VoiceCommandClassifier.isChangeVoiceCommand(text)
		}
		if isSettingsCommand(preferredCommandTranscript(text)) { return true }
		if case .restart = pendingSessionConfirmation { return restartChoice(from: text) != nil }
		if pendingSessionConfirmation != nil {
			return ["yes", "yeah", "yep", "no", "nope", "cancel"].contains(normalizedCommand(text))
		}
		if isMoveQuestionAnswer(text) { return true }
		if isExactVoiceCommand(preferredCommandTranscript(text)) { return true }
		if VoiceCommandClassifier.fuzzyGlobalCommand(text, matcher: matcher) != nil { return true }
		if let voiceGame {
			return isHelpCommand(text) || isNewGameCommand(text) || isRepeatCommand(text)
				|| voiceGame.accepts(text, matcher: matcher)
		}
		if isActionableVoiceCommand(text) { return true }
		guard gameStarted, !puzzleSelectionPending, !boardReadActive else { return false }
		guard let san = MoveParser.completeLegacySAN(text) else { return false }
		return engine.isLegalPlayerMove(san)
	}

	private func preferredCommandTranscript(_ text: String) -> String {
		guard !isOverlongUtterance(text), !isExactVoiceCommand(text) else { return text }
		if let voiceGame {
			if voiceGame.accepts(text, matcher: matcher) { return text }
		} else if gameStarted, MoveParser.completeLegacySAN(text) != nil {
			return text
		}
		if moveQuestion != nil, isMoveQuestionReply(text) { return text }
		return alternativeTranscripts.prefix(7).first(where: isExactVoiceCommand) ?? text
	}

	private func isMoveQuestionReply(_ text: String) -> Bool {
		let reply = normalizedCommand(text)
		return Self.affirmativeMoveReplies.contains(reply) || Self.negativeMoveReplies.contains(reply)
	}

	private func isMoveQuestionAnswer(_ text: String) -> Bool {
		guard let pending = moveQuestion else { return false }
		if isMoveQuestionReply(text) { return true }
		guard let square = moveQuestionSquare(text) else { return false }
		switch pending.question {
		case .confirm:
			return false
		case .origin(let moves):
			return moves.contains { String($0.prefix(2)) == square }
		case .destination(let moves):
			return moves.contains { String($0.dropFirst(2).prefix(2)) == square }
		}
	}

	private func moveQuestionSquare(_ text: String) -> String? {
		guard let san = MoveParser.completeLegacySAN(normalizedCommand(text)) else { return nil }
		if san.count == 2 { return san }
		if san.count == 3, "KQRBN".contains(san.first!) { return String(san.dropFirst()) }
		return nil
	}

	private func isExactVoiceCommand(_ text: String) -> Bool {
		if isSettingsCommand(text) { return true }
		if VoiceCommandClassifier.isListAllVoicesCommand(text)
			|| VoiceCommandClassifier.isListVoicesCommand(text)
			|| VoiceCommandClassifier.isChangeVoiceCommand(text) { return true }
		if isHelpCommand(text) || isNewGameCommand(text) { return true }
		guard gameStarted, voiceGame == nil else { return isRepeatCommand(text) }
		if isCancelPuzzleCommand(text) || isPuzzleStartCommand(text)
			|| SpokenReadoutCommand.match([text], matcher: matcher, exactOnly: true) != nil
			|| revertMoveArgument(text).map({ !$0.isEmpty }) == true { return true }
		if boardReadActive {
			return ["continue", "next", "okay", "ok", "previous", "back", "repeat", "repeat that", "say again",
					"cancel", "stop", "cancel board"].contains(normalizedCommand(text))
		}
		guard !puzzleSelectionPending else { return false }
		return isRepeatCommand(text) || isHintCommand(text) || isUndoCommand(text)
			|| (puzzleModeActive && isNextPuzzleCommand(text))
	}

	private func isActionableVoiceCommand(_ text: String) -> Bool {
		if isHelpCommand(text) || isNewGameCommand(text) || isRepeatCommand(text) { return true }
		if VoiceCommandClassifier.isListAllVoicesCommand(text)
			|| VoiceCommandClassifier.isListVoicesCommand(text)
			|| VoiceCommandClassifier.isChangeVoiceCommand(text) { return true }
		let phrase = normalizedCommand(text)
		let words = Set(phrase.split(separator: " ").map(String.init))
		if !gameStarted { return isSetupChoice(from: words, phrase: phrase) }
		if isCancelPuzzleCommand(text) || isPuzzleStartCommand(text) || isHintCommand(text) || isUndoCommand(text)
			|| SpokenReadoutCommand.match([text] + alternativeTranscripts, matcher: matcher) != nil
			|| revertMoveArgument(text).map({ !$0.isEmpty }) == true {
			return true
		}
		if boardReadActive {
			return ["continue", "next", "okay", "ok", "repeat", "repeat that", "say again", "cancel", "stop", "cancel board"].contains(phrase)
		}
		if puzzleModeActive, isNextPuzzleCommand(text) { return true }
		if puzzleSelectionPending {
			return !words.isDisjoint(with: ["one", "won", "1", "single", "two", "to", "too", "2", "three", "3"])
		}
		return false
	}

	private func chessMoveLooksPlausible(_ text: String) -> Bool {
		guard gameStarted, voiceGame == nil, moveQuestion == nil, pendingSessionConfirmation == nil else { return false }
		switch engine.matchSpokenMove([text] + alternativeTranscripts, matcher: matcher) {
		case .play, .confirm, .chooseOrigin, .chooseDestination, .illegal: return true
		case .unheard: return false
		}
	}

	private func handleFuzzyGlobalCommand(_ command: FuzzyGlobalCommand) {
		switch command {
		case .help:
			announceHelp()
		case .newGame:
			if gameStarted { askForSessionConfirmation(.restart) } else { beginNewGameSetup() }
		case .settings:
			openSettings()
		case .repeatLast:
			if !gameStarted { announce(setupMessage) } else { repeatHintOrMove() }
		case .hint:
			requestHint()
		case .undo:
			undoLastTurn()
		case .cancelPuzzle:
			if puzzleModeActive { beginNewGameSetup() } else { announce("There is no puzzle in progress.") }
		case .nextPuzzle:
			if puzzleModeActive, let mateIn = activePuzzleMateCount { loadNextPuzzle(mateIn: mateIn) }
			else { announce("There is no puzzle in progress.") }
		case .themeHelp:
			speakSettings(detail: AppTheme.allCases.map { "\($0.title). \($0.explanation)" }.joined(separator: " "))
		case .pronunciationHelp:
			speakSettings(detail: PronunciationSetting.allCases.map { "\($0.title). \($0.explanation)" }.joined(separator: " "))
		case .backToGame:
			if settingsPresented { closeSettings() } else { resumeCurrentGame() }
		}
	}

	private func isSetupChoice(from words: Set<String>, phrase: String) -> Bool {
		if setupGame(from: words) != nil || isSetupBackCommand(phrase) { return true }
		switch setupStage {
		case .game:
			return false
		case .chessMode:
			return chessMode(from: words) != nil
		case .chessDifficulty:
			return parseDifficulty(from: words) != nil || chessMode(from: words) != nil
		case .voiceGameDifficulty:
			return VoiceGameDifficulty.spokenChoice(from: words) != nil
		case .puzzleMate:
			return parsePuzzleMate(from: words) != nil || chessMode(from: words) != nil
		case .confirmation:
			return !words.isDisjoint(with: ["yes", "yeah", "yep", "correct", "start", "no", "nope"])
		}
	}

	var canStart: Bool {
		switch currentState {
		case .waitingForPlayer, .moveRejected, .processingPlayerMove, .speakingResponse: return true
		default: return false
		}
	}

	var canConfirm: Bool {
		switch currentState {
		case .listening, .processingPlayerMove: return !transcript.isEmpty
		default: return false
		}
	}

	func confirmPlayerMove() {
		guard canConfirm else { return }
		let stoppedActiveRecording: Bool
		if case .listening = currentState { stoppedActiveRecording = true }
		else { stoppedActiveRecording = false }
		recognitionTimeout?.cancel()
		pauseTask?.cancel()
		transcriptStabilityTask?.cancel()
		transcriptStabilityTask = nil
		stableTranscriptCandidate = nil
		let preferredText = preferredCommandTranscript(transcript)
		let rawText = settingsPresented ? transcript
			: (pendingSessionConfirmation == nil || isSettingsCommand(preferredText) ? preferredText : transcript)
		let pendingQuestion = moveQuestion
		currentState = .processingPlayerMove(rawText)
		speechManager.stopListening()
		if stoppedActiveRecording { synthesizer.playEarcon(.speechCaptured) }
		if settingsPresented { handleSettingsCommand(rawText); return }
		if VoiceCommandClassifier.isThemeHelpCommand(rawText) {
			speakSettings(detail: AppTheme.allCases.map { "\($0.title). \($0.explanation)" }.joined(separator: " "))
			return
		}
		if let theme = VoiceCommandClassifier.theme(rawText) { setTheme(theme); return }
		if VoiceCommandClassifier.isPronunciationHelpCommand(rawText) {
			speakSettings(detail: PronunciationSetting.allCases.map { "\($0.title). \($0.explanation)" }.joined(separator: " "))
			return
		}
		if let pronunciation = VoiceCommandClassifier.pronunciation(rawText) { setPronunciation(pronunciation); return }
		if isSettingsCommand(rawText) { openSettings(); return }
		if handleVoiceCommandIfNeeded(rawText) { return }
		if let confirmation = pendingSessionConfirmation {
			handleSessionConfirmation(confirmation, reply: rawText)
			return
		}
		if isOverlongUtterance(rawText) {
			transcript = ""
			startPlayerTurn()
			return
		}
		if let pendingQuestion {
			if isRepeatCommand(rawText) {
				askMoveQuestion(pendingQuestion.question, pendingQuestion.prompt)
				return
			}
			let reply = normalizedCommand(rawText)
			if Self.negativeMoveReplies.contains(reply) {
				moveQuestion = nil
				startPlayerTurn()
				return
			}
			var selected: String?
			switch pendingQuestion.question {
			case .confirm(let uci):
				selected = Self.affirmativeMoveReplies.contains(reply) ? uci : nil
			case .origin(let moves):
				guard let square = moveQuestionSquare(reply) else { break }
				selected = moves.first { String($0.prefix(2)) == square }
			case .destination(let moves):
				guard let square = moveQuestionSquare(reply) else { break }
				selected = moves.first { String($0.dropFirst(2).prefix(2)) == square }
			}
			if let selected, let san = engine.sanForUCIMove(selected) {
				moveQuestion = nil
				playSpokenMove(san, rawText: rawText)
				return
			}
		}
		moveQuestion = nil
		if isHelpCommand(rawText) {
			announceHelp()
			return
		}
		if isNewGameCommand(rawText) {
			if gameStarted {
				askForSessionConfirmation(.restart)
			} else {
				beginNewGameSetup()
			}
			return
		}
		if let fuzzyCommand = VoiceCommandClassifier.fuzzyGlobalCommand(rawText, matcher: matcher),
		   !chessMoveLooksPlausible(rawText) {
			handleFuzzyGlobalCommand(fuzzyCommand)
			return
		}
		if !gameStarted {
			processVoiceSetupCommand(rawText)
			return
		}
		if var game = voiceGame {
			if isRepeatCommand(rawText), let message = lastComputerAnnouncement {
				announce(message)
				return
			}
			let readings = [rawText] + alternativeTranscripts
			if isUnusableVoiceGameInput(readings, game: game) {
				transcript = ""
				alternativeTranscripts = []
				startPlayerTurn()
				return
			}
			if case .crossword(let crossword) = game {
				respondToCrossword(rawText, game: crossword)
				return
			}
			let response = game.respond(to: [rawText] + alternativeTranscripts, history: moveHistory, matcher: matcher)
			voiceGame = game
			moveHistory.append(contentsOf: response.history)
			if let playerMove = response.checkersMoves.first {
				synthesizer.playEarcon(playerMove.earcon)
				pendingAIMoveEarcon = response.checkersMoves.dropFirst().first?.earcon
			}
			if !response.history.isEmpty { persistCheckpoint() }
			announce(response.message, readout: response.readAloud ? response.message : nil)
			return
		}
		if isCancelPuzzleCommand(rawText) {
			if !puzzleModeActive {
				announce("There is no puzzle in progress.")
			} else {
				beginNewGameSetup()
			}
			return
		}
		if isPuzzleStartCommand(rawText), standardGameInProgress {
			announce("A game is in progress. Say restart, then new game type to choose puzzle mode.")
			return
		}
		let hasExactCommand = isExactVoiceCommand(rawText)
		let readoutTranscripts = hasExactCommand ? [rawText] : [rawText] + alternativeTranscripts
		if let command = SpokenReadoutCommand.match(readoutTranscripts, matcher: matcher, allowIncomplete: true, exactOnly: hasExactCommand) {
			if command == .invalidRank || command == .invalidPieces { moveQuestion = pendingQuestion }
			handleReadoutCommand(command)
			return
		}
		if let argument = revertMoveArgument(rawText) {
			requestRevert(to: argument)
			return
		}
		if boardReadActive {
			handleBoardReadCommand(rawText)
			return
		}
		if isPuzzleStartCommand(rawText) {
			let phrase = normalizedCommand(rawText)
			if phrase == "mate in one" { startPuzzleMode(mateIn: 1) }
			else if phrase == "mate in two" { startPuzzleMode(mateIn: 2) }
			else if phrase == "mate in three" { startPuzzleMode(mateIn: 3) }
			else { startPuzzleMode(mateIn: nil) }
			return
		}
		if puzzleSelectionPending {
			selectPuzzleDifficulty(from: rawText)
			return
		}
		if isRepeatCommand(rawText) {
			repeatHintOrMove()
			return
		}
		if isHintCommand(rawText) {
			requestHint()
			return
		}
		if isUndoCommand(rawText) {
			undoLastTurn()
			return
		}
		if puzzleModeActive {
			if isNextPuzzleCommand(rawText), let mateIn = activePuzzleMateCount {
				loadNextPuzzle(mateIn: mateIn)
				return
			}
			if puzzleSolved {
				let message = "Say next puzzle for another one, or cancel puzzle to leave puzzle mode."
				lastComputerAnnouncement = message
				currentState = .speakingResponse(message)
				synthesizer.speak(message)
				return
			}
		}
		let match = engine.matchSpokenMove([rawText] + alternativeTranscripts, matcher: matcher)
		if let pendingQuestion {
			// A recognized replacement replaces the pending question, even when
			// the replacement itself needs confirmation. Keep the old question
			// only when the reply could not be understood at all.
			if case .unheard = match {
				askMoveQuestion(pendingQuestion.question, pendingQuestion.prompt)
				return
			}
		}
		switch match {
		case .play(let san):
			playSpokenMove(san, rawText: rawText)
		case .confirm(let uci, let phrase):
			askMoveQuestion(.confirm(uci), "Was that \(phrase.prefix(1).lowercased())\(phrase.dropFirst())?")
		case .chooseOrigin(let moves, let piece):
			askMoveQuestion(.origin(moves), "Which \(piece.lowercased())?")
		case .chooseDestination(let moves, _):
			askMoveQuestion(.destination(moves), "Which square?")
		case .illegal(let san):
			rejectSpokenMove(san, rawText: rawText)
		case .unheard:
			retryListeningAfterInvalidMove()
		}
	}

	private func isUnusableVoiceGameInput(_ readings: [String], game: VoiceGame) -> Bool {
		let cleaned = readings
			.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
			.filter { !$0.isEmpty }
		guard !cleaned.isEmpty else { return true }
		if cleaned.contains(where: { game.accepts($0, matcher: matcher) }) { return false }
		return cleaned.allSatisfy(isFillerOrNoise)
	}

	private func isFillerOrNoise(_ text: String) -> Bool {
		let words = VoiceCommandClassifier.words(in: text)
		guard !words.isEmpty else { return true }
		let fillers: Set<String> = [
			"uh", "um", "er", "ah", "eh", "hmm", "hm", "mm", "mmm",
			"mhm", "huh", "oh", "ooh", "ugh", "agh"
		]
		if words.allSatisfy({ fillers.contains($0) }) { return true }
		return words.count == 1 && words[0].count <= 2
	}

	private func askMoveQuestion(_ question: MoveQuestion, _ prompt: String) {
		moveQuestion = (question, prompt)
		currentState = .speakingResponse(prompt)
		synthesizer.playEarcon(.moveConfirmation)
		synthesizer.speak(prompt)
	}

	private func playSpokenMove(_ san: String, rawText: String) {
		if puzzleModeActive {
			processPuzzleMove(san: san)
		} else if let move = engine.makePlayerMove(san) {
			moveQuestion = nil
			lastHintAnnouncement = nil
			synthesizer.playEarcon(move.earcon)
			moveHistory.append("Player: \(san)")
			persistCheckpoint()
			let playerAnnouncement = "You played \(engine.spokenRepresentation(for: san))."
			if finishGameIfNeeded(moveAnnouncement: playerAnnouncement) { return }
			lastComputerAnnouncement = playerAnnouncement
			pendingAITurnAfterPlayerAnnouncement = san
			currentState = .speakingResponse(playerAnnouncement)
			synthesizer.speak(playerAnnouncement)
		} else {
			rejectSpokenMove(san, rawText: rawText)
		}
	}

	private func rejectSpokenMove(_ san: String, rawText: String) {
		let interpreted = san.hasPrefix("x")
			? "a pawn capture on \(ChessSpeechFormatting.square(String(san.dropFirst())))"
			: engine.spokenRepresentation(for: san)
		let message = engine.illegalMoveExplanation(for: san).map { "I heard \(rawText). \($0) Try again." }
			?? "I heard \(rawText) as \(interpreted), but that move isn't legal here. Try again."
		currentState = .moveRejected(reason: message)
		synthesizer.speak(message)
	}

	private func isHelpCommand(_ text: String) -> Bool {
		VoiceCommandClassifier.isHelpCommand(text)
	}

	private func isOverlongUtterance(_ text: String) -> Bool {
		VoiceCommandClassifier.isOverlongUtterance(text, isCrossword: voiceGame?.choice == .crossword)
	}

	private func announceHelp() {
		let message: String
		if let voiceGame {
			message = voiceGame.instructions + " Say repeat to hear the last response or restart for a new round or game type."
		} else if gameStarted {
			message = "Say a chess move such as Pawn to E Four. Other commands include hint, repeat, undo, revert to move three, and restart. For a readout, try call out the board, tell me rank four, show me the moves, call out the last three moves, or tell me where the black bishops are."
		} else if setupStage == .chessDifficulty {
			message = "Chess difficulties one to nine play Maia at 700 to 2000 Elo. Ten to twelve play Stockfish at about 2200 to 3000 Elo. Thirteen is full-strength Stockfish."
		} else {
			message = setupMessage
		}
		let help = message + " Say settings to change speech recognition or chess assistance. Say list voices to hear the available voices, list all voices for every installed voice, or change voice to a name."
		lastComputerAnnouncement = help
		currentState = .speakingResponse(help)
		synthesizer.speak(help)
	}

	private func isNewGameCommand(_ text: String) -> Bool {
		VoiceCommandClassifier.isNewGameCommand(text)
	}


	// Crossword generation runs off the main actor. A cancelled or stale result cannot replace a newer session.
	private var crosswordTask: Task<Void, Never>?
	private var crosswordWorker: Task<(CrosswordGame, CrosswordGame.Response)?, Never>?
	private var crosswordRequestID = UUID()

	private func cancelCrosswordResponse() {
		crosswordRequestID = UUID()
		crosswordWorker?.cancel()
		crosswordTask?.cancel()
		crosswordWorker = nil
		crosswordTask = nil
	}

	private func respondToCrossword(_ text: String, game: CrosswordGame) {
		cancelCrosswordResponse()
		let requestID = crosswordRequestID
		let history = moveHistory
		currentState = .thinking
		let worker = Task.detached(priority: .userInitiated) { () -> (CrosswordGame, CrosswordGame.Response)? in
			guard let lexicon = CrosswordLexicon.shared else { return nil }
			var next = game
			let response = next.respond(to: text, history: history, lexicon: lexicon)
			return (next, response)
		}
		crosswordWorker = worker
		crosswordTask = Task { [weak self] in
			let result = await worker.value
			guard let self, !Task.isCancelled, self.crosswordRequestID == requestID else { return }
			self.crosswordWorker = nil
			self.crosswordTask = nil
			guard let (next, response) = result else {
				self.announce("The Crossword dictionary is missing. Please reinstall the app.")
				return
			}
			self.voiceGame = .crossword(next)
			self.moveHistory.append(contentsOf: response.history)
			// Confirmations and physical-board handoff phases are part of the checkpoint too.
			self.persistCheckpoint()
			self.announce(response.message, readout: response.readAloud ? response.message : nil)
		}
	}

	private func announce(_ message: String, readout: String? = nil) {
		lastComputerAnnouncement = message
		currentState = .speakingResponse(message)
		if let readout {
			synthesizer.speakReadout(readout)
		} else {
			synthesizer.speak(message)
		}
	}

	private func makeSavedGameSnapshot() -> SavedGameSnapshot? {
		guard gameStarted else { return nil }
		let gameOverMessage: String?
		if case .gameOver(let message) = currentState { gameOverMessage = message }
		else { gameOverMessage = nil }
		return SavedGameSnapshot(
			mode: puzzleModeActive ? .puzzle : .standard,
			positionFEN: engine.board.position.fen,
			undoPositionFENs: engine.undoPositionFENs,
			selectedGameChoice: selectedGameChoice,
			playerColor: playerColor,
			difficulty: selectedDifficulty,
			moveHistory: moveHistory,
			lastComputerAnnouncement: lastComputerAnnouncement,
			lastMoveAnnouncement: lastMoveAnnouncement,
			lastHintAnnouncement: lastHintAnnouncement,
			announcedDangerSquares: announcedDangerSquares,
			puzzleID: activePuzzle?.id,
			puzzleSolutionIndex: puzzleSolutionIndex,
			puzzleSolved: puzzleSolved,
			usedPuzzleIDs: Array(usedPuzzleIDs),
			completedPuzzleIDs: Array(completedPuzzleIDs),
			gameOverMessage: gameOverMessage
		)
	}

	@discardableResult
	private func restore(_ snapshot: SavedGameSnapshot) -> Bool {
		let puzzle: ChessPuzzle?
		if snapshot.mode == .puzzle, let puzzleID = snapshot.puzzleID {
			puzzle = PuzzleLibrary.puzzle(id: puzzleID)
		} else {
			puzzle = nil
		}
		guard snapshot.mode == .standard || puzzle != nil,
			  engine.loadPosition(fen: snapshot.positionFEN, undoPositionFENs: snapshot.undoPositionFENs),
			  !snapshot.isFinished, !hasFinishedPosition else { return false }
		speechManager.stopListening()
		permissionTask?.cancel()
		recognitionTimeout?.cancel()
		pauseTask?.cancel()
		synthesizer.stopSpeaking()
		gameStarted = true
		selectedGameChoice = snapshot.mode == .puzzle ? .puzzle : snapshot.selectedGameChoice
		selectedDifficulty = snapshot.difficulty
		playerColor = snapshot.playerColor
		moveHistory = snapshot.moveHistory
		lastComputerAnnouncement = snapshot.lastComputerAnnouncement
		lastMoveAnnouncement = snapshot.mode == .standard
			? lastRecordedComputerMoveAnnouncement() ?? snapshot.lastMoveAnnouncement
			: snapshot.lastMoveAnnouncement
		lastHintAnnouncement = snapshot.lastHintAnnouncement
		announcedDangerSquares = snapshot.announcedDangerSquares ?? []
		startGameAfterColorAnnouncement = false
		activePuzzle = puzzle
		puzzleModeActive = snapshot.mode == .puzzle
		puzzleSelectionPending = false
		puzzleSolutionIndex = snapshot.puzzleSolutionIndex
		puzzleSolved = snapshot.puzzleSolved
		usedPuzzleIDs = Set(snapshot.usedPuzzleIDs)
		completedPuzzleIDs.formUnion(snapshot.completedPuzzleIDs)
		completedPuzzleIDs.formUnion(sessionStore.completedPuzzleIDs)
		sessionStore.saveCompletedPuzzleIDs(completedPuzzleIDs)
		boardReadRows = []
		boardReadActive = false
		boardReadAfterPuzzleRestore = snapshot.mode == .puzzle
		pendingDangerAnnouncement = nil
		transcript = ""
		let playerSide: Piece.Color = playerColor == .white ? .white : .black
		resumeAITurnAfterAnnouncement = snapshot.mode == .standard
			&& engine.board.position.sideToMove != playerSide
		let restoredMessage: String
		if let gameOverMessage = snapshot.gameOverMessage {
			restoredMessage = gameOverMessage
		} else if snapshot.mode == .puzzle {
			let progress = puzzleSolved ? " You solved it." : ""
			restoredMessage = "Puzzle restored.\(progress)"
		} else {
			restoredMessage = "Saved game restored."
		}
		lastComputerAnnouncement = restoredMessage
		currentState = snapshot.gameOverMessage.map(GameState.gameOver) ?? .speakingResponse(restoredMessage)
		synthesizer.speak(restoredMessage)
		sessionStore.saveCheckpoint(snapshot)
		return true
	}

	private func persistCheckpoint() {
		if let voiceGame {
			if voiceGame.result == nil {
				sessionStore.saveCheckpoint(SavedVoiceGameSnapshot(game: voiceGame, history: moveHistory))
			} else {
				sessionStore.clearCheckpoint()
			}
			return
		}
		guard !isFinishedSession else {
			sessionStore.clearCheckpoint()
			return
		}
		guard let snapshot = makeSavedGameSnapshot() else { return }
		sessionStore.saveCheckpoint(snapshot)
	}

	private var isFinishedSession: Bool {
		if puzzleSolved || hasFinishedPosition { return true }
		if case .gameOver = currentState { return true }
		return false
	}

	private var standardGameInProgress: Bool {
		gameStarted && !puzzleModeActive && !hasFinishedPosition
	}

	private var hasFinishedPosition: Bool {
		if case .checkmate = engine.board.state { return true }
		if case .draw = engine.board.state { return true }
		return false
	}

	private func isUndoCommand(_ text: String) -> Bool {
		VoiceCommandClassifier.isUndoCommand(text)
	}

	private func undoLastTurn() {
		let lastMoves = Array(moveHistory.suffix(2))
		guard engine.canUndoLastTurn,
			  lastMoves.count == 2,
			  lastMoves[0].hasPrefix("Player:"),
			  lastMoves[1].hasPrefix("AI:") else {
			let message = "There isn't a complete turn to undo yet."
			currentState = .speakingResponse(message)
			lastComputerAnnouncement = message
			synthesizer.speak(message)
			return
		}

		guard engine.undoLastMove(), engine.undoLastMove() else { return }
		moveHistory.removeLast(2)
		lastHintAnnouncement = nil
		lastMoveAnnouncement = lastRecordedComputerMoveAnnouncement()
		if !announcedDangerSquares.isEmpty { _ = currentDangers() }
		persistCheckpoint()
		let message = "Undone. Your move again."
		lastComputerAnnouncement = message
		currentState = .speakingResponse(message)
		synthesizer.speak(message)
	}

	private func handleReadoutCommand(_ command: SpokenReadoutCommand) {
		if !gameStarted || puzzleSelectionPending {
			guard case .moves = command else {
				announce("Start a game or puzzle to hear a board readout.")
				return
			}
		}
		switch command {
		case .board:
			beginBoardRead(purpose: .callout, mateIn: nil)
		case .rank(let rank):
			let message = engine.spokenBoardRow(rank: rank)
			announce(message, readout: message)
		case .pieces(let colour, let kind):
			announcePieceLocations(colour: colour, kind: kind)
		case .invalidRank:
			announce("Name a rank from one to eight. For example, tell me rank four.")
		case .invalidPieces:
			announce("Name a colour and piece. For example, where are the black bishops?")
		case .moves(let limit):
			callOutMoves(limit: limit)
		}
	}

	private func announcePieceLocations(colour: Piece.Color, kind: Piece.Kind) {
		let squares = engine.board.position.pieces.compactMap { piece in
			piece.color == colour && piece.kind == kind ? piece.square : nil
		}.sorted { $0.notation < $1.notation }
		let name = "\(colour.description.lowercased()) \(kind.description.lowercased())"
		guard !squares.isEmpty else {
			announce("There are no \(name)s on the board.")
			return
		}
		let leadIn = squares.count == 1 ? "The \(name) is on" : "The \(name)s are on"
		let locations = squares.map { $0.notation.uppercased() }
			.formatted(.list(type: .and).locale(Locale.current))
		let spokenLocations = squares.map { ChessSpeechFormatting.square($0.notation) }
			.joined(separator: ", ")
		announce("\(leadIn) \(locations).", readout: "\(leadIn) \(spokenLocations).")
	}

	private var recordedMoves: [(historyIndex: Int, author: MoveAuthor, san: String)] {
		moveHistory.enumerated().compactMap { index, entry in
			let parts = entry.split(separator: ":", maxSplits: 1)
			guard parts.count == 2, let author = MoveAuthor(rawValue: String(parts[0])) else { return nil }
			let san = parts[1].trimmingCharacters(in: .whitespaces)
			guard !san.isEmpty else { return nil }
			return (index, author, san)
		}
	}

	private func lastRecordedComputerMoveAnnouncement() -> String? {
		let moves = recordedMoves
		guard let index = moves.lastIndex(where: { $0.author == .computer }) else { return nil }
		let san = moves[index].san
		let assistance = effectiveAssistance
		let origin = assistance == .one ? engine.moveOrigin(for: san, at: index) : nil
		return engine.computerMoveAnnouncement(for: san, from: origin, assistance: assistance)
	}

	private func callOutMoves(limit: Int?) {
		let moves = recordedMoves
		guard !moves.isEmpty else {
			announce("No moves have been played yet.")
			return
		}
		let readout = moves.indices.suffix(limit ?? moves.count).map { index in
			let move = moves[index]
			return "Move \(index + 1), \(move.author.spokenPrefix) \(engine.spokenRepresentation(for: move.san))."
		}
		currentState = .speakingResponse("Reading moves…")
		synthesizer.speakReadout(readout.joined(separator: " "))
	}

	private func revertMoveArgument(_ text: String) -> String? {
		let words = text.lowercased().split(whereSeparator: \.isWhitespace)
		guard words.prefix(3).elementsEqual(["revert", "to", "move"]) else { return nil }
		return words.dropFirst(3).joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: ".,!?"))
	}

	private func spokenNumber(from argument: String, through maximum: Int) -> Int? {
		if let number = Int(argument) { return number }
		let words = normalizedCommand(argument).split(separator: " ").filter { $0 != "and" }
		guard !words.isEmpty else { return nil }
		let formatter = NumberFormatter()
		formatter.locale = Locale.current
		formatter.numberStyle = .spellOut
		return (1...maximum).first { number in
			guard let name = formatter.string(from: NSNumber(value: number)) else { return false }
			return normalizedCommand(name).split(separator: " ") == words
		}
	}

	private func requestRevert(to argument: String) {
		let moves = recordedMoves
		guard gameStarted, !moves.isEmpty else {
			announce("No moves have been played yet.")
			return
		}
		guard let number = spokenNumber(from: argument, through: moves.count), (1...moves.count).contains(number) else {
			announce("Say revert to move and a number from 1 to \(moves.count).")
			return
		}
		guard number < moves.count else {
			announce("You are already at move \(number).")
			return
		}
		askForSessionConfirmation(.revert(toMove: number))
	}

	private func revertToMove(_ number: Int) {
		let moves = recordedMoves
		guard number > 0, number < moves.count, engine.revert(toMove: number, fromMove: moves.count) else {
			announce("I couldn't restore the position after move \(number).")
			return
		}
		moveHistory.removeSubrange((moves[number - 1].historyIndex + 1)...)
		clearBoardRead()
		pendingDangerAnnouncement = nil
		lastHintAnnouncement = nil
		lastMoveAnnouncement = lastRecordedComputerMoveAnnouncement()
		if !announcedDangerSquares.isEmpty { _ = currentDangers() }
		let message = "Reverted to move \(number)."
		let opponentToMove = engine.board.position.sideToMove != playerColor.pieceColor
		if let puzzle = activePuzzle {
			puzzleSolutionIndex = number
			puzzleSolved = false
			if opponentToMove {
				playPuzzleReply(in: puzzle, after: message + " ")
				return
			}
		} else {
			resumeAITurnAfterAnnouncement = opponentToMove
		}
		announce(message)
		persistCheckpoint()
	}

	private func beginBoardRead(purpose: BoardReadPurpose, mateIn: Int?) {
		boardReadRows = engine.spokenBoardRows()
		boardReadIndex = 0
		boardReadActive = !boardReadRows.isEmpty
		boardCommandReminderPending = true
		boardReadPurpose = purpose
		boardReadMateCount = mateIn
		speakBoardReadRow()
	}

	private func speakBoardReadRow() {
		guard boardReadActive, boardReadRows.indices.contains(boardReadIndex) else { return }
		let isEmptyRank = boardReadRows[boardReadIndex].contains(" is empty.")
		let commandReminder = boardCommandReminderPending && !isEmptyRank
			? " Continue, repeat, previous, or cancel."
			: ""
		if !isEmptyRank { boardCommandReminderPending = false }
		let message = "\(boardReadRows[boardReadIndex])\(commandReminder)"
		lastComputerAnnouncement = message
		currentState = .speakingResponse(message)
		synthesizer.speakReadout(message)
	}

	private func handleBoardReadCommand(_ text: String) {
		switch normalizedCommand(text) {
		case "continue", "next", "okay", "ok":
			if boardReadIndex + 1 < boardReadRows.count {
				boardReadIndex += 1
				speakBoardReadRow()
			} else {
				finishBoardRead()
			}
		case "previous", "back":
			if boardReadIndex > 0 {
				boardReadIndex -= 1
				speakBoardReadRow()
			}
		case "repeat", "repeat that", "say again":
			speakBoardReadRow()
		case "cancel", "stop", "cancel board":
			boardReadActive = false
			boardReadRows = []
			boardCommandReminderPending = false
			boardReadPurpose = nil
			boardReadMateCount = nil
			let message = "Board reading cancelled."
			lastComputerAnnouncement = message
			currentState = .speakingResponse(message)
			synthesizer.speak(message)
		default:
			let message = "Say continue, repeat, or cancel."
			lastComputerAnnouncement = message
			currentState = .speakingResponse(message)
			synthesizer.speak(message)
		}
	}

	private func finishBoardRead() {
		boardReadActive = false
		boardReadRows = []
		boardCommandReminderPending = false
		boardReadPurpose = nil
		boardReadMateCount = nil
		let message: String
		if activePuzzle != nil, let mateCount = activePuzzleMateCount {
			let mateCountText = spokenMateCount(mateCount)
			let progress = puzzleSolved ? "You solved it." : "Your move. Find the mate."
			message = "Puzzle. You are playing \(playerColor.rawValue). Find mate in \(mateCountText). \(progress)"
		} else {
			message = "That is the full board."
		}
		lastComputerAnnouncement = message
		currentState = .speakingResponse(message)
		synthesizer.speak(message)
	}

	private func normalizedCommand(_ text: String) -> String {
		VoiceCommandClassifier.normalizedCommand(text)
	}

	private func isPuzzleStartCommand(_ text: String) -> Bool {
		VoiceCommandClassifier.isPuzzleStartCommand(text)
	}

	private func isCancelPuzzleCommand(_ text: String) -> Bool {
		VoiceCommandClassifier.isCancelPuzzleCommand(text)
	}

	private func isNextPuzzleCommand(_ text: String) -> Bool {
		VoiceCommandClassifier.isNextPuzzleCommand(text)
	}

	private func startPuzzleMode(mateIn: Int?) {
		speechManager.stopListening()
		permissionTask?.cancel()
		recognitionTimeout?.cancel()
		pauseTask?.cancel()
		synthesizer.stopSpeaking()
		clearPuzzleMode()
		sessionStore.clearCheckpoint()
		pendingDangerAnnouncement = nil
		announcedDangerSquares = []
		gameStarted = true
		selectedGameChoice = .puzzle
		moveHistory = []
		transcript = ""
		if let mateIn {
			selectedPuzzleMate = puzzleMateChoice(for: mateIn)
			loadNextPuzzle(mateIn: mateIn)
		} else {
			puzzleModeActive = true
			puzzleSelectionPending = true
			let message = "Puzzle mode. Would you like mate in one, two or three?"
			lastComputerAnnouncement = message
			currentState = .speakingResponse(message)
			synthesizer.speak(message)
		}
	}

	private func selectPuzzleDifficulty(from text: String) {
		let words = Set(normalizedCommand(text).split(separator: " ").map(String.init))
		if words.isDisjoint(with: ["one", "1", "single"])
			&& words.isDisjoint(with: ["two", "2"])
			&& words.isDisjoint(with: ["three", "3"]) {
			if words.contains("cancel") { beginNewGameSetup(); return }
			let message = "Please say mate in one, two or three."
			lastComputerAnnouncement = message
			currentState = .speakingResponse(message)
			synthesizer.speak(message)
			return
		}
		puzzleSelectionPending = false
		let mateIn = !words.isDisjoint(with: ["three", "3"])
			? 3
			: words.isDisjoint(with: ["one", "1", "single"]) ? 2 : 1
		selectedPuzzleMate = puzzleMateChoice(for: mateIn)
		loadNextPuzzle(mateIn: mateIn)
	}

	private func loadNextPuzzle(mateIn: Int) {
		let available = PuzzleLibrary.puzzles(mateIn: mateIn)
		guard !available.isEmpty else {
			puzzleModeActive = false
			gameStarted = false
			let message = "I couldn't load the puzzle set. Please start a new game."
			lastComputerAnnouncement = message
			currentState = .speakingResponse(message)
			synthesizer.speak(message)
			return
		}
		let incomplete = available.filter { !completedPuzzleIDs.contains($0.id) }
		var candidates = incomplete.filter { !usedPuzzleIDs.contains($0.id) }
		if candidates.isEmpty {
			usedPuzzleIDs.removeAll()
			candidates = incomplete.isEmpty ? available : incomplete
		}
		guard let puzzle = candidates.first, puzzle.moves.count >= 2,
			  engine.loadPosition(fen: puzzle.fen),
			  let openingMove = engine.applyAIMove(puzzle.moves[0]) else {
			puzzleModeActive = false
			gameStarted = false
			let message = "I couldn't set up that puzzle. Please try another."
			lastComputerAnnouncement = message
			currentState = .speakingResponse(message)
			synthesizer.speak(message)
			return
		}
		usedPuzzleIDs.insert(puzzle.id)
		activePuzzle = puzzle
		puzzleModeActive = true
		puzzleSelectionPending = false
		puzzleSolutionIndex = 1
		puzzleSolved = false
		playerColor = engine.board.position.sideToMove == .white ? .white : .black
		lastHintAnnouncement = nil
		moveHistory = ["Puzzle: Mate in \(mateIn)", "Position: \(openingMove.san)"]
		persistCheckpoint()
		beginBoardRead(purpose: .puzzle, mateIn: mateIn)
	}

	private func processPuzzleMove(san: String) {
		guard let puzzle = activePuzzle else { return }
		guard !san.isEmpty, let spokenUCI = engine.uciMove(forSAN: san) else {
			retryListeningAfterInvalidMove()
			return
		}
		let isExpected = puzzle.moves.indices.contains(puzzleSolutionIndex)
			&& spokenUCI == puzzle.moves[puzzleSolutionIndex].lowercased()
		let isAlternateMate = activePuzzleMateCount == 1 && engine.checkmatesWithSAN(san)
		guard isExpected || isAlternateMate, let move = engine.makePlayerMove(san) else {
			let message = "That move misses mate. Try again."
			lastComputerAnnouncement = message
			currentState = .moveRejected(reason: message)
			synthesizer.speak(message)
			return
		}
		lastHintAnnouncement = nil
		moveQuestion = nil
		moveHistory.append("Player: \(san)")
		synthesizer.playEarcon(move.earcon)
		if case .checkmate = engine.board.state {
			puzzleSolved = true
			markActivePuzzleCompleted()
			persistCheckpoint()
			let message = "Correct. Checkmate. Say next puzzle for another one, or cancel puzzle to leave puzzle mode."
			lastComputerAnnouncement = message
			currentState = .speakingResponse(message)
			synthesizer.speak(message)
			return
		}
		puzzleSolutionIndex += 1
		playPuzzleReply(in: puzzle)
	}

	private func playPuzzleReply(in puzzle: ChessPuzzle, after prefix: String = "") {
		guard puzzle.moves.indices.contains(puzzleSolutionIndex),
			  let reply = engine.applyAIMove(puzzle.moves[puzzleSolutionIndex]) else {
			puzzleSolved = true
			markActivePuzzleCompleted()
			persistCheckpoint()
			let message = prefix + "Correct. You found the solution. Say next puzzle for another one."
			lastComputerAnnouncement = message
			currentState = .speakingResponse(message)
			synthesizer.speak(message)
			return
		}
		moveHistory.append("Opponent: \(reply.san)")
		pendingAIMoveEarcon = reply.earcon
		puzzleSolutionIndex += 1
		persistCheckpoint()
		let message = prefix + "The opponent plays \(engine.spokenRepresentation(for: reply.san)). Your move."
		lastComputerAnnouncement = message
		currentState = .speakingResponse(message)
		synthesizer.speak(message)
	}

	private func markActivePuzzleCompleted() {
		guard let puzzleID = activePuzzle?.id else { return }
		completedPuzzleIDs.insert(puzzleID)
		sessionStore.recordCompletedPuzzle(puzzleID)
	}

	private var activePuzzleMateCount: Int? {
		guard let themes = activePuzzle?.themes else { return nil }
		if themes.split(separator: " ").contains("mateIn1") { return 1 }
		if themes.split(separator: " ").contains("mateIn2") { return 2 }
		if themes.split(separator: " ").contains("mateIn3") { return 3 }
		return nil
	}

	private func puzzleMateChoice(for mateCount: Int) -> PuzzleMateChoice {
		switch mateCount {
		case 1: .one
		case 2: .two
		default: .three
		}
	}

	private func spokenMateCount(_ mateCount: Int) -> String {
		switch mateCount {
		case 1: "one"
		case 2: "two"
		default: "three"
		}
	}

	private func clearBoardRead() {
		boardReadAfterPuzzleRestore = false
		boardReadRows = []
		boardReadIndex = 0
		boardReadActive = false
		boardCommandReminderPending = false
		boardReadPurpose = nil
		boardReadMateCount = nil
	}

	private func clearPuzzleMode() {
		clearBoardRead()
		moveQuestion = nil
		lastHintAnnouncement = nil
		puzzleSelectionPending = false
		puzzleModeActive = false
		activePuzzle = nil
		puzzleSolutionIndex = 1
		puzzleSolved = false
		usedPuzzleIDs = []
	}

	private func processVoiceSetupCommand(_ text: String) {
		let phrase = normalizedCommand(text)
		let words = Set(phrase.split(separator: " ").map(String.init))
		if isRepeatCommand(text) {
			announce(setupMessage)
			return
		}
		if isSetupBackCommand(phrase) {
			askForSetupGame()
			return
		}
		if let game = setupGame(from: words) {
			switch game {
			case .chess:
				chooseChessMode(from: words)
			case .checkers:
				selectedGameChoice = .checkers
				chooseVoiceGameDifficulty(from: words)
			case .crossword:
				selectedGameChoice = .crossword
				chooseVoiceGameDifficulty(from: words)
			case .connectFour:
				selectedGameChoice = .connectFour
				chooseVoiceGameDifficulty(from: words)
			case .hangman:
				selectedGameChoice = .hangman
				chooseVoiceGameDifficulty(from: words)
			}
			return
		}

		switch setupStage {
		case .game:
			askForSetupGame()
		case .chessMode:
			chooseChessMode(from: words)
		case .chessDifficulty:
			if chessMode(from: words) != nil {
				chooseChessMode(from: words)
			} else {
				chooseChessDifficulty(from: words)
			}
		case .voiceGameDifficulty:
			chooseVoiceGameDifficulty(from: words)
		case .puzzleMate:
			if chessMode(from: words) != nil {
				chooseChessMode(from: words)
			} else {
				choosePuzzleMate(from: words)
			}
		case .confirmation:
			if !words.isDisjoint(with: ["yes", "yeah", "yep", "correct", "start"]) {
				startNewGame()
			} else if !words.isDisjoint(with: ["no", "nope"]) {
				askForSetupGame()
			} else {
				askForGameConfirmation()
			}
		}
	}

	private func isSetupBackCommand(_ phrase: String) -> Bool {
		["back", "cancel", "cancel puzzle", "stop puzzle", "quit puzzle"].contains(phrase)
	}

	private func setupGame(from words: Set<String>) -> SetupGame? {
		var games: [SetupGame] = []
		if words.contains("chess") { games.append(.chess) }
		if !words.isDisjoint(with: ["checkers", "draughts", "drafts"]) { games.append(.checkers) }
		if words.contains("hangman") || words.isSuperset(of: ["hang", "man"]) { games.append(.hangman) }
		if words.contains("connect"), !words.isDisjoint(with: ["four", "4", "for"]) { games.append(.connectFour) }
		if words.contains("crossword") || words.isSuperset(of: ["cross", "word"]) { games.append(.crossword) }
		return games.count == 1 ? games.first : nil
	}

	private func chessMode(from words: Set<String>) -> GameChoice? {
		let modes: [GameChoice] = [.white, .black, .random, .puzzle]
		let choices = modes.filter { words.contains($0.rawValue.lowercased()) }
		return choices.count == 1 ? choices.first : nil
	}

	private func chooseChessMode(from words: Set<String>) {
		guard let mode = chessMode(from: words) else {
			speakSetupPrompt("For chess, say white, black, random, or puzzle.", stage: .chessMode)
			return
		}
		selectedGameChoice = mode
		let options = words.subtracting(["to", "too", "for"])
		if mode == .puzzle {
			choosePuzzleMate(from: options)
		} else {
			chooseChessDifficulty(from: options)
		}
	}

	private func chooseChessDifficulty(from words: Set<String>) {
		guard let difficulty = parseDifficulty(from: words) else {
			speakSetupPrompt("Choose chess difficulty from one to thirteen.", stage: .chessDifficulty)
			return
		}
		selectedDifficulty = difficulty
		askForGameConfirmation()
	}

	private func choosePuzzleMate(from words: Set<String>) {
		guard let mate = parsePuzzleMate(from: words) else {
			speakSetupPrompt("Choose mate in one, two, or three.", stage: .puzzleMate)
			return
		}
		selectedPuzzleMate = mate
		askForGameConfirmation()
	}

	private func parsePuzzleMate(from words: Set<String>) -> PuzzleMateChoice? {
		if !words.isDisjoint(with: ["one", "won", "1", "single"]) { return .one }
		if !words.isDisjoint(with: ["two", "to", "too", "2"]) { return .two }
		if !words.isDisjoint(with: ["three", "3"]) { return .three }
		return nil
	}

	private func chooseVoiceGameDifficulty(from words: Set<String>) {
		if let difficulty = VoiceGameDifficulty.spokenChoice(from: words) {
			selectedVoiceGameDifficulty = difficulty
			askForGameConfirmation()
			return
		}
		let message: String
		if selectedGameChoice == .checkers {
			message = "Choose Checkers difficulty. Say easy, normal, or hard."
		} else if selectedGameChoice == .connectFour {
			message = "Choose Connect Four difficulty. Say easy, normal, or hard."
		} else if selectedGameChoice == .crossword {
			message = "Choose Crossword difficulty. Say easy, normal, or hard."
		} else {
			let choices = VoiceGameDifficulty.allCases.map {
				"\($0.rawValue), \(HangmanGame.allowedMisses(for: $0)) misses"
			}
			message = "Choose Hangman difficulty. \(choices.joined(separator: ". "))."
		}
		speakSetupPrompt(message, stage: .voiceGameDifficulty)
	}

	private func parseDifficulty(from words: Set<String>) -> ChessDifficulty? {
		if !words.isDisjoint(with: ["one", "won", "1"]) { return .one }
		if !words.isDisjoint(with: ["two", "too", "to", "2"]) { return .two }
		if !words.isDisjoint(with: ["three", "3"]) { return .three }
		if !words.isDisjoint(with: ["four", "for", "4"]) { return .four }
		if !words.isDisjoint(with: ["five", "5"]) { return .five }
		if !words.isDisjoint(with: ["six", "6"]) { return .six }
		if !words.isDisjoint(with: ["seven", "7"]) { return .seven }
		if !words.isDisjoint(with: ["eight", "ate", "8"]) { return .eight }
		if !words.isDisjoint(with: ["nine", "9"]) { return .nine }
		if !words.isDisjoint(with: ["ten", "10"]) { return .ten }
		if !words.isDisjoint(with: ["eleven", "11"]) { return .eleven }
		if !words.isDisjoint(with: ["twelve", "12"]) { return .twelve }
		if !words.isDisjoint(with: ["thirteen", "13"]) { return .thirteen }
		return nil
	}

	private func askForGameConfirmation() {
		let message: String
		if selectedGameChoice == .hangman {
			let misses = HangmanGame.allowedMisses(for: selectedVoiceGameDifficulty)
			message = "Hangman on \(selectedVoiceGameDifficulty.rawValue). You can miss \(misses) times. Shall I start?"
		} else if selectedGameChoice == .checkers {
			message = "Checkers on \(selectedVoiceGameDifficulty.rawValue). Shall I start?"
		} else if selectedGameChoice == .connectFour {
			message = "Connect Four on \(selectedVoiceGameDifficulty.rawValue). Shall I start?"
		} else if selectedGameChoice == .crossword {
			message = "Crossword on \(selectedVoiceGameDifficulty.rawValue), using our open word dictionary. Shall I start?"
		} else if selectedGameChoice == .puzzle {
			let mateCount = spokenMateCount(selectedPuzzleMate.mateCount)
			message = "Chess puzzle, mate in \(mateCount). Shall I start?"
		} else {
			let color = selectedGameChoice == .random ? "a random colour" : selectedGameChoice.rawValue.lowercased()
			let opponent: String
			if let elo = selectedDifficulty.maiaElo {
				opponent = "level \(selectedDifficulty.rawValue) Maia, \(elo) Elo"
			} else if let elo = selectedDifficulty.estimatedStockfishElo {
				opponent = "level \(selectedDifficulty.rawValue) Stockfish, about \(elo) Elo"
			} else {
				opponent = "level \(selectedDifficulty.rawValue) Stockfish, full strength"
			}
			message = "You will play chess as \(color) against \(opponent). Shall I start?"
		}
		speakSetupPrompt(message, stage: .confirmation)
	}
	
	private func retryListeningAfterInvalidMove() {
		let heard = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
		let message = heard.isEmpty
			? "I didn't hear a move. Try again."
			: "I heard \(heard). Try again."
		currentState = .moveRejected(reason: message)
		synthesizer.speak(message)
	}

	private func isRepeatCommand(_ text: String) -> Bool {
		VoiceCommandClassifier.isRepeatCommand(text)
	}

	private func isHintCommand(_ text: String) -> Bool {
		VoiceCommandClassifier.isHintCommand(text)
	}

	private func requestHint() {
		currentState = .thinking
		let fen = engine.board.position.fen
		Task { @MainActor [weak self] in
			guard let self else { return }
			do {
				let uciMove = try await stockfish.bestMove(fen: fen, difficulty: .thirteen)
				guard case .thinking = currentState,
					  let san = engine.sanForUCIMove(uciMove) else { return }
				let message = "One suggestion is \(engine.spokenRepresentation(for: san))."
				lastHintAnnouncement = message
				announce(message)
				persistCheckpoint()
			} catch {
				guard case .thinking = currentState else { return }
				let message = "I couldn't find a suggestion right now. Try again."
				lastComputerAnnouncement = message
				currentState = .speakingResponse(message)
				synthesizer.speak(message)
			}
		}
	}

	private func repeatHintOrMove() {
		guard let announcement = lastHintAnnouncement ?? lastMoveAnnouncement else {
			let message = "I haven't announced a move yet."
			currentState = .speakingResponse(message)
			synthesizer.speak(message)
			return
		}
		recognitionTimeout?.cancel()
		pauseTask?.cancel()
		speechManager.stopListening()
		currentState = .speakingResponse(announcement)
		synthesizer.speak(announcement)
	}

	private func processAITurn(playerSan: String?) {
		currentState = .thinking
		let difficulty = selectedDifficulty
		if let maiaElo = difficulty.maiaElo {
			let positionHistoryFENs = engine.positionHistoryFENs
			let legalUCIMoves = engine.legalUCIMoves
			Task { @MainActor [weak self] in
				guard let self else { return }
				do {
					let uciMove = try await maia.bestMove(
						positionHistoryFENs: positionHistoryFENs,
						legalUCIMoves: legalUCIMoves,
						elo: maiaElo
					)
					guard case .thinking = currentState,
						  let aiMove = engine.applyAIMove(uciMove) else { return }
					announceAIMove(aiMove, respondingTo: playerSan)
				} catch {
					guard case .thinking = currentState else { return }
					let message = "Maia couldn't calculate a move. \(error.localizedDescription) Please start a new game."
					currentState = .gameOver(message)
					lastComputerAnnouncement = message
					synthesizer.speak(message)
				}
			}
			return
		}
		let fen = engine.board.position.fen
		Task { @MainActor [weak self] in
			guard let self else { return }
			do {
				let uciMove = try await stockfish.bestMove(fen: fen, difficulty: difficulty)
				guard case .thinking = currentState,
					  let aiMove = engine.applyAIMove(uciMove) else { return }
				announceAIMove(aiMove, respondingTo: playerSan)
			} catch {
				guard case .thinking = currentState else { return }
				let message = "Stockfish couldn't calculate a move. \(error.localizedDescription) Please start a new game."
				currentState = .gameOver(message)
				lastComputerAnnouncement = message
				synthesizer.speak(message)
			}
		}
	}

	private func announceAIMove(_ aiMove: Move, respondingTo playerSan: String?) {
		moveHistory.append("AI: \(aiMove.san)")
		pendingAIMoveEarcon = aiMove.earcon
		let assistance = effectiveAssistance
		let moveAnnouncement = engine.computerMoveAnnouncement(for: aiMove.san, from: aiMove.start, assistance: assistance)
		lastMoveAnnouncement = moveAnnouncement
		if finishGameIfNeeded(moveAnnouncement: moveAnnouncement) { return }
		pendingDangerAnnouncement = currentDangers().first { !announcedDangerSquares.contains($0.square) }

		let playerAnnouncement = playerSan.map { "You played \(engine.spokenRepresentation(for: $0)). " } ?? ""
		lastComputerAnnouncement = playerAnnouncement + moveAnnouncement
		currentState = .speakingResponse(moveAnnouncement)
		persistCheckpoint()
		synthesizer.speak(moveAnnouncement)
	}

	private func currentDangers() -> [ChessEngineManager.ImmediateDanger] {
		let color: Piece.Color = playerColor == .white ? .white : .black
		// Track all continuing threats even when the chosen assist level hides some,
		// so changing settings does not repeat a warning already given.
		guard let threats = engine.immediateDangers(for: color, assistance: .one) else {
			return []
		}
		announcedDangerSquares.formIntersection(threats.map(\.square))
		return threats.filter {
			effectiveAssistance.warnsOfDanger(pieceValue: engine.pieceValue($0.victim.kind), materialLoss: $0.materialLoss)
		}
	}

	private func announcePendingDanger() -> Bool {
		guard let danger = pendingDangerAnnouncement else { return false }
		pendingDangerAnnouncement = nil
		announcedDangerSquares.insert(danger.square)
		let announcement = danger.announcement
		currentState = .speakingResponse(announcement)
		persistCheckpoint()
		synthesizer.speak(announcement)
		return true
	}
	
	private func finishGameIfNeeded(moveAnnouncement: String? = nil) -> Bool {
		let result: String
		switch engine.board.state {
		case .checkmate(let matedColor):
			let winningColor = matedColor.opposite
			let playerWon = playerColor.pieceColor.map { winningColor == $0 } ?? false
			result = playerWon ? "Checkmate. You win." : "Checkmate. I win."
		case .draw: result = "Draw."
		default: return false
		}
		currentState = .gameOver(result)
		let speechText = moveAnnouncement.map { $0 + " " + result } ?? result
		lastComputerAnnouncement = speechText
		persistCheckpoint()
		synthesizer.speak(speechText)
		return true
	}

	private func handleSpeechFinished() {
		guard permissionIssue == nil else { return }
		if let next = voiceSamples.first {
			voiceSamples.removeFirst()
			synthesizer.speak(next.text, voiceIdentifier: next.identifier)
			return
		}
		if settingsPresented {
			if case .speakingResponse = currentState { startPlayerTurn() }
			return
		}
		if let earcon = pendingAIMoveEarcon {
			pendingAIMoveEarcon = nil
			synthesizer.playEarcon(earcon) { [weak self] in
				self?.handleSpeechFinished()
			}
			return
		}
		switch currentState {
		case .speakingResponse where pendingSessionConfirmation != nil:
			startPlayerTurn()
		case .speakingResponse:
			if let playerSan = pendingAITurnAfterPlayerAnnouncement {
				pendingAITurnAfterPlayerAnnouncement = nil
				processAITurn(playerSan: playerSan)
				return
			}
			if announcePendingDanger() { return }
			if boardReadAfterPuzzleRestore {
				boardReadAfterPuzzleRestore = false
				beginBoardRead(purpose: .callout, mateIn: nil)
				return
			}
			if boardReadActive,
			   boardReadRows.indices.contains(boardReadIndex),
			   boardReadRows[boardReadIndex].contains(" is empty.") {
				if boardReadIndex + 1 < boardReadRows.count {
					boardReadIndex += 1
					speakBoardReadRow()
					return
				}
				finishBoardRead()
				return
			}
			currentState = .waitingForPlayer
			if startGameAfterColorAnnouncement {
				startGameAfterColorAnnouncement = false
				if playerColor == .white {
					startPlayerTurn()
				} else {
					processAITurn(playerSan: nil)
				}
			} else if resumeAITurnAfterAnnouncement {
				resumeAITurnAfterAnnouncement = false
				processAITurn(playerSan: nil)
			} else {
				startPlayerTurn()
			}
		case .moveRejected, .gameOver:
			currentState = .waitingForPlayer
			startPlayerTurn()
		default:
			break
		}
	}
}
