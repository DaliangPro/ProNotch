import XCTest
@testable import ProNotch

/// 联网搜索只走 DeepSeek Search API（2026-11-30 大梁老师定），Key 借 DeepSeek 服务商那把。
/// 契约按 api-docs.deepseek.com/guides/search 核对：POST /v1/tools/search，Bearer 认证，
/// body {query, count, ori_question, need_content}，返回 {results:[...]}
final class DeepSeekSearchTests: XCTestCase {

    private func body(of request: URLRequest) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
    }

    private let fixedNow: Date = {
        var c = DateComponents()
        c.calendar = Calendar(identifier: .gregorian)
        c.year = 2026; c.month = 11; c.day = 30; c.hour = 12
        return c.date!
    }()

    // MARK: - 请求

    func test请求打向官方搜索端点且带Bearer() throws {
        let r = try WebSearch.makeRequest(query: "苹果 M5", key: " sk-x ", question: "M5 芯片怎么样")
        XCTAssertEqual(r.url?.absoluteString, "https://api.deepseek.com/v1/tools/search")
        XCTAssertEqual(r.httpMethod, "POST")
        XCTAssertEqual(r.value(forHTTPHeaderField: "Authorization"), "Bearer sk-x", "Key 两头的空白要剥掉")
        let b = try body(of: r)
        XCTAssertEqual(b["query"] as? String, "苹果 M5")
        XCTAssertEqual(b["count"] as? Int, WebSearch.resultsPerQuery)
        XCTAssertEqual(b["need_content"] as? Bool, true, "要正文，省掉我们自己逐页抓")
        XCTAssertEqual(b["ori_question"] as? String, "M5 芯片怎么样")
    }

    /// 没有 DeepSeek 服务商＝没 Key：就地抛错、不触网
    func test空Key就地抛错() {
        XCTAssertThrowsError(try WebSearch.makeRequest(query: "q", key: "  "))
    }

    /// ori_question 官方上限 128 字；超了会被 400 拒掉，宁可截断
    func test原问题超长被截到上限() throws {
        let long = String(repeating: "问", count: 300)
        let b = try body(of: WebSearch.makeRequest(query: "q", key: "k", question: long))
        XCTAssertEqual((b["ori_question"] as? String)?.count, WebSearch.queryLimit)
    }

    func test原问题为空就不传() throws {
        let b = try body(of: WebSearch.makeRequest(query: "q", key: "k", question: "  "))
        XCTAssertNil(b["ori_question"])
    }

    // MARK: - 时效

    /// DeepSeek 没有单独的时效字段，用查询词里的 after: 运算符
    func test时效翻成after运算符() {
        XCTAssertEqual(WebSearch.scopedQuery("q", timeRange: "day", now: fixedNow), "q after:2026-11-29")
        XCTAssertEqual(WebSearch.scopedQuery("q", timeRange: "week", now: fixedNow), "q after:2026-11-23")
        XCTAssertEqual(WebSearch.scopedQuery("q", timeRange: "month", now: fixedNow), "q after:2026-10-30")
        XCTAssertEqual(WebSearch.scopedQuery("q", timeRange: "year", now: fixedNow), "q after:2025-11-30")
    }

    func test不限时效或未知值不加运算符() {
        XCTAssertEqual(WebSearch.scopedQuery(" q ", timeRange: nil, now: fixedNow), "q")
        XCTAssertEqual(WebSearch.scopedQuery("q", timeRange: "乱填", now: fixedNow), "q")
    }

    /// 总长（含运算符）不许超过 128：先截查询词，运算符必须保住
    func test超长查询截断但保住运算符() {
        let q = WebSearch.scopedQuery(String(repeating: "词", count: 200), timeRange: "week", now: fixedNow)
        XCTAssertEqual(q.count, WebSearch.queryLimit)
        XCTAssertTrue(q.hasSuffix(" after:2026-11-23"))
    }

    // MARK: - 解析

    func test摘要当相关片段_正文与日期各归各位() throws {
        let json = #"""
        {"results":[{"title":"标题","url":"https://a.com/x","snippet":"短摘","summary":"长摘要",
          "content":"整页正文","site_name":"A 站","date":"2026-11-20T08:00:00Z","rerank_score":2.1}]}
        """#
        let r = try WebSearch.parseResults(Data(json.utf8))
        XCTAssertEqual(r.count, 1)
        XCTAssertEqual(r[0].title, "标题")
        XCTAssertEqual(r[0].highlights, "长摘要", "summary 专供模型读，优先于 snippet")
        XCTAssertEqual(r[0].body, "整页正文")
        XCTAssertEqual(r[0].published, "2026-11-20T08:00:00Z")
    }

    func test缺字段时逐级回退() throws {
        let json = #"""
        {"results":[{"title":"","url":"https://b.com","snippet":"只有短摘","summary":"","content":"",
          "site_name":"B 站","date":null},
          {"title":"没网址","url":""}]}
        """#
        let r = try WebSearch.parseResults(Data(json.utf8))
        XCTAssertEqual(r.count, 1, "没网址的条目来源行没法显示，丢掉")
        XCTAssertEqual(r[0].title, "B 站", "标题空就退站点名")
        XCTAssertEqual(r[0].highlights, "只有短摘")
        XCTAssertEqual(r[0].body, "", "没正文留空，交给 fillBodies 补抓")
        XCTAssertNil(r[0].published)
    }

    func test正文按单条上限截断() throws {
        let huge = String(repeating: "字", count: WebSearch.perResultCap + 500)
        let json = "{\"results\":[{\"title\":\"t\",\"url\":\"https://c.com\",\"content\":\"\(huge)\"}]}"
        XCTAssertEqual(try WebSearch.parseResults(Data(json.utf8))[0].body.count, WebSearch.perResultCap)
    }

    /// 没搜到是空数组，不算错：上层按「没资料」直接答，不弹红字
    func test空结果不抛错() throws {
        XCTAssertTrue(try WebSearch.parseResults(Data(#"{"results":[]}"#.utf8)).isEmpty)
    }

    func test格式异常抛错() {
        XCTAssertThrowsError(try WebSearch.parseResults(Data("<html>".utf8)))
        XCTAssertThrowsError(try WebSearch.parseResults(Data(#"{"data":[]}"#.utf8)))
    }

    // MARK: - 错误说法

    func test常见错误直说怎么办() {
        XCTAssertTrue(WebSearch.errorMessage(status: 402, data: Data()).contains("余额不足"))
        XCTAssertTrue(WebSearch.errorMessage(status: 401, data: Data()).contains("Key"))
        let body = Data(#"{"error":{"message":"bad query","type":"invalid_request_error"}}"#.utf8)
        XCTAssertEqual(WebSearch.errorMessage(status: 400, data: body), "DeepSeek 搜索 HTTP 400 bad query")
    }

    // MARK: - 认哪套服务商

    private func provider(_ url: String) -> APIProvider {
        APIProvider(name: "", baseURL: url, model: "m", keychainAccount: "a")
    }

    func test按域名认DeepSeek() {
        XCTAssertTrue(ChatStore.isDeepSeek(provider("https://api.deepseek.com")))
        XCTAssertTrue(ChatStore.isDeepSeek(provider("https://api.deepseek.com/v1/")))
        XCTAssertTrue(ChatStore.isDeepSeek(provider("api.deepseek.com")), "没写 https:// 也认")
        XCTAssertFalse(ChatStore.isDeepSeek(provider("https://dashscope.aliyuncs.com/compatible-mode/v1")))
        XCTAssertFalse(ChatStore.isDeepSeek(provider("https://deepseek.com.evil.example")), "仿冒域名不认")
        XCTAssertFalse(ChatStore.isDeepSeek(provider("")))
    }
}
