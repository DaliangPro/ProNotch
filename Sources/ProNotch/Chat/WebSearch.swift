import Foundation

/// 一条搜索结果。**相关片段与页面正文分两个字段存**，不许互相顶掉。
///
/// 整页正文几乎永远比相关片段长，「谁长用谁」等于永远扔掉按问题排出来的那几块，
/// 留下的是网页开头的导航和开场白——「联网搜索没跟回答融合」就是这么来的（2026-07-29 查明）。
struct SearchResult {
    var title: String
    var url: String
    /// 与问题最相关的片段：DeepSeek 的 `summary`（600~800 字、专供模型读），没有才退 `snippet`
    var highlights: String = ""
    /// 页面正文：DeepSeek 的 `content`（`need_content` 开着时给）；给不出时由我们自己补抓
    var body: String = ""
    /// 发布时间（RFC 3339），用来让模型分辨新旧
    var published: String?
}

/// 客户端联网搜索：先搜索再把结果注入提示词。
///
/// 只走 DeepSeek Search API 一家（2026-11-30 大梁老师定）：原先四家（DuckDuckGo / Tavily /
/// Brave / 博查）各配各的 Key、各有各的毛病，联网「总是失败」（最近一次是博查直接回 403）。
/// DeepSeek 的搜索与模型同账号同 Key，接口池里配好 DeepSeek 服务商就能直接搜，不再另配
enum WebSearch {
    /// 单条结果的正文上限。
    ///
    /// 原为 1500——一篇文章的开头一段而已，真正的答案（数字、日期、结论）通常在中后部，
    /// 全被切掉。抬到 6000 是量级上的修正，总量另有预算封顶（见 `totalBodyBudget`）
    static let perResultCap = 6000

    /// 所有来源的正文合计上限。相关片段不占这个预算（它们短且最有价值，一律全给）。
    /// 排在后面的来源预算用尽就只留相关片段
    static let totalBodyBudget = 24000

    /// 进提示词的来源条数上限。
    ///
    /// 3 条查询 × 8 条结果去重后可能剩二十几个来源，光相关片段就三万多字符，
    /// 叠上正文预算会把请求撑到几万 token——闪问要的是快，
    /// 预填时间会直接体现成「问完要等好久」
    static let maxDocuments = 8

    /// 一次问题最多拆几条查询。复杂问题拆子查询分别发比塞进一条查询词召回好，
    /// 但每条都按次计费，所以由规划器按问题复杂度决定，上限卡在这儿
    static let maxQueries = 3

    /// 每条查询取几条结果（DeepSeek 上限 50；按次计费，条数不影响价格）
    static let resultsPerQuery = 8

    /// DeepSeek Search API。固定地址，不跟服务商填的 Base URL 走：
    /// 那个地址可能写成 /v1、/chat/completions 各种形态，而搜索端点只有这一个
    static let endpoint = URL(string: "https://api.deepseek.com/v1/tools/search")!

    /// `query` 与 `ori_question` 的长度上限（官方：1~128 个字符，含时效运算符）
    static let queryLimit = 128

    static let userAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Safari/537.36"

    /// 补抓正文统一走带安全策略的抓取器（复用同一个 URLSession，不必每页新建）
    private static let pageFetcher = SafeWebFetcher()

    /// 一条查询。`timeRange` 为 day/week/month/year 之一，翻成 `after:` 运算符拼进查询词；
    /// `question` 是用户原话，作 `ori_question` 帮它理解查询意图
    static func search(query: String, key: String, question: String? = nil,
                       timeRange: String? = nil) async throws -> [SearchResult] {
        let request = try makeRequest(query: query, key: key, question: question, timeRange: timeRange)
        // 官方建议 408 / 429 / 5xx 等一下重试；只重试一次——闪问要的是快，
        // 再失败就把真实原因交给用户
        for attempt in 0..<2 {
            let data: Data
            let response: URLResponse
            do {
                (data, response) = try await URLSession.shared.data(for: request)
            } catch let error as URLError where attempt == 0 && Self.isTransient(error) {
                try await Task.sleep(nanoseconds: 800_000_000)
                continue
            }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 200
            if status == 200 { return try parseResults(data) }
            if attempt == 0, status == 408 || status == 429 || status >= 500 {
                try await Task.sleep(nanoseconds: 800_000_000)
                continue
            }
            throw NSError(domain: "ProNotch", code: status,
                          userInfo: [NSLocalizedDescriptionKey: errorMessage(status: status, data: data)])
        }
        throw NSError(domain: "ProNotch", code: -2,
                      userInfo: [NSLocalizedDescriptionKey: "DeepSeek 搜索暂时不可用，稍后再试"])
    }

    private static func isTransient(_ error: URLError) -> Bool {
        [.timedOut, .networkConnectionLost].contains(error.code)
    }

    /// 拼请求（纯函数，可测）。Key 为空就地抛错、不触网
    static func makeRequest(query: String, key: String, question: String? = nil,
                            timeRange: String? = nil, now: Date = Date()) throws -> URLRequest {
        let token = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else {
            throw NSError(domain: "ProNotch", code: -5,
                          userInfo: [NSLocalizedDescriptionKey: "没有可用的 DeepSeek Key：联网搜索与 DeepSeek 模型共用一把 Key，请先添加 DeepSeek 服务商"])
        }
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        var body: [String: Any] = [
            "query": scopedQuery(query, timeRange: timeRange, now: now),
            "count": resultsPerQuery,
            // 要正文：省掉我们自己逐页抓（慢、常被反爬挡），按次计费、不因正文加价
            "need_content": true,
        ]
        if let question {
            let q = String(question.trimmingCharacters(in: .whitespacesAndNewlines).prefix(queryLimit))
            if !q.isEmpty { body["ori_question"] = q }
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    /// 查询词 + 时效运算符（纯函数，可测）。DeepSeek 没有单独的时效字段，
    /// 用 `after:YYYY-MM-DD` 写进查询词；总长不许超过 128，超了先截查询词、保住运算符
    static func scopedQuery(_ query: String, timeRange: String?, now: Date = Date()) -> String {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let cutoff = cutoffDate(timeRange, now: now) else {
            return String(trimmed.prefix(queryLimit))
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd"
        let suffix = " after:\(formatter.string(from: cutoff))"
        return String(trimmed.prefix(queryLimit - suffix.count)) + suffix
    }

    /// day/week/month/year 往前推的起始日；别的值（含 nil）＝不限时效
    private static func cutoffDate(_ timeRange: String?, now: Date) -> Date? {
        let calendar = Calendar(identifier: .gregorian)
        switch timeRange {
        case "day":   return calendar.date(byAdding: .day, value: -1, to: now)
        case "week":  return calendar.date(byAdding: .day, value: -7, to: now)
        case "month": return calendar.date(byAdding: .month, value: -1, to: now)
        case "year":  return calendar.date(byAdding: .year, value: -1, to: now)
        default:      return nil
        }
    }

    /// 解析返回（纯函数，可测）。契约（2026-11-30 查证 api-docs.deepseek.com/guides/search）：
    /// `{"results":[{title, url, snippet, summary, content, site_name, date, rerank_score, authority}]}`，
    /// 没搜到是空数组——空不算错，交给上层按「没资料」处理
    static func parseResults(_ data: Data) throws -> [SearchResult] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = object["results"] as? [[String: Any]] else {
            throw NSError(domain: "ProNotch", code: -2,
                          userInfo: [NSLocalizedDescriptionKey: "DeepSeek 搜索返回格式异常"])
        }
        func text(_ value: Any?) -> String {
            ((value as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return list.compactMap { item in
            let url = text(item["url"])
            guard !url.isEmpty else { return nil }
            let title = [text(item["title"]), text(item["site_name"])].first { !$0.isEmpty } ?? url
            let summary = text(item["summary"])
            let date = text(item["date"])
            return SearchResult(title: title, url: url,
                                highlights: summary.isEmpty ? text(item["snippet"]) : summary,
                                body: String(text(item["content"]).prefix(perResultCap)),
                                published: date.isEmpty ? nil : date)
        }
    }

    /// 非 200 的说法（纯函数，可测）。常见的几种直说该怎么办，其余带上服务端原话
    static func errorMessage(status: Int, data: Data) -> String {
        switch status {
        case 401: return "DeepSeek Key 无效，请检查 DeepSeek 服务商里填的 Key"
        case 402: return "DeepSeek 账户余额不足，充值后联网搜索即可恢复"
        case 429: return "DeepSeek 搜索请求太频繁，稍后再试"
        default:
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            let message = (object?["error"] as? [String: Any])?["message"] as? String
            let detail = message ?? String(decoding: data.prefix(150), as: UTF8.self)
            return "DeepSeek 搜索 HTTP \(status) \(detail)"
        }
    }

    /// 多条查询并行搜、按 URL 去重、交错合并。
    ///
    /// 合并用**交错**而不是简单拼接：每条查询的头名依次排在前面，
    /// 这样任何一个子问题都不会因为排在后面而被正文预算耗尽后砍掉。
    ///
    /// 单条查询失败不拖垮整轮（某个子查询限流也还有别的结果可用）；
    /// 全部失败才抛出——把第一条的错误交回去，让用户看到真实原因
    static func searchMany(_ queries: [String], key: String, question: String? = nil,
                           timeRange: String? = nil) async throws -> [SearchResult] {
        let plan = Array(queries.prefix(maxQueries)).filter { !$0.isEmpty }
        guard !plan.isEmpty else { return [] }
        if plan.count == 1 {
            var single = try await search(query: plan[0], key: key, question: question, timeRange: timeRange)
            await fillBodies(&single)
            return single
        }
        var buckets = [Int: [SearchResult]]()
        var failures = [Error]()
        await withTaskGroup(of: (Int, Result<[SearchResult], Error>).self) { group in
            for (i, q) in plan.enumerated() {
                group.addTask {
                    do { return (i, .success(try await search(query: q, key: key, question: question,
                                                             timeRange: timeRange))) }
                    catch { return (i, .failure(error)) }
                }
            }
            for await (i, outcome) in group {
                switch outcome {
                case .success(let list): buckets[i] = list
                case .failure(let error): failures.append(error)
                }
            }
        }
        guard !buckets.isEmpty else {
            if let first = failures.first { throw first }
            return []
        }
        var merged = interleave(buckets, order: plan.indices)
        await fillBodies(&merged)
        return merged
    }

    // MARK: - 覆盖度与复检

    /// 中文疑问与修饰词。中文不用空格分词，只能从整串里剥——
    /// 但**只剥词首词尾**：「屏幕对比度」当中的「对比」、「多功能刀」当中的「功能」
    /// 都是名字的一部分，从中间剥了就造出一个搜不到的怪词，反而误判成漏。
    /// 而这些词在中文查询里本来就长在两头（「千问办公是什么」「QoderWork官网」）
    private static let cjkStopwords = [
        "是什么", "有什么", "怎么样", "怎么", "如何", "哪个", "哪些", "多少钱", "多少",
        "区别", "对比", "比较", "介绍", "详细", "资料", "评测", "测评", "官网", "官方",
        "价格", "功能", "优缺点", "优点", "缺点", "最新", "近期", "目前", "现在",
    ]

    /// 英文停用词**只整词匹配，绝不当子串剥**。
    /// 头一版把它们跟中文的一起当子串剥，`or` 正好长在 `QoderWork` 里，
    /// 剥出个 `qoderwk`——从此这个名字在任何材料里都找不到，每轮都误判成漏
    private static let latinStopwords: Set<String> = [
        "what", "which", "who", "how", "why", "is", "are", "the", "an",
        "vs", "versus", "and", "or", "of", "for", "in", "on", "to",
        "review", "price", "official", "website", "latest", "difference", "compare",
    ]

    /// 一条查询里真正用于判覆盖的词（纯函数，可测）。
    ///
    /// 中文查询未必带空格——规划器给「千问办公是什么」是常事，
    /// 整串拿去材料里找必然找不到，不剥就每轮都误判成「漏了」，白搜一轮
    static func coverageTerms(of query: String) -> [String] {
        let separators = CharacterSet.whitespacesAndNewlines
            .union(.punctuationCharacters).union(.symbols)
        return query.lowercased()
            .components(separatedBy: separators)
            .map(trimmingStopwords)
            .filter { $0.count >= 2 && !latinStopwords.contains($0) && !cjkStopwords.contains($0) }
    }

    /// 反复从两头剥中文停用词，直到剥不动。整个词就是停用词时不剥（否则剥成空串，
    /// 留给上面的过滤器整词丢掉）
    private static func trimmingStopwords(_ token: String) -> String {
        var t = token
        var changed = true
        while changed {
            changed = false
            for word in cjkStopwords where t.count > word.count {
                if t.hasSuffix(word) { t.removeLast(word.count); changed = true }
                if t.hasPrefix(word) { t.removeFirst(word.count); changed = true }
            }
        }
        return t
    }

    /// 这一轮抓回的材料把哪几条查询整个漏掉了（纯函数，可测）。
    ///
    /// 由来（大梁老师 2026-08-07）：问「千问办公和 QoderWork 有什么区别」，
    /// 管线各环都正常——8 条结果、6 条抓到正文、近 1.5 万字，
    /// 可回来的全是 QoderWork 的页面，「千问办公」一个字都没有，
    /// 模型于是拿名字相近的通义千问顶上了。这不是「搜不到」，是**召回偏斜**：
    /// 一条子查询的材料把另一条挤没了，而管线是单轮的，看不见自己漏了半边。
    ///
    /// 判据刻意保守——一条查询的词**一个都没出现**才算漏。复检要花钱和时间，
    /// 宁可漏报也别误报
    static func uncoveredQueries(_ queries: [String], in results: [SearchResult]) -> [String] {
        let haystack = results.prefix(maxDocuments)
            .map { "\($0.title)\n\($0.highlights)\n\($0.body)" }
            .joined(separator: "\n").lowercased()
        return queries.filter { query in
            let terms = coverageTerms(of: query)
            // 剥完只剩停用词＝无从判断，别拿它触发复检
            guard !terms.isEmpty else { return false }
            return !terms.contains { haystack.contains($0) }
        }
    }

    /// 把复检抓回的材料并进首轮结果。
    ///
    /// **交错**而不是接在后面：首轮若已凑够 `maxDocuments` 条，接在后面等于白搜——
    /// 一截断，复检那几条永远进不了提示词，而它们恰恰是来补首轮漏洞的。
    /// 复检排在交错的头一位，它是稀缺的那一方
    static func mergeRecheck(_ original: [SearchResult], _ extra: [SearchResult]) async -> [SearchResult] {
        guard !extra.isEmpty else { return original }
        var merged = interleave([0: extra, 1: original], order: [0, 1])
        // 名单变了得重抓：新挤进前 8 的那几条可能还只有摘要。已有正文的会跳过
        await fillBodies(&merged)
        return merged
    }

    /// URL 归一化，只为去重：去掉 scheme 与末尾斜杠——http/https、带不带斜杠都算同一页。
    /// 不动大小写：路径在多数服务器上是区分大小写的，一并小写会把两个不同页面误判成一个
    static func canonicalURL(_ raw: String) -> String {
        var s = raw.replacingOccurrences(of: #"^https?://"#, with: "",
                                         options: [.regularExpression, .caseInsensitive])
        while s.hasSuffix("/") { s.removeLast() }
        return s.isEmpty ? raw : s
    }

    /// 交错合并并按 URL 去重（同一页被多条查询同时命中很常见）
    static func interleave(_ buckets: [Int: [SearchResult]], order: some Sequence<Int>) -> [SearchResult] {
        let keys = Array(order)
        let depth = keys.compactMap { buckets[$0]?.count }.max() ?? 0
        var seen = Set<String>()
        var merged: [SearchResult] = []
        for rank in 0..<depth {
            for key in keys {
                guard let list = buckets[key], rank < list.count else { continue }
                let item = list[rank]
                guard seen.insert(canonicalURL(item.url)).inserted else { continue }
                merged.append(item)
            }
        }
        return merged
    }

    /// 给会进提示词、却没带正文的那几条补抓页面正文（DeepSeek 偶尔给不出 content）。
    ///
    /// **抓在合并去重之后**（2026-08-07 改）。原来是每条查询搜完就地抓前 4 条，
    /// 两头都不对：3 条查询＝12 次抓取，而最终只有 `maxDocuments` 条能进提示词，
    /// 抓来一堆用不上的；反过来，某条查询里排第 5、交错合并后却入选的，
    /// 到手只有一句摘要——**该抓的没抓，抓了的用不上**。
    /// 按最终名单抓之后，次数更少（封顶 8 次）、覆盖反而更全。
    ///
    /// 已有正文的跳过：DeepSeek 给的 content 是现成的，再抓一遍既慢又可能抓得更差。
    /// 抓失败不影响该条——相关片段仍在，只是少了正文
    static func fillBodies(_ results: inout [SearchResult]) async {
        let count = min(maxDocuments, results.count)
        var fetched = [Int: String]()
        await withTaskGroup(of: (Int, String?).self) { group in
            for index in 0..<count where results[index].body.isEmpty {
                let url = results[index].url
                group.addTask { (index, await fetchPageText(url: url)) }
            }
            for await (index, text) in group {
                if let text { fetched[index] = text }
            }
        }
        for (index, text) in fetched { results[index].body = text }
    }

    /// 抓取网页并提取纯文本正文（尽力而为，失败返回 nil 保留原摘要）。
    ///
    /// URL 来自搜索引擎结果——属于外部可影响的输入，所以抓取前必须过 `SafeWebFetcher`
    /// 的地址判定、重定向复检、大小上限与内容类型白名单，不能直接丢给 URLSession
    static func fetchPageText(url: String, fetcher: SafeWebFetcher = pageFetcher) async -> String? {
        guard let pageURL = URL(string: url) else { return nil }
        guard let text = try? await fetcher.fetchText(url: pageURL, cap: perResultCap),
              !text.isEmpty else { return nil }   // 失败只降级为搜索摘要，不打断整轮对话
        return text
    }

    static func htmlToText(_ html: String) -> String {
        var text = html
        text = text.replacingOccurrences(of: #"<script[\s\S]*?</script>"#,
                                         with: " ", options: .regularExpression)
        text = text.replacingOccurrences(of: #"<style[\s\S]*?</style>"#,
                                         with: " ", options: .regularExpression)
        text = text.replacingOccurrences(of: #"<[^>]+>"#,
                                         with: " ", options: .regularExpression)
        text = decodeEntities(text)
        text = text.replacingOccurrences(of: #"\s+"#,
                                         with: " ", options: .regularExpression)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func decodeEntities(_ text: String) -> String {
        text.replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#x27;", with: "'")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&nbsp;", with: " ")
    }
}
