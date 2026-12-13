import SwiftUI

/// 启动台「输入即搜索」（大梁老师 2026-12-12 定）：不显示搜索框，刘海展开到启动台
/// 就接管键盘，直接打字即过滤，回车启动第一个结果，Esc 清空。
/// 关键词显示在页内置顶行的位置：一打字（含输入法组字中）置顶行让位给关键词，清空即恢复。
/// 底层仍是一个真 TextField——中文输入法的拼音组字要靠它才能上屏；
/// 空着时无占位符、光标透明，看上去什么都没有。
/// 代价（已知并接受）：鼠标划过刘海误展开到启动台时，这期间敲的字会进搜索
struct LauncherSearchField: View {
    @EnvironmentObject var vm: NotchViewModel
    @EnvironmentObject var store: LauncherStore
    @Environment(\.notchPageShown) private var pageShown
    /// 输入法组字中（拼音还没上屏）：此时 searchText 仍空，但关键词行必须露出来
    @Binding var composing: Bool
    @FocusState private var focused: Bool

    private var showing: Bool { !store.searchText.isEmpty || composing }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 17, weight: .medium))
                .foregroundColor(DS.ink3)
                .opacity(showing ? 1 : 0)
            TextField("", text: $store.searchText)
                .textFieldStyle(.plain)
                .font(.system(size: 20, weight: .medium))
                .foregroundColor(.white)
                .tint(showing ? .white : .clear)
                .focused($focused)
                .onSubmit { launchFirstResult() }
                .onExitCommand { store.searchText = "" }
        }
        .padding(.leading, 20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .allowsHitTesting(showing)   // 空着时不挡下面置顶图标的点击与拖动
        .onAppear { takeKeyboard() }
        .onChange(of: vm.isExpanded) { _, expanded in
            if expanded { takeKeyboard() } else { focused = false }
        }
        // 页面常驻：切进来接管键盘，切走交还
        .onChange(of: pageShown) { _, shown in
            if shown { takeKeyboard() } else { releaseKeyboard() }
        }
        .onChange(of: focused) { _, _ in syncKeyboardHold() }
        .onChange(of: store.searchText) { _, _ in syncKeyboardHold() }
        .onChange(of: composing) { _, _ in syncKeyboardHold() }
        // 组字状态 SwiftUI 不暴露：盯字段编辑器的变更通知，问它有没有未上屏的拼音
        .onReceive(NotificationCenter.default.publisher(for: NSText.didChangeNotification)) { note in
            guard let editor = note.object as? NSTextView, editor.window === vm.panel else { return }
            composing = editor.hasMarkedText()
        }
    }

    /// 展开且停在启动台：让刘海面板成为 key（非激活面板，前台 App 不换），输入框聚焦。
    /// 收起时由 NotchViewModel.collapse 把键盘还给原前台 App
    private func takeKeyboard() {
        guard vm.isExpanded, pageShown else { return }
        vm.panel?.makeKey()
        focused = true
    }

    private func releaseKeyboard() {
        focused = false
        composing = false
        vm.keyboardHold = false
    }

    /// 搜索框里真有字才挡住自动收起（口径同 ChatStore.shouldHoldNotch 的草稿分支）
    private func syncKeyboardHold() {
        vm.keyboardHold = focused && (composing || !store.searchText.trimmingCharacters(in: .whitespaces).isEmpty)
    }

    private func launchFirstResult() {
        guard !store.searchText.isEmpty,
              let first = store.filteredApps.first else { return }
        store.launch(first)
        vm.collapseNow()
        store.searchText = ""
    }
}

/// App 启动台：置顶槽位区 + 全部应用滚动网格
struct LauncherView: View {
    @EnvironmentObject var store: LauncherStore
    @EnvironmentObject var vm: NotchViewModel

    @State private var draggingApp: AppEntry?
    /// 输入法组字中（见 LauncherSearchField）
    @State private var composing = false
    private var searching: Bool { !store.searchText.isEmpty || composing }
    @State private var dragOffset: CGSize = .zero
    /// 出场动画开关：展开时图标按位置错峰弹出（Launchpad 感），由 pageEntrance 驱动
    @State private var entrancePlayed = false

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 14), count: 8)

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                // 置顶区：固定槽位、只显示图标。拖动用 SwiftUI 手势自绘——图标跟手移动、
                // 其它图标实时让位、松手弹簧弹回，全程动画自控（不走系统拖放的归位动画）
                HStack(spacing: 14) {
                    ForEach(Array(store.pinned.enumerated()), id: \.element.id) { i, app in
                        DraggablePinnedCell(app: app,
                                            dragging: $draggingApp,
                                            dragOffset: $dragOffset)
                            .launcherPop(entrancePlayed, delay: Double(i) * 0.03)
                    }
                    ForEach(Array(0..<max(0, store.maxPinned - store.pinned.count)), id: \.self) { j in
                        EmptySlotView()
                            .launcherPop(entrancePlayed, delay: Double(store.pinned.count + j) * 0.03)
                    }
                }
                // 打字搜索时置顶行让位给关键词（只淡出，不改布局，下方网格不跳）
                .opacity(searching ? 0 : 1)
                LauncherSearchField(composing: $composing)
            }
            // 置顶区垫一块与额度/组件卡同款的托盘（大梁老师 2026-12-12 选定方案 A）：
            // 托盘左右边落在全局基准线上，和其他页的卡片同宽同顶；
            // 图标仍按 8 列居中，与下方「全部应用」同列对齐。上下 14 让托盘内四周留白视觉相近
            .padding(.vertical, 14)
            .background(RoundedRectangle(cornerRadius: DS.radiusCard, style: .continuous)
                .fill(DS.card))
            .animation(.easeOut(duration: 0.15), value: searching)

            // 托盘与全部应用之间只留白（VStack 的间距），不画分隔线（整个界面不用线条分区）

            ScrollView(showsIndicators: false) {
                if store.filteredApps.isEmpty {
                    Text("没有匹配的应用")
                        .font(DS.secondary)
                        .foregroundColor(.white.opacity(0.35))
                        .frame(maxWidth: .infinity)
                        .padding(.top, 24)
                } else {
                    LazyVGrid(columns: columns, spacing: 14) {
                        // 网格比置顶行晚 0.06s 起步、按索引 0.014s 逐个接力，波浪推到右下角；
                        // 懒网格滚动后才建的单元 played 已是 true，直接终态不补播
                        ForEach(Array(store.filteredApps.enumerated()), id: \.element.id) { i, app in
                            AppCell(app: app)
                                .launcherPop(entrancePlayed, delay: min(0.06 + Double(i) * 0.014, 0.42))
                        }
                    }
                    // 底部留白与渐隐高度匹配；顶部不留白，
                    // 保证分割线上下与图标的间距一致（各约 12pt）
                    .padding(.bottom, 14)
                }
            }
            // 滚动到边缘的图标渐隐消失，替代生硬截断；
            // 顶部渐隐压窄到 5pt，只覆盖格子内边距，静止时首行不受影响
            .mask(
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black],
                                   startPoint: .top, endPoint: .bottom)
                        .frame(height: 5)
                    Rectangle().fill(Color.black)
                    LinearGradient(colors: [.black, .clear],
                                   startPoint: .top, endPoint: .bottom)
                        .frame(height: 14)
                }
            )
        }
        // 托盘顶边、左右边与其他页卡片对齐（全局基准线）
        .padding(.top, ExpandedContentView.pageVInset)
        .padding(.horizontal, ExpandedContentView.pageHInset)
        .onAppear { store.refreshIfNeeded() }
        .pageEntrance($entrancePlayed)
    }
}

private extension View {
    /// 启动台图标出场：缩小半透明起步、低阻尼弹簧错峰弹到原大；复位（收起后）不带动画
    func launcherPop(_ played: Bool, delay: Double) -> some View {
        scaleEffect(played ? 1 : 0.5)
            .opacity(played ? 1 : 0)
            .animation(played ? .spring(response: 0.32, dampingFraction: 0.62).delay(delay) : nil,
                       value: played)
    }
}

/// 置顶图标：手势自绘拖动重排。一个 DragGesture 同时承担「点击启动」与「拖动换位」——
/// 移动超过阈值才算拖动，否则按点击处理；拖到覆盖某槽位即实时 move + 让位（弹簧动画），
/// 松手弹簧把 offset 归零、平滑落到新位置。全程不经系统拖放，故无归位卡顿、无半透明预览。
private struct DraggablePinnedCell: View {
    @EnvironmentObject var vm: NotchViewModel
    @EnvironmentObject var store: LauncherStore
    let app: AppEntry
    @Binding var dragging: AppEntry?
    @Binding var dragOffset: CGSize

    @State private var hovering = false
    @State private var jumping = false
    @State private var startIndex = 0
    @State private var cellW: CGFloat = 0

    private var isDragging: Bool { dragging?.id == app.id }
    /// 相邻槽位中心间距 = 实测单元宽 + HStack 间距(14)
    private var stride: CGFloat { cellW + 14 }

    var body: some View {
        Button { if dragging == nil { launch() } } label: {   // 整体用 Button：与「全部应用」同款，第一下点击必生效；拖动中(dragging非空)不启动
            Image(nsImage: AppIconCache.icon(for: app.url))
                .resizable()
                .frame(width: 56, height: 56)
                .offset(y: jumping ? -10 : 0)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 8)
                    .fill(hovering ? DS.raised : .clear))
                .background(GeometryReader { g in
                    Color.clear.onAppear { cellW = g.size.width }
                })
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .offset(isDragging ? dragOffset : .zero)
        .zIndex(isDragging ? 1 : 0)
        .onHover { hovering = $0 }
        .help(app.name)
        .simultaneousGesture(   // 拖动换位叠加在 Button 上：移动超 6px 才算拖动，不影响第一下单击
            DragGesture(minimumDistance: 6, coordinateSpace: .global)
                .onChanged { value in
                    guard let current = store.pinned.firstIndex(where: { $0.id == app.id }) else { return }
                    if dragging == nil {
                        dragging = app
                        startIndex = current
                    }
                    // 目标槽位 = 起始槽位 + 累计位移格数（基于起点，不逐帧漂移）
                    let target = min(max(startIndex + Int((value.translation.width / stride).rounded()), 0),
                                     store.pinned.count - 1)
                    if target != current {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.72)) {
                            store.movePinned(from: current, to: target)
                        }
                    }
                    // 视觉偏移每帧重算 = 跟手位移 − 当前槽位相对起点的布局位移（让图标始终贴着鼠标）
                    let nowIndex = store.pinned.firstIndex(where: { $0.id == app.id }) ?? target
                    dragOffset = CGSize(
                        width: value.translation.width - CGFloat(nowIndex - startIndex) * stride,
                        height: value.translation.height)
                }
                .onEnded { _ in
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.78)) { dragOffset = .zero }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                        if dragging?.id == app.id { dragging = nil }
                    }
                }
        )
        .contextMenu {
            Button("取消置顶") { store.togglePin(app) }
        }
    }

    /// 点击启动：Dock 同款跳动反馈后收起面板
    private func launch() {
        store.launch(app)
        withAnimation(.easeOut(duration: 0.28)) { jumping = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) {
            withAnimation(.spring(response: 0.4, dampingFraction: 0.6)) { jumping = false }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.78) { vm.collapseNow() }
    }
}

/// 置顶区空槽位：右键下方应用图标可置顶到此处
private struct EmptySlotView: View {
    var body: some View {
        // 空槽用一块浅底示意「这里能放」，不再用虚线框
        RoundedRectangle(cornerRadius: 11)
            .fill(Color.white.opacity(0.05))
            .frame(width: 56, height: 56)
            .overlay(
                Image(systemName: "plus")
                    .font(.system(size: 13))
                    .foregroundColor(.white.opacity(0.15)))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 5)
            .help("右键下方应用图标可置顶到此处")
    }
}

private struct AppCell: View {
    @EnvironmentObject var vm: NotchViewModel
    @EnvironmentObject var store: LauncherStore
    let app: AppEntry
    var showsName = true

    @State private var hovering = false
    @State private var jumping = false

    var body: some View {
        Button {
            store.launch(app)
            // Dock 同款跳动反馈：图标弹起落回，让用户确认点击成功后再收起；
            // 节奏对齐 Dock（上弹约 0.28s、回落约 0.4s）
            withAnimation(.easeOut(duration: 0.28)) { jumping = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) {
                withAnimation(.spring(response: 0.4, dampingFraction: 0.6)) {
                    jumping = false
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.78) {
                vm.collapseNow()
            }
        } label: {
            VStack(spacing: 4) {
                Image(nsImage: AppIconCache.icon(for: app.url))
                    .resizable()
                    .frame(width: 56, height: 56)
                    .offset(y: jumping ? -10 : 0)
                if showsName {
                    Text(app.name)
                        .font(DS.secondary)
                        .foregroundColor(DS.ink2)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(hovering ? DS.raised : .clear))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(app.name)
        .contextMenu {
            if store.isPinned(app) {
                Button("取消置顶") { store.togglePin(app) }
            } else if store.pinned.count < store.maxPinned {
                Button("置顶") { store.togglePin(app) }
            } else {
                Button("置顶（已满，请先取消一个）") {}
                    .disabled(true)
            }
        }
    }
}
