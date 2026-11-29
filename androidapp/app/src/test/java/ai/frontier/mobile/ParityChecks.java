package ai.frontier.mobile;
import org.json.*;
import java.util.concurrent.atomic.AtomicInteger;

final class ParityChecks {
    static int run() throws Exception {
        int checks=0;
        JSONArray models=ProviderHttp.decodeModels("{\"data\":[{\"id\":\"b\"},{\"id\":\"a\"},{\"id\":\"a\"},null]}");
        check(models.toString().equals("[\"a\",\"b\"]"),"catalog deduplicates without null");checks++;
        check(ProviderHttp.decodeModels("{\"models\":[\"x\",\"y\"]}").length()==2,"alternate catalog");checks++;
        check(ProviderHttp.decodeModels("{\"data\":[{\"id\":null},{\"id\":123},{\"id\":\"valid\"}]}").toString().equals("[\"valid\"]"),"catalog ignores non-string IDs");checks++;
        try { ModelClient.decodeResponses("{\"status\":\"completed\",\"output\":[{\"type\":\"message\",\"content\":[{\"type\":\"output_text\",\"text\":null}]}]}");throw new AssertionError("null Responses text rendered"); }
        catch(java.io.IOException expected) { checks++; }
        check(Endpoint.resource("https://example.org/v1/chat/completions","models").equals("https://example.org/v1/models"),"resource path from full route");checks++;
        JSONObject response=ModelClient.decodeResponses("{\"status\":\"completed\",\"output\":[{\"type\":\"function_call\",\"call_id\":\"c1\",\"name\":\"list_files\",\"arguments\":\"{}\"}]}");
        check(response.isNull("content")&&response.getJSONArray("tool_calls").length()==1,"Responses call normalized without null text");checks++;
        JSONArray h=new JSONArray().put(new JSONObject().put("role","user").put("content","原问题"))
                .put(new JSONObject().put("role","assistant").put("reasoning_content","old provider metadata").put("content",JSONObject.NULL).put("tool_calls",response.getJSONArray("tool_calls")))
                .put(new JSONObject().put("role","tool").put("tool_call_id","c1").put("content","files"));
        JSONObject payload=ModelClient.payload("model-b",h,AgentEngine.schemas(false),"xhigh",true);
        check(payload.getJSONObject("reasoning").getString("effort").equals("xhigh")&&payload.getJSONArray("input").getJSONObject(2).getString("call_id").equals("c1"),"Responses tool pair and xhigh");checks++;
        check(ModelClient.payload("m",h,new JSONArray(),"xhigh",false).getString("reasoning_effort").equals("xhigh"),"chat effort");checks++;
        check(!SessionRecovery.portable(h).toString().contains("old provider metadata")&&SessionRecovery.portable(h).toString().contains("c1"),"switch preserves tool pairs, removes opaque metadata");checks++;
        CoreSmoke.Observer observer=new CoreSmoke.Observer();
        new AgentEngine().run((request,tools)->{
            int count=0;for(int i=0;i<request.length();i++)if(request.getJSONObject(i).optString("role").equals("user"))count++;
            check(count==1,"retry sends one original user request");return new JSONObject().put("content","完成");
        },(n,a)->"",observer,h,"原问题",false,null,true);
        check(observer.saved.length()==4,"retry appends only the new answer");checks++;
        JSONObject old=new JSONObject().put("messages",new JSONArray().put(new JSONObject().put("role","user").put("content","原问题")).put(new JSONObject().put("role","notice").put("content","失败")));
        check(SessionRecovery.request(old).equals("原问题"),"legacy failed session retry");checks++;
        old.put("pending_request","新的问题");check(SessionRecovery.request(old).equals("新的问题"),"pending request takes precedence");checks++;
        AtomicInteger turns=new AtomicInteger(),imageCalls=new AtomicInteger();CoreSmoke.Observer images=new CoreSmoke.Observer();
        new AgentEngine().run((request,tools)->{
            int n=turns.getAndIncrement();if(n==0)return new JSONObject().put("content","我不能生成图片");
            if(n==1||n==2)return CoreSmoke.toolReply("image"+n,"generate_image",new JSONObject().put("prompt","一只小狗"));
            return new JSONObject().put("content","图片已保存");
        },new AgentEngine.Tools(){public String imageAvailability(){return "可用：fixture-image";}public String execute(String n,JSONObject a){imageCalls.incrementAndGet();return "{\"path\":\"outputs/images/test.png\"}";}},images,new JSONArray(),"画一只小狗",false);
        check(turns.get()==4&&imageCalls.get()==1,"false refusal corrected, duplicate image request never repeats IO");checks++;
        check(images.messages.stream().noneMatch(x->x.equals("我不能生成图片")),"capability refusal not rendered");checks++;
        try{new AgentEngine().run((r,t)->new JSONObject().put("content","我不能生成图片"),(n,a)->"",new CoreSmoke.Observer(),new JSONArray(),"画图",false);throw new AssertionError("missing configuration hidden");}
        catch(java.io.IOException e){check(e.getMessage().contains("没有设置生图模型"),"missing configuration guidance");checks++;}
        ModelGroup group=new ModelGroup();check(group.model.isEmpty(),"no default model placeholder");checks++;
        return checks;
    }
    static void check(boolean c,String message){if(!c)throw new AssertionError(message);}
}
