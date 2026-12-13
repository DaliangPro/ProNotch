import Foundation

/// 设置窗六个分区（2026-12-12 定）：刘海管收起、组件管展开，AI 收服务商 / 闪问 / 截图翻译，
/// 三个快捷键集中在「通用」，通用放最后（大梁老师定）。
/// rawValue 即侧栏标题，也是外部跳转（pendingSection）与离屏快照（-snapshotSettings -section）用的名字。
/// 侧栏每项带一个极简小物件图标（SectionGlyph）
enum SettingsSection: String, CaseIterable, Identifiable {
    case notch = "刘海"
    case widgets = "组件"
    case clipboard = "剪贴板"
    case agent = "Agent 提醒"
    case ai = "AI"
    case general = "通用"

    var id: String { rawValue }
}
