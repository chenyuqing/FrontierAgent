package ai.frontier.mobile;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.drawable.Drawable;
import android.text.SpannableStringBuilder;
import android.text.Spanned;
import android.text.style.ReplacementSpan;
import android.widget.ImageView;
import android.view.View;
import ru.noties.jlatexmath.JLatexMathAndroid;
import ru.noties.jlatexmath.JLatexMathDrawable;
import java.util.ArrayList;
import java.util.List;

/** Local, native LaTeX drawing; source remains intact for copy/export. */
final class MathText {
    static final class Part {
        final String text; final boolean math, code;
        Part(String text, boolean math, boolean code) { this.text=text; this.math=math; this.code=code; }
    }
    // Return the closing delimiter position, accepting only balanced exact code/math delimiters.
    static int close(String source, int i) {
        char c=source.charAt(i);
        if(c=='`') {
            int n=1; while(i+n<source.length() && source.charAt(i+n)=='`') n++;
            for(int j=i+n;j<source.length();) {
                if(source.charAt(j)=='`') {
                    int run=1; while(j+run<source.length() && source.charAt(j+run)=='`') run++;
                    if(run==n) return j; j+=run;
                } else j++;
            }
            return -1;
        }
        boolean slash=source.startsWith("\\(",i);
        boolean dollar=c=='$' && i+1<source.length() && !Character.isWhitespace(source.charAt(i+1)) && source.charAt(i+1)!='$';
        if(!slash && !dollar) return -1;
        int n=slash?2:1;
        for(int j=i+n;j<source.length() && source.charAt(j)!='\n';) {
            boolean closing=slash?source.startsWith("\\)",j):source.charAt(j)=='$';
            if(closing) return j>i+n && !Character.isWhitespace(source.charAt(j-1)) && (slash || j+1==source.length() || !Character.isDigit(source.charAt(j+1)))?j:-1;
            j+=source.charAt(j)=='\\' && j+1<source.length()?2:1;
        }
        return -1;
    }
    static int delimiterLength(String source,int i) {
        if(source.charAt(i)=='`') { int n=1; while(i+n<source.length() && source.charAt(i+n)=='`') n++; return n; }
        return source.charAt(i)=='\\'?2:1;
    }
    static List<Part> parts(String source) {
        List<Part> parts=new ArrayList<>(); StringBuilder plain=new StringBuilder();
        for(int i=0;i<source.length();) {
            char c=source.charAt(i); int end=close(source,i);
            if(end>=0) {
                int n=delimiterLength(source,i); flush(parts,plain);
                parts.add(new Part(source.substring(i+n,end),c!='`',c=='`')); i=end+n; continue;
            }
            if(c=='\\' && i+1<source.length()) {
                if(source.charAt(i+1)=='(' || source.charAt(i+1)=='[') { flush(parts,plain); parts.add(new Part(source.substring(i),false,true)); break; }
                plain.append(c).append(source.charAt(i+1)); i+=2;
            } else { plain.append(c); i++; }
        }
        flush(parts,plain); return parts;
    }
    private static void flush(List<Part> parts,StringBuilder plain) { if(plain.length()>0) { parts.add(new Part(plain.toString(),false,false)); plain.setLength(0); } }
    private static Drawable drawable(Context context,String latex,float size,int color) {
        if(latex.length()>6000) throw new IllegalArgumentException("formula too large");
        JLatexMathAndroid.init(context.getApplicationContext());
        Drawable d=JLatexMathDrawable.builder(latex).textSize(size).color(color).padding(2).build();
        if(d.getIntrinsicWidth()>24000 || d.getIntrinsicHeight()>8000) throw new IllegalArgumentException("formula too large");
        d.setBounds(0,0,d.getIntrinsicWidth(),d.getIntrinsicHeight()); return d;
    }
    static View block(Context context,String latex,int color) {
        try {
            float size=19*context.getResources().getDisplayMetrics().scaledDensity;
            Drawable d=drawable(context,latex,size,color); ImageView image=new ImageView(context);
            image.setImageDrawable(d); image.setContentDescription("公式："+latex); image.setAdjustViewBounds(false);
            image.setMinimumWidth(d.getIntrinsicWidth()); image.setMinimumHeight(d.getIntrinsicHeight());
            image.setOnLongClickListener(v -> { ((android.content.ClipboardManager) context.getSystemService(Context.CLIPBOARD_SERVICE)).setPrimaryClip(android.content.ClipData.newPlainText("LaTeX",latex)); return true; });
            return image;
        } catch(RuntimeException error) { android.widget.TextView fallback=new android.widget.TextView(context); fallback.setText(latex); fallback.setTextIsSelectable(true); fallback.setTextColor(color); return fallback; }
    }
    static SpannableStringBuilder inline(Context context,String source,int color,java.util.function.Consumer<String> citation) {
        SpannableStringBuilder out=new SpannableStringBuilder();
        for(Part part:parts(source)) {
            if(part.math) {
                int start=out.length(); out.append(part.text);
                try { Drawable d=drawable(context,part.text,15*context.getResources().getDisplayMetrics().scaledDensity,color); out.setSpan(new FormulaSpan(d),start,out.length(),Spanned.SPAN_EXCLUSIVE_EXCLUSIVE); }
                catch(RuntimeException ignored) { /* Unsupported syntax stays readable as source. */ }
            } else if(part.code) {
                int start=out.length(); out.append(part.text); out.setSpan(new android.text.style.TypefaceSpan("monospace"),start,out.length(),Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
            } else out.append(MarkdownView.inline(part.text,citation));
        }
        return out;
    }
    private static final class FormulaSpan extends ReplacementSpan {
        final Drawable drawable;
        FormulaSpan(Drawable drawable) { this.drawable=drawable; }
        public int getSize(Paint paint,CharSequence text,int start,int end,Paint.FontMetricsInt fm) {
            int height=drawable.getIntrinsicHeight(); Paint.FontMetricsInt original=paint.getFontMetricsInt();
            int middle=(original.ascent+original.descent)/2;
            if(fm!=null) { fm.ascent=Math.min(original.ascent,middle-height/2); fm.descent=Math.max(original.descent,middle+height-height/2); fm.top=fm.ascent; fm.bottom=fm.descent; }
            return drawable.getIntrinsicWidth();
        }
        public void draw(Canvas canvas,CharSequence text,int start,int end,float x,int top,int y,int bottom,Paint paint) {
            Paint.FontMetricsInt fm=paint.getFontMetricsInt(); float dy=y+(fm.ascent+fm.descent-drawable.getIntrinsicHeight())/2f;
            canvas.save(); canvas.translate(x,dy); drawable.draw(canvas); canvas.restore();
        }
    }
}
