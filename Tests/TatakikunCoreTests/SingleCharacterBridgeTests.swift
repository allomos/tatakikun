import Foundation
import XCTest
import TatakikunCore
@testable import TatakikunBridge

final class SingleCharacterBridgeTests: XCTestCase {
    private struct KeyboardState: Decodable {
        struct Candidate: Decodable { let text: String }
        let input: String
        let commit: String?
        let rows: [[Candidate]]
        let expanded: Bool
        let singleCharacterOnly: Bool

        var texts: [String] { rows.flatMap { $0.map(\.text) } }
    }

    private func decode(_ result: UnsafeMutablePointer<CChar>?) throws -> KeyboardState {
        let result = try XCTUnwrap(result)
        defer { ttk_free(result) }
        return try JSONDecoder().decode(KeyboardState.self, from: Data(String(cString: result).utf8))
    }

    func testAndroidBridgeReturnsNewCandidatesAndToggleState() throws {
        let lexicon = Lexicon(entries: [
            .init(key: "huoche", word: "火车", cost: 20),
            .init(key: "huoche", word: "货车", cost: 30),
            .init(key: "huo", word: "火", cost: 10),
        ])
        let engine = Engine(chinese: lexicon, japanese: nil, english: nil, rowSize: 2)
        let handle = Unmanaged.passRetained(Keyboard(engine: engine)).toOpaque()
        defer { ttk_destroy(handle) }

        for letter in "huoche".unicodeScalars { ttk_free(ttk_key(handle, 0, letter.value)) }
        let before = try decode(ttk_key(handle, 9, 0))
        XCTAssertTrue(before.expanded)
        XCTAssertFalse(before.singleCharacterOnly)
        XCTAssertTrue(before.texts.contains("火车"))

        let on = try decode(ttk_toggle_single_character(handle))
        XCTAssertTrue(on.singleCharacterOnly)
        XCTAssertTrue(on.expanded)
        XCTAssertEqual(on.input, "huoche")
        XCTAssertEqual(on.rows.count, 1)
        XCTAssertEqual(on.texts, ["火", "huoche"])
        XCTAssertNil(on.commit)

        let committed = try decode(ttk_choose(handle, 0, 1))
        XCTAssertTrue(committed.singleCharacterOnly)
        XCTAssertEqual(committed.commit, "huoche")

        let next = try decode(ttk_key(handle, 0, Unicode.Scalar("q").value))
        XCTAssertTrue(next.singleCharacterOnly)
        XCTAssertEqual(next.texts, ["q"])

        let off = try decode(ttk_toggle_single_character(handle))
        XCTAssertFalse(off.singleCharacterOnly)
        XCTAssertEqual(off.input, "q")
        XCTAssertNil(off.commit)

        ttk_free(ttk_key(handle, 5, 0))
        for letter in "huoche".unicodeScalars { ttk_free(ttk_key(handle, 0, letter.value)) }
        XCTAssertEqual(try decode(ttk_key(handle, 9, 0)).texts, before.texts)
    }
}
