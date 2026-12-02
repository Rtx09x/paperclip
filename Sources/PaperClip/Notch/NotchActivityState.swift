import Foundation

enum NotchPanelID: Equatable {
    case main, timer, media, phoneMedia, calendar, transfer(String), call
}

/// One policy for activity priority and available pages, independent of windows and motion.
struct NotchActivityState {
    let snapshot: NotchSnapshot
    let preferences: NotchPreferences
    let playbackWasRecent: Bool
    let selection: NotchPanelID?
    let hud: NotchHUD?
    var completedTransfer: NotchTransfer? = nil

    var activeTransfer: NotchTransfer? {
        snapshot.transfers.first { $0.state == .running }
            ?? snapshot.transfers.first { $0.state == .awaitingAcceptance }
            ?? snapshot.transfers.first { $0.state == .waiting }
    }

    var compactActivity: NotchActivity {
        if let call = snapshot.call, call.state == .ringing { return .call(call) }
        let activity = primaryActivity
        if case .transfer = activity { return activity }
        if case .call = activity, let transfer = activeTransfer, hud != nil { return .transfer(transfer) }
        if let hud { return .hud(hud) }
        return activity
    }

    private var primaryActivity: NotchActivity {
        for activity in preferences.orderedActivities {
            switch activity {
            case .transfer:
                if let transfer = activeTransfer ?? completedTransfer { return .transfer(transfer) }
            case .call:
                if let call = snapshot.call { return .call(call) }
            case .media:
                if let media = snapshot.media, media.playing && media.playbackStateKnown { return .media(media) }
            }
        }
        return idleActivity
    }

    private var idleActivity: NotchActivity {
        switch preferences.idleActivity {
        case .quiet: return .quiet
        case .media: return snapshot.media.map(NotchActivity.media) ?? .quiet
        case .calendar: return snapshot.calendar.map(NotchActivity.calendar) ?? .quiet
        case .combined: return snapshot.media.map(NotchActivity.media) ?? snapshot.calendar.map(NotchActivity.calendar) ?? .quiet
        case .mostRecent:
            if playbackWasRecent, let media = snapshot.media { return .media(media) }
            return snapshot.calendar.map(NotchActivity.calendar) ?? snapshot.media.map(NotchActivity.media) ?? .quiet
        }
    }

    var expandedActivity: NotchActivity {
        if let call = snapshot.call, call.state == .ringing { return .call(call) }
        if let selection, let selected = activity(for: selection) { return selected }
        let primary = primaryActivity
        return primary == .quiet ? .main : primary
    }

    var availablePanels: [NotchPanelID] {
        var panels = [panel(for: primaryActivity), .main].compactMap { $0 }
        func append(_ panel: NotchPanelID) {
            if !panels.contains(panel) { panels.append(panel) }
        }
        for activity in preferences.orderedActivities {
            switch activity {
            case .transfer:
                if let activeTransfer { append(.transfer(activeTransfer.id)) }
            case .call:
                if snapshot.call != nil { append(.call) }
            case .media:
                for item in [snapshot.media, snapshot.secondaryMedia].compactMap({ $0 }) {
                    append(item.isPhone ? .phoneMedia : .media)
                }
            }
        }
        if snapshot.calendar != nil { append(.calendar) }
        for transfer in snapshot.transfers { append(.transfer(transfer.id)) }
        if let completedTransfer { append(.transfer(completedTransfer.id)) }
        return panels
    }

    func panel(for activity: NotchActivity) -> NotchPanelID? {
        switch activity {
        case .main: return .main
        case .timer: return .timer
        case .media(let item): return item.isPhone ? .phoneMedia : .media
        case .calendar: return .calendar
        case .transfer(let transfer): return .transfer(transfer.id)
        case .call: return .call
        case .quiet, .hud, .drop: return nil
        }
    }

    func activity(for panel: NotchPanelID) -> NotchActivity? {
        switch panel {
        case .main: return .main
        case .timer: return .timer
        case .media, .phoneMedia:
            return [snapshot.media, snapshot.secondaryMedia].compactMap { $0 }.first {
                $0.isPhone == (panel == .phoneMedia)
            }.map(NotchActivity.media)
        case .calendar: return snapshot.calendar.map(NotchActivity.calendar)
        case .call: return snapshot.call.map(NotchActivity.call)
        case .transfer(let id):
            let transfer = completedTransfer.flatMap { $0.id == id ? $0 : nil }
                ?? snapshot.transfers.first { $0.id == id }
            return transfer.map(NotchActivity.transfer)
        }
    }

}
