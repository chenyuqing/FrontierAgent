package ai.frontier.mobile;

import java.io.*;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.ArrayList;
import java.util.concurrent.atomic.AtomicInteger;
import org.json.*;

/** Kill the first loop after a real side effect, then recover with a fresh loop from disk. */
final class InterruptionChecks {
    private static final class Crash extends Error {}
    private static final class Journal implements AgentEngine.Observer {
        final File state;
        JSONObject disk;
        Journal(File path) throws Exception {
            state = path;
            disk = path.exists() ? new JSONObject(Files.readString(path.toPath())) : new JSONObject();
        }
        void save() throws Exception { Workspace.atomicWrite(state, disk.toString()); }
        public void status(String s) {}
        public void message(String role, String s) {}
        public boolean cancelled() { return false; }
        public JSONObject pending() { return disk.optJSONObject("group"); }
        public void journal(JSONObject group) throws Exception { disk.put("group", group); save(); }
        public void checkpoint(JSONArray history) throws Exception { disk.put("history", history); save(); }
        public void commitGroup(JSONArray history) throws Exception { disk.remove("group"); checkpoint(history); }
    }

    static void run() throws Exception {
        for (boolean image : new boolean[]{false, true}) {
            File root = Files.createTempDirectory("fa-interrupt").toFile();
            Workspace workspace = new Workspace(root);
            Journal first = new Journal(new File(root, "state.json"));
            JSONObject args = image ? new JSONObject().put("prompt", "fixture") :
                    new JSONObject().put("path", "outputs/report.md").put("content", "核对文件");
            String effect = image ? "generate_image" : "write_file";
            JSONObject batch = CoreSmoke.toolReply("first", "list_files", new JSONObject());
            batch.getJSONArray("tool_calls").put(CoreSmoke.toolReply("second", effect, args).getJSONArray("tool_calls").get(0));
            AtomicInteger executed = new AtomicInteger();
            AgentEngine.Tools tools = new AgentEngine.Tools() {
                public String imageAvailability() { return "可用"; }
                public JSONObject prepare(String name, JSONObject a, ResearchState s) throws Exception { return workspace.writeIntent(name, a, s); }
                public String execute(String name, JSONObject a) throws Exception {
                    executed.incrementAndGet();
                    if (name.equals("list_files")) return "[]";
                    if (name.equals("write_file")) workspace.write(a.getString("path"), a.getString("content"));
                    throw new Crash();
                }
                public AgentEngine.Tools recovering(JSONObject intent) {
                    return (name, a) -> workspace.recoverWrite(a.getString("path"), a.getString("content"), intent);
                }
            };
            try {
                new AgentEngine().run((m,t) -> batch, tools, first, new JSONArray(), "resume", false);
                throw new AssertionError("crash point missed");
            } catch (Crash expected) {}
            Journal next = new Journal(first.state);
            AtomicInteger turns = new AtomicInteger();
            new AgentEngine().run((m,t) -> {
                if (turns.getAndIncrement() == 0) {
                    int n = m.length();
                    CoreSmoke.require(m.getJSONObject(n-2).getString("tool_call_id").equals("first") &&
                            m.getJSONObject(n-1).getString("tool_call_id").equals("second"), "recovered tool group is balanced");
                    CoreSmoke.require(m.getJSONObject(n-1).getString("content").contains(image ? "结果未知" : "已核对"), "uncertain image or verified file reported");
                    if (image) return CoreSmoke.toolReply("third", effect, new JSONObject().put("prompt", "different prompt"));
                }
                return new JSONObject().put("content", "done");
            }, tools, next, next.disk.getJSONArray("history"), "resume", false, null, true);
            CoreSmoke.require(executed.get() == 2 && !next.disk.has("group"), "no repeat of completed or uncertain side effects");
            if (!image) CoreSmoke.rejects(() -> workspace.recoverWrite("outputs/report.md", "核对文件", new JSONObject()));
        }
        streams();
    }
    private static String event(JSONObject frame) { return "data: " + frame + "\r\n\r\n"; }
    private static String chunk(JSONObject delta, String finish) throws Exception {
        return event(new JSONObject().put("choices", new JSONArray().put(new JSONObject().put("delta", delta).put("finish_reason", finish))));
    }
    private static JSONObject read(String s, boolean responses, ArrayList<String> preview) throws Exception {
        byte[] bytes = s.getBytes(StandardCharsets.UTF_8);
        return StreamReply.read(new ByteArrayInputStream(bytes) {
            @Override public int read(byte[] b, int off, int len) { return super.read(b, off, Math.min(len, 2)); }
        }, responses, preview::add);
    }
    private static void streams() throws Exception {
        var visible = new ArrayList<String>();
        JSONObject function = new JSONObject().put("index", 0).put("id", "call").put("function", new JSONObject().put("name","list_files").put("arguments","{"));
        String chat = chunk(new JSONObject().put("reasoning_content", "secret").put("content", "你好😀"), null) +
                chunk(new JSONObject().put("tool_calls", new JSONArray().put(function)), null);
        CoreSmoke.rejects(() -> read(chat + "data: [DONE]\n\n", false, visible));
        function = new JSONObject().put("index",0).put("function", new JSONObject().put("arguments","}"));
        JSONObject message = read(chat + chunk(new JSONObject().put("tool_calls", new JSONArray().put(function)), "tool_calls") + "data: [DONE]\n\n", false, visible);
        CoreSmoke.require(message.getJSONArray("tool_calls").getJSONObject(0).getJSONObject("function").getString("arguments").equals("{}")
                && message.getString("content").equals("你好😀") && visible.stream().allMatch("你好😀"::equals), "fragmented UTF-8, private reasoning and calls");
        String partial = event(new JSONObject().put("type","response.output_text.delta").put("delta","你好"));
        CoreSmoke.rejects(() -> read(partial, true, visible));
        JSONObject item = new JSONObject().put("type","function_call").put("call_id","abc").put("name","list_files").put("arguments","{}");
        String finish = event(new JSONObject().put("type","response.completed").put("response",new JSONObject().put("status","completed").put("output",new JSONArray().put(item))));
        message = read(partial + finish, true, visible);
        CoreSmoke.require(message.getJSONArray("_response_items").length()==1 && message.getJSONArray("tool_calls").length()==1,"completed Responses output is authoritative");
    }
}
