import AppKit
import SwiftUI

struct SettingsNotchPage: View {
    @ObservedObject var model: CompanionModel

    @ViewState private var screens = NSScreen.screens

    private enum DisplayChoice: Hashable {
        case placement(NotchPreferences.Display)
        case screen(UInt32)
    }

    var body: some View {
        SettingsPage {
            SettingsPanel("Notch appearance") {
                SettingsSwitch(
                    "Show notch controls", detail: "Reveal activities and quick controls at the top of the screen.",
                    symbol: "macbook.gen2", tint: .indigo, isOn: $model.notchPreferences.enabled
                )
                SettingsRule()
                SettingsSwitch(
                    "Show contrast outline", detail: "Make the edge of the notch easier to see on dark backgrounds.",
                    symbol: "capsule", tint: .black, isOn: $model.notchPreferences.outline
                )
                SettingsRule()
                SettingsSlider(
                    title: "Notch size", detail: "Adjust the width of the notch and its expanded panel.",
                    range: 0.85...1.2,
                    readout: model.notchPreferences.scale.formatted(.percent.precision(.fractionLength(0))),
                    value: $model.notchPreferences.scale
                )
            }

            SettingsMainQuickTiles(preferences: $model.notchPreferences)

            SettingsPanel("Display") {
                SettingsRow("Placement", detail: "Choose which display shows the notch.") {
                    Picker("Placement", selection: displayChoice) {
                        ForEach(NotchPreferences.Display.allCases.filter { $0 != .selected }) { display in
                            Text(display.rawValue).tag(DisplayChoice.placement(display))
                        }
                        if !availableDisplays.isEmpty { Divider() }
                        ForEach(availableDisplays, id: \.id) { screen in
                            Text(screen.name).tag(DisplayChoice.screen(screen.id))
                        }
                        if case .screen(let id) = displayChoice.wrappedValue, !availableDisplays.contains(where: { $0.id == id }) {
                            Text("Disconnected Display").tag(DisplayChoice.screen(id))
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                SettingsRule()
                SettingsSwitch("Show in fullscreen", detail: "Keep notch controls available in fullscreen apps.", isOn: $model.notchPreferences.showInFullscreen)
                SettingsRule()
                SettingsSwitch("Simulate notch on other displays", detail: "Show a virtual notch on displays without a camera cutout.", isOn: $model.notchPreferences.simulatedNotch)
                SettingsRule()
                SettingsSwitch(
                    "Limit capture of the notch", detail: "Hide the notch from tools that respect window sharing settings.",
                    symbol: "camera.viewfinder", tint: .red, isOn: $model.notchPreferences.hideFromCapture
                )
            }

            SettingsPanel("Gestures and activities") {
                SettingsSwitch(
                    "Open on hover", detail: "Expand when the pointer rests on the notch.",
                    symbol: "cursorarrow", tint: .orange, isOn: $model.notchPreferences.hoverToExpand
                )
                SettingsRule()
                SettingsSwitch(
                    "Trackpad haptics", detail: "Give a short tactile response during notch interactions.",
                    symbol: "hand.point.up.left.fill", tint: Color(red: 0.94, green: 0.54, blue: 0.12), isOn: $model.notchPreferences.haptics
                )
                SettingsRule()
                SettingsSwitch("Reverse track-swipe direction", detail: "Swap which horizontal swipe skips forward.", isOn: $model.notchPreferences.reverseHorizontalSwipe)
                SettingsRule()
                SettingsRow("Idle activity", detail: "Choose what appears when there is no active call, transfer, or playback.") {
                    Picker("Idle activity", selection: $model.notchPreferences.idleActivity) {
                        ForEach(NotchPreferences.IdleActivity.allCases) { activity in
                            Text(activity.rawValue).tag(activity)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
            }

            SettingsPanel("Activity priority") {
                let activities = model.notchPreferences.orderedActivities
                ForEach(Array(activities.enumerated()), id: \.element) { index, activity in
                    if index > 0 { SettingsRule() }
                    SettingsRow(activity.rawValue) {
                        HStack(spacing: 8) {
                            priorityButton(activity, index: index, offset: -1, count: activities.count)
                            priorityButton(activity, index: index, offset: 1, count: activities.count)
                        }
                        .buttonStyle(.borderless)
                    }
                }
                SettingsRule()
                SettingsRow("Highest priority appears first", detail: "Incoming calls always take priority.") {
                    EmptyView()
                }
            }

            SettingsPanel("Accessibility") {
                SettingsSwitch(
                    "Reduce motion", detail: "Use shorter transitions when opening or closing the notch.",
                    symbol: "figure.walk.motion", tint: .indigo, isOn: $model.notchPreferences.reduceMotion
                )
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            screens = NSScreen.screens
        }
    }

    private func priorityButton(_ activity: NotchPreferences.ActiveActivity, index: Int, offset: Int,
                                count: Int) -> some View {
        let target = index + offset
        let direction = offset < 0 ? "up" : "down"
        return Button {
            var activities = model.notchPreferences.orderedActivities
            guard let current = activities.firstIndex(of: activity), activities.indices.contains(current + offset) else { return }
            activities.swapAt(current, current + offset)
            model.notchPreferences.activityPriority = activities
        } label: {
            Image(systemName: "chevron.\(direction)").frame(width: 18, height: 18)
        }
        .disabled(!(0..<count).contains(target))
        .accessibilityLabel("Move \(activity.rawValue) \(direction)")
        .help("Move \(activity.rawValue) \(direction)")
    }

    private var availableDisplays: [(id: UInt32, name: String)] {
        let identifiers = screens.compactMap { screen in
            screen.notchDisplayID.map { (id: $0, name: screen.localizedName) }
        }
        if identifiers.count == Set(identifiers.map(\.name)).count { return identifiers }
        let nameCounts = Dictionary(grouping: identifiers, by: \.name)
        return identifiers.enumerated().map { index, screen in
            (id: screen.id, name: nameCounts[screen.name]?.count == 1 ? screen.name : "\(screen.name) \(index + 1)")
        }
    }

    private var displayChoice: Binding<DisplayChoice> {
        Binding(get: {
            if model.notchPreferences.display == .selected {
                return model.notchPreferences.displayID.map(DisplayChoice.screen) ?? .placement(.automatic)
            }
            return .placement(model.notchPreferences.display)
        }, set: { choice in
            var next = model.notchPreferences
            switch choice {
            case .placement(let display):
                next.display = display
                next.displayID = nil
            case .screen(let id):
                next.display = .selected
                next.displayID = id
            }
            model.notchPreferences = next
        })
    }
}
