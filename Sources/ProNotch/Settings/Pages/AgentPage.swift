import SwiftUI

/// Agent：一排图标磁贴，点亮即接入——查额度、接完成提醒、进菜单栏额度；
/// 完成提醒一个总开关决定要不要、一个二选一决定哪种，只展开选中方式的细节；额度一行
struct AgentPage: View {
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var glow: GlowController

    @State private var probeResults: [AgentProbeResult] = []   // 本地 Agent 检测结果（进页 / 切回时刷新）

    /// 只列扫描发现的家（大梁老师定：没装就不出现选项）；已勾选但本体已卸载的仍显示，
    /// 留住关闭入口——否则它会在额度面板里留一个「无数据」的幽灵 tab 没处关
    private var visible: [AgentProbeResult] {
        probeResults.filter { $0.installed || settings.enabledAgents.contains($0.kind) }
    }

    /// 接完成提醒的家：已点亮且支持钩子
    private var alertKinds: [AgentKind] {
        AgentKind.allCases.filter { $0.supportsGlow && settings.enabledAgents.contains($0) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionLabel(text: "接入", first: true)
            if visible.isEmpty {
                SettingsCard {
                    Text("未检测到 Claude Code、Codex、Grok 或 Antigravity")
                        .font(SettingsFont.caption).foregroundColor(SettingsTheme.textMuted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .settingsRowPadding()
                }
            } else {
                HStack(spacing: 8) {
                    ForEach(visible) { r in
                        let on = settings.enabledAgents.contains(r.kind)
                        IconTile(isOn: on, help: "\(r.kind.displayName) · \(on ? "已接入，点击断开" : "未接入，点击接入") · \(status(r))",
                                 action: { toggle(r.kind) }) {
                            BrandIcon(polys: r.kind.polys)
                                .foregroundColor(on ? r.kind.tint : SettingsTheme.textMuted.opacity(0.6))
                                .frame(width: 17, height: 17)
                        }
                    }
                }
            }

            SettingsCard {
                SettingsRow(title: "完成时提醒") { ThemedSwitch(isOn: $settings.glowEnabled) }
                if settings.glowEnabled {
                    CardDivider()
                    SettingsRow(title: "方式") {
                        HStack(spacing: 12) {
                            if let kind = alertKinds.first {
                                TextButton(title: glow.previewingSource == nil ? "预览" : "停止") {
                                    glow.togglePreview(glow.previewingSource ?? kind)
                                }
                            }
                            SegmentedPicker(options: AgentAlertStyle.allCases, title: { $0.title },
                                            selection: $settings.agentAlertStyle)
                        }
                    }
                    if settings.agentAlertStyle == .glow {
                        CardDivider()
                        SettingsSlider(title: "呼吸周期", value: $settings.glowBreathPeriod, range: 1.5...6,
                                       display: String(format: "%.1f 秒", settings.glowBreathPeriod))
                        SettingsSlider(title: "强度", value: $settings.glowIntensity, range: 0.3...1,
                                       display: "\(Int(settings.glowIntensity * 100))%")
                        SettingsSlider(title: "厚度", value: $settings.glowThickness, range: 40...180,
                                       display: "\(Int(settings.glowThickness)) pt")
                    }
                    ForEach(alertKinds.filter { settings.alertHookErrors[$0] != nil }) { kind in
                        WarningRow(text: settings.alertHookErrors[kind] ?? "")
                    }
                }
            }

            SettingsCard {
                // 与菜单栏主菜单「Agent 额度」同一份状态；每家是否露出在菜单栏面板该家页面里设
                SettingsRow(title: "菜单栏显示额度") { ThemedSwitch(isOn: $settings.showUsageInMenuBar) }
            }
        }
        // 进本页、切回设置窗时都重新检测（stat 级零成本）：在终端装完新 Agent 切回来就能点亮
        .onAppear(perform: rescan)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in rescan() }
    }

    private func toggle(_ kind: AgentKind) {
        if settings.enabledAgents.contains(kind) { settings.enabledAgents.remove(kind) }
        else { settings.enabledAgents.insert(kind) }
    }

    private func status(_ r: AgentProbeResult) -> String {
        guard r.installed else {
            return "未发现（~/\(r.kind.homeDir.lastPathComponent) 不存在）"
        }
        guard let d = r.lastActive else { return "已安装" }
        let s = Int(Date().timeIntervalSince(d))
        if s < 3600 { return "已安装 · 刚刚活跃" }
        if s < 86400 { return "已安装 · \(s / 3600) 小时前活跃" }
        return "已安装 · \(s / 86400) 天前活跃"
    }

    private func rescan() {
        probeResults = AgentProbe.detect()
    }
}
