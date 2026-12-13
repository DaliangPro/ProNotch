import SwiftUI

/// 侧栏分区图标：照 macOS「系统设置」侧栏——彩色连续圆角方块里一个白色实心图形（大梁老师 2026-12-12 定）。
/// 对照真系统设置截图校过：图形要大（占方块约七成）、实心、笔画越少越好；
/// 方块几乎是纯色，只留一丝上亮下暗，不加描边和投影——加了反而显得粗糙。
/// 颜色跟功能走，照系统设置里同类功能的颜色（见 colors），亮度照原生，不降饱和
struct SectionGlyph: View {
    let section: SettingsSection

    var body: some View {
        let (top, bottom) = Self.colors(section)
        glyph
            .foregroundStyle(.white)
            .frame(width: 20, height: 20)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(LinearGradient(colors: [Color(hex: top), Color(hex: bottom)], startPoint: .top, endPoint: .bottom)))
    }

    @ViewBuilder private var glyph: some View {
        switch section {
        // SF Symbols 的笔记本没有实心款，自绘：实心屏幕顶上抠一个刘海，下面一条底座
        case .notch:     NotchLaptop().fill(.white, style: FillStyle(eoFill: true)).frame(width: 14, height: 11)
        case .widgets:   symbol("square.grid.2x2.fill")
        case .clipboard: symbol("square.fill.on.square.fill")
        case .agent:     symbol("bell.fill")
        case .ai:        symbol("sparkle")
        case .general:   symbol("switch.2")
        }
    }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name).font(.system(size: 12, weight: .regular))
    }

    /// 每页取系统设置里同类功能的颜色（大梁老师 2026-12-12 定：颜色要跟功能对得上）
    private static func colors(_ sec: SettingsSection) -> (String, String) {
        switch sec {
        case .notch:     return ("#2D95FF", "#0A7CF5")   // 显示器：蓝
        case .widgets:   return ("#2D95FF", "#0A7CF5")   // 刘海里的组件，同属显示：蓝
        case .clipboard: return ("#98989E", "#86868B")   // 聚焦（系统剪贴板历史在这里）：灰
        case .agent:     return ("#FF5A50", "#F03A30")   // 通知：红
        case .ai:        return ("#8C72F8", "#6A50E2")   // Apple 智能、专注模式一路：紫
        case .general:   return ("#98989E", "#86868B")   // 通用：灰
        }
    }
}

/// 带刘海的笔记本剪影：屏幕（顶边正中抠出刘海，靠奇偶填充挖空）+ 比屏幕略宽的底座
private struct NotchLaptop: Shape {
    func path(in r: CGRect) -> Path {
        let w = r.width, h = r.height
        var p = Path()
        let screen = CGRect(x: r.minX + w * 0.1, y: r.minY, width: w * 0.8, height: h * 0.76)
        p.addRoundedRect(in: screen, cornerSize: CGSize(width: 1.3, height: 1.3), style: .continuous)
        p.addRoundedRect(in: CGRect(x: r.midX - w * 0.13, y: r.minY, width: w * 0.26, height: h * 0.14),
                         cornerSize: CGSize(width: 0.6, height: 0.6))
        p.addRoundedRect(in: CGRect(x: r.minX, y: r.minY + h * 0.84, width: w, height: h * 0.16),
                         cornerSize: CGSize(width: 0.9, height: 0.9), style: .continuous)
        return p
    }
}
