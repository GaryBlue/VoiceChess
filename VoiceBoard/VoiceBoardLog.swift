import Foundation
import OSLog

/// Shared loggers. `print` output is unavailable in release builds and gives
/// no way to filter diagnostics by subsystem, so failures are routed here.
enum VoiceBoardLog {
	nonisolated static let speech = Logger(subsystem: "dev.voicechess", category: "speech")
	nonisolated static let audio = Logger(subsystem: "dev.voicechess", category: "audio")
	nonisolated static let engine = Logger(subsystem: "dev.voicechess", category: "engine")
	nonisolated static let session = Logger(subsystem: "dev.voicechess", category: "session")
}
