import Foundation

/// Adapted from Apodex research examples. Resolve dates when selected, not at launch.
public enum ResearchExample: String, CaseIterable, Identifiable, Sendable {
    case fed, architectures, euPolicy, glp1, combination
    public var id: String { rawValue }
    public static let featured: [Self] = [.fed, .architectures, .euPolicy]
    public static let medical: [Self] = [.glp1, .combination]
    public var category: String {
        switch self {
        case .fed: "宏观经济"
        case .architectures: "人工智能"
        case .euPolicy: "政策追踪"
        case .glp1, .combination: "医学专题"
        }
    }
    public var title: String {
        switch self {
        case .fed: "未来六个月，美联储政策可能如何变化？"
        case .architectures: "Transformer 与 SSM，各自在什么条件下更有优势？"
        case .euPolicy: "过去十二个月，欧盟 AI 责任监管发生了哪些变化？"
        case .glp1: "GLP-1 长期心血管效应，有哪些新证据？"
        case .combination: "SGLT2 与 GLP-1 联用，临床证据支持什么？"
        }
    }
    public func prompt(asOf date: Date = Date(), timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = timeZone
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "zh_CN")
        formatter.calendar = calendar; formatter.timeZone = timeZone; formatter.dateFormat = "yyyy年M月d日"
        let today = formatter.string(from: date)
        let past = formatter.string(from: calendar.date(byAdding: .month, value: -12, to: date) ?? date)
        let future = formatter.string(from: calendar.date(byAdding: .month, value: 6, to: date) ?? date)
        let question: String
        switch self {
        case .fed:
            question = "请研究 \(today) 至 \(future) 期间美联储货币政策可能如何变化。结合通胀、就业、政策声明和市场预期，分别整理支持与反对不同情景的证据，区分已发生事实与预测，并说明不确定性。"
        case .architectures:
            question = "请比较截至 \(today) Transformer 与状态空间模型（SSM）的研究证据，重点分析任务表现、长文本处理和推理成本。说明模型规模、训练数据、硬件与评测条件是否可比，区分纯架构与混合架构，指出各自优势、局限及证据缺口。"
        case .euPolicy:
            question = "请梳理 \(past) 至 \(today) 欧盟 AI 责任监管的关键变化。优先核对官方文件，区分已经生效、已通过但尚未生效、提案及撤回的事项，注明发布日期、适用日期和受影响主体，区分 AI 监管义务与民事责任规则。"
        case .glp1:
            question = "请综述截至 \(today) GLP-1 受体激动剂长期心血管效应的临床证据。注明具体药物、研究人群、对照、随访时间、主要结果和证据局限，区分随机试验、观察性研究与系统综述，说明哪些结论仍不确定。"
        case .combination:
            question = "请综述截至 \(today) SGLT2 抑制剂与 GLP-1 受体激动剂联用的临床证据。区分直接联用试验、亚组分析与观察性研究，说明研究人群、比较方案、随访时间、心血管与肾脏结局及安全性；不要把单药结果当作联用获益的直接证据。"
        }
        return "本次研究基准日：\(today)。\n\n\(question)\n\n请检索并阅读原始来源，注明来源与日期，整理主要结论、相互矛盾的证据和仍未解决的问题。"
    }
}
