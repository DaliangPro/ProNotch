import XCTest
import AppKit
@testable import ProNotch

/// 截图翻译扫描光带：拍板参数（B 宽光带，35%、2.4 秒/趟）与「纯装饰不吃点击」
@MainActor
final class TranslateScanViewTests: XCTestCase {

    private func sweep(_ v: TranslateScanView) -> (CAGradientLayer, CABasicAnimation)? {
        guard let band = v.layer?.sublayers?.first as? CAGradientLayer,
              let anim = band.animation(forKey: "sweep") as? CABasicAnimation else { return nil }
        return (band, anim)
    }

    func test光带从上沿外匀速扫到下沿外并无限循环() throws {
        let v = TranslateScanView(frame: NSRect(x: 0, y: 0, width: 400, height: 200), color: .systemCyan)
        let (band, anim) = try XCTUnwrap(sweep(v))
        XCTAssertEqual(band.bounds.height, 70, accuracy: 0.01)             // 200 × 35%
        XCTAssertEqual(band.bounds.width, 400)
        XCTAssertEqual(anim.fromValue as? CGFloat, 235)                     // 上沿外：200 + 35
        XCTAssertEqual(anim.toValue as? CGFloat, -35)                       // 下沿外
        XCTAssertEqual(anim.duration, 2.4)
        XCTAssertEqual(anim.repeatCount, .infinity)
        XCTAssertTrue(v.layer?.masksToBounds == true, "光带不能越出选区")
    }

    func test选区变大后光带跟着重算() throws {
        let v = TranslateScanView(frame: NSRect(x: 0, y: 0, width: 400, height: 200), color: .systemCyan)
        v.frame = NSRect(x: 10, y: 10, width: 600, height: 400)
        let (band, anim) = try XCTUnwrap(sweep(v))
        XCTAssertEqual(band.bounds.height, 140, accuracy: 0.01)
        XCTAssertEqual(band.bounds.width, 600)
        XCTAssertEqual(anim.fromValue as? CGFloat, 470)
    }

    func test不吃点击() {
        let v = TranslateScanView(frame: NSRect(x: 0, y: 0, width: 400, height: 200), color: .systemCyan)
        XCTAssertNil(v.hitTest(NSPoint(x: 100, y: 100)))
    }
}
