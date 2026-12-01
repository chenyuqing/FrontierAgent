package ai.frontier.mobile;

import android.content.Context;
import android.content.res.Configuration;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.graphics.RectF;
import android.graphics.pdf.PdfDocument;
import android.view.View;
import android.view.ViewGroup;
import android.widget.HorizontalScrollView;
import android.widget.LinearLayout;
import android.widget.TextView;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.util.ArrayList;

/** Render the native Markdown views, with line-safe page breaks and full-width tables. */
final class ReportPdf {
    private static final int WIDTH = 523, HEIGHT = 730;
    private final PdfDocument document = new PdfDocument();
    private PdfDocument.Page page;
    private int pages;
    private float y;
    private final String title;
    private ReportPdf(String title) { this.title = title; }

    static void write(Context context, String markdown, String title, File output) throws Exception {
        if (android.os.Looper.myLooper() != android.os.Looper.getMainLooper()) throw new IllegalStateException("PDF views need the UI thread");
        if (markdown.length() > 100_000) throw new IOException("报告超过 10 万字符，请分段导出 PDF 或分享 Markdown 原文");
        Configuration config = new Configuration(context.getResources().getConfiguration()); config.densityDpi = 160; config.fontScale = 1;
        Context printContext = context.createConfigurationContext(config);
        LinearLayout content = (LinearLayout) MarkdownView.render(printContext, markdown, Color.BLACK, 0xFF226655);
        ReportPdf writer = new ReportPdf(title);
        try {
            for (int i = 0; i < content.getChildCount(); i++) {
                View block = content.getChildAt(i);
                if (block instanceof HorizontalScrollView scroll) {
                    View body = scroll.getChildAt(0);
                    if (body instanceof LinearLayout table) {
                        for (int row = 0; row < table.getChildCount(); row++) writer.block(table.getChildAt(row), true);
                    } else writer.block(body, true);
                } else { unwrap(block); writer.block(block, false); }
            }
            if (writer.page == null) writer.newPage();
            writer.document.finishPage(writer.page); writer.page = null;
            try (FileOutputStream stream = new FileOutputStream(output)) { writer.document.writeTo(stream); }
        } catch (Exception error) { output.delete(); throw error; }
        finally { if (writer.page != null) writer.document.finishPage(writer.page); writer.document.close(); }
    }
    private static void unwrap(View view) {
        if (view instanceof TextView text) { text.setHorizontallyScrolling(false); text.setTextIsSelectable(false); }
        if (!(view instanceof ViewGroup group)) return;
        for (int i = 0; i < group.getChildCount(); i++) {
            View child = group.getChildAt(i);
            if (child instanceof HorizontalScrollView scroll && scroll.getChildCount() > 0) {
                View body = scroll.getChildAt(0); scroll.removeView(body); group.removeViewAt(i);
                group.addView(body, i, new ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)); child = body;
            }
            unwrap(child);
        }
    }
    private void newPage() throws IOException {
        if (page != null) document.finishPage(page);
        page = null;
        if (++pages > 200) throw new IOException("报告超过 200 页，请分段导出");
        page = document.startPage(new PdfDocument.PageInfo.Builder(595, 842, pages).create()); y = 0;
        Paint label = new Paint(Paint.ANTI_ALIAS_FLAG); label.setTextSize(9); label.setColor(Color.GRAY);
        page.getCanvas().drawText("FA · " + title.substring(0, Math.min(title.length(), 50)), 36, 32, label);
        page.getCanvas().drawText(Integer.toString(pages), 290, 818, label);
    }
    private void block(View view, boolean naturalWidth) throws IOException {
        int measuredWidth = WIDTH;
        if (naturalWidth && view instanceof LinearLayout row) {
            measuredWidth = 0;
            for (int i = 0; i < row.getChildCount(); i++) {
                View cell = row.getChildAt(i);
                ViewGroup.LayoutParams params = cell.getLayoutParams();
                if (params.height == ViewGroup.LayoutParams.MATCH_PARENT) { params.height = ViewGroup.LayoutParams.WRAP_CONTENT; cell.setLayoutParams(params); }
                measuredWidth += Math.max(1, params.width);
            }
        }
        int widthSpec = View.MeasureSpec.makeMeasureSpec(naturalWidth && !(view instanceof LinearLayout) ? 0 : measuredWidth,
            naturalWidth && !(view instanceof LinearLayout) ? View.MeasureSpec.UNSPECIFIED : View.MeasureSpec.EXACTLY);
        view.measure(widthSpec, View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED));
        view.layout(0, 0, view.getMeasuredWidth(), view.getMeasuredHeight());
        if (view.getWidth() == 0 || view.getHeight() == 0) return;
        float scale = Math.min(1, WIDTH / (float) view.getWidth());
        if (naturalWidth) scale = Math.min(scale, (HEIGHT - 10f) / view.getHeight());
        if (page == null) newPage();
        float total = view.getHeight() * scale;
        if (total <= HEIGHT && y + total > HEIGHT) newPage();
        ArrayList<RectF> lines = new ArrayList<>(); collectLines(view, 0, lines);
        float offset = 0;
        while (offset < view.getHeight()) {
            float available = (HEIGHT - y) / scale, end = Math.min(view.getHeight(), offset + available);
            boolean adjusted;
            do {
                adjusted = false;
                for (RectF line : lines) if (line.top < end - 0.1f && line.bottom > end + 0.1f) { end = line.top; adjusted = true; }
            } while (adjusted && end > offset);
            if (end <= offset + 0.1f) {
                if (y > 0) { newPage(); continue; }
                throw new IOException("报告有超出页面的内容，请导出 Markdown 原文");
            }
            Canvas canvas = page.getCanvas(); canvas.save(); canvas.translate(36, 58 + y); canvas.scale(scale, scale);
            canvas.clipRect(0, 0, view.getWidth(), end - offset); canvas.translate(0, -offset); view.draw(canvas); canvas.restore();
            y += (end - offset) * scale; offset = end;
            if (offset < view.getHeight()) newPage();
        }
        y += 12;
    }
    private static void collectLines(View view, float top, ArrayList<RectF> lines) {
        if (view instanceof TextView text && text.getLayout() != null) {
            android.text.Layout layout = text.getLayout();
            for (int i = 0; i < layout.getLineCount(); i++) lines.add(new RectF(0, top + text.getTotalPaddingTop() + layout.getLineTop(i), 1, top + text.getTotalPaddingTop() + layout.getLineBottom(i)));
        } else if (view instanceof ViewGroup group) {
            for (int i = 0; i < group.getChildCount(); i++) collectLines(group.getChildAt(i), top + group.getChildAt(i).getTop(), lines);
        }
    }
}
