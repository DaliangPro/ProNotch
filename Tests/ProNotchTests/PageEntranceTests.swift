import XCTest
import SwiftUI
import AppKit
@testable import ProNotch

/// PageEntrance 的时序语义。刘海四页常驻（2026-12-12），出场只给展开时正显示的那一页播：
/// 藏着的页直接终态；已经亮着的页不再「先藏再播」（那一下就是展开时闪过的小东西）
@MainActor
final class PageEntranceTests: XCTestCase {

    private final class Flag {
        var value = false
        /// 曾经被写成 false 过没有（抓「先藏再播」）
        var everHidden = false
    }

    /// 挂一个带 pageEntrance 的最小视图，返回读值口
    private func mount(shown: Bool, initial: Bool) -> (flag: Flag, panel: NSPanel) {
        let flag = Flag()
        flag.value = initial
        let binding = Binding(get: { flag.value }, set: {
            if !$0 { flag.everHidden = true }
            flag.value = $0
        })
        let host = NSHostingView(rootView: Color.clear
            .frame(width: 10, height: 10)
            .pageEntrance(binding, active: true)
            .environment(\.notchPageShown, shown)
            .environmentObject(NotchViewModel(notchRect: .zero)))
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10),
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.contentView = host
        panel.setFrameOrigin(NSPoint(x: -6000, y: -6000))
        panel.orderFront(nil as Any?)
        return (flag, panel)
    }

    private func spin(_ seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }

    /// 正显示的页：先停在起点，0.10s 后起播
    func test正显示的页先透明后起播() {
        let (flag, panel) = mount(shown: true, initial: false)
        defer { panel.orderOut(nil as Any?) }
        spin(0.05)
        XCTAssertFalse(flag.value, "0.10s 延迟内应仍是起点")
        spin(0.25)
        XCTAssertTrue(flag.value, "延迟过后应翻 true 起播出场")
    }

    /// 藏着的页：直接终态，切过去时内容已就位
    func test藏着的页直接终态() {
        let (flag, panel) = mount(shown: false, initial: false)
        defer { panel.orderOut(nil as Any?) }
        spin(0.05)
        XCTAssertTrue(flag.value, "藏着的页不播出场，应立即 played=true")
    }

    /// 已经亮着的页：不许先藏再播
    func test已亮着的页不先藏再播() {
        let (flag, panel) = mount(shown: true, initial: true)
        defer { panel.orderOut(nil as Any?) }
        spin(0.3)
        XCTAssertTrue(flag.value)
        XCTAssertFalse(flag.everHidden, "亮着的页被写回 false 就会闪一下")
    }
}
