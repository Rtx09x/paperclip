import AppKit
import Foundation

@MainActor
final class SystemVolumeFeedback {
    private var sound: NSSound?

    func play() {
        let enabled = CFPreferencesCopyValue(
            "com.apple.sound.beep.feedback" as CFString,
            kCFPreferencesAnyApplication,
            kCFPreferencesCurrentUser,
            kCFPreferencesAnyHost
        ) as? Bool
        guard enabled == true else { return }

        if sound == nil {
            let path = "/System/Library/LoginPlugins/BezelServices.loginPlugin/Contents/Resources/volume.aiff"
            sound = NSSound(contentsOfFile: path, byReference: true)
        }
        sound?.stop()
        sound?.currentTime = 0
        sound?.play()
    }

    func stop() {
        sound?.stop()
        sound = nil
    }
}
