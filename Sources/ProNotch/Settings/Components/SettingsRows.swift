import SwiftUI

// 设置页设计语言（2026-09-21 最终版，大梁老师定）：
// - 选择控件只留一种：单选用分段（SegmentedPicker），多选用选片（ChipGroup），长列表用下拉（PopupMenu）
// - 点亮即在用：选片、磁贴靠亮暗表示状态，不加对勾、不加外框
// - 按钮（TextButton）是浅底胶囊：白字为操作、红字为破坏性；强调色实心按钮只在弹层的「完成」
// - 无状态圆点；副标题只留会改变决定的
// - 页面不再放大标题：侧栏选中项已经说明在哪一页（2026-12-12）
// - 相关功能合成一张卡（比窗口底亮一档），卡内行与行之间不画线、不留缝
// - 卡外的小标题、说明文字与卡内文字对齐同一条竖线（都缩进一个行内边距），
//   不与卡片边缘对齐
// - 深层内容折进弹层 / 条件显示，页面默认一屏放下

/// 分组小标题：左缘与卡内行标题对齐（缩进一个行内边距）。上方多留 8 与上一组拉开，
/// 下方收 8 贴近本组卡片——页面 VStack 的统一间距 14 不用逐页改
struct SectionLabel: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 12, weight: .medium))
            .foregroundColor(SettingsTheme.textMuted)
            .padding(.leading, SettingsRowMetrics.inset)
            .padding(.top, 8).padding(.bottom, -8)
    }
}

enum SettingsRowMetrics {
    /// 行内容的左右内边距；卡外的小标题、说明、标题行按钮都按它缩进，与卡内文字对齐
    static let inset: CGFloat = 14
}

/// 小节标题 + 右侧操作（如「新增」「重新扫描」）
struct SettingsSectionHeader<Trailing: View>: View {
    let text: String
    @ViewBuilder var trailing: Trailing
    var body: some View {
        HStack {
            SectionLabel(text: text)
            Spacer()
            trailing
                .padding(.trailing, SettingsRowMetrics.inset)
                .padding(.top, 8).padding(.bottom, -8)
        }
    }
}

/// 说明文字：只在信息会改变用户决定时用
struct SettingsNote: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 12)).foregroundColor(SettingsTheme.textMuted)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, SettingsRowMetrics.inset)
    }
}

/// 卡片：一组相关功能，实色填充、无描边
struct SettingsCard<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 0) { content }
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(SettingsTheme.card))
    }
}

/// 卡内行与行之间：不画任何东西，行与行直接相接
struct CardDivider: View {
    var body: some View {
        EmptyView()
    }
}

/// 标准行：左标题（可带副标题），右侧任意控件
struct SettingsRow<Trailing: View>: View {
    let title: String
    /// 行首图标（SF Symbols）：用图标代替副标题说明这一行管什么
    var icon: String? = nil
    var subtitle: String? = nil
    /// 副标题最多几行（nil = 不限，按内容折行）
    var subtitleLines: Int? = nil
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 12) {
            if let icon {
                Image(systemName: icon).font(.system(size: 13))
                    .foregroundColor(SettingsTheme.textSecondary)
                    .frame(width: 18)
                    .padding(.trailing, -2)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13)).foregroundColor(SettingsTheme.text).lineLimit(1)
                if let subtitle {
                    Text(subtitle).font(.system(size: 12)).foregroundColor(SettingsTheme.textMuted)
                        .lineLimit(subtitleLines)
                        .fixedSize(horizontal: false, vertical: subtitleLines == nil)
                }
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, SettingsRowMetrics.inset).padding(.vertical, 11)
    }
}

/// 未授权 / 出错时才出现的警告行：红字 + 可选的一个操作
struct WarningRow: View {
    let text: String
    var action: String? = nil
    var onAction: () -> Void = {}
    var body: some View {
        HStack(spacing: 12) {
            Text(text).font(.system(size: 13)).foregroundColor(SettingsTheme.danger)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if let action { TextButton(title: action, action: onAction) }
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
    }
}

/// 自绘开关：轨道恒定 38×22，开/关只变颜色与滑块位置；开启色是 Claude 陶土橙
struct ThemedSwitch: View {
    @Binding var isOn: Bool

    var body: some View {
        Button {
            withAnimation(.spring(response: 0.25, dampingFraction: 0.9)) { isOn.toggle() }
        } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule().fill(isOn ? SettingsTheme.accent : SettingsTheme.switchOff)
                    .frame(width: 38, height: 22)
                Circle().fill(.white).frame(width: 18, height: 18).padding(2)
                    .shadow(color: .black.opacity(0.25), radius: 1, y: 0.5)
            }
            // 绑定的值从别处改（联动、面板按钮）也要滑过去，不能只靠点击那一下的 withAnimation
            .animation(.spring(response: 0.25, dampingFraction: 0.9), value: isOn)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// 单选分段控件：一个整体框，选中段变亮
struct SegmentedPicker<T: Hashable>: View {
    let options: [T]
    let title: (T) -> String
    @Binding var selection: T
    @Namespace private var highlight

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { opt in
                let on = opt == selection
                Button { selection = opt } label: {
                    Text(title(opt)).font(.system(size: 12))
                        .foregroundColor(on ? SettingsTheme.text : SettingsTheme.textSecondary)
                        .padding(.horizontal, 9).padding(.vertical, 3)
                        .background {
                            // 同一个高亮块在选项之间滑动（matchedGeometryEffect），不是各画各的瞬跳
                            if on {
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(SettingsTheme.fillOn)
                                    .matchedGeometryEffect(id: "selected", in: highlight)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(SettingsTheme.segmentBg))
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: selection)
    }
}

/// 多选选片：点亮即选中，不加对勾
struct ChipGroup<T: Hashable>: View {
    let options: [T]
    let title: (T) -> String
    /// 选片前的图标（SF Symbols），nil = 纯文字
    var icon: ((T) -> String)? = nil
    let isOn: (T) -> Bool
    let toggle: (T) -> Void

    var body: some View {
        HStack(spacing: 6) {
            ForEach(options, id: \.self) { opt in
                let on = isOn(opt)
                Button { toggle(opt) } label: {
                    HStack(spacing: 5) {
                        if let icon { Image(systemName: icon(opt)).font(.system(size: 11)) }
                        Text(title(opt)).font(.system(size: 12))
                    }
                    .foregroundColor(on ? SettingsTheme.text : SettingsTheme.textMuted)
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(on ? SettingsTheme.fillOn : SettingsTheme.fillOff))
                    .contentShape(Rectangle())
                    .animation(.easeOut(duration: 0.15), value: on)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// 磁贴：并列同类项做成一排方块，只有图标/品牌点＋名字，点亮即启用。
/// 直接落在窗口底上，不嵌卡片（大梁老师 2026-09-21 定）
struct SettingsTile<Leading: View>: View {
    let title: String
    let isOn: Bool
    let action: () -> Void
    @ViewBuilder var leading: Leading

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                leading
                Text(title).font(.system(size: 13))
                    .foregroundColor(isOn ? SettingsTheme.text : SettingsTheme.textMuted)
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .layoutPriority(1)
            }
            // 左边距与卡内文字同为一个行内边距（磁贴里外的文字对齐）；右边距收窄，
            // 五张并排时给名字多留地方，免得「Antigravity」被截
            .padding(.leading, SettingsRowMetrics.inset).padding(.trailing, 6).padding(.vertical, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isOn ? SettingsTheme.tileOn : SettingsTheme.fillOff))
            .contentShape(Rectangle())
            .animation(.easeOut(duration: 0.15), value: isOn)
        }
        .buttonStyle(.plain)
    }
}

/// 次级按钮：浅底胶囊，用底色而不是描边给出按钮边缘；白字为操作，红字为破坏性
struct TextButton: View {
    let title: String
    var destructive = false
    var disabled = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 12, weight: .medium))
                .foregroundColor(disabled ? SettingsTheme.textMuted
                                 : (destructive ? SettingsTheme.danger : SettingsTheme.text))
                .padding(.horizontal, 12).padding(.vertical, 4)
                .background(Capsule().fill(Color.white.opacity(hovering && !disabled ? 0.16 : 0.1)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .disabled(disabled)
    }
}

/// 图标按钮（打开链接）：与 TextButton 同一套浅底，做成正圆
struct IconLinkButton: View {
    let icon: String
    let help: String
    let url: URL
    @State private var hovering = false

    var body: some View {
        Link(destination: url) {
            Image(systemName: icon).font(.system(size: 11, weight: .medium))
                .foregroundColor(SettingsTheme.text)
                .frame(width: 26, height: 26)
                .background(Circle().fill(Color.white.opacity(hovering ? 0.16 : 0.1)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
    }
}

/// 圆形图标按钮（与 IconLinkButton 同款外观），点了执行动作而不是开链接
struct IconButton: View {
    let icon: String
    let help: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 11, weight: .medium))
                .foregroundColor(SettingsTheme.text)
                .frame(width: 26, height: 26)
                .background(Circle().fill(Color.white.opacity(hovering ? 0.16 : 0.1)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
    }
}

/// 只有图标的开关磁贴：开 = 品牌彩色图标 + 亮底，关 = 灰色图标 + 几乎看不见的底。
/// 状态靠「有没有颜色」一眼分清，名字放在悬停提示里
struct IconTile<Icon: View>: View {
    let isOn: Bool
    let help: String
    let action: () -> Void
    @ViewBuilder var icon: Icon

    var body: some View {
        Button(action: action) {
            icon
                .frame(width: 48, height: 38)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isOn ? SettingsTheme.tileOn : SettingsTheme.fillOff))
                .contentShape(Rectangle())
                .animation(.easeOut(duration: 0.15), value: isOn)
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// 下拉：当前值 + 上下箭头，无底色
struct PopupMenu<Content: View>: View {
    let label: String
    @ViewBuilder var content: Content

    var body: some View {
        // 箭头用 Text 内嵌图片拼在文字后面：macOS 的 Menu 标签若给独立 Image，会被排到标题左边
        Menu { content } label: {
            (Text(label) + Text("  ")
                + Text(Image(systemName: "chevron.up.chevron.down")).font(.system(size: 9))
                    .foregroundColor(SettingsTheme.textMuted))
                .font(.system(size: 12)).foregroundColor(SettingsTheme.textSecondary)
                .lineLimit(1)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
    }
}

/// 滑块行（光晕外观）
struct SettingsSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let display: String

    var body: some View {
        HStack(spacing: 12) {
            Text(title).font(.system(size: 13)).foregroundColor(SettingsTheme.text)
                .frame(width: 72, alignment: .leading)
            Slider(value: $value, in: range).controlSize(.small).tint(SettingsTheme.accent)
            Text(display).font(.system(size: 12)).foregroundColor(SettingsTheme.textMuted)
                .frame(width: 52, alignment: .trailing)
        }
        .padding(.horizontal, SettingsRowMetrics.inset).padding(.vertical, 8)
    }
}

/// 弹层里的文本输入（有底色的框）
struct ThemedTextField: View {
    let placeholder: String
    @Binding var text: String
    var secure = false

    var body: some View {
        Group {
            if secure {
                SecureField("", text: $text, prompt: Text(placeholder).foregroundColor(SettingsTheme.textMuted))
            } else {
                TextField("", text: $text, prompt: Text(placeholder).foregroundColor(SettingsTheme.textMuted))
            }
        }
        .textFieldStyle(.plain).font(.system(size: 13)).foregroundColor(SettingsTheme.text)
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(SettingsTheme.bg))
    }
}

/// 密钥字段：未编辑时显示固定 16 个圆点，点击切回真实输入框编辑；失焦或回车时回调提交
struct MaskedSecureField: View {
    let placeholder: String
    @Binding var text: String
    var onCommit: () -> Void = {}
    @FocusState private var focused: Bool
    @State private var editing = false

    var body: some View {
        if editing || text.isEmpty {
            SecureField("", text: $text, prompt: Text(placeholder).foregroundColor(SettingsTheme.textMuted))
                .textFieldStyle(.plain).font(.system(size: 13)).foregroundColor(SettingsTheme.text)
                .frame(maxWidth: .infinity)
                .focused($focused)
                .onSubmit { focused = false }
                .onChange(of: focused) { _, now in
                    if !now { editing = false; onCommit() }
                }
        } else {
            Button {
                editing = true
                DispatchQueue.main.async { focused = true }
            } label: {
                Text(String(repeating: "•", count: 16))
                    .font(.system(size: 13)).foregroundColor(SettingsTheme.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .trailing).contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("点击修改")
        }
    }
}

/// 弹层的状态行：圆点 + 文字（只在弹层里用，页面上不用圆点）
struct StatusLine: View {
    let text: String
    let color: Color
    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(text).font(.system(size: 12)).foregroundColor(SettingsTheme.text).lineLimit(1)
        }
    }
}
