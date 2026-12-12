import SwiftUI
import AppKit

/// 菜单栏额度栏点开的弹出面板：一页列完所有勾选的家——每家一个标题（logo + 名称 + 套餐），
/// 下面一张浅底卡逐行列额度窗口「窗口名 · 重置倒计时 · 细进度条 · 百分比」；底部更新时间 + 刷新 / 设置。
/// 逻辑与刘海额度页一致：柱状条显示「已用/消耗了多少」（不是剩余）。
struct UsageMenuView: View {
    @ObservedObject var store: UsageStore
    @ObservedObject var settings: SettingsStore
    var onRefresh: () -> Void = {}
    var onSettings: () -> Void = {}

    private struct Svc { let kind: AgentKind; let name: String; let polys: [[CGPoint]]; let tint: Color; let quota: ServiceQuota? }
    /// 只列勾选的家（设置 → Agent 每家总开关）——注意面板始终显示全部接入的家，
    /// 每家标题右侧的图钉只影响收起后菜单栏标题露不露这家（大梁老师定）
    private var services: [Svc] {
        AgentKind.allCases.filter { $0.supportsQuota && settings.enabledAgents.contains($0) }.map {
            // Kimi 品牌色是近白，浅色面板上会看不见，这里随系统前景色
            Svc(kind: $0, name: $0.shortName, polys: $0.polys,
                tint: $0 == .kimi ? .primary : $0.tint, quota: store.quota(for: $0))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 18) {
                if services.isEmpty {
                    Text("未勾选要监控的 Agent（设置 → Agent 里勾选）")
                        .font(.system(size: 12)).foregroundColor(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 12)
                }
                ForEach(services, id: \.kind) { section($0) }
            }
            .padding(.horizontal, 12).padding(.top, 14).padding(.bottom, 4)
            footer
        }
        .frame(width: 336)
        .background(VisualEffectBackground(material: .menu))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: - 每家一节：标题 + 额度卡
    private func section(_ s: Svc) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                BrandIcon(polys: s.polys).foregroundColor(s.tint).frame(width: 15, height: 15)
                Text(s.name).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                if let plan = s.quota?.plan, !plan.isEmpty {
                    Text(plan).font(.system(size: 12.5)).foregroundColor(.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                menuBarPin(s.kind)
            }
            .padding(.horizontal, 2)
            card(s)
        }
    }

    /// 该服务的所有额度窗口逐行列出（Claude：5 小时 + 7 天 + Fable 这类限定模型的；Grok：仅周）
    private func card(_ s: Svc) -> some View {
        let windows = [s.quota?.primary, s.quota?.secondary].compactMap { $0 } + (s.quota?.scopedWindows ?? [])
        return VStack(alignment: .leading, spacing: 10) {
            if let err = s.quota?.error {
                Text(err).font(.system(size: 12)).foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if windows.isEmpty {
                Text("读取中…").font(.system(size: 12)).foregroundColor(.secondary)
            } else {
                ForEach(Array(windows.enumerated()), id: \.offset) { _, w in row(w) }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.05)))
    }

    /// 一行：窗口名 ……… 重置倒计时 [进度条] 百分比
    private func row(_ w: QuotaWindow) -> some View {
        HStack(spacing: 8) {
            // 标签必须完整（「Gemini · 5h」被省略成「Gemini…」就分不清是哪个窗口），面板宽度按最长的「Gemini · 5h」留足
            Text(compactName(w)).font(.system(size: 13)).lineLimit(1).fixedSize()
            Spacer(minLength: 6)
            if let r = w.resetsAt, r > Date() {
                Text(resetText(r)).font(.system(size: 12).monospacedDigit())
                    .foregroundColor(.secondary).lineLimit(1)
            }
            if let used = w.usedPercent {
                bar(used).frame(width: 80)
                Text("\(w.isEstimate ? "≈" : "")\(pct(used))%")
                    .font(.system(size: 13, weight: .medium).monospacedDigit())
                    .foregroundColor(pctColor(used))
                    .frame(width: 42, alignment: .trailing)
            } else {
                Text("暂无数据").font(.system(size: 12)).foregroundColor(.secondary)
            }
        }
    }

    /// 标题右侧图钉：这家在不在顶部菜单栏露出（与 AppDelegate 标题渲染的 menuBarAgents 同一份）。
    /// 关掉只影响收起后的菜单栏标题，这个面板里这家照常显示
    private func menuBarPin(_ kind: AgentKind) -> some View {
        let on = settings.menuBarAgents.contains(kind)
        return Button {
            if on { settings.menuBarAgents.remove(kind) } else { settings.menuBarAgents.insert(kind) }
        } label: {
            Image(systemName: on ? "pin.fill" : "pin")
                .font(.system(size: 11))
                .foregroundColor(on ? .secondary : Color.secondary.opacity(0.5))
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(on ? "已在顶部菜单栏显示，点击隐藏" : "在顶部菜单栏显示")
    }

    // MARK: - 底部：更新时间 + 刷新 / 设置
    private var footer: some View {
        HStack(spacing: 4) {
            Text(updatedText).font(.system(size: 12)).foregroundColor(.secondary)
            Spacer()
            iconButton("arrow.clockwise", "刷新额度") { onRefresh() }
                .opacity(store.refreshing ? 0.4 : 1)
            iconButton("gearshape", "设置") { onSettings() }
        }
        .padding(.leading, 14).padding(.trailing, 8).padding(.vertical, 8)
    }

    private func iconButton(_ icon: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 13))
                .foregroundColor(.secondary)
                .frame(width: 28, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    // MARK: - 辅助
    private func pct(_ used: Double) -> Int { min(100, max(0, Int(used.rounded()))) }

    /// 行标签用紧凑写法：「5h」「7d」，限定模型的窗口带上模型名「7d · Fable」，
    /// 按模型组分额度的家组名在前「Gemini · 5h」
    private func compactName(_ w: QuotaWindow) -> String {
        let m = w.windowMinutes
        let span = m >= 1440 ? "\(m / 1440)d" : m >= 60 ? "\(m / 60)h" : "\(m)m"
        if let g = w.group { return "\(g) · \(span)" }
        return w.scopeName.map { "\(span) · \($0)" } ?? span
    }

    /// 柱状条填充「已用量」——与刘海额度页一致
    private func bar(_ used: Double) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.1))
                Capsule().fill(barColor(used))
                    .frame(width: max(5, geo.size.width * min(1, max(0, used) / 100)))
            }
        }
        .frame(height: 5)
    }

    /// 已用越多越告急：平时低饱和青灰，60%+ 橙，85%+ 红
    private func barColor(_ used: Double) -> Color {
        if used >= 85 { return Color(hex: "#FF453A") }
        if used >= 60 { return Color(hex: "#FF9F0A") }
        return Color(hex: "#5E8C96")
    }

    /// 百分比平时用前景色，告急时跟进度条同色
    private func pctColor(_ used: Double) -> Color { used >= 60 ? barColor(used) : .primary }

    /// 底部更新时间取各家里最早的那份数据——最旧的才说明面板整体有多新
    private var updatedText: String {
        let dates = services.compactMap { $0.quota?.dataAt }
        guard let at = dates.min() else { return services.isEmpty ? "" : "尚未获取" }
        let s = Int(Date().timeIntervalSince(at))
        if s < 60 { return "刚刚更新" }
        if s < 3600 { return "\(s / 60) 分钟前更新" }
        return "\(s / 3600) 小时前更新"
    }

    private func resetText(_ d: Date) -> String {
        let s = Int(d.timeIntervalSinceNow)
        if s < 3600 { return "\(max(1, s / 60))m" }
        if s < 86400 { return "\(s / 3600)h \(s % 3600 / 60)m" }
        return "\(s / 86400)d \(s % 86400 / 3600)h"
    }
}

/// 原生毛玻璃背景（NSVisualEffectView）：系统菜单材质，半透明模糊，替代纯色
private struct VisualEffectBackground: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = material
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) { v.material = material }
}
