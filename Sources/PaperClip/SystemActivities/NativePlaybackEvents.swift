import AppKit
import CoreServices
import Foundation

// Music and Spotify expose these identifiers in their bundled scripting dictionaries.
struct NativePlaybackEvents {
    let events: PlaybackAppleEvents
    let source: SystemMediaSource
    private var track: NSAppleEventDescriptor { events.property("pTrk") }
    private var spotify: Bool { source == .spotify }
    private var shuffleProperty: String { spotify ? "pShu" : "pShE" }

    struct Artwork: Sendable {
        let id: String
        let data: Data?
        var url: URL? = nil
    }

    func read(cachedArtwork: Artwork?) -> (state: SystemMediaState?, access: SystemMusicAccess, artwork: Artwork?) {
        let access = events.access()
        guard access == .available else { return (nil, access, nil) }

        guard let playerState = events.get(events.property("pPlS"))?.enumCodeValue else { return (nil, .unavailable, cachedArtwork) }
        guard playerState != PlaybackAppleEvents.code("kPSS") else { return (nil, .available, cachedArtwork) }
        let playing = playerState == PlaybackAppleEvents.code("kPSP")
        let title = events.get(events.property("pnam", of: track))?.stringValue ??
            (spotify ? nil : events.get(events.property("pStT"))?.stringValue)
        guard let title, !title.isEmpty else { return (nil, .available, nil) }

        let artist = events.get(events.property("pArt", of: track))?.stringValue ?? ""
        let album = events.get(events.property("pAlb", of: track))?.stringValue ?? ""
        let rawDuration = events.get(events.property("pDur", of: track))?.doubleValue
        let duration = playbackMilliseconds(rawDuration.map { spotify ? $0 / 1000 : $0 })
            .flatMap { $0 > 0 ? $0 : nil }
        let position = duration == nil ? nil : playbackMilliseconds(events.get(events.property("pPos"))?.doubleValue)
        let sampledAt = Date()
        var actions = ["play", "pause", "next", "previous"]
        if duration != nil, position != nil { actions.append("seek") }

        let shuffle = events.get(events.property(shuffleProperty))?.booleanValue
        let repeatMode: String?
        if spotify {
            repeatMode = events.get(events.property("pRep")).map { $0.booleanValue ? "all" : "off" }
        } else {
            repeatMode = events.get(events.property("pRpt")).flatMap { descriptor in
                switch descriptor.enumCodeValue {
                case PlaybackAppleEvents.code("kRpO"): return "off"
                case PlaybackAppleEvents.code("kRp1"): return "one"
                case PlaybackAppleEvents.code("kAll"): return "all"
                default: return nil
                }
            }
        }
        let favorite = spotify ? nil : events.get(events.property("pLov", of: track))?.booleanValue
        let trackID = events.get(events.property(spotify ? "ID  " : "pPIS", of: track))?.stringValue ?? "\(title)\t\(artist)\t\(album)"
        let artwork: Artwork
        if let cachedArtwork, cachedArtwork.id == trackID {
            artwork = cachedArtwork
        } else if spotify {
            // Spotify's scripting dictionary deprecates tAwk and exposes cover URLs via aUrl.
            let coverURL = events.get(events.property("aUrl", of: track))?.stringValue
                .flatMap(SpotifyArtworkDownload.validURL)
            artwork = Artwork(id: trackID, data: nil, url: coverURL)
        } else {
            let object = events.property("pRaw", of: events.element("cArt", index: 1, in: track))
            let data = events.get(object)?.data
            artwork = Artwork(id: trackID, data: data.flatMap { $0.count <= 4 * 1024 * 1024 ? $0 : nil })
        }
        let state = SystemMediaState(
            title: title,
            artist: artist,
            album: album,
            source: source.title,
            sourceBundleIdentifier: source.rawValue,
            playing: playing,
            position: position,
            duration: duration,
            actions: actions,
            artwork: artwork.data,
            sampledAt: sampledAt,
            shuffle: shuffle,
            repeatMode: repeatMode,
            favorite: favorite
        )
        return (state, .available, artwork)
    }

    func perform(_ action: String, position: Int64?) {
        guard events.access() == .available else { return }
        let suite = spotify ? "spfy" : "hook"
        switch action {
        case "play": _ = events.send(suite, "Play")
        case "pause": _ = events.send(suite, "Paus")
        case "next": _ = events.send(suite, "Next")
        case "previous": _ = events.send(suite, "Prev")
        case "seek":
            guard let position, position >= 0 else { return }
            events.set(events.property("pPos"), to: NSAppleEventDescriptor(double: Double(position) / 1000))
        case "shuffle":
            guard let value = events.get(events.property(shuffleProperty))?.booleanValue else { return }
            events.set(events.property(shuffleProperty), to: NSAppleEventDescriptor(boolean: !value))
        case "repeat":
            if spotify {
                let property = events.property("pRep")
                guard let value = events.get(property)?.booleanValue else { return }
                events.set(property, to: NSAppleEventDescriptor(boolean: !value))
                return
            }
            guard let value = events.get(events.property("pRpt"))?.enumCodeValue else { return }
            let next: OSType
            switch value {
            case PlaybackAppleEvents.code("kRpO"): next = PlaybackAppleEvents.code("kAll")
            case PlaybackAppleEvents.code("kAll"): next = PlaybackAppleEvents.code("kRp1")
            default: next = PlaybackAppleEvents.code("kRpO")
            }
            events.set(events.property("pRpt"), to: NSAppleEventDescriptor(enumCode: next))
        case "favorite":
            guard !spotify else { return }
            let property = events.property("pLov", of: track)
            guard let value = events.get(property)?.booleanValue else { return }
            events.set(property, to: NSAppleEventDescriptor(boolean: !value))
        default: return
        }
    }
}
