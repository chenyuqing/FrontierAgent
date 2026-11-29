package ai.frontier.mobile;

import android.app.*;
import android.content.Intent;
import android.os.Bundle;
import android.view.accessibility.AccessibilityNodeInfo;
import org.json.JSONObject;
import java.io.File;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.concurrent.atomic.AtomicReference;

/** Destructive checks use only synthetic sessions on the dedicated emulator. */
public final class DeletionSmoke extends Instrumentation {
    private AgentApp app;
    private int checks;
    @Override public void onCreate(Bundle args){super.onCreate(args);start();}
    @Override public void onStart(){
        Bundle result=new Bundle();
        try {
            MainActivity activity=(MainActivity)startActivitySync(new Intent(getTargetContext(),MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
            app=(AgentApp)activity.getApplication();
            String title="删除功能测试 "+System.currentTimeMillis();
            String[] ids=new String[2];
            ui(()->{
                ids[1]=fixture("保留的测试对话");app.workspace().write("outputs/keep.md","保留报告");
                ids[0]=fixture(title);app.workspace().write("outputs/delete.md","删除报告");
                app.workspace().importText("source.txt","导入资料副本".getBytes(StandardCharsets.UTF_8));
            });settle();
            ui(()->nativeFind(activity.getWindow().getDecorView(),"会话历史").performClick());settle();
            click("删除对话："+title);
            check(find("删除对话？")!=null,"deletion requires confirmation");
            click("取消");check(file(ids[0]).exists(),"cancel preserves session");
            check(new File(app.getFilesDir(),"workspaces/"+ids[0]+"/outputs/delete.md").exists(),"cancel preserves report");
            click("删除对话："+title);click("删除");
            check(!file(ids[0]).exists()&&!new File(app.getFilesDir(),"workspaces/"+ids[0]).exists(),"confirmed deletion removes session and files");
            check(find("删除对话："+title)==null,"history refreshes after deletion");
            check(!app.snapshot().getString("id").equals(ids[0])&&app.snapshot().getJSONArray("messages").length()==0,"current deletion starts empty conversation");
            check(file(ids[1]).exists()&&new File(app.getFilesDir(),"workspaces/"+ids[1]+"/outputs/keep.md").exists(),"other session and report preserved");
            String current=app.snapshot().getString("id");
            ui(()->{app.draft="保留当前草稿";app.deleteSession(file(ids[1]));});settle();
            check(app.snapshot().getString("id").equals(current)&&app.draft.equals("保留当前草稿"),"deleting other session preserves current draft");
            check(!file(ids[0]).exists()&&!file(ids[1]).exists(),"later changes do not resurrect deleted sessions");
            result.putString("stream","PASS: "+checks+" conversation deletion checks\n");finish(Activity.RESULT_OK,result);
        }catch(Throwable e){result.putString("stream","FAIL: "+e+"\n");finish(Activity.RESULT_CANCELED,result);}
    }
    private File file(String id){return new File(app.getFilesDir(),"sessions/"+id+".json");}
    private String fixture(String title)throws Exception{
        app.newSession();JSONObject state=app.snapshot();String id=state.getString("id");
        state.put("title",title);Files.write(file(id).toPath(),state.toString().getBytes(StandardCharsets.UTF_8));app.load(file(id));
        app.message("user",title);return id;
    }
    private AccessibilityNodeInfo find(String label){return find(getUiAutomation().getRootInActiveWindow(),label);}
    private AccessibilityNodeInfo find(AccessibilityNodeInfo node,String label){
        if(node==null)return null;
        if(label.contentEquals(node.getText()==null?"":node.getText())||label.contentEquals(node.getContentDescription()==null?"":node.getContentDescription()))return node;
        for(int i=0;i<node.getChildCount();i++){AccessibilityNodeInfo match=find(node.getChild(i),label);if(match!=null)return match;}return null;
    }
    private void click(String label)throws Exception{
        AccessibilityNodeInfo node=find(label);
        for(int retry=0;node==null&&retry<10;retry++){Thread.sleep(300);node=find(label);}
        if(node==null)throw new AssertionError("Missing UI: "+label);
        while(!node.isClickable()&&node.getParent()!=null)node=node.getParent();
        if(!node.performAction(AccessibilityNodeInfo.ACTION_CLICK))throw new AssertionError("Cannot click: "+label);
        settle();
    }
    private android.view.View nativeFind(android.view.View node,String label){
        if(label.contentEquals(node.getContentDescription()==null?"":node.getContentDescription()))return node;
        if(node instanceof android.view.ViewGroup group)for(int i=0;i<group.getChildCount();i++){android.view.View found=nativeFind(group.getChildAt(i),label);if(found!=null)return found;}return null;
    }
    private void settle()throws Exception{waitForIdleSync();Thread.sleep(350);}
    private void check(boolean value,String label){if(!value)throw new AssertionError(label);checks++;}
    private interface Work{void run()throws Exception;}
    private void ui(Work work)throws Exception{AtomicReference<Throwable> error=new AtomicReference<>();runOnMainSync(()->{try{work.run();}catch(Throwable e){error.set(e);}});if(error.get()!=null)throw new AssertionError(error.get());}
}
