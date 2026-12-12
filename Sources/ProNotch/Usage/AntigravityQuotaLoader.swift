import Foundation

// MARK: - Antigravity：问本机 agy CLI 的 usage 命令

/// Antigravity 的额度按「模型组」分：Gemini 一组、Claude / GPT 一组，每组各有 5 小时窗和周窗。
/// 取数走官方 CLI：`agy usage --json`（2026-12 实测 agy 1.5.x）——它自己从钥匙串拿登录态、
/// 自己刷新 token，ProNotch 不碰凭据，也就不会触发钥匙串授权弹框。
/// 返回结构：command.data.groups[] → { name, buckets[] → { window: "5h"/"weekly", remaining_fraction, reset_time } }。
/// 一次约 6 秒（CLI 要拉起自带的 language server），只在刷新时跑，不常驻。
enum AntigravityQuotaLoader {
    /// agy CLI 的数据目录：既是「已安装」判据之一（AgentKind.installMarkers），也说明装过 CLI
    static var cliDataDir: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".gemini/antigravity-cli")
    }

    /// agy 的常见安装位置（官方安装脚本放 ~/.local/bin；Homebrew 两种前缀兜底）。
    /// 不走 PATH：从 Dock 启动的 App 拿不到用户 shell 的 PATH
    static var executable: String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return ["\(home)/.local/bin/agy", "/opt/homebrew/bin/agy", "/usr/local/bin/agy"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// 拿不到数据的落地口径同其他家：确定性的原因（没装、没登录）给 error 让界面说明白；
    /// 偶发失败（超时、输出异常）返回 nil，UsageStore 保持上一轮数字不动
    static func load() async -> ServiceQuota? {
        guard let exe = executable else {
            return ServiceQuota(error: "未找到 Antigravity 命令行 agy，安装后即可查看额度")
        }
        guard let data = await run(exe, ["usage", "--json"], timeout: 30) else { return nil }
        return parse(data)
    }

    /// 解析 `agy usage --json` 的输出（纯函数，便于测试）
    static func parse(_ data: Data) -> ServiceQuota? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let groups = ((root["command"] as? [String: Any])?["data"] as? [String: Any])?["groups"] as? [[String: Any]] ?? []
        guard !groups.isEmpty else {
            // 没有额度组：多半是没登录（CLI 回一句提示），其余情况当偶发失败处理
            let text = (root["response"] as? String ?? "").lowercased()
            return text.contains("log") || text.contains("sign")
                ? ServiceQuota(error: "未登录 Antigravity：在终端运行 agy login")
                : nil
        }
        // 每组的窗口按时长升序（5h 在前、周在后），与其他家的行序一致
        let perGroup: [[QuotaWindow]] = groups.map { g in
            let name = shortGroupName(g["name"] as? String ?? "")
            let buckets = g["buckets"] as? [[String: Any]] ?? []
            return buckets.compactMap { b -> QuotaWindow? in
                guard let minutes = windowMinutes(b["window"] as? String) else { return nil }
                let remaining = (b["remaining_fraction"] as? NSNumber)?.doubleValue
                return QuotaWindow(usedPercent: remaining.map { max(0, min(100, (1 - $0) * 100)) },
                                   usedTokens: nil,
                                   resetsAt: (b["reset_time"] as? String).flatMap(ISO8601Flex.parse),
                                   windowMinutes: minutes, isEstimate: false, scopeName: nil, group: name)
            }.sorted { $0.windowMinutes < $1.windowMinutes }
        }
        // 第一组（Gemini）进主窗位：菜单栏收起态露它的周额度；其余组列在后面
        let first = perGroup.first ?? []
        var q = ServiceQuota(primary: first.first,
                             secondary: first.count > 1 ? first.last : nil,
                             dataAt: Date())
        q.scopedWindows = Array(first.dropFirst(2)) + perGroup.dropFirst().flatMap { $0 }
        return q
    }

    /// 「Gemini Models」→「Gemini」，「Claude and GPT models」→「Claude」：面板行宽有限，取组名首词
    static func shortGroupName(_ name: String) -> String {
        name.split(separator: " ").first.map(String.init) ?? name
    }

    /// CLI 的窗口标识 → 分钟数："5h" / "weekly" / "daily" / "monthly"，以及 "<n>h"、"<n>d" 通式
    static func windowMinutes(_ w: String?) -> Int? {
        guard let w = w?.lowercased() else { return nil }
        switch w {
        case "weekly": return 10080
        case "daily": return 1440
        case "monthly": return 43200
        default:
            guard let unit = w.last, let n = Int(w.dropLast()) else { return nil }
            if unit == "h" { return n * 60 }
            if unit == "d" { return n * 1440 }
            if unit == "m" { return n }
            return nil
        }
    }

    /// 跑一次 agy，超时就杀掉。工作目录放临时目录——CLI 会把当前目录当工作区初始化，
    /// 别让它在用户目录里建东西；关掉自动更新，查额度不该顺带下载新版
    private static func run(_ exe: String, _ args: [String], timeout: TimeInterval) async -> Data? {
        await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .utility).async {
                let task = Process()
                task.executableURL = URL(fileURLWithPath: exe)
                task.arguments = args
                task.currentDirectoryURL = FileManager.default.temporaryDirectory
                var env = ProcessInfo.processInfo.environment
                env["AGY_CLI_DISABLE_AUTO_UPDATE"] = "1"
                task.environment = env
                let out = Pipe()
                task.standardOutput = out
                task.standardError = FileHandle.nullDevice
                task.standardInput = FileHandle.nullDevice
                do { try task.run() } catch { cont.resume(returning: nil); return }
                let killer = DispatchWorkItem { if task.isRunning { task.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
                // 先读干管道再等退出，避免输出写满缓冲区时互相等死
                let data = out.fileHandleForReading.readDataToEndOfFile()
                task.waitUntilExit()
                killer.cancel()
                // 退出码不作数：没登录时 CLI 可能非零退出但仍回 JSON 提示，交给 parse 判断
                cont.resume(returning: data.isEmpty ? nil : data)
            }
        }
    }
}
