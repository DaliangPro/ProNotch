import XCTest
@testable import ProNotch

/// 完成提醒钩子的安装判定：总开关 ∧ 已点亮（点亮即提醒）
final class AlertHooksTests: XCTestCase {
    func testMasterOffInstallsNothing() {
        XCTAssertTrue(SettingsStore.hooksToInstall(glowEnabled: false, enabled: [.claude, .codex]).isEmpty)
    }

    func testEveryEnabledAgentGetsHook() {
        XCTAssertEqual(SettingsStore.hooksToInstall(glowEnabled: true, enabled: [.claude, .grok]),
                       [.claude, .grok])
    }

    func testNotEnabledAgentGetsNoHook() {
        XCTAssertEqual(SettingsStore.hooksToInstall(glowEnabled: true, enabled: [.codex]), [.codex])
        XCTAssertTrue(SettingsStore.hooksToInstall(glowEnabled: true, enabled: []).isEmpty)
    }
}
