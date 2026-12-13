import SwiftUI

/// 设置窗壳：侧栏 + 当前分区的页面。六页各自独立（Pages/），
/// 共用的设计语言组件在 Components/，配色在 SettingsTheme
struct SettingsView: View {
    @EnvironmentObject var settings: SettingsStore

    @State private var selected: SettingsSection
    /// 最近一次切页是不是往下走（决定新页从哪边滑入）
    @State private var forward = true
    @State private var hovered: SettingsSection?
    @FocusState private var sidebarFocused: Bool
    @Namespace private var sidebarHighlight

    /// 离屏核查（-snapshotSettings）用：固定窗高逐页渲染；nil = 跟随真实窗口，可缩放
    private let snapshotHeight: CGFloat?

    init(initialSection: SettingsSection = .notch, windowHeight: CGFloat? = nil) {
        _selected = State(initialValue: initialSection)
        snapshotHeight = windowHeight
    }

    var body: some View {
        // Arc / Dia 式：侧栏与内容同在一块窗框上，左右不分界；每组设置是一张卡片自己浮在窗框上。
        // 不再垫一整块内容面板：面板里再放卡片就成了套娃，去掉卡片又分不出层级（大梁老师 2026-12-12 两轮点验）
        HStack(spacing: 0) {
            sidebar
            ScrollView {
                // 切页时新页从切换方向滑入：往下选从下方上来，往上选从上方下来
                selectedContent
                    .id(selected)
                    .transition(.asymmetric(insertion: .offset(y: forward ? 28 : -28).combined(with: .opacity),
                                            removal: .opacity))
                    .frame(maxWidth: 600, alignment: .leading)
                    .padding(.leading, Self.gap)
                    .padding(.trailing, Self.margin)
                    .padding(.top, Self.topInset)
                    .padding(.bottom, Self.margin)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(SettingsTheme.frame)
        .ignoresSafeArea()   // 标题栏透明：留白只由 topInset 决定，避免双重叠加
        .modifier(SizeModifier(snapshotHeight: snapshotHeight))
        .preferredColorScheme(.dark)
        .onAppear(perform: applyPendingSection)
        .onChange(of: settings.pendingSection) { _, _ in applyPendingSection() }
    }

    /// 消费 SettingsStore.pendingSection：刘海等外部入口要求定位到某分区时切页并清空
    private func applyPendingSection() {
        guard let raw = settings.pendingSection, let sec = SettingsSection(rawValue: raw) else { return }
        select(sec)
        settings.pendingSection = nil
    }

    /// 右侧第一块内容的顶边；侧栏第一项的选中块顶边与它对齐。也给透明标题栏上的红黄绿按钮让出位置
    private static let topInset: CGFloat = 40
    /// 窗口四周的留白（右、下；侧栏图标离左边也是这么多）
    private static let margin: CGFloat = 22
    /// 元素之间的间距：侧栏选中块到卡片、卡片到卡片（页面 VStack 也是 14）
    private static let gap: CGFloat = 14
    private static let sidebarRowPadding: CGFloat = 5

    private static let switchAnimation = Animation.spring(response: 0.32, dampingFraction: 0.86)

    /// 切页唯一入口：记下方向，侧栏高亮块与页面内容一起滑过去
    private func select(_ sec: SettingsSection) {
        guard sec != selected else { return }
        let all = SettingsSection.allCases
        forward = (all.firstIndex(of: sec) ?? 0) > (all.firstIndex(of: selected) ?? 0)
        withAnimation(Self.switchAnimation) { selected = sec }
    }

    /// 键盘上下切页：到头不循环
    private func step(_ delta: Int) {
        let all = SettingsSection.allCases
        guard let i = all.firstIndex(of: selected), all.indices.contains(i + delta) else { return }
        select(all[i + delta])
    }

    @ViewBuilder private var selectedContent: some View {
        switch selected {
        case .notch:     NotchPage()
        case .widgets:   WidgetsPage()
        case .clipboard: ClipboardPage()
        case .agent:     AgentPage()
        case .ai:        AIPage()
        case .general:   GeneralPage()
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(SettingsSection.allCases) { sec in
                let on = selected == sec
                Button {
                    select(sec)
                    sidebarFocused = true
                } label: {
                    HStack(spacing: 8) {
                        SectionGlyph(section: sec)
                        Text(sec.rawValue).font(SettingsFont.body).lineLimit(1)
                        Spacer(minLength: 16)
                    }
                    .foregroundColor(on ? SettingsTheme.text : SettingsTheme.textSecondary)
                    .padding(.horizontal, Self.margin - Self.gap).padding(.vertical, Self.sidebarRowPadding)
                    .background {
                        // 选中块是同一个在各项之间滑动；悬停的项先垫一层更淡的底，预告点下去会选中它
                        if on {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(SettingsTheme.sidebarSelected)
                                .matchedGeometryEffect(id: "selected", in: sidebarHighlight)
                        } else if hovered == sec {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(SettingsTheme.sidebarHover)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { inside in
                    withAnimation(.easeOut(duration: 0.12)) {
                        if inside { hovered = sec } else if hovered == sec { hovered = nil }
                    }
                }
            }
            Spacer()
        }
        // 左缘：选中块离窗边 gap，图标离窗边正好 margin，与右侧、底部留白相同。
        // 顶边：第一项的选中块与右侧第一张卡片顶边对齐（选中块是侧栏里最显眼的形状，按它对齐，
        // 按图标对齐时选中块会高出卡片 5pt——大梁老师 2026-12-12 实机指出）
        .padding(.leading, Self.gap)
        .padding(.top, Self.topInset)
        .padding(.bottom, Self.margin)
        // 宽度跟着最长的名字走，不写死：各项是撑满的，整列取最宽那项的理想宽度
        .fixedSize(horizontal: true, vertical: false)
        .frame(minWidth: 132, maxHeight: .infinity, alignment: .top)
        // 侧栏可拿键盘焦点：开窗即落在侧栏，↑↓ 切页；点了页面里的输入框，方向键归输入框
        .focusable()
        .focusEffectDisabled()
        .focused($sidebarFocused)
        .onKeyPress(.upArrow) { step(-1); return .handled }
        .onKeyPress(.downArrow) { step(1); return .handled }
        .onAppear { sidebarFocused = true }
    }

    /// 真实窗口：给最小与理想尺寸，窗口可缩放；离屏快照：固定尺寸
    private struct SizeModifier: ViewModifier {
        let snapshotHeight: CGFloat?
        func body(content: Content) -> some View {
            if let h = snapshotHeight {
                content.frame(width: 700, height: h)
            } else {
                content.frame(minWidth: 660, idealWidth: 700, maxWidth: .infinity,
                              minHeight: 540, idealHeight: 620, maxHeight: .infinity)
            }
        }
    }
}
