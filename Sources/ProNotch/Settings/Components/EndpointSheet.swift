import SwiftUI

/// 服务商编辑弹层：名称、地址、Key、模型列表、测试、删除。
/// 服务商只是可用的池子，这里不定「当前模型」——用哪个模型在各功能页上选；
/// 「完成」即写入，没有草稿要另外保存
struct EndpointSheet: View {
    @Binding var name: String
    @Binding var baseURL: String
    @Binding var apiKey: String
    /// 可选的模型（服务端拉到的 + 手动加的）
    let models: [String]
    /// 手动加的模型可删；服务端拉的不删（下次获取还会回来）
    let customModels: Set<String>
    let fetching: Bool
    let statusText: String
    let statusColor: Color
    let canDelete: Bool
    let onFetch: () -> Void
    let onAddModel: (String) -> Void
    let onRemoveModel: (String) -> Void
    let onTest: () -> Void
    let onDelete: () -> Void
    let onCancel: () -> Void
    let onDone: () -> Void

    @State private var newModel = ""

    private var canFetch: Bool {
        !fetching && !baseURL.trimmingCharacters(in: .whitespaces).isEmpty
            && !apiKey.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// 模型列表最多露 4 行半：多出的在卡里滚动，露半行提示还能往下滑
    private static let listMaxHeight: CGFloat = 44 * 4.5

    var body: some View {
        SettingsSheet(title: "编辑服务商") {
            SettingsCard {
                SettingsRow(title: "名称") { InlineTextField(placeholder: "如 DeepSeek / 百炼", text: $name) }
                SettingsRow(title: "API 地址") { InlineTextField(placeholder: "https://api.deepseek.com", text: $baseURL) }
                SettingsRow(title: "API Key") { InlineTextField(placeholder: "sk-…", text: $apiKey, secure: true) }
                SettingsRow(title: "连接") {
                    HStack(spacing: 12) {
                        if !statusText.isEmpty {
                            Text(statusText).font(SettingsFont.caption).foregroundColor(statusColor)
                                .lineLimit(1).truncationMode(.tail).help(statusText)
                        }
                        TextButton(title: "测试", disabled: !canFetch, action: onTest)
                    }
                }
            }

            SettingsSectionHeader(text: models.isEmpty ? "模型" : "模型 · \(models.count)") {
                if fetching {
                    ProgressView().controlSize(.small)
                } else {
                    TextButton(title: "获取模型", disabled: !canFetch, action: onFetch)
                }
            }
            SettingsCard {
                // 服务商动辄两三百个模型（百炼 261 个），列表限高在卡里滚动，添加行钉在底下——
                // 不限高弹层会被撑到屏幕外，「完成」都点不着（2026-09-22 大梁老师点验）
                if !models.isEmpty {
                    ScrollView(.vertical) {
                        VStack(spacing: 0) {
                            ForEach(models, id: \.self) { m in
                                SettingsRow(title: m) {
                                    if customModels.contains(m) {
                                        Button { onRemoveModel(m) } label: {
                                            Image(systemName: "xmark.circle.fill").font(.system(size: 12))
                                                .foregroundColor(SettingsTheme.textMuted)
                                        }
                                        .buttonStyle(.plain).help("从列表移除")
                                    }
                                }
                            }
                        }
                    }
                    .frame(height: min(CGFloat(models.count) * 44, Self.listMaxHeight))
                }
                HStack(spacing: 8) {
                    Image(systemName: "plus").font(.system(size: 12)).foregroundColor(SettingsTheme.textMuted)
                    TextField("", text: $newModel,
                              prompt: Text("添加模型").foregroundColor(SettingsTheme.textMuted))
                        .textFieldStyle(.plain).font(SettingsFont.body).foregroundColor(SettingsTheme.text)
                        .onSubmit(commitNewModel)
                    if !newModel.trimmingCharacters(in: .whitespaces).isEmpty {
                        TextButton(title: "添加", action: commitNewModel)
                    }
                }
                .settingsRowPadding()
            }

            SheetFooter {
                if canDelete { TextButton(title: "删除服务商", destructive: true, action: onDelete) }
                Spacer()
                TextButton(title: "取消", action: onCancel)
                PrimaryButton(title: "完成", action: onDone)
            }
        }
    }

    private func commitNewModel() {
        let t = newModel.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        onAddModel(t)
        newModel = ""
    }
}

/// 编辑服务商池里任意一家：字段是本地草稿，「完成」才写回 ChatStore，「取消」什么都不留。
/// 不经过 ChatStore 的「当前套」，所以编辑哪家都不会动闪问正在用的那套
struct AccountSheet: View {
    let providerID: UUID
    /// 新建的服务商取消时若还是空壳就删掉，不留「新配置」幽灵
    var isNew = false

    @EnvironmentObject var chatStore: ChatStore
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var baseURL = ""
    @State private var apiKey = ""
    @State private var fetched: [String] = []
    @State private var custom: [String] = []
    @State private var loaded = false
    @State private var fetching = false
    @State private var status = ""
    @State private var statusColor = SettingsTheme.textMuted

    private var models: [String] {
        var seen = Set<String>()
        var out: [String] = []
        for m in custom + fetched where seen.insert(m).inserted { out.append(m) }
        return out
    }

    var body: some View {
        EndpointSheet(
            name: $name, baseURL: $baseURL, apiKey: $apiKey,
            models: models, customModels: Set(custom),
            fetching: fetching, statusText: status, statusColor: statusColor,
            canDelete: chatStore.providers.count > 1,
            onFetch: { run(populate: true) },
            onAddModel: { m in if !custom.contains(m), !fetched.contains(m) { custom.append(m) } },
            onRemoveModel: { m in custom.removeAll { $0 == m } },
            onTest: { run(populate: false) },
            onDelete: { chatStore.deleteProvider(providerID); dismiss() },
            onCancel: {
                if isNew, baseURL.trimmingCharacters(in: .whitespaces).isEmpty { chatStore.deleteProvider(providerID) }
                dismiss()
            },
            onDone: {
                chatStore.updateProvider(providerID, name: name, baseURL: baseURL, apiKey: apiKey,
                                         fetchedModels: fetched, customModels: custom)
                dismiss()
            })
        .onAppear(perform: load)
    }

    /// 打开时载入这家；Key 此刻才读钥匙串（用户点了编辑，弹授权框也说得通）
    private func load() {
        guard !loaded, let p = chatStore.providers.first(where: { $0.id == providerID }) else { return }
        loaded = true
        name = p.name
        baseURL = p.baseURL
        fetched = p.fetchedModels
        custom = p.customModels
        if !fetched.contains(p.model), !custom.contains(p.model), !p.model.isEmpty { custom.insert(p.model, at: 0) }
        apiKey = chatStore.env.readKey(p.keychainAccount)
    }

    private func run(populate: Bool) {
        guard !fetching else { return }
        fetching = true; status = "测试中…"; statusColor = SettingsTheme.textMuted
        let u = baseURL.trimmingCharacters(in: .whitespaces), k = apiKey.trimmingCharacters(in: .whitespaces)
        Task {
            do {
                let m = try await ChatStore.fetchAvailableModels(baseURL: u, apiKey: k)
                if populate { fetched = m }
                status = "正常 · \(m.count) 个模型"; statusColor = SettingsTheme.success
            } catch {
                status = "失败：\(error.localizedDescription)"; statusColor = SettingsTheme.danger
            }
            fetching = false
        }
    }
}

/// 翻译提示词弹层：可改、可恢复默认；{lang} 翻译时替换成目标语言
struct TranslatePromptSheet: View {
    @EnvironmentObject var settings: SettingsStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SettingsSheet(title: "翻译提示词") {
            SettingsCard {
                CardTextEditor(placeholder: "", text: $settings.translatePrompt, height: 180)
            }
            SettingsNote(text: "{lang} 代表目标语言").padding(.top, -6)
            SheetFooter {
                TextButton(title: "恢复默认") { settings.translatePrompt = SettingsStore.defaultTranslatePrompt }
                Spacer()
                PrimaryButton(title: "完成") { dismiss() }
            }
        }
    }
}
