import XCTest
@testable import ProNotch

/// 识别模型缓存自检：坏了要重建，好的别折腾，样张认不全也不能无限重编译
final class OCRModelHealthTests: XCTestCase {

    func test缓存正常只查一次() {
        var probes = 0, resets = 0
        let health = OCRModelHealth(probe: { probes += 1; return true }, signature: { "a" }, reset: { resets += 1 })
        health.ensure(); health.ensure()
        XCTAssertEqual(probes, 1)
        XCTAssertEqual(resets, 0)
    }

    func test缓存损坏则重建并复查() {
        var broken = true, probes = 0
        let health = OCRModelHealth(probe: { probes += 1; return !broken }, signature: { "a" }, reset: { broken = false })
        health.ensure()
        XCTAssertFalse(broken)
        XCTAssertEqual(probes, 2)
    }

    func test缓存变动后重新自检() {
        var current = "a", probes = 0
        let health = OCRModelHealth(probe: { probes += 1; return true }, signature: { current }, reset: {})
        health.ensure(); current = "b"; health.ensure()
        XCTAssertEqual(probes, 2)
    }

    func test一直认不全最多重建两次() {
        var current = 0, resets = 0
        let health = OCRModelHealth(probe: { false }, signature: { current += 1; return "\(current)" }, reset: { resets += 1 })
        for _ in 0..<5 { health.ensure() }
        XCTAssertEqual(resets, 2)
    }

    func test子进程起不来不重建() {
        var resets = 0
        let health = OCRModelHealth(probe: { throw CocoaError(.fileNoSuchFile) }, signature: { "a" }, reset: { resets += 1 })
        health.ensure()
        XCTAssertEqual(resets, 0)
    }

    /// 丢了任何一条长行都算不完整（坏缓存的真实表现是只剩短词）
    func test样张缺行判为不完整() {
        let line = ScreenshotOCR.Line(text: "The quick brown fox jumps over", box: .zero)
        XCTAssertTrue(OCRModelHealth.isComplete([line, line, line]))
        XCTAssertFalse(OCRModelHealth.isComplete([line, line]))
        XCTAssertFalse(OCRModelHealth.isComplete([]))
    }

    /// 真机识别样张要能认全，否则好缓存也会被误判
    func test真机能认全样张() throws {
        let lines = try ScreenshotOCR.recognize(OCRModelHealth.sample())
        XCTAssertTrue(OCRModelHealth.isComplete(lines), "\(lines.map(\.text))")
    }
}
