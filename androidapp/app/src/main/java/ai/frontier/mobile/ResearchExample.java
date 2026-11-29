package ai.frontier.mobile;

import java.time.LocalDate;
import java.time.format.DateTimeFormatter;
import java.util.List;
import java.util.Locale;
import java.util.Arrays;
import java.util.Collections;

/** Adapted from Apodex research examples; dates are resolved at selection time. */
public enum ResearchExample {
    FED("fed", "宏观经济", "未来六个月，美联储政策可能如何变化？"),
    ARCHITECTURES("architectures", "人工智能", "Transformer 与 SSM，各自在什么条件下更有优势？"),
    EU_POLICY("euPolicy", "政策追踪", "过去十二个月，欧盟 AI 责任监管发生了哪些变化？"),
    GLP1("glp1", "医学专题", "GLP-1 长期心血管效应，有哪些新证据？"),
    COMBINATION("combination", "医学专题", "SGLT2 与 GLP-1 联用，临床证据支持什么？");

    public static final List<ResearchExample> FEATURED = Collections.unmodifiableList(Arrays.asList(FED, ARCHITECTURES, EU_POLICY));
    public static final List<ResearchExample> MEDICAL = Collections.unmodifiableList(Arrays.asList(GLP1, COMBINATION));
    public final String id, category, title;
    ResearchExample(String id, String category, String title) { this.id=id; this.category=category; this.title=title; }
    public String prompt() { return prompt(LocalDate.now()); }
    public String prompt(LocalDate date) {
        DateTimeFormatter format = DateTimeFormatter.ofPattern("uuuu年M月d日", Locale.CHINA);
        String today=date.format(format), past=date.minusMonths(12).format(format), future=date.plusMonths(6).format(format);
        String question = switch(this) {
            case FED -> "请研究 " + today + " 至 " + future + " 期间美联储货币政策可能如何变化。结合通胀、就业、政策声明和市场预期，分别整理支持与反对不同情景的证据，区分已发生事实与预测，并说明不确定性。";
            case ARCHITECTURES -> "请比较截至 " + today + " Transformer 与状态空间模型（SSM）的研究证据，重点分析任务表现、长文本处理和推理成本。说明模型规模、训练数据、硬件与评测条件是否可比，区分纯架构与混合架构，指出各自优势、局限及证据缺口。";
            case EU_POLICY -> "请梳理 " + past + " 至 " + today + " 欧盟 AI 责任监管的关键变化。优先核对官方文件，区分已经生效、已通过但尚未生效、提案及撤回的事项，注明发布日期、适用日期和受影响主体，区分 AI 监管义务与民事责任规则。";
            case GLP1 -> "请综述截至 " + today + " GLP-1 受体激动剂长期心血管效应的临床证据。注明具体药物、研究人群、对照、随访时间、主要结果和证据局限，区分随机试验、观察性研究与系统综述，说明哪些结论仍不确定。";
            case COMBINATION -> "请综述截至 " + today + " SGLT2 抑制剂与 GLP-1 受体激动剂联用的临床证据。区分直接联用试验、亚组分析与观察性研究，说明研究人群、比较方案、随访时间、心血管与肾脏结局及安全性；不要把单药结果当作联用获益的直接证据。";
        };
        return "本次研究基准日：" + today + "。\n\n" + question + "\n\n请检索并阅读原始来源，注明来源与日期，整理主要结论、相互矛盾的证据和仍未解决的问题。";
    }
}
