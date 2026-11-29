package ai.frontier.mobile;
import org.json.*;

/** Backward-compatible persisted retry state, independent of the UI lifecycle. */
final class SessionRecovery {
    static String request(JSONObject session) {
        if(session.opt("pending_request") instanceof String&&!session.optString("pending_request").isEmpty())return session.optString("pending_request");
        JSONArray messages=session.optJSONArray("messages");if(messages==null||messages.length()==0)return "";
        if(!"notice".equals(messages.optJSONObject(messages.length()-1).optString("role")))return "";
        for(int i=messages.length()-1;i>=0;i--){JSONObject m=messages.optJSONObject(i);if(m!=null&&"user".equals(m.optString("role")))return m.optString("content");}return "";
    }
    static boolean hasLastUser(JSONArray history,String prompt) {
        for(int i=history.length()-1;i>=0;i--){JSONObject m=history.optJSONObject(i);if(m!=null&&"user".equals(m.optString("role")))return prompt.equals(m.optString("content"));}return false;
    }
    static JSONArray portable(JSONArray previous) throws Exception {
        JSONArray result=new JSONArray(previous.toString());
        for(int i=0;i<result.length();i++){JSONObject m=result.getJSONObject(i);for(String key:new String[]{"reasoning","reasoning_content","reasoning_details","_response_items"})m.remove(key);}return result;
    }
}
