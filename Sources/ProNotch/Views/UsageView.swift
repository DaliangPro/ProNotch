import SwiftUI

/// 额度页：按设置勾选的 Agent 逐家一张卡片，各显示 5 小时窗 / 7 天窗的用量
struct UsageView: View {
    @EnvironmentObject var store: UsageStore
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var quickActions: QuickActionsStore
    @EnvironmentObject var vm: NotchViewModel
    @Environment(\.notchPageShown) private var pageShown
    /// 出场动画开关：卡片错落浮入，进度条随后从 0 充能到当前值
    @State private var entrancePlayed = false
    /// 长按拖动换来的顺序（存档）；显示时与设置里勾选的家合并
    @State private var order: [AgentKind] = CardOrderStore.saved(Self.orderKey)
    @StateObject private var reorder = CardReorderModel<AgentKind>()
    private static let orderKey = "quotaCardOrder"

    var body: some View {
        // 只渲染勾选且有额度可查的家；默认按枚举序，用户可长按拖动换位
        let enabled = CardOrderStore.merge(order, visible: AgentKind.allCases.filter {
            $0.supportsQuota && settings.enabledAgents.contains($0)
        })
        let binding = Binding(get: { enabled }, set: { order = $0 })
        Group {
            if enabled.isEmpty {
                emptyState
            } else {
                HStack(spacing: 12) {
                    // 品牌色图标（大梁老师定）：与收起态额度光晕同一套配色语言
                    ForEach(Array(enabled.enumerated()), id: \.element) { i, kind in
                        QuotaCard(title: kind.displayName, polys: kind.polys,
                                  iconColor: kind.tint, quota: store.quota(for: kind),
                                  entrancePlayed: entrancePlayed)
                            // 只淡入、不上浮：进度条出场只保留从左往右充能，去掉跟随卡片的竖直位移
                            .opacity(entrancePlayed ? 1 : 0)
                            .animation(.easeOut(duration: 0.3)
                                .delay(Double(i) * 0.07), value: entrancePlayed)
                            .cardReorder(kind, order: binding, model: reorder, space: "quotaCards") {
                                CardOrderStore.save(Self.orderKey, order: order)
                            }
                    }
                }
                .coordinateSpace(name: "quotaCards")
            }
        }
        .padding(.vertical, ExpandedContentView.pageVInset)
        .padding(.horizontal, ExpandedContentView.pageHInset)   // 左右留白对齐全局基准线
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // 页面常驻：正显示时建好、展开、切进来都刷新（30 秒节流）；
        // 开机预建时不刷，额度扫描不便宜
        .onAppear { if pageShown { store.refresh() } }
        .onChange(of: vm.isExpanded) { _, expanded in
            if expanded, pageShown { store.refresh() }
        }
        .onChange(of: pageShown) { _, shown in
            if shown { store.refresh() }
        }
        .pageEntrance($entrancePlayed)
    }

    /// 一家都没勾：引导去设置勾选，而不是留一页空白
    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "gauge.with.needle")
                .font(.system(size: 26)).foregroundColor(DS.ink4)
            Text("尚未勾选可查额度的 Agent")
                .font(DS.title).foregroundColor(DS.ink2)
            Button {
                settings.pendingSection = SettingsSection.agent.rawValue
                quickActions.openAppSettings()
                vm.collapseNow()   // 收起刘海，别挡住弹出的设置窗口
            } label: {
                Text("打开设置 → Agent")
                    .font(DS.body).foregroundColor(DS.accent)
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// 单个服务的额度卡片
private struct QuotaCard: View {
    let title: String
    let polys: [[CGPoint]]
    let iconColor: Color
    let quota: ServiceQuota?
    var entrancePlayed = true

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                BrandIcon(polys: polys)
                    .foregroundColor(iconColor)
                    .frame(width: 13, height: 13)
                // 标题可截断（"Antigravity" → "Antigra…"），套餐名锁单行整体保留——
                // 卡多变窄时绝不允许套餐名折行（掉字母）
                // 标题与灰色套餐名按文字基线对齐（字号不同，居中会让小字往上飘）
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(title).font(DS.title).foregroundColor(DS.ink1)
                        .lineLimit(1)
                    if let plan = quota?.plan, !plan.isEmpty {
                        Text(plan)
                            .font(DS.secondary).foregroundColor(DS.ink3)
                            .baselineOffset(DS.subtitleBaselineShift(title: title, subtitle: plan))
                            .lineLimit(1).fixedSize()
                    }
                }
                Spacer()
            }
            if let q = quota {
                if let err = q.error {
                    Spacer()
                    Text(err).font(DS.secondary).foregroundColor(DS.ink3)
                        .frame(maxWidth: .infinity, alignment: .center)
                    Spacer()
                } else {
                    if let p = q.primary {
                        WindowRow(label: p.displayName, window: p, prominent: true,
                                  entrancePlayed: entrancePlayed)
                    }
                    if let s = q.secondary {
                        WindowRow(label: s.displayName, window: s, prominent: false,
                                  entrancePlayed: entrancePlayed)
                    }
                    // 只管某个模型的额度（Claude 的 Fable 周额度）：与总额度并排，行首写模型名
                    ForEach(Array(q.scopedWindows.enumerated()), id: \.offset) { _, w in
                        WindowRow(label: w.displayName, window: w, prominent: false,
                                  entrancePlayed: entrancePlayed)
                    }
                    Spacer(minLength: 12)   // 把 Top 5 压到卡片底部（三卡等高，底部自然对齐）
                    // 5 条 + 12 号字（大梁老师定：3 条太少、字太小）
                    if !q.topTasks.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(q.topTasks) { task in
                                HStack(spacing: 6) {
                                    Text(task.name).font(DS.body)
                                        .foregroundColor(DS.ink2).lineLimit(1)
                                    Spacer(minLength: 4)
                                    Text("\(Int(task.percentOfTotal.rounded()))%")
                                        .font(DS.body.monospacedDigit())
                                        .foregroundColor(DS.ink1)
                                }
                            }
                        }
                    }
                }
            } else {
                Spacer()
                ProgressView().controlSize(.small)
                    .frame(maxWidth: .infinity, alignment: .center)
                Spacer()
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: DS.radiusCard, style: .continuous).fill(DS.card))
    }

}

/// 一个限额窗口行：进度条 + 百分比 + 重置倒计时
private struct WindowRow: View {
    let label: String
    let window: QuotaWindow
    let prominent: Bool
    var entrancePlayed = true

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(label).font(DS.secondary)
                    .foregroundColor(DS.ink2)
                Spacer()
                if let pct = window.usedPercent {
                    Text("\(window.isEstimate ? "≈" : "")\(Int(pct.rounded()))%")
                        .font(prominent ? DS.numeral : DS.body.monospacedDigit())
                        .foregroundColor(barColor(pct))
                } else if let t = window.usedTokens {
                    Text(Self.tokenText(t))
                        .font(prominent ? .system(size: 16).monospacedDigit() : DS.body.monospacedDigit())
                        .foregroundColor(DS.ink1)
                }
            }
            if let pct = window.usedPercent {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(DS.raised)
                        // 出场充能：从 0 涨到当前值；数据刷新时 pct 变化不受此动画影响
                        Capsule().fill(barColor(pct))
                            .frame(width: max(3, geo.size.width * min(1, pct / 100)
                                                 * (entrancePlayed ? 1 : 0)))
                            .animation(.easeOut(duration: 0.55).delay(0.18),
                                       value: entrancePlayed)
                    }
                }
                .frame(height: 4)
            }
            if let r = window.resetsAt, r > Date() {
                Text("重置于 \(Self.resetText(r))")
                    .font(DS.secondary).foregroundColor(DS.ink3)
            }
        }
    }

    private func barColor(_ pct: Double) -> Color {
        if pct >= 85 { return Color(hex: "#FF453A") }
        if pct >= 60 { return Color(hex: "#FF9F0A") }
        return DS.accent
    }

    private static func tokenText(_ t: Int) -> String {
        if t >= 1_000_000 { return String(format: "%.1fM tokens", Double(t) / 1_000_000) }
        if t >= 1_000 { return String(format: "%.0fK tokens", Double(t) / 1_000) }
        return "\(t) tokens"
    }

    private static func resetText(_ d: Date) -> String {
        let s = Int(d.timeIntervalSinceNow)
        if s < 3600 { return "\(max(1, s / 60)) 分钟后" }
        if s < 86400 { return "\(s / 3600) 小时 \(s % 3600 / 60) 分后" }
        let f = DateFormatter(); f.dateFormat = "M月d日 HH:mm"; f.locale = Locale(identifier: "zh_CN")
        return f.string(from: d)
    }
}
