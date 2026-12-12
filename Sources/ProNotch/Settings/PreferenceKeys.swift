import Foundation

/// 设置项在 UserDefaults 里的键名，单一事实源。
///
/// 同一个键此前要在三处各写一遍字符串：`register(defaults:)` 注册默认值、
/// `init` 里读、属性 `didSet` 里写。少写一处或拼错一个字母都不会报错——
/// 读的人拿到默认值、写的人写进一个没人读的键，设置表现为「改了没反应」。
/// `clipboardLimit`、`chatBaseURL`、`chatModel` 更是跨文件重复，断链更难察觉。
///
/// 注：钥匙串账户名不在此列。`chatAPIKey` 这类字符串同时是旧版 UserDefaults 键
/// 和钥匙串账户名（见 ChatStore 的迁移逻辑），横跨两个存储系统，改动风险与收益不成正比。
/// 已就地定义为静态常量的键（`AgentKind.selectionKey`、`WeatherAlertType.masterKey`、
/// `LauncherStore.pinnedKey` 等）也保持原位——它们已经解决了同一个问题。
enum PrefKey {
    // MARK: - 刘海窗口
    static let hideNotchInFullscreen = "hideNotchInFullscreen"
    static let notchScreenMode = "notchScreenMode"
    static let notchLeftSlot = "notchLeftSlot"
    static let notchRightSlot = "notchRightSlot"
    static let notchExternalLeftSlot = "notchExternalLeftSlot"
    static let notchExternalRightSlot = "notchExternalRightSlot"
    static let clockZone = "clockZone"
    static let clockWidgetEnabled = "clockWidgetEnabled"
    static let clockCardZones = "clockCardZones"

    // MARK: - 组件页卡片
    static let memoryWidgetEnabled = "memoryWidgetEnabled"
    static let diskWidgetEnabled = "diskWidgetEnabled"
    static let weatherWidgetEnabled = "weatherWidgetEnabled"

    // MARK: - 音量 / 亮度 HUD
    /// 两个通道各一个开关：开启即接管对应的键盘按键（系统 HUD 不再出现）。
    /// **默认关**——接管键盘是件用户该自己点头的事，不能装完就替他做主
    static let volumeHUDEnabled = "volumeHUDEnabled"
    static let brightnessHUDEnabled = "brightnessHUDEnabled"

    // MARK: - 剪贴板
    static let clipboardEnabled = "clipboardEnabled"
    /// 历史保留条数：SettingsStore 写、ClipboardStore 读
    static let clipboardLimit = "clipboardLimit"

    // MARK: - 全局快捷键
    static let screenshotShortcut = "screenshotShortcut"
    static let clipboardShortcut = "clipboardShortcut"
    /// 区分「从未设过」与「用户主动清空」：前者给默认 ⌥⌘V，后者尊重为无
    static let clipboardShortcutInitialized = "clipboardShortcutInitialized"
    static let chatShortcut = "chatShortcut"

    // MARK: - 菜单栏额度
    static let showUsageInMenuBar = "showUsageInMenuBar"
    static let menuBarAgents = "menuBarAgents"

    // MARK: - 光晕提醒
    static let glowEnabled = "glowEnabled"
    static let glowClaudeColorHex = "glowClaudeColorHex"
    static let glowCodexColorHex = "glowCodexColorHex"
    static let glowKimiColorHex = "glowKimiColorHex"
    static let glowGrokColorHex = "glowGrokColorHex"
    static let glowAntigravityColorHex = "glowAntigravityColorHex"
    static let glowBreathPeriod = "glowBreathPeriod"
    static let glowIntensity = "glowIntensity"
    static let glowThickness = "glowThickness"
    /// 完成提醒的方式：四周光晕 / 刘海顶部弹窗（AgentAlertStyle 的 rawValue）
    static let agentAlertStyle = "agentAlertStyle"
    /// 完成提醒勾选哪些家（AgentKind rawValue 数组），独立于 enabledAgents 与总开关
    static let alertAgents = "alertAgents"
    /// 见过的「支持完成提醒」的家：升级新接入提醒的家据此默认勾上一次
    static let alertKnownKinds = "alertKnownKinds"

    // MARK: - 截图翻译
    static let translateTargetLang = "translateTargetLang"
    static let translateUseChatAPI = "translateUseChatAPI"
    /// 翻译单独指定的接口（闪问接口池里那套的 UUID 字符串；空 = 跟闪问）
    static let translateProviderID = "translateProviderID"
    static let translateBaseURL = "translateBaseURL"
    static let translateModel = "translateModel"
    static let translateParallel = "translateParallel"
    static let translateEngine = "translateEngine"
    static let translatePrompt = "translatePrompt"
    static let translateThinking = "translateThinking"

    // MARK: - AI 闪问（ChatStore 拥有，翻译「复用闪问接口」时也要读）
    static let chatBaseURL = "chatBaseURL"
    static let chatModel = "chatModel"
    static let chatThinkingEnabled = "chatThinkingEnabled"
}

/// 有默认值的设置项：默认值在此定义一次。
///
/// 注册与读取两条路径都取自这里——此前光晕四色与翻译目标语言的默认值
/// 在 `register(defaults:)` 和 `init` 的 `?? 字面量` 各写了一遍，
/// 改配色时漏改一处，两个值就会分叉（取决于用户有没有存过值，表现随机）。
enum PrefDefault {
    static let glowClaudeColor = "#FF8A00"
    static let glowCodexColor = "#0A84FF"
    static let glowKimiColor = "#2ED3B7"
    static let glowGrokColor = "#FFFFFF"
    static let glowAntigravityColor = "#4285F4"   // Google 蓝
    static let translateTargetLang = "中文"

    /// 注册默认值。
    ///
    /// `register(defaults:)` 写的是**易失域**：进程内有效、不落盘，每次启动都要重注册。
    /// 因此 `bool(forKey:)` / `integer(forKey:)` / `double(forKey:)` 这些无默认值的读法
    /// 才能拿到 true / 200 / 90.0 而不是 false / 0 / 0.0——去掉任何一项，
    /// 从未改过该设置的老用户会静默地变成「关闭 / 0 条 / 0 粗细」。
    static func register() {
        UserDefaults.standard.register(defaults: [
            PrefKey.hideNotchInFullscreen: true,
            PrefKey.memoryWidgetEnabled: true,
            PrefKey.diskWidgetEnabled: true,
            PrefKey.weatherWidgetEnabled: true,
            PrefKey.clipboardEnabled: true,
            PrefKey.clipboardLimit: 200,
            PrefKey.glowEnabled: true,
            PrefKey.agentAlertStyle: AgentAlertStyle.glow.rawValue,
            PrefKey.glowClaudeColorHex: glowClaudeColor,
            PrefKey.glowCodexColorHex: glowCodexColor,
            PrefKey.glowKimiColorHex: glowKimiColor,
            PrefKey.glowGrokColorHex: glowGrokColor,
            PrefKey.glowAntigravityColorHex: glowAntigravityColor,
            PrefKey.glowBreathPeriod: 3.2,
            PrefKey.glowIntensity: 0.9,
            PrefKey.glowThickness: 90.0,
            PrefKey.translateTargetLang: translateTargetLang,
            PrefKey.translateUseChatAPI: true,
        ])
    }
}
