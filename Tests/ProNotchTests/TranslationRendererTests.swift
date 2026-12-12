import XCTest
import AppKit
@testable import ProNotch

/// 译文原位渲染的判定规则：抠错片段会把代码/产品名送去翻译（"import NaturalLanguage"
/// 变成「导入自然语言」），抠漏则该翻的英文原样留在图上。这些规则此前锁在
/// ScreenshotOverlayView 的 private 里，只能靠截图实跑肉眼比对。
final class TranslationRendererTests: XCTestCase {

    // MARK: - 拉丁片段是否该翻

    func test该翻_纯自然语言英文() {
        XCTAssertTrue(TranslationRenderer.latinFragNeedsTranslation("Read a file"))
        XCTAssertTrue(TranslationRenderer.latinFragNeedsTranslation("helper"))
    }

    func test不翻_代码标识符与专名() {
        // 驼峰标识符：普通词 import 只有 1 个，整体视为代码
        XCTAssertFalse(TranslationRenderer.latinFragNeedsTranslation("import NaturalLanguage"))
        XCTAssertFalse(TranslationRenderer.latinFragNeedsTranslation("snake_case_name"))
        XCTAssertFalse(TranslationRenderer.latinFragNeedsTranslation("API"))       // 全大写缩写
        XCTAssertFalse(TranslationRenderer.latinFragNeedsTranslation("deepseek"))  // 白名单产品名
        XCTAssertFalse(TranslationRenderer.latinFragNeedsTranslation("a"))         // 太短
    }

    func test该翻_自然语句里嵌产品名() {
        // 普通词≥2 → 整句送翻，产品名交翻译引擎按语义保留
        XCTAssertTrue(TranslationRenderer.latinFragNeedsTranslation(
            "Here is your GitHub authentication code"))
    }

    // MARK: - 从块文本里抠待翻片段

    func test抠片段_目标中文时抠英文放过代码值() {
        let frags = TranslationRenderer.translatableFragments(
            in: "运行结果 status=200 与 Read a file 两项", targetLang: "zh-Hans")
        let texts = frags.map(\.text)
        XCTAssertTrue(texts.contains("Read a file"))
        XCTAssertFalse(texts.contains("status"), "字母紧贴代码值的前缀不该被单独抠去翻")
    }

    func test抠片段_目标英文时抠中文() {
        let frags = TranslationRenderer.translatableFragments(
            in: "打开 Finder 窗口", targetLang: "en")
        XCTAssertEqual(frags.map(\.text), ["打开", "窗口"])
    }

    func test抠片段_目标中文时日文整句送翻() {
        // 日文汉字与假名不拆开；纯汉字词在带假名的块里也算日文
        let frags = TranslationRenderer.translatableFragments(
            in: "東京都の天気予報、明日は晴れ。", targetLang: "zh-Hans")
        XCTAssertEqual(frags.map(\.text), ["東京都の天気予報、明日は晴れ"])
        let kanjiOnly = TranslationRenderer.translatableFragments(
            in: "設定 ボタンを押す", targetLang: "zh-Hans")
        XCTAssertEqual(kanjiOnly.map(\.text), ["設定", "ボタンを押す"])
    }

    // MARK: - 2026-12-11「翻译不全」三处漏抠（样本实测复现）

    func test抠片段_全大写对白整句送翻() {
        // 漫画对白/海报标题全大写：原先每个词都被当缩写保留，整屏「没有需要翻译的内容」
        XCTAssertEqual(TranslationRenderer.translatableFragments(
            in: "WHAT ARE YOU DOING HERE?", targetLang: "zh-Hans").map(\.text), ["WHAT ARE YOU DOING HERE"])
        XCTAssertEqual(TranslationRenderer.translatableFragments(
            in: "I TOLD YOU TO RUN!", targetLang: "zh-Hans").map(\.text), ["I TOLD YOU TO RUN"])
        XCTAssertEqual(TranslationRenderer.translatableFragments(
            in: "BIG SUMMER SALE", targetLang: "zh-Hans").map(\.text), ["BIG SUMMER SALE"])
    }

    func test抠片段_单个全大写缩写与混排缩写照旧保留() {
        XCTAssertTrue(TranslationRenderer.translatableFragments(in: "API", targetLang: "zh-Hans").isEmpty)
        XCTAssertTrue(TranslationRenderer.translatableFragments(in: "点 OK 继续", targetLang: "zh-Hans").isEmpty)
        // 有小写的行不算全大写写法：里面的缩写仍按缩写对待
        XCTAssertFalse(TranslationRenderer.isShouting("Call the API via HTTP"))
        XCTAssertTrue(TranslationRenderer.isShouting("WAIT... WHAT?!"))
    }

    func test抠片段_撇号不劈开英文短语() {
        XCTAssertEqual(TranslationRenderer.translatableFragments(
            in: "Today's special", targetLang: "zh-Hans").map(\.text), ["Today's special"])
        XCTAssertEqual(TranslationRenderer.translatableFragments(
            in: "don’t stop", targetLang: "zh-Hans").map(\.text), ["don’t stop"])
    }

    func test抠片段_日文选区里纯汉字行也送翻() {
        let lines = ["東京大学医学部", "に行きました"]
        XCTAssertTrue(TranslationRenderer.selectionIsJapanese(lines))
        XCTAssertEqual(TranslationRenderer.translatableFragments(
            in: "東京大学医学部", targetLang: "zh-Hans", selectionIsJapanese: true).map(\.text), ["東京大学医学部"])
        // 不知道整体是日文时，单行纯汉字仍按中文放过（中文界面不能被送去中译中）
        XCTAssertTrue(TranslationRenderer.translatableFragments(in: "東京大学医学部", targetLang: "zh-Hans").isEmpty)
    }

    func test选区语种_中文界面夹一句日文不算日文() {
        XCTAssertFalse(TranslationRenderer.selectionIsJapanese(
            ["设置", "通用", "显示与亮度", "打开自动更新以获取最新功能", "日本語：こんにちは"]))
        XCTAssertFalse(TranslationRenderer.selectionIsJapanese(["设置", "通用"]))   // 没有假名
        XCTAssertTrue(TranslationRenderer.selectionIsJapanese(["本日の特別メニュー", "季節限定"]))
    }

    func test抠片段_目标中文时韩文送翻中文保留() {
        let frags = TranslationRenderer.translatableFragments(
            in: "中文说明 안녕하세요 세계", targetLang: "zh-Hans")
        XCTAssertEqual(frags.map(\.text), ["안녕하세요 세계"])
    }

    func test抠片段_目标日文时中文要翻日文保留() {
        let zh = TranslationRenderer.translatableFragments(in: "打开设置", targetLang: "ja")
        XCTAssertEqual(zh.map(\.text), ["打开设置"])
        let ja = TranslationRenderer.translatableFragments(in: "設定を開く", targetLang: "ja")
        XCTAssertTrue(ja.isEmpty)
    }

    func test抠片段_带重音的西文与俄文不被拆词() {
        let frags = TranslationRenderer.translatableFragments(
            in: "Ouvrir le café · Привет мир", targetLang: "zh-Hans")
        XCTAssertEqual(frags.map(\.text), ["Ouvrir le café", "Привет мир"])
    }

    func test抠片段_混排按位置升序且回填不错位() {
        let text = "点击 안녕 然后 Cancel"
        let frags = TranslationRenderer.translatableFragments(in: text, targetLang: "zh-Hans")
        XCTAssertEqual(frags.map(\.text), ["안녕", "Cancel"])
        let out = TranslationRenderer.applyFragments(text, frags, ["안녕": "你好", "Cancel": "取消"])
        XCTAssertEqual(out, "点击 你好 然后 取消")
    }

    // MARK: - 译文就地回填

    func test回填_从后往前替换不错位() {
        let text = "点击 Save 然后 Cancel"
        let frags = TranslationRenderer.translatableFragments(in: text, targetLang: "zh-Hans")
        let out = TranslationRenderer.applyFragments(text, frags, ["Save": "保存", "Cancel": "取消"])
        XCTAssertEqual(out, "点击 保存 然后 取消")
    }

    func test回填_无译文或译文同原文时保留原样() {
        let text = "点击 Save"
        let frags = TranslationRenderer.translatableFragments(in: text, targetLang: "zh-Hans")
        XCTAssertEqual(TranslationRenderer.applyFragments(text, frags, [:]), text)
        XCTAssertEqual(TranslationRenderer.applyFragments(text, frags, ["Save": "Save"]), text)
    }

    // MARK: - 配色

    func test文字色_深底给白字浅底给黑字() {
        XCTAssertEqual(TranslationRenderer.contrast(.black), .white)
        XCTAssertEqual(TranslationRenderer.contrast(.white), .black)
    }

    /// 底色取样走的是 CGImage 直方图，与上面的纯字符串逻辑是两条路径，单独冒烟一次
    @MainActor
    func test底色取样_纯色图取到该色() throws {
        let size = 40
        let ctx = try XCTUnwrap(CGContext(
            data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(NSColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1).cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))
        let image = try XCTUnwrap(ctx.makeImage())

        let bg = TranslationRenderer.dominantBg(image, CGRect(x: 0, y: 0, width: 1, height: 1))
        let c = try XCTUnwrap(bg.usingColorSpace(.deviceRGB))
        XCTAssertEqual(c.redComponent, 0.2, accuracy: 0.03)
        XCTAssertEqual(c.greenComponent, 0.4, accuracy: 0.03)
        XCTAssertEqual(c.blueComponent, 0.8, accuracy: 0.03)
        // 该底色偏暗 → 文字应取白（框内无文字像素时退回对比色）
        XCTAssertEqual(TranslationRenderer.textColor(image, CGRect(x: 0, y: 0, width: 1, height: 1), bg: bg), .white)
    }

    // MARK: - 译图渲染（2026-12-11 实机自检翻出的三处）

    func test重叠的上下两行从中线切开() {
        let upper = NSRect(x: 0, y: 285, width: 572, height: 91)    // Today's special
        let lower = NSRect(x: -60, y: 206, width: 847, height: 113) // fresh coffee and cake（顶到 319，压进上一行）
        let out = TranslationRenderer.separateOverlaps([upper, lower])
        XCTAssertEqual(out[0].minY, out[1].maxY, accuracy: 0.01)
        XCTAssertEqual(out[0].maxY, upper.maxY)
        XCTAssertEqual(out[1].minY, lower.minY)
        // 竖排列、不重叠的框原样不动
        let cols = [NSRect(x: 100, y: 0, width: 60, height: 400), NSRect(x: 130, y: 0, width: 60, height: 400)]
        XCTAssertEqual(TranslationRenderer.separateOverlaps(cols), cols)
    }

    func test竖排框译文不越出列() {
        let size = NSSize(width: 300, height: 600)
        let col = NSRect(x: 120, y: 50, width: 60, height: 500)
        let img = NSImage(size: size)
        img.lockFocus()
        NSColor.white.setFill(); NSRect(origin: .zero, size: size).fill()
        TranslationRenderer.drawFitted("真是难以置信", in: col, textColor: .black)
        img.unlockFocus()
        let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
        var inside = 0, outside = 0
        for x in 0..<rep.pixelsWide { for y in 0..<rep.pixelsHigh {
            guard (rep.colorAt(x: x, y: y)?.brightnessComponent ?? 1) < 0.5 else { continue }
            let pt = NSPoint(x: CGFloat(x) * size.width / CGFloat(rep.pixelsWide),
                             y: size.height - CGFloat(y) * size.height / CGFloat(rep.pixelsHigh))
            if col.insetBy(dx: -4, dy: -4).contains(pt) { inside += 1 } else { outside += 1 }
        } }
        XCTAssertGreaterThan(inside, 200, "竖排译文应写在列内")
        XCTAssertEqual(outside, 0, "竖排译文不能横穿出列")
    }

    func test译文与原文相同的块不重画() {
        let size = NSSize(width: 200, height: 100)
        let base = NSImage(size: size)
        base.lockFocus()
        NSColor.gray.setFill(); NSRect(origin: .zero, size: size).fill()
        NSColor.white.setFill(); NSRect(x: 40, y: 30, width: 120, height: 40).fill()
        base.unlockFocus()
        let cg = base.cgImage(forProposedRect: nil, context: nil, hints: nil)!
        let box = CGRect(x: 0.2, y: 0.3, width: 0.6, height: 0.4)
        let out = TranslationRenderer.renderTranslated(base: cg, size: size, blocks: [("FFFF", box)], translations: ["FFFF"])
        let a = NSBitmapImageRep(data: base.tiffRepresentation!)!, b = NSBitmapImageRep(data: out.tiffRepresentation!)!
        XCTAssertEqual(a.colorAt(x: 100, y: 50)?.brightnessComponent ?? 0, b.colorAt(x: 100, y: 50)?.brightnessComponent ?? 1, accuracy: 0.02)
        XCTAssertEqual(a.colorAt(x: 60, y: 45)?.brightnessComponent ?? 0, b.colorAt(x: 60, y: 45)?.brightnessComponent ?? 1, accuracy: 0.02)
    }
}
