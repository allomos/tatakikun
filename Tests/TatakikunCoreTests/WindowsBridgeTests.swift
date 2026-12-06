import Foundation
import XCTest
import TatakikunCore
@testable import TatakikunBridge

final class WindowsBridgeTests: XCTestCase {
    private final class Edit {
        var input = ""
        var commit: String?
        var rows: [[String]] = []
    }

    private func send(_ handle: UnsafeMutableRawPointer, _ key: Int32, scalar: UInt32 = 0,
                      row: Int32 = 0, column: Int32 = 0, history: URL) -> Edit {
        let result = Edit()
        history.path.withCString {
            _ = ttk_windows_edit(handle, key, scalar, row, column, nil, $0,
                                 Unmanaged.passUnretained(result).toOpaque(),
                { context, commit, input, _, _, _ in
                    let edit = Unmanaged<Edit>.fromOpaque(context!).takeUnretainedValue()
                    edit.input = String(cString: input)
                    edit.commit = commit.map { String(cString: $0) }
                },
                { context, row, _, text in
                    let edit = Unmanaged<Edit>.fromOpaque(context!).takeUnretainedValue()
                    if edit.rows.count == Int(row) { edit.rows.append([]) }
                    edit.rows[Int(row)].append(String(cString: text))
                })
        }
        return result
    }

    func testCandidateRoundTripAndLearningAcrossClients() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let history = folder.appendingPathComponent("history.tsv")
        let lexicon = Lexicon(entries: [
            .init(key: "huoche", word: "火车", cost: 20),
            .init(key: "huoche", word: "货车", cost: 30),
        ])
        func client() -> UnsafeMutableRawPointer {
            let engine = Engine(chinese: lexicon, japanese: nil, english: nil)
            return Unmanaged.passRetained(Keyboard(engine: engine)).toOpaque()
        }
        func type(_ client: UnsafeMutableRawPointer) -> Edit {
            var result = Edit()
            for letter in "huoche".unicodeScalars {
                result = send(client, 0, scalar: letter.value, history: history)
            }
            return result
        }
        let first = client(), second = client()
        defer { ttk_destroy(first); ttk_destroy(second) }

        let before = type(first)
        _ = type(second)
        XCTAssertEqual(before.input, "huoche")
        let column = try XCTUnwrap(before.rows.first?.firstIndex(of: "货车"))
        let chosen = send(first, 12, column: Int32(column), history: history)
        XCTAssertEqual(chosen.commit, "货车")
        XCTAssertTrue(chosen.rows.isEmpty)
        let other = send(second, 12, column: Int32(column), history: history)
        XCTAssertEqual(other.commit, "货车")
        XCTAssertEqual(UserHistory(url: history).count(input: "huoche", text: "货车"), 2)
        XCTAssertEqual(type(second).rows.first?.first, "货车")
        let canceled = send(second, 3, history: history)
        XCTAssertNil(canceled.commit)
        XCTAssertTrue(canceled.rows.isEmpty)
    }
}
