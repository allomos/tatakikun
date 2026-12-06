#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

/// Which candidates are single characters, for the panel's 单字 mode (`Engine.singleCharacterOnly`):
/// one Chinese character, or one Japanese kanji. A kana candidate stays when it spells the reading
/// of a single kanji (日に is how 日 is read, so に and ニ stay beside 日): that is how one kanji's
/// Japanese reading is typed, and the kanji usually follows it. Words of two characters or more, the
/// letters as typed, English and the other languages' words, and the symbols the letters name are
/// not single characters.
enum SingleCharacter {
    /// The single-character candidates of `found`, in their order. `japanese` is the converter whose
    /// dictionary says which kana is one kanji's reading; nil when Japanese is off, which leaves the
    /// kana out.
    static func keep(_ found: [Candidate], japanese: JapaneseConverter?) -> [Candidate] {
        let lexicon = japanese?.lexicon
        var readsOneKanji: [String: Bool] = [:]
        return found.filter { c in
            switch c.kind {
            case .chinese: return isOneCharacter(c.text)
            case .kanji: return isOneCharacter(c.text) && c.text.unicodeScalars.allSatisfy(Kana.isHan)
            case .hiragana, .katakana:
                if let known = readsOneKanji[c.text] { return known }
                let reads = kanaReadsOneKanji(c.text, in: lexicon)
                readsOneKanji[c.text] = reads
                return reads
            case .english, .spanish, .french, .hindi, .bengali, .arabic, .raw: return false
            }
        }
    }

    /// One character (grapheme) on its own.
    static func isOneCharacter(_ text: String) -> Bool { text.count == 1 }

    /// Whether `kana` is the reading of a single kanji in the Japanese dictionary (に → 日,
    /// とう → 東). A long vowel mark ー (from a "-" typed in the romaji, sute-tasu → ステータス) is
    /// tried left out too.
    static func kanaReadsOneKanji(_ kana: String, in lexicon: Lexicon?) -> Bool {
        guard let lexicon else { return false }
        let hiragana = Kana.toHiragana(kana)
        var keys = [hiragana]
        if hiragana.unicodeScalars.contains(where: { $0.value == 0x30FC }) {
            keys.append(String(hiragana.unicodeScalars.filter { $0.value != 0x30FC }))
        }
        for key in keys where !key.isEmpty {
            if lexicon.exact(key).contains(where: { entry in
                entry.word.unicodeScalars.count == 1 && Kana.isHan(entry.word.unicodeScalars.first!)
            }) { return true }
        }
        return false
    }
}
