import SwiftUI

/// 刘海：收起时的样子——选屏、预览、左右槽位、时区，加全屏隐藏与按键时显示。
/// 展开后的组件页另起一页（WidgetsPage），两页一个管收起、一个管展开
struct NotchPage: View {
    @EnvironmentObject var settings: SettingsStore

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
                    .padding(.horizontal, SettingsRowMetrics.inset)
                    .padding(.top, both ? 4 : SettingsRowMetrics.inset).padding(.bottom, 3)   // 3 + 下一行的 11 = 上方的 14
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
                if !locationGranted && [settings.leftSlot, settings.rightSlot,
                                        settings.externalLeftSlot, settings.externalRightSlot].contains(.weather) {
                    WarningRow(text: "定位未授权，天气无法更新", action: "去授权") {
                        PermissionStatus.openSystemSettings(.location)
                    }
                }
            }

            SectionLabel(text: "显示")
            SettingsCard {
                SettingsRow(title: "全屏时隐藏") { ThemedSwitch(isOn: $settings.hideNotchInFullscreen) }
                CardDivider()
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

    private func refreshPermissions() {
        locationGranted = PermissionStatus.granted(.location)
        axGranted = PermissionStatus.granted(.accessibility)
    }
}
