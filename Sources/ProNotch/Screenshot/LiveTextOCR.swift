import CoreGraphics
import Foundation
import VisionKit

/// 主识别引擎：系统的「实况文本」（预览、照片里能直接选中图中文字的那套）。
///
/// 选它的理由（大梁老师，2026-12-16 质疑原路线）：直接调 Vision 会把识别模型编译进 ProNotch
/// 自己的缓存，这份缓存先后出过两次事——被清理工具删掉后整个认不出，重编译时编坏后悄悄丢长行。
/// 实况文本在系统服务里识别，App 里不产生这份缓存；难图与界面截图对比下来两者认得一样好，
/// 大范围密集小字还更全（框 1920×1440 点、12 号字 177 行：实况文本认出 160 行，Vision 11 行）。
///
/// 公开接口只给全文、不给每行位置，而译文要盖回原位，所以位置取自未公开的 `allLines`。
/// 每一步都先确认对象认得这个名字再取，系统改了就抛错，由 `ScreenshotOCR` 换 Vision 备用引擎。
enum LiveTextOCR {
    /// 平时 0.1~0.3 秒；系统服务没反应时别让「翻译中」一直转，到点换备用引擎
    static let timeout: TimeInterval = 20

    static func recognize(_ image: CGImage) throws -> [ScreenshotOCR.Line] {
        guard ImageAnalyzer.isSupported else { throw err("本机不支持实况文本") }
        // 它内部要回主线程，在主线程上等它会互相等死（实测测试进程卡住不动）
        guard !Thread.isMainThread else { throw err("不能在主线程调用") }
        return try ScreenshotOCR.waitForAsync(timeout: timeout) {
            let analysis = try await ImageAnalyzer().analyze(image, orientation: .up, configuration: .init([.text]))
            return try lines(from: analysis, transcript: analysis.transcript)
        }
    }

    /// 从识别结果里取出每行文字与位置。`analysis` 用 Any：里层对象没有公开类型（测试也靠它注入）
    static func lines(from analysis: Any, transcript: String) throws -> [ScreenshotOCR.Line] {
        let inner = Mirror(reflecting: analysis).children.lazy
            .compactMap { $0.value as? NSObject }
            .first { $0.responds(to: NSSelectorFromString("allLines")) }
        guard let inner, let rows = inner.value(forKey: "allLines") as? [NSObject] else { throw err("取不到文字行") }
        let lines = try rows.compactMap { row -> ScreenshotOCR.Line? in
            guard let text = value(row, "string") as? String,
                  let quad = value(row, "quad") as? NSObject,
                  let box = value(quad, "boundingBox") as? CGRect else { throw err("文字行缺少内容或位置") }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            // 实况文本的原点在左上，`Line` 沿用 Vision 的左下
            return .init(text: trimmed, box: CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height))
        }
        guard !lines.isEmpty || transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw err("有文字但取不到位置")
        }
        return lines
    }

    /// 先确认有这个属性再取：直接取不存在的属性会让整个 App 崩掉
    private static func value(_ object: NSObject, _ key: String) -> Any? {
        object.responds(to: NSSelectorFromString(key)) ? object.value(forKey: key) : nil
    }

    private static func err(_ m: String) -> NSError {
        NSError(domain: "LiveTextOCR", code: 0, userInfo: [NSLocalizedDescriptionKey: m])
    }
}
