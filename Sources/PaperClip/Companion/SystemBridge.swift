import AppKit
import Foundation
import ImageIO

extension CompanionModel {
    func applyPreferences() {
        let paired = link.peerName != nil
        link.setBluetoothEnabled(preferences.bluetooth)
        transfers.setPaired(paired)
        system.setSystemEventFeedback(
            volume: preferences.volumeFeedback,
            brightness: preferences.brightnessFeedback,
            power: preferences.powerFeedback,
            lowBatteryThreshold: preferences.macLowBatteryThreshold
        )
        refreshMacMediaObservation()
        updateNotchSystemFeedback()
        system.setScreenLockSoundsEnabled(preferences.screenLockSounds)
        system.setLockScreenPresentationEnabled(preferences.lockScreenMedia || preferences.lockScreenWeather)
        system.setKeepAwakeEnabled(preferences.keepAwake)
        refreshCalendarObservation()
        system.setHourlyChimeEnabled(preferences.calendar && preferences.hourlyChime)
        if appliedMedia != preferences.media {
            appliedMedia = preferences.media
            if preferences.media && link.isConnected {
                sendMedia()
                post(["type": "mediaRequest"], reportFailure: false)
            } else if !preferences.media {
                phoneMedia = nil
                sendMedia()
            }
        }
        refreshClipboard()
    }

    func refreshMacMediaObservation() {
        let sharesMedia = link.peerName != nil && preferences.media
        let localMusic = notchPreferences.enabled && preferences.localMusic
        system.setMediaEnabled(localMusic || preferences.lockScreenMedia || sharesMedia)
        system.setSystemPlaybackEnabled(localMusic || sharesMedia)
        refreshAudioObservation()
    }

    func refreshCalendarObservation() {
        let paired = link.peerName != nil
        let needed = preferences.calendar && (notchPreferences.enabled || preferences.calendarAlerts || paired)
        system.setCalendarEnabled(needed)
        system.setCalendarAlertOptions(needed ? SystemCalendarAlertOptions(
            baseReminders: preferences.calendarAlerts || paired,
            leadMinutes: preferences.calendarAlerts ? preferences.calendarLeadMinutes : 0,
            travelMode: preferences.calendarAlerts ? preferences.calendarTravelMode : .off,
            travelBufferMinutes: preferences.calendarTravelBuffer
        ) : SystemCalendarAlertOptions())
    }

    func enableNotchCalendar() async {
        if !preferences.calendar {
            preferences.calendar = true
            refreshCalendarObservation()
        }
        await system.requestCalendarAccess()
    }

    func enableHardwareKeyReplacement() {
        if !preferences.replaceSystemHUDs {
            preferences.replaceSystemHUDs = true
            updateNotchSystemFeedback()
        }
        system.requestNativeHUDKeyAccess()
    }

    func refreshAudioObservation() {
        let sharesMedia = link.peerName != nil && preferences.media
        let soundFeedback = notchPreferences.enabled && preferences.systemFeedback && preferences.volumeFeedback
        system.setAudioEnabled(soundFeedback || (notchPreferences.enabled && preferences.localMusic) || sharesMedia || call?.state == .ringing)
    }

    func updateNotchSystemFeedback() {
        let feedback = preferences.systemFeedback && notchPreferences.enabled
        system.setPowerEnabled(link.peerName != nil || notchPreferences.enabled)
        system.setHUDEnabled(feedback)
        system.setNativeHUDKeysEnabled(feedback && preferences.replaceSystemHUDs)
        system.setCapsLockIndicatorEnabled(preferences.capsLockIndicator && notchPreferences.enabled)
        system.setScreenLockFeedbackEnabled(preferences.screenLockFeedback && notchPreferences.enabled)
        system.setFocusFeedbackEnabled(preferences.focusFeedback && notchPreferences.enabled)
    }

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
            self.weather.setSleeping(sleeping)
        }
        system.onCalendarReminder = { [weak self] reminder in
            guard let self, self.preferences.calendar else { return }
            let starts = reminder.event.startDate.formatted(date: .omitted, time: .shortened)
            let id = "\(reminder.event.id)|\(reminder.scheduledAt.timeIntervalSince1970)"
            let body: String
            switch reminder.kind {
            case .timeToLeave:
                if let minutes = reminder.travelMinutes {
                    body = "Starts at \(starts) · About \(minutes) min travel"
                } else {
                    body = "Starts at \(starts)"
                }
            case .calendarAlarm, .eventStart, .upcoming:
                body = reminder.event.isAllDay ? "All day" : "Starts at \(starts)"
            }
            if self.preferences.calendarAlerts {
                let title = reminder.kind == .timeToLeave ? "Time to leave for \(reminder.event.title)" : reminder.event.title
                self.notices.sendPrompt(title: title, body: body, id: "calendar.\(reminder.kind.rawValue).\(id)", sound: self.preferences.calendarAlertSound)
            }
            guard self.link.isConnected, reminder.kind == .eventStart || reminder.kind == .calendarAlarm else { return }
            self.post([
                "type": "calendarReminder",
                "id": id,
                "title": reminder.event.title,
                "body": body
            ], reportFailure: false)
        }
    }

    func sendPower() {
        guard let power = system.power, link.isConnected else { return }
        post(["type": "battery", "level": power.level, "charging": power.charging],
             reportFailure: false)
    }

    func sendMedia() {
        guard link.isConnected else { return }
        let media = preferences.media && system.media?.playbackStateKnown == true ? system.media : nil
        var state: [String: Any] = ["type": "mediaState", "available": media != nil]
        if let media {
            state["title"] = media.title
            state["artist"] = media.artist
            state["album"] = media.album
            state["source"] = media.source
            if media.playbackStateKnown { state["playing"] = media.playing }
            state["position"] = media.position(at: .now)
            state["duration"] = media.duration
            state["actions"] = media.actions
            if let volume = system.audio?.volume { state["volume"] = Int((volume * 100).rounded()) }
            if link.route == .bluetooth {
                state["artwork"] = bluetoothMediaArtwork.encoded(media.artwork)
            } else if let artwork = media.artwork, artwork.count < 300_000 {
                state["artwork"] = artwork.base64EncodedString()
            }
        }
        post(state, reportFailure: false)
    }

    func mediaAction(phone: Bool, _ action: String, position: Int64?, volume: Int?) {
        if phone {
            guard let media = phoneMedia else { return }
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
        let local = notchMedia
        let phoneFirst = phoneMedia?.playing == true && local?.playing != true
        var visibleCall = call
        if !link.isConnected { visibleCall?.actions.removeAll() }
        if visibleCall?.state == .ringing, visibleCall?.id == silencedCallID { visibleCall = nil }
        return NotchSnapshot(
            deviceName: displayedPhoneName,
            connected: link.isConnected,
            phoneUsesBluetooth: link.route == .bluetooth,
            connectionStatus: link.peerName == nil ? nil : link.connectionLabel,
            canPairPhone: link.pairingResolved && !link.pairingCredentialLocked && link.peerName == nil,
            battery: phoneBattery,
            charging: phoneCharging,
            macBattery: system.power?.level,
            macCharging: system.power?.charging ?? false,
            macOnACPower: system.power?.onACPower ?? false,
            keepAwakeRequested: preferences.keepAwake,
            keepAwakeActive: system.keepAwakeActive,
            canTakePhoto: link.canSend(type: "photoRequest"),
            ringing: phoneRinging || ringingLocally,
            transfers: transfers.items.compactMap(notchTransfer),
            call: visibleCall,
            media: phoneFirst ? phoneMedia : (local ?? phoneMedia),
            secondaryMedia: local != nil && phoneMedia != nil ? (phoneFirst ? local : phoneMedia) : nil,
            hud: preferences.systemFeedback ? notchHUD : nil,
            focusSymbol: preferences.focusFeedback ? system.focusSymbol : nil,
            systemFeedbackEnabled: preferences.systemFeedback,
            calendar: preferences.calendar ? notchCalendar : nil
        )
    }

    private func notchTransfer(_ item: TransferItem) -> NotchTransfer? {
        let state: NotchTransfer.State
        switch item.status {
        case .transferring: state = .running
        case .paused: state = item.canResume ? .paused : .waiting
        case .awaitingAcceptance where item.direction == .incoming: state = .awaitingAcceptance
        case .queued, .offered, .awaitingAcceptance: state = .waiting
        case .completed, .rejected, .canceled, .failed: return nil
        }
        let detail: String?
        if item.status == .paused && item.remotelyPaused == true {
            detail = "Paused on phone"
        } else if state == .waiting && link.route != .wifi {
            detail = "Waiting for Wi-Fi"
        } else if item.status == .offered {
            detail = "Awaiting acceptance"
        } else {
            detail = item.error
        }
        return NotchTransfer(id: item.id, name: item.name, fraction: item.fractionCompleted,
                             state: state, incoming: item.direction == .incoming,
                             detail: detail,
                             transferredBytes: item.bytesTransferred, totalBytes: item.size)
    }

    private var notchMedia: NotchMedia? {
        guard preferences.localMusic, let media = system.media else { return nil }
        let audio = system.audio
        return NotchMedia(title: media.title, artist: media.artist, album: media.album, source: media.source,
                          playing: media.playing, playbackStateKnown: media.playbackStateKnown,
                          position: media.position,
                          duration: media.duration, actions: media.actions,
                          output: audio?.outputName, outputSymbol: audioOutputSymbol,
                          volume: audio?.volume, artwork: media.artwork,
                          shuffle: media.shuffle, repeatMode: media.repeatMode, favorite: media.favorite,
                          sampledAt: media.sampledAt, canOpenPlayer: true,
                          sourceBundleIdentifier: media.sourceBundleIdentifier)
    }

    private var notchHUD: NotchHUD? {
        guard let hud = system.hud else { return nil }
        let symbol: String
        switch hud.kind {
        case .powerConnected, .powerDisconnected, .charging, .battery, .lowPowerMode:
            symbol = hud.symbol ?? "battery.50percent"
        case .volume: symbol = audioOutputSymbol
        case .audioOutput: symbol = audioOutputSymbol
        case .brightness: symbol = "sun.max.fill"
        case .capsLockOn: symbol = "capslock.fill"
        case .capsLockOff: symbol = "capslock"
        case .screenLocked: symbol = "lock.fill"
        case .screenUnlocked: symbol = "lock.open.fill"
        case .focus: symbol = hud.symbol ?? "moon.fill"
        }
        let title = hud.kind == .volume ? "Sound" : hud.kind == .brightness ? "Display" : hud.title
        let detail = (hud.kind == .volume || hud.kind == .brightness) ?
            hud.fraction.map { String(Int(($0 * 100).rounded())) } ?? hud.detail : hud.detail
        return NotchHUD(id: hud.kind.rawValue, issuedAt: hud.issuedAt, symbol: symbol, title: title,
                        detail: detail, fraction: hud.fraction,
                        isPowerFeedback: hud.kind.isPowerFeedback)
    }

    private var audioOutputSymbol: String {
        system.audio?.output.symbol ?? "speaker.wave.2"
    }

    private var notchCalendar: NotchCalendar {
        let calendar = system.calendar
        return NotchCalendar(selectedDay: calendar.selectedDay, events: calendar.events.map { event in
            let time = event.isAllDay ? "All day" : Date.IntervalFormatStyle().hour().minute()
                .format(event.startDate..<max(event.startDate, event.endDate))
            return NotchCalendar.Event(id: event.id, title: event.title, time: time,
                                       colorHex: event.color, location: event.location,
                                       isAllDay: event.isAllDay, isBirthday: event.isBirthday)
        }, daysWithEvents: calendar.daysWithEvents, eventColorsByDay: calendar.eventColorsByDay,
           needsAccess: calendar.access == .notDetermined,
           accessDenied: calendar.access == .denied,
           weather: preferences.calendarWeather && Calendar.autoupdatingCurrent.isDateInToday(calendar.selectedDay) ? weather.display : nil)
    }
}

struct BluetoothMediaArtwork {
    private var original: Data?
    private var thumbnail: String?

    mutating func encoded(_ data: Data?) -> String? {
        guard original != data else { return thumbnail }
        original = data
        thumbnail = nil
        guard let data, let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 120
              ] as CFDictionary),
              let jpeg = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.6]),
              jpeg.count <= 12_000 else { return nil }
        thumbnail = jpeg.base64EncodedString()
        return thumbnail
    }
}
