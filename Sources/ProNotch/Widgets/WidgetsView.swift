import SwiftUI
import Combine

extension MemorySnapshot {
    /// 占用压力配色（组件卡与收起态 slot 共用）：60 橙、85 红预警，与额度页同语言
    var loadColor: Color {
        if usedPercent >= 85 { return Color(hex: "#FF453A") }
        if usedPercent >= 60 { return Color(hex: "#FF9F0A") }
        return DS.accent
    }
}

/// 组件页：整机内存 + 磁盘 + 实时天气 + 世界时钟（与额度页同设计语言，后续新组件的家）
struct WidgetsView: View {
    @EnvironmentObject var memory: MemoryStore
    @EnvironmentObject var disk: DiskStore
    @EnvironmentObject var weather: WeatherStore
    @EnvironmentObject var vm: NotchViewModel
    @EnvironmentObject var settings: SettingsStore
    @Environment(\.notchPageShown) private var pageShown
    /// 看着页面时数据自己动：内存、磁盘与排行 3 秒一刷；天气走 store 内置 15 分钟节流
    private let ticker = Timer.publish(every: 3, on: .main, in: .common).autoconnect()
    /// 出场动画开关：各卡错落浮入（额度页同款节奏）
    @State private var entrancePlayed = false
    /// 时钟卡当前时刻。跟着页面既有的 3 秒心跳走，不单开定时器
    @State private var now = Date()

    private enum Kind: String, Hashable { case memory, disk, weather, clock }
    /// 长按拖动换来的顺序（存档）；显示时与各卡开关合并，见 CardOrderStore.merge
    @State private var order: [Kind] = CardOrderStore.saved(Self.orderKey)
    @StateObject private var reorder = CardReorderModel<Kind>()
    private static let orderKey = "widgetCardOrder"

    /// 卡片按各自「内部开关」显隐；关掉的卡不上树也不刷新（真停机）。
    /// 默认顺序：内存、磁盘（机器资源）一行，天气、时钟（时间地点）一行；用户可长按拖动换位
    private var kinds: [Kind] {
        var list: [Kind] = []
        if settings.memoryWidgetEnabled { list.append(.memory) }
        if settings.diskWidgetEnabled { list.append(.disk) }
        if settings.weatherWidgetEnabled { list.append(.weather) }
        if settings.clockWidgetEnabled { list.append(.clock) }
        return list
    }

    var body: some View {
        let shown = CardOrderStore.merge(order, visible: kinds)
        let binding = Binding(get: { shown }, set: { order = $0 })
        // 两两一行（大梁老师 2026-12-11 定）：单数时末行那张独占整行
        PairedRowsLayout(spacing: 12) {
            ForEach(shown, id: \.self) { kind in
                // 只淡入、不上浮：进度条出场只保留从左往右充能，去掉跟随卡片的竖直位移
                card(kind)
                    .opacity(entrancePlayed ? 1 : 0)
                    .animation(.easeOut(duration: 0.3)
                        .delay(Double(shown.firstIndex(of: kind) ?? 0) * 0.07),
                               value: entrancePlayed)
                    .cardReorder(kind, order: binding, model: reorder, space: "widgetCards") {
                        CardOrderStore.save(Self.orderKey, order: order)
                    }
            }
        }
        .coordinateSpace(name: "widgetCards")
        .padding(.vertical, ExpandedContentView.pageVInset)
        .padding(.horizontal, ExpandedContentView.pageHInset)   // 左右留白对齐全局基准线
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // 页面常驻：建好时先备一份数据；展开或切进来时立刻刷一次，停在本页时每 3 秒一刷
        .onAppear { refreshVisible() }
        .onChange(of: vm.isExpanded) { _, expanded in
            if expanded, pageShown { refreshVisible() }
        }
        .onChange(of: pageShown) { _, shown in
            if shown { refreshVisible() }
        }
        .onReceive(ticker) { _ in
            if vm.isExpanded, pageShown { refreshVisible() }
        }
        .pageEntrance($entrancePlayed)
    }

    @ViewBuilder
    private func card(_ kind: Kind) -> some View {
        switch kind {
        case .memory:
            MemoryCard(snapshot: memory.snapshot, top: memory.topProcesses,
                       entrancePlayed: entrancePlayed)
        case .disk:
            DiskCard(root: disk.root, others: disk.others, entrancePlayed: entrancePlayed)
        case .weather:
            WeatherCard(now: weather.now, error: weather.error,
                        entrancePlayed: entrancePlayed, clock: now)
        case .clock:
            WorldClockCard(now: now, zones: settings.clockCardZones,
                           entrancePlayed: entrancePlayed)
        }
    }

    /// 只刷新正在显示的卡（内部开关关掉的卡不采样，真停机）：内存 refresh 走 host_statistics
    /// ＋进程枚举，磁盘走后台宗卷枚举，天气 refresh 可能走网络，都不该为一张隐藏的卡付出
    private func refreshVisible() {
        now = Date()
        if settings.memoryWidgetEnabled {
            memory.refresh()
            memory.refreshTopProcesses()
        }
        if settings.diskWidgetEnabled {
            disk.refresh()
        }
        if settings.weatherWidgetEnabled {
            weather.refresh()
        }
    }
}

/// 卡片统一底盘（额度页 QuotaCard 同款）。只靠底色与黑底拉开边界，不描边——
/// 大梁老师 2026-12-12 定：整个界面不用线条分区，只用颜色或阴影
private struct WidgetCardChrome: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: DS.radiusCard, style: .continuous).fill(DS.card))
    }
}

/// 卡内上下两行之间的间隔：原是一道细线，按「不用线条分区」改为纯留白
private struct CardRule: View {
    var body: some View {
        Color.clear.frame(height: 8)
    }
}

/// 卡内左右两栏之间的间隔：原是一道竖线，改为纯留白（两栏各自的对齐已足够分开）
private struct CardColumnRule: View {
    var body: some View {
        Color.clear.frame(width: 8)
    }
}

/// 卡内元素错峰出场（大梁老师：天气卡不能一整块出来）：
/// 上浮 7pt + 淡入，按 delay 排队——与启动台波浪同一节奏语言
private extension View {
    func entranceBit(_ played: Bool, delay: Double) -> some View {
        opacity(played ? 1 : 0)
            .offset(y: played ? 0 : 7)
            .animation(.spring(response: 0.35, dampingFraction: 0.7).delay(delay),
                       value: played)
    }
}

/// 内存卡：左栏占用概览 + 充能进度条 + 三类明细，右栏 App 占用排行（大梁老师定）。
/// 2×2 排列后卡变扁变宽（2026-12-11），上下堆叠放不下，改左右两栏
private struct MemoryCard: View {
    let snapshot: MemorySnapshot?
    let top: [ProcessMemory]
    var entrancePlayed = true

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            // 卡头按文字基线对齐：标题与右侧灰色小字字号不同，居中会让小字往上飘；
            // SF Symbol 图标自带基线，跟着一起落在同一条线上
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "memorychip")
                    .font(.system(size: 12))
                    .foregroundColor(DS.ink2)
                Text("内存").font(DS.title).foregroundColor(DS.ink1)
                Spacer()
                if let s = snapshot {
                    let total = "共 \(MemorySnapshot.gb(s.total))"
                    Text(total)
                        .font(DS.secondary).foregroundColor(DS.ink3)
                        .baselineOffset(DS.subtitleBaselineShift(title: "内存", subtitle: total))
                }
            }
            if let s = snapshot {
                HStack(alignment: .top, spacing: 14) {
                    VStack(alignment: .leading, spacing: 8) {
                        UsageHeadline(label: "已用 \(MemorySnapshot.gb(s.used))",
                                      percent: s.usedPercent, color: s.loadColor,
                                      entrancePlayed: entrancePlayed)
                        Spacer(minLength: 2)
                        VStack(alignment: .leading, spacing: 5) {
                            detailRow("App 内存", s.appMemory)
                            detailRow("联动内存", s.wired)
                            detailRow("被压缩", s.compressed)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    CardColumnRule()
                    // App 占用排行：谁在吃内存一目了然。Helper/服务已并入宿主 App 一行
                    //（大梁老师定），数值为组内 phys_footprint 加总（活动监视器同口径）。
                    // 视口随卡高，往下滑看其余名次（大梁老师：别铺满，能滑就行）
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 7) {
                            ForEach(top) { proc in
                                HStack(spacing: 7) {
                                    if let icon = proc.icon {
                                        Image(nsImage: icon)
                                            .resizable().frame(width: 16, height: 16)
                                    } else {
                                        Image(systemName: "gearshape.fill")
                                            .font(.system(size: 11))
                                            .foregroundColor(DS.ink4)
                                            .frame(width: 16, height: 16)
                                    }
                                    Text(proc.name)
                                        .font(DS.secondary)
                                        .foregroundColor(DS.ink1)
                                        .lineLimit(1).truncationMode(.tail)
                                    Spacer()
                                    Text(MemorySnapshot.mem(proc.footprint))
                                        .font(DS.secondary.monospacedDigit())
                                        .foregroundColor(DS.ink2)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                Spacer()
                ProgressView().controlSize(.small)
                    .frame(maxWidth: .infinity, alignment: .center)
                Spacer()
            }
        }
        .modifier(WidgetCardChrome())
    }

    private func detailRow(_ label: String, _ bytes: UInt64) -> some View {
        HStack {
            Text(label).font(DS.secondary).foregroundColor(DS.ink2)
            Spacer()
            Text(MemorySnapshot.gb(bytes))
                .font(DS.secondary.monospacedDigit())
                .foregroundColor(DS.ink1)
        }
    }
}

/// 「已用 xx + 大号百分比 + 充能进度条」：内存卡、磁盘卡共用的概览头
private struct UsageHeadline: View {
    let label: String
    let percent: Double
    let color: Color
    /// 紧跟已用段之后的浅色段（磁盘的「可清除」）；0 = 不画
    var secondaryPercent: Double = 0
    var entrancePlayed = true

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(label)
                    .font(DS.secondary)
                    .foregroundColor(DS.ink2)
                Spacer()
                Text("\(Int(percent.rounded()))%")
                    .font(DS.numeral)
                    .foregroundColor(color)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(DS.raised)
                    if secondaryPercent > 0 {
                        Capsule().fill(color.opacity(0.35))
                            .frame(width: max(3, geo.size.width
                                                 * min(1, (percent + secondaryPercent) / 100)
                                                 * (entrancePlayed ? 1 : 0)))
                            .animation(.easeOut(duration: 0.55).delay(0.18),
                                       value: entrancePlayed)
                    }
                    // 出场充能：从 0 涨到当前占用（额度页同款）
                    Capsule().fill(color)
                        .frame(width: max(3, geo.size.width * min(1, percent / 100)
                                             * (entrancePlayed ? 1 : 0)))
                        .animation(.easeOut(duration: 0.55).delay(0.18),
                                   value: entrancePlayed)
                }
            }
            .frame(height: 4)
        }
    }
}

extension VolumeUsage {
    /// 磁盘的压力线比内存靠后：用到八成才橙、九成才红（满了才真会出事）
    var loadColor: Color {
        if usedPercent >= 90 { return Color(hex: "#FF453A") }
        if usedPercent >= 80 { return Color(hex: "#FF9F0A") }
        return DS.accent
    }
}

/// 磁盘卡（大梁老师 2026-12-11 加）：启动盘占用概览 + 可用/可清除/总容量。
/// 接着外接盘时右侧多一栏，逐个列出各盘占用；只有启动盘时不重复列它，单栏铺开
private struct DiskCard: View {
    let root: VolumeUsage?
    let others: [VolumeUsage]
    var entrancePlayed = true

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            // 卡头按文字基线对齐：标题与右侧灰色小字字号不同，居中会让小字往上飘；
            // SF Symbol 图标自带基线，跟着一起落在同一条线上
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "internaldrive")
                    .font(.system(size: 12))
                    .foregroundColor(DS.ink2)
                Text("磁盘").font(DS.title).foregroundColor(DS.ink1)
                if let r = root {
                    Text(r.name).font(DS.secondary).foregroundColor(DS.ink3)
                        .baselineOffset(DS.subtitleBaselineShift(title: "磁盘", subtitle: r.name))
                        .lineLimit(1)
                }
                Spacer()
                if let r = root {
                    let total = "共 \(VolumeUsage.size(r.total))"
                    Text(total)
                        .font(DS.secondary).foregroundColor(DS.ink3)
                        .baselineOffset(DS.subtitleBaselineShift(title: "磁盘", subtitle: total))
                }
            }
            if let r = root {
                if others.isEmpty {
                    // 三段正好拼成总量：已用 + 可清除 + 空闲；可用 = 可清除 + 空闲
                    VStack(alignment: .leading, spacing: 8) {
                        headline(r)
                        Spacer(minLength: 2)
                        HStack(spacing: 0) {
                            metric("已用", r.used, dot: r.loadColor)
                            metric("可清除", r.purgeable, dot: r.loadColor.opacity(0.35))
                            metric("空闲", r.free, dot: .white.opacity(0.18))
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    HStack(alignment: .top, spacing: 14) {
                        VStack(alignment: .leading, spacing: 8) {
                            headline(r)
                            Spacer(minLength: 2)
                            VStack(alignment: .leading, spacing: 5) {
                                detailRow("已用", r.used)
                                detailRow("可清除", r.purgeable)
                                detailRow("空闲", r.free)
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        CardColumnRule()
                        ScrollView(.vertical, showsIndicators: false) {
                            VStack(alignment: .leading, spacing: 10) {
                                ForEach(others) { volumeRow($0) }
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            } else {
                Spacer()
                ProgressView().controlSize(.small)
                    .frame(maxWidth: .infinity, alignment: .center)
                Spacer()
            }
        }
        .modifier(WidgetCardChrome())
    }

    private func headline(_ r: VolumeUsage) -> some View {
        UsageHeadline(label: "可用 \(VolumeUsage.size(r.available))", percent: r.usedPercent,
                      color: r.loadColor, secondaryPercent: r.purgeablePercent,
                      entrancePlayed: entrancePlayed)
    }

    private func metric(_ label: String, _ bytes: Int64, dot: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(VolumeUsage.size(bytes))
                .font(DS.body.monospacedDigit())
                .foregroundColor(DS.ink1)
            HStack(spacing: 5) {
                Circle().fill(dot).frame(width: 6, height: 6)
                Text(label)
                    .font(DS.secondary)
                    .foregroundColor(DS.ink3)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func detailRow(_ label: String, _ bytes: Int64) -> some View {
        HStack {
            Text(label).font(DS.secondary).foregroundColor(DS.ink2)
            Spacer()
            Text(VolumeUsage.size(bytes))
                .font(DS.secondary.monospacedDigit())
                .foregroundColor(DS.ink1)
        }
    }

    /// 外接盘一行：图标 + 盘名 + 可用/总量，下面一道细占用条
    private func volumeRow(_ v: VolumeUsage) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 7) {
                Image(nsImage: v.icon).resizable().frame(width: 16, height: 16)
                Text(v.name)
                    .font(DS.secondary)
                    .foregroundColor(DS.ink1)
                    .lineLimit(1).truncationMode(.tail)
                Spacer()
                Text("\(VolumeUsage.size(v.available)) 可用")
                    .font(DS.secondary.monospacedDigit())
                    .foregroundColor(DS.ink2)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(DS.raised)
                    Capsule().fill(v.loadColor)
                        .frame(width: max(2, geo.size.width * min(1, v.usedPercent / 100)))
                }
            }
            .frame(height: 3)
        }
    }
}

/// 天气卡：当前概览（含体感/降水）+ 逐时 6 小时 + 5 天预报 + 湿度/风/日出日落
private struct WeatherCard: View {
    let now: WeatherNow?
    let error: String?
    var entrancePlayed = true
    /// 当前时刻，跟页面那颗 3 秒心跳走。逐时条据此丢掉已经过去的钟头，
    /// 第一格永远是「现在」——不这样的话，起点只在每 15 分钟联网刷新时才前移
    var clock = Date()

    /// 还没过去的钟头。整点一到，过去的那格自己消失，后面的顶上来
    private func upcoming(_ hours: [HourForecast]) -> [HourForecast] {
        let thisHour = Calendar.current.dateInterval(of: .hour, for: clock)?.start ?? clock
        let rest = hours.filter { $0.hourStart >= thisHour }
        // 全过去了（数据太旧、还没轮到下一次刷新）就照原样显示，总比空一条强
        return rest.isEmpty ? hours : rest
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            // 卡头按文字基线对齐：标题与右侧灰色小字字号不同，居中会让小字往上飘；
            // SF Symbol 图标自带基线，跟着一起落在同一条线上
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "location.fill")
                    .font(.system(size: 11))
                    .foregroundColor(DS.ink2)
                let city = now?.city.isEmpty == false ? now!.city : "天气"
                Text(city)
                    .font(DS.title).foregroundColor(DS.ink1)
                Spacer()
                if let w = now {
                    Text(w.text).font(DS.secondary).foregroundColor(DS.ink3)
                        .baselineOffset(DS.subtitleBaselineShift(title: city, subtitle: w.text))
                }
            }
            if let w = now {
                // 2×2 排列后卡变扁变宽（2026-12-11）：左栏「此刻」（焦点行 + 逐时 + 四指标），
                // 右栏 5 天预报
                HStack(alignment: .top, spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        // 焦点行：图标 + 大温度；右侧体感与降水概率
                        HStack(alignment: .center, spacing: 10) {
                            Image(systemName: w.symbol)
                                .symbolRenderingMode(.multicolor)
                                .font(.system(size: 22))
                            Text("\(Int(w.temperature.rounded()))°")
                                .font(DS.numeral)
                                .foregroundColor(DS.ink1)
                            Spacer()
                            VStack(alignment: .trailing, spacing: 4) {
                                Text("体感 \(Int(w.apparent.rounded()))°")
                                    .font(DS.secondary)
                                    .foregroundColor(DS.ink2)
                                HStack(spacing: 3) {
                                    Image(systemName: "drop.fill")
                                        .font(.system(size: 9))
                                        .foregroundColor(.cyan.opacity(0.7))
                                    Text("\(w.precipProb)%")
                                        .font(DS.secondary)
                                        .foregroundColor(DS.ink2)
                                }
                            }
                        }
                        .entranceBit(entrancePlayed, delay: 0.1)
                        // 逐时预报：紧贴焦点行的窄条，不吃纵向空间（大梁老师定）。
                        // 一屏仍是 6 列（宽度按容器均分，与改横滑前的观感一致），
                        // 往后 24 小时靠横滑看；按列吸附，停下来不会卡在半列上
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 0) {
                                ForEach(Array(upcoming(w.hourly).enumerated()), id: \.element.id) { i, h in
                                    VStack(spacing: 3) {
                                        Text(h.hourLabel)
                                            .font(DS.secondary)
                                            .foregroundColor(DS.ink3)
                                        Image(systemName: h.symbol)
                                            .symbolRenderingMode(.multicolor)
                                            .font(.system(size: 13))
                                        Text("\(Int(h.temp.rounded()))°")
                                            .font(DS.secondary.monospacedDigit())
                                            .foregroundColor(DS.ink1)
                                    }
                                    .containerRelativeFrame(.horizontal, count: 6, spacing: 0)
                                    // 波浪只推头 6 列：后面的列出场时还在屏幕外，
                                    // 按 i 一路加下去只会让第一屏迟迟不齐
                                    .entranceBit(entrancePlayed, delay: 0.16 + Double(min(i, 5)) * 0.035)
                                }
                            }
                            .scrollTargetLayout()
                        }
                        .scrollTargetBehavior(.viewAligned)
                        // 高度必须钉死：横向 ScrollView 在纵向是贪心的，不给高度它会把
                        // 剩下的空间全吃掉，5 天预报直接被挤出卡片（离屏渲染实测）。
                        // 48 是这一列的自然高度（10pt 时刻 + 3 + 13pt 图标 + 3 + 11pt 温度），
                        // 卡里字号都是写死的，不随系统字号变，量准了就不会裁
                        .frame(height: 48)
                        Spacer(minLength: 0)
                        // 底行四指标：湿度 / 风速 / 日出 / 日落
                        let metrics = [("湿度", "\(w.humidity)%"),
                                       ("风速", String(format: "%.0f km/h", w.windSpeed)),
                                       ("日出", w.sunrise.isEmpty ? "--" : w.sunrise),
                                       ("日落", w.sunset.isEmpty ? "--" : w.sunset)]
                        HStack(spacing: 0) {
                            ForEach(Array(metrics.enumerated()), id: \.offset) { i, m in
                                bottomMetric(m.0, m.1)
                                    .entranceBit(entrancePlayed, delay: 0.55 + Double(i) * 0.035)   // 指标收尾
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    CardColumnRule()
                    // 5 天预报（大梁老师：与其留白不如填内容）：五行均分弹性区，
                    // 行高封顶 36 防天数少时拉太开
                    VStack(spacing: 0) {
                        ForEach(Array(w.days.enumerated()), id: \.element.id) { i, d in
                            HStack(spacing: 6) {
                                Text(d.dayLabel)
                                    .font(DS.body)
                                    .foregroundColor(DS.ink1)
                                    .frame(width: 36, alignment: .leading)
                                Image(systemName: d.symbol)
                                    .symbolRenderingMode(.multicolor)
                                    .font(.system(size: 14))
                                    .frame(width: 20)
                                HStack(spacing: 2) {
                                    Image(systemName: "drop.fill")
                                        .font(.system(size: 8))
                                        .foregroundColor(.cyan.opacity(0.55))
                                    Text("\(d.precipProb)%")
                                        .font(DS.secondary)
                                        .foregroundColor(DS.ink3)
                                }
                                Spacer()
                                Text("\(Int(d.tMin.rounded()))° ~ \(Int(d.tMax.rounded()))°")
                                    .font(DS.body.monospacedDigit())
                                    .foregroundColor(DS.ink1)
                                    .lineLimit(1)
                                    .fixedSize()
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .frame(maxHeight: 36)   // 行高封顶：舒展但别拉满
                            .entranceBit(entrancePlayed, delay: 0.3 + Double(i) * 0.05)   // 5 行发牌
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else if let err = error {
                Spacer()
                Text(err).font(DS.secondary).foregroundColor(DS.ink3)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .center)
                Spacer()
            } else {
                Spacer()
                ProgressView().controlSize(.small)
                    .frame(maxWidth: .infinity, alignment: .center)
                Spacer()
            }
        }
        .modifier(WidgetCardChrome())
    }

    private func bottomMetric(_ label: String, _ value: String) -> some View {
        VStack(spacing: 3) {
            Text(value)
                .font(DS.secondary.monospacedDigit())
                .foregroundColor(DS.ink1)
            Text(label)
                .font(DS.secondary)
                .foregroundColor(DS.ink3)
        }
        .frame(maxWidth: .infinity)
    }
}


/// 世界时钟卡（大梁老师 2026-08-05 定：时钟属于功能组件，与内存/天气同级）。
///
/// 侧栏那个槽位只显一个时区的 HH:mm；这张卡是它的完整形态——
/// 几个城市并排，各自的钟点、日期差、白天黑夜一眼看全。
/// 无数据源、无网络、无采样：时刻由页面心跳传进来，纯计算
private struct WorldClockCard: View {
    let now: Date
    let zones: [ClockZone]
    var entrancePlayed = true

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            // 卡头按文字基线对齐：标题与右侧灰色小字字号不同，居中会让小字往上飘；
            // SF Symbol 图标自带基线，跟着一起落在同一条线上
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "globe")
                    .font(.system(size: 11))
                    .foregroundColor(DS.ink2)
                Text("世界时钟")
                    .font(DS.title).foregroundColor(DS.ink1)
                Spacer()
            }
            if zones.isEmpty {
                Spacer()
                Text("在设置 → 刘海 → 世界时钟城市里添加")
                    .font(DS.secondary).foregroundColor(DS.ink3)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .center)
                Spacer()
            } else {
                // 2×2 排列后卡变扁变宽（2026-12-11）：城市两两并排，
                // 一屏放得下 6 城；再多往下滑
                let pairs = stride(from: 0, to: zones.count, by: 2).map {
                    Array(zones[$0..<min($0 + 2, zones.count)])
                }
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 0) {
                        ForEach(pairs.indices, id: \.self) { i in
                            if i > 0 { CardRule() }
                            HStack(spacing: 14) {
                                row(pairs[i][0])
                                CardColumnRule().frame(height: 22)
                                    .opacity(pairs[i].count > 1 ? 1 : 0)
                                if pairs[i].count > 1 {
                                    row(pairs[i][1])
                                } else {
                                    Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
                                }
                            }
                            .entranceBit(entrancePlayed, delay: 0.12 + Double(i) * 0.045)
                        }
                    }
                }
            }
        }
        .modifier(WidgetCardChrome())
    }

    private func row(_ zone: ClockZone) -> some View {
        let tz = zone.timeZone
        return HStack(spacing: 8) {
            // 昼夜标：跨时区最要紧的一眼信息——那边现在是不是该睡了
            Image(systemName: Self.isDaytime(now, tz) ? "sun.max.fill" : "moon.fill")
                .font(.system(size: 10))
                .foregroundColor(Self.isDaytime(now, tz)
                                 ? Color(hex: "#FF9F0A").opacity(0.85)
                                 : .white.opacity(0.35))
                .frame(width: 14)
            VStack(alignment: .leading, spacing: 1) {
                Text(zone.title)
                    .font(DS.body)
                    .foregroundColor(DS.ink1)
                    .lineLimit(1)
                // 那边的日期（大梁老师 2026-09-22 要的）：跨时区约时间先看日期再看钟点
                Text(ClockFormatter.dateText(for: now, zone: tz))
                    .font(DS.secondary)
                    .foregroundColor(DS.ink3)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            // 与本地的日期差：跨时区常差一天，不标出来最容易约错时间
            if let delta = Self.dayDeltaText(now, tz) {
                Text(delta)
                    .font(DS.secondary)
                    .foregroundColor(DS.ink3)
            }
            Text(ClockFormatter.text(for: now, zone: tz))
                // 标题级而非数字级：一行并排两座城市，22 号的钟点会被截成「04:…」
                .font(DS.title.monospacedDigit())
                .foregroundColor(DS.ink1)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 34)
    }

    /// 6:00–17:59 算白天。粗口径够用——这一栏是给「现在方便不方便找他」一个提示，
    /// 不是天文意义的日出日落
    static func isDaytime(_ date: Date, _ zone: TimeZone) -> Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let hour = calendar.component(.hour, from: date)
        return (6...17).contains(hour)
    }

    /// 相对本地的日期差：明天 / 昨天；同一天返回 nil（不显示）。
    ///
    /// 两个日历日期必须放进**同一个时区**再相减。
    /// 曾经各用各的时区还原成 Date 再算时间差——那样得到的是「两地零点之间的绝对间隔」，
    /// 不是日期差：本地 8/5 与东京 8/5 明明同一天，却因两个零点相差 16 小时被判成「昨天」
    /// （离屏渲染当场看见，2026-08-05）
    static func dayDeltaText(_ date: Date, _ zone: TimeZone) -> String? {
        var here = Calendar(identifier: .gregorian)
        here.timeZone = .current
        var there = Calendar(identifier: .gregorian)
        there.timeZone = zone
        let a = here.dateComponents([.year, .month, .day], from: date)
        let b = there.dateComponents([.year, .month, .day], from: date)
        // 中立日历：把两边的「年月日」当纯日期还原，差多少天就是多少天（跨月跨年同样正确）
        var neutral = Calendar(identifier: .gregorian)
        neutral.timeZone = TimeZone(identifier: "UTC") ?? .current
        guard let d1 = neutral.date(from: a), let d2 = neutral.date(from: b),
              let days = neutral.dateComponents([.day], from: d1, to: d2).day else { return nil }
        switch days {
        case 0:  return nil
        case 1:  return "明天"
        case -1: return "昨天"
        default: return days > 0 ? "+\(days) 天" : "\(days) 天"
        }
    }
}


