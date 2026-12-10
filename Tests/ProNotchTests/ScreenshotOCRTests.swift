import XCTest
import AppKit
import Vision
@testable import ProNotch

/// 截图 OCR 的兜底链路。
///
/// 由来：E5RT 模型缓存在 App 运行中被删后，进程内识别（默认与 CPU 计算设备都一样）每次 10ms 内
/// 报 Code 13，只有新进程能恢复（2026-12-10 线上日志与独立复现一致）。这里钉住：
/// 进程内失败必须交给子进程；子进程协议（PNG 进、JSON 出）真能跑通；真机 Vision 配置没写坏。
final class ScreenshotOCRTests: XCTestCase {

    /// 进程内抛错 → 交给子进程，结果用子进程的
    func test进程内失败改用子进程() {
        var isolatedCalls = 0
        let lines = ScreenshotOCR.lines(in: Self.blank, runner: { _, _ in
            throw NSError(domain: "com.apple.Vision", code: 13)
        }, isolated: { _ in
            isolatedCalls += 1
            return [.init(text: "子进程", box: .zero)]
        })
        XCTAssertEqual(isolatedCalls, 1)
        XCTAssertEqual(lines.map(\.text), ["子进程"])
    }

    /// 进程内成功（哪怕没字）→ 不起子进程
    func test进程内成功不起子进程() {
        var isolatedCalls = 0
        _ = ScreenshotOCR.lines(in: Self.blank, runner: { _, _ in }, isolated: { _ in
            isolatedCalls += 1
            return []
        })
        XCTAssertEqual(isolatedCalls, 0)
    }

    /// 两条路都失败 → 返回空，不崩
    func test两路都失败返回空() {
        let lines = ScreenshotOCR.lines(in: Self.blank, runner: { _, _ in
            throw NSError(domain: "x", code: 13)
        }, isolated: { _ in
            throw NSError(domain: "y", code: 1)
        })
        XCTAssertTrue(lines.isEmpty)
    }

    /// 真机 Vision：渲染一张中英文图，进程内能识别出字
    func test真机识别中英文() throws {
        let texts = try ScreenshotOCR.recognize(Self.render("Hello World 你好世界")).map(\.text).joined()
        XCTAssertTrue(texts.contains("Hello"), texts)
        XCTAssertTrue(texts.contains("你好"), texts)
    }

    /// 真子进程：拿构建出的 ProNotch 可执行文件跑 `--ocr-helper`，PNG 进、JSON 出
    func test子进程识别中英文() throws {
        let exe = Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("ProNotch")
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: exe.path), "找不到构建产物 \(exe.path)")
        let lines = try ScreenshotOCR.recognizeInHelper(Self.render("Hello World 你好世界"), executable: exe)
        let texts = lines.map(\.text).joined()
        XCTAssertTrue(texts.contains("Hello"), texts)
        XCTAssertTrue(texts.contains("你好"), texts)
        XCTAssertTrue(lines.allSatisfy { $0.box.width > 0 && $0.box.maxX <= 1.0001 }, "\(lines)")
    }

    /// 子进程起不来（可执行文件不存在）→ 抛错而不是挂住
    func test子进程起不来抛错() {
        XCTAssertThrowsError(try ScreenshotOCR.recognizeInHelper(Self.blank,
                                                                 executable: URL(fileURLWithPath: "/nonexistent/ProNotch")))
    }

    // MARK: - 素材

    private static let blank = render("")

    private static func render(_ text: String) -> CGImage {
        let size = NSSize(width: 540, height: 160)
        let img = NSImage(size: size)
        img.lockFocus()
        NSColor.white.setFill()
        NSRect(origin: .zero, size: size).fill()
        (text as NSString).draw(at: NSPoint(x: 20, y: 60),
                                withAttributes: [.font: NSFont.systemFont(ofSize: 32), .foregroundColor: NSColor.black])
        img.unlockFocus()
        return img.cgImage(forProposedRect: nil, context: nil, hints: nil)!
    }
}
