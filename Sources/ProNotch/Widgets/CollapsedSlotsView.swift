import SwiftUI

/// 收起态功能区可选内容（大梁老师定的自由功能区，新组件在此扩展）
enum NotchSlot: String, CaseIterable {
    // Claude Code / Codex 两家的精灵槽位（agentClaude / agentCodex）已于 2026-09-22 去掉
    //（大梁老师定：刘海里的运行状态显示直接去掉）。老存值解析不到会回落到默认槽位
    case none, memory, weather, clock

    var title: String {
        switch self {
        case .none: return "关闭"
        case .memory: return "内存"
        case .weather: return "天气"
        case .clock: return "时间"
        }
    }

    /// 收起态黑 pill 的圆角把**直壁**从名义边缘往里收这么多（= `RevealNotchShape` 收起态 `topRadius`）。
    ///
    /// 关键坑：右槽内容靠左对齐、指示灯贴在最外侧，而黑 pill 的竖直壁在 `maxX - topRadius` 处，
    /// 不在名义边缘。侧宽若不把这一截让开，灯会被直壁裁掉一半——就是大梁老师报的「小黄点出去了」。
    static let cornerInset: CGFloat = 6
    /// 精灵贴向摄像头一侧的内边距（`slotsBody` 右槽 `.padding(.leading:)` 用同一值，避免两处漂移）
    static let leadingPad: CGFloat = 4
    /// 指示灯到直壁之间的可见留白：在 `cornerInset` 之外再留这么多，灯才明显「落在黑条里」而不贴边
    static let dotEdgeGap: CGFloat = 4

    /// 收起态黑 pill 的**单侧固定宽度——恒定不变，不随选了哪个槽位、哪家 Agent 而变**（大梁老师定：
    /// 图标该规整统一、刘海宽度恒定，绝不能让某个偏胖的图标去撑宽刘海）。
    /// 取值 = 最宽内容（天气 100%/-12° 极值）所需宽；其余窄内容在这个固定框内靠摄像头侧留白，
    /// 外侧自然让开圆角直壁与可见留白，指示灯稳稳落在黑条里。左右两侧同取此值，pill 恒对称。
    static let fixedSideWidth: CGFloat = 56

    /// 时钟内容宽。13pt 半粗等宽数字下「08:02」实测 38.9pt（NSFont 量的），取 40 留余量
    static let clockWidth: CGFloat = 40
    /// 时钟字体（收起态与设置页预览共用）。2026-12-11 随 C 方案由 medium 改半粗，与内存、温度数字同一字重
    static let clockFont = Font.system(size: 13, weight: .semibold, design: .rounded).monospacedDigit()

    /// 该槽位内容**自身**所需宽度（内容 + 摄像头侧内边距 + 让开圆角直壁 `cornerInset` + 可见留白 `dotEdgeGap`）。
    /// 不参与布局——布局一律用 `fixedSideWidth`；仅供自检：必须 ≤ `fixedSideWidth`，
    /// 否则内容会顶出直壁被裁（尤其右槽最外侧的指示灯）。
    var neededWidth: CGFloat {
        let trailingAir = Self.cornerInset + Self.dotEdgeGap   // 让开圆角直壁 + 可见留白
        switch self {
        case .none: return 0
        case .memory: return MemoryBarSlot.width + Self.leadingPad + trailingAir
        case .weather: return Self.fixedSideWidth                     // 最宽内容，正好等于固定框
        // 13pt 等宽数字下「08:02」实测 38.9pt（NSFont 量的，别凭字符数估——
        // 我按 5×7 估了 36，差 1.3pt 就把时间折成了两行，离屏渲染当场看见）。
        // 取 40 留出余量，仍在固定框可用宽 42 之内
        case .clock: return Self.clockWidth + Self.leadingPad + trailingAir
        }
    }
}

/// 量出内容的真实宽度回写给外面（`background` 里的 GeometryReader 不参与布局，
/// 不会反过来撑大内容）。回写放在 onAppear/onChange 里而不是 body 中：
/// 布局途中改 @State 会触发 SwiftUI 的告警
private struct SlotWidthReader: ViewModifier {
    @Binding var width: CGFloat

    func body(content: Content) -> some View {
        content.background(
            GeometryReader { geo in
                Color.clear
                    .onAppear { width = geo.size.width }
                    .onChange(of: geo.size.width) { _, new in width = new }
            })
    }
}

/// 收起态刘海两侧功能区：左右各一个可配置 slot（默认左内存右天气，
/// 设置页可换/可关）。展开时由容器整体淡出
struct CollapsedSlotsView: View {
    @EnvironmentObject var vm: NotchViewModel
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var memory: MemoryStore
    @EnvironmentObject var weather: WeatherStore
    /// 收起态低频心跳：10 秒刷内存（微秒级 syscall）；天气走 store 内置 15 分钟节流
    private let ticker = Timer.publish(every: 10, on: .main, in: .common).autoconnect()
    /// 时钟当前时刻。由既有的 10 秒心跳推进——分钟级显示，10 秒粒度绰绰有余，
    /// 不为它单开一个每秒定时器（收起态要安静）
    @State private var now = Date()
    /// 两侧内容的真实宽度（见 `outwardGap`）
    @State private var leftContentWidth: CGFloat = 0
    @State private var rightContentWidth: CGFloat = 0

    var body: some View {
        // 两侧都关时整个视图不上树：10 秒心跳的订阅一并拆除，不再空转（真停机）
        if settings.sideSlotsActive(inside: vm.slotsInside) {
            Group {
                if vm.slotsInside { insideBody } else { slotsBody }
            }
            .onAppear {
                now = Date()
                refreshActive()
            }
            .onReceive(ticker) { _ in
                guard !vm.isExpanded else { return }
                // 时钟每拍都推：展开时不推也没事，收起那一刻 onAppear 会补齐
                now = Date()
                refreshActive()
            }
        }
    }

    /// 外接屏假刘海：内容收进刘海里面，刘海宽度不变（大梁老师 2026-12-10 定，排法见 `InsideSlotsRow`）。
    /// 大卡张开时原地不动——物理刘海上外移是为了让开摄像头，假刘海中间没东西要让
    private var insideBody: some View {
        let s = settings.slots(inside: true)
        return InsideSlotsRow(left: s.left, right: s.right, size: vm.notchRect.size) { slotContent($0) }
    }

    /// 两个 slot 分居的跨度。
    ///
    /// 收起态 = 黑条宽（中间那段正好等于物理刘海，摄像头区不放东西）；
    /// 有大卡张开时 = 卡宽减去卡的四边留白，两侧图标随卡一起向外走、停在卡内容的左右边线上
    /// （大梁老师定：「随着刘海的拓展而移动到弹出的两边，而不是保持原来位置不变」）。
    ///
    /// 只改这一个宽度、让中间的 Spacer 吃掉增量：全程是可插值的数值动画，
    /// 与卡的揭示动画同一条事务。改 alignment 或换 padding 那种写法 SwiftUI 不插值，
    /// 图标会「跳」一下而不是走过去
    private var slotsSpan: CGFloat {
        guard vm.grownCardWidth > 0 else { return vm.collapsedShapeWidth }
        return max(vm.collapsedShapeWidth,
                   vm.grownCardWidth - NotchGrownCardMetrics.horizontalInset * 2)
    }

    /// 固定框（56pt）里内容与外侧之间的那段空隙。大卡张开时把它让出去，
    /// 图标才真正贴在卡内容的边线上、与下方整宽按钮行左右对齐；收起态一律 0，维持原样。
    ///
    /// 宽度是量出来的而不是查表算的：气温位数（`-12°`/`8°`）和精灵图各不相同，
    /// 写死常量会让两侧一边贴齐、另一边差着几 pt——大梁老师一眼就能看出不对称。
    /// 让位靠 padding 而不是切换 alignment：padding 是可插值的，切 alignment 会让图标瞬跳
    private func outwardGap(_ contentWidth: CGFloat) -> CGFloat {
        guard vm.grownCardWidth > 0, contentWidth > 0 else { return 0 }
        return max(0, vm.sideSlotWidth - contentWidth)
    }

    private var slotsBody: some View {
        HStack(spacing: 0) {
            slotContent(settings.leftSlot)
                .modifier(SlotWidthReader(width: $leftContentWidth))
                // 让出右侧空隙 = 把内容顶到框的左边（框内居中，加满这段就正好贴左）
                .padding(.trailing, outwardGap(leftContentWidth))
                .frame(width: vm.sideSlotWidth)
                .frame(maxHeight: .infinity)
            Spacer(minLength: 0)   // 收起态这段正好是物理刘海（摄像头）区；卡张开时它被拉长
            slotContent(settings.rightSlot)
                .modifier(SlotWidthReader(width: $rightContentWidth))
                // 收起态贴向刘海（大梁老师定）；大卡张开时改为让出左侧空隙、贴到卡的右边线
                .padding(.leading, vm.grownCardWidth > 0
                         ? outwardGap(rightContentWidth) : NotchSlot.leadingPad)
                .frame(width: vm.sideSlotWidth, alignment: .leading)
                .frame(maxHeight: .infinity)
        }
        .frame(width: slotsSpan, height: vm.notchRect.height)
    }

    /// 只刷新被启用的数据源（天气关掉就不触发定位/联网）
    private func refreshActive() {
        let own = settings.slots(inside: vm.slotsInside)
        let slots = [own.left, own.right]
        if slots.contains(.memory) { memory.refresh() }
        if slots.contains(.weather) { weather.refresh() }
    }

    @ViewBuilder
    private func slotContent(_ slot: NotchSlot) -> some View {
        switch slot {
        case .none: Color.clear
        case .memory: memorySlot
        case .weather: weatherSlot
        case .clock: clockSlot
        }
    }

    private var memorySlot: some View { MemoryBarSlot(snapshot: memory.snapshot) }

    /// 侧栏时钟（大梁老师 2026-08-04）：只显 `HH:mm`，时区在设置里选。
    ///
    /// 不显时区缩写是他拍板的——单侧仅 56pt，加缩写就得压字号。
    /// 等宽数字（`.monospacedDigit`）：不加的话分钟从 1 跳到 11 整串会左右抖
    private var clockSlot: some View {
        Text(ClockFormatter.text(for: now, zone: settings.clockZone.timeZone))
            .font(NotchSlot.clockFont)
            .foregroundColor(.white.opacity(0.92))
            .frame(width: NotchSlot.clockWidth)
    }

    /// 天气图标 + 当前气温；未定位/未授权时安静显示占位。
    /// 有恶劣天气预警时联动换脸（大梁老师定）：图标换成来袭的恶劣天气、气温描橙——
    /// 大卡缩回后刘海仍持续报警，直到事件出窗随扫描自动还原
    private var weatherSlot: some View {
        HStack(spacing: 4) {
            if let s = weather.upcomingSevere {
                Image(systemName: s.symbol)
                    .symbolRenderingMode(.multicolor)
                    .font(.system(size: 11))
                Text(weather.now.map { "\(Int($0.temperature.rounded()))°" } ?? "--")
                    .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                    .foregroundColor(Color(hex: "#FF9F0A"))
            } else if let w = weather.now {
                Image(systemName: w.symbol)
                    .symbolRenderingMode(.multicolor)
                    .font(.system(size: 11))
                Text("\(Int(w.temperature.rounded()))°")
                    .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                    .foregroundColor(.white.opacity(0.9))
            } else {
                Image(systemName: "cloud")
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.35))
                Text("--")
                    .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                    .foregroundColor(.white.opacity(0.35))
            }
        }
    }
}

/// 外接屏假刘海里的槽位排法（真实刘海与设置页预览共用，改排法只改这一处）。
///
/// 方案 D（大梁老师 2026-12-10 定）：左槽贴左、右槽贴右，离两侧壁等距；
/// 两侧都开时一粒淡点分隔，**压在刘海正中**——用 ZStack 叠而不是 HStack 里夹两个 Spacer，
/// 后者把剩余空间平分给两个 Spacer，内存（39pt）与天气（约 45pt）宽度不同，点会偏离中线。
/// 只开一侧时内容居中
struct InsideSlotsRow<Content: View>: View {
    let left: NotchSlot
    let right: NotchSlot
    let size: CGSize
    @ViewBuilder let content: (NotchSlot) -> Content

    /// 内容到刘海左右边缘的距离：让开顶角直壁（cornerInset 6）后再留 9pt
    static var edgeInset: CGFloat { NotchSlot.cornerInset + 9 }

    var body: some View {
        Group {
            if left != .none && right != .none {
                ZStack {
                    Circle().fill(Color.white.opacity(0.22)).frame(width: 3, height: 3)
                    HStack(spacing: 0) {
                        content(left)
                        Spacer(minLength: 0)
                        content(right)
                    }
                    .padding(.horizontal, Self.edgeInset)
                }
            } else if left != .none {
                content(left)
            } else if right != .none {
                content(right)
            }
        }
        .frame(width: size.width, height: size.height)
    }
}

/// 内存槽位：细进度条 + 占用数字（大梁老师 2026-12-11 选 C 方案，替换原来的圆环）。
/// 条色随占用压力变（60 橙、85 红），数字恒白。收起态与设置页预览共用这一个视图。
///
/// 数字框定宽 17pt：12pt 半粗等宽下两位数实测 16.2pt，「100」要 24.4pt，
/// 靠 `minimumScaleFactor` 缩进框里——否则整体 18+4+24.4 = 46pt，超出右槽可用的 42pt、顶到圆角直壁。
/// 定宽还有一层好处：数字位数变化时进度条不会左右挪
struct MemoryBarSlot: View {
    let snapshot: MemorySnapshot?

    static let barWidth: CGFloat = 18
    static let numberWidth: CGFloat = 17
    static let spacing: CGFloat = 4
    static var width: CGFloat { barWidth + spacing + numberWidth }

    var body: some View {
        HStack(spacing: Self.spacing) {
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.18))
                if let s = snapshot {
                    Capsule().fill(s.loadColor)
                        .frame(width: Self.barWidth * min(1, max(0, s.usedPercent / 100)))
                }
            }
            .frame(width: Self.barWidth, height: 5)
            Text(snapshot.map { "\(Int($0.usedPercent.rounded()))" } ?? "--")
                .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundColor(.white.opacity(snapshot == nil ? 0.35 : 0.92))
                .lineLimit(1)
                .minimumScaleFactor(0.65)
                .frame(width: Self.numberWidth, alignment: .leading)
        }
    }
}
