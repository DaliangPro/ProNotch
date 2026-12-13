import SwiftUI

/// 组件：展开后组件页的四张卡开关，以及世界时钟城市、天气预警。
/// 时钟城市、预警类型、定位警告都是条件行
struct WidgetsPage: View {
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var weather: WeatherStore

    @State private var cityPopover = false
    @State private var locationGranted = true

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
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
                            Text(citySummary).font(SettingsFont.caption).foregroundColor(SettingsTheme.textMuted)
                                .lineLimit(1).truncationMode(.tail)
                            TextButton(title: "编辑") { cityPopover = true }
                                .popover(isPresented: $cityPopover, arrowEdge: .bottom) { CityPicker() }
                        }
                    }
                    CardDivider()
                }
                // 预警独立于天气卡显示：关掉天气卡仍按设置弹预警；关此开关才停 900 秒兜底刷新
                SettingsRow(title: "天气预警") {
                    HStack(spacing: 12) {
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
                if !locationGranted && (settings.weatherWidgetEnabled || settings.weatherAlertsEnabled) {
                    CardDivider()
                    WarningRow(text: "定位未授权，天气无法更新", action: "去授权") {
                        PermissionStatus.openSystemSettings(.location)
                    }
                }
            }

        }
        .onAppear { locationGranted = PermissionStatus.granted(.location) }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            locationGranted = PermissionStatus.granted(.location)
        }
    }

    private var citySummary: String {
        settings.clockCardZones.isEmpty ? "未选" : settings.clockCardZones.map(\.title).joined(separator: "、")
    }

    private func tileIcon(_ name: String, on: Bool) -> some View {
        Image(systemName: name).font(.system(size: 14))
            .foregroundColor(on ? SettingsTheme.text : SettingsTheme.textMuted)
            .frame(width: 18, height: 16)   // 定高：云朵太阳比别的图标高，不定高那张磁贴会被撑高一截
    }
}

/// 时钟卡城市多选（弹出层）：点选即增删，点击顺序即卡上顺序
struct CityPicker: View {
    @EnvironmentObject var settings: SettingsStore

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("世界时钟城市").font(SettingsFont.title).foregroundColor(SettingsTheme.text)
            // 普通 Grid 而不是 LazyVGrid：城市就二十来个用不着懒加载，懒加载在离屏快照里还渲不出来
            let zones = Array(ClockZone.allCases)
            Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                ForEach(Array(stride(from: 0, to: zones.count, by: 3)), id: \.self) { start in
                    GridRow {
                        ForEach(zones[start..<min(start + 3, zones.count)]) { zone in cell(zone) }
                    }
                }
            }
        }
        .padding(SettingsRowMetrics.inset).frame(width: 380)
        .background(SettingsTheme.card)
        .preferredColorScheme(.dark)
    }

    private func cell(_ zone: ClockZone) -> some View {
        let on = settings.clockCardZones.contains(zone)
        return Button {
            if on { settings.clockCardZones.removeAll { $0 == zone } }
            else { settings.clockCardZones.append(zone) }
        } label: {
            // 选中的城市右侧标序号：点击顺序即卡上顺序，靠数字表达，不写说明
            HStack(spacing: 4) {
                Text(zone.title).font(SettingsFont.caption)
                    .foregroundColor(on ? SettingsTheme.text : SettingsTheme.textMuted)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if let i = settings.clockCardZones.firstIndex(of: zone) {
                    Text("\(i + 1)").font(SettingsFont.caption.monospacedDigit())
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
