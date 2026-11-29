package ai.frontier.mobile;

import android.app.*;
import android.content.Intent;
import android.graphics.Rect;
import android.os.*;
import android.view.*;
import android.widget.*;
import java.util.concurrent.atomic.AtomicReference;

/** Offline navigation check; run only on the dedicated emulator. */
public final class NavigationSmoke extends Instrumentation {
    private MainActivity activity;
    private AgentApp app;
    private int checks;
    @Override public void onCreate(Bundle args){super.onCreate(args);start();}
    @Override public void onStart(){
        Bundle result=new Bundle();
        try{
            activity=(MainActivity)startActivitySync(new Intent(getTargetContext(),MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
            app=(AgentApp)activity.getApplication();
            ui(()->{app.newSession();app.setMode(0);});settle(400);
            ScrollView welcome=(ScrollView)find("chat-scroll");
            check(welcome.getScrollY()==0,"welcome starts at top");
            check(!find("jump-to-latest").isShown(),"welcome has no conversation return button");
            ui(()->find("research-example-fed").performClick());settle(200);
            check(((EditText)find("composer-input")).getText().toString().contains("本次研究基准日："),"example fills dated editable draft");
            check(app.mode()==0&&app.snapshot().getJSONArray("messages").length()==0,"example preserves mode and does not send");
            ui(()->find("more-research-examples").performClick());settle(150);
            check(find("research-example-glp1").isShown()&&find("research-example-combination").isShown(),"medical examples expand");
            ui(()->find("research-example-combination").performClick());settle(150);
            check(((EditText)find("composer-input")).getText().toString().contains("单药结果"),"medical example fills evidence requirements");
            ui(()->{
                app.newSession();app.setMode(0);
                for(int i=1;i<=12;i++){
                    app.message("user","第 "+i+" 个问题：如何核对研究结论？");
                    app.message("assistant","这里的**“需要”**表示要回到原文。\n\n"+"每一项结论都需要核对来源、证据和局限。\n\n".repeat(8));
                }
            });settle(500);
            ScrollView scroll=(ScrollView)find("chat-scroll");View rail=find("message-index"),bottom=find("jump-to-latest");
            check(!bottom.isShown(),"initial latest position");check(!rail.isShown(),"index hidden when idle");
            int[] position=new int[2];ui(()->scroll.getLocationOnScreen(position));
            float x=position[0]+scroll.getWidth()/2f,y=position[1]+scroll.getHeight()*0.2f,end=position[1]+scroll.getHeight()*0.8f;
            long start=SystemClock.uptimeMillis();
            sendPointerSync(MotionEvent.obtain(start,start,MotionEvent.ACTION_DOWN,x,y,0));
            for(int step=1;step<=16;step++){Thread.sleep(18);sendPointerSync(MotionEvent.obtain(start,SystemClock.uptimeMillis(),MotionEvent.ACTION_MOVE,x,y+(end-y)*step/16,0));}
            sendPointerSync(MotionEvent.obtain(start,SystemClock.uptimeMillis(),MotionEvent.ACTION_UP,x,end,0));settle(150);
            check(rail.isShown(),"index appears during scroll");check(bottom.isShown(),"return button appears away from latest");
            View anchor=find("message-anchor-11");check(anchor.getGlobalVisibleRect(new Rect()),"message target has visible tap area");
            ui(anchor::performClick);settle(500);
            check(anchor.isSelected(),"jump selects corresponding blue mark");
            View previous=find("message-anchor-10");
            ui(()->scroll.scrollBy(0,-scroll.getHeight()/2));settle(150);
            check(previous.isSelected()&&!anchor.isSelected(),"scrolling backward changes blue mark");
            ui(anchor::performClick);settle(500);
            check(anchor.isSelected()&&!previous.isSelected(),"jumping forward updates blue mark");
            int offset=scroll.getScrollY();check(offset>0,"tap jumps into history");
            ui(()->app.message("assistant","阅读历史时到来的新回复"));settle(400);
            check(Math.abs(scroll.getScrollY()-offset)<8,"new reply preserves reading position");
            check(find("message-anchor-11").isSelected(),"new reply preserves selected round");
            settle(3200);check(!rail.isShown(),"index hides after idle");check(bottom.isShown(),"return button remains available");
            ui(bottom::performClick);settle(500);check(!bottom.isShown(),"return button reaches latest and hides");
            check(find("message-anchor-12").isSelected(),"return to latest selects last blue mark");
            ui(()->app.message("assistant","恢复跟随后的新回复\n\n"+"新增正文。\n\n".repeat(20)));settle(500);
            check(!bottom.isShown(),"latest resumes following replies");
            ui(()->app.newSession());settle(300);check(!rail.isShown()&&!bottom.isShown(),"new empty session clears navigation");
            result.putString("stream","PASS: "+checks+" conversation navigation checks\n");finish(Activity.RESULT_OK,result);
        }catch(Throwable e){result.putString("stream","FAIL: "+e+"\n");finish(Activity.RESULT_CANCELED,result);}
    }
    private View find(String tag){return activity.getWindow().getDecorView().findViewWithTag(tag);}
    private void check(boolean ok,String message){if(!ok)throw new AssertionError(message);checks++;}
    private void settle(long ms)throws Exception{waitForIdleSync();Thread.sleep(ms);}
    private interface Work{void run()throws Exception;}
    private void ui(Work work)throws Exception{AtomicReference<Throwable> failure=new AtomicReference<>();runOnMainSync(()->{try{work.run();}catch(Throwable e){failure.set(e);}});if(failure.get()!=null)throw new AssertionError(failure.get());}
}
