import XCTest
@testable import TatakikunCore

final class DeferredEnglishCorrectionsTests: XCTestCase {
    private struct Spelling: EnglishLexicon {
        func isWord(_ word: String) -> Bool { false }
        func completions(for prefix: String) -> [String] { [] }
        func corrections(for word: String) -> [String] { ["the", "tea"] }
    }

    private func makeComposer() -> Composer {
        let lexicon = Lexicon(entries: [
            .init(key: "the", word: "the", cost: 1), .init(key: "tea", word: "tea", cost: 2),
            .init(key: "tehran", word: "Tehran", cost: 3),
        ])
        let english = PackEnglish(lexicon: lexicon, system: Spelling())
        return Composer(engine: Engine(chinese: nil, japanese: nil, english: english))
    }

    func testDeferredGuessesMatchSynchronousCandidates() {
        let composer = makeComposer()
        var complete: (() -> Void)?
        composer.scheduleEnglishCorrections = { lookup, reply in complete = { reply(lookup()) } }
        var changes = 0
        composer.onCandidatesChanged = { changes += 1 }

        for letter in "teh" { _ = composer.handle(.letter(letter)) }
        XCTAssertEqual(composer.selected?.text, "Tehran")
        XCTAssertNotNil(complete)
        complete?()

        let expected = composer.engine.candidates(for: "teh")
        XCTAssertEqual(composer.list.firstRow, expected.firstRow)
        XCTAssertEqual(composer.list.more, expected.more)
        XCTAssertEqual(changes, 1)
    }

    func testOldGuessesCannotChangeReenteredInput() {
        let composer = makeComposer()
        var replies: [() -> Void] = []
        composer.scheduleEnglishCorrections = { lookup, reply in replies.append { reply(lookup()) } }

        for letter in "teh" { _ = composer.handle(.letter(letter)) }
        _ = composer.handle(.backspace)
        _ = composer.handle(.letter("h"))
        XCTAssertEqual(replies.count, 2)
        replies.first?()
        XCTAssertFalse(composer.list.all.contains { $0.text == "the" })
        replies.last?()
        XCTAssertTrue(composer.list.all.contains { $0.text == "the" })
        XCTAssertEqual(composer.finish(), "Tehran")
    }

    func testSelectedCandidateSurvivesDeferredUpdate() {
        let composer = makeComposer()
        var complete: (() -> Void)?
        composer.scheduleEnglishCorrections = { lookup, reply in complete = { reply(lookup()) } }

        for letter in "teh" { _ = composer.handle(.letter(letter)) }
        _ = composer.handle(.right)
        XCTAssertEqual(composer.selected?.text, "teh")
        complete?()

        XCTAssertEqual(composer.selected?.text, "teh")
        XCTAssertTrue(composer.list.all.contains { $0.text == "the" })
        XCTAssertEqual(composer.finish(), "teh")
    }
}
