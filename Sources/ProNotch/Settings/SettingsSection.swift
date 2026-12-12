import Foundation

/// 设置窗五个分区（2026-12-12 由七页合并：闪问、超级截图、AI 模型配置三页并成「AI」，
/// 三个快捷键集中到「通用」）。通用在首，AI 在最后（大梁老师定）。
/// rawValue 即侧栏标题，也是外部跳转（pendingSection）与离屏快照（-snapshotSettings -section）用的名字。
/// 侧栏每项带一个图标
enum SettingsSection: String, CaseIterable, Identifiable {
    case general = "通用"
    case notch = "刘海设置"
    case clipboard = "剪贴板"
    case agent = "Agent 提醒"
    case ai = "AI"

    var id: String { rawValue }

    /// 侧栏图标（SF Symbols）
    var icon: String {
        switch self {
        case .general:   return "gearshape"
        case .notch:     return "laptopcomputer"
        case .clipboard: return "doc.on.clipboard"
        case .agent:     return "bell"
        case .ai:        return "sparkles"
        }
    }
}
