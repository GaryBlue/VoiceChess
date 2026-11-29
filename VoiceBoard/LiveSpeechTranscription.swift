import AVFoundation
import CoreMedia
import Speech

struct SpeechTranscriberReadings {
	private var segments: [SpeechTranscriber.Result] = []

	mutating func update(with result: SpeechTranscriber.Result) {
		func overlaps(_ segment: SpeechTranscriber.Result) -> Bool {
			CMTimeCompare(segment.range.start, result.range.start) == 0
				|| !CMTimeRangeGetIntersection(segment.range, otherRange: result.range).isEmpty
		}
		if !result.isFinal, segments.contains(where: { $0.isFinal && overlaps($0) }) { return }
		segments.removeAll { !$0.isFinal && overlaps($0) }
		if !result.text.characters.isEmpty { segments.append(result) }
		segments.sort { CMTimeCompare($0.range.start, $1.range.start) < 0 }
	}

	func ranked(finalOnly: Bool = false, limit: Int = 8) -> [String] {
		var combined = [(text: "", rank: 0)]
		for segment in segments where !finalOnly || segment.isFinal {
			var seen = Set<String>()
			let alternatives = ([segment.text] + segment.alternatives).map {
				String($0.characters).trimmingCharacters(in: .whitespacesAndNewlines)
			}.filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }.prefix(limit)
			guard !alternatives.isEmpty else { continue }
			let candidates = combined.flatMap { prefix in
				alternatives.enumerated().map { index, text in
					(text: prefix.text.isEmpty ? text : prefix.text + " " + text, rank: prefix.rank + index)
				}
			}
			seen.removeAll()
			combined = Array(candidates.sorted { $0.rank < $1.rank }
				.filter { seen.insert($0.text.lowercased()).inserted }.prefix(limit))
		}
		return combined.map(\.text).filter { !$0.isEmpty }
	}
}

@MainActor final class LiveSpeechTranscription {
	private let transcriber: SpeechTranscriber
	private let analyzer: SpeechAnalyzer
	private let inputs: AsyncStream<AnalyzerInput>
	private let input: AsyncStream<AnalyzerInput>.Continuation
	private let format: AVAudioFormat
	private let converter: AVAudioConverter?
	private let onResult: ([String], Bool, Error?) -> Void
	private var analysisTask: Task<Void, Never>?
	private var resultsTask: Task<Void, Never>?
	private var hasInput = false
	private var didFinish = false

	init(transcriber: SpeechTranscriber, inputFormat: AVAudioFormat,
		 onResult: @escaping ([String], Bool, Error?) -> Void) async throws {
		guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber],
																		 considering: inputFormat) else {
			throw RecordingError("SpeechTranscriber has no compatible audio format.")
		}
		self.format = format
		if inputFormat == format {
			converter = nil
		} else {
			guard let converter = AVAudioConverter(from: inputFormat, to: format) else {
				throw RecordingError("Unable to convert microphone audio for SpeechTranscriber.")
			}
			self.converter = converter
		}
		self.transcriber = transcriber
		analyzer = SpeechAnalyzer(modules: [transcriber])
		(inputs, input) = AsyncStream.makeStream()
		self.onResult = onResult
		try await analyzer.prepareToAnalyze(in: format)
	}

	func start() {
		resultsTask = Task { [weak self, transcriber] in
			do {
				var readings = SpeechTranscriberReadings()
				for try await result in transcriber.results {
					readings.update(with: result)
					self?.onResult(readings.ranked(), false, nil)
				}
				guard !Task.isCancelled else { return }
				self?.complete(readings.ranked(finalOnly: true))
			} catch {
				guard !Task.isCancelled else { return }
				self?.complete([], error: error)
			}
		}
		analysisTask = Task { [weak self, analyzer, inputs] in
			do {
				if let lastSample = try await analyzer.analyzeSequence(inputs) {
					try await analyzer.finalizeAndFinish(through: lastSample)
				} else {
					await analyzer.cancelAndFinishNow()
				}
			} catch {
				guard !Task.isCancelled else { return }
				self?.complete([], error: error)
			}
		}
	}

	func append(_ buffer: AVAudioPCMBuffer) {
		guard !didFinish else { return }
		do {
			if let audio = try convert(buffer) {
				hasInput = true
				input.yield(AnalyzerInput(buffer: audio))
			}
		} catch {
			complete([], error: error)
		}
	}

	func finish() {
		guard !didFinish else { return }
		do {
			if hasInput, let tail = try convert(nil) { input.yield(AnalyzerInput(buffer: tail)) }
			input.finish()
		} catch {
			complete([], error: error)
		}
	}

	func cancel() {
		guard !didFinish else { return }
		didFinish = true
		cancelTasks()
	}

	private func complete(_ readings: [String], error: Error? = nil) {
		guard !didFinish else { return }
		didFinish = true
		if error != nil { cancelTasks() }
		onResult(readings, true, error)
	}

	private func cancelTasks() {
		input.finish()
		resultsTask?.cancel()
		analysisTask?.cancel()
		Task { [analyzer] in await analyzer.cancelAndFinishNow() }
	}

	private func convert(_ buffer: AVAudioPCMBuffer?) throws -> AVAudioPCMBuffer? {
		guard let converter else { return buffer }
		let frameCount = Double(buffer?.frameLength ?? 0)
		let capacity = AVAudioFrameCount(ceil(frameCount * format.sampleRate / converter.inputFormat.sampleRate)) + 256
		guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else {
			throw RecordingError("Unable to allocate audio for SpeechTranscriber.")
		}
		var pending = buffer
		var error: NSError?
		let status = converter.convert(to: output, error: &error) { _, inputStatus in
			if let next = pending {
				pending = nil
				inputStatus.pointee = .haveData
				return next
			}
			inputStatus.pointee = buffer == nil ? .endOfStream : .noDataNow
			return nil
		}
		if status == .error { throw error ?? RecordingError("Unable to convert microphone audio.") }
		return output.frameLength > 0 ? output : nil
	}
}
