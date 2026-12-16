import Foundation

extension LLMCleaner {
    // MARK: - Deterministic filler removal

    // Removes the fillers a regex gets right every time. Runs on the model's output too: measured on
    // qwen3-0.6b, the model leaves "uh" and discourse "like" in about as often as it strips them.
    //
    // Two tiers, because the cost of a mistake is asymmetric. "um" and friends are never words, and
    // neither are "oh", "hm", "hmm". "like" and "you know" are, so those are only touched in the
    // shapes a real use never takes.
    private static let hardFillers = ["um", "umm", "ummm", "uh", "uhh", "uhhh",
                                      "er", "erm", "ah", "oh", "hm", "hmm"]
    // Words a comma after a filler follows. In history.json, a comma there almost always punctuated
    // only the filler ("for, um, red"); "sign in, uh, then" loses a real one, and keeps its words.
    private static let midClauseWords = ["the", "a", "an", "for", "on", "of", "to", "in", "at", "with",
                                         "from", "and", "but", "or", "because", "if", "our", "your",
                                         "my", "their", "his", "her", "its", "is", "are", "was", "be",
                                         "very"]

    // How much of a stutter `stripFillers` takes out. The rule path trusts that nobody repeats a word
    // on purpose; a model's output was already cleaned, so a repeat left in it is more likely real
    // ("I had had enough"), and on the coding path repeats can be identifiers or commands.
    enum RepeatMode { case all, cautious, off }

    static func stripFillers(_ text: String, repeats: RepeatMode = .all) -> String {
        // Stutters first too, so a model's "like like," collapses before the comma-bracketed pass.
        var text = collapseRepeats(text, mode: repeats)
        let hard = hardFillers.joined(separator: "|")
        // A filler standing as its own sentence takes its full stop with it, or "Oh. Uh. the login
        // flow" comes out "Oh.. the login flow". Looped: one call rewrites each match once and a
        // consumed separator stops the next match starting, and these arrive in runs.
        let standalone = "(?i)(^|[.!?]\\s+|\u{1})(?:\(hard))\\s*[.!?]+\\s*"
        while true {
            let next = text.replacingOccurrences(of: standalone, with: "$1\u{1}",
                                                 options: .regularExpression)
            if next == text { break }
            text = next
        }
        // Opening a sentence, comma or no comma. The next word takes the capital the filler held.
        text = text.replacingOccurrences(
            of: "(?i)(^|[.!?]\\s+|\u{1})(?:\(hard)),?\\s+", with: "$1\u{1}",
            options: .regularExpression)
        // A filler carries off the comma punctuating it, or removing the word strands it against the
        // previous one ("Update the uh, this cookbook, Doc." → "Update the, this cookbook, Doc.") —
        // and a dictation at or under `verbatimWords` gets no model pass to tidy it. One pass, not
        // two: the leading `[\s\u{1}]` also matches the space inside ", um,", so a comma-bracketed
        // filler collapses to a single comma. That comma is right after "Basically" and wrong after
        // "is" ("is, um, standard"), so after a word in `midClauseWords` both commas go first.
        text = text.replacingOccurrences(
            of: "(?i)\\b(\(midClauseWords.joined(separator: "|")))\\s*,\\s*(?:\(hard))\\s*,\\s*",
            with: "$1 ", options: .regularExpression)
        text = text.replacingOccurrences(
            of: "(?i)(^|[\\s\u{1}])(?:\(hard))\\s*,\\s*", with: "$1", options: .regularExpression)
        // Anywhere else. `(^|[\s,\u{1}])` keeps "umbrella" and "uh-huh" intact, and counts a marker
        // left above as a word boundary so "um uh the tests" loses both fillers.
        for filler in hardFillers {
            text = text.replacingOccurrences(
                of: "(?i)(^|[\\s,\u{1}])\(filler)([\\s,.!?]|$)",
                with: "$1$2",
                options: .regularExpression
            )
        }
        for hedge in ["like", "you know"] {
            // Bracketed by commas: "it was, like, really slow". A real "like" is never bracketed.
            // Replaced by a space — the commas were only there for the hedge.
            text = text.replacingOccurrences(
                of: "(?i),\\s*\(hedge)\\s*,\\s*", with: " ", options: .regularExpression)
            // Trailing: "it's too slow, you know."
            text = text.replacingOccurrences(
                of: "(?i),\\s*\(hedge)\\s*([.!?]|$)", with: "$1", options: .regularExpression)
        }
        // Opening a sentence: "Too high. Like, way too high." \u{1} marks where the capital goes;
        // a transcript never contains one.
        text = text.replacingOccurrences(
            of: "(?i)(^|[.!?]\\s+)(?:like|you know),\\s*", with: "$1\u{1}", options: .regularExpression)
        text = stripBareLike(text)
        while let mark = text.range(of: "\u{1}") {
            let rest = text[mark.upperBound...]
            text = String(text[..<mark.lowerBound]) + rest.prefix(1).uppercased() + String(rest.dropFirst())
        }
        // Removing a filler can leave a stutter behind ("like um like" → "like like").
        return tidy(collapseRepeats(text, mode: repeats))
    }

    // Bare "like" with no comma, only in shapes where it cannot be the verb or a comparison. The rest
    // ("it could be like closer to") stays with the prompt: a wrong guess eats "sounds like really
    // bad news", "I like it", "do it like this". In history.json (500 dictations, 2026-12-10) the
    // 0.6b left a filler "like" in 30+ model cleanups; these shapes are the ones with no real reading.
    //
    // What follows has to be a speaker restarting ("Like I understand", "Like why", "and like
    // we're"), never a verb that turns "like" into "as" ("Like I said", "like we did last time").
    private static let likeRestart = "(?:i|i'm|you|you're|we|we're|they|they're|he|she|it's|there's|that's"
        + "|why|please|maybe|make|just|literally|actually|honestly|basically|currently)"
    private static let likeAsVerbs = "(?:said|say|says|mentioned|discussed|talked|agreed|did|do|does|"
        + "had|have|planned|wanted|expected|thought|told|showed|asked|suggested|know)"
    // An approximating adverb after "like" ("can like easily use", "is like really slow") is filler
    // when the word before cannot make "like" the verb. After "to" or a modal it still can — "used
    // to like really spicy food", "you can like really obscure bands" — so those hosts take only
    // the adverbs that never modify an object.
    private static let likeCopulas = "(?:is|are|was|were|be|it's|that's|and|but|or|so|then|because)"
    private static let likeModals = "(?:to|can|could|should|will|gonna|wanna|gotta)"
    private static let likeSentenceAdverbs = "(?:actually|literally|basically|definitely|probably|"
        + "honestly|easily|currently)"

    static func stripBareLike(_ text: String) -> String {
        var text = text
        // Sentence-initial, and after a conjunction that opens a restart: "Like why can't we",
        // "and like we're not". `\u{1}` is the capital marker `stripFillers` may have left.
        text = text.replacingOccurrences(
            of: "(?i)(^|[.!?]\\s+|\u{1})like\\s+(?=\(likeRestart)\\s+(?!\(likeAsVerbs)\\b)\\w)",
            with: "$1\u{1}", options: .regularExpression)
        text = text.replacingOccurrences(
            of: "(?i)\\b(and|but|or|so)\\s+like\\s+(?=\(likeRestart)\\s+(?!\(likeAsVerbs)\\b)\\w)",
            with: "$1 ", options: .regularExpression)
        text = text.replacingOccurrences(
            of: "(?i)\\b(\(likeCopulas))\\s+like\\s+(?=(?:\(likeSentenceAdverbs)|really|totally|super)\\b)",
            with: "$1 ", options: .regularExpression)
        text = text.replacingOccurrences(
            of: "(?i)\\b(\(likeModals))\\s+like\\s+(?=\(likeSentenceAdverbs)\\b)",
            with: "$1 ", options: .regularExpression)
        return text
    }

    // A stutter: "the the", "I I", "simulation simulation". With commas between, only for words a
    // speaker trips on rather than repeats for emphasis ("I, I think", "like, like, like"), and only
    // mid-sentence, so "Yep, yep." and "really, really slow" are left alone.
    //
    // `.cautious` collapses only same-case repeats of words that are never doubled on purpose: "Will
    // will" stays, and so do "had had", "that that", "really really", "no no" and the rest of
    // `repeatable`.
    private static let repeatable = "had|that|is|really|very|so|no|yes|yeah|yep|bye|ha|haha|now|well|too"
        + "|more|much|many|far|long|go"

    static func collapseRepeats(_ text: String, mode: RepeatMode = .all) -> String {
        if mode == .off { return text }
        if mode == .cautious {
            var text = text.replacingOccurrences(
                of: "\\b(?!(?i:\(repeatable))\\b)([A-Za-z][\\w']*)(\\s+\\1)+\\b", with: "$1",
                options: .regularExpression)
            text = text.replacingOccurrences(
                of: "\\b(like|i|i'm|we|you|they|it|it's|the|a|to|and|but|my)(,\\s+\\1)+\\b(?=,?\\s+\\w)",
                with: "$1", options: .regularExpression)
            return text
        }
        var text = text.replacingOccurrences(
            of: "(?i)\\b([a-z][\\w']*)(\\s+\\1)+\\b", with: "$1", options: .regularExpression)
        text = text.replacingOccurrences(
            of: "(?i)\\b(like|i|i'm|we|you|they|it|it's|the|a|to|and|but|so|is|my)(,\\s+\\1)+\\b(?=,?\\s+\\w)",
            with: "$1", options: .regularExpression)
        return text
    }

    // MARK: - Self-corrections

    // "send it Tuesday, no, Wednesday" → "send it Wednesday". Only inside a closed class — weekdays,
    // months, numbers, times — where both sides are plainly alternatives for one slot, so the swap
    // cannot be a list ("X, or actually Y, or maybe Z" has no closed class). Never on the coding path:
    // see CLAUDE.md, resolving a self-correction there is unrecoverable when it was really a list.
    private static let correctionClasses: [String] = [
        "(?:monday|tuesday|wednesday|thursday|friday|saturday|sunday|today|tomorrow|tonight)",
        // Not "may": it is a modal far more often than a month.
        "(?:january|february|march|april|june|july|august|september|october|november|december)",
        // Not right after a number word: in "thirty five, no, forty" the "five" is half of a number.
        "(?<!\\b(?:one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|thirteen|fourteen|fifteen|"
            + "sixteen|seventeen|eighteen|nineteen|twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety|"
            + "hundred|thousand)[\\s-])"
            + "(?:\\d+(?::\\d\\d)?(?:\\s?[ap]\\.?m\\.?)?|one|two|three|four|five|six|seven|eight|nine|ten|"
            + "eleven|twelve|fifteen|twenty|thirty|forty|fifty|hundred|thousand)",
    ]
    // "no" needs its own punctuation, or "one, no one else" would read as a correction.
    private static let correctionMarker =
        "(?:(?:no[,.]|(?:sorry|wait|actually|i mean|or rather)[,.]?)\\s+){1,3}"

    static func applySelfCorrections(_ text: String) -> String {
        var text = text
        for slot in correctionClasses {
            let pattern = "(?i)\\b\(slot)[,.]?\\s+\(correctionMarker)(\(slot))(?!\\w)"
            while true {
                let next = text.replacingOccurrences(of: pattern, with: "$1", options: .regularExpression)
                if next == text { break }
                text = next
            }
        }
        return text
    }

    // Collapse leftover whitespace and dangling commas. The lookahead is load-bearing: punctuation is
    // only pulled back onto the previous word when it ENDS something, or every leading-dot filename
    // gets glued to the word before ("check the .env file" → "check the.env file").
    private static func tidy(_ text: String) -> String {
        var text = text.replacingOccurrences(of: "\\s{2,}", with: " ", options: .regularExpression)
        // A filler removed from between commas leaves both behind, and the pull-back below welds them
        // into ",,". Collapse here so any producer is covered.
        text = text.replacingOccurrences(of: ",(\\s*,)+", with: ",", options: .regularExpression)
        text = text.replacingOccurrences(of: "\\s+([,.!?])(?=\\s|$)", with: "$1",
                                         options: .regularExpression)
        text = text.replacingOccurrences(of: "^[,\\s]+", with: "", options: .regularExpression)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Spoken lists

    // One family per list, so "first ... two ..." is not a sequence. Digits are there because the
    // model writes "1." itself often enough.
    private static let ordinals: [(words: [String], marker: NSRegularExpression)] = [
        ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten"],
        ["first", "second", "third", "fourth", "fifth", "sixth", "seventh", "eighth", "ninth", "tenth"],
        (1...10).map(String.init),
    ].map { words in
        (words, try! NSRegularExpression(
            pattern: "(?i)\\b(\(words.joined(separator: "|")))(?:\\s*[,:.](?=\\s)|\\s+is\\b)\\s*"))
    }

    // A long dictation listing several points becomes one bullet per point. A sentence that carries
    // on the last one (starts with "so", "that", "basically"... or is under five words) joins its bullet.
    // Two points after the first must open with a listing word: on length alone it bulleted every long
    // paragraph of questions or reasoning, which was 2 of 2 times it fired on Kaleb's history.
    static func bulleted(_ text: String) -> String {
        guard !text.contains("\n"), text.split(separator: " ").count >= 80 else { return text }
        let carryOn: Set<String> = ["so", "basically", "again", "like", "this", "that", "it", "which",
                                    "but", "because", "or", "plus", "then"]
        var points: [String] = []
        text.enumerateSubstrings(in: text.startIndex..., options: .bySentences) { sentence, _, _, _ in
            guard let sentence = sentence?.trimmingCharacters(in: .whitespaces), !sentence.isEmpty else { return }
            let words = sentence.split(separator: " ")
            let first = words.first.map { $0.lowercased().trimmingCharacters(in: .punctuationCharacters) } ?? ""
            if let last = points.last, words.count < 5 || carryOn.contains(first) {
                points[points.count - 1] = last + " " + sentence
            } else {
                points.append(sentence)
            }
        }
        let cued = points.dropFirst().filter {
            listOpener.firstMatch(in: $0, range: NSRange($0.startIndex..., in: $0)) != nil
        }
        return points.count >= 4 && cued.count >= 2 ? points.map { "- " + $0 }.joined(separator: "\n") : text
    }

    private static let listOpener = try! NSRegularExpression(pattern: "(?i)^(?:and )?(?:also|another|next|"
        + "finally|lastly|additionally|second(?:ly)?|third(?:ly)?|one more|the other thing|the last thing)\\b")

    // Line-start list marks become real bullets. The model writes "- ", and outside code a bullet reads
    // as a list in any app, where "- " needs Markdown.
    static func bulletMarks(_ text: String) -> String {
        text.replacingOccurrences(of: "(?m)^[-*] (?=\\S)", with: "• ", options: .regularExpression)
    }

    // "One, X, two, Y, and three, Z" becomes a numbered list, one item per line. Why each condition
    // exists, with the real dictation behind it, is in CLAUDE.md and `checkNumberedList`. The last item
    // ends with its sentence, because nothing spoken marks where a list stops.
    static func numberedList(_ text: String) -> String {
        guard !text.contains("\n") else { return text }
        let ns = text as NSString
        for (family, regex) in ordinals {
            let markers = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
            func value(_ marker: NSTextCheckingResult) -> Int? {
                family.firstIndex(of: ns.substring(with: marker.range(at: 1)).lowercased())
            }
            func opensClause(_ marker: NSTextCheckingResult) -> Bool {
                ns.substring(to: marker.range.location)
                    .range(of: "(?i)(?:^|[.!?:,]\\s|\\band\\s)$", options: .regularExpression) != nil
            }
            // Mid-clause, only a comma or colon marks a list: "this one is broken. Two, ..." is prose.
            func canStart(_ marker: NSTextCheckingResult) -> Bool {
                value(marker) == 0 && (opensClause(marker)
                    || ns.substring(with: NSRange(location: NSMaxRange(marker.range(at: 1)),
                                                  length: NSMaxRange(marker.range) - NSMaxRange(marker.range(at: 1))))
                        .contains(where: { $0 == "," || $0 == ":" }))
            }
            for (start, first) in markers.enumerated() where canStart(first) {
                var chain = [first]
                for next in markers[(start + 1)...] {
                    // "the first one is the Canary ... so one, how do I test it? Two, ..." counts
                    // from the "one" nearest the "two".
                    if chain.count == 1, canStart(next) { chain = [next]; continue }
                    guard opensClause(next) else { continue }
                    guard value(next) == chain.count else { break }
                    chain.append(next)
                }
                guard chain.count >= 2 else { continue }

                var items: [String] = []
                for (i, marker) in chain.enumerated() {
                    let from = marker.range.upperBound
                    let to = i + 1 < chain.count ? chain[i + 1].range.location : ns.length
                    items.append(ns.substring(with: NSRange(location: from, length: to - from)))
                }
                // The last item stops at its first sentence end; the rest is prose again.
                var tail = ""
                if let end = items[items.count - 1].range(of: "[.!?](?=\\s|$)", options: .regularExpression) {
                    tail = String(items[items.count - 1][end.upperBound...])
                    items[items.count - 1] = String(items[items.count - 1][..<end.upperBound])
                }
                // A comma or "and" was only joining the items.
                items = items.map {
                    $0.replacingOccurrences(of: "(?i)(?:[\\s,]+|\\band\\b)+$", with: "", options: .regularExpression)
                }
                guard items.allSatisfy({ $0.contains(where: \.isLetter) }) else { continue }
                // "One is X, two is Y, and three is Z." should not end only its last item with a stop.
                if items.dropLast().allSatisfy({ $0.last.map { !".!?".contains($0) } ?? true }), items[items.count - 1].hasSuffix(".") {
                    items[items.count - 1].removeLast()
                }

                var intro = ns.substring(to: chain[0].range.location).trimmingCharacters(in: .whitespaces)
                if intro.hasSuffix(",") { intro.removeLast() }
                if let last = intro.last, !".!?:".contains(last) { intro += ":" }
                let list = items.enumerated()
                    .map { "\($0.offset + 1). \($0.element.prefix(1).uppercased())\($0.element.dropFirst())" }
                    .joined(separator: "\n")
                let rest = tail.trimmingCharacters(in: .whitespaces)
                return (intro.isEmpty ? "" : intro + "\n") + list
                    + (rest.isEmpty ? "" : "\n\n" + numberedList(rest))
            }
        }
        return text
    }

    // MARK: - Rule-based fallback

    // `corrections` is false on the coding path, where a resolved self-correction may really have
    // been a list of options; see `applySelfCorrections`.
    static func ruleClean(_ raw: String, corrections: Bool = false) -> String {
        var text = stripFillers(raw)
        if corrections { text = applySelfCorrections(text) }
        if let first = text.first, first.isLowercase {
            text = first.uppercased() + text.dropFirst()
        }
        return text
    }
}
