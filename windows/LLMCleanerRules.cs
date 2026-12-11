using System.Text.RegularExpressions;

namespace BisprBlow;

public partial class LLMCleaner
{
    // These regexes are built per call from a handful of patterns, so the default cache of 15 would
    // recompile them on every dictation.
    static LLMCleaner() => Regex.CacheSize = 128;

    // ---- Deterministic filler removal

    // Removes the fillers a regex gets right every time. Runs on the model's output too: measured on
    // qwen3-0.6b, the model leaves "uh" and discourse "like" in about as often as it strips them.
    //
    // Two tiers, because the cost of a mistake is asymmetric. "um" and friends are never words, and
    // neither are "oh", "hm", "hmm". "like" and "you know" are, so those are only touched in the
    // shapes a real use never takes.
    static readonly string[] HardFillers = ["um", "umm", "ummm", "uh", "uhh", "uhhh",
                                            "er", "erm", "ah", "oh", "hm", "hmm"];
    // Words a comma after a filler follows. In history.json, a comma there almost always punctuated
    // only the filler ("for, um, red"); "sign in, uh, then" loses a real one, and keeps its words.
    static readonly string[] MidClauseWords = ["the", "a", "an", "for", "on", "of", "to", "in", "at", "with",
                                               "from", "and", "but", "or", "because", "if", "our", "your",
                                               "my", "their", "his", "her", "its", "is", "are", "was", "be",
                                               "very"];

    // How much of a stutter StripFillers takes out. The rule path trusts that nobody repeats a word
    // on purpose; a model's output was already cleaned, so a repeat left in it is more likely real
    // ("I had had enough"), and on the coding path repeats can be identifiers or commands.
    public enum RepeatMode { All, Cautious, Off }

    public static string StripFillers(string text, RepeatMode repeats = RepeatMode.All)
    {
        // Stutters first too, so a model's "like like," collapses before the comma-bracketed pass.
        text = CollapseRepeats(text, repeats);
        var hard = string.Join("|", HardFillers);
        var mid = string.Join("|", MidClauseWords);
        // A filler standing as its own sentence takes its full stop with it, or "Oh. Uh. the login
        // flow" comes out "Oh.. the login flow". Looped: one call rewrites each match once and a
        // consumed separator stops the next match starting, and these arrive in runs.
        var standalone = $@"(?i)(^|[.!?]\s+|\u0001)(?:{hard})\s*[.!?]+\s*";
        while (true)
        {
            var next = Regex.Replace(text, standalone, "$1\u0001");
            if (next == text) break;
            text = next;
        }
        // Opening a sentence, comma or no comma. The next word takes the capital the filler held.
        text = Regex.Replace(text, $@"(?i)(^|[.!?]\s+|\u0001)(?:{hard}),?\s+", "$1\u0001");
        // A filler carries off the comma punctuating it, or removing the word strands it against the
        // previous one ("Update the uh, this cookbook, Doc." → "Update the, this cookbook, Doc.") —
        // and a dictation at or under `VerbatimWords` gets no model pass to tidy it. One pass, not
        // two: the leading `[\s\u0001]` also matches the space inside ", um,", so a comma-bracketed
        // filler collapses to a single comma. That comma is right after "Basically" and wrong after
        // "is" ("is, um, standard"), so after a word in `MidClauseWords` both commas go first.
        text = Regex.Replace(text, $@"(?i)\b({mid})\s*,\s*(?:{hard})\s*,\s*", "$1 ");
        text = Regex.Replace(text, $@"(?i)(^|[\s\u0001])(?:{hard})\s*,\s*", "$1");
        // Anywhere else. `(^|[\s,\u0001])` keeps "umbrella" and "uh-huh" intact, and counts a marker
        // left above as a word boundary so "um uh the tests" loses both fillers.
        foreach (var filler in HardFillers)
            text = Regex.Replace(text, $@"(?i)(^|[\s,\u0001]){filler}([\s,.!?]|$)", "$1$2");
        foreach (var hedge in new[] { "like", "you know" })
        {
            // Bracketed by commas: "it was, like, really slow". A real "like" is never bracketed.
            // Replaced by a space — the commas were only there for the hedge.
            text = Regex.Replace(text, $@"(?i),\s*{hedge}\s*,\s*", " ");
            // Trailing: "it's too slow, you know."
            text = Regex.Replace(text, $@"(?i),\s*{hedge}\s*([.!?]|$)", "$1");
        }
        // Opening a sentence: "Too high. Like, way too high." \u0001 marks where the capital goes;
        // a transcript never contains one.
        text = Regex.Replace(text, @"(?i)(^|[.!?]\s+)(?:like|you know),\s*", "$1\u0001");
        text = StripBareLike(text);
        for (var mark = text.IndexOf('\u0001'); mark >= 0; mark = text.IndexOf('\u0001'))
        {
            var rest = text[(mark + 1)..];
            var head = rest.Length > 0 ? Elements(rest)[0] : "";
            text = text[..mark] + head.ToUpperInvariant() + rest[head.Length..];
        }
        // Removing a filler can leave a stutter behind ("like um like" → "like like").
        return Tidy(CollapseRepeats(text, repeats));
    }

    // Bare "like" with no comma, only in shapes where it cannot be the verb or a comparison. The rest
    // ("it could be like closer to") stays with the prompt: a wrong guess eats "sounds like really
    // bad news", "I like it", "do it like this". In history.json (500 dictations, 2026-12-10) the
    // 0.6b left a filler "like" in 30+ model cleanups; these shapes are the ones with no real reading.
    // Mirrors LLMCleanerRules.swift.
    //
    // What follows has to be a speaker restarting ("Like I understand", "Like why", "and like
    // we're"), never a verb that turns "like" into "as" ("Like I said", "like we did last time").
    const string LikeRestart = "(?:i|i'm|you|you're|we|we're|they|they're|he|she|it's|there's|that's"
        + "|why|please|maybe|make|just|literally|actually|honestly|basically|currently)";
    const string LikeAsVerbs = "(?:said|say|says|mentioned|discussed|talked|agreed|did|do|does|"
        + "had|have|planned|wanted|expected|thought|told|showed|asked|suggested|know)";
    // An approximating adverb after "like" ("can like easily use", "is like really slow") is filler
    // when the word before cannot make "like" the verb. After "to" or a modal it still can — "used
    // to like really spicy food", "you can like really obscure bands" — so those hosts take only
    // the adverbs that never modify an object.
    const string LikeCopulas = "(?:is|are|was|were|be|it's|that's|and|but|or|so|then|because)";
    const string LikeModals = "(?:to|can|could|should|will|gonna|wanna|gotta)";
    const string LikeSentenceAdverbs = "(?:actually|literally|basically|definitely|probably|"
        + "honestly|easily|currently)";

    public static string StripBareLike(string text)
    {
        // Sentence-initial, and after a conjunction that opens a restart: "Like why can't we",
        // "and like we're not". `\u0001` is the capital marker `StripFillers` may have left.
        text = Regex.Replace(text,
            $@"(?i)(^|[.!?]\s+|\u0001)like\s+(?={LikeRestart}\s+(?!{LikeAsVerbs}\b)\w)", "$1\u0001");
        text = Regex.Replace(text,
            $@"(?i)\b(and|but|or|so)\s+like\s+(?={LikeRestart}\s+(?!{LikeAsVerbs}\b)\w)", "$1 ");
        text = Regex.Replace(text,
            $@"(?i)\b({LikeCopulas})\s+like\s+(?=(?:{LikeSentenceAdverbs}|really|totally|super)\b)", "$1 ");
        text = Regex.Replace(text,
            $@"(?i)\b({LikeModals})\s+like\s+(?={LikeSentenceAdverbs}\b)", "$1 ");
        return text;
    }

    // A stutter: "the the", "I I", "simulation simulation". With commas between, only for words a
    // speaker trips on rather than repeats for emphasis ("I, I think", "like, like, like"), and only
    // mid-sentence, so "Yep, yep." and "really, really slow" are left alone.
    //
    // Cautious collapses only same-case repeats of words that are never doubled on purpose: "Will
    // will" stays, and so do "had had", "that that", "really really", "no no" and the rest of
    // Repeatable.
    const string Repeatable = "had|that|is|really|very|so|no|yes|yeah|yep|bye|ha|haha|now|well|too"
        + "|more|much|many|far|long|go";

    public static string CollapseRepeats(string text, RepeatMode mode = RepeatMode.All)
    {
        if (mode == RepeatMode.Off) return text;
        if (mode == RepeatMode.Cautious)
        {
            text = Regex.Replace(text, $@"\b(?!(?i:{Repeatable})\b)([A-Za-z][\w']*)(\s+\1)+\b", "$1");
            text = Regex.Replace(text,
                @"\b(like|i|i'm|we|you|they|it|it's|the|a|to|and|but|my)(,\s+\1)+\b(?=,?\s+\w)", "$1");
            return text;
        }
        text = Regex.Replace(text, @"(?i)\b([a-z][\w']*)(\s+\1)+\b", "$1");
        text = Regex.Replace(text,
            @"(?i)\b(like|i|i'm|we|you|they|it|it's|the|a|to|and|but|so|is|my)(,\s+\1)+\b(?=,?\s+\w)", "$1");
        return text;
    }

    // ---- Self-corrections

    // "send it Tuesday, no, Wednesday" → "send it Wednesday". Only inside a closed class — weekdays,
    // months, numbers, times — where both sides are plainly alternatives for one slot, so the swap
    // cannot be a list ("X, or actually Y, or maybe Z" has no closed class). Never on the coding path:
    // see CLAUDE.md, resolving a self-correction there is unrecoverable when it was really a list.
    static readonly string[] CorrectionClasses =
    [
        "(?:monday|tuesday|wednesday|thursday|friday|saturday|sunday|today|tomorrow|tonight)",
        // Not "may": it is a modal far more often than a month.
        "(?:january|february|march|april|june|july|august|september|october|november|december)",
        // Not right after a number word: in "thirty five, no, forty" the "five" is half of a number.
        @"(?<!\b(?:one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|thirteen|fourteen|fifteen|"
            + @"sixteen|seventeen|eighteen|nineteen|twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety|"
            + @"hundred|thousand)[\s-])"
            + @"(?:\d+(?::\d\d)?(?:\s?[ap]\.?m\.?)?|one|two|three|four|five|six|seven|eight|nine|ten|"
            + "eleven|twelve|fifteen|twenty|thirty|forty|fifty|hundred|thousand)",
    ];
    // "no" needs its own punctuation, or "one, no one else" would read as a correction.
    const string CorrectionMarker = @"(?:(?:no[,.]|(?:sorry|wait|actually|i mean|or rather)[,.]?)\s+){1,3}";

    public static string ApplySelfCorrections(string text)
    {
        foreach (var slot in CorrectionClasses)
        {
            var pattern = $@"(?i)\b{slot}[,.]?\s+{CorrectionMarker}({slot})(?!\w)";
            while (true)
            {
                var next = Regex.Replace(text, pattern, "$1");
                if (next == text) break;
                text = next;
            }
        }
        return text;
    }

    // Collapse leftover whitespace and dangling commas. The lookahead is load-bearing: punctuation is
    // only pulled back onto the previous word when it ENDS something, or every leading-dot filename
    // gets glued to the word before ("check the .env file" → "check the.env file").
    static string Tidy(string text)
    {
        text = Regex.Replace(text, @"\s{2,}", " ");
        // A filler removed from between commas leaves both behind, and the pull-back below welds them
        // into ",,". Collapse here so any producer is covered.
        text = Regex.Replace(text, @",(\s*,)+", ",");
        text = Regex.Replace(text, @"\s+([,.!?])(?=\s|$)", "$1");
        text = Regex.Replace(text, @"^[,\s]+", "");
        return text.Trim();
    }

    // ---- Spoken lists

    // One family per list, so "first ... two ..." is not a sequence. Digits are there because the
    // model writes "1." itself often enough.
    static readonly (string[] Words, Regex Marker)[] Ordinals = new string[][]
    {
        ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten"],
        ["first", "second", "third", "fourth", "fifth", "sixth", "seventh", "eighth", "ninth", "tenth"],
        Enumerable.Range(1, 10).Select(n => n.ToString()).ToArray(),
    }.Select(words => (words, new Regex(@"(?i)\b(" + string.Join("|", words) + @")(?:\s*[,:.](?=\s)|\s+is\b)\s*"))).ToArray();

    static readonly Regex OpensClauseBefore = new(@"(?i)(?:^|[.!?:,]\s|\band\s)$");

    // "One, X, two, Y, and three, Z" becomes a numbered list, one item per line. Why each condition
    // exists, with the real dictation behind it, is in CLAUDE.md and `SelfCheckText`. The last item
    // ends with its sentence, because nothing spoken marks where a list stops.
    public static string NumberedList(string text)
    {
        if (text.Contains('\n')) return text;
        foreach (var (family, regex) in Ordinals)
        {
            var markers = regex.Matches(text).ToList();
            int Value(Match marker) => Array.IndexOf(family, marker.Groups[1].Value.ToLowerInvariant());
            bool OpensClause(Match marker) => OpensClauseBefore.IsMatch(text[..marker.Index]);
            // Mid-clause, only a comma or colon marks a list: "this one is broken. Two, ..." is prose.
            bool CanStart(Match marker)
            {
                var numberEnd = marker.Groups[1].Index + marker.Groups[1].Length;
                return Value(marker) == 0 && (OpensClause(marker)
                    || text[numberEnd..(marker.Index + marker.Length)].Any(c => c is ',' or ':'));
            }
            for (var start = 0; start < markers.Count; start++)
            {
                if (!CanStart(markers[start])) continue;
                var chain = new List<Match> { markers[start] };
                foreach (var next in markers.Skip(start + 1))
                {
                    // "the first one is the Canary ... so one, how do I test it? Two, ..." counts
                    // from the "one" nearest the "two".
                    if (chain.Count == 1 && CanStart(next)) { chain = [next]; continue; }
                    if (!OpensClause(next)) continue;
                    if (Value(next) != chain.Count) break;
                    chain.Add(next);
                }
                if (chain.Count < 2) continue;

                var items = chain.Select((marker, i) =>
                {
                    var from = marker.Index + marker.Length;
                    var to = i + 1 < chain.Count ? chain[i + 1].Index : text.Length;
                    return text[from..to];
                }).ToList();
                // The last item stops at its first sentence end; the rest is prose again.
                var tail = "";
                if (Regex.Match(items[^1], @"[.!?](?=\s|$)") is { Success: true } end)
                {
                    tail = items[^1][(end.Index + 1)..];
                    items[^1] = items[^1][..(end.Index + 1)];
                }
                // A comma or "and" was only joining the items.
                items = items.Select(item => Regex.Replace(item, @"(?i)(?:[\s,]+|\band\b)+$", "")).ToList();
                if (!items.All(item => Elements(item).Any(IsLetter))) continue;
                // "One is X, two is Y, and three is Z." should not end only its last item with a stop.
                if (items.SkipLast(1).All(item => item.Length == 0 || ".!?".IndexOf(item[^1]) < 0) && items[^1].EndsWith('.'))
                    items[^1] = items[^1][..^1];

                var intro = text[..chain[0].Index].Trim();
                if (intro.EndsWith(',')) intro = intro[..^1];
                if (intro.Length > 0 && ".!?:".IndexOf(intro[^1]) < 0) intro += ":";
                var list = string.Join("\n", items.Select((item, i) =>
                {
                    var first = Elements(item)[0];
                    return $"{i + 1}. {first.ToUpperInvariant()}{item[first.Length..]}";
                }));
                var rest = tail.Trim();
                return (intro.Length == 0 ? "" : intro + "\n") + list
                    + (rest.Length == 0 ? "" : "\n\n" + NumberedList(rest));
            }
        }
        return text;
    }

    // ---- Rule-based fallback

    // `corrections` is false on the coding path, where a resolved self-correction may really have
    // been a list of options; see `ApplySelfCorrections`.
    public static string RuleClean(string raw, bool corrections = false)
    {
        var text = StripFillers(raw);
        if (corrections) text = ApplySelfCorrections(text);
        if (text.Length > 0 && Elements(text)[0] is var first && IsLower(first))
            text = first.ToUpperInvariant() + text[first.Length..];
        return text;
    }
}
