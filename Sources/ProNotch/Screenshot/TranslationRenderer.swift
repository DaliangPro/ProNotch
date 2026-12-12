import AppKit
import NaturalLanguage

/// 译文原位排版渲染：拿原图、OCR 出的文字块与对应译文，产出「盖住原文、写上译文」的新图。
///
/// 这一整套是纯计算——输入图与文字块、输出图，不碰选区、工具栏、提示气泡等任何画布状态。
/// 此前它作为 10 个 private static 成员长在 ScreenshotOverlayView 里，被 3000 行的
/// 画布逻辑包着，既看不出它自成一体，也没法单独测：「import NaturalLanguage 该不该翻」
/// 这类判定规则只能靠截图实跑来验，改一条规则要人眼比对一轮。
///
/// 抽出来后判定与排版都可直接单测（见 Tests 的 TranslationRendererTests）。
enum TranslationRenderer {
    /// 产品/品牌/技术名白名单（小写匹配）：全小写写法(deepseek/python)与普通英文词字面无法区分，
    /// 靠白名单兜底保留。正确大小写的产品名(DeepSeek/GitHub/macOS)已被下面的驼峰/全大写规则保留，
    /// 这里主要补全小写与首字母大写写法。遇到漏网的冷门名字往这里加即可。
    nonisolated static let brandKeep: Set<String> = [
        "deepseek", "openai", "chatgpt", "gpt", "anthropic", "claude", "gemini", "copilot", "llama", "mistral",
        "github", "gitlab", "google", "apple", "microsoft", "amazon", "azure", "aws", "nvidia", "intel", "amd",
        "openrouter", "ollama", "docker", "kubernetes", "redis", "nginx", "linux", "ubuntu", "macos", "ios",
        "ipados", "android", "windows", "chrome", "safari", "firefox", "python", "swift", "swiftui", "java",
        "javascript", "typescript", "kotlin", "rust", "golang", "react", "vue", "angular", "nodejs", "deno",
        "npm", "figma", "notion", "slack", "discord", "telegram", "wechat", "xcode", "vscode", "vercel",
    ]

    /// 拉丁片段是否需要翻译。逐词分两类：保留词＝白名单产品名 / 驼峰标识符 / 下划线 / 全大写缩写；
    /// 普通英文词＝其余（单字母 a、I 忽略）。规则：
    /// - 纯普通英文（无保留词）→ 翻（helper、Read a file）；
    /// - 含保留词时，普通词≥2 视为「自然语言句子里嵌了产品名」→ 整句送翻，产品名交翻译引擎按语义保留
    ///   （如 "Here is your GitHub sudo authentication code"）；普通词≤1 视为代码/标识符 → 整体保留
    ///   （如 "import NaturalLanguage"）。
    ///
    /// `shouting`＝所在块整行全大写（漫画对白、海报标题的写法，如 "WHAT ARE YOU DOING HERE?"）：
    /// 这时全大写词就是普通词，不能再当缩写保留——否则整句被判成「全是缩写」一个都不送，
    /// 用户只看到「没有需要翻译的内容」（2026-12-11 日志里一天二十多次，样本实测复现）
    nonisolated static func latinFragNeedsTranslation(_ frag: String, shouting: Bool = false) -> Bool {
        let f = frag.trimmingCharacters(in: .whitespaces)
        guard f.count >= 2 else { return false }
        var plain = 0, reserved = 0
        for word in f.split(separator: " ") {
            let w = String(word)
            if w.count < 2 { continue }                                                  // 单字母(a/I)忽略
            if brandKeep.contains(w.lowercased())                                         // 产品/品牌/技术名
                || w.contains("_")                                                       // snake_case
                || (!shouting && w.range(of: "^[A-Z]{2,}$", options: .regularExpression) != nil)   // 全大写缩写/常量
                || (!shouting && Array(w).dropFirst().contains(where: { $0.isUppercase })) {   // 驼峰（全大写行里没有驼峰）
                reserved += 1
            } else {
                plain += 1
            }
        }
        return reserved == 0 ? plain >= 1 : plain >= 2
    }

    /// 中日韩片段的两种写法：汉字/假名（含日文长音符「ー」）与谚文分开抠，免得中韩混排被连成一段。
    /// 片段以文字起止、中间可夹句读，整句送翻（日文汉字与假名不拆开）；只有韩文按词空格，才允许跨空格相连
    nonisolated static let cjkRunPatterns: [String] = [
        "[\\p{Han}\\p{Hiragana}\\p{Katakana}ー々〆](?:[\\p{Han}\\p{Hiragana}\\p{Katakana}ー々〆、。，・「」『』]*[\\p{Han}\\p{Hiragana}\\p{Katakana}ー々〆])?",
        "\\p{Hangul}(?:[\\p{Hangul}、。， ]*\\p{Hangul})?",
    ]

    /// 一段中日韩片段的语种：带假名＝日文，带谚文＝韩文；纯汉字随所在块——块里有假名就是日文汉字，否则算中文
    nonisolated static func cjkRunLanguage(_ run: String, blockHasKana: Bool) -> String {
        if run.range(of: "\\p{Hangul}", options: .regularExpression) != nil { return "ko" }
        if blockHasKana || run.range(of: "[\\p{Hiragana}\\p{Katakana}]", options: .regularExpression) != nil { return "ja" }
        return "zh"
    }

    /// 字母短语：词内可夹撇号（Today's、don’t），词间单空格相连。撇号原先会把 "Today's special"
    /// 劈成 "Today" 与 "s special" 两段分头送翻
    nonisolated static let latinPhrasePattern =
        "[\\p{Latin}\\p{Cyrillic}]+(?:['’][\\p{Latin}\\p{Cyrillic}]+)*(?: [\\p{Latin}\\p{Cyrillic}]+(?:['’][\\p{Latin}\\p{Cyrillic}]+)*)*"

    /// 整块是「全大写写法」：没有小写拉丁字母，且至少两个 ≥2 字母的全大写词。
    /// 单个全大写词（OK、API 这类按钮/缩写）不算，照旧当缩写保留
    nonisolated static func isShouting(_ text: String) -> Bool {
        guard text.range(of: "\\p{Ll}", options: .regularExpression) == nil,
              let re = try? NSRegularExpression(pattern: "\\b\\p{Lu}{2,}\\b") else { return false }
        return re.numberOfMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length)) >= 2
    }

    /// 选区整体是不是日文：得有假名，且语种识别在中日之间判给日文。
    /// 只看「有没有假名」不够——中文界面里夹一句日文，会让整屏中文都被送去中译中
    nonisolated static func selectionIsJapanese(_ texts: [String]) -> Bool {
        let joined = texts.joined(separator: "\n")
        guard joined.range(of: "[\\p{Hiragana}\\p{Katakana}]", options: .regularExpression) != nil else { return false }
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = [.japanese, .simplifiedChinese, .traditionalChinese]
        recognizer.processString(joined)
        let h = recognizer.languageHypotheses(withMaximum: 3)
        return (h[.japanese] ?? 0) >= max(h[.simplifiedChinese] ?? 0, h[.traditionalChinese] ?? 0)
    }

    /// 从块文本里抠出「非目标语言」的待翻片段（位置+原文，按位置升序）。两路：
    /// - 字母文字（拉丁/西里尔）：仅目标是中日韩时抠（标识符/英文短语，如 "import NaturalLanguage"、"status=200"），
    ///   产品名/缩写/代码值按上面规则保留；目标本身是字母语言时不动，免得把代码和专名也翻了；
    /// - 中日韩：按片段语种判断，与目标不同才抠——目标中文时日文/韩文要翻、中文原样保留，目标英文时全抠。
    /// 只送这些片段、不送整块——避免中文长句拖慢/中译中被拒。
    ///
    /// `selectionIsJapanese`：整个选区判定为日文（见 `selectionIsJapanese(_:)`）。日文里只有汉字的行
    ///（「東京大学医学部」「季節限定」）单看一行分不出中日，原先按「本行有没有假名」判，这类行全被当中文跳过
    nonisolated static func translatableFragments(in text: String, targetLang: String,
                                                  selectionIsJapanese: Bool = false) -> [(range: NSRange, text: String)] {
        let target = String(targetLang.prefix(2))
        let ns = text as NSString
        let all = NSRange(location: 0, length: ns.length)
        var result: [(range: NSRange, text: String)] = []
        let shouting = isShouting(text)
        // 字母分支只抠「纯字母词／空格连接的字母短语」（import NaturalLanguage、Read a file、looksTranslatable）；
        // 含数字的代码值/版本号（status=200、v1.6.0）不匹配此模式，天然留在原文——再靠「紧邻的下一字符是数字或 =」
        // 兜掉 status 这种「字母紧贴代码值」的前缀，避免把 status 单独抠去翻成「状态=200」。
        if ["zh", "ja", "ko"].contains(target),
           let re = try? NSRegularExpression(pattern: latinPhrasePattern) {
            re.enumerateMatches(in: text, range: all) { m, _, _ in
                guard let m else { return }
                let end = m.range.location + m.range.length
                if end < ns.length {                            // 下一字符是数字或 = → 这是代码值前缀，跳过
                    let next = ns.substring(with: NSRange(location: end, length: 1))
                    if next == "=" || next.range(of: "^[0-9]$", options: .regularExpression) != nil { return }
                }
                let frag = ns.substring(with: m.range)
                if latinFragNeedsTranslation(frag, shouting: shouting) { result.append((range: m.range, text: frag)) }
            }
        }
        // 中日韩片段：语种与目标不同才送翻
        let hasKana = selectionIsJapanese
            || text.range(of: "[\\p{Hiragana}\\p{Katakana}]", options: .regularExpression) != nil
        for pattern in cjkRunPatterns {
            guard let re = try? NSRegularExpression(pattern: pattern) else { continue }
            re.enumerateMatches(in: text, range: all) { m, _, _ in
                guard let m else { return }
                let frag = ns.substring(with: m.range)
                if cjkRunLanguage(frag, blockHasKana: hasKana) != target { result.append((range: m.range, text: frag)) }
            }
        }
        return result.sorted { $0.range.location < $1.range.location }   // applyFragments 依赖升序从后往前替换
    }

    /// 把块内片段按译文就地替换（从后往前，避免前面替换改变后面片段的位置），中文与保留项原样不动
    nonisolated static func applyFragments(_ text: String,
        _ frags: [(range: NSRange, text: String)], _ map: [String: String]) -> String {
        let ms = NSMutableString(string: text)
        for f in frags.reversed() {
            guard let tr = map[f.text], !tr.isEmpty, tr != f.text else { continue }
            ms.replaceCharacters(in: f.range, with: tr)
        }
        return ms as String
    }

    /// 按当前（部分）译文把各块的英文片段就地替换后整体渲染（走主线程，与 renderTranslated 同隔离）
    static func renderFragments(base: CGImage, size: NSSize,
        blocks: [(text: String, box: CGRect)], blockFrags: [[(range: NSRange, text: String)]],
        uniqueList: [String], partial: [String]) -> NSImage {
        var map: [String: String] = [:]
        for (k, t) in uniqueList.enumerated() where k < partial.count && !partial[k].isEmpty { map[t] = partial[k] }
        let full = zip(blocks, blockFrags).map { applyFragments($0.0.text, $0.1, map) }
        return renderTranslated(base: base, size: size, blocks: blocks, translations: full)
    }
    static func renderTranslated(base: CGImage, size: NSSize,
                                         blocks: [(text: String, box: CGRect)], translations: [String]) -> NSImage {
        let img = NSImage(size: size)
        img.lockFocus()
        NSImage(cgImage: base, size: size).draw(in: NSRect(origin: .zero, size: size))   // 原图作底，背景原样保留
        let boxes = blocks.map { NSRect(x: $0.box.minX * size.width, y: $0.box.minY * size.height,
                                        width: $0.box.width * size.width, height: $0.box.height * size.height) }
        // 译文与原文一样（这块没有要翻的片段）就别动原图：重画只会丢原字体，识别错的字还会把原图盖坏
        //（2026-12-11 实机自检：拟声词「ドドドド」被认成 FFFF，原样重画成灰底黑字 FFFF 盖住了原图）
        let jobs = blocks.indices.filter {
            $0 < translations.count && !translations[$0].isEmpty && translations[$0] != blocks[$0].text
        }
        let textRects = separateOverlaps(boxes)
        // 先统一铺底、再统一写字：相邻两行的框常有重叠（手写体的上下伸笔），边铺边写时
        // 后一行的底色会盖掉前一行刚写的字（实机自检：「今日特供」被下一行削掉半截）
        var colors: [Int: NSColor] = [:]
        for i in jobs {
            let bg = dominantBg(base, blocks[i].box)         // 框内众数色＝真实背景，纯色背景下填充块完全融入、不露框
            colors[i] = textColor(base, blocks[i].box, bg: bg)
            bg.setFill()
            NSBezierPath(rect: boxes[i].insetBy(dx: -1.5, dy: -1.5)).fill()
        }
        for i in jobs { drawFitted(translations[i], in: textRects[i], textColor: colors[i] ?? .black) }
        img.unlockFocus()
        return img
    }

    /// 竖排文字框（漫画对白一列一个框）：高远大于宽
    static func isVertical(_ rect: NSRect) -> Bool { rect.height > rect.width * 2 }

    /// 上下相邻、左右有交叠的两个横排框若竖向重叠，从重叠带中线切开，各写各的半边，译文不叠在一起
    static func separateOverlaps(_ rects: [NSRect]) -> [NSRect] {
        var out = rects
        for i in rects.indices {
            for j in rects.indices where j > i {
                let a = rects[i], b = rects[j]
                guard !isVertical(a), !isVertical(b), a.minX < b.maxX, b.minX < a.maxX,
                      a.minY < b.maxY, b.minY < a.maxY else { continue }
                let (upper, lower) = a.midY >= b.midY ? (i, j) : (j, i)
                let mid = (max(a.minY, b.minY) + min(a.maxY, b.maxY)) / 2
                let u = out[upper], l = out[lower]
                let uMin = max(u.minY, mid), lMax = min(l.maxY, mid)
                guard u.maxY - uMin > 4, lMax - l.minY > 4 else { continue }   // 互相包含这类怪框不切
                out[upper] = NSRect(x: u.minX, y: uMin, width: u.width, height: u.maxY - uMin)
                out[lower] = NSRect(x: l.minX, y: l.minY, width: l.width, height: lMax - l.minY)
            }
        }
        return out
    }

    static func drawFitted(_ text: String, in rect: NSRect, textColor: NSColor) {
        if isVertical(rect), text.count > 1 {
            drawVertical(text, in: rect, textColor: textColor)
            return
        }
        var fs = max(12, rect.height)                      // 贴合原文高度
        var attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: fs), .foregroundColor: textColor]
        let w = (text as NSString).size(withAttributes: attrs).width
        if w > rect.width, w > 0 {
            fs = max(rect.height * 0.62, fs * rect.width / w)   // 太宽才缩，且保底不至于太小
            attrs[.font] = NSFont.systemFont(ofSize: fs)
        }
        let th = (text as NSString).size(withAttributes: attrs).height
        (text as NSString).draw(at: NSPoint(x: rect.minX, y: rect.midY - th / 2), withAttributes: attrs)
    }

    /// 竖排框：译文也竖着从上往下写，一字一格，字号取「列宽」与「列高÷字数」的小者。
    /// 原先按横排把字号定成框高（几百像素），译文成了横穿整个画面的巨字（2026-12-11 实机自检）
    static func drawVertical(_ text: String, in rect: NSRect, textColor: NSColor) {
        let chars = Array(text)
        let fs = max(10, min(rect.width * 0.9, rect.height / CGFloat(chars.count)))
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: fs), .foregroundColor: textColor]
        var top = rect.maxY
        for ch in chars {
            let glyph = String(ch) as NSString
            let sz = glyph.size(withAttributes: attrs)
            glyph.draw(at: NSPoint(x: rect.midX - sz.width / 2, y: top - fs - (sz.height - fs) / 2), withAttributes: attrs)
            top -= fs
        }
    }

    /// 文字框的真实背景色：把框内像素量化做直方图，取出现最多的颜色簇（文字笔画只占少数像素、
    /// 背景占多数，所以众数簇＝背景），再对该簇求真实均值得到精确背景色。
    /// 比采样行间窄缝更稳——不依赖缝里恰好是纯背景，纯色背景下填充块能完全融入、不露框。
    static func dominantBg(_ image: CGImage, _ box: CGRect) -> NSColor {
        let W = CGFloat(image.width), H = CGFloat(image.height)
        let px = CGRect(x: box.minX * W, y: (1 - box.maxY) * H, width: box.width * W, height: box.height * H).integral
        let clip = px.intersection(CGRect(x: 0, y: 0, width: W, height: H))
        guard !clip.isNull, let crop = image.cropping(to: clip) else { return .white }
        let gw = max(1, min(72, Int(clip.width))), gh = max(1, min(36, Int(clip.height)))
        var buf = [UInt8](repeating: 0, count: gw * gh * 4)
        guard let ctx = CGContext(data: &buf, width: gw, height: gh, bitsPerComponent: 8, bytesPerRow: gw * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return .white }
        ctx.interpolationQuality = .none
        ctx.draw(crop, in: CGRect(x: 0, y: 0, width: gw, height: gh))
        // 量化到 16 级/通道做直方图，定位背景颜色簇
        var hist = [Int: Int]()
        for i in stride(from: 0, to: buf.count, by: 4) {
            let key = ((Int(buf[i]) >> 4) << 8) | ((Int(buf[i + 1]) >> 4) << 4) | (Int(buf[i + 2]) >> 4)
            hist[key, default: 0] += 1
        }
        guard let best = hist.max(by: { $0.value < $1.value })?.key else { return .white }
        // 对落在众数簇里的像素求真实均值 → 精确背景色
        var sr: CGFloat = 0, sg: CGFloat = 0, sb: CGFloat = 0, n: CGFloat = 0
        for i in stride(from: 0, to: buf.count, by: 4) {
            let key = ((Int(buf[i]) >> 4) << 8) | ((Int(buf[i + 1]) >> 4) << 4) | (Int(buf[i + 2]) >> 4)
            if key == best { sr += CGFloat(buf[i]); sg += CGFloat(buf[i + 1]); sb += CGFloat(buf[i + 2]); n += 1 }
        }
        guard n > 0 else { return .white }
        return NSColor(red: sr / n / 255, green: sg / n / 255, blue: sb / n / 255, alpha: 1)
    }

    /// 原文字色：读框内像素，取和背景差异大的（文字）像素的平均色；找不到则退回对比色
    static func textColor(_ image: CGImage, _ box: CGRect, bg: NSColor) -> NSColor {
        let W = CGFloat(image.width), H = CGFloat(image.height)
        let px = CGRect(x: box.minX * W, y: (1 - box.maxY) * H, width: box.width * W, height: box.height * H).integral
        let clip = px.intersection(CGRect(x: 0, y: 0, width: W, height: H))
        guard !clip.isNull, let crop = image.cropping(to: clip) else { return contrast(bg) }
        let gw = max(1, min(48, Int(clip.width))), gh = max(1, min(20, Int(clip.height)))
        var buf = [UInt8](repeating: 0, count: gw * gh * 4)
        guard let ctx = CGContext(data: &buf, width: gw, height: gh, bitsPerComponent: 8, bytesPerRow: gw * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return contrast(bg) }
        ctx.interpolationQuality = .none
        ctx.draw(crop, in: CGRect(x: 0, y: 0, width: gw, height: gh))
        let c = bg.usingColorSpace(.deviceRGB) ?? bg
        let br = c.redComponent, bgreen = c.greenComponent, bb = c.blueComponent
        var sr: CGFloat = 0, sg: CGFloat = 0, sb: CGFloat = 0, cnt: CGFloat = 0
        for i in stride(from: 0, to: buf.count, by: 4) {
            let r = CGFloat(buf[i]) / 255, g = CGFloat(buf[i + 1]) / 255, b = CGFloat(buf[i + 2]) / 255
            if abs(r - br) + abs(g - bgreen) + abs(b - bb) > 0.35 { sr += r; sg += g; sb += b; cnt += 1 }
        }
        guard cnt > 0 else { return contrast(bg) }
        return NSColor(red: sr / cnt, green: sg / cnt, blue: sb / cnt, alpha: 1)
    }
    static func contrast(_ bg: NSColor) -> NSColor { bg.luma < 0.5 ? .white : .black }
}

