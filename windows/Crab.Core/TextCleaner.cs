using System.Globalization;
using System.Text;
using System.Text.RegularExpressions;

namespace Crab.Core;

/// <summary>Deterministic cleanup: filler removal, duplicate-word collapse, punctuation spacing, custom corrections.
/// Ported one-for-one from the macOS RuleCleaner so both platforms produce the same text.</summary>
public static class RuleCleaner
{
    private static readonly Regex Fillers = new(
        @"\b(?:um+|uh+|uhm+|erm+|hmm+|mmm+)\b,?\s*",
        RegexOptions.IgnoreCase | RegexOptions.Compiled);

    private static readonly Regex Duplicates = new(
        @"\b([a-z']+)(?:\s+\1\b)+",
        RegexOptions.IgnoreCase | RegexOptions.Compiled);

    private static readonly Regex LowercaseI = new(@"\bi\b(?!\.)", RegexOptions.IgnoreCase | RegexOptions.Compiled);
    private static readonly Regex SpaceBeforePunctuation = new(@"[ \t]+([,;:!?])", RegexOptions.Compiled);
    private static readonly Regex PunctuationRunOn = new(@"([,;:!?])(?=[A-Za-z])", RegexOptions.Compiled);
    private static readonly Regex MultiSpace = new(@"[ \t]{2,}", RegexOptions.Compiled);
    private static readonly Regex SpaceBeforeNewline = new(@"[ \t]+\n", RegexOptions.Compiled);
    private static readonly Regex SpaceAfterNewline = new(@"\n[ \t]+", RegexOptions.Compiled);
    private static readonly Regex ManyNewlines = new(@"\n{3,}", RegexOptions.Compiled);
    private static readonly Regex HorizontalSpace = new(@"[ \t]+", RegexOptions.Compiled);

    public static string Clean(string input, CrabSettings settings)
    {
        var text = input.Replace("\r\n", "\n");

        // Normalize spaces on each line, keeping intentional paragraph breaks.
        text = string.Join("\n", text.Split('\n').Select(line => HorizontalSpace.Replace(line, " ").Trim(' ', '\t')));
        text = ManyNewlines.Replace(text, "\n\n");

        foreach (var rule in settings.ReplacementRules)
        {
            text = ApplyReplacement(text, rule);
        }

        text = Fillers.Replace(text, "");
        // Twice handles "the the the".
        text = Duplicates.Replace(text, "$1");
        text = Duplicates.Replace(text, "$1");

        if (settings.Language == "en")
        {
            // The English pronoun "i" is almost always a recognition/typo artifact; leave "i.e." alone.
            text = LowercaseI.Replace(text, "I");
        }
        text = SpaceBeforePunctuation.Replace(text, "$1");
        text = PunctuationRunOn.Replace(text, "$1 ");
        text = MultiSpace.Replace(text, " ");
        text = SpaceBeforeNewline.Replace(text, "\n");
        text = SpaceAfterNewline.Replace(text, "\n");

        text = CapitalizeLineStarts(text);
        return text.Trim();
    }

    // MARK: Guarding against the AI answering instead of editing

    /// <summary>Matches the start of a question, request, or command addressed at someone: "Can you…", "What's…",
    /// "Tell me…", "Write a…", "Explain…", and similar. Used to keep those transcripts away from the AI pass.</summary>
    private static readonly Regex RequestStart = new(
        @"^(?:(?:hey|hi|hello|ok|okay|so|well|and|but|now|you know what)[,\s]+)*(?:please\s+)?(?:(?:can|could|would|will|do|does|did|are|is|was|were|have|has|had|should|may|might)\s+(?:you|i|we|they|he|she|it|there|this|that|anyone|someone|somebody)\b|(?:what|who|whom|whose|where|when|why|how|which)(?:['’]?s|['’]?re|['’]?d|['’]?ll|['’]?ve)?\b|(?:tell|write|explain|describe|give|show|list|summarize|summarise|translate|fix|make|create|generate|draft|help|answer|recommend|suggest|define|compare|calculate|count|imagine|pretend|act|sing|find|plan|design|debug|review|rewrite|continue|complete|brainstorm)\b)",
        RegexOptions.IgnoreCase | RegexOptions.Compiled);

    /// <summary>True when the transcript reads as a question, request, or command — the kind of text a language
    /// model is most likely to answer or obey instead of merely cleaning up.</summary>
    public static bool LooksLikeRequest(string text)
    {
        var trimmed = text.Trim();
        if (trimmed.Length == 0) return false;
        if (trimmed.Contains('?') || trimmed.Contains('？')) return true;
        var firstLine = trimmed.Split('\n', 2)[0];
        var end = firstLine.IndexOfAny(new[] { '.', '!', ';' });
        var firstSentence = end >= 0 ? firstLine[..end] : firstLine;
        return RequestStart.IsMatch(firstSentence.Trim());
    }

    private static readonly HashSet<string> FunctionWords = new(StringComparer.Ordinal)
    {
        "a", "an", "the", "and", "or", "but", "if", "so", "of", "to", "in", "on", "at", "for", "with", "from",
        "by", "as", "is", "are", "was", "were", "be", "been", "being", "am", "do", "does", "did", "have", "has",
        "had", "will", "would", "can", "could", "should", "may", "might", "must", "i", "you", "he", "she", "it",
        "we", "they", "me", "him", "her", "us", "them", "my", "your", "his", "its", "our", "their", "this", "that",
        "these", "those", "there", "here", "what", "which", "who", "whom", "whose", "when", "where", "why", "how",
        "not", "no", "yes", "just", "very", "really", "like", "well", "ok", "okay", "um", "uh", "oh", "ah",
    };

    private static readonly Regex NonAlphanumeric = new(@"[^\p{L}\p{N}\p{M}]+", RegexOptions.Compiled);

    private static List<string> ContentTokens(string text)
        => NonAlphanumeric.Split(text.ToLowerInvariant())
            .Where(token => token.Length > 0 && !FunctionWords.Contains(token))
            .ToList();

    /// <summary>Checks that a model rewrite is still an edit of the transcript rather than a reply to it.
    /// A faithful edit keeps most of the transcript's content words and stays in the same length range;
    /// an answer ("Why did the chicken…") introduces new content and fails.</summary>
    public static bool IsFaithfulEdit(string input, string output)
    {
        var inCount = new StringInfo(input).LengthInTextElements;
        var outCount = new StringInfo(output).LengthInTextElements;
        if (outCount == 0) return false;
        // Rewrites may shorten or expand a little, but must not balloon into an essay or collapse to a word.
        if (outCount > inCount * 2 + 60) return false;
        if (inCount > 60 && outCount * 4 < inCount) return false;

        var inputTokens = ContentTokens(input);
        var outputTokens = ContentTokens(output);
        if (inputTokens.Count == 0) return true;
        if (outputTokens.Count == 0) return false;

        var inputSet = new HashSet<string>(inputTokens, StringComparer.Ordinal);
        var kept = outputTokens.Count(token => inputSet.Contains(token));
        // Share of the output's content words that came from the transcript.
        var precision = (double)kept / outputTokens.Count;
        // Share of the transcript's content words that survived the edit.
        var recall = (double)kept / inputTokens.Count;
        return precision >= 0.5 && recall >= 0.25;
    }

    /// <summary>Cleans model output without second-guessing its wording.</summary>
    public static string SanitizeModelOutput(string input)
    {
        var text = input.Trim();
        if (text.StartsWith("```", StringComparison.Ordinal))
        {
            text = Regex.Replace(text, @"^```[a-zA-Z]*\r?\n?", "");
            text = Regex.Replace(text, @"\r?\n?```$", "");
            text = text.Trim();
        }
        if (text.Length >= 2 && ((text[0] == '"' && text[^1] == '"') || (text[0] == '“' && text[^1] == '”')))
        {
            text = text[1..^1].Trim();
        }
        text = ManyNewlines.Replace(text, "\n\n");
        return text.Trim();
    }

    private static string ApplyReplacement(string text, ReplacementRule rule)
    {
        var from = rule.From;
        if (from.Length == 0) return text;
        var startsWord = char.IsLetterOrDigit(from[0]);
        var endsWord = char.IsLetterOrDigit(from[^1]);
        var pattern = (startsWord ? @"\b" : "") + Regex.Escape(from) + (endsWord ? @"\b" : "");
        try
        {
            var regex = new Regex(pattern, RegexOptions.IgnoreCase);
            return regex.Replace(text, _ => rule.To);
        }
        catch (ArgumentException)
        {
            return text;
        }
    }

    /// <summary>Uppercases the first letter of the text and of each non-empty line if that word is all lowercase.</summary>
    private static string CapitalizeLineStarts(string text)
    {
        var lines = text.Split('\n');
        for (var i = 0; i < lines.Length; i++)
        {
            var line = lines[i];
            if (line.Length == 0 || !char.IsLower(line[0])) continue;
            // Don't touch intentionally camel-cased brands like "iPhone" or "macOS".
            var end = 0;
            while (end < line.Length && !char.IsWhiteSpace(line[end]) && !char.IsPunctuation(line[end])) end++;
            var firstWord = line[..end];
            if (firstWord.Any(char.IsUpper)) continue;
            lines[i] = line[..1].ToUpperInvariant() + line[1..];
        }
        return string.Join("\n", lines);
    }
}
