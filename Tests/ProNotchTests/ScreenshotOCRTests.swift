import XCTest
import AppKit
import Vision
import VisionKit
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
        let lines = ScreenshotOCR.lines(in: Self.blank, primary: Self.unavailable, engine: { _ in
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
        _ = ScreenshotOCR.lines(in: Self.blank, primary: Self.unavailable, engine: { _ in [] }, isolated: { _ in
            isolatedCalls += 1
            return []
        })
        XCTAssertEqual(isolatedCalls, 0)
    }

    /// 两条路都失败 → 返回空，不崩
    func test两路都失败返回空() {
        let lines = ScreenshotOCR.lines(in: Self.blank, primary: Self.unavailable, engine: { _ in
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

    /// 主引擎可用 → 不碰备用引擎（备用引擎会在 App 里编译模型缓存，正是要避开的）
    func test主引擎可用时不碰备用() {
        let lines = ScreenshotOCR.lines(in: Self.blank, primary: { _ in [.init(text: "实况", box: .zero)] },
                                        engine: { _ in XCTFail("不该走到备用引擎"); return [] },
                                        isolated: { _ in XCTFail("不该起子进程"); return [] })
        XCTAssertEqual(lines.map(\.text), ["实况"])
    }

    /// 主引擎失败 → 用 Vision 的结果
    func test主引擎失败改用备用() {
        let lines = ScreenshotOCR.lines(in: Self.blank, primary: Self.unavailable,
                                        engine: { _ in [.init(text: "备用", box: .zero)] },
                                        isolated: { _ in XCTFail("不该起子进程"); return [] })
        XCTAssertEqual(lines.map(\.text), ["备用"])
    }

    /// 真机实况文本：文字认对，位置与 Vision 同一套坐标（译文按位置盖回原图）。
    /// 位置取自未公开接口，系统升级后这条失败＝接口变了，线上会自动走备用引擎
    func test真机实况文本文字与位置() async throws {
        try XCTSkipUnless(ImageAnalyzer.isSupported, "本机不支持实况文本")
        let image = OCRModelHealth.sample()
        let live = try await Self.live(image), vision = try ScreenshotOCR.recognize(image)
        XCTAssertTrue(OCRModelHealth.isComplete(live), "\(live)")
        XCTAssertEqual(live.map(\.text), vision.map(\.text))
        for (a, b) in zip(live, vision) {
            XCTAssertEqual(a.box.midX, b.box.midX, accuracy: 0.02)
            XCTAssertEqual(a.box.midY, b.box.midY, accuracy: 0.02)
        }
    }

    func test真机实况文本竖排与空白() async throws {
        try XCTSkipUnless(ImageAnalyzer.isSupported, "本机不支持实况文本")
        let texts = try await Self.live(Self.renderVertical(["なんだって！？", "本当に信じられない"])).map(\.text).joined()
        XCTAssertTrue(texts.contains("なんだって"), texts)
        XCTAssertTrue(texts.contains("信じられない"), texts)
        let blank = try await Self.live(Self.blank)
        XCTAssertTrue(blank.isEmpty)
    }

    /// 主线程上等实况文本会互相等死，必须立刻抛错
    @MainActor func test主线程调用实况文本直接抛错() {
        XCTAssertThrowsError(try LiveTextOCR.recognize(Self.blank))
    }

    func test等待超时抛错() {
        XCTAssertThrowsError(try ScreenshotOCR.waitForAsync(timeout: 0.05) { try await Task.sleep(for: .seconds(2)) })
    }

    /// 与 App 里一样放后台线程调
    private static func live(_ image: CGImage) async throws -> [ScreenshotOCR.Line] {
        try await Task.detached { try LiveTextOCR.recognize(image) }.value
    }

    /// 系统改了未公开接口：要抛错换备用引擎，不能崩，也不能当成「没有文字」
    func test未公开接口变了抛错() {
        struct Renamed { let analysis = NSObject() }
        XCTAssertThrowsError(try LiveTextOCR.lines(from: Renamed(), transcript: "有字"))
        struct OddLines { let analysis = FakeAnalysis([NSObject()]) }
        XCTAssertThrowsError(try LiveTextOCR.lines(from: OddLines(), transcript: "有字"))
        struct NoLines { let analysis = FakeAnalysis([]) }
        XCTAssertThrowsError(try LiveTextOCR.lines(from: NoLines(), transcript: "有字"))
        XCTAssertEqual(try LiveTextOCR.lines(from: NoLines(), transcript: ""), [])
    }

    private final class FakeAnalysis: NSObject {
        @objc let allLines: [NSObject]
        init(_ lines: [NSObject]) { allLines = lines }
    }

    private static let unavailable: ScreenshotOCR.Engine = { _ in throw NSError(domain: "LiveTextOCR", code: 0) }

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
