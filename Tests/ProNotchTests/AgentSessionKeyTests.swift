import XCTest
@testable import ProNotch

/// 会话身份的单一口径：来源 + 规范化 ID。
///
/// 病灶：四家的会话 ID 格式各不相同（Claude 裸 uuid、Codex `rollout-<日期>-<uuid>`、
/// Kimi `session_<uuid>`、Grok 目录名），而 hook 事件报回来的多是裸 uuid。
/// 原实现只好用 `id == key || id.hasSuffix(key)` 模糊比对——它跨不了来源，
/// Claude 的 uuid 完全可能后缀命中 Codex 的文件名。
final class AgentSessionKeyTests: XCTestCase {

    private let uuid = "7aeb4841-a4a3-4b3e-8e74-f99e221c8d6d"

    // MARK: - 规范化

    func testKimi的session前缀与裸uuid收敛到同一个key() {
        // session_index.jsonl 的 sessionId 与目录名都是 `session_<uuid>`（2026-07 实测），
        // 而 hook 的 stdin payload 报的是裸 uuid
        let fromIndex = AgentSessionKey(source: .kimi, rawID: "session_\(uuid)")
        let fromHook = AgentSessionKey(source: .kimi, rawID: uuid)
        XCTAssertEqual(fromIndex, fromHook)
        XCTAssertEqual(fromIndex.id, uuid)
    }

    func testCodex的rollout文件名与裸threadID收敛到同一个key() {
        let fromFile = AgentSessionKey(source: .codex, rawID: "rollout-2026-07-20T14-03-11-\(uuid)")
        let fromHook = AgentSessionKey(source: .codex, rawID: uuid)
        XCTAssertEqual(fromFile, fromHook, "hook 只报裸 thread-id，必须能对上 rollout 文件")
    }

    func testCodex子代理聚合出的agg前缀也收敛() {
        // SessionUsage 在根文件本周没动时会合成 `agg-<根 uuid>`
        XCTAssertEqual(AgentSessionKey(source: .codex, rawID: "agg-\(uuid)"),
                       AgentSessionKey(source: .codex, rawID: uuid))
    }

    func test不是UUID结尾的ID原样保留() {
        let key = AgentSessionKey(source: .grok, rawID: "my-workspace-folder")
        XCTAssertEqual(key.id, "my-workspace-folder", "认不出 UUID 就别乱截，原样留着还能精确匹配")
    }

    func test大小写与空白不影响身份() {
        XCTAssertEqual(AgentSessionKey(source: .claude, rawID: "  \(uuid.uppercased())  "),
                       AgentSessionKey(source: .claude, rawID: uuid))
    }

    func test同一UUID不同来源是两个key() {
        XCTAssertNotEqual(AgentSessionKey(source: .claude, rawID: uuid),
                          AgentSessionKey(source: .kimi, rawID: "session_\(uuid)"),
                          "四家的 UUID 空间彼此独立，撞号是可能的，必须靠来源分开")
    }

    // MARK: - 宿主映射持久化

    func test宿主映射编码解码往返() {
        let hosts: [AgentSessionKey: String] = [
            AgentSessionKey(source: .claude, rawID: uuid): "com.apple.Terminal",
            AgentSessionKey(source: .codex, rawID: uuid): "com.microsoft.VSCode",
        ]
        let restored = AgentHostStore.decodeHosts(AgentHostStore.encodeHosts(hosts))
        XCTAssertEqual(restored, hosts, "同 UUID 不同来源存成两条，回来还得是两条")
    }

    func test旧格式的裸ID宿主记录被丢弃() {
        let restored = AgentHostStore.decodeHosts([uuid: "com.apple.Terminal"])
        XCTAssertTrue(restored.isEmpty,
                      "旧记录不带来源，猜错会把跳转指到别家 App；丢掉即可，下次 hook 就补回来")
    }
}

/// hook 报来的宿主按「来源 + 会话」记账，跨来源不串台
@MainActor
final class AgentHostRoutingTests: XCTestCase {

    private let uuid = "7aeb4841-a4a3-4b3e-8e74-f99e221c8d6d"
    private let storeKey = "agentHostBySession"
    private var saved: Any?

    override func setUp() {
        super.setUp()
        saved = UserDefaults.standard.object(forKey: storeKey)
        UserDefaults.standard.removeObject(forKey: storeKey)
    }

    override func tearDown() {
        if let saved {
            UserDefaults.standard.set(saved, forKey: storeKey)
        } else {
            UserDefaults.standard.removeObject(forKey: storeKey)
        }
        super.tearDown()
    }

    func testClaude的宿主不得记到同UUID的Codex会话上() {
        let store = AgentHostStore()
        store.recordHost(session: uuid, source: .claude, host: "com.apple.Terminal")
        XCTAssertEqual(store.knownHost(for: uuid, source: .claude), "com.apple.Terminal")
        XCTAssertNil(store.knownHost(for: uuid, source: .codex), "同 UUID 的 Codex 会话不该被误认")
    }

    func testCodex裸threadID与rollout文件名是同一个会话() {
        let store = AgentHostStore()
        store.recordHost(session: "rollout-2026-07-20T14-03-11-\(uuid)", source: .codex,
                         host: "com.microsoft.VSCode")
        XCTAssertEqual(store.knownHost(for: uuid, source: .codex), "com.microsoft.VSCode",
                       "规范化之后裸 thread-id 与 rollout 文件名是同一个键")
    }

    func test空宿主不冲掉之前抓对的() {
        let store = AgentHostStore()
        store.recordHost(session: uuid, source: .claude, host: "md.obsidian")
        store.recordHost(session: uuid, source: .claude, host: "")
        store.recordHost(session: uuid, source: .claude, host: nil)
        XCTAssertEqual(store.knownHost(for: uuid, source: .claude), "md.obsidian")
    }

    func test宿主映射跨重启保留() {
        AgentHostStore().recordHost(session: uuid, source: .claude, host: "com.apple.Terminal")
        XCTAssertEqual(AgentHostStore().knownHost(for: uuid, source: .claude), "com.apple.Terminal",
                       "新实例要能读回上次持久化的映射")
    }
}
