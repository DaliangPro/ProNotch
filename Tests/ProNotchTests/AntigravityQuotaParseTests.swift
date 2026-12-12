import XCTest
@testable import ProNotch

/// Antigravity 额度解析：输入照 2026-12-12 `agy usage --json` 实测输出裁剪
final class AntigravityQuotaParseTests: XCTestCase {
    private let sample = """
    {"conversation_id":"","status":"SUCCESS","response":"...","command":{"name":"usage","data":{"groups":[
      {"name":"Gemini Models","buckets":[
        {"id":"gemini-weekly","window":"weekly","remaining_fraction":0.74,"reset_time":"2026-12-13T05:29:53Z"},
        {"id":"gemini-5h","window":"5h","remaining_fraction":0.81,"reset_time":"2026-12-12T17:30:00Z"}]},
      {"name":"Claude and GPT models","buckets":[
        {"id":"3p-weekly","window":"weekly","remaining_fraction":0.81,"reset_time":"2026-12-17T06:53:49Z"},
        {"id":"3p-5h","window":"5h","remaining_fraction":1}]}]}}}
    """

    func test两组各一对窗口_第一组占主窗位且按时长升序() throws {
        let q = try XCTUnwrap(AntigravityQuotaLoader.parse(Data(sample.utf8)))
        XCTAssertNil(q.error)
        XCTAssertEqual(q.primary?.windowMinutes, 300)
        XCTAssertEqual(q.secondary?.windowMinutes, 10080)
        XCTAssertEqual(q.primary?.group, "Gemini")
        XCTAssertEqual(q.primary?.usedPercent ?? -1, 19, accuracy: 0.01, "剩余 0.81 → 已用 19%")
        XCTAssertEqual(q.longestWindow?.usedPercent ?? -1, 26, accuracy: 0.01, "菜单栏收起态露 Gemini 周额度")
        XCTAssertEqual(q.scopedWindows.map(\.group), ["Claude", "Claude"])
        XCTAssertEqual(q.scopedWindows.map(\.windowMinutes), [300, 10080])
        XCTAssertEqual(q.scopedWindows.first?.usedPercent, 0)
        XCTAssertNil(q.scopedWindows.first?.resetsAt, "满额的窗口没有重置时间")
    }

    func test窗口标识换算() {
        XCTAssertEqual(AntigravityQuotaLoader.windowMinutes("5h"), 300)
        XCTAssertEqual(AntigravityQuotaLoader.windowMinutes("weekly"), 10080)
        XCTAssertEqual(AntigravityQuotaLoader.windowMinutes("30d"), 43200)
        XCTAssertNil(AntigravityQuotaLoader.windowMinutes("whenever"))
    }

    func test没有额度组且提示登录时报未登录() {
        let json = #"{"status":"ERROR","response":"You are not logged into Antigravity."}"#
        XCTAssertNotNil(AntigravityQuotaLoader.parse(Data(json.utf8))?.error)
    }

    func test输出不是JSON时返回nil保持上一轮() {
        XCTAssertNil(AntigravityQuotaLoader.parse(Data("boom".utf8)))
    }
}
