import XCTest
@testable import ProNotch

/// 外接屏假刘海：槽位内容收进刘海里，刘海宽度与悬停热区都不再向两侧加宽（大梁老师 2026-12-10 定方案 A）
@MainActor
final class NotchSlotsInsideTests: XCTestCase {

    /// 假刘海 160×24，摆在 x ∈ [500, 660]
    private func makeVM(inside: Bool) -> NotchViewModel {
        let vm = NotchViewModel(notchRect: CGRect(x: 500, y: 0, width: 160, height: 24), slotsInside: inside)
        vm.sideSlotsActive = true
        vm.sideSlotWidth = NotchSlot.fixedSideWidth
        return vm
    }

    func test假刘海收起宽度恒为刘海本身() {
        XCTAssertEqual(makeVM(inside: true).collapsedShapeWidth, 160)
        XCTAssertEqual(makeVM(inside: false).collapsedShapeWidth, 160 + 56 * 2, "真刘海仍向两侧加宽")
    }

    func test假刘海热区不向两侧扩() {
        let vm = makeVM(inside: true)
        // 原来侧区会把热区扩到 [444, 716]；收进来后刘海外侧不该再触发
        XCTAssertFalse(vm.hoverShouldExpand(at: CGPoint(x: 480, y: 12)), "刘海左外侧不该触发")
        XCTAssertFalse(vm.hoverShouldExpand(at: CGPoint(x: 680, y: 12)), "刘海右外侧不该触发")
        XCTAssertTrue(vm.hoverShouldExpand(at: CGPoint(x: 580, y: 12)), "刘海中间照常触发")
        XCTAssertTrue(makeVM(inside: false).hoverShouldExpand(at: CGPoint(x: 480, y: 12)),
                      "真刘海侧区仍可触发")
    }
}

/// 内置屏、外接屏各一套槽位（大梁老师 2026-12-10：信息可以只放在某一块屏上）
@MainActor
final class NotchPerScreenSlotsTests: XCTestCase {
    private let keys = [PrefKey.notchLeftSlot, PrefKey.notchRightSlot,
                        PrefKey.notchExternalLeftSlot, PrefKey.notchExternalRightSlot]
    private var saved: [String: Any] = [:]

    override func setUp() {
        super.setUp()
        for k in keys { saved[k] = UserDefaults.standard.object(forKey: k) }
    }

    override func tearDown() {
        for k in keys { UserDefaults.standard.set(saved[k], forKey: k) }
        super.tearDown()
    }

    func test外接屏首次沿用内置屏并落盘_之后各管各() {
        UserDefaults.standard.set("clock", forKey: PrefKey.notchLeftSlot)
        UserDefaults.standard.set("none", forKey: PrefKey.notchRightSlot)
        UserDefaults.standard.removeObject(forKey: PrefKey.notchExternalLeftSlot)
        UserDefaults.standard.removeObject(forKey: PrefKey.notchExternalRightSlot)

        let first = SettingsStore()
        XCTAssertEqual(first.slots(inside: true).left, .clock, "升级后外接屏先沿用内置屏")
        XCTAssertEqual(UserDefaults.standard.string(forKey: PrefKey.notchExternalLeftSlot), "clock",
                       "必须当场落盘，否则改内置屏后外接屏会跟着变")

        first.leftSlot = .memory
        first.externalRightSlot = .weather
        let second = SettingsStore()
        XCTAssertEqual(second.slots(inside: false).left, .memory)
        XCTAssertEqual(second.slots(inside: true).left, .clock, "改内置屏不影响外接屏")
        XCTAssertTrue(second.sideSlotsActive(inside: true))
        XCTAssertEqual(second.slots(inside: false).right, .none, "改外接屏不影响内置屏")
    }
}

/// 内存进度条槽位（2026-12-11 C 方案）必须放得进单侧固定框
final class MemoryBarSlotWidthTests: XCTestCase {
    func test内存槽位不超出固定侧宽() {
        XCTAssertLessThanOrEqual(NotchSlot.memory.neededWidth, NotchSlot.fixedSideWidth,
                                 "超出会顶到右槽圆角直壁")
    }
}
