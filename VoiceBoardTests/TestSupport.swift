import Foundation
import XCTest

/// Converts the assertion-based checks in the legacy `Tests/` scripts into
/// XCTest assertions so a failing check reports a test failure instead of
/// crashing the test process.
func check(
    _ condition: @autoclosure () -> Bool,
    _ message: String = "",
    file: StaticString = #filePath,
    line: UInt = #line
) {
    XCTAssertTrue(condition(), message, file: file, line: line)
}

/// Resolves a file in the repository checkout. XCTest bundles do not include
/// the development dictionaries, and the paths are stable in CI checkouts.
func repositoryFile(_ components: String...) -> URL {
    let source = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()   // VoiceBoardTests
        .deletingLastPathComponent()   // repository root
    return components.reduce(source) { $0.appendingPathComponent($1) }
}
