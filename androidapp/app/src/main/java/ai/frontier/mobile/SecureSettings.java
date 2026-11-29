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

/** Provider secrets never enter APK assets or conversation files. */
public final class SecureSettings {
    private final SharedPreferences prefs;
    private static final String ALIAS = "frontier-agent-provider-key-v1";

    public SecureSettings(Context context) { prefs = context.getSharedPreferences("connection", Context.MODE_PRIVATE); }
    public String endpoint() { return prefs.getString("endpoint", "https://openrouter.ai/api/v1"); }
    public String model() { return prefs.getString("model", "apodex/apodex-1.1-mini:free"); }
    public boolean configured() { return prefs.contains("encrypted_key"); }
    public boolean useCodex() { return prefs.getBoolean("use_codex", false); }
    public String effort() { return prefs.getString("reasoning_effort", ""); }

    private SecretKey encryptionKey() throws Exception {
        KeyStore store = KeyStore.getInstance("AndroidKeyStore");
        store.load(null);
        if (!store.containsAlias(ALIAS)) {
            KeyGenerator generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore");
            generator.init(new KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT | KeyProperties.PURPOSE_DECRYPT)
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build());
            generator.generateKey();
        }
        return ((KeyStore.SecretKeyEntry) store.getEntry(ALIAS, null)).getSecretKey();
    }

    public String key() throws Exception {
        if (!configured()) return "";
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(Cipher.DECRYPT_MODE, encryptionKey(), new GCMParameterSpec(128,
                Base64.decode(prefs.getString("iv", ""), Base64.NO_WRAP)));
        return new String(cipher.doFinal(Base64.decode(prefs.getString("encrypted_key", ""), Base64.NO_WRAP)), java.nio.charset.StandardCharsets.UTF_8);
    }

    public void save(String endpoint, String model, String apiKey) throws Exception {
        save(endpoint, model, apiKey, false, "");
    }

    public void save(String endpoint, String model, String apiKey, boolean useCodex, String effort) throws Exception {
        Endpoint.completions(endpoint);
        if (!java.util.Arrays.asList("", "low", "medium", "high", "xhigh").contains(effort)) throw new IllegalArgumentException("推理强度无效");
        if (model.trim().isEmpty() || apiKey.trim().isEmpty()) throw new IllegalArgumentException("请填写模型名称和 API Key");
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(Cipher.ENCRYPT_MODE, encryptionKey());
        String encrypted = Base64.encodeToString(cipher.doFinal(apiKey.trim().getBytes(java.nio.charset.StandardCharsets.UTF_8)), Base64.NO_WRAP);
        if (!prefs.edit().putString("endpoint", endpoint.trim()).putString("model", model.trim())
                .putBoolean("use_codex", useCodex).putString("reasoning_effort", effort)
                .putString("encrypted_key", encrypted).putString("iv", Base64.encodeToString(cipher.getIV(), Base64.NO_WRAP)).commit()) {
            throw new java.io.IOException("无法保存连接设置");
        }
    }

    public void clear() { prefs.edit().clear().apply(); }
}
