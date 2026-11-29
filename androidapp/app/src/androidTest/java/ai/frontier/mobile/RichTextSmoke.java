package ai.frontier.mobile;
import android.app.*;
import android.content.*;
import android.graphics.Bitmap;
import android.os.Bundle;
import android.view.View;
import android.view.ViewGroup;
import android.widget.*;
import java.io.*;

/** Isolated rendering fixture: no model calls and no settings mutation. */
public final class RichTextSmoke extends Instrumentation {
    private int checks;
    private void check(boolean ok,String message) { if(!ok) throw new AssertionError(message); checks++; }
    @Override public void onCreate(Bundle args) { super.onCreate(args); start(); }
    @Override public void onStart() {
        Bundle result=new Bundle();
        try {
            Activity activity=startActivitySync(new Intent(getTargetContext(),MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
            runOnMainSync(() -> {
                for(String source:new String[]{"表示**“需要”**时","表示**\"需要\"**时","**“需要”**"}) {
                    android.text.SpannableStringBuilder styled=MarkdownView.inline(source);
                    check(!styled.toString().contains("**"),"quoted strong markers hidden");
                    check(java.util.Arrays.stream(styled.getSpans(0,styled.length(),android.text.style.StyleSpan.class)).anyMatch(s->s.getStyle()==android.graphics.Typeface.BOLD),"quoted strong has bold style");
                }
                check(MarkdownView.cells("| A\\|B | `x|y` | $|x|$ |").length==3,"protected pipes");
                check(MathText.parts("$20 and $30").stream().noneMatch(p->p.math),"currency");
                check(MathText.parts("$x^2$ and \\(\\alpha\\) and `$code$`").stream().filter(p->p.math).count()==2,"inline formulas");
                check(MarkdownView.cells("| Price | $20 | $30 |").length==3,"currency must not merge columns");
                check(MarkdownView.cells("| `unclosed | $unfinished | end |").length==3,"unclosed spans must not merge columns");
                check(MathText.parts("$2$").get(0).math,"numeric math");
                check(MathText.parts("$20-$30").stream().noneMatch(p->p.math),"currency range");
                check(MathText.parts("\\(\\frac{a}").get(0).text.equals("\\(\\frac{a}"),"partial math keeps backslashes");
                check(MathText.parts("``x`y``").get(0).text.equals("x`y"),"exact inline code delimiter");
                View formula=MathText.block(activity,"\\frac{1}{2}",0xFF202020); check(formula instanceof ImageView,"native fraction drawable");
                check(((ImageView)formula).getDrawable().getIntrinsicHeight()>20,"fraction has nonzero height");
                String sample="# 数学与表格 · 显示检查\n\n行内 $E=mc^2$ 与 \\(\\alpha+\\beta\\) 应连续显示。\n\n$$\nx = \\frac{-b \\pm \\sqrt{b^2-4ac}}{2a}\n$$\n\n| 项目 | 数值 | 说明 |\n| :--- | ---: | :---: |\n| 分式 | $\\frac{1}{2}$ | 同列对齐 |\n| `x|y` | 12.5 | 转义 A\\|B |\n| 缺列 |\n\n```python\nvalue = '$literal$'\nprint(value)\n```\n\n- **加粗** 与 [来源](https://example.com)\n\\[\\sum_{i=1}^{n}i=\\frac{n(n+1)}{2}\\]";
                for(int width:new int[]{360,720}) {
                    LinearLayout root=new LinearLayout(activity);root.setOrientation(LinearLayout.VERTICAL);root.setPadding(20,20,20,20);root.setBackgroundColor(0xFFFFFFFF);
                    root.addView(MarkdownView.render(activity,sample,0xFF202020,0xFFAC4C2B));
                    int pixels=Math.round(width*activity.getResources().getDisplayMetrics().density);
                    root.measure(View.MeasureSpec.makeMeasureSpec(pixels,View.MeasureSpec.EXACTLY),View.MeasureSpec.makeMeasureSpec(0,View.MeasureSpec.UNSPECIFIED));
                    root.layout(0,0,pixels,root.getMeasuredHeight()); check(root.getHeight()>200,"content measured");
                    verify(root);
                    Bitmap bitmap=Bitmap.createBitmap(pixels,root.getHeight(),Bitmap.Config.ARGB_8888);root.draw(new android.graphics.Canvas(bitmap));
                    File file=new File(activity.getFilesDir(),"rich-text-"+width+".png");
                    try(FileOutputStream out=new FileOutputStream(file)){bitmap.compress(Bitmap.CompressFormat.PNG,100,out);}catch(IOException e){throw new RuntimeException(e);}bitmap.recycle();
                }
            });
            result.putString("stream","PASS: "+checks+" native rich text checks; 360/720dp snapshots\n"); finish(0,result);
        } catch(Throwable e) { result.putString("stream","FAIL: "+e+"\n"); finish(1,result); }
    }
    private void verify(View view) {
        if(view instanceof ImageView) check(view.getWidth()>0 && view.getHeight()>0,"visible formula");
        if(view instanceof ViewGroup group) for(int i=0;i<group.getChildCount();i++) verify(group.getChildAt(i));
    }
}
