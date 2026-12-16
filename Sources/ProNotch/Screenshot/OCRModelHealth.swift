import AppKit
import CoreText

/// 备用引擎（Vision）的模型缓存自检与重建。主引擎 `LiveTextOCR` 不用这份缓存，正常情况下走不到这里。
///
/// 由来（大梁老师，2026-12-16）：浏览器输入框里一行清晰的英文怎么框都「未识别到文字」。
/// 系统会把识别模型编译后存进各 App 自己的缓存目录，而编译结果并不稳定，偶尔编出一份坏的：
/// 不报错，只是较长的英文行悄悄丢掉，短词和中日韩照常。签名不变系统就一直沿用它，重启也好不了。
/// 把坏缓存移植给另一份 ProNotch 能稳定复现，只换掉其中一个模型包就恢复。
///
/// 做法：每次运行首次用到、以及缓存有变动时，先拿一张已知内容的样张让子进程认一遍，
/// 认不全就删掉缓存重编译（约 35 秒），再认一遍确认。正常时只花 0.3 秒左右。
final class OCRModelHealth: @unchecked Sendable {
    static let shared = OCRModelHealth()

    /// 认一遍样张，返回是否认全
    private let probe: () throws -> Bool
    /// 缓存当前状态的指纹；没变就不必重查
    private let signature: () -> String
    private let reset: () throws -> Void
    private let lock = NSLock()
    private var checked: String?
    /// 每次运行最多重建两次：万一样张因别的原因认不全，不能每次截图都去重编译
    private var rebuildsLeft = 2

    init(probe: @escaping () throws -> Bool = { isComplete(try ScreenshotOCR.recognizeInHelper(sample())) },
         signature: @escaping () -> String = { signature(of: cacheDirectory) },
         reset: @escaping () throws -> Void = { try FileManager.default.removeItem(at: cacheDirectory) }) {
        self.probe = probe
        self.signature = signature
        self.reset = reset
    }

    /// 识别前调用。会阻塞（重建时约 35 秒），别在主线程调
    func ensure() {
        lock.lock()
        defer { lock.unlock() }
        guard signature() != checked else { return }
        do {
            while try !probe() {
                guard rebuildsLeft > 0 else {
                    AppLog.screenshot.error("OCR 模型自检仍未通过，不再重建")
                    break
                }
                rebuildsLeft -= 1
                AppLog.screenshot.error("OCR 模型缓存已损坏（长行丢失），删除并重新编译")
                try reset()
            }
        } catch {
            AppLog.screenshot.error("OCR 模型自检失败: \(LogRedaction.code(error), privacy: .public)")
        }
        checked = signature()   // 自检本身可能编译出新模型，指纹要在之后取
    }

    // MARK: - 样张

    private static let phrase = "quick brown fox"
    /// 坏模型只丢较长的行，所以长短都要有
    private static let sampleLines = [
        "The quick brown fox jumps over",
        "The quick brown fox jumps over the lazy dog near the river",
        "The quick brown fox jumps over the lazy dog near the river bank every single morning",
    ]

    static func isComplete(_ lines: [ScreenshotOCR.Line]) -> Bool {
        lines.filter { $0.text.lowercased().contains(phrase) }.count == sampleLines.count
    }

    static func sample() -> CGImage {
        let width = 1600, rowHeight = 64
        let height = rowHeight * sampleLines.count + 40
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(.white)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        for (i, text) in sampleLines.enumerated() {
            let line = NSAttributedString(string: text, attributes: [
                .font: NSFont.systemFont(ofSize: 32), .foregroundColor: NSColor.black])
            ctx.textPosition = CGPoint(x: 30, y: height - (i + 1) * rowHeight + 16)
            CTLineDraw(CTLineCreateWithAttributedString(line), ctx)
        }
        return ctx.makeImage()!
    }

    // MARK: - 缓存

    /// 系统固定放在「缓存目录/应用标识」下，子进程与 App 共用同一份
    static var cacheDirectory: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName)
            .appendingPathComponent("com.apple.e5rt.e5bundlecache")
    }

    /// 目录里每个文件的路径与修改时间；目录不存在时为空串
    static func signature(of directory: URL) -> String {
        guard let files = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])
        else { return "" }
        return files.compactMap { $0 as? URL }.map { url in
            let date = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            return "\(url.path)@\(date?.timeIntervalSinceReferenceDate ?? 0)"
        }.sorted().joined(separator: "\n")
    }
}
