import SwiftUI

/// 刘海收起态的真实预览：只画黑色胶囊本身，两侧槽位按真实样式渲染
///（内存进度条、天气图标加气温、时钟），改左右槽位立刻看到效果。
/// 此前那版是黑条上两个文字下拉，大梁老师觉得太抽象；加过一条假菜单栏当背景，也被他去掉了——不需要背景。
///
/// 内容渲染与 `CollapsedSlotsView` 同一套口径（内存条共用 `MemoryBarSlot`、时钟共用 `clockFont`），只是不依赖 NotchViewModel；
/// 内存用一次性读数，天气取设置窗环境里那份 WeatherStore 的当前值，时钟按所选时区走真实时间
struct NotchPreview: View {
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var weather: WeatherStore
    @StateObject private var memory = MemoryStore()

    /// 与真实收起态同比例：物理刘海 150、单侧槽位 56、高 32
    private let notchWidth: CGFloat = 150
    private let sideWidth: CGFloat = NotchSlot.fixedSideWidth
    private let pillHeight: CGFloat = 32

    /// 正在编辑哪类屏的槽位（与设置页左/右选择行共用）。两类屏都在用时点预览即可切换
    @Binding var editingExternal: Bool

    var body: some View {
        let kinds = NotchGeometry.screenKinds(for: settings.notchScreenMode)
        // 两类屏都在用时两种形态左右并排（大梁老师 2026-12-12：上下排太占地方），各配一行小字，
        // 正在编辑的那块亮、另一块压暗，点哪块就改哪块；只有一类时只画那一种。
        // 窗口太窄放不下并排时退回上下排
        let items = Group {
            if kinds.builtIn {
                selectable(external: false, both: kinds.external != nil) { pill }
            }
            if let size = kinds.external {
                selectable(external: true, both: kinds.builtIn) { insidePill(size) }
            }
        }
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 12) { items }
            VStack(spacing: 12) { items }
        }
        .frame(maxWidth: .infinity)
        .onAppear { memory.refresh() }
    }

    @ViewBuilder
    private func selectable<P: View>(external: Bool, both: Bool, @ViewBuilder pill: () -> P) -> some View {
        if both {
            let on = editingExternal == external
            VStack(spacing: 6) {
                pill()
                Text(external ? "外接屏" : "内置屏")
                    .font(.system(size: 11, weight: on ? .medium : .regular))
                    .foregroundColor(on ? .primary : .secondary)
            }
            .opacity(on ? 1 : 0.45)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .onTapGesture { editingExternal = external }
        } else {
            pill()
        }
    }

    /// 外接屏假刘海：内容收进刘海里、宽度不变（与真实刘海共用 `InsideSlotsRow` 排法）
    private func insidePill(_ size: CGSize) -> some View {
        let s = settings.slots(inside: true)
        return InsideSlotsRow(left: s.left, right: s.right, size: size) { slot($0) }
            .background(UnevenRoundedRectangle(bottomLeadingRadius: 10, bottomTrailingRadius: 10, style: .continuous)
                .fill(Color.black))
    }

    /// 内置屏黑色胶囊：两侧都关时只有物理刘海那么宽；任一侧开启即两侧对称加宽（与真实一致）
    private var pill: some View {
        let active = settings.sideSlotsActive(inside: false)
        return HStack(spacing: 0) {
            if active {
                slot(settings.leftSlot)
                    .frame(width: sideWidth, alignment: .center)
                    .padding(.trailing, NotchSlot.leadingPad)
            }
            Color.clear.frame(width: notchWidth)
            if active {
                slot(settings.rightSlot)
                    .padding(.leading, NotchSlot.leadingPad)
                    .frame(width: sideWidth, alignment: .leading)
            }
        }
        .frame(height: pillHeight)
        .background(UnevenRoundedRectangle(bottomLeadingRadius: 12, bottomTrailingRadius: 12, style: .continuous)
            .fill(Color.black))
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: active)
    }

    @ViewBuilder private func slot(_ s: NotchSlot) -> some View {
        switch s {
        case .none: Color.clear
        case .memory: memorySlot
        case .weather: weatherSlot
        case .clock: clockSlot
        }
    }

    private var memorySlot: some View { MemoryBarSlot(snapshot: memory.snapshot) }

    private var clockSlot: some View {
        TimelineView(.everyMinute) { ctx in
            Text(ClockFormatter.text(for: ctx.date, zone: settings.clockZone.timeZone))
                .font(NotchSlot.clockFont)
                .foregroundColor(.white.opacity(0.92))
                .frame(width: NotchSlot.clockWidth)
        }
    }

    private var weatherSlot: some View {
        HStack(spacing: 4) {
            if let w = weather.now {
                Image(systemName: w.symbol).symbolRenderingMode(.multicolor).font(.system(size: 11))
                Text("\(Int(w.temperature.rounded()))°")
                    .font(.system(size: 12.5, weight: .medium).monospacedDigit())
                    .foregroundColor(.white.opacity(0.9))
            } else {
                Image(systemName: "cloud").font(.system(size: 11)).foregroundColor(.white.opacity(0.35))
                Text("--").font(.system(size: 12.5, weight: .medium).monospacedDigit())
                    .foregroundColor(.white.opacity(0.35))
            }
        }
    }
}
