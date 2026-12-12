import XCTest
@testable import ProNotch

/// Agent 勾选集与本地检测：额度/监控台按家过滤的核心口径
final class AgentSelectionTests: XCTestCase {
    override func tearDown() {
        UserDefaults.standard.removeObject(forKey: AgentKind.selectionKey)
        UserDefaults.standard.removeObject(forKey: AgentKind.knownKey)
        super.tearDown()
    }

    func test无勾选记录时按全开兜底() {
        UserDefaults.standard.removeObject(forKey: AgentKind.selectionKey)
        XCTAssertEqual(AgentKind.enabledSet(), Set(AgentKind.allCases),
                       "首启迁移前（老版本升级瞬间）读取必须全开，行为与旧版一致")
    }

    func test勾选集写入后按存值读回() {
        UserDefaults.standard.set(["claude", "grok"], forKey: AgentKind.selectionKey)
        XCTAssertEqual(AgentKind.enabledSet(), [.claude, .grok])
    }

    func test空数组表示全不勾而非兜底全开() {
        UserDefaults.standard.set([String](), forKey: AgentKind.selectionKey)
        XCTAssertEqual(AgentKind.enabledSet(), [], "用户主动全部取消 ≠ 未迁移，不得回退全开")
    }

    func test未知家名被忽略不崩溃() {
        UserDefaults.standard.set(["claude", "gemini-future"], forKey: AgentKind.selectionKey)
        XCTAssertEqual(AgentKind.enabledSet(), [.claude],
                       "降版本/手改 plist 出现未知 rawValue 时静默忽略")
    }

    func test本地检测覆盖全部家且字段自洽() {
        let results = AgentProbe.detect()
        XCTAssertEqual(results.map(\.kind), AgentKind.allCases, "检测结果逐家一行、顺序稳定")
        for r in results where !r.installed {
            XCTAssertNil(r.lastActive, "未安装的家不应有活跃时间")
        }
    }

    // MARK: - 能力矩阵（界面按此诚实渲染：不支持的能力不显示、不假装）

    func test能力矩阵与产品口径一致() {
        // 额度：全支持（Antigravity 走 agy usage）
        for kind in AgentKind.allCases {
            XCTAssertTrue(kind.supportsQuota, "\(kind) 应支持额度查询")
        }
        // 完成钩子：全有（Claude Stop / Codex notify / Grok hooks 目录 /
        // Antigravity ~/.gemini/config/hooks.json）
        XCTAssertEqual(AgentKind.allCases.filter(\.supportsGlow), AgentKind.allCases)
    }

    // MARK: - 升级出新家的增量补勾（mergeNewlyDetected 纯函数）

    func test新家已安装才补勾() {
        let (enabled, known) = AgentKind.mergeNewlyDetected(
            current: [.claude], known: [.claude, .codex, .grok],
            detectedInstalled: [.claude, .antigravity])
        XCTAssertEqual(enabled, [.claude, .antigravity], "没见过且已安装的 Antigravity 补勾一次")
        XCTAssertEqual(known, Set(AgentKind.allCases), "合并后全部家标记为已见过")
    }

    func test新家未安装不补勾() {
        let (enabled, _) = AgentKind.mergeNewlyDetected(
            current: [.claude], known: [.claude, .codex, .grok],
            detectedInstalled: [.claude])
        XCTAssertEqual(enabled, [.claude], "没装 Antigravity 就不该冒出勾选")
    }

    func test用户取消过的老家不复活() {
        let (enabled, _) = AgentKind.mergeNewlyDetected(
            current: [], known: Set(AgentKind.allCases),
            detectedInstalled: [.claude, .codex])
        XCTAssertEqual(enabled, [], "见过的家即使检测到已安装，也尊重用户的取消")
    }
}

/// 面板页签跟随内容自动显隐 + 拖拽稳定合并（2.0 设置重构 S3 的核心口径）。
/// widgetsVisible 参数：组件页内存/天气内部开关任一开为 true（2.0 组件内部开关引入）
final class NotchTabVisibilityTests: XCTestCase {
    typealias Tab = NotchViewModel.Tab
    /// 默认顺序，与 Tab.allCases 一致
    private let fullOrder: [Tab] = [.launcher, .chat, .usage, .widgets]

    // MARK: - ① visibleTabs 过滤（各勾选组合；组件页此组恒开）

    func test全不勾时只剩常显三页() {
        XCTAssertEqual(NotchViewModel.visibleTabs(order: fullOrder, enabled: [], widgetsVisible: true),
                       [.launcher, .chat, .widgets],
                       "usage 需能查额度的家，空集不满足")
    }

    func test只勾Grok时四页全显() {
        XCTAssertEqual(NotchViewModel.visibleTabs(order: fullOrder, enabled: [.grok], widgetsVisible: true),
                       fullOrder, "Grok 支持额度，额度页显示")
    }

    func test勾Claude时四页全显() {
        XCTAssertEqual(NotchViewModel.visibleTabs(order: fullOrder, enabled: [.claude], widgetsVisible: true),
                       fullOrder, "Claude 支持额度，额度页显示")
    }

    func test勾Antigravity时四页全显() {
        XCTAssertEqual(NotchViewModel.visibleTabs(order: fullOrder, enabled: [.antigravity], widgetsVisible: true),
                       fullOrder, "Antigravity 支持额度")
    }

    func test显隐只过滤不改相对顺序() {
        // 四家能力齐平后，勾任意一家都不再产生隐藏页 → 用全不勾造隐藏，usage 夹在中间
        let custom: [Tab] = [.widgets, .launcher, .usage, .chat]
        XCTAssertEqual(NotchViewModel.visibleTabs(order: custom, enabled: [], widgetsVisible: true),
                       [.widgets, .launcher, .chat],
                       "沿用 tabOrder 相对顺序，只把隐藏页就地抽走")
    }

    // MARK: - ② 拖拽稳定合并（隐藏页锚定原位不受拖动影响）

    func test稳定合并隐藏页夹中间不动() {
        // full 里 usage 隐藏，夹在索引 1
        let full: [Tab] = [.launcher, .usage, .chat, .widgets]
        let newVisible: [Tab] = [.widgets, .launcher, .chat]   // 把 widgets 拖到最前
        XCTAssertEqual(NotchViewModel.mergeVisibleOrder(full: full, visible: newVisible),
                       [.widgets, .usage, .launcher, .chat],
                       "可见页按新序流入可见槽位，隐藏 usage 原索引不动")
    }

    func test稳定合并跨隐藏页拖到末尾() {
        // 自查揪出的错位场景：launcher 拖到最右，中间隔着隐藏的 usage
        let full: [Tab] = [.launcher, .chat, .usage, .widgets]
        let newVisible: [Tab] = [.chat, .widgets, .launcher]
        let merged = NotchViewModel.mergeVisibleOrder(full: full, visible: newVisible)
        XCTAssertEqual(merged, [.chat, .widgets, .usage, .launcher])
        XCTAssertEqual(merged.filter { $0 != .usage }, newVisible,
                       "抽掉隐藏页后可见序必须与拖拽结果完全一致（旧的定步距换算会错位）")
    }

    func test稳定合并无隐藏页等价于纯重排() {
        let newVisible: [Tab] = [.chat, .launcher, .usage, .widgets]
        XCTAssertEqual(NotchViewModel.mergeVisibleOrder(full: fullOrder, visible: newVisible),
                       newVisible, "没有隐藏页时结果就是可见序本身")
    }

    // MARK: - ③ activeTab 兜底（当前页被隐则落第一个可见页）

    func test当前页仍可见时保持不变() {
        XCTAssertEqual(NotchViewModel.resolvedActive(.usage, order: fullOrder, enabled: [.claude], widgetsVisible: true),
                       .usage, "usage 仍可见，停在原页")
    }

    func test当前页被隐时落到第一个可见页() {
        XCTAssertEqual(NotchViewModel.resolvedActive(.usage, order: fullOrder, enabled: [], widgetsVisible: true),
                       .launcher, "额度页被隐，落到第一个可见页 launcher")
    }

    func test当前页与首位同时被隐仍落可见首页() {
        let order: [Tab] = [.widgets, .usage, .launcher, .chat]
        XCTAssertEqual(NotchViewModel.resolvedActive(.usage, order: order, enabled: [], widgetsVisible: false),
                       .launcher, "order 首位 widgets 也被隐，兜到第一个真正可见的 launcher")
    }

    // MARK: - ④ 组件页显隐（内存/天气内部开关任一开才显示）

    func test组件页两卡全关时隐藏() {
        // widgetsVisible=false 模拟内存、天气内部开关都关：组件页从可见列表消失
        XCTAssertEqual(NotchViewModel.visibleTabs(order: fullOrder, enabled: [.claude], widgetsVisible: false),
                       [.launcher, .chat, .usage],
                       "两张卡都关掉，组件页无内容可展示，跟随隐藏")
    }

    func test组件页任一卡开时显示() {
        XCTAssertEqual(NotchViewModel.visibleTabs(order: fullOrder, enabled: [], widgetsVisible: true),
                       [.launcher, .chat, .widgets],
                       "内存/天气任一开，组件页保留在常显之列")
    }

    func test停在组件页两卡全关落回可见首页() {
        XCTAssertEqual(NotchViewModel.resolvedActive(.widgets, order: fullOrder, enabled: [], widgetsVisible: false),
                       .launcher, "当前停在组件页但两卡全关，落到第一个可见页 launcher")
    }
}
