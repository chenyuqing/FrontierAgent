import SwiftUI

/// Pick which of an endpoint's models to configure.
///
/// A discovery probe is not an import: endpoints like OpenRouter or Zhipu answer
/// `/v1/models` with hundreds of ids, most of them irrelevant to any one user.
/// Nothing is written to the provider until a selection is confirmed here, and
/// dismissing the sheet writes nothing at all.
struct ModelPicker: View {
    /// Everything the endpoint reported.
    let discovered: [ProviderModel]
    /// Model ids already configured — shown, but not selectable again.
    let alreadyConfigured: Set<String>
    /// Called with the chosen models when the user confirms.
    let onAdd: ([ProviderModel]) -> Void

    @State private var selected: Set<String> = []
    @State private var query = ""
    @Environment(\.dismiss) private var dismiss

    /// Case-insensitive substring match on the id, which is all these endpoints
    /// give us to go on.
    private var filtered: [ProviderModel] {
        guard !query.isEmpty else { return discovered }
        let needle = query.lowercased()
        return discovered.filter { $0.modelID.lowercased().contains(needle) }
    }

    /// Selectable ids in the current filter, used to scope "select all" to what
    /// is visible rather than silently reaching past the search.
    private var selectableInView: [String] {
        filtered.map(\.modelID).filter { !alreadyConfigured.contains($0) }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            list
            Divider()
            footer
        }
        .frame(width: 460, height: 520)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("选择要添加的模型")
                .font(.headline)
            Text("端点返回了 \(discovered.count) 个模型，勾选你需要的。未勾选的不会被添加。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            TextField("搜索模型 ID", text: $query)
                .textFieldStyle(.roundedBorder)
        }
        .padding(16)
    }

    @ViewBuilder
    private var list: some View {
        if filtered.isEmpty {
            VStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                Text("没有匹配「\(query)」的模型")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(filtered) { model in
                        row(model)
                        Divider()
                    }
                }
            }
        }
    }

    private func row(_ model: ProviderModel) -> some View {
        let configured = alreadyConfigured.contains(model.modelID)
        let isOn = selected.contains(model.modelID)

        return Button {
            if isOn { selected.remove(model.modelID) } else { selected.insert(model.modelID) }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: configured
                      ? "checkmark.circle.fill"
                      : (isOn ? "checkmark.square.fill" : "square"))
                    .foregroundStyle(configured ? .secondary : (isOn ? Color.accentColor : .secondary))

                Text(model.modelID)
                    .font(.system(size: 12, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer(minLength: 8)

                if configured {
                    Text("已添加")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 7)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(configured)
        .help(configured ? "这个模型已经配置过了" : model.modelID)
    }

    private var footer: some View {
        HStack {
            Button(allVisibleSelected ? "取消全选" : "全选\(query.isEmpty ? "" : "结果")") {
                if allVisibleSelected {
                    selectableInView.forEach { selected.remove($0) }
                } else {
                    selectableInView.forEach { selected.insert($0) }
                }
            }
            .buttonStyle(.link)
            .disabled(selectableInView.isEmpty)

            Spacer()

            Text(selected.isEmpty ? "未选择" : "已选 \(selected.count) 个")
                .font(.caption)
                .foregroundStyle(.secondary)

            Button("取消") { dismiss() }
                .keyboardShortcut(.cancelAction)

            Button("添加") {
                onAdd(discovered.filter { selected.contains($0.modelID) })
                dismiss()
            }
            .keyboardShortcut(.defaultAction)
            .disabled(selected.isEmpty)
        }
        .padding(12)
        .background(.bar)
    }

    private var allVisibleSelected: Bool {
        !selectableInView.isEmpty && selectableInView.allSatisfy { selected.contains($0) }
    }
}
