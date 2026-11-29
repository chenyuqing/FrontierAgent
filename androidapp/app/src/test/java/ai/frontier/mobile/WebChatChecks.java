package ai.frontier.mobile;

import org.json.*;
import java.util.*;
import java.util.concurrent.atomic.AtomicInteger;

final class WebChatChecks {
    static int run() throws Exception {
        int checks=0;
        check(AgentEngine.webEnabled(0,"documents"),"ordinary chat enables web regardless of saved research scope");checks++;
        check(AgentEngine.webEnabled(1,"web")&&AgentEngine.webEnabled(2,"web")&&!AgentEngine.webEnabled(2,"documents"),"web QA/research enabled, document research remains offline");checks++;
        CoreSmoke.Observer observer=new CoreSmoke.Observer(); AtomicInteger turns=new AtomicInteger(); List<String> executed=new ArrayList<>();
        new AgentEngine().run((messages,tools)->{
            check(tools.toString().contains("web_search")&&tools.toString().contains("web_open"),"ordinary chat exposes search and read");
            check(!tools.toString().contains("research_plan"),"ordinary chat has no research workflow");
            check(messages.getJSONObject(0).getString("content").contains("普通对话按需联网"),"ordinary chat searches only when needed");
            return switch(turns.getAndIncrement()) {
                case 0 -> new JSONObject().put("content","没有可用的联网检索工具");
                case 1 -> CoreSmoke.toolReply("search","web_search",new JSONObject().put("query","核实最新信息"));
                case 2 -> CoreSmoke.toolReply("open","web_open",new JSONObject().put("url","https://example.org/article"));
                default -> new JSONObject().put("content","核对结果：https://example.org/article");
            };
        },(name,args)->{executed.add(name);return "网页资料正文";},observer,new JSONArray(),"查一下最新信息",AgentEngine.webEnabled(0,"web"),null,false,false);
        check(executed.equals(Arrays.asList("web_search","web_open")),"ordinary chat really executes both web tools");checks++;
        check(observer.messages.stream().noneMatch(x->x.contains("没有可用的联网"))&&turns.get()==4,"stale denial corrected once");checks++;
        new AgentEngine().run((messages,tools)->new JSONObject().put("content","你好"),(name,args)->{throw new AssertionError("greeting unnecessarily searched");},new CoreSmoke.Observer(),new JSONArray(),"你好",true,null,false,false);checks++;
        AtomicInteger refusals=new AtomicInteger();
        try { new AgentEngine().run((m,t)->{refusals.incrementAndGet();return new JSONObject().put("content","我无法联网");},(n,a)->"",new CoreSmoke.Observer(),new JSONArray(),"搜索资料",true,null,false,false);throw new AssertionError("repeated refusal silently completed"); }
        catch(java.io.IOException e){check(refusals.get()==2&&e.getMessage().contains("未调用"),"bounded correction and useful retry error");checks++;}
        check(!AgentEngine.deniesWebTools("“我无法联网”是一句能力说明。"),"quoted text does not trigger correction");checks++;
        new AgentEngine().run((messages,tools)->{check(messages.getJSONObject(0).getString("content").contains("联网问答/研究优先"),"web QA prioritizes sources");return new JSONObject().put("content","你好");},(n,a)->"",new CoreSmoke.Observer(),new JSONArray(),"你好",true,null,false,true);checks++;
        JSONObject cli=CodexReply.parse("{\"content\":\"\",\"tool_calls\":[{\"name\":\"web_search\",\"arguments_json\":\"{\\\"query\\\":\\\"test\\\"}\"}]}",AgentEngine.schemas(AgentEngine.webEnabled(0,"web")));
        check(cli.getJSONArray("tool_calls").length()==1,"CLI accepts ordinary chat search tool");checks++;
        return checks;
    }
    private static void check(boolean value,String label){if(!value)throw new AssertionError(label);}
}
