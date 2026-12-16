import AppKit
import CoreGraphics
import Vision

/// 截图文字识别（本地离线，中英日韩）。「提取文字」与「翻译」共用。
///
/// 主引擎是系统的实况文本（见 `LiveTextOCR`）；它用不了时才换下面这套 Vision 备用引擎。
/// 以下都是备用引擎的来历。
///
/// 由来（大梁老师，2026-09-20 起反复出现）：超级截图「总显示识别不到文字」。
/// 日志指纹：每次识别都跟着 `E5RT Error: …create_precompiled_compute_operation… (Code: 13)`，
/// Vision 抛 `CRImageReaderError 1`、结果为空。病灶是 ~/Library/Caches/com.daliangpro.ProNotch/
/// com.apple.e5rt.e5bundlecache 里已编译的模型包在 App 运行中被删掉（清理工具或系统清缓存，
/// 2026-12-10 同一时段 campo、duetexpertd、飞书的同名缓存也被清空重建），进程里的 E5RT 仍持着
/// 失效状态，此后每次识别都失败，直到进程重启。
///
/// 2026-12-10 实测推翻了先前的「CPU 兜底」：缓存被删后 CPU 计算设备同样 10ms 内报 Code 13
///（线上日志与独立复现一致），连整个缓存目录删掉重来也救不回；唯有**新进程**能重新编译出模型。
/// 所以兜底改为：进程内失败 → 起一个本 App 可执行文件的子进程（`--ocr-helper`）重做这次识别。
/// 子进程与 App 同一 bundle id、同一份缓存目录，编好的模型落盘后下次就是热的。
/// 代价：缓存刚被清时冷编译约 17~35 秒（进程内外都一样，躲不掉），所以调用方绝不能在主线程上等。
enum ScreenshotOCR {
    /// 一行识别结果。`box` 是 Vision 归一化坐标（原点左下，0~1）
    struct Line: Codable, Equatable {
        var text: String
        var box: CGRect
    }

    /// 一次完整的识别。三级各有默认实现，测试注入以模拟失败
    typealias Engine = (CGImage) throws -> [Line]

    static let helperFlag = "--ocr-helper"
    /// 子进程超时：冷编译实测 17~35 秒，留足余量；卡死则杀掉，按「没识别到」处理
    static let helperTimeout: TimeInterval = 60

    /// 识别结果（未排序）。实况文本 → Vision 进程内 → Vision 子进程，前一级失败才用后一级；
    /// 都失败返回空并记日志。会阻塞，别在主线程调
    static func lines(in image: CGImage, primary: Engine = { try LiveTextOCR.recognize($0) },
                      engine: Engine = { OCRModelHealth.shared.ensure(); return try recognize($0) },
                      isolated: Engine = { try recognizeInHelper($0) }) -> [Line] {
        let primaryStart = Date()
        do {
            let result = try primary(image)
            logIfSlow(primaryStart, "实况文本")
            return result
        } catch {
            AppLog.screenshot.error("实况文本不可用，改用 Vision: \(LogRedaction.code(error), privacy: .public) \(error.localizedDescription, privacy: .public)")
        }
        let start = Date()
        do {
            let result = try engine(image)
            logIfSlow(start, "进程内")
            return result
        } catch {
            AppLog.screenshot.error("OCR 进程内失败，改用子进程重试: \(LogRedaction.code(error), privacy: .public) \(error.localizedDescription, privacy: .private)")
        }
        let retryStart = Date()
        do {
            let result = try isolated(image)
            logIfSlow(retryStart, "子进程")
            return result
        } catch {
            AppLog.screenshot.error("OCR 子进程也失败: \(LogRedaction.code(error), privacy: .public) \(error.localizedDescription, privacy: .private)")
            return []
        }
    }

    /// 备用引擎：Vision 进程内识别一次（子进程里跑的也是它）。macOS 26 起走「文档识别」，更早的系统走老的文字识别。
    ///
    /// 换引擎的依据（2026-12-11 大梁老师反馈「艺术字、漫画字识别不出来」，同图对比实测）：
    /// 老的 VNRecognizeTextRequest 对竖排日文（漫画对白）一个字都认不出，白字黑边的拟声词「ドドドド」
    /// 也是空，噪点底上的彩字认成乱码；RecognizeDocumentsRequest 这些全部认对，横排中英日与花体英文
    /// 两者持平，耗时同为 0.1 秒级。
    static func recognize(_ image: CGImage) throws -> [Line] {
        if #available(macOS 26.0, *) { return try recognizeDocument(image) }
        return try recognizeLegacy(image)
    }

    @available(macOS 26.0, *)
    static func recognizeDocument(_ image: CGImage) throws -> [Line] {
        var request = RecognizeDocumentsRequest()
        // 语言表必须给：默认配置下同一行里的中英混排，中文会被认成乱码（"你好世界"→"1547157"，实测）；
        // 自动检测保持开着，关掉后韩文整行认不出（实测）
        request.textRecognitionOptions.automaticallyDetectLanguage = true
        request.textRecognitionOptions.recognitionLanguages = ["zh-Hans", "en-US", "ja-JP", "ko-KR"]
            .map { Locale.Language(identifier: $0) }
        request.textRecognitionOptions.useLanguageCorrection = true
        let configured = request
        let documents = try waitForAsync { try await configured.perform(on: image) }
        return documents.flatMap { $0.document.text.lines }.compactMap { line in
            let t = line.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : Line(text: t, box: line.boundingBox.cgRect)
        }
    }

    static func recognizeLegacy(_ image: CGImage, runner: (VNRecognizeTextRequest, CGImage) throws -> Void = {
        try VNImageRequestHandler(cgImage: $1, options: [:]).perform([$0])
    }) throws -> [Line] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        // 自动语言检测：日/韩/俄等非中英文字也能识别（翻译日文截图的前提）；语言表仅作偏好提示
        request.automaticallyDetectsLanguage = true
        request.recognitionLanguages = ["zh-Hans", "en-US", "ja-JP", "ko-KR"]
        request.usesLanguageCorrection = true
        try runner(request, image)
        return (request.results ?? []).compactMap { o in
            guard let t = o.topCandidates(1).first?.string, !t.isEmpty else { return nil }
            return Line(text: t, box: o.boundingBox)
        }
    }

    /// 在同步调用点等一个 async 结果。调用方本就在后台线程（或子进程里），阻塞它没有代价
    static func waitForAsync<T>(timeout: TimeInterval = .infinity, _ work: @escaping @Sendable () async throws -> T) throws -> T {
        let box = AsyncResultBox<T>(), done = DispatchSemaphore(value: 0)
        Task.detached(priority: .userInitiated) {
            do { box.result = .success(try await work()) } catch { box.result = .failure(error) }
            done.signal()
        }
        guard done.wait(timeout: timeout.isFinite ? .now() + timeout : .distantFuture) == .success else {
            throw err("等待超时")
        }
        return try box.result!.get()
    }

    /// 冷编译这类长耗时留个底：用户说「翻译慢」时先看是不是卡在识别上
    private static func logIfSlow(_ start: Date, _ path: String) {
        let sec = Date().timeIntervalSince(start)
        if sec > 2 { AppLog.screenshot.info("OCR \(path, privacy: .public)耗时 \(String(format: "%.1f", sec), privacy: .public) 秒") }
    }

    // MARK: - 子进程

    /// 把图写进临时 PNG，起 `<可执行文件> --ocr-helper <png>`，从 stdout 读回 JSON
    static func recognizeInHelper(_ image: CGImage, executable: URL? = Bundle.main.executableURL) throws -> [Line] {
        guard let executable else { throw err("找不到可执行文件") }
        let png = FileManager.default.temporaryDirectory
            .appendingPathComponent("pronotch-ocr-\(UUID().uuidString).png")
        try writePNG(image, to: png)
        defer { try? FileManager.default.removeItem(at: png) }

        let process = Process()
        process.executableURL = executable
        process.arguments = [helperFlag, png.path]
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        try process.run()
        let watchdog = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + helperTimeout, execute: watchdog)
        // 先读到 EOF 再等退出：输出超过管道缓冲（64KB）时反过来会互相等死
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        watchdog.cancel()
        guard process.terminationReason == .exit, process.terminationStatus == 0 else {
            throw err("子进程异常退出（\(process.terminationReason == .exit ? "退出码 \(process.terminationStatus)" : "超时被终止")）")
        }
        return try JSONDecoder().decode([Line].self, from: data)
    }

    /// 子进程入口（main.swift 在建 NSApplication 之前分流到这里）：识别参数里的 PNG，JSON 写到 stdout
    static func runHelper(arguments: [String]) -> Never {
        guard let i = arguments.firstIndex(of: helperFlag), i + 1 < arguments.count,
              let image = readPNG(URL(fileURLWithPath: arguments[i + 1])) else { exit(2) }
        do {
            let data = try JSONEncoder().encode(recognize(image))
            FileHandle.standardOutput.write(data)
            exit(0)
        } catch {
            exit(1)
        }
    }

    static func writePNG(_ image: CGImage, to url: URL) throws {
        guard let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            throw err("PNG 编码失败")
        }
        try data.write(to: url, options: .atomic)
    }

    static func readPNG(_ url: URL) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    private static func err(_ m: String) -> NSError {
        NSError(domain: "ScreenshotOCR", code: 0, userInfo: [NSLocalizedDescriptionKey: m])
    }
}

/// `waitForAsync` 的结果暂存：写在后台任务、信号量放行后才读，不会并发访问
private final class AsyncResultBox<T>: @unchecked Sendable {
    var result: Result<T, Error>?
}
