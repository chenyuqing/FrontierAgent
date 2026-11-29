package ai.frontier.mobile;

import android.content.Context;
import android.graphics.Color;
import android.graphics.Typeface;
import android.view.Gravity;
import android.view.MotionEvent;
import android.view.View;
import android.view.ViewConfiguration;
import android.widget.*;
import java.util.ArrayList;
import java.util.List;

/** Native, temporary message index. All targets retain a 48dp touch area. */
final class ConversationNavigation extends FrameLayout {
    private final ScrollView transcriptScroll, railScroll;
    private final LinearLayout transcript, rail;
    private final TextView latest, preview;
    private final List<View> targets = new ArrayList<>(), marks = new ArrayList<>();
    private final List<String> summaries = new ArrayList<>();
    private boolean touching, userScrolling, following = true, restoring;
    private float touchX, touchY;
    private int selected = -1;
    private final Runnable hideRail = this::hideWhenIdle;

    ConversationNavigation(Context context, ScrollView scroll, LinearLayout body) {
        super(context); transcriptScroll = scroll; transcript = body;
        addView(scroll, new LayoutParams(-1, -1));
        rail = new LinearLayout(context); rail.setOrientation(LinearLayout.VERTICAL);
        railScroll = new ScrollView(context); railScroll.setVerticalScrollBarEnabled(false); railScroll.addView(rail); railScroll.setVisibility(INVISIBLE);
        railScroll.setTag("message-index");
        addView(railScroll, new LayoutParams(dp(48), -2, Gravity.RIGHT | Gravity.CENTER_VERTICAL));
        preview = new TextView(context); preview.setTextColor(MobileUi.INK); preview.setTextSize(12); preview.setMaxLines(3); preview.setPadding(dp(12),dp(10),dp(12),dp(10));
        preview.setBackground(MobileUi.shape(context,Color.WHITE,12,MobileUi.LINE)); preview.setElevation(dp(3)); preview.setVisibility(GONE);
        LayoutParams summary = new LayoutParams(dp(220),-2,Gravity.RIGHT|Gravity.CENTER_VERTICAL);summary.rightMargin=dp(48);addView(preview,summary);
        latest = new TextView(context); latest.setText("↓"); latest.setTextSize(23); latest.setTypeface(Typeface.DEFAULT,Typeface.BOLD);latest.setTextColor(MobileUi.INK);latest.setGravity(Gravity.CENTER);
        latest.setBackground(MobileUi.touch(context,Color.WHITE,24,MobileUi.LINE));latest.setElevation(dp(3)); latest.setContentDescription("回到底部"); latest.setTag("jump-to-latest"); latest.setVisibility(GONE);
        LayoutParams bottom=new LayoutParams(dp(48),dp(48),Gravity.BOTTOM|Gravity.RIGHT);bottom.setMargins(dp(8),dp(8),dp(8),dp(8));addView(latest,bottom);
        latest.setOnClickListener(v -> toLatest());
        scroll.setOnTouchListener((v,event) -> {
            switch(event.getActionMasked()) {
                case MotionEvent.ACTION_DOWN -> { touching=true; touchX=event.getX();touchY=event.getY(); }
                case MotionEvent.ACTION_MOVE -> {
                    float dy=event.getY()-touchY, dx=event.getX()-touchX;
                    if(Math.abs(dy)>ViewConfiguration.get(context).getScaledTouchSlop() && Math.abs(dy)>Math.abs(dx)) { userScrolling=true;showRail(); }
                }
                case MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> { touching=false;scheduleHide(); }
            }
            return false;
        });
        scroll.setOnScrollChangeListener((v,x,y,oldX,oldY) -> {
            if(!restoring && userScrolling) { following=atBottom();showRail(); }
            update();
        });
        railScroll.setOnTouchListener((v,event) -> { showRail();return false; });
        scroll.addOnLayoutChangeListener((v,l,t,r,b,ol,ot,or,ob)->update());
        body.addOnLayoutChangeListener((v,l,t,r,b,ol,ot,or,ob)->{
            if(following && !touching && !restoring) scroll.post(() -> { if(following) scroll.scrollTo(0,body.getHeight());update(); });
            else update();
        });
    }
    boolean followsLatest() { return following; }
    void beginUpdate(boolean newSession) {
        if(newSession) {following=true; hide();}
        restoring=true;targets.clear();summaries.clear();marks.clear();rail.removeAllViews();selected=-1;
    }
    void addMessage(View target,String text) {
        int index=targets.size();targets.add(target);summaries.add(text.replaceAll("\\s+"," ").trim());
        FrameLayout button=new FrameLayout(getContext());button.setTag("message-anchor-"+(index+1));button.setContentDescription("第 "+(index+1)+" 条消息："+summary(index));button.setFocusable(true);
        View mark=new View(getContext());mark.setBackground(MobileUi.shape(getContext(),0xFFBBBBBF,2,0));
        button.addView(mark,new LayoutParams(dp(14),dp(3),Gravity.CENTER));marks.add(mark);
        rail.addView(button,new LinearLayout.LayoutParams(dp(48),dp(48)));
        button.setOnClickListener(v->{following=false;userScrolling=true;showRail();preview.setText(summary(index));preview.setVisibility(VISIBLE);transcriptScroll.smoothScrollTo(0,Math.max(0,target.getTop()-dp(8)));});
        button.setOnLongClickListener(v->{preview.setText(summary(index));preview.setVisibility(VISIBLE);showRail();return true;});
    }
    void endUpdate(boolean follow,int position) {
        following=follow && !targets.isEmpty();
        post(()->{transcriptScroll.scrollTo(0,following?transcript.getHeight():Math.max(0,position));restoring=false;update();});
    }
    private boolean atBottom(){return transcriptScroll.getScrollY()+transcriptScroll.getHeight()>=transcript.getHeight()-dp(64);}
    private void toLatest(){following=true;userScrolling=false;hide();transcriptScroll.smoothScrollTo(0,transcript.getHeight());}
    private void showRail(){if(!targets.isEmpty())railScroll.setVisibility(VISIBLE);scheduleHide();}
    private void scheduleHide(){removeCallbacks(hideRail);postDelayed(hideRail,3000);}
    private void hideWhenIdle(){if(!touching)hide();}
    private void hide(){removeCallbacks(hideRail);railScroll.setVisibility(INVISIBLE);preview.setVisibility(GONE);userScrolling=false;}
    private String summary(int index){String s=summaries.get(index);return s.length()>80?s.substring(0,80)+"…":s;}
    private int dp(int n){return Math.round(n*getResources().getDisplayMetrics().density);}
    private void update(){
        latest.setVisibility(targets.isEmpty()||atBottom()?GONE:VISIBLE);
        int available=Math.max(dp(48),getHeight()-dp(112));
        LayoutParams layout=(LayoutParams)railScroll.getLayoutParams();int height=Math.min(available,targets.size()*dp(48));
        if(layout.height!=height){layout.height=height;railScroll.setLayoutParams(layout);}
        LayoutParams label=(LayoutParams)preview.getLayoutParams();int width=Math.min(dp(220),Math.max(dp(80),getWidth()-dp(64)));
        if(label.width!=width){label.width=width;preview.setLayoutParams(label);}
        int current=0;
        for(int i=0;i<targets.size();i++)if(targets.get(i).getTop()<=transcriptScroll.getScrollY()+dp(40))current=i;
        if(atBottom())current=targets.size()-1;
        if(current==selected)return;selected=current;
        for(int i=0;i<marks.size();i++){
            View mark=marks.get(i);boolean active=i==selected;mark.setBackground(MobileUi.shape(getContext(),active?0xFF4761FF:0xFFBBBBBF,2,0));
            LayoutParams p=(LayoutParams)mark.getLayoutParams();p.width=dp(active?22:14);p.height=dp(active?4:3);mark.setLayoutParams(p);
            rail.getChildAt(i).setSelected(active);
        }
        if(selected>=0)railScroll.smoothScrollTo(0,Math.max(0,selected*dp(48)-height/2+dp(24)));
    }
    @Override protected void onDetachedFromWindow(){hide();super.onDetachedFromWindow();}
}
