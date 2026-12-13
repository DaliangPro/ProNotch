import SwiftUI
import AppKit

/// 全站设计规范（大梁老师 2026-12-12 定稿）。
/// 字体：系统字体（中文苹方、西文 SF Pro），不用圆体；字号只有四级（数字 / 标题 / 正文 / 辅助），
/// 每处文字归到其中一级，不另写字号；层级靠字号与灰度拉开。间距取 4 的倍数。圆角：外壳 20 · 卡片 16 · 卡内元素 8，
/// 嵌套时内圆角 = 外圆角 − 内边距。不描边、不画分割线，层级只靠底色；阴影只给浮层。
/// 强调色跟随系统（用户在 macOS 设置里换色，这里一起变）
enum DS {
    // MARK: 字号
    /// 大数字（百分比、温度）
    static let numeral = Font.system(size: 22).monospacedDigit()
    /// 卡片 / 区块标题
    static let title = Font.system(size: 13, weight: .medium)
    /// 正文
    static let body = Font.system(size: 12)
    /// 辅助：说明、时间戳、小时预报
    static let secondary = Font.system(size: 11)

    /// 卡头「标题 + 灰色小字」的光学基线校正（2026-12-12 像素实测）。
    ///
    /// 基线对齐只对同一种文字成立：中文字形比西文基线**往下多出约 1pt**（13pt 实测 2 像素），
    /// 「磁盘」配「Macintosh HD」时，按基线对齐的灰字看着就高了一截。
    /// 这里按两段文字的书写体系，把小字的可见底边挪到和标题的可见底边齐平：
    /// 中文标题 + 西文小字下移 1；中文标题 + 中文小字（字号差带来的下伸差）下移 0.5；
    /// 西文标题 + 中文小字上移 0.5；西文配西文本来就齐，不动
    static func subtitleBaselineShift(title: String, subtitle: String) -> CGFloat {
        func isCJK(_ s: Unicode.Scalar) -> Bool {
            (0x4E00...0x9FFF).contains(s.value) || (0x3400...0x4DBF).contains(s.value)
                || (0x3000...0x303F).contains(s.value) || (0xFF00...0xFFEF).contains(s.value)
        }
        let titleCJK = title.unicodeScalars.contains(where: isCJK)
        let subCJK = subtitle.unicodeScalars.first(where: { !$0.properties.isWhitespace }).map(isCJK) ?? false
        switch (titleCJK, subCJK) {
        case (true, false): return -1
        case (true, true): return -0.5
        case (false, true): return 0.5
        case (false, false): return 0
        }
    }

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
    static let radiusCard: CGFloat = 16
    static let radiusInner: CGFloat = 8

    // MARK: 强调色
    static var accent: Color { Color(nsColor: .controlAccentColor) }
}
