import Foundation

@MainActor
final class SystemHardwareFeedback {
    enum Change {
        case brightness(Double)
        case volume(SystemAudioState)
    }

    var onAccessChange: ((SystemKeyAccess) -> Void)?
    var onHardwareMute: (() -> Void)?
    var onChange: ((Change) -> Void)?
    var canPresent: (() -> Bool)?

    private let keys = SystemHUDKeys()
    private let brightness = SystemBrightnessMonitor()
    private let volumeSound = SystemVolumeFeedback()
    private let audio: SystemAudioMonitor
    private var handlesBrightness = false
    private var handlesVolume = false

    init(audio: SystemAudioMonitor) {
        self.audio = audio
        keys.onAccessChange = { [weak self] in self?.onAccessChange?($0) }
        keys.onPress = { [weak self] key, fineStep in
            self?.route(key, fineStep: fineStep) ?? false
        }
    }

    func configure(volume: Bool, brightness: Bool) {
        handlesVolume = volume
        handlesBrightness = brightness
        keys.setEnabled(volume || brightness)
        if !brightness { self.brightness.stop() }
        if !volume { volumeSound.stop() }
    }

    func refreshAccess() { keys.refreshAccess() }
    func requestAccess() { keys.requestAccess() }

    private func route(_ key: SystemHUDKeys.Key, fineStep: Bool) -> Bool {
        if key == .mute {
            DispatchQueue.main.async { [weak self] in self?.onHardwareMute?() }
        }
        guard canPresent?() == true else { return false }
        if key.isBrightness { return adjustBrightness(key, fineStep: fineStep) }
        return adjustVolume(key, fineStep: fineStep)
    }

    private func adjustBrightness(_ key: SystemHUDKeys.Key, fineStep: Bool) -> Bool {
        guard handlesBrightness,
              let level = brightness.adjust(increasing: key == .brightnessUp, fineStep: fineStep) else { return false }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.handlesBrightness else { return }
            self.onChange?(.brightness(level))
        }
        return true
    }

    private func adjustVolume(_ key: SystemHUDKeys.Key, fineStep: Bool) -> Bool {
        guard handlesVolume else { return false }
        let current: SystemAudioState?
        let volumeChanged: Bool
        if key == .mute {
            current = audio.toggleVerifiedMute()
            volumeChanged = false
        } else {
            guard let before = audio.read(), let existing = before.volume else { return false }
            let target = SystemHUDKeys.steppedLevel(existing, increasing: key == .volumeUp, fineStep: fineStep)
            current = audio.setVerifiedVolume(target, from: before)
            volumeChanged = current?.volume.map { $0 > 0 && $0 != existing } == true && current?.muted != true
        }
        guard let current else { return false }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.handlesVolume else { return }
            self.onChange?(.volume(current))
            if volumeChanged { self.volumeSound.play() }
        }
        return true
    }
}
