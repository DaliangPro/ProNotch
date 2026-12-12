import AppKit
import ServiceManagement
import SwiftUI

/// 应用设置：开机自启（SMAppService 登录项）
@MainActor
final class SettingsStore: ObservableObject {
    @Published var launchAtLogin: Bool {
        didSet {
            // 与系统真实状态一致时不重复写入（也防回滚时递归）
            guard launchAtLogin != (Self.serviceStatus == .enabled) else { return }
            applyLaunchAtLogin()
        }
    }
    @Published private(set) var loginItemHint: String?

    /// 打开设置窗口时要求定位到的分区（SettingsSection 的 rawValue，如 "AI 闪问"）；
    /// 由刘海内入口（如模型切换器「API 设置…」）置值，SettingsView 显示后消费并清空
    @Published var pendingSection: String?

    /// 当前屏幕有全屏应用时隐藏整个刘海（默认开启：外接屏假刘海会遮挡全屏内容）
    @Published var hideNotchInFullscreen: Bool {
        didSet {
            UserDefaults.standard.set(hideNotchInFullscreen,
                                      forKey: PrefKey.hideNotchInFullscreen)
            // 通知刘海窗口立即按新设置重判一次
            NotificationCenter.default.post(
                name: .proNotchFullscreenSettingChanged, object: nil)
        }
    }

    /// 刘海显示在哪些屏幕（默认全部屏幕）
    @Published var notchScreenMode: NotchScreenMode {
        didSet {
            UserDefaults.standard.set(notchScreenMode.rawValue, forKey: PrefKey.notchScreenMode)
            // 通知 AppDelegate 按新设置重建刘海窗口
            NotificationCenter.default.post(
                name: .proNotchScreenModeChanged, object: nil)
        }
    }

    private static var serviceStatus: SMAppService.Status {
        SMAppService.mainApp.status
    }

    // MARK: - 收起态刘海两侧功能区
    /// 内置屏（真刘海）左/右功能区内容（none 关闭该侧）；变更即持久化并通知刘海窗口调整收起态宽度
    @Published var leftSlot: NotchSlot {
        didSet {
            UserDefaults.standard.set(leftSlot.rawValue, forKey: PrefKey.notchLeftSlot)
            NotificationCenter.default.post(
                name: .proNotchSlotSettingsChanged, object: nil)
        }
    }
    @Published var rightSlot: NotchSlot {
        didSet {
            UserDefaults.standard.set(rightSlot.rawValue, forKey: PrefKey.notchRightSlot)
            NotificationCenter.default.post(
                name: .proNotchSlotSettingsChanged, object: nil)
        }
    }
    /// 外接屏（假刘海）的左/右槽位，与内置屏（上面的 leftSlot/rightSlot）各管各的
    ///（大梁老师 2026-12-10：有些信息只想放在某一块屏上，不要两块屏必须同步）。
    /// 首次读取时沿用内置屏的选择，升级后两块屏显示的东西不变
    @Published var externalLeftSlot: NotchSlot {
        didSet {
            UserDefaults.standard.set(externalLeftSlot.rawValue, forKey: PrefKey.notchExternalLeftSlot)
            NotificationCenter.default.post(
                name: .proNotchSlotSettingsChanged, object: nil)
        }
    }
    @Published var externalRightSlot: NotchSlot {
        didSet {
            UserDefaults.standard.set(externalRightSlot.rawValue, forKey: PrefKey.notchExternalRightSlot)
            NotificationCenter.default.post(
                name: .proNotchSlotSettingsChanged, object: nil)
        }
    }

    /// 某类屏的左右槽位：inside = 外接屏假刘海（内容收进刘海里），否则为内置屏
    func slots(inside: Bool) -> (left: NotchSlot, right: NotchSlot) {
        inside ? (externalLeftSlot, externalRightSlot) : (leftSlot, rightSlot)
    }

    /// 该类屏任一侧开启即认为功能区激活
    func sideSlotsActive(inside: Bool) -> Bool {
        let s = slots(inside: inside)
        return s.left != .none || s.right != .none
    }

    /// 时钟槽位显示哪个时区（大梁老师 2026-08-04）。默认跟随系统
    @Published var clockZone: ClockZone {
        didSet { UserDefaults.standard.set(clockZone.rawValue, forKey: PrefKey.clockZone) }
    }


    // MARK: - 恶劣天气预警
    /// 预警总开关（默认开）。关闭即停 AppDelegate 的 900 秒兜底定时器——
    /// 预警扫描是那个定时器唯一的存在理由（大卡/槽位天气各有自己的按需刷新）
    @Published var weatherAlertsEnabled: Bool {
        didSet {
            UserDefaults.standard.set(weatherAlertsEnabled, forKey: WeatherAlertType.masterKey)
            NotificationCenter.default.post(
                name: .proNotchWeatherAlertSettingsChanged, object: nil)
        }
    }
    /// 预警类型多选（默认五类全选）；清空等效关闭，但总开关状态各自保留
    @Published var weatherAlertTypes: Set<WeatherAlertType> {
        didSet {
            UserDefaults.standard.set(weatherAlertTypes.map(\.rawValue).sorted(),
                                      forKey: WeatherAlertType.typesKey)
            NotificationCenter.default.post(
                name: .proNotchWeatherAlertSettingsChanged, object: nil)
        }
    }

    // MARK: - 组件页卡片显示（内部开关，独立于收起态两侧槽位「外面」）
    /// 展开面板「组件」页是否显示内存卡（默认开）。这是「内部开关」——只管展开面板里
    /// 那张卡显不显示，与收起态刘海两侧槽位（leftSlot/rightSlot）完全独立（大梁老师定）。
    /// 关 = 组件页不渲染内存卡、停其定时刷新（真停机）
    @Published var memoryWidgetEnabled: Bool {
        didSet {
            UserDefaults.standard.set(memoryWidgetEnabled, forKey: PrefKey.memoryWidgetEnabled)
            NotificationCenter.default.post(
                name: .proNotchWidgetVisibilityChanged, object: nil)
        }
    }
    /// 组件页是否显示磁盘卡（默认开）。同为「内部开关」：关 = 不渲染、不采样
    @Published var diskWidgetEnabled: Bool {
        didSet {
            UserDefaults.standard.set(diskWidgetEnabled, forKey: PrefKey.diskWidgetEnabled)
            NotificationCenter.default.post(
                name: .proNotchWidgetVisibilityChanged, object: nil)
        }
    }
    /// 展开面板「组件」页是否显示天气卡（默认开）。同为「内部开关」，与预警（弹出式）、
    /// 收起态槽位各自独立
    /// 时钟卡显不显示在组件页。时钟是功能组件的一员（大梁老师 2026-08-05 纠正：
    /// 我起初只把它做成侧栏槽位、时区设置还塞在侧栏区——那是设计错了。
    /// 内存/天气的形态才是标准：组件页有卡、可选进侧栏、设置自成一区）
    @Published var clockWidgetEnabled: Bool {
        didSet {
            UserDefaults.standard.set(clockWidgetEnabled, forKey: PrefKey.clockWidgetEnabled)
            NotificationCenter.default.post(name: .proNotchWidgetVisibilityChanged, object: nil)
        }
    }

    /// 组件页时钟卡上并排显示哪几个城市（侧栏只显一个，见 clockZone）。
    /// 有序数组而非集合：卡上的排列顺序就是这个顺序，用户能自己排
    @Published var clockCardZones: [ClockZone] {
        didSet {
            UserDefaults.standard.set(clockCardZones.map(\.rawValue), forKey: PrefKey.clockCardZones)
        }
    }

    @Published var weatherWidgetEnabled: Bool {
        didSet {
            UserDefaults.standard.set(weatherWidgetEnabled, forKey: PrefKey.weatherWidgetEnabled)
            NotificationCenter.default.post(
                name: .proNotchWidgetVisibilityChanged, object: nil)
        }
    }
    /// 组件页是否还有可见卡片（供 NotchViewModel 判「组件」页显隐，静态读避免耦合实例）。
    /// 无存值兜底 true——新键未注册时保守显示，不让首帧误判成隐藏
    nonisolated static func anyWidgetVisible() -> Bool {
        let d = UserDefaults.standard
        let mem = d.object(forKey: PrefKey.memoryWidgetEnabled) as? Bool ?? true
        let disk = d.object(forKey: PrefKey.diskWidgetEnabled) as? Bool ?? true
        let wea = d.object(forKey: PrefKey.weatherWidgetEnabled) as? Bool ?? true
        let clk = d.object(forKey: PrefKey.clockWidgetEnabled) as? Bool ?? false
        return mem || disk || wea || clk
    }

    // MARK: - 音量 / 亮度 HUD
    /// 用刘海里的提示条顶替系统那块弹在屏幕正中的音量方块（默认关）。
    /// 开 = 接管音量键（含静音键）；关 = 拦截真卸载，按键原样交回系统。
    /// 默认关是有意的：接管键盘属于用户该自己点头的事，装完就替他做主不合适
    @Published var volumeHUDEnabled: Bool {
        didSet {
            UserDefaults.standard.set(volumeHUDEnabled, forKey: PrefKey.volumeHUDEnabled)
            NotificationCenter.default.post(
                name: .proNotchSystemHUDSettingsChanged, object: nil)
        }
    }
    /// 同上，管亮度键。两个通道各管各的键：只开音量时亮度键完全不经过我们
    @Published var brightnessHUDEnabled: Bool {
        didSet {
            UserDefaults.standard.set(brightnessHUDEnabled, forKey: PrefKey.brightnessHUDEnabled)
            NotificationCenter.default.post(
                name: .proNotchSystemHUDSettingsChanged, object: nil)
        }
    }

    /// 剪贴板历史记录开关（默认开）。关 = 停 0.5 秒轮询（真停机），已有历史保留可看；
    /// 清历史是独立按钮的职责——误关开关不丢数据（大梁老师定）
    @Published var clipboardEnabled: Bool {
        didSet {
            UserDefaults.standard.set(clipboardEnabled, forKey: PrefKey.clipboardEnabled)
            NotificationCenter.default.post(
                name: .proNotchClipboardEnabledChanged, object: nil)
        }
    }

    /// 剪贴板历史保留条数
    @Published var clipboardLimit: Int {
        didSet {
            UserDefaults.standard.set(clipboardLimit, forKey: PrefKey.clipboardLimit)
            // 通知剪贴板数据源立即按新上限裁剪
            NotificationCenter.default.post(
                name: .proNotchClipboardLimitChanged, object: nil)
        }
    }

    static let clipboardLimitOptions = [50, 100, 200, 500]

    /// 超级截图全局快捷键（nil = 未设置）；变更后通知 AppDelegate 重新注册
    @Published var screenshotShortcut: ScreenshotShortcut? {
        didSet {
            if let s = screenshotShortcut, let data = try? JSONEncoder().encode(s) {
                UserDefaults.standard.set(data, forKey: PrefKey.screenshotShortcut)
            } else {
                UserDefaults.standard.removeObject(forKey: PrefKey.screenshotShortcut)
            }
            NotificationCenter.default.post(
                name: .proNotchScreenshotShortcutChanged, object: nil)
        }
    }

    /// 剪贴板切换器全局快捷键（nil = 未设置）；变更后通知 AppDelegate 重新注册
    @Published var clipboardShortcut: ScreenshotShortcut? {
        didSet {
            if let s = clipboardShortcut, let data = try? JSONEncoder().encode(s) {
                UserDefaults.standard.set(data, forKey: PrefKey.clipboardShortcut)
            } else {
                UserDefaults.standard.removeObject(forKey: PrefKey.clipboardShortcut)
            }
            NotificationCenter.default.post(
                name: .proNotchClipboardShortcutChanged, object: nil)
        }
    }

    /// AI 闪问全局快捷键（nil = 未设置）：按下从刘海弹出对话页；变更后通知 AppDelegate 重新注册
    @Published var chatShortcut: ScreenshotShortcut? {
        didSet {
            if let s = chatShortcut, let data = try? JSONEncoder().encode(s) {
                UserDefaults.standard.set(data, forKey: PrefKey.chatShortcut)
            } else {
                UserDefaults.standard.removeObject(forKey: PrefKey.chatShortcut)
            }
            NotificationCenter.default.post(
                name: .proNotchChatShortcutChanged, object: nil)
        }
    }

    // MARK: - 翻译（超级截图原位翻译）
    @Published var translateTargetLang: String { didSet { UserDefaults.standard.set(translateTargetLang, forKey: PrefKey.translateTargetLang) } }
    /// true = 跟着闪问当前接口走；false = 用 translateProviderID 指定的那套。
    /// 2026-09-22 起闪问与翻译共用同一个接口池（大梁老师定：一边配了另一边直接选），
    /// 翻译不再有自己的多套存档，老存档由 ChatStore 首启并入池子
    @Published var translateUseChatAPI: Bool { didSet { UserDefaults.standard.set(translateUseChatAPI, forKey: PrefKey.translateUseChatAPI) } }
    /// 翻译单独指定的服务商（AI 模型配置页那批里的一家）。nil 或找不到都退回跟闪问
    @Published var translateProviderID: UUID? {
        didSet { UserDefaults.standard.set(translateProviderID?.uuidString ?? "", forKey: PrefKey.translateProviderID) }
    }
    /// 翻译用的模型名（每个功能各选各的模型，不借服务商上那个）。空 = 用该服务商当前模型
    @Published var translateModel: String { didSet { UserDefaults.standard.set(translateModel, forKey: PrefKey.translateModel) } }
    /// 并行加速：长文按块并发翻译（默认开）；接口对并发限流严格时可关掉走单请求
    @Published var translateParallel: Bool { didSet { UserDefaults.standard.set(translateParallel, forKey: PrefKey.translateParallel) } }
    /// 翻译引擎：system=系统翻译（macOS 15+，本机离线毫秒级）；ai=自填 AI 接口。系统引擎失败自动降级 AI
    @Published var translateEngine: String { didSet { UserDefaults.standard.set(translateEngine, forKey: PrefKey.translateEngine) } }
    /// 翻译提示词（可编辑）；其中 {lang} 翻译时替换为目标语言
    @Published var translatePrompt: String { didSet { UserDefaults.standard.set(translatePrompt, forKey: PrefKey.translatePrompt) } }
    /// 深度思考（DeepSeek 等混合模型的 thinking 开关）。
    /// 默认开＝什么都不发，随服务端默认走——只有关掉时才在请求体里加 `thinking:{type:disabled}`，
    /// 这样不支持该字段的接口（OpenAI 等严格校验未知字段）不会平白多挨一个 400。
    /// 翻译是短句进短句出，思考纯属白等：DeepSeek v4-flash 实测关掉后一次请求省数秒
    @Published var translateThinking: Bool { didSet { UserDefaults.standard.set(translateThinking, forKey: PrefKey.translateThinking) } }

    nonisolated static let defaultTranslatePrompt = "You are a professional translation engine. Translate EVERY string in the input JSON array into {lang}, including single words, labels and UI text. If a string is already in {lang} keep it; otherwise you MUST translate it — never leave non-{lang} text untranslated. Keep as-is: product or brand names (e.g. deepseek, GitHub), code identifiers and function names (e.g. runTranslate, NaturalLanguage), all-letter acronyms (e.g. AI, API, OCR), code values with digits (e.g. status=200, v1.6.0), URLs, file paths and numbers. Return ONLY a JSON array of translated strings, same length and order, no explanations, no code fences."

    /// 翻译实际用的接口配置：跟闪问当前那套，或接口池里单独指定的一套。
    ///
    /// 都走 `ActiveProviderSnapshot`：每套有自己的钥匙串账号，Key 必须跟着那套取——
    /// 早先翻译自己那份多套存档就栽过「填对了 Key、测试也通、一翻译却拿第一套旧 Key 去请求」的坑
    ///（大梁老师 2026-08-17 实测）。钥匙串是惰性读的，只在点「翻译」时碰
    var resolvedTranslateConfig: (baseURL: String, apiKey: String, model: String, keyPending: Bool) {
        let snapshot = translateUseChatAPI
            ? ActiveProviderSnapshot.load(from: .production)
            : ActiveProviderSnapshot.load(from: .production, providerID: translateProviderID)
        let model = (translateUseChatAPI || translateModel.isEmpty) ? snapshot.model : translateModel
        let keyPending = !snapshot.baseURL.isEmpty && !model.isEmpty && snapshot.apiKey.isEmpty
        return (snapshot.baseURL, snapshot.apiKey, model, keyPending)
    }

    static let translateLangs = ["中文", "English", "日本語", "한국어", "Français", "Deutsch", "Español", "Русский"]

    // MARK: - Agent 数据源勾选
    /// 监控哪些本机 Agent（每家一个总开关：额度 + 光晕 + 会话榜一体联动）。
    /// 变更即持久化并广播：UsageStore 立刻按新勾选重扫，
    /// 菜单栏额度栏标题同步增减
    @Published var enabledAgents: Set<AgentKind> {
        didSet {
            UserDefaults.standard.set(enabledAgents.map(\.rawValue).sorted(),
                                      forKey: AgentKind.selectionKey)
            NotificationCenter.default.post(
                name: .proNotchAgentSelectionChanged, object: nil)
            // 与完成提醒联动（大梁老师定）：家关闭即卸它的钩子——设置里该家的提醒行随之
            // 隐藏，不能留一个没有界面可关的孤儿钩子继续点亮光晕；重新接入且光晕总开关
            // 开着则恢复。变更后广播一次，正亮着的光晕立即按新状态熄灭
            let removed = oldValue.subtracting(enabledAgents).filter(\.supportsGlow)
            let added = enabledAgents.subtracting(oldValue).filter(\.supportsGlow)
            guard !removed.isEmpty || !added.isEmpty else { return }
            syncAlertHooks()
            NotificationCenter.default.post(
                name: .proNotchGlowSettingsChanged, object: nil)
        }
    }

    // MARK: - 菜单栏额度栏
    /// 菜单栏额度栏总开关（与主菜单「Agent 额度」勾选同一份状态，两处双向同步）。
    /// 关 = status item 隐藏 + 60 秒定时刷新停（真停机）
    @Published var showUsageInMenuBar: Bool {
        didSet {
            UserDefaults.standard.set(showUsageInMenuBar, forKey: PrefKey.showUsageInMenuBar)
            NotificationCenter.default.post(
                name: .proNotchUsageMenuBarChanged, object: nil)
        }
    }
    /// 菜单栏标题露出哪些家（默认全家）：刘海里看全量、菜单栏只挑常用的——
    /// 与 enabledAgents 取交集渲染，只影响标题，详情面板与刘海各页不受影响
    @Published var menuBarAgents: Set<AgentKind> {
        didSet {
            UserDefaults.standard.set(menuBarAgents.map(\.rawValue).sorted(),
                                      forKey: PrefKey.menuBarAgents)
            NotificationCenter.default.post(
                name: .proNotchMenuBarAgentsChanged, object: nil)
        }
    }

    // MARK: - 光晕提醒
    @Published var glowEnabled: Bool {
        didSet {
            persistGlow(glowEnabled, PrefKey.glowEnabled)
            // 总开关：开 = 按 alertAgents 勾选装钩子、关 = 全部移除，勾选集本身保留。
            // 放 didSet 而非 binding set，避开「set 里改被绑值」的 re-entrancy。
            // 同值赋值不动钩子
            guard oldValue != glowEnabled else { return }
            syncAlertHooks()
        }
    }

    // MARK: - 完成提醒勾选
    /// 完成提醒勾选哪些家，独立于 enabledAgents 与总开关持久化。
    /// 钩子安装条件 = glowEnabled ∧ 该家 ∈ enabledAgents ∧ 该家 ∈ alertAgents（见 `hooksToInstall`）。
    /// 此前没有这个集合、勾选态直接以「钩子装没装」为准：总开关重开会把 enabledAgents 里
    /// 所有家的钩子全装回，用户按家做的取舍一次关开就丢（2026-09-21 产品审阅第 1 条）
    @Published var alertAgents: Set<AgentKind> {
        didSet {
            guard alertAgents != oldValue else { return }
            syncAlertHooks()
            UserDefaults.standard.set(alertAgents.map(\.rawValue).sorted(), forKey: PrefKey.alertAgents)
            NotificationCenter.default.post(name: .proNotchGlowSettingsChanged, object: nil)
        }
    }
    /// 写钩子失败的家 → 原因。勾选会被撤回（保持关闭），设置页行内红字说明，不再默默弹回；
    /// 下次该家装成功即清除
    @Published private(set) var alertHookErrors: [AgentKind: String] = [:]

    /// 该装钩子的家：总开关 ∧ 支持钩子 ∧ 已监控 ∧ 勾了提醒。纯函数，单测用
    nonisolated static func hooksToInstall(glowEnabled: Bool, enabled: Set<AgentKind>,
                                           alert: Set<AgentKind>) -> Set<AgentKind> {
        guard glowEnabled else { return [] }
        return enabled.intersection(alert).filter(\.supportsGlow)
    }

    /// 把四家钩子对齐到当前应有状态（总开关 / 勾选 / 监控任一变化后调用）。
    /// 装失败的家记下原因并撤回勾选；撤回在 didSet 内发生时不会再触发 didSet，
    /// 从别处（总开关、监控）触发时会再同步一次，此时它已不在应装集合里，幂等
    private func syncAlertHooks() {
        let want = Self.hooksToInstall(glowEnabled: glowEnabled, enabled: enabledAgents, alert: alertAgents)
        var failed: Set<AgentKind> = []
        for kind in AgentKind.allCases where kind.supportsGlow {
            if want.contains(kind) {
                if GlowHookInstaller.setInstalled(kind, true) {
                    alertHookErrors[kind] = nil
                } else {
                    alertHookErrors[kind] = "\(kind.displayName) 写入钩子失败，已保持关闭"
                    failed.insert(kind)
                }
            } else {
                GlowHookInstaller.setInstalled(kind, false)
            }
        }
        if !failed.isEmpty { alertAgents.subtract(failed) }
    }
    /// 完成提醒用哪种方式：四周光晕 / 刘海顶部弹窗，二选一（大梁老师 2026-09-16 定）。
    /// 只换「怎么提醒」，钩子、勾选、颜色都不动
    @Published var agentAlertStyle: AgentAlertStyle {
        didSet { persistGlow(agentAlertStyle.rawValue, PrefKey.agentAlertStyle) }
    }
    @Published var glowClaudeColorHex: String { didSet { persistGlow(glowClaudeColorHex, PrefKey.glowClaudeColorHex) } }
    @Published var glowCodexColorHex: String { didSet { persistGlow(glowCodexColorHex, PrefKey.glowCodexColorHex) } }
    @Published var glowKimiColorHex: String { didSet { persistGlow(glowKimiColorHex, PrefKey.glowKimiColorHex) } }
    @Published var glowGrokColorHex: String { didSet { persistGlow(glowGrokColorHex, PrefKey.glowGrokColorHex) } }
    @Published var glowAntigravityColorHex: String { didSet { persistGlow(glowAntigravityColorHex, PrefKey.glowAntigravityColorHex) } }

    /// 光晕色按家取（GlowController 点亮时用）
    func glowColorHex(for kind: AgentKind) -> String {
        switch kind {
        case .claude: return glowClaudeColorHex
        case .codex: return glowCodexColorHex
        case .kimi: return glowKimiColorHex
        case .grok: return glowGrokColorHex
        case .antigravity: return glowAntigravityColorHex
        }
    }
    /// 设置页取色器写回（与上面的读一一对应）
    func setGlowColorHex(_ hex: String, for kind: AgentKind) {
        switch kind {
        case .claude: glowClaudeColorHex = hex
        case .codex: glowCodexColorHex = hex
        case .kimi: glowKimiColorHex = hex
        case .grok: glowGrokColorHex = hex
        case .antigravity: glowAntigravityColorHex = hex
        }
    }
    @Published var glowBreathPeriod: Double { didSet { persistGlow(glowBreathPeriod, PrefKey.glowBreathPeriod) } }
    @Published var glowIntensity: Double { didSet { persistGlow(glowIntensity, PrefKey.glowIntensity) } }
    @Published var glowThickness: Double { didSet { persistGlow(glowThickness, PrefKey.glowThickness) } }

    /// 光晕设置统一写入 UserDefaults，并通知 GlowController 即时刷新外观
    private func persistGlow(_ value: Any, _ key: String) {
        UserDefaults.standard.set(value, forKey: key)
        NotificationCenter.default.post(
            name: .proNotchGlowSettingsChanged, object: nil)
    }

    init() {
        launchAtLogin = Self.serviceStatus == .enabled
        PrefDefault.register()   // 易失域默认值，每次启动必须重注册（见 PreferenceKeys.swift）
        hideNotchInFullscreen = UserDefaults.standard.bool(forKey: PrefKey.hideNotchInFullscreen)
        notchScreenMode = UserDefaults.standard.string(forKey: PrefKey.notchScreenMode)
            .flatMap(NotchScreenMode.init(rawValue:)) ?? .all
        weatherAlertsEnabled = UserDefaults.standard.object(forKey: WeatherAlertType.masterKey) as? Bool ?? true
        // 类型多选：有存值用存值（空数组 = 用户主动全清，尊重）；无存值默认全选
        weatherAlertTypes = UserDefaults.standard.stringArray(forKey: WeatherAlertType.typesKey)
            .map { Set($0.compactMap(WeatherAlertType.init(rawValue:))) }
            ?? Set(WeatherAlertType.allCases)
        memoryWidgetEnabled = UserDefaults.standard.bool(forKey: PrefKey.memoryWidgetEnabled)
        diskWidgetEnabled = UserDefaults.standard.bool(forKey: PrefKey.diskWidgetEnabled)
        weatherWidgetEnabled = UserDefaults.standard.bool(forKey: PrefKey.weatherWidgetEnabled)
        // HUD 两个开关默认关，因此不进 PrefDefault.register()：bool(forKey:) 的天然 false 就是默认值
        volumeHUDEnabled = UserDefaults.standard.bool(forKey: PrefKey.volumeHUDEnabled)
        brightnessHUDEnabled = UserDefaults.standard.bool(forKey: PrefKey.brightnessHUDEnabled)
        clipboardEnabled = UserDefaults.standard.bool(forKey: PrefKey.clipboardEnabled)
        clipboardLimit = UserDefaults.standard.integer(forKey: PrefKey.clipboardLimit)
        // 菜单栏额度：沿用旧键（老用户开关状态原样保留，默认关）；家勾选无存值默认全家
        showUsageInMenuBar = UserDefaults.standard.bool(forKey: PrefKey.showUsageInMenuBar)
        menuBarAgents = UserDefaults.standard.stringArray(forKey: PrefKey.menuBarAgents)
            .map { Set($0.compactMap(AgentKind.init(rawValue:))) } ?? Set(AgentKind.allCases)
        let builtInLeft = NotchSlot(rawValue: UserDefaults.standard.string(forKey: PrefKey.notchLeftSlot) ?? "") ?? .memory
        let builtInRight = NotchSlot(rawValue: UserDefaults.standard.string(forKey: PrefKey.notchRightSlot) ?? "") ?? .weather
        leftSlot = builtInLeft
        rightSlot = builtInRight
        // 外接屏没存过值时沿用内置屏的选择，并**当场落盘**：
        // 不落盘的话，之后改内置屏、下次启动外接屏会跟着变，又回到「必须同步」
        //（只在完全没有存值时写：离屏渲染用 -notchExternalLeftSlot 之类的启动参数覆盖时，不能把参数值写进用户设置）
        func external(_ key: String, fallback: NotchSlot) -> NotchSlot {
            if let saved = UserDefaults.standard.string(forKey: key).flatMap(NotchSlot.init(rawValue:)) {
                return saved
            }
            UserDefaults.standard.set(fallback.rawValue, forKey: key)
            return fallback
        }
        externalLeftSlot = external(PrefKey.notchExternalLeftSlot, fallback: builtInLeft)
        externalRightSlot = external(PrefKey.notchExternalRightSlot, fallback: builtInRight)
        clockZone = ClockZone.from(UserDefaults.standard.string(forKey: PrefKey.clockZone))
        // 时钟卡默认关：老用户升级上来组件页不该凭空多一张卡
        clockWidgetEnabled = UserDefaults.standard.object(forKey: PrefKey.clockWidgetEnabled) as? Bool ?? false
        let savedCardZones = UserDefaults.standard.stringArray(forKey: PrefKey.clockCardZones)
        clockCardZones = savedCardZones.map { $0.compactMap(ClockZone.init(rawValue:)) }
            ?? ClockZone.defaultCardZones
        glowEnabled = UserDefaults.standard.bool(forKey: PrefKey.glowEnabled)
        // 完成提醒勾选：有存值用存值；首启迁移以「当前装了钩子的家」为准——
        // 总开关关着时钩子全被卸了、看不出用户勾过谁，按旧行为视为全勾
        var alerts: Set<AgentKind>
        if let raw = UserDefaults.standard.stringArray(forKey: PrefKey.alertAgents) {
            alerts = Set(raw.compactMap(AgentKind.init(rawValue:)))
        } else {
            let installed = Set(AgentKind.allCases.filter { $0.supportsGlow && GlowHookInstaller.isInstalled($0) })
            let glowOn = UserDefaults.standard.bool(forKey: PrefKey.glowEnabled)
            alerts = (glowOn && !installed.isEmpty) ? installed : Set(AgentKind.allCases.filter(\.supportsGlow))
        }
        // 升级新接入提醒的家（如 Antigravity）默认勾上提醒，与 enabledAgents 的增量补勾同一口径：
        // 只补没见过的家，用户对老家的取消原样保留。known 无存值 = 接入 Antigravity 之前的版本
        let alertKnown = UserDefaults.standard.stringArray(forKey: PrefKey.alertKnownKinds)
            .map { Set($0.compactMap(AgentKind.init(rawValue:))) } ?? [.claude, .codex, .grok, .kimi]
        let freshAlert = Set(AgentKind.allCases.filter(\.supportsGlow)).subtracting(alertKnown).subtracting(alerts)
        if !freshAlert.isEmpty {
            alerts.formUnion(freshAlert)
            UserDefaults.standard.set(alerts.map(\.rawValue).sorted(), forKey: PrefKey.alertAgents)
        }
        UserDefaults.standard.set(AgentKind.allCases.filter(\.supportsGlow).map(\.rawValue).sorted(),
                                  forKey: PrefKey.alertKnownKinds)
        alertAgents = alerts
        let needsHookSync = !freshAlert.isEmpty
        agentAlertStyle = UserDefaults.standard.string(forKey: PrefKey.agentAlertStyle)
            .flatMap(AgentAlertStyle.init(rawValue:)) ?? .glow
        glowClaudeColorHex = UserDefaults.standard.string(forKey: PrefKey.glowClaudeColorHex) ?? PrefDefault.glowClaudeColor
        glowCodexColorHex = UserDefaults.standard.string(forKey: PrefKey.glowCodexColorHex) ?? PrefDefault.glowCodexColor
        glowKimiColorHex = UserDefaults.standard.string(forKey: PrefKey.glowKimiColorHex) ?? PrefDefault.glowKimiColor
        glowGrokColorHex = UserDefaults.standard.string(forKey: PrefKey.glowGrokColorHex) ?? PrefDefault.glowGrokColor
        glowAntigravityColorHex = UserDefaults.standard.string(forKey: PrefKey.glowAntigravityColorHex) ?? PrefDefault.glowAntigravityColor
        glowBreathPeriod = UserDefaults.standard.double(forKey: PrefKey.glowBreathPeriod)
        glowIntensity = UserDefaults.standard.double(forKey: PrefKey.glowIntensity)
        glowThickness = UserDefaults.standard.double(forKey: PrefKey.glowThickness)
        translateTargetLang = UserDefaults.standard.string(forKey: PrefKey.translateTargetLang) ?? PrefDefault.translateTargetLang
        translateUseChatAPI = UserDefaults.standard.bool(forKey: PrefKey.translateUseChatAPI)
        translateProviderID = UserDefaults.standard.string(forKey: PrefKey.translateProviderID).flatMap(UUID.init(uuidString:))
        translateModel = UserDefaults.standard.string(forKey: PrefKey.translateModel) ?? ""
        translateParallel = UserDefaults.standard.object(forKey: PrefKey.translateParallel) as? Bool ?? true
        translateEngine = UserDefaults.standard.string(forKey: PrefKey.translateEngine)
            ?? (SystemTranslator.isSupported ? "system" : "ai")
        translatePrompt = UserDefaults.standard.string(forKey: PrefKey.translatePrompt) ?? Self.defaultTranslatePrompt
        translateThinking = UserDefaults.standard.object(forKey: PrefKey.translateThinking) as? Bool ?? true
        // Agent 勾选：有存值用存值；首启/升级则本机检测一次，检测到的默认全勾
        // （升级无感，大梁老师定）——目录 stat 检查毫秒级，不会拖慢启动
        let detected = Set(AgentProbe.detect().filter(\.installed).map(\.kind))
        if let raw = UserDefaults.standard.stringArray(forKey: AgentKind.selectionKey) {
            // 升级新增的家（如 kimi）不在历史 known 集里：检测到即补勾一次，老家的勾选原样保留。
            // known 无存值 = M1 老版本（当时只有 claude/codex/grok 三家）
            let known = UserDefaults.standard.stringArray(forKey: AgentKind.knownKey)
                .map { Set($0.compactMap(AgentKind.init(rawValue:))) } ?? [.claude, .codex, .grok]
            let merged = AgentKind.mergeNewlyDetected(
                current: Set(raw.compactMap(AgentKind.init(rawValue:))),
                known: known, detectedInstalled: detected)
            enabledAgents = merged.enabled
            UserDefaults.standard.set(merged.enabled.map(\.rawValue).sorted(),
                                      forKey: AgentKind.selectionKey)
            UserDefaults.standard.set(merged.known.map(\.rawValue).sorted(),
                                      forKey: AgentKind.knownKey)
        } else {
            enabledAgents = detected
            UserDefaults.standard.set(detected.map(\.rawValue).sorted(),
                                      forKey: AgentKind.selectionKey)
            UserDefaults.standard.set(AgentKind.allCases.map(\.rawValue).sorted(),
                                      forKey: AgentKind.knownKey)
        }
        if let data = UserDefaults.standard.data(forKey: PrefKey.screenshotShortcut) {
            screenshotShortcut = try? JSONDecoder().decode(ScreenshotShortcut.self, from: data)
        } else {
            screenshotShortcut = nil
        }
        if let data = UserDefaults.standard.data(forKey: PrefKey.chatShortcut) {
            chatShortcut = try? JSONDecoder().decode(ScreenshotShortcut.self, from: data)
        } else {
            chatShortcut = nil
        }
        // 剪贴板快捷键：有存值用存值；从未设过则给默认 ⌥⌘V 并持久化；用户清空过则尊重为 nil
        if let data = UserDefaults.standard.data(forKey: PrefKey.clipboardShortcut) {
            clipboardShortcut = try? JSONDecoder().decode(ScreenshotShortcut.self, from: data)
        } else if UserDefaults.standard.bool(forKey: PrefKey.clipboardShortcutInitialized) {
            clipboardShortcut = nil
        } else {
            let def = ScreenshotShortcut(keyCode: 9 /* V */,
                                         modifierFlags: NSEvent.ModifierFlags([.command, .option]).rawValue,
                                         keyLabel: "V")
            clipboardShortcut = def
            if let d = try? JSONEncoder().encode(def) { UserDefaults.standard.set(d, forKey: PrefKey.clipboardShortcut) }
            UserDefaults.standard.set(true, forKey: PrefKey.clipboardShortcutInitialized)
        }
        // 补勾了新家的提醒：init 里赋值不触发 didSet，得手动把钩子装上
        if needsHookSync { syncAlertHooks() }
    }

    private func applyLaunchAtLogin() {
        do {
            if launchAtLogin {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            let status = Self.serviceStatus
            loginItemHint = status == .requiresApproval
                ? "需要在 系统设置 → 通用 → 登录项 中允许 ProNotch"
                : nil
            AppLog.settings.info("开机自启\(self.launchAtLogin ? "开启" : "关闭", privacy: .public)，登录项状态: \(status.rawValue, privacy: .public)")
        } catch {
            loginItemHint = "设置失败: \(error.localizedDescription)"
            AppLog.settings.error("开机自启设置失败: \(LogRedaction.code(error), privacy: .public)")
            launchAtLogin = Self.serviceStatus == .enabled
        }
    }
}
