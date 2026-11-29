import Foundation
import Speech
@preconcurrency import AVFoundation
import Accelerate
import os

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
	private var useFallback = false
	private var m_debugString: String?
	private(set) var backend: Backend?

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
		let engine = AVAudioEngine()
		let input = engine.inputNode
		let format = input.outputFormat(forBus: 0)
		guard format.sampleRate > 0, format.channelCount > 0 else {
			throw RecordingError("Connect or select a microphone and try again.")
		}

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
			task = recognizer.recognitionTask(with: request) { [weak self, weak request] result, error in
				DispatchQueue.main.async {
					guard let self, let request, self.request === request, self.activeCaptureID == captureID else { return }
					let finished = result?.isFinal == true || error != nil || self.m_debugString != nil
					let readings = if let debug = self.m_debugString { debug.isEmpty ? [] : [debug] }
						else { result.map(Self.rankedTranscripts) ?? [] }
					onResult(readings, finished, error)
				}
			}
		}

		input.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self] audio, _ in
			guard let copied = CopiedAudioBuffer(audio), copied.frameLength > 0 else { return }
			DispatchQueue.main.async {
				guard let self, self.activeCaptureID == captureID, self.engine != nil else { return }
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
				self.liveTranscription?.append(buffer)
				self.request?.append(buffer)
			}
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
		engine?.stop()
		engine?.inputNode.removeTap(onBus: 0)
		self.engine = nil
		AudioSessionManager.shared.end(.recording)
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
}

struct RecordingError: LocalizedError {
	let errorDescription: String?
	init(_ message: String) { errorDescription = message }
}
