#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

/// A key press, as the composer sees it.
public enum Key: Equatable {
    case letter(Character)
    case digit(Int)
    case backspace, escape, space, enter, left, right, up, down, tab
    /// Anything else that types a character (punctuation, symbols).
    case other(Character)
}

/// What the input method should do after a key press.
public struct ComposerUpdate: Equatable {
    /// Whether the key was used; when false the application handles it as usual.
    public var handled: Bool
    /// Text to insert into the document.
    public var commit: String?
    /// Characters before the cursor to remove before inserting `commit` (the space that followed
    /// an English word, when punctuation comes next).
    public var deleteBefore = 0

    public init(handled: Bool, commit: String? = nil, deleteBefore: Int = 0) {
        self.handled = handled
        self.commit = commit
        self.deleteBefore = deleteBefore
    }
}

/// The typing state machine behind the input method, independent of InputMethodKit.
///
/// Keys while composing: letters add to the input; Space inserts the selected candidate
/// (the first one unless moved), followed by a half-width space when it is English or the letters
/// as typed; Return inserts the letters as typed; 1–9 insert that candidate
/// of the selected row; ←/→ move the selection; ↓ or Tab expands the bar into more rows (and then
/// moves down a row), ↑ moves up a row and collapses from the first; Backspace removes a letter;
/// Esc collapses, or cancels when not expanded. Punctuation inserts the selected candidate and
/// then the punctuation, full-width after Chinese or Japanese candidates and as typed after
/// English ones. Choosing a candidate that covers only the start of the letters inserts it and
/// leaves the rest to go on typing.
///
/// Not composing, punctuation and Space follow the text before the cursor (`textBeforeCursor`,
/// or what was inserted last when the application does not tell): full-width after Chinese or
/// Japanese, otherwise left to the application. Punctuation that closes a word (`,.!?;:)]}`) typed
/// right after the space Space added to an English word takes that space's place (`hello,`).
public final class Composer {
    public let engine: Engine
    public private(set) var input = ""
    public private(set) var list = CandidateList(input: "", firstRow: [], more: [])
    /// The candidates in rows: the first row is the bar, the others are shown when expanded.
    public private(set) var rows: [[Candidate]] = []
    public private(set) var isExpanded = false
    /// Row and column of the highlighted candidate.
    public private(set) var selectedRow = 0
    public private(set) var selectedColumn = 0
    /// Candidates per row when expanded.
    public var columns = 9
    /// The text before the cursor in the document, when the application tells it.
    public var textBeforeCursor: (() -> String?)?
    /// Optional scheduler for the English pack's blocking spell-checker lookup. Deliver its
    /// completion on the same thread as handle(_:). Other candidates are ready synchronously.
    public var scheduleEnglishCorrections: ((@escaping () -> [String], @escaping ([String]) -> Void) -> Void)?
    /// Called when deferred corrections change the candidates for the current input.
    public var onCandidatesChanged: (() -> Void)?
    /// The script of what was inserted last.
    public private(set) var lastScript = TextScript.latin
    /// When on (the Mac), a punctuation key with other forms opens them as candidates (「 【 [ 『
    /// for [) instead of typing one, except straight after a Latin letter or digit (3.14, hello,).
    /// The one it would have typed comes first and the next key types it, as the next letter does
    /// after a word; Space and Return type the selected one, Backspace and Esc take the key back.
    public var offersMarks = false
    /// Whether what is being composed is a punctuation key's marks, not letters.
    public private(set) var isMark = false
    /// What to show in the document while composing: the letters, or the selected mark.
    public var markedText: String { isMark ? (selected?.text ?? input) : input }
    private var punctuation = Punctuation()
    /// The result being built from several picks (nihaoma: 你好, then 吗): the letters it started
    /// from, the text inserted so far, how many picks, and whether one was not the first candidate.
    private var built: (input: String, text: String, picks: Int, byHand: Bool)?
    /// Whether the last key inserted an English word followed by a space of its own.
    private var spaceAdded = false
    private var inputRevision: UInt64 = 0
    static let closingPunctuation: Set<Character> = [",", ".", "!", "?", ";", ":", ")", "]", "}"]

    public init(engine: Engine) { self.engine = engine }

    public var isComposing: Bool { !input.isEmpty }
    public var selected: Candidate? {
        rows.indices.contains(selectedRow) && rows[selectedRow].indices.contains(selectedColumn)
            ? rows[selectedRow][selectedColumn] : nil
    }
    /// The rows to show: just the bar, or all of them when expanded.
    public var visibleRows: [[Candidate]] { isExpanded ? rows : Array(rows.prefix(1)) }
    public var canExpand: Bool { rows.count > 1 }
    /// 单字 mode: only single Chinese characters and single Japanese kanji (with the kana reading a
    /// single kanji). Kept on the engine, so every text field shows the same mode; it stays on over
    /// what is typed and inserted until turned off.
    public var singleCharacterOnly: Bool { engine.singleCharacterOnly }

    /// Turns 单字 mode on or off, keeping the letters typed, whether the panel is open and, where it
    /// still exists, the highlighted candidate.
    public func setSingleCharacterOnly(_ on: Bool) {
        guard engine.singleCharacterOnly != on else { return }
        engine.singleCharacterOnly = on
        // Choosing the marks of a punctuation key: its candidates are the marks themselves, not words.
        if isMark || !isComposing { return }
        let wasExpanded = isExpanded
        let kept = selected?.text
        setInput(input)
        // Keep the toggle in the expanded panel even if the filter leaves only one row.
        if wasExpanded { isExpanded = on || canExpand }
        guard let kept else { return }
        let visible: [Int] = isExpanded ? Array(rows.indices) : (rows.isEmpty ? [] : [0])
        if let row = visible.first(where: { r in rows[r].contains(where: { $0.text == kept }) }),
           let column = rows[row].firstIndex(where: { $0.text == kept }) {
            selectedRow = row
            selectedColumn = column
        }
    }

    /// The panel's 单字 button.
    public func toggleSingleCharacter() { setSingleCharacterOnly(!engine.singleCharacterOnly) }

    public func handle(_ key: Key) -> ComposerUpdate {
        let afterAddedSpace = spaceAdded
        spaceAdded = false
        if !isComposing {
            switch key {
            case .letter(let c):
                setInput(String(c))
                return ComposerUpdate(handled: true)
            case .digit(let n) where engine.takesDigit(n, after: ""):
                setInput(String(n))   // an Arabizi word starting with a digit (7abibi)
                return ComposerUpdate(handled: true)
            case .space:
                return typeAsScript(" ")
            case .other(let c):
                if afterAddedSpace, Self.closingPunctuation.contains(c), textBeforeCursor?()?.hasSuffix(" ") ?? true {
                    return ComposerUpdate(handled: true, commit: String(c), deleteBefore: 1)
                }
                if offersMarks, startMarks(c, script: Punctuation.script(before: textBeforeCursor?(), fallback: lastScript),
                                           after: textBeforeCursor?()) {
                    return ComposerUpdate(handled: true)
                }
                return typeAsScript(c)
            default:
                return ComposerUpdate(handled: false)
            }
        }
        if isMark, let update = handleMark(key) { return update }
        switch key {
        case .letter(let c):
            setInput(input + String(c))
        case .backspace:
            setInput(String(input.dropLast()))
        case .escape:
            if isExpanded { collapse() } else { reset() }
        case .space:
            return choose(selected, spaceAfter: true)
        case .enter:
            engine.history?.record(input: input, text: input)
            engine.noteInserted(.raw)
            return commit(input, script: .latin)
        case .digit(let n) where engine.takesDigit(n, after: input):
            setInput(input + String(n))
        case .digit(let n) where input.allSatisfy(\.isNumber):
            // A number after all (2 then 0): typed as itself.
            return commit(input + String(n), script: .latin)
        case .digit(let n):
            let row = rows.indices.contains(selectedRow) ? rows[selectedRow] : []
            guard n >= 1, n <= row.count else { return ComposerUpdate(handled: true) }
            return choose(row[n - 1])
        case .left:
            if selectedColumn > 0 { selectedColumn -= 1 }
            else if isExpanded, selectedRow > 0 { selectedRow -= 1; selectedColumn = rows[selectedRow].count - 1 }
        case .right:
            if selectedColumn + 1 < rows[selectedRow].count { selectedColumn += 1 }
            else if isExpanded, selectedRow + 1 < rows.count { selectedRow += 1; selectedColumn = 0 }
        case .down, .tab:
            if !isExpanded { isExpanded = canExpand }
            else if selectedRow + 1 < rows.count {
                selectedRow += 1
                selectedColumn = min(selectedColumn, rows[selectedRow].count - 1)
            }
        case .up:
            if selectedRow > 0 {
                selectedRow -= 1
                selectedColumn = min(selectedColumn, rows[selectedRow].count - 1)
            } else if isExpanded { collapse() }
        case .other("-") where Romaji.toHiragana(input) != nil:
            // After whole kana, "-" is the long vowel mark ー, as in other Japanese input methods.
            setInput(input + "-")
        case .other(let c):
            // Insert the selected candidate, then the punctuation in its script.
            let candidate = selected?.consumed == nil ? selected : nil
            let script = TextScript(candidate?.kind ?? .raw)
            engine.noteInserted(candidate?.kind ?? .raw)
            if offersMarks, script != .latin {
                // The word goes in, and the key's marks wait to be chosen after it.
                let word = candidate?.text ?? input
                lastScript = script
                reset()
                if startMarks(c, script: script, after: word) { return ComposerUpdate(handled: true, commit: word) }
                return ComposerUpdate(handled: true, commit: word + punctuation.convert(c, for: script))
            }
            let text = (candidate?.text ?? input) + punctuation.convert(c, for: script)
            return commit(text, script: script)
        }
        return ComposerUpdate(handled: true)
    }

    /// What typing `c` (`.other(c)`) would insert now, without typing it: for showing on a
    /// punctuation key. Composing, it follows the selected candidate's script; otherwise the text
    /// before the cursor, as typing it would.
    public func mark(for c: Character) -> String {
        var copy = punctuation
        if isComposing {
            if c == "-", Romaji.toHiragana(input) != nil { return "ー" }
            let candidate = selected?.consumed == nil ? selected : nil
            return copy.convert(c, for: TextScript(candidate?.kind ?? .raw))
        }
        return copy.convert(c, for: Punctuation.script(before: textBeforeCursor?(), fallback: lastScript))
    }

    /// Chooses a candidate by position (a click in the panel).
    public func choose(row: Int, column: Int) -> ComposerUpdate {
        guard rows.indices.contains(row), rows[row].indices.contains(column) else { return ComposerUpdate(handled: true) }
        if isMark { return ComposerUpdate(handled: true, commit: commitMark(rows[row][column])) }
        return choose(rows[row][column])
    }

    /// Ends composition, inserting the selected candidate (used when the input method is switched away).
    public func finish() -> String? {
        guard isComposing else { return nil }
        if isMark { return commitMark(selected) }
        let candidate = selected?.consumed == nil ? selected : nil
        lastScript = TextScript(candidate?.kind ?? .raw)
        engine.noteInserted(candidate?.kind ?? .raw)
        reset()
        return candidate?.text ?? input
    }

    public func reset() {
        built = nil
        setInput("")
    }

    private func collapse() {
        isExpanded = false
        selectedRow = 0
        selectedColumn = min(selectedColumn, max(0, (rows.first?.count ?? 1) - 1))
    }

    private func setInput(_ s: String) {
        inputRevision &+= 1
        isMark = false
        input = s
        let scheduler = scheduleEnglishCorrections
        let deferCorrections = scheduler != nil && engine.english?.lexicon is PackEnglish
        let date = Date()
        list = engine.candidates(for: s, at: date, englishCorrections: deferCorrections ? [] : nil)
        rows = candidateRows(for: list)
        isExpanded = false
        selectedRow = 0
        selectedColumn = 0
        if let scheduler, let lookup = engine.englishCorrectionLookup(for: s) {
            let revision = inputRevision
            scheduler(lookup) { [weak self] corrections in
                guard let self, self.inputRevision == revision, !self.isMark, !corrections.isEmpty,
                      !self.engine.turnedOff.contains(.en) else { return }
                self.applyEnglishCorrections(corrections, at: date)
            }
        }
    }

    private func candidateRows(for candidates: CandidateList) -> [[Candidate]] {
        var result = candidates.firstRow.isEmpty ? [] : [candidates.firstRow]
        var rest = candidates.more[...]
        while !rest.isEmpty {
            result.append(Array(rest.prefix(columns)))
            rest = rest.dropFirst(columns)
        }
        return result
    }

    private func applyEnglishCorrections(_ corrections: [String], at date: Date) {
        let updated = engine.candidates(for: input, at: date, englishCorrections: corrections)
        guard updated.firstRow != list.firstRow || updated.more != list.more else { return }
        let newRows = candidateRows(for: updated)
        // An explicit selection stays on the same word, even when the new entries change its position.
        if isExpanded || selectedColumn != 0, let text = selected?.text {
            let visible = isExpanded ? newRows[...] : newRows.prefix(1)
            guard let row = visible.firstIndex(where: { $0.contains { $0.text == text } }),
                  let column = visible[row].firstIndex(where: { $0.text == text }) else { return }
            selectedRow = row
            selectedColumn = column
        }
        list = updated
        rows = newRows
        onCandidatesChanged?()
    }

    /// With `spaceAfter` (chosen with Space), an English candidate or the letters as typed is
    /// followed by a half-width space, so the next word can be typed straight away.
    private func choose(_ candidate: Candidate?, spaceAfter: Bool = false) -> ComposerUpdate {
        let space = spaceAfter ? " " : ""
        guard let candidate else {
            engine.noteInserted(.raw)
            spaceAdded = spaceAfter
            return commit(input + space, script: .latin)
        }
        engine.history?.record(input: input, text: candidate.text)
        engine.noteInserted(candidate.kind)
        let byHand = (built?.byHand ?? false) || candidate != rows.first?.first
        let soFar = (input: built?.input ?? input, text: (built?.text ?? "") + candidate.text,
                     picks: (built?.picks ?? 0) + 1, byHand: byHand)
        if let n = candidate.consumed, n < input.count {
            // Covers only the start: insert it and keep composing the rest.
            lastScript = TextScript(candidate.kind)
            setInput(String(input.dropFirst(n)))
            built = soFar
            return ComposerUpdate(handled: true, commit: candidate.text)
        }
        if soFar.byHand || soFar.picks > 1 { remember(soFar.input, soFar.text, last: candidate.kind) }
        let script = TextScript(candidate.kind)
        spaceAdded = spaceAfter && script == .latin
        return commit(candidate.text + (script == .latin ? space : ""), script: script)
    }

    /// A result built by hand becomes a custom word under all the letters typed for it, when it is
    /// 2–4 Chinese or Japanese characters (CustomWords decides). Built from several picks, it is
    /// also learned for those letters, so it comes first next time.
    private func remember(_ input: String, _ text: String, last kind: CandidateKind) {
        let kind: CandidateKind = kind == .chinese ? .chinese : JapaneseConverter.kind(of: text)
        if engine.customWords?.add(input: input, word: text, kind: kind) == true, built != nil {
            engine.history?.record(input: input, text: text)
        }
    }

    private func commit(_ text: String, script: TextScript) -> ComposerUpdate {
        lastScript = script
        reset()
        return ComposerUpdate(handled: true, commit: text)
    }

    /// Opens the marks of key `c` as candidates, the one it types in `script` first; false when it
    /// has no others or comes straight after a Latin letter or digit (`before`), where it is typed.
    private func startMarks(_ c: Character, script: TextScript, after before: String?) -> Bool {
        if script == .latin, let last = before?.last, last.isASCII, last.isLetter || last.isNumber { return false }
        let marks = punctuation.marks(for: c, script: script)
        guard marks.count > 1 else { return false }
        let candidates = marks.map { mark -> Candidate in
            let kind: CandidateKind
            switch Punctuation.script(before: mark, fallback: script == .latin ? .chinese : script) {
            case .latin: kind = .raw
            case .chinese: kind = .chinese
            case .japanese: kind = .hiragana
            }
            return Candidate(text: mark, kind: kind, cost: 0)
        }
        setInput("")
        input = String(c)
        list = CandidateList(input: input, firstRow: candidates, more: [])
        rows = [candidates]
        isMark = true
        return true
    }

    /// A key while choosing a mark; nil for the keys that move the selection as usual.
    private func handleMark(_ key: Key) -> ComposerUpdate? {
        switch key {
        case .backspace, .escape:
            reset()
            return ComposerUpdate(handled: true)
        case .space, .enter:
            return ComposerUpdate(handled: true, commit: commitMark(selected))
        case .digit(let n):
            guard n >= 1, n <= rows[0].count else { return ComposerUpdate(handled: true) }
            return ComposerUpdate(handled: true, commit: commitMark(rows[0][n - 1]))
        case .letter, .other:
            // Typing on: the selected mark goes in, then the key does what it does.
            let mark = commitMark(selected)
            let next = handle(key)
            return ComposerUpdate(handled: next.handled, commit: mark + (next.commit ?? ""))
        case .left, .right, .up, .down, .tab:
            return nil
        }
    }

    /// Inserts a mark: it decides the script of what comes next, and closes or opens quotes.
    private func commitMark(_ candidate: Candidate?) -> String {
        let mark = candidate?.text ?? input
        punctuation.noteTyped(mark)
        lastScript = Punctuation.script(before: mark, fallback: lastScript)
        reset()
        return mark
    }

    /// Not composing: types `c` full-width after Chinese or Japanese text, or lets the application type it.
    private func typeAsScript(_ c: Character) -> ComposerUpdate {
        let script = Punctuation.script(before: textBeforeCursor?(), fallback: lastScript)
        lastScript = script
        let text = punctuation.convert(c, for: script)
        return text == String(c) ? ComposerUpdate(handled: false) : ComposerUpdate(handled: true, commit: text)
    }
}
