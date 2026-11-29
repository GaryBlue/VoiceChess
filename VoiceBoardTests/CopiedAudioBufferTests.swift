import AVFoundation
import XCTest
@testable import VoiceBoard

final class CopiedAudioBufferTests: XCTestCase {
	@MainActor func testCopiesAudioSamples() {
		let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
		let source = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 64)!
		source.frameLength = 64
		source.floatChannelData?[0][0] = 0.5

		let copied = CopiedAudioBuffer(source)
		XCTAssertNotNil(copied)
		XCTAssertEqual(copied?.frameLength, 64)
		XCTAssertEqual(copied?.buffer.floatChannelData?[0][0], 0.5)

		source.floatChannelData?[0][0] = -0.5
		XCTAssertEqual(copied?.buffer.floatChannelData?[0][0], 0.5)
	}
}
