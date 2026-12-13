import AppKit
import SwiftUI

/// 闪问独立窗口的配色（任务书 §5.1 的 Design Token）。
///
/// 收成一处的理由：之前窗口底、输入块、气泡、下拉、来源面板各写各的字面量，
/// 改一档底色就要满文件找，还容易漏——实际就漏过（底色改黑之后来源面板比底还深）。
///
/// 跟随系统深浅色（大梁老师 2026-12-13 定方案 A）：
/// 深色以 0.118 灰为底（2026-07-31：纯黑太硬，要灰一点），各层往上一档一档提亮；
/// 浅色以白为底，各层往下一档一档压暗，层级关系与深色一一对应
enum ChatWindowPalette {
    /// 窗口主背景
    static let background = gray(dark: 0.118, light: 1)
    /// 输入区、下拉菜单、历史侧栏：比底高一档
    static let surface1 = gray(dark: 0.173, light: 0.955)
    /// 用户气泡、悬停表面：再高一档
    static let surface2 = gray(dark: 0.203, light: 0.935)

    private static func gray(dark: CGFloat, light: CGFloat) -> Color {
        Color(nsColor: NSColor(name: nil) { NSColor(white: $0.isDark ? dark : light, alpha: 1) })
    }
}
