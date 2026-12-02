package dev.paperclip

import android.widget.LinearLayout

internal fun MainActivity.renderQuickGuide(target: LinearLayout) {
    settingsGroup(target, "Send to Mac") {
        addView(ui.listItem("Files and photos",
            "In another app, choose Share → Send to Mac, or tap Send files on the Device tab. Both devices need Wi-Fi for file transfers.",
            CompanionIcon.FILES))
        addView(ui.line())
        addView(ui.listItem("Web links",
            "Use Share → Send to Mac or Open a link on Mac on the Device tab. Some apps also offer Open on Mac when you select a full web address.",
            CompanionIcon.LINK))
    }

    settingsGroup(target, "Share your clipboard") {
        addView(ui.listItem("Send clipboard",
            "Tap Send clipboard on the Device tab or choose Share → Copy to Mac for a single photo. The larger PaperClip connection widget has a clipboard button. On Android 13+, you can also add a Quick Settings tile from Clipboard & links.",
            CompanionIcon.CLIPBOARD))
        addView(ui.line())
        addView(ui.listItem("Paste from Phone on Mac",
            "Press Control–Command–V where you want to paste. On Android 13 or later, enable clipboard sending, Allow Paste from Phone, and Open links from Mac directly in Clipboard & links settings. Keep your phone unlocked and enable Share clipboard and Accessibility for PaperClip on your Mac.",
            CompanionIcon.MAC))
        addView(ui.line())
        addView(ui.listItem("Set up direct opening",
            "Turn on Bluetooth and Location on your phone and enable Bluetooth fallback in Mac Phone settings.",
            CompanionIcon.BLUETOOTH))
        addView(ui.line())
        addView(ui.listItem("Automatic sending",
            "Automatic sending works while the PaperClip window has focus. To send from another app, use Share or the Quick Settings tile.",
            CompanionIcon.NOTE))
    }

    settingsGroup(target, "Use the Mac notch") {
        addView(ui.listItem("Open, switch views, and close",
            "Click the notch or hover if enabled. Swipe down with two fingers to switch views, or up to close. Right-click for Main, Settings, and History.",
            CompanionIcon.MAC))
        addView(ui.line())
        addView(ui.listItem("Send from Mac",
            "Drop files or web links on the notch. The Android Transfers tab shows incoming files and earlier transfers.",
            CompanionIcon.TRANSFERS))
    }
}
