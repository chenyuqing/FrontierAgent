package ai.frontier.mobile;

import android.content.Context;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.text.SpannableStringBuilder;
import android.text.Spanned;
import android.text.method.LinkMovementMethod;
import android.text.style.StyleSpan;
import android.text.style.TypefaceSpan;
import android.text.style.URLSpan;
import android.text.style.ClickableSpan;
import android.util.Patterns;
import android.view.View;
import android.widget.HorizontalScrollView;
import android.widget.LinearLayout;
import android.widget.TextView;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/** Native, selectable Markdown. Model text is never executed as HTML or JavaScript. */
final class MarkdownView {
    private static final Pattern HEADING = Pattern.compile("^(#{1,6})\\s+(.+)$");
    private static final Pattern LIST = Pattern.compile("^(\\s*)([-+*]|\\d+[.)])\\s+(.+)$");
    private static final Pattern TABLE_RULE = Pattern.compile(":?-{3,}:?");
    private static final Pattern LINK = Pattern.compile("\\[([^]\\n]+)]\\((https?://[^\\s)]+)\\)");
    private final Context context;
    private final int ink, accent;
    private final java.util.function.Consumer<String> citation;

    private MarkdownView(Context context, int ink, int accent) {
        this(context, ink, accent, null);
    }
    private MarkdownView(Context context, int ink, int accent, java.util.function.Consumer<String> citation) {
        this.context = context; this.ink = ink; this.accent = accent; this.citation = citation;
    }

    static View render(Context context, String source, int ink, int accent) {
        return new MarkdownView(context, ink, accent).blocks(source);
    }
    static View render(Context context, String source, int ink, int accent, java.util.function.Consumer<String> citation) {
        return new MarkdownView(context, ink, accent, citation).blocks(source);
    }

    private int dp(int value) { return Math.round(value * context.getResources().getDisplayMetrics().density); }
    private LinearLayout column() {
        LinearLayout result = new LinearLayout(context); result.setOrientation(LinearLayout.VERTICAL); return result;
    }
    private TextView text(String source) {
        TextView view = new TextView(context);
        view.setText(MathText.inline(context, source, ink, citation)); view.setTextSize(15); view.setTextColor(ink);
        view.setLineSpacing(dp(5), 1.08f); view.setTextIsSelectable(true);
        view.setBreakStrategy(android.text.Layout.BREAK_STRATEGY_HIGH_QUALITY);
        view.setMovementMethod(LinkMovementMethod.getInstance()); view.setLinkTextColor(accent);
        return view;
    }
    private void add(LinearLayout into, View view, int margin) {
        LinearLayout.LayoutParams params = new LinearLayout.LayoutParams(-1, -2);
        params.bottomMargin = dp(margin); into.addView(view, params);
    }
    private GradientDrawable background(int color) {
        GradientDrawable drawable = new GradientDrawable(); drawable.setColor(color); drawable.setCornerRadius(dp(8)); return drawable;
    }

    private LinearLayout blocks(String source) {
        LinearLayout result = column();
        String[] lines = source.replace("\r\n", "\n").replace('\r', '\n').split("\n", -1);
        for (int i = 0; i < lines.length;) {
            String line = lines[i], trimmed = line.trim();
            if (trimmed.isEmpty()) { i++; continue; }
            if (trimmed.startsWith("```") || trimmed.startsWith("~~~")) {
                int fenceLength = 3; while (fenceLength < trimmed.length() && trimmed.charAt(fenceLength) == trimmed.charAt(0)) fenceLength++;
                String fence = trimmed.substring(0, fenceLength), language = trimmed.substring(fenceLength).trim();
                StringBuilder code = new StringBuilder(); i++; int codeStart = i;
                while (i < lines.length && !(lines[i].trim().startsWith(fence) && lines[i].trim().chars().allMatch(c -> c == fence.charAt(0)))) {
                    if (i > codeStart) code.append('\n'); code.append(lines[i++]);
                }
                if (i < lines.length) i++;
                LinearLayout box = column(); box.setPadding(dp(12), dp(10), dp(12), dp(10));
                box.setBackground(background(MobileUi.SOFT));
                if (!language.isEmpty()) {
                    TextView label = text(language); label.setTextSize(11); label.setTextColor(accent); add(box, label, 7);
                }
                HorizontalScrollView scroll = new HorizontalScrollView(context);
                TextView content = text(""); content.setText(code.toString()); content.setTypeface(Typeface.MONOSPACE);
                content.setTextSize(13); content.setHorizontallyScrolling(true); scroll.addView(content); box.addView(scroll);
                add(result, box, 12); continue;
            }
            if (trimmed.startsWith("$$") || trimmed.startsWith("\\[")) {
                String marker = trimmed.startsWith("$$") ? "$$" : "\\]";
                StringBuilder formula = new StringBuilder(trimmed.substring(2)); i++;
                while (formula.indexOf(marker) < 0 && i < lines.length) formula.append('\n').append(lines[i++]);
                int end = formula.indexOf(marker);
                if (end < 0) { add(result, text(trimmed.substring(0, 2) + formula), 12); continue; }
                HorizontalScrollView scroll = new HorizontalScrollView(context);
                scroll.addView(MathText.block(context, formula.substring(0, end).trim(), ink));
                scroll.setContentDescription("数学公式，可横向滚动，长按复制 LaTeX"); add(result, scroll, 14);
                String tail = formula.substring(end + marker.length()).trim(); if (!tail.isEmpty()) add(result, text(tail), 12);
                continue;
            }
            if (i + 1 < lines.length && line.contains("|") && isTableRule(lines[i + 1])) {
                String[] headers = cells(line), rules = cells(lines[i + 1]);
                if (headers.length == rules.length) {
                    java.util.List<String[]> rows = new java.util.ArrayList<>(); rows.add(headers); i += 2;
                    while (i < lines.length && lines[i].contains("|") && !lines[i].trim().isEmpty()) rows.add(cells(lines[i++]));
                    HorizontalScrollView scroll = new HorizontalScrollView(context); LinearLayout table = column();
                    int[] widths = new int[headers.length];
                    for (int col = 0; col < widths.length; col++) {
                        int length = 0; for (String[] row : rows) if (col < row.length) length = Math.max(length, row[col].length());
                        widths[col] = Math.max(136, Math.min(280, length * 8 + 28));
                    }
                    for (int r = 0; r < rows.size(); r++) table.addView(tableRow(rows.get(r), r, rules, widths));
                    scroll.setContentDescription("表格，可横向滚动查看所有列"); scroll.addView(table); add(result, scroll, 12); continue;
                }
            }
            Matcher heading = HEADING.matcher(trimmed), list = LIST.matcher(line);
            if (heading.matches()) {
                TextView title = text(heading.group(2)); title.setTypeface(null, Typeface.BOLD);
                title.setTextSize(heading.group(1).length() == 1 ? 23 : heading.group(1).length() == 2 ? 19 : 16);
                title.setPadding(0, dp(9), 0, dp(3)); add(result, title, 10); i++; continue;
            }
            if (trimmed.matches("(-{3,}|\\*{3,}|_{3,})")) {
                View rule = new View(context); rule.setBackgroundColor(MobileUi.LINE);
                LinearLayout.LayoutParams params = new LinearLayout.LayoutParams(-1, dp(1)); params.bottomMargin = dp(12);
                result.addView(rule, params); i++; continue;
            }
            if (list.matches()) {
                LinearLayout row = new LinearLayout(context); row.setOrientation(LinearLayout.HORIZONTAL);
                row.setPadding(dp(Math.min(list.group(1).length() * 5, 40)), 0, 0, 0);
                String marker = list.group(2); TextView bullet = text(marker.matches("[-+*]") ? "•" : marker);
                row.addView(bullet, new LinearLayout.LayoutParams(dp(marker.length() > 3 ? 40 : 28), -2));
                row.addView(text(list.group(3)), new LinearLayout.LayoutParams(0, -2, 1)); add(result, row, 6); i++; continue;
            }
            if (trimmed.startsWith(">")) {
                StringBuilder quote = new StringBuilder();
                while (i < lines.length && lines[i].trim().startsWith(">")) {
                    if (quote.length() > 0) quote.append('\n'); quote.append(lines[i++].trim().substring(1).trim());
                }
                LinearLayout quoteBox = new LinearLayout(context); quoteBox.setOrientation(LinearLayout.HORIZONTAL); quoteBox.setBackground(background(MobileUi.SOFT));
                View bar = new View(context); bar.setBackgroundColor(accent); quoteBox.addView(bar, new LinearLayout.LayoutParams(dp(3), -1));
                TextView view = text(quote.toString()); view.setTextSize(13); view.setTextColor(MobileUi.MUTED); view.setPadding(dp(12), dp(10), dp(12), dp(10));
                quoteBox.addView(view, new LinearLayout.LayoutParams(0, -2, 1)); add(result, quoteBox, 14); continue;
            }
            StringBuilder paragraph = new StringBuilder(line); i++;
            while (i < lines.length && !lines[i].trim().isEmpty() && !startsBlock(lines, i)) paragraph.append('\n').append(lines[i++]);
            add(result, text(paragraph.toString()), 12);
        }
        return result;
    }

    private static boolean startsBlock(String[] lines, int index) {
        String line = lines[index].trim();
        return HEADING.matcher(line).matches() || LIST.matcher(line).matches() || line.startsWith(">")
                || line.startsWith("```") || line.startsWith("~~~") || line.startsWith("$$") || line.startsWith("\\[") || line.matches("(-{3,}|\\*{3,}|_{3,})")
                || (index + 1 < lines.length && isTableRule(lines[index + 1]));
    }
    private static boolean isTableRule(String line) {
        if (!line.contains("|")) return false;
        String[] parts = cells(line);
        if (parts.length == 0) return false;
        for (String part : parts) if (!TABLE_RULE.matcher(part).matches()) return false;
        return true;
    }
    static String[] cells(String line) {
        String value=line.trim(); java.util.List<String> cells=new java.util.ArrayList<>();
        StringBuilder cell=new StringBuilder();
        for(int i=value.startsWith("|")?1:0;i<value.length();) {
            int close=MathText.close(value,i);
            if(close>=0) { int end=close+MathText.delimiterLength(value,i); cell.append(value,i,end); i=end; continue; }
            char c=value.charAt(i);
            if(c=='\\' && i+1<value.length()) { cell.append(c).append(value.charAt(i+1)); i+=2; continue; }
            if(c=='|') { cells.add(cell.toString().trim()); cell.setLength(0); } else cell.append(c);
            i++;
        }
        if(!value.endsWith("|") || cell.length()>0) cells.add(cell.toString().trim());
        return cells.toArray(new String[0]);
    }
    private View tableRow(String[] cells, int index, String[] rules, int[] widths) {
        LinearLayout row = new LinearLayout(context); row.setOrientation(LinearLayout.HORIZONTAL);
        row.setBackgroundColor(index == 0 ? MobileUi.SOFT : Color.WHITE);
        for (int col=0; col<widths.length; col++) {
            TextView view = text(col<cells.length?cells[col].trim():""); view.setTextSize(13); view.setPadding(dp(10), dp(10), dp(10), dp(10));
            if (index==0) view.setTypeface(null, Typeface.BOLD);
            String rule=rules[col].trim(); view.setGravity(rule.endsWith(":") ? (rule.startsWith(":") ? android.view.Gravity.CENTER : android.view.Gravity.RIGHT) : android.view.Gravity.LEFT);
            GradientDrawable border=new GradientDrawable(); border.setColor(index==0?MobileUi.SOFT:index%2==0?0xFFFAFAFA:Color.WHITE); border.setStroke(dp(1),MobileUi.LINE); view.setBackground(border);
            row.addView(view, new LinearLayout.LayoutParams(dp(widths[col]), -1));
        }
        return row;
    }

    static SpannableStringBuilder inline(String source) {
        SpannableStringBuilder out = inline(source, 0);
        Matcher urls = Patterns.WEB_URL.matcher(out);
        while (urls.find()) {
            String url = urls.group();
            if ((url.startsWith("https://") || url.startsWith("http://"))
                    && out.getSpans(urls.start(), urls.end(), URLSpan.class).length == 0
                    && out.getSpans(urls.start(), urls.end(), TypefaceSpan.class).length == 0) {
                out.setSpan(new URLSpan(url), urls.start(), urls.end(), Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
            }
        }
        return out;
    }

    static SpannableStringBuilder inline(String source, java.util.function.Consumer<String> citation) {
        SpannableStringBuilder out = inline(source);
        if (citation == null) return out;
        Matcher refs = Pattern.compile("\\[(S[0-9]+)\\]").matcher(out);
        while (refs.find()) {
            if (out.getSpans(refs.start(), refs.end(), ClickableSpan.class).length > 0
                    || out.getSpans(refs.start(), refs.end(), TypefaceSpan.class).length > 0) continue;
            String id = refs.group(1);
            out.setSpan(new ClickableSpan() {
                @Override public void onClick(View view) { citation.accept(id); }
            }, refs.start(), refs.end(), Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
        }
        return out;
    }

    private static SpannableStringBuilder inline(String source, int depth) {
        SpannableStringBuilder out = new SpannableStringBuilder();
        if (depth > 4) return out.append(source);
        for (int i = 0; i < source.length();) {
            char c = source.charAt(i);
            if (c == '\\' && i + 1 < source.length()) { out.append(source.charAt(i + 1)); i += 2; continue; }
            if (c == '[') {
                Matcher link = LINK.matcher(source); link.region(i, source.length());
                if (link.lookingAt()) {
                    int start = out.length(); out.append(inline(link.group(1), depth + 1));
                    out.setSpan(new URLSpan(link.group(2)), start, out.length(), Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
                    i = link.end(); continue;
                }
            }
            String delimiter = c == '`' ? "`" : source.startsWith("**", i) ? "**"
                    : source.startsWith("__", i) ? "__" : c == '*' ? "*" : null;
            if (delimiter != null) {
                int end = source.indexOf(delimiter, i + delimiter.length());
                if (end > i + delimiter.length()) {
                    int start = out.length(); String inside = source.substring(i + delimiter.length(), end);
                    out.append(c == '`' ? inside : inline(inside, depth + 1));
                    Object span = c == '`' ? new TypefaceSpan("monospace") : new StyleSpan(delimiter.length() == 2 ? Typeface.BOLD : Typeface.ITALIC);
                    out.setSpan(span, start, out.length(), Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
                    i = end + delimiter.length(); continue;
                }
            }
            out.append(c); i++;
        }
        return out;
    }
}
