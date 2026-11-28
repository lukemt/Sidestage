import Foundation
import Testing
@testable import Sidestage

@Suite("LogFile")
struct LogFileTests {
    private func tempURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("sidestage-log-\(UUID().uuidString)")
            .appendingPathComponent("test.log")
    }

    @Test func writesLinesWithMessage() throws {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let log = Log(fileURL: url)
        log.write("hello world")
        log.flush()
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(text.contains("hello world"))
        #expect(text.hasSuffix("\n"))
    }

    @Test func rotatesWhenTooLarge() throws {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let log = Log(fileURL: url, maxBytes: 200)
        for i in 0..<10 { log.write("line number \(i) with some padding text") }
        log.flush()
        let rotated = url.appendingPathExtension("1")
        #expect(FileManager.default.fileExists(atPath: rotated.path))
        let current = try String(contentsOf: url, encoding: .utf8)
        #expect(current.contains("line number 9"))
    }
}
