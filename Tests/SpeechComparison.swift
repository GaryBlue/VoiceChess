import AVFoundation
import Foundation
import Speech

private struct Clip: Decodable {
	let file: String
	let expectedUCI: String
	let fen: String?
}

private struct Recognition: Encodable {
	enum Outcome: String, CaseIterable, Encodable {
		case correctMove, correctConfirmation, wrongMove, wrongConfirmation
		case needsOrigin, illegal, unheard, error
	}

	let transcripts: [String]
	let outcome: Outcome
	var proposedMoves: [String] = []
	var milliseconds: Int?
	var error: String?
	var ukLookup: MoveDecision?
}

private struct MoveDecision: Encodable {
	let outcome: Recognition.Outcome
	let proposedMoves: [String]
}

private struct Comparison: Encodable {
	let file: String
	let expectedUCI: String
	let fen: String
	let current: Recognition
	let speechTranscriber: Recognition
}

private struct ComparisonError: LocalizedError {
	let message: String
	var errorDescription: String? { message }
}

@MainActor
@main
struct SpeechComparison {
	private static let transcriptLimit = 8 // The move matcher considers up to eight readings.

	static func main() async {
		let status: Int32
		do {
			try await run()
			status = 0
		} catch {
			FileHandle.standardError.write(Data("Speech comparison: \(error.localizedDescription)\n".utf8))
			status = 1
		}
		if let file = ProcessInfo.processInfo.environment["VOICECHESS_COMPARISON_STATUS"] {
			try? Data(String(status).utf8).write(to: URL(fileURLWithPath: file), options: .atomic)
		}
		exit(status)
	}

	private static func run() async throws {
		var arguments = Array(CommandLine.arguments.dropFirst())
		let validateOnly = arguments.first == "--validate"
		if validateOnly { arguments.removeFirst() }
		guard (validateOnly ? arguments.count == 1 : (1...2).contains(arguments.count)),
			  let dictionary = Bundle.main.url(forResource: "cmudict", withExtension: "txt") else {
			throw ComparisonError(message: "Usage: compare-speech.sh [--validate] manifest.json [report.json]")
		}

		let manifest = URL(fileURLWithPath: arguments[0]).standardizedFileURL
		let clips = try JSONDecoder().decode([Clip].self, from: Data(contentsOf: manifest))
		guard !clips.isEmpty else { throw ComparisonError(message: "The manifest has no recordings.") }
		let work = try clips.map { clip in
			let url = URL(fileURLWithPath: clip.file, relativeTo: manifest.deletingLastPathComponent()).standardizedFileURL
			let engine = ChessEngineManager()
			if let fen = clip.fen, !engine.loadPosition(fen: fen) {
				throw ComparisonError(message: "\(clip.file) has an invalid FEN.")
			}
			guard engine.legalUCIMoves.contains(clip.expectedUCI) else {
				throw ComparisonError(message: "\(clip.expectedUCI) is not legal for \(clip.file).")
			}
			guard let audio = try? AVAudioFile(forReading: url), audio.length > 0 else {
				throw ComparisonError(message: "\(clip.file) is missing, unreadable, or empty.")
			}
			return (clip: clip, url: url, engine: engine)
		}
		print("Validated \(work.count) recording(s) and expected moves.")
		if validateOnly { return }

		let matcher = SpokenMoveMatcher(dictionaryURL: dictionary)
		let current = await currentRecognizer()
		let requestedLocale = (try? current.get())?.locale ?? SFSpeechRecognizer()?.locale ?? .current
		let modern = await prepareTranscriber(for: requestedLocale)
		print("Requested locale: \(requestedLocale.identifier)")
		let ukMatcher: SpokenMoveMatcher?
		if SpokenMoveMatcher.usesBritishPronunciations(for: requestedLocale.identifier) {
			guard let britishDictionary = Bundle.main.url(forResource: "britfone", withExtension: "csv") else {
				throw ComparisonError(message: "The bundled Britfone dictionary is missing.")
			}
			ukMatcher = SpokenMoveMatcher(dictionaryURL: dictionary, localeIdentifier: requestedLocale.identifier,
										  britishDictionaryURL: britishDictionary)
			print("Scoring each transcript with both US English and UK English lookups.")
		} else {
			ukMatcher = nil
		}
		var comparisons: [Comparison] = []
		for (index, item) in work.enumerated() {
			let (clip, url, engine) = item
			print("\n\(clip.file)  expected \(clip.expectedUCI)")

			let runCurrent = {
				await assess(clip, engine: engine, matcher: matcher, ukMatcher: ukMatcher) {
					try await recognizeCurrent(url, using: current.get(), hints: ["restart"] + engine.speechContextualStrings)
				}
			}
			let runModern = {
				await assess(clip, engine: engine, matcher: matcher, ukMatcher: ukMatcher) {
					try await recognizeModern(url, locale: modern.get())
				}
			}
			let currentResult: Recognition
			let modernResult: Recognition
			// Alternate which model processes the file first.
			if index.isMultiple(of: 2) {
				currentResult = await runCurrent()
				modernResult = await runModern()
			} else {
				modernResult = await runModern()
				currentResult = await runCurrent()
			}
			printResult("SFSpeechRecognizer", currentResult)
			printResult("SpeechTranscriber", modernResult)
			comparisons.append(Comparison(file: clip.file, expectedUCI: clip.expectedUCI,
										  fen: engine.board.position.fen, current: currentResult,
										  speechTranscriber: modernResult))
		}

		printSummary("US lookup", current: comparisons.map(\.current.outcome),
					 modern: comparisons.map(\.speechTranscriber.outcome))
		if ukMatcher != nil {
			printSummary("UK lookup", current: comparisons.map { $0.current.ukLookup?.outcome ?? .error },
						 modern: comparisons.map { $0.speechTranscriber.ukLookup?.outcome ?? .error })
		}
		if arguments.count == 2 {
			let encoder = JSONEncoder()
			encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
			try encoder.encode(comparisons).write(to: URL(fileURLWithPath: arguments[1]), options: .atomic)
		}
		guard comparisons.contains(where: { $0.current.outcome != .error && $0.speechTranscriber.outcome != .error }) else {
			throw ComparisonError(message: "No recording completed on both recognizers. See the errors above.")
		}
	}

	private static func printSummary(_ label: String, current: [Recognition.Outcome], modern: [Recognition.Outcome]) {
		print("\n\(label)")
		print("Outcome                  SFSpeechRecognizer   SpeechTranscriber")
		for outcome in Recognition.Outcome.allCases {
			let label = outcome.rawValue.padding(toLength: 25, withPad: " ", startingAt: 0)
			let currentCount = current.filter { $0 == outcome }.count
			let modernCount = modern.filter { $0 == outcome }.count
			let count = String(currentCount).padding(toLength: 21, withPad: " ", startingAt: 0)
			print("\(label)\(count)\(modernCount)")
		}
	}

	private static func currentRecognizer() async -> Result<SFSpeechRecognizer, Error> {
		let status = await withCheckedContinuation { continuation in
			SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
		}
		guard status == .authorized else {
			return .failure(ComparisonError(message: "Speech Recognition permission is required (status \(status.rawValue))."))
		}
		guard let recognizer = SFSpeechRecognizer(), recognizer.isAvailable else {
			return .failure(ComparisonError(message: "SFSpeechRecognizer is unavailable for the system locale."))
		}
		return .success(recognizer)
	}

	private static func prepareTranscriber(for requestedLocale: Locale) async -> Result<Locale, Error> {
		guard SpeechTranscriber.isAvailable,
			  let locale = await SpeechTranscriber.supportedLocale(equivalentTo: requestedLocale) else {
			return .failure(ComparisonError(message: "SpeechTranscriber does not support this Mac or \(requestedLocale.identifier)."))
		}
		do {
			let transcriber = SpeechTranscriber(locale: locale, preset: .transcriptionWithAlternatives)
			if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
				print("Installing SpeechTranscriber assets for \(locale.identifier).")
				try await request.downloadAndInstall()
			}
			print("SpeechTranscriber locale: \(locale.identifier)")
			return .success(locale)
		} catch {
			return .failure(error)
		}
	}

	private static func recognizeCurrent(_ url: URL, using recognizer: SFSpeechRecognizer, hints: [String]) async throws -> [String] {
		let request = SFSpeechURLRecognitionRequest(url: url)
		SpeechRecognizerManager.configure(request, contextualStrings: hints)
		let (results, continuation) = AsyncThrowingStream<[String], Error>.makeStream()
		let task = recognizer.recognitionTask(with: request) { result, error in
			if let result, result.isFinal {
				continuation.yield(SpeechRecognizerManager.rankedTranscripts(result))
				continuation.finish()
			} else if let error {
				continuation.finish(throwing: error)
			}
		}
		defer { task.cancel() }
		return try await withTimeout {
			var iterator = results.makeAsyncIterator()
			return try await iterator.next() ?? []
		}
	}

	private static func recognizeModern(_ url: URL, locale: Locale) async throws -> [String] {
		let transcriber = SpeechTranscriber(locale: locale, preset: .transcriptionWithAlternatives)
		let analyzer = SpeechAnalyzer(modules: [transcriber])
		return try await withTimeout {
			try await withTaskCancellationHandler {
				let provider = try await AssetInputSequenceProvider.provider(from: AVURLAsset(url: url), compatibleWith: [transcriber])
				async let transcripts = collectTranscripts(from: transcriber)
				do {
					if let lastSample = try await analyzer.analyzeSequence(provider.analyzerInputs) {
						try await analyzer.finalizeAndFinish(through: lastSample)
						return try await transcripts
					}
					await analyzer.cancelAndFinishNow()
					return []
				} catch {
					await analyzer.cancelAndFinishNow()
					throw error
				}
			} onCancel: {
				Task { await analyzer.cancelAndFinishNow() }
			}
		}
	}

	private static func collectTranscripts(from transcriber: SpeechTranscriber) async throws -> [String] {
		// SpeechTranscriber ranks alternatives per segment. Build whole-clip hypotheses
		// by accumulating the rank of each chosen segment and keeping the best eight.
		var combined = [(text: "", rank: 0)]
		for try await result in transcriber.results where result.isFinal {
			let readings = ([result.text] + result.alternatives).map { String($0.characters) }
			var seen = Set<String>()
			let unique = readings.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
				.filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
			guard !unique.isEmpty else { continue }
			let candidates = combined.flatMap { prefix in
				unique.prefix(transcriptLimit).enumerated().map { index, text in
					(text: prefix.text.isEmpty ? text : prefix.text + " " + text, rank: prefix.rank + index)
				}
			}
			seen.removeAll()
			combined = Array(candidates.sorted { $0.rank < $1.rank }
				.filter { seen.insert($0.text.lowercased()).inserted }.prefix(transcriptLimit))
		}
		return combined.map(\.text).filter { !$0.isEmpty }
	}

	private static func withTimeout(_ operation: @escaping @Sendable () async throws -> [String]) async throws -> [String] {
		try await withThrowingTaskGroup(of: [String].self) { group in
			group.addTask { try await operation() }
			group.addTask {
				try await Task.sleep(for: .seconds(30))
				throw ComparisonError(message: "Recognition timed out after 30 seconds.")
			}
			defer { group.cancelAll() }
			return try await group.next() ?? []
		}
	}

	private static func assess(_ clip: Clip, engine: ChessEngineManager, matcher: SpokenMoveMatcher,
							   ukMatcher: SpokenMoveMatcher?,
							   recognize: () async throws -> [String]) async -> Recognition {
		let start = ContinuousClock.now
		do {
			let transcripts = Array(try await recognize().prefix(transcriptLimit))
			let duration = (ContinuousClock.now - start).components
			let milliseconds = Int(duration.seconds * 1_000 + duration.attoseconds / 1_000_000_000_000_000)
			let us = score(transcripts, expectedUCI: clip.expectedUCI, engine: engine, matcher: matcher)
			let uk = ukMatcher.map { score(transcripts, expectedUCI: clip.expectedUCI, engine: engine, matcher: $0) }
			return Recognition(transcripts: transcripts, outcome: us.outcome, proposedMoves: us.proposedMoves,
							   milliseconds: milliseconds, ukLookup: uk)
		} catch {
			return Recognition(transcripts: [], outcome: .error, error: error.localizedDescription)
		}
	}

	private static func score(_ transcripts: [String], expectedUCI: String, engine: ChessEngineManager,
							  matcher: SpokenMoveMatcher) -> MoveDecision {
		switch engine.matchSpokenMove(transcripts, matcher: matcher) {
		case .play(let san):
			let moves = engine.uciMove(forSAN: san).map { [$0] } ?? []
			return MoveDecision(outcome: moves.first == expectedUCI ? .correctMove : .wrongMove, proposedMoves: moves)
		case .confirm(let uci, _):
			return MoveDecision(outcome: uci == expectedUCI ? .correctConfirmation : .wrongConfirmation, proposedMoves: [uci])
		case .chooseOrigin(let moves, _):
			return MoveDecision(outcome: moves.contains(expectedUCI) ? .needsOrigin : .wrongConfirmation, proposedMoves: moves)
		case .illegal: return MoveDecision(outcome: .illegal, proposedMoves: [])
		case .unheard: return MoveDecision(outcome: .unheard, proposedMoves: [])
		}
	}

	private static func printResult(_ name: String, _ result: Recognition) {
		let moves = result.proposedMoves.isEmpty ? "" : " → " + result.proposedMoves.joined(separator: ", ")
		let time = result.milliseconds.map { " (\($0) ms)" } ?? ""
		print("  \(name): \(result.outcome.rawValue)\(moves)\(time)")
		if let uk = result.ukLookup {
			let ukMoves = uk.proposedMoves.isEmpty ? "" : " → " + uk.proposedMoves.joined(separator: ", ")
			print("    UK lookup: \(uk.outcome.rawValue)\(ukMoves)")
		}
		if let error = result.error { print("    \(error)") }
		else { print("    \(result.transcripts.debugDescription)") }
	}
}
