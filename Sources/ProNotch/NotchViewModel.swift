import AppKit
import SwiftUI

/// 展开/收起状态机。
/// 架构要点：窗口 frame 固定为展开尺寸、永不变化——位置漂移与"窗口缩放
/// 和内容动画合帧导致斜向展开"在结构上不可能发生。收起时窗口对鼠标完全
/// 隐形（ignoresMouseEvents），悬停检测由全局鼠标监听 + 轮询兜底驱动。
@MainActor
final class NotchViewModel: ObservableObject {
    enum Tab: String, CaseIterable {
        case launcher, chat, usage, agent, widgets

        var title: String {
            switch self {
            case .launcher: return "启动台"
            case .chat: return "闪问"
            case .usage: return "额度"
            case .agent: return "Agent"
            // 与设置侧栏同名（大梁老师定）：同一处功能在两处叫法要一致。
            // 只是悬停气泡的文案，标签本身是纯图标（见 `TabButton`），不影响布局
            case .widgets: return "功能组件"
            }
        }

        /// SF Symbol 名；launcher/chat 实际显示 TabButton 里的自绘图形
        /// （App Store 风三棒 A / AI+小星，大梁老师指定），此处仅兜底
        var icon: String {
            switch self {
            case .launcher: return "square.grid.2x2"
            case .chat: return "bolt"
            case .usage: return "gauge.with.needle"
            case .agent: return "apple.terminal"
            case .widgets: return "square.grid.2x2"   // 四宫格（大梁老师从候选 A 选定）
            }
        }

        /// 历次中文 rawValue 的兼容映射，老用户已保存的拖动顺序不丢
        /// （剪切板页已下线，只保留快捷键触发；老用户存的 clipboard 顺序项会被自动过滤）
        static let legacyNames: [String: Tab] = [
            "启动台": .launcher, "AI 对话": .chat,
        ]
    }

    @Published private(set) var isExpanded = false
    @Published var activeTab: Tab = .launcher

    /// 用户显式锁定：锁上后鼠标离开也不自动收起（面板边缘的锁按钮控制）。
    /// 收起时（collapse）自动复位——锁只对「当前这次展开」有效
    @Published var isPinned = false {
        didSet {
            // 锁上瞬间取消可能已排程的收起，避免刚锁又被收走
            if isPinned { pendingCollapse?.cancel(); pendingCollapse = nil }
        }
    }

    /// 标签顺序（可拖动调整并持久化）；排第一的是每次启动的默认页
    @Published var tabOrder: [Tab] {
        didSet {
            UserDefaults.standard.set(tabOrder.map(\.rawValue), forKey: "tabOrder")
        }
    }

    /// 各家 Agent 勾选快照（与数据层同口径 enabledSet）；由 ProNotchAgentSelectionChanged 驱动刷新，
    /// 唯一用途是推导 visibleTabs——不额外持久化
    @Published private var enabledAgentsSnapshot: Set<AgentKind> = AgentKind.enabledSet()
    /// 组件页是否有可见卡片的快照（内存/天气内部开关任一开）；由 ProNotchWidgetVisibilityChanged 驱动刷新，
    /// 两卡全关 → 组件页跟随隐藏（与额度/Agent 页同一显隐哲学）
    @Published private var widgetsVisibleSnapshot: Bool = SettingsStore.anyWidgetVisible()

    /// 当前应显示的页签（面板跟随内容自动显隐）：顺序沿用 tabOrder，隐藏项就地跳过（不改持久化顺序）
    var visibleTabs: [Tab] {
        Self.visibleTabs(order: tabOrder, enabled: enabledAgentsSnapshot,
                         widgetsVisible: widgetsVisibleSnapshot)
    }

    /// 页签可见性纯函数（可单测）：launcher/chat 常显；组件页要求内存/天气内部开关任一开；
    /// 额度页要求勾选集里有能查额度的家，Agent 页要求有能看本地会话的家。
    /// 当前四家额度与会话都支持 → 勾任意一家两页都在，全不勾才隐；能力判断保留，
    /// 是为将来接入只有部分能力的家（不写死成「勾了就显」）
    nonisolated static func visibleTabs(order: [Tab], enabled: Set<AgentKind>,
                                        widgetsVisible: Bool) -> [Tab] {
        order.filter { tab in
            switch tab {
            case .launcher, .chat: return true
            case .widgets: return widgetsVisible
            case .usage: return enabled.contains { $0.supportsQuota }
            case .agent: return enabled.contains { $0.supportsSessions }
            }
        }
    }

    /// 当前页仍可见就保持，否则落到第一个可见页（launcher 常显，兜底非空）
    nonisolated static func resolvedActive(_ current: Tab, order: [Tab], enabled: Set<AgentKind>,
                                           widgetsVisible: Bool) -> Tab {
        let vis = visibleTabs(order: order, enabled: enabled, widgetsVisible: widgetsVisible)
        return vis.contains(current) ? current : (vis.first ?? .launcher)
    }

    /// 把可见页的新排列写回完整顺序：隐藏页锚定原槽位不动，可见页按新序依次流入可见槽位。
    /// visible 必须是 full 中可见项的一个排列（页签拖拽重排后调用），隐藏页不受拖动影响
    nonisolated static func mergeVisibleOrder(full: [Tab], visible: [Tab]) -> [Tab] {
        let visibleSet = Set(visible)
        var it = visible.makeIterator()
        return full.map { visibleSet.contains($0) ? (it.next() ?? $0) : $0 }
    }

    /// 刘海矩形（全局坐标）
    let notchRect: CGRect
    /// 展开后刘海下方面板的内容尺寸（原 720×340，大梁老师要求整体加大约 1/3）
    let panelSize = CGSize(width: 960, height: 455)
    /// 收起态两侧功能区宽度（单侧），**恒为 `NotchSlot.fixedSideWidth`（56pt），不随选哪个槽位/哪家 Agent 变**
    /// （大梁老师定：图标该规整统一、刘海宽度恒定，绝不能让偏胖的图标去撑宽刘海）。
    /// 由 NotchWindowController 在初始化时写入一次；默认 56 兜底（首版 80 被嫌过宽）。
    @Published var sideSlotWidth: CGFloat = 56
    /// 两侧功能区是否启用（任一侧配了内容即 true，由设置驱动）；
    /// 关闭后收起态退回物理刘海原宽，侧区热区同步失效
    @Published var sideSlotsActive = true
    /// 槽位内容是否收进刘海里面（外接屏假刘海）。
    ///
    /// 物理刘海中间是摄像头，信息只能往两侧加宽放；外接屏的刘海是画出来的，
    /// 中间那块本来空着，内容直接放进去、刘海宽度不变（大梁老师 2026-12-10 定，排法见 `InsideSlotsRow`）。
    /// 由 NotchWindowController 按屏幕有无真实刘海决定，每块屏各自一种形态
    let slotsInside: Bool
    /// 收起态黑形状总宽 = 物理刘海 + 两侧功能区（大梁老师要求收起态更宽）；
    /// 内容收进刘海时恒为刘海本身的宽
    var collapsedShapeWidth: CGFloat {
        notchRect.width + (sideSlotsActive && !slotsInside ? sideSlotWidth * 2 : 0)
    }

    /// 「手上有活没干完」期间为 true，暂停鼠标离开触发的自动收起。
    ///
    /// **判据不能是「输入框有焦点」**。闪问的输入框发完消息还保持聚焦（方便追问），
    /// 焦点一拿到就再没放开——于是这把锁永久挂着，鼠标移开也不收，
    /// 只能按 ESC 或点别处（2026-07-28 大梁老师反馈「刘海不会收回去，都在闪问页」）。
    /// 而 `collapse()` 里的复位（见下）根本轮不到执行：收起本身就被它挡死了，是个死结。
    ///
    /// 各页自己判定「有活没干完」：闪问是「有未发出的草稿」或「AI 正在吐字」，
    /// 启动台是「搜索框里有字」。焦点只是必要条件，不是充分条件
    var keyboardHold = false

    /// 天气预警横幅显示中（收起态）：横幅要接收点击，鼠标落在卡身上时解除窗口的鼠标穿透
    ///（范围见 `grownCardHitRects`）
    var alertBannerVisible = false { didSet { applyGrownCardHitTesting() } }

    /// Agent「任务完成」弹窗显示中（收起态）。与预警各记一个标志而不是共用一个 Bool：
    /// 共用的话，先收的那张会把还挂着的另一张的点击一起关掉
    var agentCardVisible = false { didSet { applyGrownCardHitTesting() } }

    /// 收起态有任意一张大卡在场（两种卡都要接收点击）
    var grownCardVisible: Bool { alertBannerVisible || agentCardVisible }

    /// 当前张开的「任务完成」卡宽（0＝不在场）。两种卡各记自己的宽度，
    /// 而不是共用一个字段：天气预警 8 秒自动收，收的时候若把共用字段清零，
    /// 还挂着的任务完成卡两侧图标就会缩回中间
    @Published var agentCardWidth: CGFloat = 0
    /// 当前张开的天气预警卡宽（0＝不在场）
    @Published var alertCardWidth: CGFloat = 0

    /// 收起态张开的大卡有多宽（0＝没有卡）。两张同时在场时以任务完成卡为准——
    /// 它一直挂着，天气预警只停 8 秒。
    ///
    /// 两侧小图标（左内存右天气）靠它随卡张开一起向外走到卡的两边（大梁老师定：
    /// 「随着刘海的拓展而移动到弹出的两边，而不是保持原来位置不变」）
    var grownCardWidth: CGFloat { agentCardWidth > 0 ? agentCardWidth : alertCardWidth }

    /// 收起态提醒卡的点击范围（全局坐标），只算卡身，不算光晕。
    ///
    /// 窗口一旦解除穿透，**整扇窗连透明处都会接住点击**，并不按像素透明度放行。
    /// 刘海窗口按展开面板定尺寸（约 1088×550pt），此前卡一挂出来就整窗解除穿透，
    /// 屏幕上方正中这一大块点别的 App 全被吞掉，而任务完成卡会一直挂到点它或切回终端为止
    ///（大梁老师 2026-09-22 反馈「弹窗出现时会干扰点击其他软件」；实机在卡外、光晕外、
    /// 窗口内逐点实测全部被吞，收卡后全部恢复）。
    /// 所以只在鼠标落在卡身上时解除穿透，由 `evaluateMouse` 跟着鼠标实时切换
    var grownCardHitRects: [CGRect] {
        var sizes: [CGSize] = []
        if agentCardVisible { sizes.append(NotchGrownCardSize.agent) }
        if alertBannerVisible { sizes.append(NotchGrownCardSize.weather) }
        return sizes.map { Self.grownCardHitRect(notchRect: notchRect, size: $0) }
    }

    /// 一张卡的卡身矩形：顶边贴屏幕顶、居中于刘海，高 = 刘海条 + 伸出的高度。
    /// 上沿再往屏幕外多留 20pt，理由同 `enterRect`（contains 的上界是开区间，鼠标顶到屏幕最顶时落在区外）
    nonisolated static func grownCardHitRect(notchRect: CGRect, size: CGSize) -> CGRect {
        let height = notchRect.height + size.height
        return CGRect(x: notchRect.midX - size.width / 2, y: notchRect.maxY - height,
                      width: size.width, height: height + 20)
    }

    /// 鼠标此刻是否落在某张提醒卡的卡身上
    func mouseOnGrownCard(_ point: CGPoint) -> Bool {
        grownCardHitRects.contains { $0.contains(point) }
    }

    private func applyGrownCardHitTesting() {
        guard !isExpanded else { return }
        let ignore = !mouseOnGrownCard(NSEvent.mouseLocation)
        if panel?.ignoresMouseEvents != ignore { panel?.ignoresMouseEvents = ignore }
    }

    /// 全屏隐藏钩子：返回 true 时整个刘海窗口隐藏（外接屏假刘海会遮挡全屏内容）
    var shouldHideForFullscreen: (() -> Bool)?
    /// 当前是否因全屏而隐藏
    private(set) var hiddenForFullscreen = false
    /// 全屏隐藏期间被程序化展开（截图问 AI）临时召唤现身；收起时重新评估是否恢复隐藏
    private var forcedShowOverFullscreen = false
    /// 空间切换通知 token（进入/退出全屏即切换空间，事件驱动零轮询）
    private var spaceObserver: Any?
    private var settingObserver: Any?
    private var agentSelectionObserver: Any?
    private var widgetVisibilityObserver: Any?

    weak var panel: NSPanel?

    private var monitors: [Any] = []
    /// 触控板横滑累积量（攒够阈值切一格）；鼠标滚轮切换的冷却时间戳
    private var scrollAccumX: CGFloat = 0
    /// 本次触控板横滑手势内是否已切过一格——防止单次滑动连翻多页
    private var tabSwitchedThisGesture = false
    private var lastTabSwitch = Date.distantPast
    private var poller: Timer?
    private var pendingExpand: DispatchWorkItem?
    private var pendingCollapse: DispatchWorkItem?
    /// 调试展开时固定面板，自动收起逻辑暂停
    private var debugPinned = false
    private let expandDelay: TimeInterval = 0.06
    private let collapseDelay: TimeInterval = 0.18
    private let animationDuration: TimeInterval = 0.35

    init(notchRect: CGRect, slotsInside: Bool = false) {
        self.notchRect = notchRect
        self.slotsInside = slotsInside
        // 恢复保存的标签顺序:去重去失效,版本新增的标签追加到末尾——老用户拖好的顺序不因升级重置
        let saved = (UserDefaults.standard.stringArray(forKey: "tabOrder") ?? [])
            .compactMap { Tab(rawValue: $0) ?? Tab.legacyNames[$0] }
        var seen = Set<Tab>()
        var order = saved.filter { seen.insert($0).inserted }
        order.append(contentsOf: Tab.allCases.filter { !seen.contains($0) })
        tabOrder = order
        // 落到第一个可见页：默认页（首位）若因未勾选对应 Agent 而隐藏，不空展示
        activeTab = Self.resolvedActive(order.first ?? .launcher, order: order,
                                        enabled: AgentKind.enabledSet(),
                                        widgetsVisible: SettingsStore.anyWidgetVisible())
    }

    // MARK: - 几何

    /// 展开后黑色形状的整体尺寸（刘海 + 面板）
    var expandedShapeSize: CGSize {
        CGSize(width: max(panelSize.width, notchRect.width),
               height: notchRect.height + panelSize.height)
    }

    /// 窗口固定 frame：按展开尺寸四周留白，顶边贴屏幕顶。
    /// 余量 = 弹跳过冲空间 + 阴影：展开弹跳冲到 +8%（960×0.08 单边 38.4pt）
    /// 再加 14pt 阴影约需 53pt，留 64 保底——余量不足会把过冲峰值裁在窗口边上
    var windowFrame: CGRect {
        let margin: CGFloat = 64
        let width = expandedShapeSize.width + margin * 2
        let height = expandedShapeSize.height + margin
        return CGRect(x: notchRect.midX - width / 2,
                      y: notchRect.maxY - height,
                      width: width,
                      height: height)
    }

    /// 触发区比刘海本身往里收的边距。
    ///
    /// 由来（大梁老师 2026-07-31）：刘海贴着菜单栏，下面常有窗口紧挨着。
    /// 拖窗口、或者去点旁边的菜单栏图标时，鼠标从边上蹭过去就把它带出来了。
    /// 往里收一圈之后，得真的走进去才算数，擦边不再触发。
    ///
    /// 只收左右和下沿，**上沿不收**：上沿就是屏幕顶边，收了的话鼠标顶到头反而落在区外，
    /// 想召唤都召唤不出来。
    ///
    /// 本机实测刘海 185×32pt，收完触发区 161×27pt，仍然好瞄。
    /// 注意这挡的是「擦边」；从一侧横穿到另一侧必然经过中心，收多少都拦不住
    private static let edgeGuardX: CGFloat = 12
    private static let edgeGuardBottom: CGFloat = 5

    /// 收起状态的悬停触发区：刘海矩形四周（除上沿）往里收一圈。
    /// 左右扩到两侧功能区——收起态黑形状加宽后，悬停侧区同样展开
    private var enterRect: CGRect {
        var rect = notchRect
        if sideSlotsActive && !slotsInside {
            rect.origin.x -= sideSlotWidth
            rect.size.width += sideSlotWidth * 2
        }
        // 收边必须放在**最后**：侧区是在物理刘海之外再各加 56pt，
        // 先收后扩等于白收（热区实际有 185+112=297pt 宽，误触多半来自这儿）
        rect = rect.insetBy(dx: Self.edgeGuardX, dy: 0)
        rect.origin.y += Self.edgeGuardBottom
        rect.size.height -= Self.edgeGuardBottom
        // 上边界必须往屏幕外多留一截：CGRect.contains 的上界是开区间（y < maxY 才算在内），
        // 而鼠标滑到屏幕最顶时 y 恰好等于 maxY，落在区外——「滑到刘海最顶反而不弹」就是这个。
        // 这 20pt 全在屏幕外，鼠标够不着，不会扩大实际热区
        rect.size.height += 20
        return rect
    }

    /// 展开状态的停留区（鼠标离开它才收起），四周放宽 8pt
    private var stayRect: CGRect {
        CGRect(x: notchRect.midX - expandedShapeSize.width / 2,
               y: notchRect.maxY - expandedShapeSize.height,
               width: expandedShapeSize.width,
               height: expandedShapeSize.height + 20)
            .insetBy(dx: -8, dy: 0)
    }

    // MARK: - 鼠标检测

    /// 启动全局/本地鼠标监听 + 轮询兜底（监听偶发丢事件时由轮询纠正）
    func startMouseTracking() {
        stopMouseTracking()
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] _ in
            Task { @MainActor [weak self] in self?.evaluateMouse() }
        }) {
            monitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            Task { @MainActor [weak self] in self?.evaluateMouse() }
            return event
        }) {
            monitors.append(local)
        }
        // 面板滚动手势：触控板双指横滑 / Shift+鼠标滚轮 → 左右切模块（需同步决定吞/放，故直接在主线程处理）
        if let scroll = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel, handler: { [weak self] event in
            guard let self else { return event }
            return MainActor.assumeIsolated { self.handleScrollWheel(event) } ? nil : event
        }) {
            monitors.append(scroll)
        }
        poller = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.evaluateMouse()
                self?.tickFullscreenCheck()
            }
        }

        // 全屏隐藏走事件驱动：进入/退出全屏必然切换空间，
        // 只在空间切换时检测一次（再延迟补查一次等过渡动画结束），平时零开销
        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.updateFullscreenHiding()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    Task { @MainActor [weak self] in
                        self?.updateFullscreenHiding()
                    }
                }
            }
        }
        // 设置开关变化时立即生效（否则关掉开关后要等下次切空间才恢复）
        settingObserver = NotificationCenter.default.addObserver(
            forName: .proNotchFullscreenSettingChanged,
            object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.updateFullscreenHiding() }
        }
        // Agent 勾选变化：刷新可见页快照，当前页若被隐藏则落到第一个可见页
        agentSelectionObserver = NotificationCenter.default.addObserver(
            forName: .proNotchAgentSelectionChanged,
            object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.enabledAgentsSnapshot = AgentKind.enabledSet()
                self.activeTab = Self.resolvedActive(self.activeTab, order: self.tabOrder,
                                                     enabled: self.enabledAgentsSnapshot,
                                                     widgetsVisible: self.widgetsVisibleSnapshot)
            }
        }
        // 组件页内部开关变化：刷新组件页可见快照，两卡全关时当前页若停在组件页则落到第一个可见页
        widgetVisibilityObserver = NotificationCenter.default.addObserver(
            forName: .proNotchWidgetVisibilityChanged,
            object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.widgetsVisibleSnapshot = SettingsStore.anyWidgetVisible()
                self.activeTab = Self.resolvedActive(self.activeTab, order: self.tabOrder,
                                                     enabled: self.enabledAgentsSnapshot,
                                                     widgetsVisible: self.widgetsVisibleSnapshot)
            }
        }
        updateFullscreenHiding()
    }

    /// 全屏兜底检测计数：复用 0.2s 鼠标心跳，每 5 拍（约 1 秒）兜底重评一次全屏。
    /// 事件驱动（切空间）会漏掉 Keynote 放映这种「不换空间的覆盖式全屏」，靠这个兜底。
    /// 必须独立于 evaluateMouse 调用——后者在隐藏态会提前 return，无法检测「退出全屏」。
    /// CGWindowList 只读边界、微秒级、无需权限；updateFullscreenHiding 内有状态去重，
    /// 无变化时几乎零开销。
    private var fullscreenTick = 0
    private func tickFullscreenCheck() {
        fullscreenTick += 1
        guard fullscreenTick >= 5 else { return }
        fullscreenTick = 0
        updateFullscreenHiding()
    }

    private func updateFullscreenHiding() {
        // stop() 之后一律不动窗口。切空间监听里那个 0.6s 延迟补查是排队闭包，
        // stop() 摘监听拦不住它——它迟到执行时若撞上「全屏刚结束」，
        // 下面的 orderFrontRegardless 会把**已经 close 的旧刘海窗拉回屏幕**。
        // 显示器变动时系统还会挪它的坐标，于是「屏幕中间莫名其妙多出一个刘海」
        //（大梁老师 2026-08-01 实况，孤儿窗悬在 (320,323)）
        guard !stopped else { return }
        let shouldHide = shouldHideForFullscreen?() == true
        guard shouldHide != hiddenForFullscreen else { return }
        hiddenForFullscreen = shouldHide
        if shouldHide {
            if isExpanded { collapse() }
            panel?.orderOut(nil)
            AppLog.window.info("检测到全屏应用，刘海已隐藏")
        } else {
            panel?.orderFrontRegardless()
            AppLog.window.info("全屏结束，刘海已恢复")
        }
    }

    /// stop() 之后的墓碑标记：任何迟到的异步闭包都不得再碰窗口
    private(set) var stopped = false

    /// 窗口重建/退出前调用，移除监听与定时器
    func stop() {
        stopped = true
        // 切断窗口引用 + 全屏回调：即便还有排队中的闭包迟到执行，
        // 它们手里也已经没有窗口可以复活（第二道保险，第一道是 stopped 闸）
        panel = nil
        shouldHideForFullscreen = nil
        stopMouseTracking()
        if let observer = spaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            spaceObserver = nil
        }
        if let observer = settingObserver {
            NotificationCenter.default.removeObserver(observer)
            settingObserver = nil
        }
        if let observer = agentSelectionObserver {
            NotificationCenter.default.removeObserver(observer)
            agentSelectionObserver = nil
        }
        if let observer = widgetVisibilityObserver {
            NotificationCenter.default.removeObserver(observer)
            widgetVisibilityObserver = nil
        }
        pendingExpand?.cancel()
        pendingExpand = nil
        pendingCollapse?.cancel()
        pendingCollapse = nil
    }

    private func stopMouseTracking() {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors.removeAll()
        poller?.invalidate()
        poller = nil
    }

    private func evaluateMouse() {
        guard !hiddenForFullscreen else { return }
        let location = NSEvent.mouseLocation
        if isExpanded {
            if stayRect.contains(location) {
                pendingCollapse?.cancel()
                pendingCollapse = nil
                // 鼠标真实进入面板，解除调试固定，交还自动收起控制权
                debugPinned = false
            } else if !debugPinned, !isPinned, !keyboardHold, pendingCollapse == nil {
                scheduleCollapse()
            }
        } else {
            // 提醒卡挂着时，跟着鼠标切穿透：进卡身才接点击，离开立刻放行给下面的 App
            if grownCardVisible { applyGrownCardHitTesting() }
            if hoverShouldExpand(at: location) {
                if pendingExpand == nil { scheduleExpand() }
            } else {
                pendingExpand?.cancel()
                pendingExpand = nil
            }
        }
    }

    /// 收起态悬停到这个点该不该展开
    func hoverShouldExpand(at point: CGPoint) -> Bool {
        enterRect.contains(point)
    }

    private func scheduleExpand() {
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.pendingExpand = nil
                // 触发时刻再校验一次，过滤快速划过
                if self.hoverShouldExpand(at: NSEvent.mouseLocation) {
                    self.expand()
                }
            }
        }
        pendingExpand = work
        DispatchQueue.main.asyncAfter(deadline: .now() + expandDelay, execute: work)
    }

    private func scheduleCollapse() {
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.pendingCollapse = nil
                if !self.stayRect.contains(NSEvent.mouseLocation) {
                    self.collapse()
                }
            }
        }
        pendingCollapse = work
        DispatchQueue.main.asyncAfter(deadline: .now() + collapseDelay, execute: work)
    }

    // MARK: - 状态切换

    /// 程序化展开并切到指定页（快捷键呼出闪问、截图问 AI、点天气预警卡等入口）：
    /// 固定住不自动收起，直到鼠标真正进入面板后交还悬停规则；同时让面板成为 key 窗口，
    /// 输入框聚焦即可直接打字。用户显式召唤压过「全屏自动隐藏」：曾因 guard hiddenForFullscreen
    /// 静默放弃，导致在全屏 App 里点「截图问 AI」刘海必不弹。面板本就具备 fullScreenAuxiliary，
    /// 可临时现身盖在全屏空间上；收起时（collapse）重新评估，仍在全屏则恢复隐藏。
    ///
    /// **activeTab 与 isExpanded 必须在同一动画事务里翻**。
    ///
    /// 若像旧写法那样先 `activeTab = tab`（裸事务）再单独展开
    /// （另用 `withAnimation` 翻 isExpanded，另一个事务），SwiftUI 会把两次变更拆到
    /// 不同渲染拍：首呼时目标页因 activeTab 变化先行挂载，而挂载那一拍 isExpanded 仍是
    /// 旧值 false，页面出场动画（由 isExpanded 触发的 `pageEntrance`）读到 false 直接
    /// 不播 → 整页元素停在 opacity 0，只剩空框；得等第二次（activeTab 已是目标页、
    /// 只翻 isExpanded 走稳定路径）才正常。这正是「快捷键首呼闪问没 UI、第二次才有」的根因。
    /// 合进同一 `withAnimation` 后，页面挂载即见 isExpanded=true，出场正常触发。
    func expandProgrammatically(switchingTo tab: Tab) {
        guard !stopped else { return }
        if hiddenForFullscreen {
            hiddenForFullscreen = false
            forcedShowOverFullscreen = true
            panel?.orderFrontRegardless()
        }
        let willExpand = !isExpanded
        if willExpand {
            debugPinned = true
            panel?.ignoresMouseEvents = false
            AppLog.window.info("展开")
        }
        withAnimation(.easeOut(duration: 0.22)) {
            activeTab = tab
            if willExpand { isExpanded = true }
        }
        NSApp.activate(ignoringOtherApps: true)
        panel?.makeKeyAndOrderFront(nil)
    }

    func debugToggle() {
        guard !hiddenForFullscreen else {
            AppLog.window.info("刘海当前因全屏隐藏，忽略展开请求")
            return
        }
        if isExpanded {
            collapse()
        } else {
            debugPinned = true
            expand()
        }
    }

    /// 供面板内操作（如启动应用后）主动收起
    func collapseNow() {
        collapse()
    }

    // MARK: - 模块左右切换（触控板横滑 / Shift+滚轮）

    /// 在 tabOrder 中左右切换当前页，循环。step=+1 下一个（右），-1 上一个（左）
    func switchTab(by step: Int) {
        // 只在可见页之间横滑循环，不会切到被隐藏的页
        let vis = visibleTabs
        guard !vis.isEmpty, let idx = vis.firstIndex(of: activeTab) else { return }
        let n = vis.count
        let target = vis[((idx + step) % n + n) % n]
        guard target != activeTab else { return }
        withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
            activeTab = target
        }
    }

    /// 面板滚动分流：横向手势（触控板双指横滑 / Shift+鼠标滚轮）左右切模块并吞掉事件；
    /// 纵向滚动原样放行给内容页。返回 true = 已消费（吞掉），false = 放行给内容。
    /// 方向若与直觉相反，仅需翻转下方两处 step 的 +1/-1。
    private func handleScrollWheel(_ event: NSEvent) -> Bool {
        guard isExpanded, let panel, event.window === panel else { return false }
        let dx = event.scrollingDeltaX
        let dy = event.scrollingDeltaY
        let shift = event.modifierFlags.contains(.shift)

        if event.hasPreciseScrollingDeltas && !shift {
            // —— 触控板：按手势阶段管控，一次横滑最多切一格 ——
            // 抬手后的惯性事件全部吞掉不切，否则一次滑动会靠惯性连翻好几页
            if event.momentumPhase != [] { return true }
            // 手势开始/结束都复位：保证「一次滑动 = 一格」，且下次还能再切
            if event.phase.contains(.began) || event.phase.contains(.ended) || event.phase.contains(.cancelled) {
                scrollAccumX = 0
                tabSwitchedThisGesture = false
            }
            let horizontal = abs(dx) > abs(dy) * 1.4 && abs(dx) > 2
            guard horizontal || scrollAccumX != 0 else { return false }   // 纵向手势：放行给内容滚动
            if (scrollAccumX > 0) != (dx > 0), dx != 0 { scrollAccumX = 0 }   // 反向清零，避免来回抖动累加
            scrollAccumX += dx
            if !tabSwitchedThisGesture, abs(scrollAccumX) >= 80 {   // 阈值：约需一段明确横滑才切；切完锁死本次手势
                switchTab(by: scrollAccumX < 0 ? 1 : -1)
                tabSwitchedThisGesture = true
            }
            return true   // 横向手势吞掉，不漏给内容
        }

        // —— 鼠标滚轮：仅 Shift+滚轮 切模块，一格一切、带冷却防猛滚跳多格 ——
        guard shift else { scrollAccumX = 0; return false }
        let primary = abs(dx) >= abs(dy) ? dx : dy
        if Date().timeIntervalSince(lastTabSwitch) > 0.2 {
            switchTab(by: primary < 0 ? 1 : -1)
            lastTabSwitch = Date()
        }
        return true
    }

    private func expand() {
        guard !isExpanded else { return }
        AppLog.window.info("展开")
        // 展开期间窗口需要接收点击与悬停
        panel?.ignoresMouseEvents = false
        // 形状只管快速长大到位；弹跳（衰减震荡）由 NotchContainerView 的
        // scale 关键帧负责，两者叠加成一次连续的「冲进来弹三下」
        withAnimation(.easeOut(duration: 0.22)) {
            isExpanded = true
        }
    }

    private func collapse() {
        guard isExpanded else { return }
        AppLog.window.info("收起")
        debugPinned = false
        isPinned = false   // 收起即解锁：下次展开回到默认「自动收起」
        keyboardHold = false
        pendingCollapse?.cancel()
        pendingCollapse = nil
        // 全屏期间被截图问 AI 临时召唤的：收起即重新评估，仍在全屏空间则恢复隐藏
        if forcedShowOverFullscreen {
            forcedShowOverFullscreen = false
            DispatchQueue.main.asyncAfter(deadline: .now() + animationDuration) { [weak self] in
                Task { @MainActor [weak self] in self?.updateFullscreenHiding() }
            }
        }
        // 收起后窗口对鼠标完全隐形，假刘海区域的点击会穿透到下层
        // （提醒卡还挂着且鼠标正落在卡身上时除外，见 grownCardHitRects）
        panel?.ignoresMouseEvents = !mouseOnGrownCard(NSEvent.mouseLocation)
        withAnimation(.spring(response: animationDuration, dampingFraction: 0.9)) {
            isExpanded = false
        }
        // 若面板曾因搜索框成为 key window，收起后快速 orderOut/orderFront
        // 一次，把键盘焦点还给原前台应用（动画结束后执行，避免打断动画）
        DispatchQueue.main.asyncAfter(deadline: .now() + animationDuration + 0.05) { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, !self.isExpanded,
                      let panel = self.panel, panel.isKeyWindow else { return }
                panel.orderOut(nil)
                panel.orderFrontRegardless()
            }
        }
    }
}
