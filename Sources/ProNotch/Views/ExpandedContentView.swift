import SwiftUI

/// 展开后的面板内容：顶部一排 = 页签（刘海左）+ 全局工具（刘海右），下方为功能页
struct ExpandedContentView: View {
    @EnvironmentObject var vm: NotchViewModel
    @EnvironmentObject var launcherStore: LauncherStore
    @EnvironmentObject var quickActions: QuickActionsStore

    @State private var draggedTab: NotchViewModel.Tab?
    @State private var tabDragOffset: CGSize = .zero

    /// 选中胶囊的共享几何：切标签时从旧按钮滑到新按钮，而非两处各自跳变
    @Namespace private var tabIndicatorNS
    /// 实际渲染的页。所有切换入口（点击/横滑/程序化）都改 activeTab，
    /// 由 onChange 统一包 withAnimation 更新它——胶囊滑动、页面过渡一处驱动
    @State private var displayedTab: NotchViewModel.Tab?
    /// 已建好的页。四页建好后都常驻不销毁（2026-12-12 大梁老师反馈切页卡）：
    /// 切页重建实测启动台 46–182ms、组件 36–73ms、闪问约 245ms，
    /// 常驻后切页只改透明度和位移
    @State private var mountedTabs: Set<NotchViewModel.Tab> = []
    /// 各页藏起时停在哪一侧：新页从切换方向滑入，旧页往反方向滑出（28pt 轻位移）
    @State private var pageDX: [NotchViewModel.Tab: CGFloat] = [:]

    private var shownTab: NotchViewModel.Tab { displayedTab ?? vm.activeTab }

    /// 各功能页内容的左右视觉留白：在面板外层 20pt 之上再补此值，
    /// 使页内容左缘对齐启动台网格图标视觉左缘（43，大梁老师定的全局基准线），
    /// 右缘同步收进、左右对称（960−43=917）
    static let pageHInset: CGFloat = 23
    /// 各功能页内容的上下留白：四页同一条上边线、同一条下边线，切页时内容区不忽高忽低
    static let pageVInset: CGFloat = 14
    /// 顶行/标签行的行内边距（离屏渲染实测校准）：负 padding 胶囊按钮的可见胶囊
    /// 比布局框每边多凸 3pt，leading 26 恰好让首颗胶囊左缘压在 43 基准线上；
    /// 行尾是普通胶囊（深浅色切换等），trailing 23 让其右缘压在 917 对称线上
    private let rowLeading: CGFloat = 26
    private let rowTrailing: CGFloat = 23

    var body: some View {
        VStack(spacing: 10) {
            // 唯一一排（2026-12-12 两排合一，大梁老师定）：中间给真实刘海让位。
            // 左侧 = 页签（导航，最常用，贴左基准线）；右侧 = 同尺寸图标（防休眠 / 净屏 / 设置 / 深浅色）。
            // 各页自己的控件不再占顶排：启动台打字即搜（关键词显示在页内），
            // 闪问的模型切换在输入框里，额度 / 组件页自动刷新
            HStack(spacing: 0) {
                HStack(spacing: 14) {
                    // 标签拖动换位：与启动台置顶图标同款自绘手势重排（大梁老师点名去虚影），
                    // 顺序持久化由 tabOrder didSet 承接
                    ForEach(vm.visibleTabs, id: \.self) { tab in
                        DraggableTabCell(tab: tab, isActive: shownTab == tab, ns: tabIndicatorNS,
                                         dragging: $draggedTab, dragOffset: $tabDragOffset)
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity)

                Color.clear.frame(width: vm.notchRect.width + 24)

                HStack(spacing: 14) {
                    Spacer(minLength: 0)
                    // 防休眠（状态类开关）：显示器图标（大梁老师选定），恒定字形、开启态强调色区分
                    StripToggle(icon: "display",
                                active: quickActions.caffeinateActive,
                                help: quickActions.caffeinateActive
                                    ? "防休眠已开启（点击关闭）"
                                    : "防止闲置熄屏与休眠；合盖休眠是系统强制行为，"
                                      + "合盖不睡需接电源 + 外接屏（系统合盖模式）") {
                        quickActions.toggleCaffeinate()
                    }
                    .notchTip(quickActions.caffeinateActive ? "防休眠 · 已开启" : "防休眠")
                    // 净屏开关：一键隐藏/恢复桌面全部图标
                    StripToggle(icon: "rectangle.dashed",
                                active: quickActions.desktopIconsHidden,
                                help: quickActions.desktopIconsHidden
                                    ? "桌面图标已隐藏（点击恢复显示）"
                                    : "净屏：隐藏桌面全部图标，屏幕彻底干净；已打开的访达窗口会关闭") {
                        quickActions.toggleDesktopIcons()
                    }
                    .notchTip(quickActions.desktopIconsHidden ? "净屏 · 已开启" : "净屏（隐藏桌面图标）")
                    // 设置入口：实心齿轮（大梁老师从候选 A 选定）
                    StripButton(icon: "gearshape.fill",
                                help: "打开 ProNotch 设置") {
                        quickActions.openAppSettings()
                        vm.collapseNow()
                    }
                    .notchTip("打开设置")
                    // 深浅色：单个图标，收在最右
                    AppearanceToggle()
                        .notchTip("系统颜色切换")
                }
                .frame(maxWidth: .infinity)
            }
            .frame(height: vm.notchRect.height)
            .padding(.leading, rowLeading)
            .padding(.trailing, rowTrailing)
            .zIndex(1)   // 抬高：页签与按钮的悬停气泡往下弹进内容区，不抬会被内容页盖住

            // 四页叠在一起常驻，过渡期间新旧两页共存：新页滑入淡入，旧页滑出淡出
            ZStack {
                ForEach(NotchViewModel.Tab.allCases, id: \.self) { tab in
                    if mountedTabs.contains(tab) || shownTab == tab {
                        let shown = shownTab == tab
                        page(tab)
                            .environment(\.notchPageShown, shown)
                            .opacity(shown ? 1 : 0)
                            .offset(x: shown ? 0 : pageDX[tab, default: 28])
                            // 藏起时不接点击、读屏也跳过（闪问的文字视图是 AppKit 的，靠这层拦住）
                            .allowsHitTesting(shown)
                            .accessibilityHidden(!shown)
                            .onAppear { mountedTabs.insert(tab) }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 16)
        .onChange(of: vm.activeTab) { old, new in
            let oi = vm.visibleTabs.firstIndex(of: old) ?? 0
            let ni = vm.visibleTabs.firstIndex(of: new) ?? 0
            let dx: CGFloat = ni >= oi ? 28 : -28
            // 新页先瞬移到入场一侧，再随切页动画滑到位；旧页往反方向滑出
            var t = Transaction()
            t.disablesAnimations = true
            withTransaction(t) { pageDX[new] = dx }
            withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) {
                displayedTab = new
                pageDX[old] = -dx
            }
        }
        // 内容常驻后 onAppear/onDisappear 只触发一次，面板级事件改挂展开状态：
        // 展开时重扫应用列表（新装 App 才能及时出现），收起时清空搜索词
        .onChange(of: vm.isExpanded) { _, expanded in
            if expanded {
                launcherStore.refreshIfNeeded()
            } else {
                launcherStore.searchText = ""
                mountAll()   // 收起时没人看，顺手把还没建的页建好
            }
        }
        // 本视图开机即常驻（见 NotchContainerView）：开机 2 秒后趁刘海收着，
        // 把其余几页预先建好，第一次切过去也不用现建
        .task {
            try? await Task.sleep(for: .seconds(2))
            if !vm.isExpanded { mountAll() }
        }
    }

    @ViewBuilder
    private func page(_ tab: NotchViewModel.Tab) -> some View {
        switch tab {
        case .launcher: LauncherView()
        case .chat: ChatView()
        case .usage: UsageView()
        case .widgets: WidgetsView()
        }
    }

    private func mountAll() {
        mountedTabs.formUnion(vm.visibleTabs)
    }
}

/// 模型面板入口：输入框里的模型胶囊，点开是「按服务商分组的模型 + 思考强度」一块面板。
/// 刘海与独立窗口共用这一份（大梁老师 2026-12-12 定：深度思考收进模型面板）
struct ModelSwitcher: View {
    /// 面板与胶囊右缘对齐（刘海输入框里胶囊在右侧）；否则左缘对齐（独立窗口在左下角）
    var alignTrailing = false
    /// 是否响应 ⌘K 呼出：只给独立窗口那份，两份都听的话一次 ⌘K 会同时弹两个面板
    var handlesShortcut = false

    @EnvironmentObject var chatStore: ChatStore
    @EnvironmentObject var vm: NotchViewModel
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var quickActions: QuickActionsStore
    /// 离屏核对用：`-snapshotPanel -openModelPanel` 渲染时面板直接展开
    @State private var showList = CommandLine.arguments.contains("-openModelPanel")
    @State private var hovering = false

    private static let chipHeight: CGFloat = 28
    private static let panelWidth: CGFloat = 240
    /// 面板底色：比输入框亮一档的不透明灰（半透明会让背后的文字透上来压住菜单）
    static let panelFill = Color(white: 0.2)

    /// 胶囊上的字：模型名，思考开着时带上档位（「V4 Pro · 中」），不点开也知道现在怎么答
    private var chipTitle: String {
        let name = chatStore.model.isEmpty ? "选择模型" : ModelDisplayName.of(chatStore.model)
        return chatStore.thinkingEnabled ? "\(name) · \(chatStore.thinkingLevel.title)" : name
    }

    var body: some View {
        Button {
            withAnimation(.easeOut(duration: 0.12)) { showList.toggle() }
            // 首次点开还没有列表就现拉一次（结果持久化，之后秒开）；当前套没 Key 就别白拉
            if chatStore.isConfigured, chatStore.availableModels.isEmpty { chatStore.fetchModels() }
        } label: {
            HStack(spacing: 4) {
                Text(chipTitle)
                    .font(DS.body)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9))
                    .rotationEffect(.degrees(showList ? 180 : 0))
            }
            // 静态次级色，悬停或展开才提亮
            .foregroundColor(.white.opacity(hovering || showList ? 0.92 : 0.6))
            .padding(.horizontal, 8)
            .frame(height: Self.chipHeight)
            .background(Capsule().fill(Color.white.opacity(showList ? 0.1 : (hovering ? 0.07 : 0))))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("切换模型与思考强度")
        // 面板一律往上弹（胶囊都在输入框里，下面没地方）
        .overlay(alignment: alignTrailing ? .bottomTrailing : .bottomLeading) {
            if showList {
                panel
                    .offset(y: -(Self.chipHeight + 6))
                    .transition(.opacity.combined(with: .offset(y: 4)))
            }
        }
        // ⌘K 呼出（任务书 §11）
        .onChange(of: chatStore.openModelPickerTick) { _, _ in
            guard handlesShortcut else { return }
            withAnimation(.easeOut(duration: 0.12)) { showList = true }
            if chatStore.isConfigured, chatStore.availableModels.isEmpty { chatStore.fetchModels() }
        }
        // 内容常驻不销毁：刘海收起时手动合上，避免下次展开还挂着面板
        .onChange(of: vm.isExpanded) { _, expanded in
            if !expanded { showList = false }
        }
    }

    /// 某家服务商在面板里列哪些模型：当前那家用实时列表（含刚拉回的），别家用存下的
    private func models(of p: APIProvider) -> [String] {
        p.id == chatStore.currentProviderID ? chatStore.switcherModels : ChatStore.models(of: p)
    }

    private static func rowID(_ provider: UUID, _ model: String) -> String { "\(provider)|\(model)" }

    private var panel: some View {
        // 每家的模型列表只算一次（一次 body 里要用好几回）
        let groups = chatStore.providers.compactMap { p -> (APIProvider, [String])? in
            let list = models(of: p)
            return list.isEmpty ? nil : (p, list)
        }
        let fetching = chatStore.fetchingModels && chatStore.availableModels.isEmpty
        // 列表高度按行数算出来，不让 ScrollView 去问内容理想高度：
        // 懒加载列表一被问理想高度就得把几百行全建出来，懒就白做了
        let rowCount = groups.reduce(0) { $0 + $1.1.count }
        let listHeight = min(220, CGFloat(max(groups.count, 1)) * PanelHeader.height
                                  + CGFloat(rowCount) * ModelRow.height)
        return VStack(alignment: .leading, spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView(showsIndicators: false) {
                    // 懒加载（2026-12-12）：三家服务商合计三百多个模型，
                    // 原先一打开就全建出来，点一下胶囊要卡三百毫秒
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if groups.isEmpty {
                            PanelHeader(fetching ? "正在获取模型…" : "还没有可用的模型")
                        }
                        ForEach(groups, id: \.0.id) { p, list in
                            PanelHeader(p.name.isEmpty ? "未命名" : p.name)
                            ForEach(list, id: \.self) { m in
                                ModelRow(name: ModelDisplayName.of(m),
                                         selected: p.id == chatStore.currentProviderID && m == chatStore.model) {
                                    chatStore.useModel(providerID: p.id, model: m)
                                    withAnimation(.easeIn(duration: 0.1)) { showList = false }
                                }
                                .id(Self.rowID(p.id, m))
                            }
                        }
                    }
                }
                .frame(height: listHeight)
                // 打开就把当前模型滚到眼前：服务商多了，当前那个常在列表下半截
                .onAppear {
                    proxy.scrollTo(Self.rowID(chatStore.currentProviderID, chatStore.model), anchor: .center)
                }
            }

            PanelHeader("思考")
            ThinkingLevelPicker(level: $chatStore.thinkingLevel)
                .padding(.horizontal, 8)
                .padding(.bottom, 4)

            ManageProvidersRow {
                settings.pendingSection = SettingsSection.ai.rawValue
                quickActions.openAppSettings()
                vm.collapseNow()   // 收起刘海，别挡住弹出的设置窗口
                showList = false
            }
        }
        .padding(6)
        .frame(width: Self.panelWidth)
        // 投影挂在底板形状上，不挂整块内容：挂在内容上要先把几十行文字离屏画一遍
        // 才能算出影子形状，实测点开面板多花约 240ms（2026-12-12）
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Self.panelFill)
            .shadow(color: .black.opacity(0.45), radius: 12, y: -2))
    }
}

/// 面板里的小节名（服务商名 / 思考）
private struct PanelHeader: View {
    /// 固定高度：模型列表的总高要按行数算（见 ModelSwitcher.panel）
    static let height: CGFloat = 26
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .font(DS.secondary)
            .foregroundColor(DS.ink3)
            .padding(.horizontal, 8)
            .padding(.top, 8).padding(.bottom, 4)
            .frame(maxWidth: .infinity, minHeight: Self.height, maxHeight: Self.height,
                   alignment: .bottomLeading)
    }
}

/// 一行模型：选中靠底色深浅，不加对勾
private struct ModelRow: View {
    static let height: CGFloat = 26
    let name: String
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(name)
                .font(DS.body)
                .foregroundColor(.white.opacity(selected ? 0.95 : 0.75))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8)
                .frame(height: Self.height)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.white.opacity(selected ? 0.12 : (hovering ? 0.06 : 0))))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// 思考强度四档：关 / 低 / 中 / 高。所有模型共用，模型不认的档位就不起作用
struct ThinkingLevelPicker: View {
    @Binding var level: ThinkingLevel
    @Namespace private var ns

    var body: some View {
        HStack(spacing: 0) {
            ForEach(ThinkingLevel.allCases, id: \.self) { l in
                Button {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) { level = l }
                } label: {
                    Text(l.title)
                        .font(DS.secondary)
                        .foregroundColor(.white.opacity(level == l ? 0.95 : 0.55))
                        .frame(maxWidth: .infinity)
                        .frame(height: 24)
                        .background {
                            if level == l {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(Color.white.opacity(0.16))
                                    .matchedGeometryEffect(id: "level", in: ns)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.06)))
    }
}

/// 面板底部：去设置窗管理服务商
private struct ManageProvidersRow: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text("管理服务商…")
                .font(DS.secondary)
                .foregroundColor(.white.opacity(hovering ? 0.8 : 0.5))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8)
                .frame(height: 26)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.white.opacity(hovering ? 0.06 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// API 连通状态灯：绿=连通，红=失败（悬停看原因），黄=检测中；点击重新检测。
/// 非 private：闪问独立窗口顶栏共用
struct ConnectivityLight: View {
    @EnvironmentObject var chatStore: ChatStore

    var body: some View {
        Button {
            chatStore.checkConnectivity(force: true)
        } label: {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
                .padding(5)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(helpText)
    }

    private var color: Color {
        switch chatStore.connectivity {
        case .unknown: return .white.opacity(0.25)
        case .checking: return .yellow
        case .ok: return .green
        case .failed: return .red
        }
    }

    private var helpText: String {
        switch chatStore.connectivity {
        case .unknown: return "未检测（点击检测连通性）"
        case .checking: return "正在检测连通性…"
        case .ok: return "API 连通正常（点击重新检测）"
        case .failed(let reason): return "连接失败：\(reason)（点击重新检测）"
        }
    }
}

/// 标签拖动换位：照搬启动台置顶图标的手势自绘重排（DraggablePinnedCell 同款）。
/// 一个 DragGesture 兼任「点击切页」与「拖动换位」——移动超 6px 才算拖动；
/// 拖过半格即实时 move + 弹簧让位，松手弹簧归零平滑落位。
/// 全程不经系统拖放，无半透明预览虚影（大梁老师点名去掉）。
private struct DraggableTabCell: View {
    @EnvironmentObject var vm: NotchViewModel
    let tab: NotchViewModel.Tab
    let isActive: Bool
    let ns: Namespace.ID
    @Binding var dragging: NotchViewModel.Tab?
    @Binding var dragOffset: CGSize

    @State private var startIndex = 0

    /// 相邻标签中心间距：布局占位 36（42 胶囊 + 8 热区 − 14 负 padding）+ HStack 间距 14。
    /// 标签胶囊等宽，恒定步距成立（与置顶图标的 cellW+14 同理）
    private let slotStride: CGFloat = 50

    private var isDragging: Bool { dragging == tab }

    var body: some View {
        TabButton(tab: tab, isActive: isActive, ns: ns) {
            if dragging == nil { vm.activeTab = tab }   // 拖动松手不算点击
        }
        .offset(isDragging ? dragOffset : .zero)
        .zIndex(isDragging ? 1 : 0)
        .simultaneousGesture(
            DragGesture(minimumDistance: 6, coordinateSpace: .global)
                .onChanged { value in
                    // 拖拽全程在「可见页」索引空间计算：有隐藏页时视觉槽位≠tabOrder 槽位，
                    // 直接换算 tabOrder 会错位（隐藏页夹在中间时尤甚）
                    let vis = vm.visibleTabs
                    guard let current = vis.firstIndex(of: tab) else { return }
                    if dragging == nil {
                        dragging = tab
                        startIndex = current
                    }
                    // 目标槽位 = 起始槽位 + 累计位移格数（基于起点，不逐帧漂移）
                    let target = min(max(startIndex + Int((value.translation.width / slotStride).rounded()), 0),
                                     vis.count - 1)
                    if target != current {
                        var newVisible = vis
                        newVisible.move(fromOffsets: IndexSet(integer: current),
                                        toOffset: target > current ? target + 1 : target)
                        // 稳定合并写回：可见页按新序流入可见槽位，隐藏页锚定原位不动
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.72)) {
                            vm.tabOrder = NotchViewModel.mergeVisibleOrder(full: vm.tabOrder, visible: newVisible)
                        }
                    }
                    // 视觉偏移每帧重算 = 跟手位移 − 当前槽位相对起点的布局位移（胶囊贴着鼠标走）
                    let nowIndex = vm.visibleTabs.firstIndex(of: tab) ?? target
                    dragOffset = CGSize(
                        width: value.translation.width - CGFloat(nowIndex - startIndex) * slotStride,
                        height: value.translation.height)
                }
                .onEnded { _ in
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.78)) { dragOffset = .zero }
                    // 延迟清 dragging：让 Button 的 mouse-up 先看到「在拖动」而不触发切页
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                        if dragging == tab { dragging = nil }
                    }
                }
        )
    }
}

/// 图标式状态开关（防休眠等）：与 StripButton 同款圆形，激活态用强调色
private struct StripToggle: View {
    let icon: String
    let active: Bool
    let help: String
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 14))
                .foregroundColor(active ? DS.accent : .white.opacity(hovering ? 0.9 : 0.5))
                // 与下方标签行同一套度量（大梁老师定：顶条三颗与四标签同宽同位同大）：
                // 胶囊 42×31 + 热区 50×37 + 布局占位 36×25，配合左簇间距 14 列位对齐
                .frame(width: 42, height: 31)
                .background(Capsule().fill(
                    active ? DS.accent.opacity(0.18)
                           : Color.white.opacity(hovering ? 0.12 : 0)))
                .padding(.horizontal, 4)
                .padding(.vertical, 3)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .padding(.horizontal, -7)
        .padding(.vertical, -6)
        .help(help)
    }
}

/// 深浅色切换：与右侧其它按钮同尺寸的单个图标（大梁老师 2026-12-12 定方案 B），
/// 图标显示当前外观（太阳 = 浅色、月亮 = 深色），点一下切到另一侧（首次使用需授权自动化）
private struct AppearanceToggle: View {
    @EnvironmentObject var quickActions: QuickActionsStore

    private var isDark: Bool { quickActions.isEffectivelyDark }

    var body: some View {
        StripButton(icon: isDark ? "moon" : "sun.max",
                    help: isDark ? "系统外观：深色（点击切换整个 macOS 为浅色）"
                                 : "系统外观：浅色（点击切换整个 macOS 为深色）") {
            quickActions.setAppearance(isDark ? .light : .dark)
        }
    }
}

/// 刘海两侧快捷操作按钮：圆形可点击区域、悬停高亮
private struct StripButton: View {
    let icon: String
    let help: String
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 14))
                .foregroundColor(.white.opacity(hovering ? 0.9 : 0.5))
                // 度量与 StripToggle/TabButton 同款，见 StripToggle 注释
                .frame(width: 42, height: 31)
                .background(Capsule().fill(Color.white.opacity(hovering ? 0.12 : 0)))
                .padding(.horizontal, 4)
                .padding(.vertical, 3)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .padding(.horizontal, -7)
        .padding(.vertical, -6)
        .help(help)
    }
}

private struct TabButton: View {
    let tab: NotchViewModel.Tab
    let isActive: Bool
    let ns: Namespace.ID
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            // 纯图标（大梁老师选定）：与两侧快捷按钮同款视觉语言，
            // 等宽胶囊整齐划一，中文名走悬停气泡
            iconView
                .foregroundColor(isActive ? .white : .white.opacity(hovering ? 0.85 : 0.55))
                // 胶囊可见框 42×31（大梁老师预览拍板 A 方案）：图标字形不变，
                // 只有悬停/选中的灰胶囊变大，胶囊间隙 14 → 8
                .frame(width: 42, height: 31)
                .background {
                    // 选中胶囊全组共用一个几何体（matchedGeometry）：切标签时滑过去
                    if isActive {
                        Capsule().fill(Color.white.opacity(0.18))
                            .matchedGeometryEffect(id: "activeTabCapsule", in: ns)
                    } else if hovering {
                        Capsule().fill(Color.white.opacity(0.08))
                    }
                }
                // 热区再外扩到 50×37：横向正好吃满剩余间隙的一半，
                // 相邻热区无缝相接不重叠
                .padding(.horizontal, 4)
                .padding(.vertical, 3)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        // 负 padding 把布局占位缩回 36×25：标签中心距、行高、与右侧功能区的
        // 对齐全都不动，变大的胶囊与热区都往四周缝隙里溢出
        .padding(.horizontal, -7)
        .padding(.vertical, -6)
        .notchTip(tab.title)
    }

    /// 启动台是大梁老师指定的原图，其余走系统 symbol（闪问 2026-12-12 改为与设置一致的四角星）
    @ViewBuilder
    private var iconView: some View {
        switch tab {
        case .launcher:
            AppStoreIcon()
        default:
            // 字号 17 由阶梯图肉眼校准：与 17pt 自绘框视觉等大。
            // 不能用 resizable 拉伸——会破坏字形线宽比例，线条比自绘粗一截
            Image(systemName: tab.icon)
                .font(.system(size: 17))
        }
    }
}

/// 启动台图标：大梁老师提供的 App Store 圆形原图（bundle 资源），
/// 模板渲染跟随前景色，A 镂空处原图即透明
private struct AppStoreIcon: View {
    var body: some View {
        if let img = NSImage(named: "TabIconLauncher") {
            Image(nsImage: img)
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                // 圆比方显小（光学错觉），直径 18 补偿后与 17 方框视觉等大；占位仍 17。
                // 22.5 = 18 ÷ 0.8：本原件的圆只占画布 80%（四周留白），
                // 直接给 18 的话圆实际只有 14.4pt，肉眼就比旁边几个小一圈（大梁老师指出）。
                // 换原件时务必重算这个系数——按内容占比反推，别照抄数字
                .frame(width: 22.5, height: 22.5)
                .frame(width: 17, height: 17)
        } else {
            // swift run 裸二进制无 bundle 资源时兜底
            Image(systemName: "square.grid.2x2")
                .font(.system(size: 17))
        }
    }
}

