import XCTest
@testable import TatakikunCore

/// 单字 mode: with `Engine.singleCharacterOnly` on (the candidate panel's 单字 button), only single
/// Chinese characters and single Japanese kanji are offered, with the kana that spell a single
/// kanji's reading. Runs against the dictionaries in build/dict, like `EngineTests`.
final class SingleCharacterTests: XCTestCase {
    /// The engine with 单字 mode on; off again when the test ends (the engine is shared).
    func engine() throws -> Engine {
        let e = try EngineTests.engine()
        e.forgetRecent()
        e.singleCharacterOnly = true
        return e
    }

    /// The engine with 单字 mode off, for a test that turns it on itself (the way the button does).
    func normalEngine() throws -> Engine {
        let e = try EngineTests.engine()
        e.forgetRecent()
        e.singleCharacterOnly = false
        return e
    }

    override func tearDown() {
        EngineTests.shared?.singleCharacterOnly = false
        super.tearDown()
    }

    func texts(_ input: String, _ e: Engine) -> [String] { e.candidates(for: input).all.map(\.text) }

    /// Chinese: single characters only, no two-character words mixed in.
    func testChineseShowsOnlySingleCharacters() throws {
        let e = try engine()
        let list = e.candidates(for: "nihao")
        let all = list.all.map(\.text)
        XCTAssert(all.contains("你"), "\(all.prefix(12))")
        XCTAssertFalse(all.contains("你好"), "no two-character word in 单字 mode")
        let chinese = list.all.filter { $0.kind == .chinese }.map(\.text)
        XCTAssertFalse(chinese.isEmpty)
        XCTAssert(chinese.allSatisfy { $0.count == 1 }, "\(chinese)")
    }

    /// Japanese: a single kanji, and the kana that is that kanji's reading, kept together.
    func testJapaneseKeepsSingleKanjiAndItsKanaReading() throws {
        let e = try engine()
        let list = e.candidates(for: "hon")
        let all = list.all.map(\.text)
        XCTAssert(all.contains("本"), "\(all.prefix(12))")
        XCTAssert(all.contains("ほん") && all.contains("ホン"),
                  "本 is read ほん, so the kana stays: \(all.prefix(12))")
        XCTAssertFalse(all.contains("本文"), "no two-character word in 单字 mode")
        let kanji = list.all.filter { $0.kind == .kanji }.map(\.text)
        XCTAssertFalse(kanji.isEmpty)
        XCTAssert(kanji.allSatisfy { $0.count == 1 }, "\(kanji)")
    }

    /// A kana that is no single kanji's reading is a word of its own, so it is out (にほん is 日本,
    /// not one kanji); the kana of one kanji's reading is in (とう is 等, 当, 東…).
    func testKanaStaysOnlyForASingleKanjiReading() throws {
        let lexicon = try EngineTests.engine().japanese?.lexicon
        XCTAssertNotNil(lexicon)
        XCTAssertFalse(SingleCharacter.kanaReadsOneKanji("にほん", in: lexicon))
        XCTAssertTrue(SingleCharacter.kanaReadsOneKanji("とう", in: lexicon))
        XCTAssertTrue(SingleCharacter.kanaReadsOneKanji("トウ", in: lexicon), "katakana is the same reading")
        let e = try engine()
        XCTAssertFalse(texts("nihon", e).contains("にほん"), "\(texts("nihon", e).prefix(12))")
        XCTAssert(texts("tou", e).contains("とう"), "\(texts("tou", e).prefix(12))")
    }

    /// The letters as typed stay, so 单字 mode never leaves a dead end: Space still types what was
    /// typed when there is no single character for it.
    func testLettersAsTypedStay() throws {
        let e = try engine()
        XCTAssert(e.candidates(for: "computer").all.map(\.text).contains("computer"))
        XCTAssertEqual(e.candidates(for: "qwzx").firstRow.map(\.text), ["qwzx"])
    }

    /// English, the other languages and the symbols the letters name (maru → ○) are not 字.
    func testOtherLanguagesAndSymbolsAreOut() throws {
        let e = try engine()
        XCTAssertFalse(e.candidates(for: "computer").all.contains { $0.kind == .english })
        XCTAssertFalse(texts("maru", e).contains("○"), "a symbol is one character but not one 字")
        XCTAssertFalse(texts("hon", e).contains("honey"))
    }

    /// Turning it off brings the full list back.
    func testTurningItOffRestoresTheFullList() throws {
        let e = try engine()
        XCTAssertFalse(texts("nihao", e).contains("你好"))
        e.singleCharacterOnly = false
        XCTAssert(texts("nihao", e).contains("你好"))
    }

    /// The panel's button: the letters stay typed, the panel stays open, the candidates change.
    func testComposerToggleKeepsTheInputAndTheOpenPanel() throws {
        let c = Composer(engine: try normalEngine())
        for ch in "nihao" { _ = c.handle(.letter(ch)) }
        _ = c.handle(.down)
        XCTAssertTrue(c.isExpanded)
        let selected = c.selected?.text
        c.toggleSingleCharacter()
        XCTAssertTrue(c.singleCharacterOnly)
        XCTAssertEqual(c.input, "nihao")
        XCTAssertTrue(c.isExpanded, "the panel stays open")
        XCTAssertFalse(c.rows.isEmpty)
        XCTAssert(c.rows.flatMap { $0 }.allSatisfy { $0.kind == .raw || $0.text.count == 1 },
                  "\(c.rows.flatMap { $0 }.map(\.text))")
        // The highlight follows the same word where it is still offered; a word 单字 mode drops,
        // such as the 你好 selected before, leaves it on the first candidate left.
        let now = c.rows.flatMap { $0 }.map(\.text)
        if let selected, now.contains(selected) {
            XCTAssertEqual(c.selected?.text, selected, "the highlight follows the same word")
        } else {
            XCTAssertNotNil(c.selected, "the highlight moves to the first candidate left")
        }
        let kept = c.selected?.text
        c.toggleSingleCharacter()
        XCTAssertFalse(c.singleCharacterOnly)
        XCTAssert(c.rows.first?.contains { $0.text == "你好" } ?? false, "\(c.rows.first?.map(\.text) ?? [])")
        XCTAssertTrue(c.isExpanded, "off again with the panel still open")
        XCTAssertEqual(c.selected?.text, kept, "back to the full list on the same candidate")
    }

    /// A04-rhyme510: the folded panel's toggle. Turning 单字 mode on while the panel is collapsed
    /// filters the candidates at once and keeps the panel collapsed; off brings the full list back.
    func testToggleFromTheCollapsedPanel() throws {
        let c = Composer(engine: try normalEngine())
        for ch in "nihao" { _ = c.handle(.letter(ch)) }
        XCTAssertFalse(c.isExpanded, "the panel starts folded")
        XCTAssertTrue(c.canExpand)

        c.toggleSingleCharacter()
        XCTAssertTrue(c.singleCharacterOnly)
        XCTAssertEqual(c.input, "nihao")
        XCTAssertFalse(c.isExpanded, "the toggle keeps the panel folded")
        let folded = c.visibleRows
        XCTAssertEqual(folded.count, 1, "only the bar shows while folded")
        XCTAssert(folded[0].allSatisfy { $0.kind == .raw || $0.text.count == 1 },
                  "\(folded[0].map(\.text))")
        XCTAssert(c.rows.flatMap { $0 }.allSatisfy { $0.kind == .raw || $0.text.count == 1 },
                  "\(c.rows.flatMap { $0 }.map(\.text))")

        c.toggleSingleCharacter()
        XCTAssertFalse(c.singleCharacterOnly)
        XCTAssertFalse(c.isExpanded, "still folded")
        XCTAssertTrue(c.rows.first?.contains { $0.text == "你好" } ?? false,
                      "\(c.rows.first?.map(\.text) ?? [])")
    }

    /// The folded toggle also works with a single row (no ⌄ to open), the case the folded panel
    /// used to hide the button for.
    func testToggleFromAFoldedPanelWithASingleRow() {
        let lexicon = Lexicon(entries: [
            .init(key: "huoche", word: "火车", cost: 20),
            .init(key: "huoche", word: "火", cost: 30),
        ])
        // A row wide enough for every candidate: one row only, nothing to expand.
        let engine = Engine(chinese: lexicon, japanese: nil, english: nil, rowSize: 3)
        let c = Composer(engine: engine)
        for letter in "huoche" { _ = c.handle(.letter(letter)) }
        XCTAssertFalse(c.canExpand, "\(c.rows.map { $0.map(\.text) })")
        let fullList = c.visibleRows
        c.toggleSingleCharacter()
        XCTAssertTrue(c.singleCharacterOnly)
        XCTAssertFalse(c.isExpanded)
        let folded = c.visibleRows
        XCTAssertEqual(folded.count, 1)
        XCTAssert(folded[0].contains { $0.text == "火" }, "\(folded[0].map(\.text))")
        XCTAssertFalse(folded[0].contains { $0.text == "火车" }, "the two-character word is out")
        c.toggleSingleCharacter()
        XCTAssertFalse(c.singleCharacterOnly)
        XCTAssertFalse(c.isExpanded)
        XCTAssertEqual(c.visibleRows, fullList)
    }

    func testToggleStaysExpandedWhenOnlyOneRowRemains() {
        let lexicon = Lexicon(entries: [
            .init(key: "huoche", word: "火车", cost: 20),
            .init(key: "huoche", word: "货车", cost: 30),
            .init(key: "huo", word: "火", cost: 10),
        ])
        let engine = Engine(chinese: lexicon, japanese: nil, english: nil, rowSize: 2)
        let c = Composer(engine: engine)
        for letter in "huoche" { _ = c.handle(.letter(letter)) }
        _ = c.handle(.down)
        XCTAssertTrue(c.isExpanded)
        let fullList = c.visibleRows

        c.toggleSingleCharacter()
        XCTAssertEqual(c.input, "huoche")
        XCTAssertEqual(c.visibleRows.map { $0.map(\.text) }, [["火", "huoche"]])
        XCTAssertTrue(c.isExpanded, "the button must stay reachable with just one row")

        c.toggleSingleCharacter()
        XCTAssertFalse(c.singleCharacterOnly)
        XCTAssertTrue(c.isExpanded)
        XCTAssertEqual(c.visibleRows, fullList)
    }

    /// Picking one single character leaves the rest of the letters to go on typing, still in 单字 mode
    /// (nihao → 你, then the single characters for hao).
    func testChoosingASingleCharacterGoesOnTyping() throws {
        let c = Composer(engine: try engine())
        for ch in "nihao" { _ = c.handle(.letter(ch)) }
        let column = try XCTUnwrap(c.rows[0].firstIndex { $0.text == "你" })
        for _ in 0..<column { _ = c.handle(.right) }
        XCTAssertEqual(c.handle(.space).commit, "你")
        XCTAssertTrue(c.isComposing, "the rest of the letters go on")
        XCTAssertTrue(c.singleCharacterOnly, "the mode stays on over what is inserted")
        XCTAssert(c.rows.flatMap { $0 }.allSatisfy { $0.kind == .raw || $0.text.count == 1 },
                  "\(c.rows.flatMap { $0 }.map(\.text))")
    }
}
