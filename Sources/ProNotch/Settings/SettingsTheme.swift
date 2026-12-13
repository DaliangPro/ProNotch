import AppKit
import SwiftUI

/// 设置窗配色：纯中性灰黑，R = G = B，不带任何色相（大梁老师 2026-09-22 定）。
///
/// 走过的弯路：冷黑灰偏蓝 → 取 Claude 桌面端暖灰（色相 60 度）发绿 → 色相挪到 30 度又偏红。
/// 灰阶只要带一点色相，在他屏幕上就看得出来，所以干脆不带；明度沿用暖灰那版的层级。
/// 强调色（开关、滑块、弹层主按钮、录快捷键）跟随系统强调色，不自定义；
/// 自定义彩色只留错误/破坏性与连接正常两种。Agent 品牌点与颜色行是内容色，不算界面色。
///
/// 每色一对深浅值，跟随系统外观（2026-12-13 起设置窗不再锁深色）。
/// 浅色同剪贴板方案 A：白窗框上浮浅灰卡；刘海预览条是刘海本体的缩影，深浅都保持黑
enum SettingsTheme {
    private static func dyn(_ dark: String, _ light: String) -> Color {
        let d = NSColor(Color(hex: dark)), l = NSColor(Color(hex: light))
        return Color(nsColor: NSColor(name: nil) { $0.isDark ? d : l })
    }

    /// 输入框、内嵌块的底
    static let bg = dyn("#262626", "#E8E8E8")
    /// 窗框：侧栏和卡片都直接落在上面（Arc / Dia 式：侧栏融进窗框，卡片浮在窗框上）
    static let frame = dyn("#181818", "#FFFFFF")
    /// 浮在窗框上的卡片
    static let surface = dyn("#2A2A2A", "#F2F2F2")
    /// 弹层
    static let card = dyn("#303030", "#FFFFFF")
    /// 最深一档
    static let notchStrip = Color(hex: "#141414")
    /// 正文与操作文字
    static let text = dyn("#FAFAFA", "#1F1F1F")
    /// 次级文字
    static let textSecondary = dyn("#C0C0C0", "#555555")
    /// 说明文字、未点亮项
    static let textMuted = dyn("#9A9A9A", "#8C8C8C")
    /// 强调：系统设置 → 外观 → 强调色，用户换了这里跟着换
    static let accent = Color(nsColor: .controlAccentColor)
    /// 错误 / 破坏性
    static let danger = Color(hex: "#DD5353")
    /// 连接正常
    static let success = Color(hex: "#65BB30")

    /// 侧栏当前项
    static let sidebarSelected = DS.fg.opacity(0.10)
    /// 侧栏悬停预览：比选中淡一半
    static let sidebarHover = DS.fg.opacity(0.05)
    /// 选片 / 分段控件点亮
    static let fillOn = DS.fg.opacity(0.18)
    /// 分段控件选中块：深色提亮一档；浅色是白块靠极柔投影浮起（系统分段控件同款）
    static let segmentOn = DS.adaptive(dark: NSColor.white.withAlphaComponent(0.18), light: .white)
    static let segmentOnShadow = DS.adaptive(dark: .clear, light: NSColor.black.withAlphaComponent(0.12))
    /// 磁贴点亮（磁贴直接落在窗口底上，比卡片里的选片再亮一点才看得出）
    static let tileOn = DS.fg.opacity(0.14)
    /// 未点亮
    static let fillOff = DS.fg.opacity(0.04)
    /// 分段控件底、输入框底
    static let segmentBg = DS.fg.opacity(0.06)
    /// 开关关闭态轨道
    static let switchOff = DS.fg.opacity(0.2)
}

/// 设置窗字号只有四级（大梁老师 2026-12-12 要求统一层级）。图标的字号不算在内，按图形大小单配
enum SettingsFont {
    /// 弹层、弹出框的标题
    static let title = Font.system(size: 15, weight: .medium)
    /// 正文：行标题、侧栏名、输入框里的字
    static let body = Font.system(size: 13)
    /// 辅助：当前值、副标题、说明、分段与选片里的字
    static let caption = Font.system(size: 12)
    /// 强调的小字：分组小标题、按钮、已录的快捷键
    static let label = Font.system(size: 12, weight: .medium)
}
