import SwiftUI

/// 刘海：示意图直接点槽位、组件页三张磁贴、音量亮度两个选片。
/// 时区、时钟城市、预警类型、权限警告都是条件行，默认状态一屏放下
struct NotchPage: View {
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var weather: WeatherStore

    @State private var cityPopover = false
    @State private var locationGranted = true
    @State private var axGranted = true
    /// 左/右两行正在改哪类屏的槽位。只有外接屏在用时直接落到外接屏
    @State private var editingExternal = false

    /// 左/右两行绑到当前所选屏幕那一套槽位上
    private var leftBinding: Binding<NotchSlot> {
        editingExternal ? $settings.externalLeftSlot : $settings.leftSlot
    }
    private var rightBinding: Binding<NotchSlot> {
        editingExternal ? $settings.externalRightSlot : $settings.rightSlot
    }
    private var anyClockSlot: Bool {
        [settings.leftSlot, settings.rightSlot, settings.externalLeftSlot, settings.externalRightSlot]
            .contains(.clock)
    }

    /// 正在改的这块屏显不显示刘海。不许两类都关：关掉最后一个开着的等于让刘海消失
    private var shownOnEditingScreen: Binding<Bool> {
        Binding(get: { editingExternal ? settings.notchScreenMode.external : settings.notchScreenMode.builtIn },
                set: { on in
                    var mode = settings.notchScreenMode
                    if editingExternal { mode.external = on } else { mode.builtIn = on }
                    guard mode.builtIn || mode.external else { return }
                    settings.notchScreenMode = mode
                })
    }

    /// 只接着一类屏时，左/右两行必须落到那一类上（否则改了看不见效果）
    private func syncEditingScreen() {
        let kinds = screenKinds
        if !kinds.builtIn { editingExternal = true }
        if kinds.external == nil { editingExternal = false }
    }

    /// 此刻接着哪几类屏（不看显示开关：关掉的屏也要能在预览里重新打开）
    private var screenKinds: (builtIn: Bool, external: CGSize?) {
        NotchGeometry.screenKinds(for: .all)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionLabel(text: "收起时两侧")
            SettingsCard {
                // 内置屏、外接屏各一套槽位（大梁老师 2026-12-10：信息可以只放在某一块屏上）。
                // 两类屏都接着时顶上选屏，预览只画选中那块，下面几行都改这一块；只接一块屏时不出现选屏和显示开关
                let both = screenKinds.builtIn && screenKinds.external != nil
                if both {
                    SettingsRow(title: "屏幕") {
                        SegmentedPicker(options: [false, true], title: { $0 ? "外接屏" : "内置屏" },
                                        selection: $editingExternal)
                    }
                }
                NotchPreview(external: editingExternal)
                    .padding(.horizontal, 14).padding(.top, both ? 4 : 16).padding(.bottom, 6)
                if both {
                    SettingsRow(title: "在这块屏显示") { ThemedSwitch(isOn: shownOnEditingScreen) }
                }
                // 这块屏关着时左右槽位没有意义，收起来
                if !both || shownOnEditingScreen.wrappedValue {
                    SettingsRow(title: "左侧") {
                        SegmentedPicker(options: NotchSlot.allCases, title: { $0.title }, selection: leftBinding)
                    }
                    SettingsRow(title: "右侧") {
                        SegmentedPicker(options: NotchSlot.allCases, title: { $0.title }, selection: rightBinding)
                    }
                }
                if anyClockSlot {
                    SettingsRow(title: "时区") {
                        PopupMenu(label: settings.clockZone.title) {
                            ForEach(ClockZone.allCases) { zone in
                                Button(zone.title) { settings.clockZone = zone }
                            }
                        }
                    }
                }
            }

            SectionLabel(text: "显示")
            SettingsCard {
                SettingsRow(title: "全屏时隐藏") { ThemedSwitch(isOn: $settings.hideNotchInFullscreen) }
            }

            SectionLabel(text: "组件页")
            HStack(spacing: 8) {
                SettingsTile(title: "内存卡", isOn: settings.memoryWidgetEnabled,
                             action: { settings.memoryWidgetEnabled.toggle() }) {
                    tileIcon("memorychip", on: settings.memoryWidgetEnabled)
                }
                SettingsTile(title: "磁盘卡", isOn: settings.diskWidgetEnabled,
                             action: { settings.diskWidgetEnabled.toggle() }) {
                    tileIcon("internaldrive", on: settings.diskWidgetEnabled)
                }
                SettingsTile(title: "世界时钟", isOn: settings.clockWidgetEnabled,
                             action: { settings.clockWidgetEnabled.toggle() }) {
                    tileIcon("clock", on: settings.clockWidgetEnabled)
                }
                SettingsTile(title: "天气卡", isOn: settings.weatherWidgetEnabled,
                             action: { settings.weatherWidgetEnabled.toggle() }) {
                    tileIcon("cloud.sun", on: settings.weatherWidgetEnabled)
                }
            }
            SettingsCard {
                if settings.clockWidgetEnabled {
                    SettingsRow(title: "世界时钟城市") {
                        HStack(spacing: 12) {
                            Text(citySummary).font(.system(size: 12)).foregroundColor(SettingsTheme.textMuted)
                                .lineLimit(1).truncationMode(.tail)
                            TextButton(title: "编辑") { cityPopover = true }
                                .popover(isPresented: $cityPopover, arrowEdge: .bottom) { CityPicker() }
                        }
                    }
                    CardDivider()
                }
                // 预警独立于天气卡显示：关掉天气卡仍按设置弹预警；关此开关才停 900 秒兜底刷新
                SettingsRow(title: "天气预警") {
                    HStack(spacing: 14) {
                        PopupMenu(label: "预览") {
                            ForEach(WeatherStore.previewAlerts, id: \.label) { item in
                                Button(item.label) { weather.preview(item.alert) }
                            }
                            Divider()
                            Button("停止") { weather.dismissAlert() }
                        }
                        ThemedSwitch(isOn: $settings.weatherAlertsEnabled)
                    }
                }
                if settings.weatherAlertsEnabled {
                    CardDivider()
                    SettingsRow(title: "预警类型") {
                        ChipGroup(options: WeatherAlertType.allCases, title: { $0.displayName },
                                  isOn: { settings.weatherAlertTypes.contains($0) },
                                  toggle: { type in
                                      if settings.weatherAlertTypes.contains(type) { settings.weatherAlertTypes.remove(type) }
                                      else { settings.weatherAlertTypes.insert(type) }
                                  })
                    }
                }
                if !locationGranted && (settings.weatherWidgetEnabled || settings.weatherAlertsEnabled
                                        || settings.leftSlot == .weather || settings.rightSlot == .weather) {
                    CardDivider()
                    WarningRow(text: "定位未授权，天气无法更新", action: "去授权") {
                        PermissionStatus.openSystemSettings(.location)
                    }
                }
            }

            SettingsCard {
                SettingsRow(title: "按键时显示") {
                    ChipGroup(options: ["音量", "亮度"], title: { $0 },
                              icon: { $0 == "音量" ? "speaker.wave.2" : "sun.max" },
                              isOn: { $0 == "音量" ? settings.volumeHUDEnabled : settings.brightnessHUDEnabled },
                              toggle: { name in
                                  if name == "音量" { settings.volumeHUDEnabled.toggle() }
                                  else { settings.brightnessHUDEnabled.toggle() }
                              })
                }
                if !axGranted && (settings.volumeHUDEnabled || settings.brightnessHUDEnabled) {
                    CardDivider()
                    WarningRow(text: "辅助功能未授权，按键时不会显示", action: "去授权") {
                        PermissionStatus.openSystemSettings(.accessibility)
                    }
                }
            }
        }
        .onAppear {
            refreshPermissions()
            syncEditingScreen()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshPermissions()
        }
    }

    private var citySummary: String {
        settings.clockCardZones.isEmpty ? "未选" : settings.clockCardZones.map(\.title).joined(separator: "、")
    }

    private func tileIcon(_ name: String, on: Bool) -> some View {
        Image(systemName: name).font(.system(size: 14))
            .foregroundColor(on ? SettingsTheme.text : SettingsTheme.textMuted)
            .frame(width: 16)
    }

    private func refreshPermissions() {
        locationGranted = PermissionStatus.granted(.location)
        axGranted = PermissionStatus.granted(.accessibility)
    }
}

/// 时钟卡城市多选（弹出层）：点选即增删，点击顺序即卡上顺序
private struct CityPicker: View {
    @EnvironmentObject var settings: SettingsStore

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("世界时钟城市").font(.system(size: 13, weight: .medium)).foregroundColor(SettingsTheme.text)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: 3), spacing: 6) {
                ForEach(ClockZone.allCases) { zone in
                    let on = settings.clockCardZones.contains(zone)
                    Button {
                        if on { settings.clockCardZones.removeAll { $0 == zone } }
                        else { settings.clockCardZones.append(zone) }
                    } label: {
                        // 选中的城市右侧标序号：点击顺序即卡上顺序，靠数字表达，不写说明
                        HStack(spacing: 4) {
                            Text(zone.title).font(.system(size: 12))
                                .foregroundColor(on ? SettingsTheme.text : SettingsTheme.textMuted)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                            if let i = settings.clockCardZones.firstIndex(of: zone) {
                                Text("\(i + 1)").font(.system(size: 11).monospacedDigit())
                                    .foregroundColor(SettingsTheme.textSecondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(on ? SettingsTheme.fillOn : SettingsTheme.fillOff))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(16).frame(width: 380)
        .background(SettingsTheme.card)
        .preferredColorScheme(.dark)
    }
}
