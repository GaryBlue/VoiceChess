import Foundation
import Speech
@preconcurrency import AVFoundation
import Accelerate
import os

/// Tracks whether a microphone tap still belongs to the active capture. The
/// audio tap runs on a realtime queue, so it needs a lock-protected flag rather
/// than MainActor state.
private nonisolated final class AudioCaptureToken: @unchecked Sendable {
	private let lock = NSLock()
	private var valid = true

	var isValid: Bool {
		lock.lock()
		defer { lock.unlock() }
		return valid
	}

	func invalidate() {
		lock.lock()
		valid = false
		lock.unlock()
	}
}

final class SpeechRecognizerManager {
	typealias Backend = SpeechBackend

	static func configure(_ request: SFSpeechRecognitionRequest, contextualStrings: [String], offlineOnly: Bool = false) {
		request.shouldReportPartialResults = true
		request.taskHint = .dictation
		request.contextualStrings = Array(contextualStrings.prefix(100))
		request.requiresOnDeviceRecognition = offlineOnly
	}

	var offlineOnly = AppSettings.shared.offlineOnly {
		didSet {
			guard oldValue != offlineOnly else { return }
			stopListening()
			useFallback = false
		}
	}

	private func checkLegacyPolicy(_ recognizer: SFSpeechRecognizer) throws {
		guard AppSettings.allowsLegacyRecognition(offlineOnly: offlineOnly,
											 supportsOnDevice: recognizer.supportsOnDeviceRecognition) else {
			throw RecordingError("Offline speech recognition is unavailable for this device or language. Use Settings to turn offline-only recognition off, or download language support while connected.")
		}
	}

	nonisolated static func rankedTranscripts(_ result: SFSpeechRecognitionResult) -> [String] {
		var seen = Set<String>()
		return ([result.bestTranscription] + result.transcriptions).map(\.formattedString)
			.filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
	}

	private let recognizer = SFSpeechRecognizer()
	private var request: SFSpeechAudioBufferRecognitionRequest?
	private var task: SFSpeechRecognitionTask?
	private var liveTranscription: LiveSpeechTranscription?
	private var engine: AVAudioEngine?
	private var activeCaptureID: UUID?
	private var captureToken: AudioCaptureToken?
	private var useFallback = false
	private(set) var backend: Backend?

	#if DEBUG
	private let debugRecordingPlayer = DebugRecordingPlayer()
	private var debugRecordingFile: AVAudioFile?
	private var debugRecordingURL: URL?
	private var debugRecordingFrameCount = 0
	private var lastRecordingURL: URL?
	#endif

	nonisolated func requestMicrophonePermission() async -> Bool {
		#if os(macOS)
		return await AVCaptureDevice.requestAccess(for: .audio)
		#else
		return await AVAudioApplication.requestRecordPermission()
		#endif
	}

	nonisolated func requestSpeechRecognitionPermission() async -> Bool {
		await withCheckedContinuation { continuation in
			SFSpeechRecognizer.requestAuthorization { status in
				continuation.resume(returning: status == .authorized)
			}
		}
	}

	var microphoneName: String {
		#if os(iOS) || os(visionOS)
		return AVAudioSession.sharedInstance().currentRoute.inputs.first?.portName ?? "Microphone"
		#else
		return "Microphone"
		#endif
	}

	func startListening(contextualStrings: [String] = [],
						onLevel: @escaping @MainActor (Float) -> Void,
						onResult: @escaping ([String], Bool, Error?) -> Void) async throws {
		stopListening()
		let captureID = UUID()
		activeCaptureID = captureID
		do {
			if let transcriber = try await prepareSpeechTranscriber() {
				try checkCapture(captureID)
				do {
					try await startCapture(captureID, transcriber: transcriber, contextualStrings: contextualStrings,
										   onLevel: onLevel, onResult: onResult)
					return
				} catch is CancellationError {
					throw CancellationError()
				} catch {
					try checkCapture(captureID)
					useFallback = true
					releaseCapture()
					VoiceBoardLog.speech.error("SpeechTranscriber could not start: \(error.localizedDescription, privacy: .public)")
				}
			}
			try checkCapture(captureID)
			guard let recognizer, recognizer.isAvailable else {
				throw RecordingError("Speech recognition is unavailable.")
			}
			try checkLegacyPolicy(recognizer)
			let authorized = await requestSpeechRecognitionPermission()
			try checkCapture(captureID)
			guard authorized else {
				throw RecordingError("Allow Speech Recognition in Settings to use the fallback recognizer.")
			}
			try await startCapture(captureID, transcriber: nil, contextualStrings: contextualStrings,
								   onLevel: onLevel, onResult: onResult)
		} catch {
			if activeCaptureID == captureID { stopListening() }
			throw error
		}
	}

	private func prepareSpeechTranscriber() async throws -> SpeechTranscriber? {
		guard !useFallback, SpeechTranscriber.isAvailable,
			  let locale = await SpeechTranscriber.supportedLocale(equivalentTo: recognizer?.locale ?? .current) else {
			return nil
		}
		try Task.checkCancellation()
		let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [],
											reportingOptions: [.alternativeTranscriptions, .volatileResults], attributeOptions: [])
		do {
			if let installation = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
				try await installation.downloadAndInstall()
			}
			try Task.checkCancellation()
			return transcriber
		} catch {
			try Task.checkCancellation()
			useFallback = true
			VoiceBoardLog.speech.error("SpeechTranscriber model is unavailable: \(error.localizedDescription, privacy: .public)")
			return nil
		}
	}

	private func checkCapture(_ captureID: UUID) throws {
		try Task.checkCancellation()
		guard activeCaptureID == captureID else { throw CancellationError() }
	}

	private func startCapture(_ captureID: UUID, transcriber: SpeechTranscriber?, contextualStrings: [String],
							  onLevel: @escaping @MainActor (Float) -> Void,
							  onResult: @escaping ([String], Bool, Error?) -> Void) async throws {
		try await AudioSessionManager.shared.activate(.recording)
		try checkCapture(captureID)
		let token = AudioCaptureToken()
		captureToken = token
		let engine = AVAudioEngine()
		let input = engine.inputNode
		let format = input.outputFormat(forBus: 0)
		guard format.sampleRate > 0, format.channelCount > 0 else {
			throw RecordingError("Connect or select a microphone and try again.")
		}

		#if DEBUG
		startDebugRecording(format: format)
		#endif

		if let transcriber {
			let live = try await LiveSpeechTranscription(transcriber: transcriber, inputFormat: format) { [weak self] readings, finished, error in
				guard let self, activeCaptureID == captureID, backend == .speechTranscriber else { return }
				if let error {
					fallBackAfterTranscriptionFailure()
					VoiceBoardLog.speech.error("SpeechTranscriber failed: \(error.localizedDescription, privacy: .public)")
				}
				onResult(readings, finished, error)
			}
			try checkCapture(captureID)
			liveTranscription = live
			backend = .speechTranscriber
		} else if let recognizer {
			try checkLegacyPolicy(recognizer)
			let request = SFSpeechAudioBufferRecognitionRequest()
			Self.configure(request, contextualStrings: contextualStrings, offlineOnly: offlineOnly)
			self.request = request
			backend = .legacy
			task = Self.startLegacyRecognition(recognizer: recognizer, request: request, token: token,
											  isCurrent: { [weak self, weak request] in
												  guard let self, let request else { return false }
												  return self.request === request && self.activeCaptureID == captureID
											  },
											  onResult: { readings, finished, error in
												  onResult(readings, finished, error)
											  })
		}

		Self.installAudioTap(on: input, format: format, token: token, onLevel: onLevel) { [weak self] copied in
			guard let self, self.activeCaptureID == captureID, self.engine != nil else { return }
			self.liveTranscription?.append(copied.buffer)
			self.request?.append(copied.buffer)
			#if DEBUG
			self.appendDebugRecording(copied.buffer)
			#endif
		}
		self.engine = engine
		engine.prepare()
		try engine.start()
		liveTranscription?.start()
	}

	@discardableResult
	func fallBackAfterTranscriptionFailure() -> Bool {
		guard backend == .speechTranscriber else { return false }
		useFallback = true
		return true
	}

	private func stopMicrophone() {
		captureToken?.invalidate()
		captureToken = nil
		engine?.stop()
		engine?.inputNode.removeTap(onBus: 0)
		self.engine = nil
		#if DEBUG
		finishDebugRecording()
		#endif
		AudioSessionManager.shared.end(.recording)
	}

	/// Replays the most recent microphone capture. Debug builds only; the
	/// toolbar exposes this to compare what the recognizer heard.
	@discardableResult
	func replayLastRecording() -> Bool {
		#if DEBUG
		guard let lastRecordingURL else { return false }
		debugRecordingPlayer.stop()
		Task { @MainActor [weak self] in
			guard let self else { return }
			do {
				try await debugRecordingPlayer.play(lastRecordingURL)
			} catch {
				VoiceBoardLog.audio.error("Unable to replay the last recording: \(error.localizedDescription, privacy: .public)")
			}
		}
		return true
		#else
		return false
		#endif
	}

	func finishAudio() {
		guard engine != nil else { return }
		stopMicrophone()
		request?.endAudio()
		liveTranscription?.finish()
	}

	func resetCapture() {
		stopListening()
	}

	func stopListening() {
		activeCaptureID = nil
		releaseCapture()
	}

	private func releaseCapture() {
		backend = nil
		stopMicrophone()
		request?.endAudio()
		request = nil
		task?.cancel()
		task = nil
		liveTranscription?.cancel()
		liveTranscription = nil
	}

	#if DEBUG
	private func startDebugRecording(format: AVAudioFormat) {
		finishDebugRecording()
		debugRecordingPlayer.stop()
		let url = FileManager.default.temporaryDirectory
			.appendingPathComponent("VoiceBoard-recording-\(UUID().uuidString).caf")
		do {
			debugRecordingFile = try AVAudioFile(
				forWriting: url,
				settings: format.settings,
				commonFormat: format.commonFormat,
				interleaved: format.isInterleaved
			)
			debugRecordingURL = url
			debugRecordingFrameCount = 0
		} catch {
			debugRecordingFile = nil
			debugRecordingURL = nil
			debugRecordingFrameCount = 0
			VoiceBoardLog.audio.error("Unable to start debug recording: \(error.localizedDescription, privacy: .public)")
		}
	}

	private func appendDebugRecording(_ buffer: AVAudioPCMBuffer) {
		guard let debugRecordingFile else { return }
		do {
			try debugRecordingFile.write(from: buffer)
			debugRecordingFrameCount += Int(buffer.frameLength)
		} catch {
			VoiceBoardLog.audio.error("Unable to record debug audio: \(error.localizedDescription, privacy: .public)")
			self.debugRecordingFile = nil
			if let debugRecordingURL {
				try? FileManager.default.removeItem(at: debugRecordingURL)
			}
			debugRecordingURL = nil
			debugRecordingFrameCount = 0
		}
	}

	private func finishDebugRecording() {
		guard let url = debugRecordingURL else { return }
		debugRecordingFile = nil
		debugRecordingURL = nil
		if debugRecordingFrameCount > 0 {
			if let lastRecordingURL {
				try? FileManager.default.removeItem(at: lastRecordingURL)
			}
			lastRecordingURL = url
		} else {
			try? FileManager.default.removeItem(at: url)
		}
		debugRecordingFrameCount = 0
	}
	#endif

	/// The tap callback is delivered on a realtime audio queue. Building the
	/// closure in a nonisolated context prevents Swift from inferring MainActor
	/// isolation for it and asserting at callback entry.
	private nonisolated static func installAudioTap(
		on input: AVAudioInputNode,
		format: AVAudioFormat,
		token: AudioCaptureToken,
		onLevel: @escaping @MainActor (Float) -> Void,
		onBuffer: @escaping @MainActor (CopiedAudioBuffer) -> Void
	) {
		input.installTap(onBus: 0, bufferSize: 2048, format: format) { audio, _ in
			guard token.isValid, let copied = CopiedAudioBuffer(audio), copied.frameLength > 0 else { return }
			DispatchQueue.main.async {
				let buffer = copied.buffer
				if let channels = buffer.floatChannelData {
					var rms: Float = 0
					for channel in 0..<Int(buffer.format.channelCount) {
						var channelRMS: Float = 0
						vDSP_rmsqv(channels[channel], vDSP_Stride(buffer.stride), &channelRMS, vDSP_Length(buffer.frameLength))
						rms = max(rms, channelRMS)
					}
					onLevel(20 * log10(max(rms, 0.000001)))
				}
				onBuffer(copied)
			}
		}
	}

	/// Recognition callbacks can arrive off the main queue, so the callback is
	/// also created in a nonisolated context and hops explicitly.
	private nonisolated static func startLegacyRecognition(
		recognizer: SFSpeechRecognizer,
		request: SFSpeechAudioBufferRecognitionRequest,
		token: AudioCaptureToken,
		isCurrent: @escaping @MainActor () -> Bool,
		onResult: @escaping @MainActor ([String], Bool, Error?) -> Void
	) -> SFSpeechRecognitionTask {
		recognizer.recognitionTask(with: request) { result, error in
			guard token.isValid else { return }
			let readings = result.map(rankedTranscripts) ?? []
			let finished = result?.isFinal == true || error != nil
			Task { @MainActor in
				guard isCurrent() else { return }
				onResult(readings, finished, error)
			}
		}
	}
}

#if DEBUG
@MainActor
private final class DebugRecordingPlayer: NSObject, AVAudioPlayerDelegate {
	private var player: AVAudioPlayer?

	func play(_ url: URL) async throws {
		stop()
		try await AudioSessionManager.shared.activate(.playback)
		let player = try AVAudioPlayer(contentsOf: url)
		player.delegate = self
		guard player.prepareToPlay(), player.play() else {
			throw RecordingError("Unable to play the last recording.")
		}
		self.player = player
	}

	func stop() {
		player?.stop()
		player = nil
		AudioSessionManager.shared.end(.playback)
	}

	nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
		let id = ObjectIdentifier(player)
		DispatchQueue.main.async { [weak self] in
			guard let self, let active = self.player, ObjectIdentifier(active) == id else { return }
			self.player = nil
			AudioSessionManager.shared.end(.playback)
		}
	}
}
#endif

struct RecordingError: LocalizedError {
	let errorDescription: String?
	init(_ message: String) { errorDescription = message }
}
