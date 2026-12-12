import SwiftUI

/// 通用：开机自启、三个快捷键、软件。快捷键集中一处，冲突一眼看得出；
/// 权限不单列，超级截图缺屏幕录制权限时跟在它那行下面弹警告
struct GeneralPage: View {
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var updates: UpdateChecker

    @State private var screenGranted = true

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsCard {
                SettingsRow(title: "开机自动启动") { ThemedSwitch(isOn: $settings.launchAtLogin) }
            }
            if let hint = settings.loginItemHint {
                SettingsNote(text: hint)
            }

            SectionLabel(text: "快捷键")
            SettingsCard {
                SettingsRow(title: "AI 闪问") {
                    ShortcutRecorderField(shortcut: $settings.chatShortcut,
                                          others: [("超级截图", settings.screenshotShortcut),
                                                   ("剪贴板", settings.clipboardShortcut)])
                }
                CardDivider()
                SettingsRow(title: "超级截图") {
                    ShortcutRecorderField(shortcut: $settings.screenshotShortcut,
                                          others: [("剪贴板", settings.clipboardShortcut),
                                                   ("AI 闪问", settings.chatShortcut)])
                }
                if !screenGranted {
                    WarningRow(text: "屏幕录制未授权，无法截图", action: "去授权") {
                        PermissionStatus.openSystemSettings(.screenRecording)
                    }
                }
                CardDivider()
                SettingsRow(title: "剪贴板") {
                    ShortcutRecorderField(shortcut: $settings.clipboardShortcut,
                                          others: [("超级截图", settings.screenshotShortcut),
                                                   ("AI 闪问", settings.chatShortcut)])
                }
            }

            // 软件一行：名字 + 版本，右侧检查更新与项目主页（2026-12-12 三行合一）
            SettingsCard {
                HStack(spacing: 12) {
                    HStack(spacing: 6) {
                        Text("ProNotch").font(.system(size: 13, weight: .medium)).foregroundColor(SettingsTheme.text)
                        Text(updates.currentVersion).font(.system(size: 12)).foregroundColor(SettingsTheme.textMuted)
                    }
                    Spacer(minLength: 8)
                    updateStatus
                    if updates.checking {
                        ProgressView().controlSize(.small)
                    } else {
                        TextButton(title: "检查更新") { updates.check() }
                    }
                    IconLinkButton(icon: "chevron.left.forwardslash.chevron.right",
                                   help: "项目主页（GitHub）",
                                   url: URL(string: "https://github.com/DaliangPro/ProNotch")!)
                }
                .padding(.horizontal, 14).padding(.vertical, 11)
            }
        }
        .onAppear { screenGranted = PermissionStatus.granted(.screenRecording) }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            screenGranted = PermissionStatus.granted(.screenRecording)
        }
    }

    @ViewBuilder private var updateStatus: some View {
        if let release = updates.available {
            Link("发现 \(release.version)，前往下载", destination: release.url)
                .font(.system(size: 12)).foregroundColor(SettingsTheme.text)
        } else if updates.checkedUpToDate {
            Text("已是最新").font(.system(size: 12)).foregroundColor(SettingsTheme.textMuted)
        } else if updates.lastError != nil {
            Text("检查失败").font(.system(size: 12)).foregroundColor(SettingsTheme.danger)
        }
    }
}
