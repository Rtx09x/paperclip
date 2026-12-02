package dev.paperclip

import android.animation.ValueAnimator
import android.content.Context
import android.content.res.Configuration
import android.content.res.Resources
import android.graphics.Color
import android.graphics.drawable.ColorDrawable
import android.os.Build
import android.view.Gravity
import android.view.Menu
import android.view.View
import android.window.OnBackInvokedCallback
import android.window.OnBackInvokedDispatcher
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ScrollView
import androidx.core.view.ViewCompat
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import com.google.android.material.appbar.MaterialToolbar
import com.google.android.material.bottomnavigation.BottomNavigationView
import dev.paperclip.MainActivity.Companion.ACTION_CLIPBOARD
import dev.paperclip.MainActivity.Companion.ACTION_TAKE_PHOTO
import dev.paperclip.MainActivity.Page
import dev.paperclip.features.transfer.TransferEntry

internal class CompanionShell(
    private val activity: MainActivity,
    private val closeNestedScreen: () -> Unit,
) {
    private val ui get() = activity.ui
    private val window get() = activity.window
    private val page get() = activity.page
    private val settingsPane get() = activity.settingsPane
    val scrollY get() = scroll.scrollY

    private lateinit var body: LinearLayout
    private lateinit var scroll: ScrollView
    private lateinit var header: MaterialToolbar
    private lateinit var tabShell: LinearLayout
    private lateinit var tabs: BottomNavigationView
    private var chromeKey: List<Any?>? = null
    private var contentKey: List<Any?>? = null
    private var buttonNavigation = false
    private var nestedBackRegistered = false
    private val nestedBack by lazy { OnBackInvokedCallback { closeNestedScreen() } }
    private var renderScheduled = false
    private val renderTask = Runnable {
        renderScheduled = false
        activity.render()
    }
    private val progressUpdates = mutableMapOf<String, (TransferEntry) -> Unit>()

    fun requestRender() {
        if (renderScheduled) return
        renderScheduled = true
        body.postDelayed(renderTask, 100)
    }

    fun cancelRender() {
        body.removeCallbacks(renderTask)
        renderScheduled = false
    }

    fun updateBackNavigation(nested: Boolean) {
        if (Build.VERSION.SDK_INT < 33) return
        if (nested == nestedBackRegistered) return
        if (nested) {
            activity.onBackInvokedDispatcher.registerOnBackInvokedCallback(OnBackInvokedDispatcher.PRIORITY_DEFAULT, nestedBack)
        } else {
            activity.onBackInvokedDispatcher.unregisterOnBackInvokedCallback(nestedBack)
        }
        nestedBackRegistered = nested
    }

    fun dispose() {
        if (Build.VERSION.SDK_INT >= 33 && nestedBackRegistered) {
            activity.onBackInvokedDispatcher.unregisterOnBackInvokedCallback(nestedBack)
            nestedBackRegistered = false
        }
    }

    fun install() {
        val root = ui.column().apply { setBackgroundColor(ui.canvas) }
        header = MaterialToolbar(activity).apply {
            setBackgroundColor(ui.canvas)
            setTitleTextColor(ui.ink)
        }
        val edge = if (activity.resources.configuration.screenWidthDp < 365) 16 else 20
        body = ui.column(18).apply {
            setPaddingRelative(ui.dp(edge), ui.dp(8), ui.dp(edge), ui.dp(24))
        }
        val content = FrameLayout(activity).apply {
            val width = if (activity.resources.configuration.screenWidthDp > 560) ui.dp(560) else FrameLayout.LayoutParams.MATCH_PARENT
            addView(body, FrameLayout.LayoutParams(width, FrameLayout.LayoutParams.WRAP_CONTENT, Gravity.TOP or Gravity.CENTER_HORIZONTAL))
        }
        scroll = ScrollView(activity).apply {
            isFillViewport = true
            isVerticalScrollBarEnabled = false
            clipToPadding = false
            addView(content)
        }
        tabs = BottomNavigationView(activity).apply {
            Page.entries.forEach { tab ->
                menu.add(Menu.NONE, tab.ordinal + 1, Menu.NONE, tab.title).icon = ui.glyph(tab.glyph)
            }
            setOnItemSelectedListener { item ->
                activity.show(Page.entries[item.itemId - 1])
                true
            }
        }
        ViewCompat.setOnApplyWindowInsetsListener(tabs) { _, insets -> insets }
        tabShell = ui.column().apply {
            setBackgroundColor(tabs.backgroundTintList?.defaultColor ?: ui.nav)
            addView(tabs)
        }
        root.addView(header)
        root.addView(scroll, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, 0, 1f))
        root.addView(tabShell)

        WindowCompat.setDecorFitsSystemWindows(window, false)
        window.setBackgroundDrawable(ColorDrawable(ui.canvas))
        @Suppress("DEPRECATION")
        if (Build.VERSION.SDK_INT < 35) window.statusBarColor = Color.TRANSPARENT
        ViewCompat.setOnApplyWindowInsetsListener(root) { view, insets ->
            val tappable = insets.getInsets(WindowInsetsCompat.Type.tappableElement())
            val usesButtons = tappable.bottom > 0 || tappable.left > 0 || tappable.right > 0
            if (buttonNavigation != usesButtons) {
                buttonNavigation = usesButtons
                applyBarAppearance()
            }
            val system = insets.getInsets(WindowInsetsCompat.Type.systemBars() or WindowInsetsCompat.Type.displayCutout())
            val keyboard = insets.getInsets(WindowInsetsCompat.Type.ime())
            view.setPadding(system.left, system.top, system.right, 0)
            tabShell.setPadding(0, 0, 0, system.bottom)
            val contentBottom = maxOf(system.bottom, keyboard.bottom)
            scroll.setPadding(0, 0, 0, if (tabShell.visibility == View.VISIBLE) contentBottom - system.bottom else contentBottom)
            insets
        }
        activity.setContentView(root)
        applyBarAppearance()
    }

    @Suppress("DEPRECATION")
    fun applyBarAppearance() {
        val systemMode = Resources.getSystem().configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK
        val systemDark = systemMode == Configuration.UI_MODE_NIGHT_YES
        // Android can theme three-button icons from SystemUI instead of the foreground window.
        val protectButtons = Build.VERSION.SDK_INT >= 35 && buttonNavigation && systemDark != ui.dark
        window.navigationBarColor = if (protectButtons) {
            activity.createConfigurationContext(Configuration().apply { uiMode = systemMode }).getColor(R.color.companion_nav)
        } else {
            Color.TRANSPARENT
        }
        if (Build.VERSION.SDK_INT >= 29) window.isNavigationBarContrastEnforced = protectButtons
        WindowCompat.getInsetsController(window, window.decorView).apply {
            isAppearanceLightStatusBars = !ui.dark
            isAppearanceLightNavigationBars = if (protectButtons) !systemDark else !ui.dark
        }
    }

    fun render(
        shared: SharedContent?, entryAction: String?, restoreScroll: Int?, animate: Boolean,
    ) {
        val owner = activity.service
        val overlay = shared != null || entryAction != null
        updateChrome(owner, shared, entryAction, overlay)
        val entries = if (owner != null && page == Page.TRANSFERS && settingsPane == null && !overlay) owner.transfers.entries else null
        val state = visibleState(owner, entries, shared, entryAction)
        if (restoreScroll == null && state == contentKey) {
            entries?.forEach { progressUpdates[it.id]?.invoke(it) }
            return
        }
        contentKey = state
        progressUpdates.clear()
        val offset = restoreScroll ?: scroll.scrollY
        body.removeAllViews()
        when {
            shared != null -> activity.drawShare(body, shared)
            entryAction != null -> activity.drawEntryAction(body, entryAction == ACTION_TAKE_PHOTO)
            settingsPane != null -> activity.renderSettings(body)
            page == Page.DEVICE -> activity.renderDevice(body)
            page == Page.TRANSFERS -> activity.renderTransfers(body)
            page == Page.SETTINGS -> activity.renderSettings(body)
        }
        scroll.post { scroll.scrollTo(0, offset) }
        if (animate && ValueAnimator.areAnimatorsEnabled()) {
            body.animate().cancel()
            body.alpha = .82f
            body.animate().alpha(1f).setDuration(145).start()
        }
    }

    private fun updateChrome(
        owner: PaperClipService?, shared: SharedContent?, entryAction: String?, overlay: Boolean,
    ) {
        val peer = owner?.hasPeer == true
        val pane = settingsPane
        val key = listOf(page, pane, shared != null, entryAction, peer)
        if (key == chromeKey) return
        chromeKey = key
        val title = when {
            shared != null -> "Send to Mac"
            entryAction == ACTION_TAKE_PHOTO -> "Take a photo"
            entryAction == ACTION_CLIPBOARD -> "Send clipboard"
            pane != null -> pane.title
            page == Page.DEVICE -> "PaperClip"
            else -> page.title
        }
        val nested = overlay || pane != null
        header.title = title
        header.navigationIcon = when {
            overlay -> ui.glyph(CompanionIcon.CLOSE)
            nested -> ui.glyph(CompanionIcon.BACK)
            else -> null
        }
        header.navigationContentDescription = when {
            overlay -> "Close"
            pane != null && page == Page.DEVICE -> "Back to Device"
            nested -> "Back to Settings"
            else -> null
        }
        header.setNavigationOnClickListener { closeNestedScreen() }
        header.menu.clear()
        if (!nested && page == Page.TRANSFERS && peer) {
            header.menu.add("Send files").apply {
                icon = ui.glyph(CompanionIcon.PLUS)
                setShowAsAction(android.view.MenuItem.SHOW_AS_ACTION_ALWAYS)
                setOnMenuItemClickListener {
                    activity.openFilePicker()
                    true
                }
            }
        }
        val tabVisibility = if (nested) View.GONE else View.VISIBLE
        if (tabShell.visibility != tabVisibility) {
            tabShell.visibility = tabVisibility
            ViewCompat.requestApplyInsets(scroll.parent as View)
        }
        tabs.menu.findItem(page.ordinal + 1)?.isChecked = true
    }

    private fun visibleState(
        owner: PaperClipService?,
        entries: List<TransferEntry>?,
        shared: SharedContent?,
        entryAction: String?,
    ): List<Any?> {
        val base = listOf(page, settingsPane, shared, entryAction, owner)
        if (owner == null) return base
        val features = owner.features
        val transfers = owner.transfers
        return base + when {
            shared != null || entryAction != null ->
                listOf(owner.hasPeer, owner.state.copy(lastSeenAtMillis = null), features.clipboardSendMode)
            settingsPane == null && page == Page.TRANSFERS -> listOf(owner.hasPeer, entries?.map { it.copy(bytes = 0) })
            settingsPane == null && page == Page.DEVICE -> listOf(
                owner.hasPeer,
                owner.state.let { if (owner.isConnected) it.copy(lastSeenAtMillis = null) else it },
                features.battery.remote, features.phonePlayback, features.media, features.macRinging, features.clipboardSendMode, activity.missingCompanionPermissions(owner),
            )
            else -> when (settingsPane) {
                null, SettingsPane.QUICK_GUIDE -> emptyList()
                SettingsPane.PERMISSIONS -> CompanionPermission.entries.map { it.status(activity, owner) }
                SettingsPane.CONNECTION -> listOf(
                    owner.hasPeer, owner.state.peerName, owner.state.status, owner.state.transport, owner.state.presence, owner.state.checking,
                    owner.bluetoothFallbackEnabled, activity.hasBluetoothPermissions(), activity.isBluetoothOn(),
                )
                SettingsPane.FILES -> listOf(transfers.receiveFolder, transfers.autoAccept, transfers.watchSendFolder, features.photos.automatic)
                SettingsPane.CLIPBOARD -> listOf(
                    features.clipboardSendMode, features.macClipboardRequestsEnabled, features.clipboardReceiveEnabled, features.protectSensitiveClipboard, features.autoOpenSharedLinks, owner.hasPeer, features.directLinks.enabled,
                )
                SettingsPane.NOTIFICATIONS -> listOf(
                    features.notificationSyncEnabled, features.mediaSyncEnabled, features.notificationAccess,
                    features.calendarRemindersEnabled, features.battery.alertsEnabled, features.battery.alertThreshold,
                )
                SettingsPane.CALLS -> listOf(
                    features.callSyncEnabled, features.callAccess, features.callControlAccess, features.notificationAccess,
                    activity.getSharedPreferences("phone_sounds", Context.MODE_PRIVATE).getInt("findLevel", 10),
                )
            }
        }
    }

    fun observeProgress(entry: TransferEntry, update: (TransferEntry) -> Unit) {
        progressUpdates[entry.id] = update
        update(entry)
    }
}
