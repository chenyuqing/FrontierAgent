package ai.frontier.mobile;

import org.json.JSONArray;
import org.json.JSONObject;
import java.io.File;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.StandardCopyOption;

/** A mobile task's files. Inputs are read-only to the model. */
public final class Workspace {
    public static final int MAX_FILE_BYTES = 1_048_576;
    static final int PAGE_CHARS = 16_000;
    private final File root;

    public Workspace(File root) throws IOException {
        this.root = root.getCanonicalFile();
        Files.createDirectories(new File(root, "inputs").toPath());
        Files.createDirectories(new File(root, "outputs").toPath());
    }

    public File resolve(String relative, boolean write) throws IOException {
        if (relative == null || relative.trim().isEmpty() || new File(relative).isAbsolute()
                || relative.indexOf('\0') >= 0 || relative.contains("\\")) {
            throw new IOException("请使用工作区内的相对路径");
        }
        File file = new File(root, relative).getCanonicalFile();
        File permitted = new File(root, write ? "outputs" : relative.startsWith("inputs/") ? "inputs" : "outputs").getCanonicalFile();
        if (!file.toPath().startsWith(permitted.toPath()) || file.equals(permitted)) {
            throw new IOException(write ? "只能写入 outputs/ 目录" : "只能读取 inputs/ 和 outputs/ 中的文件");
        }
        return file;
    }

    public String read(String path) throws IOException {
        String text = readAll(path);
        return text.length() > 24_000 ? text.substring(0, 24_000) + "\n[内容截取至 24,000 字符]" : text;
    }

    public JSONObject readPage(String path, int offset) throws Exception {
        String text = readAll(path);
        if (offset < 0 || offset > text.length()) throw new IOException("读取位置超出文件范围，请使用返回的 next_offset");
        if (offset > 0 && offset < text.length() && Character.isLowSurrogate(text.charAt(offset))
                && Character.isHighSurrogate(text.charAt(offset - 1))) offset--;
        int end = Math.min(text.length(), offset + PAGE_CHARS);
        if (end < text.length() && Character.isHighSurrogate(text.charAt(end - 1))) end--;
        JSONObject page;
        do {
            page = new JSONObject().put("path", path).put("title", path).put("url", path)
                    .put("text", text.substring(offset, end)).put("text_start", offset).put("total_chars", text.length())
                    .put("next_offset", end < text.length() ? end : JSONObject.NULL);
            if (page.toString().length() <= 22_000 || end <= offset + 1) return page;
            end = offset + (end - offset) * 3 / 4;
            if (end > offset && Character.isHighSurrogate(text.charAt(end - 1))) end--;
        } while (true);
    }

    /** Literal, case-insensitive search; snippets locate passages but are not evidence. */
    public JSONObject search(String query, String path, int offset) throws Exception {
        query = query.trim();
        if (query.isEmpty() || query.length() > 200) throw new IOException("检索词需为 1–200 个字符");
        if (offset < 0 || offset > MAX_FILE_BYTES) throw new IOException("检索位置无效");
        JSONArray candidates = new JSONArray(), matches = new JSONArray(), errors = new JSONArray();
        if (path != null && !path.isEmpty()) candidates.put(new JSONObject().put("path", path));
        else {
            JSONArray all = list();
            for (int i = 0; i < all.length(); i++) if (all.getJSONObject(i).getString("path").startsWith("inputs/")) candidates.put(all.get(i));
        }
        java.util.regex.Pattern literal = java.util.regex.Pattern.compile(java.util.regex.Pattern.quote(query),
                java.util.regex.Pattern.CASE_INSENSITIVE | java.util.regex.Pattern.UNICODE_CASE);
        int count = 0; boolean more = false;
        outer: for (int i = 0; i < candidates.length(); i++) {
            String name = candidates.getJSONObject(i).getString("path"), value;
            try { value = readAll(name); } catch (IOException error) {
                if (path != null && !path.isEmpty()) throw error;
                errors.put(new JSONObject().put("path", name).put("error", AgentEngine.safeError(error))); continue;
            }
            java.util.regex.Matcher matcher = literal.matcher(value);
            while (matcher.find()) {
                if (count++ < offset) continue;
                if (matches.length() == 8) { more = true; break outer; }
                int start = Math.max(0, matcher.start() - 100), end = Math.min(value.length(), matcher.end() + 180);
                matches.put(new JSONObject().put("path", name).put("match_offset", matcher.start()).put("read_offset", start)
                        .put("snippet", value.substring(start, end)));
            }
        }
        return new JSONObject().put("query", query).put("matches", matches).put("errors", errors)
                .put("next_offset", more ? offset + matches.length() : JSONObject.NULL)
                .put("hint", "片段仅用于定位；用 read_file(path, offset=read_offset) 阅读正文后记录证据。next_offset 用于继续本次检索。");
    }

    public String readAll(String path) throws IOException {
        File file = resolve(path, false);
        if (file.length() > MAX_FILE_BYTES) throw new IOException("文件超过 1 MB，请拆分后导入");
        String text = new String(Files.readAllBytes(file.toPath()), StandardCharsets.UTF_8);
        if (text.indexOf('\0') >= 0) throw new IOException("当前版本读取文本文件；请先把 PDF / Office 转为文本");
        return text;
    }

    JSONObject writeIntent(String name, JSONObject args, ResearchState notebook) throws Exception {
        JSONObject fresh = new JSONObject();
        if (name.equals("write_file")) {
            String path = args.optString("path");
            try { fresh.put(path, !resolve(path, true).exists()); } catch (IOException invalid) { /* execute reports the invalid path */ }
        } else if (name.equals("finalize_answer") && notebook != null) {
            JSONObject state = notebook.snapshot();
            for (int revision = state.optInt("export_revision"); revision <= state.optInt("export_revision") + 1; revision++) {
                String stem = "outputs/research-" + state.getString("id").substring(0, 8) + (revision == 0 ? "" : "-r" + (revision + 1));
                for (String suffix : new String[]{".md", "-sources.json"}) fresh.put(stem + suffix, !resolve(stem + suffix, true).exists());
            }
        }
        return fresh;
    }
    String recoverWrite(String path, String content, JSONObject intent) throws IOException {
        File target = resolve(path, true);
        if (target.isFile() && intent.optBoolean(path) && target.length() <= MAX_FILE_BYTES &&
                java.util.Arrays.equals(Files.readAllBytes(target.toPath()), content.getBytes(StandardCharsets.UTF_8))) return "已核对并恢复 " + path;
        return write(path, content);
    }

    public String write(String path, String content) throws IOException {
        byte[] bytes = content.getBytes(StandardCharsets.UTF_8);
        if (bytes.length > MAX_FILE_BYTES) throw new IOException("单个文件最多 1 MB");
        File target = resolve(path, true);
        if (target.exists()) throw new IOException("同名文件已存在，请选择新文件名");
        Files.createDirectories(target.getParentFile().toPath());
        Files.write(target.toPath(), bytes, java.nio.file.StandardOpenOption.CREATE_NEW);
        return "已保存 " + path + "（" + bytes.length + " 字节），用户可在文件页导出。";
    }

    public String importText(String filename, byte[] bytes) throws IOException {
        if (bytes.length > MAX_FILE_BYTES) throw new IOException("导入文件最多 1 MB");
        String name = filename.replaceAll("[^\\p{L}\\p{N}._-]", "_");
        if (name.trim().isEmpty() || name.equals(".") || name.equals("..")) name = "input.txt";
        if (name.length() > 100) name = name.substring(name.length() - 100);
        File target = resolve("inputs/" + name, false);
        if (target.exists()) name = System.currentTimeMillis() + "-" + name;
        target = resolve("inputs/" + name, false);
        Files.write(target.toPath(), bytes, java.nio.file.StandardOpenOption.CREATE_NEW);
        return "inputs/" + name;
    }

    public JSONArray list() throws Exception {
        JSONArray files = new JSONArray();
        for (String dir : new String[]{"inputs", "outputs"}) {
            try (var paths = Files.walk(new File(root, dir).toPath(), 8)) {
                paths.filter(Files::isRegularFile).sorted().limit(100).forEach(p -> {
                    try {
                        files.put(new JSONObject().put("path", root.toPath().relativize(p).toString())
                                .put("bytes", Files.size(p)));
                    } catch (Exception ignored) { /* A removed file is omitted. */ }
                });
            }
        }
        return files;
    }

    static void atomicWrite(File target, String text) throws IOException {
        Files.createDirectories(target.getParentFile().toPath());
        File temporary = new File(target.getPath() + ".tmp");
        Files.write(temporary.toPath(), text.getBytes(StandardCharsets.UTF_8));
        Files.move(temporary.toPath(), target.toPath(), StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING);
    }
}
