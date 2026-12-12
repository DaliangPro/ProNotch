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
        let lines = ScreenshotOCR.lines(in: Self.blank, engine: { _ in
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
        _ = ScreenshotOCR.lines(in: Self.blank, engine: { _ in [] }, isolated: { _ in
            isolatedCalls += 1
            return []
        })
        XCTAssertEqual(isolatedCalls, 0)
    }

    /// 两条路都失败 → 返回空，不崩
    func test两路都失败返回空() {
        let lines = ScreenshotOCR.lines(in: Self.blank, engine: { _ in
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

    /// 老引擎（macOS 26 以前的系统走它）配置没写坏
    func test老引擎识别中英文() throws {
        let texts = try ScreenshotOCR.recognizeLegacy(Self.render("Hello World 你好世界")).map(\.text).joined()
        XCTAssertTrue(texts.contains("Hello"), texts)
        XCTAssertTrue(texts.contains("你好"), texts)
    }

    /// 换引擎的理由：竖排日文（漫画对白）老引擎一个字都认不出，新引擎要能认出来
    func test竖排日文漫画对白() throws {
        guard #available(macOS 26.0, *) else { throw XCTSkip("文档识别需 macOS 26") }
        let image = Self.renderVertical(["なんだって！？", "本当に信じられない"])
        XCTAssertTrue(try ScreenshotOCR.recognizeLegacy(image).isEmpty, "老引擎若已能认竖排，可重新评估是否还需要换引擎")
        let texts = try ScreenshotOCR.recognize(image).map(\.text).joined()
        XCTAssertTrue(texts.contains("なんだって"), texts)
        XCTAssertTrue(texts.contains("信じられない"), texts)
    }

    /// 新引擎的框必须和老引擎同一套坐标（归一化、原点左下）——译文按框盖回原图
    func test识别框坐标原点在左下() throws {
        let size = NSSize(width: 540, height: 300)
        let img = NSImage(size: size)
        img.lockFocus()
        NSColor.white.setFill(); NSRect(origin: .zero, size: size).fill()
        ("Top line here" as NSString).draw(at: NSPoint(x: 20, y: 240),
            withAttributes: [.font: NSFont.systemFont(ofSize: 30), .foregroundColor: NSColor.black])
        img.unlockFocus()
        let lines = try ScreenshotOCR.recognize(img.cgImage(forProposedRect: nil, context: nil, hints: nil)!)
        let box = try XCTUnwrap(lines.first?.box)
        XCTAssertGreaterThan(box.midY, 0.7, "\(box)")
        XCTAssertLessThan(box.minX, 0.1, "\(box)")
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

    /// 竖排：右起逐列、每字一格（漫画对白排法）
    private static func renderVertical(_ columns: [String]) -> CGImage {
        let size = NSSize(width: 300, height: 420)
        let img = NSImage(size: size)
        img.lockFocus()
        NSColor.white.setFill(); NSRect(origin: .zero, size: size).fill()
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 30, weight: .bold),
                                                    .foregroundColor: NSColor.black]
        var x: CGFloat = 190
        for col in columns {
            var y: CGFloat = 360
            for ch in col {
                (String(ch) as NSString).draw(at: NSPoint(x: x, y: y), withAttributes: attrs)
                y -= 32
            }
            x -= 46
        }
        img.unlockFocus()
        return img.cgImage(forProposedRect: nil, context: nil, hints: nil)!
    }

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
