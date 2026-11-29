import Foundation

public enum ToolCatalog {
    static func string(_ description: String) -> JSONValue { ["type": "string", "description": .string(description)] }
    static let offset: JSONValue = ["type": "integer", "minimum": 0, "description": "使用上一页返回的 next_offset，默认 0"]
    static func tool(_ name: String, _ description: String, _ properties: [String: JSONValue], _ required: [String]) -> JSONValue {
        ["type": "function", "function": ["name": .string(name), "description": .string(description), "parameters": ["type": "object", "properties": .object(properties), "required": .array(required.map(JSONValue.string)), "additionalProperties": false]]]
    }
    public static func tools(mode: WorkMode, scope: ResearchScope, images: Bool = false) -> [JSONValue] {
        var result: [JSONValue] = [
            tool("list_files", "列出当前会话的导入资料和生成文件", [:], []),
            tool("read_file", "分页读取 UTF-8 文本正文，研究模式会返回 source_id", ["path": string("inputs/ 或 outputs/ 相对路径"), "offset": offset], ["path"]),
            tool("search_files", "在导入文件中查找文字片段用于定位，片段不是证据", ["query": string("文字关键词"), "path": string("可选指定文件"), "offset": offset], ["query"]),
            tool("write_file", "保存新的文本文件，不覆盖已有文件。研究报告须通过 finalize_answer", ["path": string("outputs/ 相对文件路径"), "content": string("完整正文")], ["path", "content"]),
            tool("set_plan", "更新用户可见的当前工作计划", ["content": string("简洁计划")], ["content"])
        ]
        if mode == .web || mode == .research && scope == .web {
            result += [tool("web_search", "通过设备浏览器查找公开网页。结果片段不能作为证据", ["query": string("检索词，建议从不同角度检索")], ["query"]), tool("web_open", "实际打开 HTTPS 来源并分页读取正文，研究模式返回 source_id", ["url": string("公开 HTTPS 网页"), "offset": offset], ["url"])]
        }
        if mode == .research {
            let questions: JSONValue = ["type": "array", "items": ["type": "string"], "minItems": 1, "maxItems": 6]
            result += [
                tool("research_plan", "开始研究前先拆解成 1–6 个问题，已有证据后不能重建", ["questions": questions], ["questions"]),
                tool("extend_research", "追加研究问题，保留原编号和证据，总计最多 12 个", ["questions": questions], ["questions"]),
                tool("record_evidence", "将实际读取的连续原文摘录归入研究问题。引用是证据而不是网页搜索片段", ["question_id": string("Q 编号"), "source_id": string("S 编号"), "finding": string("由摘录支持的发现"), "quote": string("正文中的连续原文，12–1500 字符")], ["question_id", "source_id", "finding", "quote"]),
                tool("review_research", "复核覆盖范围、来源独立性、冲突、时效、事实与推断及不足。修改证据后需重做", ["status": ["type": "string", "enum": ["ready", "needs_more", "limited"]], "assessment": string("具体复核结论"), "limitations": string("资料局限，limited 时须详细说明")], ["status", "assessment", "limitations"]),
                tool("finalize_answer", "仅在复核通过后完成报告，使用 [S1] 引用。必须单独调用；自动保存报告和证据", ["content": string("完整 Markdown 报告，应覆盖全部问题并引用实际证据")], ["content"])
            ]
        }
        let imageStatus = images ? "当前已启用独立生图模型。" : "调用前由应用检查生图配置，未配置或未启用会返回具体设置提示。"
        result.append(tool("generate_image", imageStatus + "根据对话需求生成图片、设计示意或报告插图，无需用户指定工具名。每次一张新图，不支持编辑已有图片，不可用作事实证据。不能因对话模型本身只输出文字而拒绝调用", ["prompt": string("结合对话整理完整画面描述，包含主题、构图、风格及用户要求的文字；最多 8000 字符")], ["prompt"]))
        return result
    }
    public static func title(_ name: String) -> String {
        if name == "generate_image" { return "生成图片" }
        return ["list_files": "查看资料", "read_file": "阅读资料", "search_files": "检索文件", "write_file": "保存文件", "set_plan": "更新计划", "web_search": "搜索网页", "web_open": "阅读网页", "research_plan": "拆解问题", "extend_research": "补充问题", "record_evidence": "记录证据", "review_research": "复核研究", "finalize_answer": "生成报告"][name] ?? name
    }
}
