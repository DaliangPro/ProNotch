import SwiftUI
import AppKit

/// 全站设计规范（大梁老师 2026-12-12 定稿）。
/// 字体：系统字体（中文苹方、西文 SF Pro），不用圆体；字重只用 regular / medium，
/// 层级靠字号与灰度拉开。间距取 4 的倍数。圆角：外壳 20 · 卡片 16 · 卡内元素 8，
/// 嵌套时内圆角 = 外圆角 − 内边距。不描边、不画分割线，层级只靠底色；阴影只给浮层。
/// 强调色跟随系统（用户在 macOS 设置里换色，这里一起变）
enum DS {
    // MARK: 字号
    /// 大数字（百分比、温度、钟点）
    static let numeral = Font.system(size: 22).monospacedDigit()
    /// 卡片 / 区块标题
    static let title = Font.system(size: 13, weight: .medium)
    /// 正文
    static let body = Font.system(size: 12)
    /// 次要说明
    static let secondary = Font.system(size: 11)
    /// 注释、时间戳
    static let caption = Font.system(size: 10)

    // MARK: 文字灰度（深色画布上的白）
    static let ink1 = Color.white.opacity(0.92)
    static let ink2 = Color.white.opacity(0.6)
    static let ink3 = Color.white.opacity(0.4)
    static let ink4 = Color.white.opacity(0.25)

    // MARK: 表面
    /// 卡片底
    static let card = Color.white.opacity(0.06)
    /// 悬停 / 选中底
    static let raised = Color.white.opacity(0.1)

    // MARK: 圆角
    static let radiusShell: CGFloat = 20
    static let radiusCard: CGFloat = 16
    static let radiusInner: CGFloat = 8

    // MARK: 强调色
    static var accent: Color { Color(nsColor: .controlAccentColor) }
}
