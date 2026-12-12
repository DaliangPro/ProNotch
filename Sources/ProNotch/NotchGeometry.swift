import AppKit

/// 刘海在哪类屏上显示：内置屏（真刘海）、外接屏（假刘海）各一个开关。
/// 与设置页预览、左右槽位用同一套「内置 / 外接」说法——合盖接外接屏时「主屏」就是外接屏，
/// 按主副屏分会和槽位对不上
struct NotchScreenMode: Equatable {
    var builtIn: Bool
    var external: Bool

    static let all = NotchScreenMode(builtIn: true, external: true)
}

@MainActor
enum NotchGeometry {
    /// 按设置筛选出要建刘海的屏幕（safeAreaInsets.top > 0 即内置屏真刘海）
    static func screens(for mode: NotchScreenMode) -> [NSScreen] {
        dedupeMirrored(pick(NSScreen.screens, mode: mode, isBuiltIn: { $0.safeAreaInsets.top > 0 }),
                       frame: { $0.frame })
    }

    /// 纯筛选（可单测）。筛完一块不剩时全部保留：比如关了内置屏又拔掉外接屏，
    /// 刘海整个消失的话用户只会当成 App 坏了
    nonisolated static func pick<T>(_ all: [T], mode: NotchScreenMode, isBuiltIn: (T) -> Bool) -> [T] {
        let kept = all.filter { isBuiltIn($0) ? mode.builtIn : mode.external }
        return kept.isEmpty ? all : kept
    }

    /// 去掉镜像重复：镜像显示时 `NSScreen.screens` 会返回多块 `frame` 完全相同的屏，
    /// 逐块建刘海窗会在**同一像素位置叠一层**——右侧槽关闭、只留左侧内存环时，
    /// 就表现为「两个内存环叠在一起」（大梁老师实测报的 bug）。同 frame 只留第一块：
    /// 一处像素一个刘海窗。非镜像的多屏 frame 各不相同，不受影响。
    nonisolated static func dedupeMirrored<T>(_ items: [T], frame: (T) -> CGRect) -> [T] {
        var seen: [CGRect] = []
        return items.filter { item in
            let f = frame(item)
            if seen.contains(f) { return false }
            seen.append(f)
            return true
        }
    }

    /// 面板跟随主屏（全局坐标原点、菜单栏所在的屏幕）：
    /// 外接屏作主屏时出现在外接屏顶部中间，仅用内建屏时贴住真实刘海
    static func targetScreen() -> NSScreen {
        guard let primary = NSScreen.screens.first else {
            fatalError("未检测到任何屏幕")
        }
        return primary
    }

    /// 刘海会出现在哪几类屏上：有没有内置屏（真刘海）、有没有外接屏（假刘海，带上它的真实尺寸）。
    /// 与 NotchWindowController 同一判据（safeAreaInsets.top > 0 即真刘海）。
    /// 一块屏都拿不到（极端情况）时按内置屏处理，设置页不至于空着
    static func screenKinds(for mode: NotchScreenMode) -> (builtIn: Bool, external: CGSize?) {
        let screens = screens(for: mode)
        let builtIn = screens.contains { $0.safeAreaInsets.top > 0 }
        let external = screens.first { $0.safeAreaInsets.top <= 0 }.map { notchRect(on: $0).size }
        return (builtIn || external == nil, external)
    }

    /// 刘海矩形（全局坐标，AppKit 原点在屏幕左下角）
    static func notchRect(on screen: NSScreen) -> CGRect {
        let frame = screen.frame
        let topInset = screen.safeAreaInsets.top
        if topInset > 0,
           let left = screen.auxiliaryTopLeftArea,
           let right = screen.auxiliaryTopRightArea {
            let width = frame.width - left.width - right.width
            return CGRect(x: frame.midX - width / 2,
                          y: frame.maxY - topInset,
                          width: width,
                          height: topInset)
        }
        // 无刘海屏幕：在菜单栏顶部居中模拟一个热区，高度与菜单栏一致。
        // 宽 160：槽位内容收进假刘海里，200 时两侧留白偏多（大梁老师 2026-12-10 选方案 D）
        let width: CGFloat = 160
        let menuBarHeight = max(frame.maxY - screen.visibleFrame.maxY, 24)
        return CGRect(x: frame.midX - width / 2,
                      y: frame.maxY - menuBarHeight,
                      width: width,
                      height: menuBarHeight)
    }
}
