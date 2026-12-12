import SwiftUI

/// AI 闪问：对话卡只剩模型与深度思考；联网搜索只走 DeepSeek，
/// Key 借接口池里 DeepSeek 服务商那把，这里只报状态、给个「测试」
struct ChatPage: View {
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var chatStore: ChatStore

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsCard {
                SettingsRow(title: "快捷键") {
                    ShortcutRecorderField(shortcut: $settings.chatShortcut,
                                          others: [("超级截图", settings.screenshotShortcut),
                                                   ("剪贴板", settings.clipboardShortcut)])
                }
            }

            SectionLabel(text: "对话")
            SettingsCard {
                // 就在这里选，按服务商分组；服务商本身在「AI 模型配置」页管
                SettingsRow(title: "模型") {
                    ModelPicker(label: modelSummary) { p, m in chatStore.useModel(providerID: p.id, model: m) }
                }
                CardDivider()
                SettingsRow(title: "深度思考") { ThemedSwitch(isOn: $chatStore.thinkingEnabled) }
            }

            SettingsCard {
                // 搜索走 DeepSeek，与 DeepSeek 模型同账号同 Key，不另配
                SettingsRow(title: "联网搜索") {
                    HStack(spacing: 12) {
                        searchTestStatus
                        Text("DeepSeek").font(.system(size: 12)).foregroundColor(SettingsTheme.textMuted)
                        if chatStore.deepSeekProvider != nil {
                            TextButton(title: "测试") { chatStore.testSearch() }
                        }
                    }
                }
                if chatStore.deepSeekProvider == nil {
                    WarningRow(text: "未添加 DeepSeek 服务商，联网搜索不可用", action: "去添加") {
                        settings.pendingSection = SettingsSection.models.rawValue
                    }
                }
            }
        }
    }

    private var modelSummary: String {
        guard !chatStore.model.isEmpty else { return "未选" }
        let name = chatStore.providers.first { $0.id == chatStore.currentProviderID }?.name ?? ""
        return "\(name.isEmpty ? "未命名" : name) · \(chatStore.model)"
    }

    @ViewBuilder private var searchTestStatus: some View {
        switch chatStore.searchTest {
        case .unknown: EmptyView()
        case .testing: ProgressView().controlSize(.small)
        case .ok(let n): Text("搜到 \(n) 条").font(.system(size: 12)).foregroundColor(SettingsTheme.success)
        case .failed(let reason): Text("失败").font(.system(size: 12)).foregroundColor(SettingsTheme.danger)
            .help(reason)
        }
    }
}
