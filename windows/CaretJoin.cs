using System.IO;

namespace BisprBlow;

// Fits a dictation to the text already left of the caret, so a paragraph dictated in pieces reads as
// one: "the build passed" after "I checked and" goes in as " the build passed", not "The build passed".
// Every piece of cleanup sees only its own words and starts a sentence, so this has to run last.
// Mirror of Sources/BisprBlow/CaretJoin.swift.
public static class CaretJoin
{
    // `before` is the field's text left of the caret, null when it could not be read. null, or an
    // empty field, changes nothing. `isEnglish` takes a lowercased word.
    public static string Fit(string text, string? before, IReadOnlyList<string> vocabulary, Func<string, bool> isEnglish)
    {
        if (string.IsNullOrEmpty(before) || text.Length == 0) return text;
        var output = text;

        // Spaces and tabs only: a newline before the caret is a line start. Closing quotes and brackets
        // are looked past, so `."` still ends a sentence.
        var i = before.Length - 1;
        while (i >= 0 && (before[i] == ' ' || before[i] == '\t' || "\"'”’)]".Contains(before[i]))) i--;
        if (i >= 0 && !".!?\n\r".Contains(before[i]))
            output = LowercasedFirstWord(output, vocabulary, isEnglish);

        if (NeedsSpaceAfter(before[^1]) && !",.!?;:)]}'’\"”".Contains(text[0]))
            output = " " + output;
        return output;
    }

    // A space goes after a word, a number, sentence punctuation or a closing bracket or curly quote. Not
    // after an opener or a joiner like ( [ { / @ # - _, a straight quote (open or close is unknown), or
    // CJK text, which is written without spaces.
    static bool NeedsSpaceAfter(char previous)
    {
        if (".,!?;:)]}”’".Contains(previous)) return true;
        if (!char.IsLetterOrDigit(previous)) return false;
        return !(previous is >= '\u3040' and <= '\u30FF' or >= '\u3400' and <= '\u4DBF'
                 or >= '\u4E00' and <= '\u9FFF' or >= '\uAC00' and <= '\uD7AF' or >= '\uF900' and <= '\uFAFF');
    }

    static string LowercasedFirstWord(string text, IReadOnlyList<string> vocabulary, Func<string, bool> isEnglish)
    {
        var length = 0;
        while (length < text.Length && (char.IsLetter(text[length]) || text[length] == '\'' || text[length] == '’')) length++;
        var word = text[..length];
        if (word.Length == 0 || !char.IsUpper(word[0])) return text;
        // "I", "I'm", "I'll": the pronoun is always capital.
        if (word == "I" || word.StartsWith("I'") || word.StartsWith("I’")) return text;
        // "API", "GitHub": a capital past the first letter is a name or an acronym.
        if (word.Skip(1).Any(char.IsUpper)) return text;
        if (vocabulary.Any(term => term.Split(' ', StringSplitOptions.RemoveEmptyEntries).FirstOrDefault() is { } head
                                   && string.Equals(head, word, StringComparison.OrdinalIgnoreCase))) return text;
        if (!isEnglish(word.ToLowerInvariant())) return text;
        return char.ToLowerInvariant(word[0]) + text[1..];
    }

    // Whether a lowercased word is ordinary English, from the same list LLMCleaner.EnglishWords reads.
    // Not that set itself: it lowercases every entry, so "Sarah", "Paris" and "Monday", which the list
    // only spells with a capital, would pass and lose theirs. Missing list: nothing passes, so every
    // capital stays.
    public static bool IsEnglish(string word)
    {
        var stem = word.Split('\'', '’')[0];
        return LowercaseWords.Contains(stem);
    }

    // Built off the insertion path: DictationController touches it when recording starts.
    public static IReadOnlySet<string> LowercaseWords => lowercaseWords.Value;

    static readonly Lazy<IReadOnlySet<string>> lowercaseWords = new(() =>
    {
        var path = Path.Combine(System.AppContext.BaseDirectory, "Resources", "words.txt");
        try
        {
            return File.Exists(path)
                ? File.ReadLines(path).Select(w => w.Trim()).Where(w => w.Length > 0 && char.IsLower(w[0])).ToHashSet()
                : new HashSet<string>();
        }
        catch (Exception) { return new HashSet<string>(); }
    });
}
