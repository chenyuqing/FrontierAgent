package ai.frontier.mobile;

import android.app.*;
import android.content.*;
import android.graphics.Bitmap;
import android.net.Uri;
import android.os.Bundle;
import android.view.*;
import android.widget.*;
import org.json.*;
import java.io.*;
import java.nio.file.Files;
import java.util.*;
import java.util.concurrent.atomic.AtomicReference;

/** Offline fixtures exercise real Keystore, Application, clipboard, files and foreground service. */
public final class ParitySmoke extends Instrumentation {
    private MainActivity activity; private AgentApp app; private int checks;
    @Override public void onCreate(Bundle args) { super.onCreate(args); start(); }
    @Override public void onStart() {
        Bundle result = new Bundle();
        try {
            activity = (MainActivity)startActivitySync(new Intent(getTargetContext(), MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
            app = (AgentApp)activity.getApplication();
            ui(() -> { app.settings.clear(); app.newSession(); app.setMode(0); });
            require(app.settings.model().isEmpty(), "no default model");
            File original = new File(app.getFilesDir(), "sessions/" + app.snapshot().getString("id") + ".json");
            ui(() -> { app.setDraft("草稿 😀"); app.newSession(); });
            require(app.draft.isEmpty(), "new session does not inherit draft");
            ui(() -> app.load(original));
            require(app.draft.equals("草稿 😀"), "session switch flushes and restores exact draft");
            ModelGroup first = group("模型 A", "fixture-a"), second = group("模型 B", "fixture-b");
            first.models.put("hidden-catalog-model");
            app.settings.saveGroup(first, "fixture-key-a", true); app.settings.saveGroup(second, "fixture-key-b", false);
            require(app.settings.key(first.id).equals("fixture-key-a") && app.settings.key(second.id).equals("fixture-key-b"), "independent encrypted keys");
            require(app.settings.model().equals("fixture-a"), "save without selecting preserves selection");
            require(!app.getSharedPreferences("connection", 0).getAll().toString().contains("fixture-key-"), "no plaintext keys");
            first.name="重命名 A"; app.settings.saveGroup(first, "", false);
            require(app.settings.key(first.id).equals("fixture-key-a"), "blank key preserves existing key");
            app.settings.select(second);
            require(new SecureSettings(app).model().equals("fixture-b"), "selection persists across settings reload");
            ModelGroup image=group("生图", "fixture-image"); image.kind="image"; app.settings.saveGroup(image,"fixture-image-key",true);
            require(app.settings.model().equals("fixture-b") && app.settings.imageAvailability().startsWith("可用"), "chat and image selections independent");
            image.enabled=false; app.settings.saveGroup(image,"",false);
            require(app.settings.imageAvailability().contains("未启用"), "disabled image config reported");
            app.settings.delete(image); require(!app.settings.hasKey(image.id) && app.settings.imageAvailability().contains("没有设置"), "delete image key and availability");

            String sent="请复制全部内容\n第二行 🐶", reply="## 完整回复\n\n**保留 Markdown**\n```java\nint n = 2;\n```\n"+"长文本原样保留。".repeat(1600);
            ui(() -> { app.message("user",sent); app.message("assistant",reply); }); settle();
            ui(() -> {
                java.util.List<Button> copies=new ArrayList<>(); collect(activity.getWindow().getDecorView(),copies);
                require(copies.size()==2,"one copy action for each sent/reply message");
                ClipboardManager clipboard=(ClipboardManager)activity.getSystemService(Context.CLIPBOARD_SERVICE);
                copies.get(0).performClick(); require(clipboard.getPrimaryClip().getItemAt(0).getText().toString().equals(sent),"copy user full text and emoji");
                require(copies.get(0).getText().equals("已复制"),"copy feedback");
                copies.get(1).performClick(); require(clipboard.getPrimaryClip().getItemAt(0).getText().toString().equals(reply),"copy long reply without Markdown or newline loss");
                require(!app.draft.contains("完整回复"),"copy does not alter draft");
            });
            ui(() -> { app.newSession(); app.setMode(0); app.start("原始问题",new Fixture(true,0)); }); waitDone();
            require(app.canRetry(),"failed model creates retry");
            ui(() -> { app.draft="尚未发送的草稿"; app.settings.select(first); app.retry(new Fixture(false,0)); }); waitDone();
            JSONObject retried=app.snapshot();
            require(!app.canRetry(),"successful retry clears pending");
            require(count(retried.getJSONArray("messages"),"user")==1,"retry does not duplicate transcript user");
            require(count(retried.getJSONArray("history"),"user")==1,"retry does not duplicate history user");
            require(app.draft.equals("尚未发送的草稿"),"retry preserves unsent draft");
            require(retried.getString("model_identity").contains("fixture-a"),"retry uses selected model identity");

            // Resume the real Application from the disk boundary after write_file created its output.
            File interrupted = new File(app.getFilesDir(), "sessions/" + retried.getString("id") + ".json");
            String path = "outputs/recovered.md";
            JSONObject args = new JSONObject().put("path", path).put("content", "恢复内容");
            JSONObject call = new JSONObject().put("id", "recovery-write").put("type","function").put("function",
                    new JSONObject().put("name","write_file").put("arguments",args.toString()));
            JSONObject pending = new JSONObject().put("assistant", new JSONObject().put("role","assistant").put("tool_calls",new JSONArray().put(call)))
                    .put("results",new JSONArray()).put("started", new JSONObject().put(path,true)).put("time","2026-12-02T00:00:00Z");
            retried.put("running",true).put("pending_request","恢复文件").put("pending_started",true).put("pending_group",pending)
                    .put("history", new JSONArray().put(new JSONObject().put("role","user").put("content","恢复文件")));
            ui(() -> {
                app.workspace().write(path, "恢复内容"); app.newSession();
                Workspace.atomicWrite(interrupted, retried.toString()); app.load(interrupted);
                app.retry(new CancellableModel() {
                    public void cancel() {}
                    public JSONObject chat(JSONArray messages, JSONArray tools) throws Exception {
                        JSONObject result = messages.getJSONObject(messages.length()-1);
                        if (!result.optString("tool_call_id").equals("recovery-write") || !result.getString("content").contains("已核对"))
                            throw new IOException("missing verified write in recovered model round");
                        return new JSONObject().put("content","文件恢复验收通过");
                    }
                });
            }); waitDone();
            require(!app.canRetry() && app.snapshot().getJSONArray("messages").toString().contains("文件恢复验收通过")
                    && !app.snapshot().has("pending_group"), "Application recovers disk journal and commits only once");

            ui(() -> { app.newSession(); app.setMode(2); app.setResearchScope("documents"); app.start("离线研究",new Fixture(true,0)); }); waitDone();
            JSONObject before=app.snapshot().getJSONObject("research_state");
            ui(() -> app.retry(new Fixture(true,0))); waitDone();
            JSONObject after=app.snapshot().getJSONObject("research_state");
            require(before.getString("id").equals(after.getString("id")) && before.getInt("version")==after.getInt("version"),"research retry preserves notebook identity and version");
            require(count(app.snapshot().getJSONArray("messages"),"user")==1,"research retry preserves original request");

            Bitmap bitmap=Bitmap.createBitmap(2,2,Bitmap.Config.ARGB_8888); ByteArrayOutputStream bytes=new ByteArrayOutputStream(); bitmap.compress(Bitmap.CompressFormat.PNG,100,bytes); bitmap.recycle();
            JSONObject saved=ImageClient.save(bytes.toByteArray(),app.workspace(),"fixture image");
            require(app.workspace().resolve(saved.getString("path"),false).isFile(),"generated image saved");
            boolean invalid=false;try { ImageClient.save("not an image".getBytes(),app.workspace(),"bad"); } catch(IOException expected) { invalid=true; }
            require(invalid,"invalid image rejected");
            String exportID=UUID.randomUUID().toString(); File export=new File(app.getCacheDir(),"shared/"+exportID+"/image.png");export.getParentFile().mkdirs();Files.write(export.toPath(),bytes.toByteArray());
            Uri uri=new Uri.Builder().scheme("content").authority("ai.frontier.mobile.share").appendPath(exportID).appendPath("image.png").build();
            try(InputStream in=app.getContentResolver().openInputStream(uri)){require(Arrays.equals(in.readAllBytes(),bytes.toByteArray()),"share provider preserves image bytes");}
            boolean readOnly=false;try { app.getContentResolver().openFileDescriptor(uri,"w"); }catch(FileNotFoundException expected){readOnly=true;}
            require(readOnly,"share provider rejects write");

            ui(() -> { app.newSession(); app.setMode(0); app.start("退到桌面仍完成",new Fixture(false,6000)); });
            Thread.sleep(700); getUiAutomation().performGlobalAction(android.accessibilityservice.AccessibilityService.GLOBAL_ACTION_HOME);
            waitDone(); require(!app.canRetry() && app.snapshot().getJSONArray("messages").toString().contains("离线任务完成"),"foreground service completes while Home is visible");
            require(!activity.hasWindowFocus(),"task completed before returning to app");
            ui(() -> activity.startActivity(new Intent(activity,MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))); settle();

            // Recreate a legacy encrypted record without ever storing its plaintext key.
            SharedPreferences prefs=app.getSharedPreferences("connection",0);
            String encrypted=prefs.getString("key_"+first.id,""),iv=prefs.getString("iv_"+first.id,"");
            prefs.edit().clear().putString("endpoint",first.endpoint).putString("model",first.model).putString("encrypted_key",encrypted).putString("iv",iv).putBoolean("use_codex",true).putString("reasoning_effort","xhigh").commit();
            SecureSettings migrated=new SecureSettings(app);
            require(migrated.model().equals(first.model)&&migrated.key().equals("fixture-key-a")&&migrated.useCodex()&&migrated.effort().equals("xhigh"),"legacy encrypted settings migrate intact");
            require(new SecureSettings(app).groups("chat").size()==1,"migration idempotent");
            migrated.clear();
            result.putString("stream","PASS: Android parity, copy and background ("+checks+" checks, offline fixtures)\n");finish(Activity.RESULT_OK,result);
        } catch(Throwable error) {
            if(app!=null&&app.busy())app.cancel();
            result.putString("stream","FAIL: "+error.getClass().getSimpleName()+": "+error.getMessage()+"\n");finish(Activity.RESULT_CANCELED,result);
        }
    }
    private ModelGroup group(String name,String model){ModelGroup g=new ModelGroup();g.name=name;g.model=model;return g;}
    private int count(JSONArray list,String role)throws Exception{int n=0;for(int i=0;i<list.length();i++)if(list.getJSONObject(i).optString("role").equals(role))n++;return n;}
    private void collect(View v,java.util.List<Button> buttons){if(v instanceof Button b&&"copy-message".equals(v.getTag()))buttons.add(b);if(v instanceof ViewGroup g)for(int i=0;i<g.getChildCount();i++)collect(g.getChildAt(i),buttons);}
    private void require(boolean value,String message){checks++;if(!value)throw new AssertionError(message);}
    private void waitDone()throws Exception{long end=System.currentTimeMillis()+15000;while(app.busy()&&System.currentTimeMillis()<end)Thread.sleep(100);require(!app.busy(),"fixture finishes within deadline");settle();}
    private void settle()throws Exception{waitForIdleSync();Thread.sleep(250);}
    private interface Work{void run()throws Exception;}
    private void ui(Work work)throws Exception{AtomicReference<Throwable> error=new AtomicReference<>();runOnMainSync(()->{try{work.run();}catch(Throwable e){error.set(e);}});if(error.get()!=null)throw new AssertionError(error.get());}
    private static final class Fixture implements CancellableModel {
        final boolean fail;final long delay;volatile boolean cancelled;
        Fixture(boolean fail,long delay){this.fail=fail;this.delay=delay;}
        public JSONObject chat(JSONArray history,JSONArray tools)throws Exception{if(delay>0)Thread.sleep(delay);if(cancelled)throw new InterruptedException();if(fail)throw new IOException("离线测试模型不可用");return new JSONObject().put("role","assistant").put("content","离线任务完成");}
        public void cancel(){cancelled=true;}
    }
}
