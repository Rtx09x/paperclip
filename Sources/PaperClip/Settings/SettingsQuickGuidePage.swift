import SwiftUI

struct SettingsQuickGuidePage: View {
    var body: some View {
        SettingsPage {
            SettingsPanel("Use the notch") {
                SettingsRow("Open and close", detail: "Click the notch or rest the pointer on it with Open on hover enabled. Move the pointer away or swipe up with two fingers to close.", symbol: "cursorarrow") {}
                SettingsRule()
                SettingsRow("Switch views", detail: "Swipe down with two fingers to move to the next view. Swipe left or right over Now Playing to skip tracks in supported players.", symbol: "hand.point.up.left") {}
                SettingsRule()
                SettingsRow("Find settings and history", detail: "Right-click the notch for Main, Settings, and History. The optional PaperClip menu bar icon also opens Settings and History.", symbol: "gearshape") {}
            }

            SettingsPanel("Use the phone clipboard") {
                SettingsRow("Paste from Phone", detail: "Copy text or an image on your unlocked phone. Put the cursor where you want it on Mac, then press Control–Command–V or choose Paste from Phone in the PaperClip menu bar menu.", symbol: "keyboard") {}
                SettingsRule()
                SettingsRow("Set up the shortcut", detail: "Enable Share clipboard in Mac Phone settings and allow PaperClip in macOS Accessibility when prompted. On Android 13 or later, open Settings → Clipboard & links and enable clipboard sending, Allow Paste from Phone, and Open links from Mac directly.", symbol: "checkmark.shield") {}
                SettingsRule()
                SettingsRow("Send the clipboard manually", detail: "Tap Send clipboard on the Android Device tab. To send your Mac clipboard, choose Send Clipboard from the menu bar icon or in Mac Phone settings.", symbol: "doc.on.clipboard") {}
            }

            SettingsPanel("Share files and links") {
                SettingsRow("From Mac", detail: "Drop a file or web link onto the notch. For files, you can also select them in Finder and choose Services → Send to Phone with PaperClip.", symbol: "paperplane") {}
                SettingsRule()
                SettingsRow("From Android", detail: "Use Share → Send to Mac from another app, or tap Send files on the Device tab. Some Android apps offer Open on Mac when you select a full web address.", symbol: "square.and.arrow.up") {}
                SettingsRule()
                SettingsRow("Connect both devices", detail: "Pair in Mac Phone settings. File transfers use Wi-Fi. With Bluetooth fallback enabled on both devices, links and supported clipboard items can still go through when Wi-Fi drops.", symbol: "wifi") {}
            }
        }
    }
}
