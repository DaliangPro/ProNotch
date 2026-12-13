import SwiftUI

/// 剪贴板：记录开关、保留条数、清空，下面是常用话术一行一条
struct ClipboardPage: View {
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var snippets: SnippetStore

    @State private var confirmingClear = false   // 清空两步确认（3 秒不点自动还原）
    @State private var editorShown = false
    @State private var editingID: UUID?          // nil=新增，非 nil=编辑既有话术
    @State private var draftTitle = ""
    @State private var draftContent = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsCard {
                // 关 = 停 0.5 秒轮询（真停机）；历史保留，清空是下面那行的独立职责
                SettingsRow(title: "记录剪贴板") {
                    ThemedSwitch(isOn: $settings.clipboardEnabled)
                }
                // 关掉时只剩「清空」：旧记录还在，仍要能删。快捷键在「通用」
                if settings.clipboardEnabled {
                    CardDivider()
                    SettingsRow(title: "保留条数") {
                        PopupMenu(label: "\(settings.clipboardLimit) 条") {
                            ForEach(SettingsStore.clipboardLimitOptions, id: \.self) { n in
                                Button("\(n) 条") { settings.clipboardLimit = n }
                            }
                        }
                    }
                }
                CardDivider()
                // 连图片文件一起删、不可恢复：两步确认防误点；通过通知触发（设置窗不持有 ClipboardStore）
                SettingsRow(title: "历史记录") {
                    TextButton(title: confirmingClear ? "确认清空" : "清空…", destructive: true) {
                        if confirmingClear {
                            NotificationCenter.default.post(name: .proNotchClipboardClearRequested, object: nil)
                            confirmingClear = false
                        } else {
                            confirmingClear = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { confirmingClear = false }
                        }
                    }
                }
            }

            SettingsSectionHeader(text: "常用话术") {
                IconButton(icon: "plus", help: "新增话术") { beginAdd() }
            }
            if !snippets.snippets.isEmpty {
                SettingsCard {
                    ForEach(Array(snippets.snippets.enumerated()), id: \.element.id) { i, s in
                        if i > 0 { CardDivider() }
                        let preview = s.content.replacingOccurrences(of: "\n", with: " ")
                        SettingsRow(title: s.title?.isEmpty == false ? s.title! : preview,
                                    subtitle: s.title?.isEmpty == false ? preview : nil,
                                    subtitleLines: 1) {
                            HStack(spacing: 12) {
                                Button { beginEdit(s) } label: {
                                    Image(systemName: "pencil").font(.system(size: 12))
                                        .foregroundColor(SettingsTheme.textMuted)
                                }
                                .buttonStyle(.plain).help("编辑")
                                Button { snippets.delete(s) } label: {
                                    Image(systemName: "trash").font(.system(size: 12))
                                        .foregroundColor(SettingsTheme.textMuted)
                                }
                                .buttonStyle(.plain).help("删除")
                            }
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $editorShown) { editorSheet }
    }

    private var editorSheet: some View {
        SnippetEditorSheet(isNew: editingID == nil, title: $draftTitle, content: $draftContent,
                           onCancel: { editorShown = false }, onDone: commit)
    }

    private func beginAdd() {
        editingID = nil; draftTitle = ""; draftContent = ""; editorShown = true
    }

    private func beginEdit(_ s: Snippet) {
        editingID = s.id; draftTitle = s.title ?? ""; draftContent = s.content; editorShown = true
    }

    private func commit() {
        let content = draftContent.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !content.isEmpty else { return }
        if let id = editingID { snippets.update(id: id, title: draftTitle, content: content) }
        else { snippets.add(title: draftTitle, content: content) }
        editorShown = false
    }
}

/// 话术编辑弹层：标题一行与内容区同在一张卡里，上下直接相接
struct SnippetEditorSheet: View {
    let isNew: Bool
    @Binding var title: String
    @Binding var content: String
    /// 剪贴板切换器里打开时要直接能打字（设置窗里不抢焦点）
    var autoFocus = false
    let onCancel: () -> Void
    let onDone: () -> Void

    var body: some View {
        SettingsSheet(title: isNew ? "新增话术" : "编辑话术") {
            SettingsCard {
                SettingsRow(title: "标题") { InlineTextField(placeholder: "可选", text: $title) }
                CardTextEditor(placeholder: "内容", text: $content, height: 150, autoFocus: autoFocus)
            }
            SheetFooter {
                Spacer()
                TextButton(title: "取消", action: onCancel)
                PrimaryButton(title: "完成",
                              disabled: content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                              action: onDone)
            }
        }
    }
}
