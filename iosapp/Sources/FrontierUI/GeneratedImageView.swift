import SwiftUI
import ImageIO
import FrontierCore

struct GeneratedImageView: View {
    let url: URL
    var prompt = ""
    @ViewState<CGImage?> private var bitmap = nil
    @ViewState<Bool> private var failed = false
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let bitmap {
                Image(decorative: bitmap, scale: 1).resizable().scaledToFit()
                    .frame(maxWidth: .infinity).clipShape(RoundedRectangle(cornerRadius: 16))
                    .accessibilityLabel("AI 生成图片")
            } else if failed { Label("图片无法读取，可尝试导出原文件", systemImage: "photo.badge.exclamationmark") }
            else { ProgressView("正在载入图片…").frame(maxWidth: .infinity, minHeight: 120) }
            HStack {
                Label("AI 生成", systemImage: "sparkles").font(.caption).foregroundStyle(.secondary)
                Spacer()
                ShareLink(item: url) { Label("保存或分享", systemImage: "square.and.arrow.up") }.font(.subheadline)
            }
            if !prompt.isEmpty { DisclosureGroup("画图描述") { Text(prompt).font(.callout).textSelection(.enabled) }.font(.caption).foregroundStyle(.secondary) }
        }.accessibilityIdentifier("generatedImage")
            .task(id: url) {
                bitmap = nil; failed = false
                let file = url
                let loaded = await Task.detached(priority: .userInitiated) { () -> CGImage? in
                    guard let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { return nil }
                    return CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 1600, kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
                }.value
                guard !Task.isCancelled else { return }; bitmap = loaded; failed = loaded == nil
            }
    }
}

struct ModelSwitchView: View {
    @Bindable var model: AppModel
    @ViewState<FrontierCore.ModelGroup.Kind> private var kind = .chat
    @ViewState<String> private var search = ""
    @Environment(\.dismiss) private var dismiss
    private var groups: [FrontierCore.ModelGroup] {
        (kind == .chat ? model.chatGroups : model.imageGroups).filter { !$0.connection.model.trimmed.isEmpty && !model.key(for: $0).trimmed.isEmpty }
    }
    private var matchingGroups: [FrontierCore.ModelGroup] {
        groups.filter { search.trimmed.isEmpty || $0.connection.model.localizedCaseInsensitiveContains(search.trimmed) || $0.name.localizedCaseInsensitiveContains(search.trimmed) }
    }
    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("模型用途", selection: $kind) { Text("对话模型").tag(FrontierCore.ModelGroup.Kind.chat); Text("生图模型").tag(FrontierCore.ModelGroup.Kind.image) }.pickerStyle(.segmented)
                    if kind == .image { Button("不使用生图模型") { model.selectGroup(nil, kind: .image); dismiss() } }
                } footer: { Text("这里只显示各模型组在设置中选定的模型。要更换组内模型，请前往“模型与设置”。") }
                ForEach(matchingGroups) { group in
                    Section(group.name) {
                        Button { model.selectGroup(group.id, kind: kind); dismiss() } label: {
                            HStack { Text(group.connection.model).foregroundStyle(.primary); Spacer(); if (kind == .chat ? model.configuration.chatID : model.configuration.imageID) == group.id { Image(systemName: "checkmark").foregroundStyle(FAStyle.accent) } }
                        }.disabled(model.connectionBusy).accessibilityIdentifier("switchGroup-" + group.id.uuidString)
                    }
                }
                if groups.isEmpty { Text("还没有已保存的" + kind.title + "，请在模型与设置中添加。").foregroundStyle(.secondary) }
                else if matchingGroups.isEmpty { Text("没有匹配的已选模型。").foregroundStyle(.secondary) }
            }.navigationTitle("切换模型").searchable(text: $search, prompt: "搜索模型或模型组")
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }.frame(minWidth: 280, minHeight: 440)
    }
}
