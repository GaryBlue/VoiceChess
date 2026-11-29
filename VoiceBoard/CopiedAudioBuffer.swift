import AVFoundation

/// `AVAudioPCMBuffer` is mutable and not `Sendable`. This wrapper owns a deep
/// copy made on the producer's thread so it can be handed to a task or queue
/// that writes it to a file after the producer reuses its buffer.
nonisolated struct CopiedAudioBuffer: @unchecked Sendable {
	nonisolated(unsafe) let buffer: AVAudioPCMBuffer

	nonisolated init?(_ source: AVAudioBuffer) {
		guard let pcm = source as? AVAudioPCMBuffer,
			  let copy = pcm.copy() as? AVAudioPCMBuffer else { return nil }
		buffer = copy
	}

	nonisolated var frameLength: Int { Int(buffer.frameLength) }
	nonisolated var format: AVAudioFormat { buffer.format }
}
