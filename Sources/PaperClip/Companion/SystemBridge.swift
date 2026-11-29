import AppKit
import Foundation

extension CompanionModel {
    func configureSystem() {
        system.onPowerChange = { [weak self] _ in self?.sendPower() }
        system.onMediaChange = { [weak self] _ in self?.sendMedia() }
        system.onAudioChange = { [weak self] _ in
            guard let self, self.preferences.media, self.system.media != nil else { return }
            self.sendMedia()
        }
        system.onSleepChange = { [weak self] sleeping in
            guard let self else { return }
            self.refreshClipboard()
            if sleeping {
                self.weather.setCalendarVisible(false)
                self.handsFree.disconnect()
            } else {
                self.weather.refreshIfNeeded()
            }
        }
        system.onCalendarReminder = { [weak self] reminder in
            guard let self, self.link.isConnected else { return }
            let starts = reminder.event.startDate.formatted(date: .omitted, time: .shortened)
            self.post([
                "type": "calendarReminder",
                "id": "\(reminder.event.id)|\(reminder.scheduledAt.timeIntervalSince1970)",
                "title": reminder.event.title,
                "body": reminder.event.isAllDay ? "All day" : "Starts at \(starts)"
            ], reportFailure: false)
        }
        system.start()
    }

    func sendPower() {
        guard let power = system.power, link.isConnected else { return }
        post(["type": "battery", "level": power.level, "charging": power.charging],
             reportFailure: false)
    }

    func sendMedia() {
        guard link.isConnected else { return }
        let media = preferences.media ? system.media : nil
        var state: [String: Any] = ["type": "mediaState", "available": media != nil]
        if let media {
            state["title"] = media.title
            state["artist"] = media.artist
            state["source"] = media.source
            state["playing"] = media.playing
            state["position"] = media.position(at: .now)
            state["duration"] = media.duration
            state["actions"] = media.actions
            if let volume = system.audio?.volume { state["volume"] = Int((volume * 100).rounded()) }
            if let artwork = media.artwork, artwork.count < 300_000 {
                state["artwork"] = artwork.base64EncodedString()
            }
        }
        post(state, reportFailure: false)
    }

    func mediaAction(_ action: String, position: Int64?, volume: Int?) {
        if let media = phoneMedia {
            guard media.actions.contains(action) else { return }
            var message: [String: Any] = ["type": "mediaCommand", "action": action]
            message["position"] = position
            message["volume"] = volume
            post(message)
        } else {
            system.performMediaAction(action, position: position, volume: volume)
        }
    }

    func makeNotchSnapshot() -> NotchSnapshot {
        NotchSnapshot(
            deviceName: displayedPhoneName,
            connected: link.isConnected,
            battery: phoneBattery,
            charging: phoneCharging,
            ringing: phoneRinging || ringingLocally,
            transfers: transfers.items.compactMap(notchTransfer),
            call: call,
            media: notchMedia,
            hud: preferences.systemFeedback ? notchHUD : nil,
            calendar: preferences.calendar ? notchCalendar : nil
        )
    }

    private func notchTransfer(_ item: TransferItem) -> NotchTransfer? {
        let state: NotchTransfer.State
        switch item.status {
        case .transferring: state = .running
        case .paused: state = .paused
        case .awaitingAcceptance where item.direction == .incoming: state = .awaitingAcceptance
        case .queued, .offered, .awaitingAcceptance: state = .waiting
        case .completed, .rejected, .canceled, .failed: return nil
        }
        return NotchTransfer(id: item.id, name: item.name, fraction: item.fractionCompleted,
                             state: state, incoming: item.direction == .incoming, detail: item.error)
    }

    private var notchMedia: NotchMedia? {
        if let phoneMedia { return phoneMedia }
        guard preferences.localMusic, let media = system.media else { return nil }
        let audio = system.audio
        return NotchMedia(title: media.title, artist: media.artist, source: media.source,
                          playing: media.playing, position: media.position(at: .now),
                          duration: media.duration, actions: media.actions,
                          output: audio?.outputName, volume: audio?.volume, artwork: media.artwork,
                          shuffle: media.shuffle, repeatMode: media.repeatMode, favorite: media.favorite,
                          sampledAt: .now, canOpenPlayer: true)
    }

    private var notchHUD: NotchHUD? {
        guard let hud = system.hud else { return nil }
        let symbol: String
        switch hud.kind {
        case .charging: symbol = "bolt.fill"
        case .battery: symbol = "battery.25"
        case .lowPowerMode: symbol = "leaf.fill"
        case .volume: symbol = "speaker.wave.2"
        case .audioOutput: symbol = "headphones"
        case .brightness: symbol = "sun.max"
        }
        return NotchHUD(id: hud.kind.rawValue, issuedAt: hud.issuedAt, symbol: symbol, title: hud.title, detail: hud.detail, fraction: hud.fraction)
    }

    private var notchCalendar: NotchCalendar {
        let calendar = system.calendar
        return NotchCalendar(selectedDay: calendar.selectedDay, events: calendar.events.map { event in
            NotchCalendar.Event(id: event.id, title: event.title,
                                time: event.isAllDay ? "All day" : event.startDate.formatted(date: .omitted, time: .shortened),
                                colorHex: event.color)
        }, daysWithEvents: calendar.daysWithEvents, needsAccess: calendar.access == .notDetermined,
           accessDenied: calendar.access == .denied,
           weather: Calendar.autoupdatingCurrent.isDateInToday(calendar.selectedDay) ? weather.caption : nil)
    }
}
