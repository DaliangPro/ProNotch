import SwiftUI

/// AI：服务商、闪问、截图翻译三块放一页（大梁老师 2026-12-12：原先拆成闪问 / 截图 / 模型配置三页，每页只有两三行）。
/// 服务商一行一家，点「编辑」进弹层；闪问的模型与深度思考在闪问对话框里切，这里不重复。
/// 联网搜索只走 DeepSeek，Key 借服务商里 DeepSeek 那把，这里只报状态、给个「测试」
struct AIPage: View {
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var chatStore: ChatStore

    private struct EditTarget: Identifiable {
        let id: UUID
        let isNew: Bool
    }
    @State private var editing: EditTarget?
    @State private var promptSheet = false

    private var engines: [String] { SystemTranslator.isSupported ? ["system", "ai"] : ["ai"] }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsSectionHeader(text: "服务商", first: true) {
                IconButton(icon: "plus", help: "新增服务商") { editing = EditTarget(id: chatStore.createProvider(), isNew: true) }
            }
            if chatStore.providers.isEmpty {
                SettingsNote(text: "还没有服务商")
            } else {
                SettingsCard {
                    ForEach(Array(chatStore.providers.enumerated()), id: \.element.id) { i, p in
                        if i > 0 { CardDivider() }
                        SettingsRow(title: p.name.isEmpty ? "未命名" : p.name, subtitle: summary(of: p), subtitleLines: 1) {
                            TextButton(title: "编辑") { editing = EditTarget(id: p.id, isNew: false) }
                        }
                    }
                }
            }

            SectionLabel(text: "闪问")
            SettingsCard {
                SettingsRow(title: "联网搜索") {
                    HStack(spacing: 12) {
                        searchTestStatus
                        Text("DeepSeek").font(SettingsFont.caption).foregroundColor(SettingsTheme.textMuted)
                        if chatStore.deepSeekProvider != nil {
                            TextButton(title: "测试") { chatStore.testSearch() }
                        }
                    }
                }
                if chatStore.deepSeekProvider == nil {
                    WarningRow(text: "未添加 DeepSeek 服务商，联网搜索不可用")
                }
            }

            SectionLabel(text: "截图翻译")
            SettingsCard {
                SettingsRow(title: "引擎") {
                    SegmentedPicker(options: engines,
                                    title: { $0 == "system" ? "系统翻译" : "AI 模型" },
                                    selection: $settings.translateEngine)
                }
                CardDivider()
                SettingsRow(title: "翻译成") {
                    PopupMenu(label: settings.translateTargetLang) {
                        ForEach(SettingsStore.translateLangs, id: \.self) { lang in
                            Button(lang) { settings.translateTargetLang = lang }
                        }
                    }
                }
                // 系统翻译缺语言包时，首次翻译由系统自己弹下载确认，页上不另设入口
                if settings.translateEngine == "ai" {
                    CardDivider()
                    // 按服务商分组，顶上多一项「跟随闪问」
                    SettingsRow(title: "模型") {
                        ModelPicker(label: modelSummary, followChat: { settings.translateUseChatAPI = true }) { p, m in
                            settings.translateUseChatAPI = false
                            settings.translateProviderID = p.id
                            settings.translateModel = m
                        }
                    }
                    CardDivider()
                    SettingsRow(title: "提示词") {
                        HStack(spacing: 12) {
                            Text(settings.translatePrompt == SettingsStore.defaultTranslatePrompt ? "默认" : "已修改")
                                .font(SettingsFont.caption).foregroundColor(SettingsTheme.textMuted)
                            TextButton(title: "编辑") { promptSheet = true }
                        }
                    }
                }
            }
        }
        .sheet(item: $editing) { AccountSheet(providerID: $0.id, isNew: $0.isNew) }
        .sheet(isPresented: $promptSheet) { TranslatePromptSheet() }
    }

    /// 「3 个模型」：一眼看出这家填没填地址、拉没拉模型（靠名字区分各家，不再列域名）
    private func summary(of p: APIProvider) -> String {
        let count = ChatStore.models(of: p).count
        if p.baseURL.trimmingCharacters(in: .whitespaces).isEmpty { return "未填地址" }
        return count == 0 ? "还没有模型" : "\(count) 个模型"
    }

    @ViewBuilder private var searchTestStatus: some View {
        switch chatStore.searchTest {
        case .unknown: EmptyView()
        case .testing: ProgressView().controlSize(.small)
        case .ok(let n): Text("搜到 \(n) 条").font(SettingsFont.caption).foregroundColor(SettingsTheme.success)
        case .failed(let reason): Text("失败").font(SettingsFont.caption).foregroundColor(SettingsTheme.danger)
            .help(reason)
        }
    }

    private func providerName(_ id: UUID?) -> String {
        let name = chatStore.providers.first { $0.id == id }?.name ?? ""
        return name.isEmpty ? "未命名" : name
    }

    private var modelSummary: String {
        guard !settings.translateUseChatAPI,
              let p = chatStore.providers.first(where: { $0.id == settings.translateProviderID }) else {
            return "跟随闪问"
        }
        let model = settings.translateModel.isEmpty ? p.model : settings.translateModel
        return model.isEmpty ? providerName(p.id) : "\(providerName(p.id)) · \(model)"
    }
}
