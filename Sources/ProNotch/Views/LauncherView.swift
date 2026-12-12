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
        .onChange(of: focused) { _, _ in syncKeyboardHold() }
        .onChange(of: store.searchText) { _, _ in syncKeyboardHold() }
        .onChange(of: composing) { _, _ in syncKeyboardHold() }
        // 组字状态 SwiftUI 不暴露：盯字段编辑器的变更通知，问它有没有未上屏的拼音
        .onReceive(NotificationCenter.default.publisher(for: NSText.didChangeNotification)) { note in
            guard let editor = note.object as? NSTextView, editor.window === vm.panel else { return }
            composing = editor.hasMarkedText()
        }
        .onDisappear {
            focused = false
            composing = false
            vm.keyboardHold = false
        }
    }

    /// 展开且停在启动台：让刘海面板成为 key（非激活面板，前台 App 不换），输入框聚焦。
    /// 收起时由 NotchViewModel.collapse 把键盘还给原前台 App
    private func takeKeyboard() {
        guard vm.isExpanded else { return }
        vm.panel?.makeKey()
        focused = true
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
    /// 出场动画开关：图标按位置错峰弹出（Launchpad 感）。
    /// 初值即「静默终态」：展开面板不改任何状态，图标物理上不可能动
    @State private var entrancePlayed = true
    /// 本次出场是否带波浪。切页进入 = 带（面板稳定，波浪当主角）；
    /// 面板展开 = 不带（弹跳震荡是唯一运动主角，图标随面板淡入直接就位，
    /// 两套几何动画叠加会视觉混乱——大梁老师点名）
    @State private var entranceStaggered = false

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
                            .launcherPop(entrancePlayed, staggered: entranceStaggered,
                                         delay: Double(i) * 0.03)
                    }
                    ForEach(Array(0..<max(0, store.maxPinned - store.pinned.count)), id: \.self) { j in
                        EmptySlotView()
                            .launcherPop(entrancePlayed, staggered: entranceStaggered,
                                         delay: Double(store.pinned.count + j) * 0.03)
                    }
                }
                // 打字搜索时置顶行让位给关键词（只淡出，不改布局，下方网格不跳）
                .opacity(searching ? 0 : 1)
                LauncherSearchField(composing: $composing)
            }
            .animation(.easeOut(duration: 0.15), value: searching)

            // 置顶区与全部应用之间只留白，不画分隔线（整个界面不用线条分区）。
            // 试过给置顶区垫浅底托盘：图标格子比左右基准线宽，托盘要么溢出基准线、要么贴着图标
            Color.clear.frame(height: 10)

            ScrollView(showsIndicators: false) {
                if store.filteredApps.isEmpty {
                    Text("没有匹配的应用")
                        .font(.system(size: 11))
                        .foregroundColor(.white.opacity(0.35))
                        .frame(maxWidth: .infinity)
                        .padding(.top, 24)
                } else {
                    LazyVGrid(columns: columns, spacing: 14) {
                        // 网格比置顶行晚 0.06s 起步、按索引 0.014s 逐个接力，波浪推到右下角；
                        // 懒网格滚动后才建的单元 played 已是 true，直接终态不补播
                        ForEach(Array(store.filteredApps.enumerated()), id: \.element.id) { i, app in
                            AppCell(app: app)
                                .launcherPop(entrancePlayed, staggered: entranceStaggered,
                                             delay: min(0.06 + Double(i) * 0.014, 0.42))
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
        .onAppear {
            store.refreshIfNeeded()
            // 切页进入（面板已展开、本页刚重建）点一次波浪
            if vm.isExpanded { igniteEntranceWave() }
        }
        .onChange(of: vm.isExpanded) { _, expanded in
            if expanded {
                // 悬停展开也点波浪（NookX 对标：图标要在面板弹跳中逐个蹦出，
                // 不能整块淡入）——本页常驻，展开不走 onAppear，只能在这点
                igniteEntranceWave()
            } else {
                // 收起即归位「静默终态」；也顺带无害化波浪播到一半就收起时
                // 那枚未落地的 asyncAfter
                entranceStaggered = false
                entrancePlayed = true
            }
        }
    }

    /// 波浪三拍点火：若连隐带开一拍做完，played true→false 会撞上带逐格
    /// delay 的弹簧——左上角图标在「往回缩」半路被 0.12s 后的弹出打断，
    /// 右下角还没轮到缩就被终态覆盖，波浪只剩左上角几格（大梁老师实测）。
    /// 故先在 staggered=false 下瞬时隐藏，提交后再开波浪开关，最后全页齐播
    private func igniteEntranceWave() {
        entrancePlayed = false                      // staggered 仍 false → 无动画瞬隐
        DispatchQueue.main.async {
            entranceStaggered = true                // 隐藏已提交，打开波浪开关
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                entrancePlayed = true               // 全页错峰弹出
            }
        }
    }
}

private extension View {
    /// 启动台图标出场：staggered 时缩小半透明起步、低阻尼弹簧错峰弹到原大；
    /// 非 staggered（面板展开场景）直接终态，显隐交给面板级淡入
    func launcherPop(_ played: Bool, staggered: Bool, delay: Double) -> some View {
        scaleEffect(played || !staggered ? 1 : 0.5)
            .opacity(played ? 1 : 0)
            .animation(staggered ? .spring(response: 0.32, dampingFraction: 0.62).delay(delay)
                                 : nil,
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
