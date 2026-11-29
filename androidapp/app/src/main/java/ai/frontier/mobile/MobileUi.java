package ai.frontier.mobile;

import android.content.Context;
import android.content.res.ColorStateList;
import android.graphics.*;
import android.graphics.drawable.*;
import android.widget.ImageButton;
import android.view.View;

/** Shared visual tokens and small vector icons, rendered crisply at every density. */
final class MobileUi {
    static final int BG = Color.rgb(248, 247, 244), SURFACE = Color.WHITE;
    static final int INK = Color.rgb(35, 39, 44), MUTED = Color.rgb(112, 116, 122);
    static final int LINE = Color.rgb(229, 229, 224), SOFT = Color.rgb(240, 240, 236);
    static final int ACCENT = Color.rgb(187, 78, 43), TINT = Color.rgb(250, 237, 229);
    static int dp(Context c, int value) { return Math.round(value * c.getResources().getDisplayMetrics().density); }
    static GradientDrawable shape(Context c, int color, int radius, int border) {
        GradientDrawable d = new GradientDrawable(); d.setColor(color); d.setCornerRadius(dp(c, radius));
        if (border != 0) d.setStroke(dp(c, 1), border); return d;
    }
    static Drawable touch(Context c, int color, int radius, int border) {
        return new RippleDrawable(ColorStateList.valueOf(0x1623272c), shape(c, color, radius, border), shape(c, Color.WHITE, radius, 0));
    }
    static ImageButton iconButton(Context c, String icon, String label, int color, View.OnClickListener click) {
        ImageButton b = new ImageButton(c); b.setImageDrawable(new Icon(c, icon, color));
        b.setBackground(touch(c, Color.TRANSPARENT, 14, 0)); b.setPadding(dp(c, 12), dp(c, 12), dp(c, 12), dp(c, 12));
        b.setContentDescription(label); b.setTooltipText(label); b.setOnClickListener(click);
        b.setMinimumWidth(dp(c, 48)); b.setMinimumHeight(dp(c, 48)); return b;
    }
    static final class Icon extends Drawable {
        private final Paint p = new Paint(3); private final String name; private final int size;
        Icon(Context c, String name, int color) { this.name = name; size = dp(c, 24); p.setColor(color); p.setStrokeWidth(1.65f); p.setStyle(Paint.Style.STROKE); p.setStrokeCap(Paint.Cap.ROUND); p.setStrokeJoin(Paint.Join.ROUND); }
        private void line(Canvas c, float... xy) { Path path = new Path(); path.moveTo(xy[0], xy[1]); for (int i=2;i<xy.length;i+=2) path.lineTo(xy[i],xy[i+1]); c.drawPath(path,p); }
        @Override public void draw(Canvas c) {
            c.save(); Rect b=getBounds(); c.translate(b.left,b.top); c.scale(b.width()/24f,b.height()/24f);
            switch (name) {
                case "plus" -> { line(c,12,5,12,19); line(c,5,12,19,12); }
                case "send" -> { line(c,12,19,12,5); line(c,6,11,12,5,18,11); }
                case "stop" -> c.drawRoundRect(6,6,18,18,2,2,p);
                case "history" -> { c.drawArc(4,4,20,20,-90,290,false,p); line(c,3,5,3,10,8,10); line(c,12,7,12,12,15,14); }
                case "settings" -> { line(c,5,4,5,20); line(c,12,4,12,20); line(c,19,4,19,20); p.setStyle(Paint.Style.FILL); c.drawRoundRect(2,7,8,11,2,2,p); c.drawRoundRect(9,13,15,17,2,2,p); c.drawRoundRect(16,6,22,10,2,2,p); p.setStyle(Paint.Style.STROKE); }
                case "chat" -> { line(c,5,4,19,4,21,6,21,15,19,17,10,17,5,21,5,17,3,15,3,6,5,4); line(c,8,9,16,9); line(c,8,13,13,13); }
                case "globe" -> { c.drawCircle(12,12,9,p); c.drawOval(8,3,16,21,p); line(c,3,12,21,12); }
                case "folder" -> { line(c,3,8,3,5,9,5,12,8,21,8,21,19,3,19,3,8); }
                case "file" -> { line(c,6,3,14,3,19,8,19,21,5,21,5,3,6,3); line(c,14,3,14,8,19,8); line(c,9,12,15,12); line(c,9,16,15,16); }
                case "attach" -> { c.drawArc(7,4,17,16,180,180,false,p); line(c,17,10,17,16); c.drawArc(3,9,17,23,0,180,false,p); line(c,3,16,3,8); }
                case "arrow" -> { line(c,5,12,19,12); line(c,13,6,19,12,13,18); }
                case "chevron" -> line(c,9,6,15,12,9,18);
                case "down" -> line(c,6,9,12,15,18,9);
                case "back" -> { line(c,19,12,5,12); line(c,11,6,5,12,11,18); }
                case "search" -> { c.drawCircle(10,10,6.5f,p); line(c,15,15,21,21); }
                case "check" -> line(c,5,12,10,17,19,7);
                case "copy" -> { c.drawRoundRect(8,7,20,21,2,2,p); line(c,15,3,4,3,4,16); }
                case "spark" -> { line(c,12,2,14.5f,9.5f,22,12,14.5f,14.5f,12,22,9.5f,14.5f,2,12,9.5f,9.5f,12,2); }
                default -> { c.drawCircle(12,12,8,p); line(c,12,7,12,13); c.drawPoint(12,17,p); }
            }
            c.restore();
        }
        @Override public int getIntrinsicWidth() { return size; }
        @Override public int getIntrinsicHeight() { return size; }
        @Override public void setAlpha(int alpha) { p.setAlpha(alpha); }
        @Override public void setColorFilter(ColorFilter filter) { p.setColorFilter(filter); }
        @Override public int getOpacity() { return PixelFormat.TRANSLUCENT; }
    }
}
