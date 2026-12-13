import SwiftUI

/// 刘海里四页都常驻（见 ExpandedContentView）。这个值告诉页面自己此刻是不是正显示的那一页：
/// 藏着的页不接键盘、不刷新数据、不播出场。独立窗口里恒为 true
private struct NotchPageShownKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    var notchPageShown: Bool {
        get { self[NotchPageShownKey.self] }
        set { self[NotchPageShownKey.self] = newValue }
    }
}

/// 页面出场动画触发器：只在刘海展开时、给正显示的那一页播一次；切页不播（页面整块滑入）。
/// 各页用 played 驱动自己的出场形态——启动台图标波浪弹出、额度进度条充能、组件卡发牌等
struct PageEntrance: ViewModifier {
    @EnvironmentObject var vm: NotchViewModel
    @Environment(\.notchPageShown) private var shown
    @Binding var played: Bool
    /// 出场动画的驱动开关。nil ＝ 跟刘海展开态走（刘海内各页）；独立窗口须传 true：
    /// 那里的 `isExpanded` 说的是刘海的状态，跟窗口无关，收着时恒为 false，整页会停在不可见
    var active: Bool?

    private var driver: Bool { active ?? vm.isExpanded }

    func body(content: Content) -> some View {
        content.task(id: driver) {
            if driver {
                // 已经亮着（收起后很快又展开）或不是正显示的页：直接终态，不先藏再播——
                // 先藏再播会让元素亮一帧又消失，就是展开时「闪过一个小东西」
                guard shown, !played else { return settle(true) }
                // 0.10s 起播，叠在面板弹跳的过冲上
                try? await Task.sleep(for: .milliseconds(100))
                if !Task.isCancelled { played = true }
            } else {
                // 等收起的淡出（0.1s）走完再复位，下次展开从隐藏态起播
                try? await Task.sleep(for: .milliseconds(300))
                if !Task.isCancelled { settle(false) }
            }
        }
    }

    /// 无动画落到终态
    private func settle(_ value: Bool) {
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) { played = value }
    }
}

extension View {
    /// 挂在页面根视图上；played 为该页出场动画的开关。
    /// `active` 留空＝跟刘海展开态走；独立窗口须传 true
    func pageEntrance(_ played: Binding<Bool>, active: Bool? = nil) -> some View {
        modifier(PageEntrance(played: played, active: active))
    }
}
