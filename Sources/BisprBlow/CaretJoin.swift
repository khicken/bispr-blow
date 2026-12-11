import Foundation

// Fits a dictation to the text already left of the caret, so a paragraph dictated in pieces reads as
// one: "the build passed" after "I checked and" goes in as " the build passed", not "The build passed".
// Every piece of cleanup sees only its own words and starts a sentence, so this has to run last.
enum CaretJoin {
    // `before` is the field's text left of the caret, nil when it could not be read. nil, or an empty
    // field, changes nothing. `isEnglish` takes a lowercased word.
    static func fit(_ text: String, before: String?, vocabulary: [String],
                    isEnglish: (String) -> Bool) -> String {
        guard let before, !before.isEmpty, let first = text.first else { return text }
        var out = text

        // Spaces and tabs only: a newline before the caret is a line start. Closing quotes and brackets
        // are looked past, so `."` still ends a sentence.
        let tail = before.reversed().drop { $0 == " " || $0 == "\t" || "\"'”’)]".contains($0) }
        if let last = tail.first, !".!?\n\r".contains(last) {
            out = lowercasedFirstWord(out, vocabulary: vocabulary, isEnglish: isEnglish)
        }

        if let previous = before.last, needsSpace(after: previous), !",.!?;:)]}'’\"”".contains(first) {
            out = " " + out
        }
        return out
    }

    // A space goes after a word, a number, sentence punctuation or a closing bracket or curly quote. Not
    // after an opener or a joiner like ( [ { / @ # - _, a straight quote (open or close is unknown), or
    // CJK text, which is written without spaces.
    private static func needsSpace(after previous: Character) -> Bool {
        if ".,!?;:)]}”’".contains(previous) { return true }
        guard previous.isLetter || previous.isNumber, let scalar = previous.unicodeScalars.first?.value else { return false }
        switch scalar {
        case 0x3040...0x30FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xAC00...0xD7AF, 0xF900...0xFAFF: return false
        default: return true
        }
    }

    private static func lowercasedFirstWord(_ text: String, vocabulary: [String],
                                            isEnglish: (String) -> Bool) -> String {
        let word = String(text.prefix { $0.isLetter || $0 == "'" || $0 == "’" })
        guard let head = word.first, head.isUppercase,
              // "I", "I'm", "I'll": the pronoun is always capital.
              word != "I", !word.hasPrefix("I'"), !word.hasPrefix("I’"),
              // "API", "GitHub": a capital past the first letter is a name or an acronym.
              !word.dropFirst().contains(where: \.isUppercase),
              !vocabulary.contains(where: { term in
                  term.split(separator: " ").first.map { $0.caseInsensitiveCompare(word) == .orderedSame } ?? false
              }),
              isEnglish(word.lowercased())
        else { return text }
        return head.lowercased() + text.dropFirst()
    }

    // Whether a lowercased word is ordinary English, from the same list `LLMCleaner.englishWords`
    // reads. Not that set itself: it lowercases every entry, so "Sarah", "Paris" and "Monday", which
    // the list only spells with a capital, would pass and lose theirs. Missing list: nothing passes,
    // so every capital stays.
    static func isEnglish(_ word: String) -> Bool {
        let stem = word.split(whereSeparator: { $0 == "'" || $0 == "’" }).first.map(String.init) ?? word
        return lowercaseWords.contains(stem)
    }

    // Built off the insertion path: `DictationController` touches it when recording starts.
    static let lowercaseWords: Set<String> = {
        guard let text = try? String(contentsOfFile: "/usr/share/dict/words", encoding: .utf8)
        else { return [] }
        return Set(text.split(separator: "\n").lazy
            .filter { $0.first?.isLowercase == true }
            .map(String.init))
    }()
}
