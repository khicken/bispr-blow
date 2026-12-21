using LLama.Native;

namespace BisprBlow;

// Follows a reply through the text it is copying, and guesses what comes next. Where the reply leaves
// the text (a filler dropped, a word capitalised) it finds its place again by the reply's last words,
// and guesses nothing until it has: a wrong guess costs more than none.
sealed class DraftCursor(LLamaToken[] source, Func<LLamaToken, string> text)
{
    const int Smallest = 8;
    public const int Largest = 32;
    // One word is enough to find the place this close ahead; further off it takes two.
    const int Near = 12;
    const int Context = 4;

    readonly string[] words = [.. source.Select(t => Plain(text(t)))];
    readonly List<string> said = [];
    int at, size = Smallest;
    bool lost;

    public LLamaToken[] Next() => lost ? [] : source[at..Math.Min(source.Length, at + size)];

    // Longer guesses while they hold, short ones after a miss.
    public void Checked(bool allRight) => size = allRight ? Math.Min(Largest, size * 2) : Smallest;

    public void Accept(LLamaToken token)
    {
        var word = Plain(text(token));
        if (word.Length > 0) said.Add(word);
        if (!lost && at < source.Length && source[at].Equals(token)) { at++; return; }
        // Punctuation the reply added stands between two words of the text, so the place holds; if the
        // text has a different mark here, the reply replaced it.
        if (word.Length == 0)
        {
            if (at < source.Length && words[at].Length == 0) at++;
            return;
        }
        var (best, found) = (0, -1);
        for (var i = 0; i < words.Length; i++)
        {
            var length = Matching(i);
            if (length == 0 || length == 1 && (i < at || i >= at + Near)) continue;
            if (length > best || length == best && Math.Abs(i - at) < Math.Abs(found - at)) (best, found) = (length, i);
        }
        lost = found < 0;
        if (!lost) at = found + 1;
    }

    // How many of the reply's last words end at `i` in the text, up to `Context`.
    int Matching(int i)
    {
        var count = 0;
        for (var s = said.Count - 1; s >= 0 && count < Context; s--, i--, count++)
        {
            while (count > 0 && i >= 0 && words[i].Length == 0) i--;
            if (i < 0 || words[i] != said[s]) break;
        }
        return count;
    }

    static string Plain(string token) => string.Concat(token.Where(char.IsLetterOrDigit)).ToLowerInvariant();
}
