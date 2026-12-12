import Foundation

/// Agent 完成提醒的两样旁路数据：每个会话跑在哪个宿主 App 里、对话叫什么。
///
/// 原先是刘海「Agent」会话页的数据源（扫四家 transcript 列近期会话），
/// 2026-12-11 大梁老师砍掉那一页后，只留完成提醒还在用的这两样：
/// - 宿主映射：hook 偶发抓不到宿主时，复用该会话之前抓对过的那个（光晕熄灭、点卡跳转都靠它）；
/// - 对话名：收工那一刻现读磁盘，卡面显示对话名而不是一两个字母的目录名
@MainActor
final class AgentHostStore {
    // 以 AgentSessionKey(来源 + 规范化 ID) 为键：Codex 的 hook 只报裸 thread-id，
    // 规范化后跨来源也是精确相等，不会把 Claude 的 uuid 认成 Codex 的会话
    private var hostBySession: [AgentSessionKey: String] = [:]   // 宿主 App bundle id;持久化、跨重启保留
    private static let hostStoreKey = "agentHostBySession"

    init() {
        // 恢复持久化的宿主映射:上次运行采集到的 host 仍可复用,不必等本次再收工一次
        hostBySession = Self.decodeHosts(UserDefaults.standard.dictionary(forKey: Self.hostStoreKey) as? [String: String])
    }

    /// 记下 hook 报来的宿主（空的不记，免得冲掉之前抓对的）
    func recordHost(session: String, source: AgentKind, host: String?) {
        guard !session.isEmpty, let host, !host.isEmpty else { return }
        hostBySession[AgentSessionKey(source: source, rawID: session)] = host
        UserDefaults.standard.set(Self.encodeHosts(hostBySession), forKey: Self.hostStoreKey)
    }

    /// 该会话已知的宿主 App bundle id（hook 曾抓对并持久化过的）——供 host 偶发抓空时复用，
    /// 不盲目回退桌面版：Claudian/SDK 起的 claude 进程有时没挂在 Obsidian 进程链下、detect_host 抓空
    func knownHost(for session: String, source: AgentKind) -> String? {
        guard !session.isEmpty else { return nil }
        return hostBySession[AgentSessionKey(source: source, rawID: session)]
    }

    // MARK: - 宿主映射的持久化编码

    nonisolated static func encodeHosts(_ hosts: [AgentSessionKey: String]) -> [String: String] {
        Dictionary(uniqueKeysWithValues: hosts.map { ($0.key.storageKey, $0.value) })
    }

    /// 旧版本存的是不带来源的裸 ID，认不出来就丢：这张表只是跳转用的便利缓存，
    /// 下次 hook 事件就能补回来，不值得为它猜来源、猜错反而把跳转指到别家 App
    nonisolated static func decodeHosts(_ raw: [String: String]?) -> [AgentSessionKey: String] {
        var out: [AgentSessionKey: String] = [:]
        for (k, v) in raw ?? [:] {
            if let key = AgentSessionKey(storageKey: k) { out[key] = v }
        }
        return out
    }

    // MARK: - 对话名

    /// Claude 会话标题：custom-title 行随改名/自动命名反复写，取最后一条（实测距末尾 0–31KB，
    /// 512KB 窗口余量充足）。用字节标记从后往前定位、只解析命中的那一行
    private nonisolated static func claudeCustomTitle(_ file: URL) -> String? {
        guard let tail = readTail(file, bytes: 512 * 1024),
              let hit = tail.range(of: "\"type\":\"custom-title\"", options: .backwards) else { return nil }
        let lineStart = tail[..<hit.lowerBound].lastIndex(of: "\n").map(tail.index(after:)) ?? tail.startIndex
        let lineEnd = tail[hit.upperBound...].firstIndex(of: "\n") ?? tail.endIndex
        guard let obj = try? JSONSerialization.jsonObject(with: Data(tail[lineStart..<lineEnd].utf8)) as? [String: Any],
              let t = obj["customTitle"] as? String, !t.isEmpty else { return nil }
        return t
    }

    /// 尾部窗口没有 custom-title 时的头部兜底：头 16KB 内优先找早期的 custom-title
    /// （自动命名多发生在首轮回复后，常落在头部），仍没有才退回首句 user prompt
    private nonisolated static func claudeHeadTitle(_ file: URL) -> String? {
        guard let head = readHead(file, bytes: 16 * 1024) else { return nil }
        var prompt: String?
        for raw in head.split(separator: "\n") {
            guard let data = raw.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            switch obj["type"] as? String {
            case "custom-title":
                if let t = obj["customTitle"] as? String, !t.isEmpty { return t }
            case "user" where prompt == nil:
                guard let msg = obj["message"] as? [String: Any] else { continue }
                var candidate: String?
                if let s = msg["content"] as? String { candidate = s }
                else if let arr = msg["content"] as? [[String: Any]] {
                    for b in arr where (b["type"] as? String) == "text" {
                        if let t = b["text"] as? String { candidate = t; break }
                    }
                }
                // 斜杠命令封装抽命令名（/xxx）；抽不出的标签杂讯保持 nil → 继续找下一条真人消息
                prompt = candidate.flatMap { SessionUsage.cleanUserPrompt($0) }
            default: break
            }
        }
        return prompt
    }

    /// 完成提醒卡用的对话名：收工那一刻现读磁盘。
    /// Codex 查 session_index.jsonl 的 thread_name；Claude 找 ~/.claude/projects/*/<session>.jsonl 取会话标题或首句。
    /// Kimi/Grok 返回 nil，由调用方退回 hook 载荷里的项目名
    nonisolated static func conversationTitle(source: AgentKind, session: String) -> String? {
        guard !session.isEmpty else { return nil }
        switch source {
        case .codex:
            return titleize(loadCodexThreadNames()[session])
        case .claude:
            let fm = FileManager.default
            let root = fm.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects")
            guard let dirs = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return nil }
            for dir in dirs {
                let file = dir.appendingPathComponent(session + ".jsonl")
                if fm.fileExists(atPath: file.path) { return titleize(claudeCustomTitle(file) ?? claudeHeadTitle(file)) }
            }
            return nil
        default:
            return nil
        }
    }

    /// Codex 对话名映射：~/.codex/session_index.jsonl 的 id → thread_name（一次读入）
    private nonisolated static func loadCodexThreadNames() -> [String: String] {
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/session_index.jsonl")
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [:] }
        var out: [String: String] = [:]
        for raw in text.split(separator: "\n") {
            guard let data = raw.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let id = obj["id"] as? String,
                  let name = obj["thread_name"] as? String, !name.isEmpty else { continue }
            out[id] = name
        }
        return out
    }

    /// 对话名清洗：去换行、trim、超 40 字截断
    private nonisolated static func titleize(_ text: String?) -> String? {
        guard var t = text?.replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        if t.count > 40 { t = String(t.prefix(40)) + "…" }
        return t
    }

    /// 只读文件尾部 bytes 字节(大 transcript 防整读);截断处可能砍在多字节中间,用容错解码
    private nonisolated static func readTail(_ url: URL, bytes: Int) -> String? {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? fh.close() }
        guard let size = try? fh.seekToEnd() else { return nil }
        let offset = size > UInt64(bytes) ? size - UInt64(bytes) : 0
        try? fh.seek(toOffset: offset)
        guard let data = try? fh.readToEnd() else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    private nonisolated static func readHead(_ url: URL, bytes: Int) -> String? {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? fh.close() }
        guard let data = try? fh.read(upToCount: bytes) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}
