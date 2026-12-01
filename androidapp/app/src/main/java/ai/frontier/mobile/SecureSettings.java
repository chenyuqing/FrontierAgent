package ai.frontier.mobile;

import android.content.Context;
import android.content.SharedPreferences;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import android.util.Base64;
import java.security.KeyStore;
import javax.crypto.Cipher;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;
import javax.crypto.spec.GCMParameterSpec;
import org.json.JSONArray;
import org.json.JSONObject;
import java.util.ArrayList;
import java.util.List;

/** Group credentials never enter APK assets or conversation files. */
public final class SecureSettings {
    private final SharedPreferences prefs;
    private static final String ALIAS = "frontier-agent-provider-key-v1";
    public SecureSettings(Context context) {
        prefs = context.getSharedPreferences("connection", Context.MODE_PRIVATE);
        if (!prefs.contains("groups") && prefs.contains("encrypted_key")) {
            try {
                ModelGroup g = new ModelGroup(); g.name = "默认对话"; g.endpoint = prefs.getString("endpoint", "");
                g.model = prefs.getString("model", ""); g.transport = prefs.getBoolean("use_codex", false) ? "codex" : "chat";
                g.effort = prefs.getString("reasoning_effort", "");
                if (!prefs.edit().putString("groups", new JSONArray().put(g.json()).toString()).putString("chat_id", g.id)
                        .putString("key_" + g.id, prefs.getString("encrypted_key", "")).putString("iv_" + g.id, prefs.getString("iv", ""))
                        .remove("encrypted_key").remove("iv").remove("endpoint").remove("model").remove("use_codex").remove("reasoning_effort").commit())
                    throw new java.io.IOException("无法迁移模型配置");
            } catch (Exception e) { throw new IllegalStateException("模型配置迁移失败，原记录已保留", e); }
        }
    }
    public synchronized List<ModelGroup> groups(String kind) {
        List<ModelGroup> result = new ArrayList<>();
        try {
            JSONArray all = new JSONArray(prefs.getString("groups", "[]"));
            for (int i=0;i<all.length();i++) { ModelGroup g = new ModelGroup(all.getJSONObject(i)); if (kind == null || kind.equals(g.kind)) result.add(g); }
        } catch (Exception e) { throw new IllegalStateException("模型配置无法读取，原记录已保留", e); }
        return result;
    }
    public synchronized ModelGroup selected(String kind) {
        String id = prefs.getString(kind + "_id", "");
        for (ModelGroup g : groups(kind)) if (g.id.equals(id)) return g;
        return null;
    }
    public String endpoint() { ModelGroup g=selected("chat"); return g==null ? "https://api.example.com/v1" : g.endpoint; }
    public String model() { ModelGroup g=selected("chat"); return g==null ? "" : g.model; }
    public boolean configured() { ModelGroup g=selected("chat"); return g!=null && g.enabled && hasKey(g.id) && !g.model.isEmpty(); }
    public boolean useCodex() { ModelGroup g=selected("chat"); return g!=null && g.transport.equals("codex"); }
    public String effort() { ModelGroup g=selected("chat"); return g==null ? "" : g.effort; }
    public boolean hasKey(String id) { return prefs.contains("key_"+id); }
    public String searchEndpoint() { return prefs.getString("fathom_endpoint", "https://fathomsearch.xyz"); }
    public String searchEngine() { return prefs.getString("fathom_engine", "automatic"); }
    public boolean searchEnabled() { return prefs.getBoolean("fathom_enabled", false); }
    public boolean searchBrowserFallback() { return prefs.getBoolean("fathom_browser_fallback", true); }
    public boolean searchExtractFallback() { return prefs.getBoolean("fathom_extract_fallback", true); }
    public String searchKey() throws Exception { return prefs.contains("fathom_key") ? decrypt(prefs.getString("fathom_key", ""), prefs.getString("fathom_iv", "")) : ""; }
    public synchronized void saveSearch(String endpoint, String engine, String apiKey, boolean enabled, boolean browserFallback, boolean extractFallback) throws Exception {
        String base = FathomSearch.base(endpoint);
        if (!java.util.Arrays.asList("automatic", "google", "bing", "combined").contains(engine)) throw new IllegalArgumentException("搜索引擎无效");
        String clean = apiKey.trim(); if (enabled && clean.isEmpty() && !prefs.contains("fathom_key")) throw new IllegalArgumentException("启用 Fathom 搜索时请填写 API Key");
        if (!clean.isEmpty() && (clean.length() > 2048 || clean.chars().anyMatch(Character::isISOControl))) throw new IllegalArgumentException("Fathom API Key 格式无效");
        SharedPreferences.Editor edit = prefs.edit().putString("fathom_endpoint", base).putString("fathom_engine", engine).putBoolean("fathom_enabled", enabled)
                .putBoolean("fathom_browser_fallback", browserFallback).putBoolean("fathom_extract_fallback", extractFallback);
        if (!clean.isEmpty()) {
            Cipher cipher=Cipher.getInstance("AES/GCM/NoPadding"); cipher.init(Cipher.ENCRYPT_MODE,encryptionKey());
            edit.putString("fathom_key",Base64.encodeToString(cipher.doFinal(clean.getBytes(java.nio.charset.StandardCharsets.UTF_8)),Base64.NO_WRAP));
            edit.putString("fathom_iv",Base64.encodeToString(cipher.getIV(),Base64.NO_WRAP));
        }
        if (!edit.commit()) throw new java.io.IOException("无法保存搜索设置");
    }
    private String decrypt(String encrypted, String iv) throws Exception {
        Cipher cipher=Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(Cipher.DECRYPT_MODE,encryptionKey(),new GCMParameterSpec(128,Base64.decode(iv,Base64.NO_WRAP)));
        return new String(cipher.doFinal(Base64.decode(encrypted,Base64.NO_WRAP)),java.nio.charset.StandardCharsets.UTF_8);
    }
    public FathomSearch fathom() throws Exception { return new FathomSearch(searchEndpoint(), searchKey(), searchEngine()); }
    private SecretKey encryptionKey() throws Exception {
        KeyStore store=KeyStore.getInstance("AndroidKeyStore"); store.load(null);
        if (!store.containsAlias(ALIAS)) {
            KeyGenerator gen=KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES,"AndroidKeyStore");
            gen.init(new KeyGenParameterSpec.Builder(ALIAS,KeyProperties.PURPOSE_ENCRYPT|KeyProperties.PURPOSE_DECRYPT)
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build()); gen.generateKey();
        }
        return ((KeyStore.SecretKeyEntry)store.getEntry(ALIAS,null)).getSecretKey();
    }
    public String key() throws Exception { ModelGroup g=selected("chat"); return g==null ? "" : key(g.id); }
    public String key(String id) throws Exception {
        if (!hasKey(id)) return "";
        Cipher cipher=Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(Cipher.DECRYPT_MODE,encryptionKey(),new GCMParameterSpec(128,Base64.decode(prefs.getString("iv_"+id,""),Base64.NO_WRAP)));
        return new String(cipher.doFinal(Base64.decode(prefs.getString("key_"+id,""),Base64.NO_WRAP)),java.nio.charset.StandardCharsets.UTF_8);
    }
    public synchronized void select(ModelGroup g) throws Exception {
        if (groups(g.kind).stream().noneMatch(x->x.id.equals(g.id))) throw new IllegalArgumentException("模型组不存在");
        if (!prefs.edit().putString(g.kind+"_id",g.id).commit()) throw new java.io.IOException("无法保存选择");
    }
    public synchronized void saveGroup(ModelGroup group,String apiKey,boolean activate) throws Exception {
        group.validate(); List<ModelGroup> all=groups(null); int index=-1;
        for(int i=0;i<all.size();i++)if(all.get(i).id.equals(group.id))index=i;
        if(apiKey.trim().isEmpty() && !hasKey(group.id))throw new IllegalArgumentException("请填写 API Key");
        if(index<0)all.add(group);else all.set(index,group);
        JSONArray array=new JSONArray();for(ModelGroup g:all)array.put(g.json());
        SharedPreferences.Editor edit=prefs.edit().putString("groups",array.toString());
        if(!apiKey.trim().isEmpty()) {
            Cipher cipher=Cipher.getInstance("AES/GCM/NoPadding");cipher.init(Cipher.ENCRYPT_MODE,encryptionKey());
            edit.putString("key_"+group.id,Base64.encodeToString(cipher.doFinal(apiKey.trim().getBytes(java.nio.charset.StandardCharsets.UTF_8)),Base64.NO_WRAP));
            edit.putString("iv_"+group.id,Base64.encodeToString(cipher.getIV(),Base64.NO_WRAP));
        }
        if(activate || selected(group.kind)==null)edit.putString(group.kind+"_id",group.id);
        if(!edit.commit())throw new java.io.IOException("无法保存模型组");
    }
    public synchronized void delete(ModelGroup group) throws Exception {
        List<ModelGroup> all=groups(null);all.removeIf(g->g.id.equals(group.id));JSONArray array=new JSONArray();for(ModelGroup g:all)array.put(g.json());
        SharedPreferences.Editor edit=prefs.edit().putString("groups",array.toString()).remove("key_"+group.id).remove("iv_"+group.id);
        if(group.id.equals(prefs.getString(group.kind+"_id","")))edit.putString(group.kind+"_id",all.stream().filter(g->g.kind.equals(group.kind)).map(g->g.id).findFirst().orElse(""));
        if(!edit.commit())throw new java.io.IOException("无法删除模型组");
    }
    public void save(String endpoint,String model,String apiKey) throws Exception {save(endpoint,model,apiKey,false,"");}
    public void save(String endpoint,String model,String apiKey,boolean codex,String effort) throws Exception {
        ModelGroup g=selected("chat");if(g==null){g=new ModelGroup();g.name="默认对话";}
        g.endpoint=endpoint.trim();g.model=model.trim();g.transport=codex?"codex":"chat";g.effort=effort;saveGroup(g,apiKey,true);
    }
    public String imageAvailability() {
        ModelGroup g=selected("image");
        if(g==null || g.model.isEmpty())return "你没有设置生图模型。请在“模型与设置”中添加并启用生图模型组。";
        if(!g.enabled)return "生图模型组未启用，请在设置中开启。";
        if(!hasKey(g.id))return "生图模型缺少 API Key，请在设置中填写。";
        return "可用："+g.model;
    }
    public void clear(){prefs.edit().clear().commit();}
}
