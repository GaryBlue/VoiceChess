@preconcurrency import AVFoundation
import os

enum Earcon {
	case speechCaptured, moveConfirmation, pieceMoved, pawnMoved, queenOrKingMoved, pieceCaptured, castling
}

@MainActor final class VoiceSynthesizer: NSObject, AVSpeechSynthesizerDelegate, AVAudioPlayerDelegate {
	private let synthesizer = AVSpeechSynthesizer()
	private let listeningBeep = ListeningBeep()
	private var beepTask: Task<Void, Never>?
	private var earconTask: Task<Void, Never>?
	private var earconPlayer: AVAudioPlayer?
	private var earconGeneration = 0
	private var readoutSegments: [String] = []
	private var readoutActive = false
	private var speechGeneration = 0
	private var fallbackUtteranceID: ObjectIdentifier?
	private var speechPlayer: AVAudioPlayer?
	private var speechTask: Task<Void, Never>?
	private var readoutPauseTask: Task<Void, Never>?
	var onSpeechFinished: (@MainActor @Sendable () -> Void)?
	
	override init() {
		super.init()
		synthesizer.delegate = self
	}
	
	var isSpeaking: Bool {
		return speechTask != nil || speechPlayer?.isPlaying == true || synthesizer.isSpeaking
	}
	
	func stopSpeaking() {
		stopSpeaking(preservingEarcons: false)
	}

	private func stopSpeaking(preservingEarcons: Bool) {
		beepTask?.cancel()
		if !preservingEarcons {
			earconGeneration += 1
			earconTask?.cancel()
			earconTask = nil
			earconPlayer?.stop()
			earconPlayer = nil
		}
		readoutPauseTask?.cancel()
		readoutPauseTask = nil
		speechGeneration += 1
		readoutActive = false
		fallbackUtteranceID = nil
		speechTask?.cancel()
		speechTask = nil
		speechPlayer?.stop()
		speechPlayer = nil
		readoutSegments = []
		if synthesizer.isSpeaking {
			synthesizer.stopSpeaking(at: .immediate)
		}
		if !preservingEarcons || earconTask == nil {
			AudioSessionManager.shared.end(.playback)
		}
	}

	func playEarcon(_ cue: Earcon, onFinished: (@MainActor @Sendable () -> Void)? = nil) {
		let previous = earconTask
		earconGeneration += 1
		let generation = earconGeneration
		earconTask = Task { @MainActor in
			await previous?.value
			guard !Task.isCancelled else { return }
			do {
				try await AudioSessionManager.shared.activate(.playback)
				try Task.checkCancellation()
				let sounds: [Earcon] = cue == .castling ? [.queenOrKingMoved, .pieceMoved] : [cue]
				for (index, sound) in sounds.enumerated() {
					if index > 0 { try await Task.sleep(for: .milliseconds(80)) }
					try Task.checkCancellation()
					let player = try Self.makeEarconPlayer(sound)
					player.volume = 0.55
					guard player.prepareToPlay(), player.play() else { throw SpeechPlaybackError() }
					earconPlayer = player
					try await Task.sleep(for: .seconds(player.duration / Double(player.rate)))
				}
			} catch is CancellationError {
				// A new listening turn or background transition stopped this cue.
			} catch {
				VoiceBoardLog.audio.error("Unable to play earcon: \(error.localizedDescription, privacy: .public)")
			}
			guard generation == earconGeneration else { return }
			earconPlayer = nil
			earconTask = nil
			if speechTask == nil { AudioSessionManager.shared.end(.playback) }
			onFinished?()
		}
	}
	
	func playListeningBeep() {
		beepTask?.cancel()
		beepTask = Task { await listeningBeep.play() }
	}

	/// Set by the coordinator when the player chooses a voice. nil restores
	/// the system-preferred voice for the app language.
	var selectedVoiceIdentifier: String?

	func speak(_ text: String) {
		speak(text, rate: AVSpeechUtteranceDefaultSpeechRate * 0.95)
	}

	func speak(_ text: String, voiceIdentifier: String?) {
		speak(text, rate: AVSpeechUtteranceDefaultSpeechRate * 0.95, voiceIdentifier: voiceIdentifier)
	}

	func speakReadout(_ text: String) {
		stopSpeaking(preservingEarcons: true)
		let segments = text.split(separator: ".")
			.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
			.filter { !$0.isEmpty }
			.map { "\($0)." }
		guard !segments.isEmpty else { return }
		readoutSegments = segments
		readoutActive = true
		let generation = speechGeneration
		speakNextReadoutSegment(generation: generation, activateSession: true)
	}

	private func speak(_ text: String, rate: Float, voiceIdentifier: String? = nil) {
		stopSpeaking(preservingEarcons: true)
		speakUtterance(text, rate: rate, voiceIdentifier: voiceIdentifier)
	}

	private func speakNextReadoutSegment(generation: Int, activateSession: Bool = false) {
		guard readoutActive, generation == speechGeneration,
			  !readoutSegments.isEmpty else { return }
		let segment = readoutSegments.removeFirst()
		speakUtterance(segment, rate: AVSpeechUtteranceDefaultSpeechRate * 0.72, activateSession: activateSession)
	}

	private func speakUtterance(_ text: String, rate: Float, activateSession: Bool = true, voiceIdentifier: String? = nil) {
		let generation = speechGeneration
		let precedingEarcon = earconTask
		speechTask = Task { @MainActor in
			await precedingEarcon?.value
			guard generation == speechGeneration else { return }
			do {
				if activateSession {
					try await AudioSessionManager.shared.activate(.playback)
				}
			} catch is CancellationError {
				return
			} catch {
				VoiceBoardLog.audio.error("Unable to activate speech playback: \(error.localizedDescription, privacy: .public)")
			}
			guard generation == speechGeneration else { return }
			let utterance: AVSpeechUtterance
			if text.starts(with: "<"),
			   let ssml = AVSpeechUtterance(ssmlRepresentation: text) {
				utterance = ssml
			} else if let ssml = Self.ssmlForSquares(in: text),
					  let spelled = AVSpeechUtterance(ssmlRepresentation: ssml) {
				utterance = spelled
			} else {
				utterance = AVSpeechUtterance(string: Self.spokenChessSquares(in: text))
			}
			let language = Locale.current.identifier.replacing("_", with: "-")
			let explicitIdentifier = voiceIdentifier ?? selectedVoiceIdentifier
			if let explicitIdentifier,
			   let chosen = AVSpeechSynthesisVoice(identifier: explicitIdentifier) {
				utterance.voice = chosen
			} else {
				utterance.voice = await Self.preferredVoice(for: language)
			}
			guard !Task.isCancelled else { return }
			utterance.rate = rate
			do {
				let (buffers, continuation) = AsyncStream<CopiedAudioBuffer>.makeStream()
				synthesizer.write(utterance) { @Sendable buffer in
					guard let copied = CopiedAudioBuffer(buffer), copied.frameLength > 0 else {
						continuation.finish()
						return
					}
					continuation.yield(copied)
				}
				let player = try await Self.renderedPlayer(from: buffers)
				try Task.checkCancellation()
				player.delegate = self
				speechPlayer = player
				guard player.play() else { throw SpeechPlaybackError() }
			} catch is CancellationError {
				return
			} catch {
				guard !Task.isCancelled else { return }
				speechPlayer = nil
				VoiceBoardLog.audio.error("Unable to play rendered speech: \(error.localizedDescription, privacy: .public)")
				// Some installed voices may only support direct speech playback.
				let fallback = utterance.copy() as! AVSpeechUtterance
				fallbackUtteranceID = ObjectIdentifier(fallback)
				synthesizer.speak(fallback)
			}
			speechTask = nil
		}
	}

	private static func makeEarconPlayer(_ cue: Earcon) throws -> AVAudioPlayer {
		switch cue {
		case .speechCaptured:
			return try AVAudioPlayer(data: earconWaveform(duration: 0.095) { time in
				let attack = min(1, time / 0.005)
				return sin(2 * .pi * 660 * time) * attack * exp(-time * 22) * 0.32
			})
		case .moveConfirmation:
			return try AVAudioPlayer(data: earconWaveform(duration: 0.18) { time in
				let secondNote = time >= 0.09
				let noteTime = secondNote ? time - 0.09 : time
				let frequency = secondNote ? 880.0 : 660.0
				return sin(2 * .pi * frequency * noteTime) * min(1, noteTime / 0.004) * exp(-noteTime * 27) * 0.28
			})
		case .pieceMoved, .pawnMoved, .queenOrKingMoved, .pieceCaptured, .castling:
			let name = cue == .pieceCaptured ? "Take" : "Thunk"
			guard let url = Bundle.main.url(forResource: name, withExtension: "aiff") else {
				throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: "\(name).aiff"])
			}
			let player = try AVAudioPlayer(contentsOf: url)
			switch cue {
			case .pawnMoved:
				player.enableRate = true
				player.rate = 1.08
			case .queenOrKingMoved, .castling:
				player.enableRate = true
				player.rate = 0.92
			default: break
			}
			return player
		}
	}

	private static func earconWaveform(duration: Double, sample: (Double) -> Double) -> Data {
		let sampleRate = 44_100
		let frameCount = Int(Double(sampleRate) * duration)
		var samples = [Int16]()
		samples.reserveCapacity(frameCount)
		for frame in 0..<frameCount {
			let sound = sample(Double(frame) / Double(sampleRate))
			samples.append(Int16(max(-1, min(1, sound)) * Double(Int16.max)))
		}
		var data = Data()
		data.append(contentsOf: [0x52, 0x49, 0x46, 0x46])
		appendWaveInteger(UInt32(36 + frameCount * 2), to: &data)
		data.append(contentsOf: [0x57, 0x41, 0x56, 0x45, 0x66, 0x6d, 0x74, 0x20])
		appendWaveInteger(UInt32(16), to: &data)
		appendWaveInteger(UInt16(1), to: &data)
		appendWaveInteger(UInt16(1), to: &data)
		appendWaveInteger(UInt32(sampleRate), to: &data)
		appendWaveInteger(UInt32(sampleRate * 2), to: &data)
		appendWaveInteger(UInt16(2), to: &data)
		appendWaveInteger(UInt16(16), to: &data)
		data.append(contentsOf: [0x64, 0x61, 0x74, 0x61])
		appendWaveInteger(UInt32(frameCount * 2), to: &data)
		for sample in samples { appendWaveInteger(sample, to: &data) }
		return data
	}

	private static func appendWaveInteger<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
		var littleEndianValue = value.littleEndian
		withUnsafeBytes(of: &littleEndianValue) { data.append(contentsOf: $0) }
	}

	@concurrent private static func renderedPlayer(from buffers: AsyncStream<CopiedAudioBuffer>) async throws -> sending AVAudioPlayer {
		let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".caf")
		defer { try? FileManager.default.removeItem(at: url) }
		var file: AVAudioFile?
		for await buffer in buffers {
			try Task.checkCancellation()
			let format = buffer.format
			if file == nil {
				file = try AVAudioFile(forWriting: url, settings: format.settings,
									   commonFormat: format.commonFormat, interleaved: format.isInterleaved)
			}
			try file?.write(from: buffer.buffer)
		}
		try Task.checkCancellation()
		guard let output = file, output.length > 0 else { throw SpeechPlaybackError() }
		output.close()
		let player = try AVAudioPlayer(data: Data(contentsOf: url))
		guard player.prepareToPlay() else { throw SpeechPlaybackError() }
		return player
	}

	static func spokenChessSquares(in text: String) -> String {
		guard let regex = try? NSRegularExpression(
			pattern: "(?<![A-Za-z0-9])[a-h][1-8](?![A-Za-z0-9])",
			options: [.caseInsensitive]
		) else { return text }
		let fullRange = NSRange(text.startIndex..<text.endIndex, in: text)
		var result = text
		for match in regex.matches(in: text, range: fullRange).reversed() {
			guard let range = Range(match.range, in: result) else { continue }
			result.replaceSubrange(range, with: ChessSpeechFormatting.square(String(result[range])))
		}
		return result
	}

	/// Builds SSML for a plain message that contains chess squares.
	///
	/// The plain form can let the voice swallow a file letter into the rank:
	/// "Knight to A 1" is heard as "Knight to one". Wrapping just the letter
	/// in a lowercase `say-as` keeps its full name without a pause or a
	/// "capital" announcement. Returns nil when the text has no square so
	/// ordinary messages stay on the plain path.
	static func ssmlForSquares(in text: String) -> String? {
		let spoken = spokenChessSquares(in: text)
		guard let regex = try? NSRegularExpression(
			pattern: "(?<![A-Za-z0-9])([A-Ha-h]) ([1-8])(?![A-Za-z0-9])"
		) else { return nil }
		let fullRange = NSRange(spoken.startIndex..<spoken.endIndex, in: spoken)
		let matches = regex.matches(in: spoken, range: fullRange)
		guard !matches.isEmpty else { return nil }

		var result = ""
		var cursor = spoken.startIndex
		for match in matches {
			guard let range = Range(match.range, in: spoken),
				  let letterRange = Range(match.range(at: 1), in: spoken),
				  let rankRange = Range(match.range(at: 2), in: spoken) else { continue }
			result += escapedXML(spoken[cursor..<range.lowerBound])
			let letter = spoken[letterRange].lowercased()
			result += "<say-as interpret-as=\"characters\">\(letter)</say-as> \(spoken[rankRange])"
			cursor = range.upperBound
		}
		result += escapedXML(spoken[cursor...])
		return "<speak>\(result)</speak>"
	}

	private static func escapedXML(_ text: Substring) -> String {
		String(text)
			.replacingOccurrences(of: "&", with: "&amp;")
			.replacingOccurrences(of: "<", with: "&lt;")
			.replacingOccurrences(of: ">", with: "&gt;")
	}

	private static func preferredVoice(for language: String) async -> AVSpeechSynthesisVoice? {
		let qualityRank: [AVSpeechSynthesisVoiceQuality: Int] = [
			.default: 0,
			.enhanced: 1,
			.premium: 2
		]
		// The synchronous voice catalog calls into AXCoreUtilities and can block a Swift task.
		return await withCheckedContinuation { continuation in
			DispatchQueue.global(qos: .userInitiated).async {
				let matching = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == language }
				let best = matching.max {
					(qualityRank[$0.quality] ?? 0) < (qualityRank[$1.quality] ?? 0)
				}
				continuation.resume(returning: best ?? AVSpeechSynthesisVoice(language: language))
			}
		}
	}
	
	nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
		let utteranceID = ObjectIdentifier(utterance)
		DispatchQueue.main.async { [weak self] in
			guard let self, fallbackUtteranceID == utteranceID else { return }
			fallbackUtteranceID = nil
			finishUtterance()
		}
	}

	nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
		let id = ObjectIdentifier(player)
		DispatchQueue.main.async { [weak self] in
			guard let self, let active = speechPlayer, ObjectIdentifier(active) == id else { return }
			speechPlayer = nil
			finishUtterance()
		}
	}

	private func finishUtterance() {
		if readoutActive {
			let generation = speechGeneration
			if readoutSegments.isEmpty {
				readoutActive = false
				AudioSessionManager.shared.end(.playback)
				onSpeechFinished?()
			} else {
				readoutPauseTask = Task { @MainActor [weak self] in
					try? await Task.sleep(for: .milliseconds(850))
					guard let self, readoutActive, generation == speechGeneration else { return }
					readoutPauseTask = nil
					speakNextReadoutSegment(generation: generation)
				}
			}
			return
		}
		AudioSessionManager.shared.end(.playback)
		onSpeechFinished?()
	}
}

private struct SpeechPlaybackError: LocalizedError {
	var errorDescription: String? { "No playable speech audio was produced." }
}

private actor ListeningBeep {
	private var beepPlayer: AVAudioPlayer?

	func play() {
		guard !Task.isCancelled else { return }
		beepPlayer?.stop()
		do {
			let player = try AVAudioPlayer(data: Self.listeningBeepWaveform())
			player.volume = 0.8
			player.prepareToPlay()
			beepPlayer = player
			guard !Task.isCancelled else { return }
			if !player.play() {
				VoiceBoardLog.audio.error("Unable to start the listening beep.")
			}
		} catch {
			VoiceBoardLog.audio.error("Unable to play listening beep: \(error.localizedDescription, privacy: .public)")
		}
	}

	private static func listeningBeepWaveform() -> Data {
		let sampleRate = 44_100
		let frameCount = Int(Double(sampleRate) * 0.14)
		let sampleByteCount = frameCount * MemoryLayout<Int16>.size
		var data = Data()
		data.append(contentsOf: [0x52, 0x49, 0x46, 0x46]) // RIFF
		append(UInt32(36 + sampleByteCount), to: &data)
		data.append(contentsOf: [0x57, 0x41, 0x56, 0x45]) // WAVE
		data.append(contentsOf: [0x66, 0x6d, 0x74, 0x20]) // fmt 
		append(UInt32(16), to: &data)
		append(UInt16(1), to: &data) // PCM
		append(UInt16(1), to: &data) // mono
		append(UInt32(sampleRate), to: &data)
		append(UInt32(sampleRate * 2), to: &data)
		append(UInt16(2), to: &data)
		append(UInt16(16), to: &data)
		data.append(contentsOf: [0x64, 0x61, 0x74, 0x61]) // data
		append(UInt32(sampleByteCount), to: &data)

		for frame in 0..<frameCount {
			let time = Double(frame) / Double(sampleRate)
			let fade = min(1.0, min(Double(frame) / 220.0, Double(frameCount - frame - 1) / 220.0))
			let sample = sin(2 * Double.pi * 880 * 0.3 * time) * 0.3 * fade
			append(Int16(sample * Double(Int16.max)), to: &data)
		}
		return data
	}

	private static func append<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
		var littleEndianValue = value.littleEndian
		withUnsafeBytes(of: &littleEndianValue) { data.append(contentsOf: $0) }
	}
}
