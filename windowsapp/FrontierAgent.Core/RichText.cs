using System.Text;
using System.Text.RegularExpressions;
namespace FrontierAgent.Core;

public sealed record RichBlock(string Kind, string Text, string[][]? Rows = null, int[]? Alignments = null);
public sealed record InlinePart(string Kind, string Text);
public static partial class RichText
{
    [GeneratedRegex(@"^:?-{3,}:?$")] private static partial Regex TableRule();
    public static string[] Cells(string line)
    {
        var value = line.Trim(); var list = new List<string>(); var cell = new StringBuilder(); int fence = 0; char math = '\0';
        for (int i = value.StartsWith('|') ? 1 : 0; i < value.Length;)
        {
            char c = value[i];
            if (c == '\\' && i + 1 < value.Length) { if (fence == 0 && value[i+1] == '(') math = '('; if (fence == 0 && value[i+1] == ')' && math == '(') math = '\0'; cell.Append(c).Append(value[i+1]); i += 2; continue; }
            if (c == '`' && math == '\0')
            {
                int n = 1; while (i+n < value.Length && value[i+n] == '`') n++;
                if (fence == 0) fence = n; else if (fence == n) fence = 0;
                cell.Append('`', n); i += n; continue;
            }
            if (c == '$' && fence == 0 && math != '(') math = math == '\0' ? '$' : '\0';
            if (c == '|' && fence == 0 && math == '\0') { list.Add(cell.ToString().Trim()); cell.Clear(); }
            else cell.Append(c);
            i++;
        }
        if (!value.EndsWith('|') || cell.Length > 0) list.Add(cell.ToString().Trim());
        return list.ToArray();
    }
    public static int[]? Separator(string line)
    {
        var values = Cells(line);
        return line.Contains('|') && values.Length > 0 && values.All(x => TableRule().IsMatch(x))
            ? values.Select(x => x.EndsWith(':') ? x.StartsWith(':') ? 0 : 1 : -1).ToArray() : null;
    }
    public static List<RichBlock> Parse(string source)
    {
        var lines = source.Replace("\r\n", "\n").Replace('\r', '\n').Split('\n'); var blocks = new List<RichBlock>();
        for (int i = 0; i < lines.Length;)
        {
            var line = lines[i].Trim();
            if (line.Length == 0) { i++; continue; }
            if (line.StartsWith("```") || line.StartsWith("~~~"))
            {
                char c = line[0]; int n = line.TakeWhile(x => x == c).Count(); var body = new List<string>(); i++;
                while (i < lines.Length && !(lines[i].Trim().Length >= n && lines[i].Trim().All(x => x == c))) body.Add(lines[i++]);
                if (i < lines.Length) i++;
                blocks.Add(new("code:" + line[n..].Trim(), string.Join('\n', body))); continue;
            }
            if (line.StartsWith("$$") || line.StartsWith(@"\["))
            {
                var close = line.StartsWith("$$") ? "$$" : @"\]"; var text = line[2..]; i++;
                while (!text.Contains(close, StringComparison.Ordinal) && i < lines.Length) text += "\n" + lines[i++];
                var end = text.IndexOf(close, StringComparison.Ordinal);
                if (end < 0) blocks.Add(new("text", line[..2] + text));
                else { blocks.Add(new("math", text[..end].Trim())); if (text[(end+2)..].Trim().Length > 0) blocks.Add(new("text", text[(end+2)..])); }
                continue;
            }
            if (i+1 < lines.Length && Separator(lines[i+1]) is { } align && Cells(line).Length == align.Length)
            {
                var rows = new List<string[]> { Cells(line) }; i += 2;
                while (i < lines.Length && lines[i].Contains('|') && lines[i].Trim().Length > 0)
                { var cells = Cells(lines[i++]); rows.Add(Enumerable.Range(0, align.Length).Select(c => c < cells.Length ? cells[c] : "").ToArray()); }
                blocks.Add(new("table", "", rows.ToArray(), align)); continue;
            }
            int hashes = line.TakeWhile(x => x == '#').Count();
            if (hashes is >= 1 and <= 6 && line.Length > hashes && line[hashes] == ' ') blocks.Add(new("h" + hashes, line[(hashes+1)..]));
            else if (line is "---" or "***" or "___") blocks.Add(new("rule", ""));
            else if (line.StartsWith('>')) blocks.Add(new("quote", line[1..].TrimStart()));
            else if (Regex.IsMatch(line, @"^[-+*]\s+")) blocks.Add(new("text", "• " + line[2..]));
            else blocks.Add(new("text", lines[i]));
            i++;
        }
        return blocks;
    }
    public static List<InlinePart> Inline(string source)
    {
        var parts = new List<InlinePart>(); var text = new StringBuilder();
        void Flush() { if (text.Length > 0) { parts.Add(new("text", text.ToString())); text.Clear(); } }
        for (int i = 0; i < source.Length;)
        {
            if (source[i] == '`')
            {
                int n = source[i..].TakeWhile(x => x == '`').Count(); var marker = new string('`', n);
                int end = source.IndexOf(marker, i+n, StringComparison.Ordinal);
                if (end >= 0) { Flush(); parts.Add(new("code", source[(i+n)..end])); i = end+n; continue; }
            }
            bool slash = source[i..].StartsWith(@"\("), dollar = source[i] == '$' && i+1 < source.Length && !char.IsWhiteSpace(source[i+1]) && source[i+1] != '$';
            if (slash || dollar)
            {
                int n = slash ? 2 : 1; var close = slash ? @"\)" : "$"; int end = source.IndexOf(close, i+n, StringComparison.Ordinal);
                if (end > i+n)
                {
                    var latex = source[(i+n)..end];
                    if (!latex.Contains('\n') && !char.IsWhiteSpace(latex[^1]) && (slash || !Regex.IsMatch(latex, @"^[\d.,]+$")))
                    { Flush(); parts.Add(new("math", latex)); i = end+close.Length; continue; }
                }
            }
            if (source[i] == '\\' && i+1 < source.Length) { text.Append(source[i]).Append(source[i+1]); i += 2; }
            else text.Append(source[i++]);
        }
        Flush(); return parts;
    }
}
