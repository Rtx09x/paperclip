import AppKit
import SwiftUI

enum SettingsSection: String, Identifiable {
    case general = "General"
    case notch = "Notch"
    case feedback = "System Feedback"
    case playback = "Now Playing"
    case calendar = "Calendar"
    case weather = "Weather"
    case lockScreen = "Lock Screen"
    case phone = "Phone"
    case files = "Files"
    case history = "History"
    case quickGuide = "Quick Guide"
    case about = "About"

    var title: String { rawValue }

    var id: Self { self }

    var symbol: String {
        switch self {
        case .general: return "gearshape.fill"
        case .notch: return "macbook.gen2"
        case .feedback: return "slider.horizontal.3"
        case .playback: return "play.fill"
        case .calendar: return "calendar"
        case .weather: return "cloud.sun.fill"
        case .lockScreen: return "lock.fill"
        case .phone: return "iphone.gen3"
        case .files: return "folder.fill"
        case .history: return "clock"
        case .quickGuide: return "questionmark.circle.fill"
        case .about: return "info.circle.fill"
        }
    }

    var tint: Color {
        switch self {
        case .general: return Color(red: 0.47, green: 0.48, blue: 0.52)
        case .notch: return Color(red: 0.43, green: 0.35, blue: 0.71)
        case .feedback: return Color(red: 0.05, green: 0.67, blue: 0.71)
        case .playback: return Color(red: 0.81, green: 0.26, blue: 0.43)
        case .calendar: return Color(red: 0.11, green: 0.48, blue: 0.85)
        case .weather: return Color(red: 0.81, green: 0.42, blue: 0.13)
        case .lockScreen: return Color(red: 0.38, green: 0.37, blue: 0.61)
        case .phone: return Color(red: 0.20, green: 0.54, blue: 0.43)
        case .files: return Color(red: 0.16, green: 0.49, blue: 0.71)
        case .history: return Color(red: 0.65, green: 0.43, blue: 0.24)
        case .quickGuide: return .teal
        case .about: return .gray
        }
    }

    var summary: String {
        switch self {
        case .general: return "Startup, the menu bar, and idle sleep."
        case .notch: return "Display, appearance, and gestures."
        case .feedback: return "Overlays and status updates shown in the notch."
        case .playback: return "Playback controls and track information."
        case .calendar: return "Upcoming events and reminders."
        case .weather: return "City and where to show current conditions."
        case .lockScreen: return "Optional information shown while your Mac is locked."
        case .phone: return "Pair your Android phone and choose what it shares."
        case .files: return "Choose where received files go and how transfers start."
        case .history: return "Find transfers and phone notifications."
        case .quickGuide: return "Notch gestures, clipboard shortcuts, and sharing."
        case .about: return "Version and open-source acknowledgements."
        }
    }
}

struct SettingsWindow: View {
    @ObservedObject var model: CompanionModel
    let link: MacLink
    let prefs: Preferences
    let system: SystemActivities
    let transfers: FileTransfers
    @Binding var selection: SettingsSection?
    let showWelcome: () -> Void
    @Environment(\.accessibilityReduceTransparency) private var systemReducesTransparency
    @ViewState private var columnVisibility: NavigationSplitViewVisibility = .all
    @ViewState private var navigationHistory = SettingsNavigationHistory()

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            List(selection: sidebarSelection) {
                sidebarGroup("PaperClip", sections: [.general, .notch, .quickGuide, .about])
                sidebarGroup("Activities", sections: [.playback, .calendar, .weather, .feedback, .lockScreen])
                sidebarGroup("Companion", sections: [.phone, .files, .history])
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            .navigationSplitViewColumnWidth(min: 190, ideal: 200, max: 222)
            .accessibilityIdentifier("paperclip.settings.sidebar")
        } detail: {
            NavigationStack {
                detail(currentSection)
                    .environment(\.settingsSectionTint, currentSection.tint)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .toolbar { settingsToolbar }
            }
        }
        .navigationTitle(currentSection.title)
        .navigationSubtitle(currentSection.summary)
        .background {
            if reducesTransparency {
                Color(nsColor: .windowBackgroundColor).ignoresSafeArea()
            } else {
                SettingsWindowMaterial().ignoresSafeArea()
            }
        }
        .environment(\.settingsReduceTransparency, reducesTransparency)
        .onAppear { navigationHistory.visit(currentSection) }
        .onChange(of: currentSection) { _, section in
            navigationHistory.visit(section)
            if section != .phone { link.setPairingVisible(false) }
        }
        .alert("PaperClip", isPresented: Binding(
            get: { model.feedback != nil },
            set: { if !$0 { model.feedback = nil } }
        )) {
            Button("OK") { model.feedback = nil }
        } message: {
            Text(model.feedback ?? "")
        }
    }

    private var currentSection: SettingsSection { selection ?? .general }
    private var reducesTransparency: Bool { systemReducesTransparency || model.notchPreferences.reduceTransparency == true }

    private var sidebarSelection: Binding<SettingsSection?> {
        Binding(get: { currentSection }, set: { section in
            guard let section, section != currentSection else { return }
            selection = section
        })
    }

    private func sidebarGroup(_ title: String, sections: [SettingsSection]) -> some View {
        Section {
            ForEach(sections) { section in
                NavigationLink(value: section) {
                    SettingsSidebarRow(section: section)
                        .accessibilityAddTraits(currentSection == section ? .isSelected : [])
                }
            }
        } header: {
            Text(title)
        }
    }

    @ToolbarContentBuilder
    private var settingsToolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            SettingsToolbarGlass(reducesTransparency: reducesTransparency) {
                Button {
                    columnVisibility = columnVisibility == .detailOnly ? .all : .detailOnly
                } label: {
                    Image(systemName: "sidebar.left")
                        .font(.system(size: 15, weight: .medium))
                        .frame(width: 33, height: 32)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(columnVisibility == .detailOnly ? "Show Sidebar" : "Hide Sidebar")
                .help(columnVisibility == .detailOnly ? "Show Sidebar" : "Hide Sidebar")
            }
        }
        .hideSharedBackground()

        ToolbarItem(placement: .navigation) {
            SettingsToolbarGlass(reducesTransparency: reducesTransparency) {
                HStack(spacing: 0) {
                    historyButton("Back", symbol: "chevron.backward", offset: -1)
                        .keyboardShortcut("[", modifiers: .command)
                    historyButton("Forward", symbol: "chevron.forward", offset: 1)
                        .keyboardShortcut("]", modifiers: .command)
                }
            }
        }
        .hideSharedBackground()
    }

    private func historyButton(_ title: String, symbol: String, offset: Int) -> some View {
        Button {
            if let section = navigationHistory.move(by: offset) { selection = section }
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 33, height: 32)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(!navigationHistory.canMove(by: offset))
        .accessibilityLabel(title)
        .help(title)
    }

    @ViewBuilder
    private func detail(_ section: SettingsSection) -> some View {
        switch section {
        case .general:
            SettingsGeneralPage(model: model, prefs: prefs, system: system)
        case .notch:
            SettingsNotchPage(model: model)
        case .feedback:
            SettingsFeedbackPage(model: model, prefs: prefs, system: system)
        case .playback:
            SettingsPlaybackPage(model: model, prefs: prefs, system: system)
        case .calendar:
            SettingsCalendarPage(model: model, prefs: prefs, system: system, openWeather: openWeather)
        case .weather:
            WeatherSettings(weather: model.weather, prefs: prefs)
        case .phone:
            SettingsPhonePage(model: model, link: link, prefs: prefs)
        case .files:
            SettingsFilesPage(model: model, link: link, transfers: transfers)
        case .history:
            HistoryPane(transfers: transfers, notices: model.notices)
        case .quickGuide:
            SettingsQuickGuidePage()
        case .about:
            SettingsAboutPage(showWelcome: showWelcome)
        case .lockScreen:
            SettingsLockScreenPage(prefs: prefs, walkAway: model.walkAwayLock, link: model.link, openWeather: openWeather)
        }
    }

    private func openWeather() { selection = .weather }
}

private extension ToolbarContent {
    @ToolbarContentBuilder
    func hideSharedBackground() -> some ToolbarContent {
        if #available(macOS 26.0, *) {
            sharedBackgroundVisibility(.hidden)
        } else {
            self
        }
    }
}

private struct SettingsNavigationHistory {
    private var sections: [SettingsSection] = []
    private var position: Int = -1

    mutating func visit(_ section: SettingsSection) {
        if sections.indices.contains(position), sections[position] == section { return }
        sections.removeSubrange((position + 1)..<sections.count)
        sections.append(section)
        position = sections.count - 1
    }

    func canMove(by offset: Int) -> Bool { sections.indices.contains(position + offset) }

    mutating func move(by offset: Int) -> SettingsSection? {
        guard canMove(by: offset) else { return nil }
        position += offset
        return sections[position]
    }
}
