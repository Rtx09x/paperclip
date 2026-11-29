package dev.paperclip

import android.animation.ValueAnimator
import android.app.Activity
import android.content.ClipData
import android.content.ComponentName
import android.content.Context
import android.content.res.Configuration
import android.content.res.Resources
import android.graphics.Color
import android.graphics.drawable.ColorDrawable
import android.content.Intent
import android.content.ServiceConnection
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.IBinder
import android.provider.MediaStore
import android.view.Gravity
import android.view.View
import android.window.OnBackInvokedCallback
import android.window.OnBackInvokedDispatcher
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.Toast
import dev.paperclip.features.transfer.TransferEntry
import androidx.core.content.FileProvider
import androidx.core.view.ViewCompat
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import dev.paperclip.features.AndroidFeatures.ClipboardSendMode
import com.google.zxing.client.android.Intents
import com.journeyapps.barcodescanner.ScanOptions
import java.io.File

class MainActivity : Activity() {
    internal enum class Page(val title: String, val glyph: CompanionIcon) {
        DEVICE("Device", CompanionIcon.MAC),
        TRANSFERS("Transfers", CompanionIcon.TRANSFERS),
        SETTINGS("Settings", CompanionIcon.SETTINGS),
    }

    internal val ui by lazy { CompanionViews(this) }
    internal var service: PaperClipService? = null
        private set
    internal var page = Page.DEVICE
        private set
    internal var settingsPane: SettingsPane? = null
        private set
    private val routeScroll = IntArray(Page.entries.size)
    private var started = false
    private var firstStart = true
    private var themeChanging = false
    private var skipStartupConnectionCheck = false
    internal val displayTheme: AppearanceTheme get() = AppearanceTheme.read(this)
    private var bound = false
    private var capture: File? = null
    private var pendingPair: String? = null
    private var pendingFolder: Uri? = null
    private var share: SharedContent? = null
    private var entryAction: String? = null
    private lateinit var body: LinearLayout
    private lateinit var scroll: ScrollView
    private lateinit var header: LinearLayout
    private lateinit var tabShell: LinearLayout
    private lateinit var tabs: LinearLayout
    private var chromeKey: List<Any?>? = null
    private var contentKey: List<Any?>? = null
    private var renderedTab: Page? = null
    private var buttonNavigation = false
    private var nestedBackRegistered = false
    private val nestedBack by lazy { OnBackInvokedCallback { closeNestedScreen() } }
    private var renderScheduled = false
    private val renderTask = Runnable {
        renderScheduled = false
        render()
    }
    private val progressUpdates = mutableMapOf<String, (TransferEntry) -> Unit>()

    private val automaticClipboard by lazy {
        CompanionClipboard(this, canSend = {
            val owner = service
            started && hasWindowFocus() && owner?.isOnWiFi == true &&
                owner.features.clipboardSendMode == ClipboardSendMode.AUTOMATIC
        }) {
            service?.features?.sendClipboard(this, explicit = false) == true
        }
    }

    private val observer: () -> Unit = {
        automaticClipboard.reconcile()
        if (!renderScheduled) {
            renderScheduled = true
            body.postDelayed(renderTask, 100)
        }
    }

    private val binding = object : ServiceConnection {
        override fun onServiceConnected(name: ComponentName, binder: IBinder) {
            service = (binder as PaperClipService.LocalBinder).service
            service?.subscribe(observer)
            if (service?.hasPeer == true) promoteService()
            pendingPair?.let { pair(it) }
            pendingFolder?.let {
                service?.transfers?.receiveFolder = it
                pendingFolder = null
            }
            if (!skipStartupConnectionCheck) {
                service?.transfers?.scanOutbox()
                service?.features?.refreshPermissions()
                service?.refreshBluetoothFallback()
                service?.reconnect()
            }
            skipStartupConnectionCheck = false
            render()
        }

        override fun onServiceDisconnected(name: ComponentName) {
            service?.unsubscribe(observer)
            service = null
            render()
        }
    }

    override fun attachBaseContext(base: Context) {
        val mode = AppearanceTheme.read(base).nightMode
        val context = if (mode == null) {
            base
        } else {
            base.createConfigurationContext(Configuration().apply { uiMode = mode })
        }
        super.attachBaseContext(context)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        skipStartupConnectionCheck = savedInstanceState?.getBoolean("themeChanging") == true
        page = savedInstanceState?.getString("page")?.let(Page::valueOf) ?: Page.DEVICE
        settingsPane = savedInstanceState?.getString("settingsPane")?.let(SettingsPane::valueOf)
        savedInstanceState?.getIntArray("routeScroll")?.takeIf { it.size == routeScroll.size }?.copyInto(routeScroll)
        capture = savedInstanceState?.getString("capture")?.let(::File)
        createShell()
        handleIntent(intent)
        restoreShare(savedInstanceState)
        render(restoreScroll = savedInstanceState?.getInt("scroll"))
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        share = null
        entryAction = null
        setIntent(intent)
        handleIntent(intent)
        render(resetScroll = true)
    }

    override fun onStart() {
        super.onStart()
        started = true
        if (!bound) bound = bindService(Intent(this, PaperClipService::class.java), binding, Context.BIND_AUTO_CREATE)
    }

    override fun onResume() {
        super.onResume()
        service?.features?.refreshPermissions()
        service?.refreshBluetoothFallback()
        service?.transfers?.scanOutbox()
        if (!firstStart) {
            service?.reconnect()
            render()
        }
        firstStart = false
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) applyBarAppearance()
        automaticClipboard.reconcile()
    }

    override fun onStop() {
        started = false
        automaticClipboard.stop()
        body.removeCallbacks(renderTask)
        renderScheduled = false
        service?.unsubscribe(observer)
        service = null
        if (bound) {
            unbindService(binding)
            bound = false
        }
        super.onStop()
    }

    override fun onSaveInstanceState(outState: Bundle) {
        outState.putString("page", page.name)
        outState.putBoolean("themeChanging", themeChanging)
        outState.putString("settingsPane", settingsPane?.name)
        outState.putInt("scroll", scroll.scrollY)
        outState.putIntArray("routeScroll", routeScroll)
        outState.putString("capture", capture?.absolutePath)
        share?.let {
            outState.putParcelableArrayList("shareUris", ArrayList(it.uris))
            outState.putString("shareText", it.text)
        }
        super.onSaveInstanceState(outState)
    }

    @Suppress("DEPRECATION", "OVERRIDE_DEPRECATION")
    override fun onBackPressed() {
        if (hasNestedScreen()) closeNestedScreen() else super.onBackPressed()
    }

    override fun onDestroy() {
        if (Build.VERSION.SDK_INT >= 33 && nestedBackRegistered) {
            onBackInvokedDispatcher.unregisterOnBackInvokedCallback(nestedBack)
        }
        super.onDestroy()
    }

    private fun hasNestedScreen(): Boolean = share != null || entryAction != null || page != Page.DEVICE

    private fun closeNestedScreen() {
        when {
            share != null || entryAction != null -> {
                clearEntry()
                render(restoreScroll = routeScroll[page.ordinal], animate = true)
            }
            settingsPane != null -> showSettings(null)
            else -> show(Page.DEVICE)
        }
    }

    private fun updateBackNavigation() {
        if (Build.VERSION.SDK_INT < 33) return
        val nested = hasNestedScreen()
        if (nested == nestedBackRegistered) return
        if (nested) {
            onBackInvokedDispatcher.registerOnBackInvokedCallback(OnBackInvokedDispatcher.PRIORITY_DEFAULT, nestedBack)
        } else {
            onBackInvokedDispatcher.unregisterOnBackInvokedCallback(nestedBack)
        }
        nestedBackRegistered = nested
    }

    private fun createShell() {
        val root = ui.column().apply { setBackgroundColor(ui.canvas) }
        header = ui.row(9)
        val edge = if (resources.configuration.screenWidthDp < 365) 20 else 24
        body = ui.column(15).apply {
            setPaddingRelative(ui.dp(edge), ui.dp(13), ui.dp(edge), ui.dp(28))
        }
        val content = FrameLayout(this).apply {
            val width = if (resources.configuration.screenWidthDp > 560) ui.dp(560) else FrameLayout.LayoutParams.MATCH_PARENT
            addView(body, FrameLayout.LayoutParams(width, FrameLayout.LayoutParams.WRAP_CONTENT, Gravity.TOP or Gravity.CENTER_HORIZONTAL))
        }
        scroll = ScrollView(this).apply {
            isFillViewport = true
            isVerticalScrollBarEnabled = false
            clipToPadding = false
            addView(content)
        }
        tabs = ui.row().apply { setPaddingRelative(ui.dp(14), ui.dp(4), ui.dp(14), ui.dp(3)) }
        tabShell = ui.column().apply {
            setBackgroundColor(ui.nav)
            addView(ui.line())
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
        setContentView(root)
        applyBarAppearance()
    }

    @Suppress("DEPRECATION")
    private fun applyBarAppearance() {
        val systemMode = Resources.getSystem().configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK
        val systemDark = systemMode == Configuration.UI_MODE_NIGHT_YES
        // Android can theme three-button icons from SystemUI instead of the foreground window.
        val protectButtons = Build.VERSION.SDK_INT >= 35 && buttonNavigation && systemDark != ui.dark
        window.navigationBarColor = if (protectButtons) {
            createConfigurationContext(Configuration().apply { uiMode = systemMode }).getColor(R.color.companion_nav)
        } else {
            Color.TRANSPARENT
        }
        if (Build.VERSION.SDK_INT >= 29) window.isNavigationBarContrastEnforced = protectButtons
        WindowCompat.getInsetsController(window, window.decorView).apply {
            isAppearanceLightStatusBars = !ui.dark
            isAppearanceLightNavigationBars = if (protectButtons) !systemDark else !ui.dark
        }
    }

    internal fun show(next: Page) {
        val overlay = share != null || entryAction != null
        if (!overlay && settingsPane == null) routeScroll[page.ordinal] = scroll.scrollY
        if (next == page && settingsPane == null && !overlay) return
        clearEntry()
        settingsPane = null
        page = next
        render(restoreScroll = routeScroll[next.ordinal], animate = true)
    }

    internal fun changeTheme(theme: AppearanceTheme) {
        if (theme == displayTheme || themeChanging) return
        theme.save(this)
        themeChanging = true
        recreate()
    }

    internal fun showSettings(pane: SettingsPane?) {
        if (settingsPane == null) routeScroll[Page.SETTINGS.ordinal] = scroll.scrollY
        settingsPane = pane
        render(restoreScroll = if (pane == null) routeScroll[Page.SETTINGS.ordinal] else 0, animate = true)
    }

    internal fun render(
        resetScroll: Boolean = false,
        restoreScroll: Int? = if (resetScroll) 0 else null,
        animate: Boolean = false,
    ) {
        if (!::body.isInitialized || (!started && isFinishing)) return
        updateBackNavigation()
        val owner = service
        val shared = share
        val overlay = shared != null || entryAction != null
        updateChrome(owner, overlay)
        val entries = if (owner != null && page == Page.TRANSFERS && !overlay) owner.transfers.entries else null
        val state = visibleState(owner, entries)
        if (restoreScroll == null && state == contentKey) {
            entries?.forEach { progressUpdates[it.id]?.invoke(it) }
            return
        }
        contentKey = state
        progressUpdates.clear()
        val offset = restoreScroll ?: scroll.scrollY
        body.removeAllViews()
        when {
            shared != null -> drawShare(body, shared)
            entryAction != null -> drawEntryAction(body, entryAction == ACTION_TAKE_PHOTO)
            page == Page.DEVICE -> renderDevice(body)
            page == Page.TRANSFERS -> renderTransfers(body)
            page == Page.SETTINGS -> renderSettings(body)
        }
        scroll.post { scroll.scrollTo(0, offset) }
        if (animate && ValueAnimator.areAnimatorsEnabled()) {
            body.animate().cancel()
            body.alpha = .82f
            body.animate().alpha(1f).setDuration(145).start()
        }
    }

    private fun updateChrome(owner: PaperClipService?, overlay: Boolean) {
        val peer = owner?.hasPeer == true
        val key = listOf(page, settingsPane, share != null, entryAction, peer)
        if (key == chromeKey) return
        chromeKey = key
        header.removeAllViews()
        header.visibility = if (page == Page.DEVICE && !overlay) View.GONE else View.VISIBLE
        val title = when {
            share != null -> "Send to Mac"
            entryAction == ACTION_TAKE_PHOTO -> "Take a photo"
            entryAction == ACTION_CLIPBOARD -> "Send clipboard"
            settingsPane != null -> settingsPane!!.title
            else -> page.title
        }
        val nested = overlay || settingsPane != null
        header.setPaddingRelative(ui.dp(if (nested) 8 else 24), ui.dp(3), ui.dp(12), ui.dp(2))
        header.minimumHeight = ui.dp(56)
        when {
            nested -> header.addView(ui.iconButton(
                if (overlay) CompanionIcon.CLOSE else CompanionIcon.BACK,
                if (overlay) "Close" else "Back to Settings",
                ::closeNestedScreen,
            ))
        }
        header.addView(
            ui.text(title, 21f, ui.ink, true).apply { isAccessibilityHeading = true },
            LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f),
        )
        if (!overlay && page == Page.TRANSFERS && peer) {
            header.addView(ui.iconButton(CompanionIcon.PLUS, "Send files", ::openFilePicker))
        }
        val tabVisibility = if (overlay) View.GONE else View.VISIBLE
        if (tabShell.visibility != tabVisibility) {
            tabShell.visibility = tabVisibility
            ViewCompat.requestApplyInsets(scroll.parent as View)
        }
        if (!overlay && renderedTab != page) {
            renderedTab = page
            tabs.removeAllViews()
            Page.entries.forEach { tab ->
                tabs.addView(
                    ui.navigation(tab.title, tab.glyph, page == tab) { show(tab) },
                    LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f),
                )
            }
        }
    }

    private fun visibleState(
        owner: PaperClipService?,
        entries: List<TransferEntry>?,
    ): List<Any?> {
        val base = listOf(page, settingsPane, share, entryAction, owner)
        if (owner == null) return base
        val features = owner.features
        val transfers = owner.transfers
        return base + when {
            share != null || entryAction != null ->
                listOf(owner.hasPeer, owner.state.peerName, owner.state.status, owner.isOnWiFi, features.clipboardSendMode)
            page == Page.TRANSFERS -> listOf(owner.hasPeer, entries?.map { it.copy(bytes = 0) })
            page == Page.DEVICE -> listOf(
                owner.hasPeer,
                owner.state.let { if (owner.isConnected) it.copy(lastSeenAtMillis = null) else it },
                features.remoteBattery, features.media, features.clipboardSendMode,
            )
            else -> when (settingsPane) {
                null -> emptyList()
                SettingsPane.CONNECTION -> listOf(
                    owner.hasPeer, owner.state.peerName, owner.state.status, owner.state.transport,
                    owner.bluetoothFallbackEnabled, hasBluetoothPermissions(), isBluetoothOn(),
                )
                SettingsPane.FILES -> listOf(transfers.receiveFolder, transfers.autoAccept, transfers.watchSendFolder)
                SettingsPane.CLIPBOARD -> listOf(
                    features.clipboardSendMode, features.clipboardReceiveEnabled, features.protectSensitiveClipboard,
                )
                SettingsPane.NOTIFICATIONS -> listOf(
                    features.notificationSyncEnabled, features.mediaSyncEnabled, features.notificationAccess,
                    features.calendarRemindersEnabled, features.batteryAlertsEnabled, features.batteryAlertThreshold,
                )
                SettingsPane.CALLS -> listOf(features.callSyncEnabled, features.callAccess)
            }
        }
    }

    internal fun observeProgress(entry: TransferEntry, update: (TransferEntry) -> Unit) {
        progressUpdates[entry.id] = update
        update(entry)
    }

    internal fun scanPairingCode() {
        val scan = ScanOptions().setDesiredBarcodeFormats(ScanOptions.QR_CODE)
            .setPrompt("Scan the PaperClip QR on your Mac")
            .setBeepEnabled(false)
            .setOrientationLocked(false)
            .createScanIntent(this)
        startExternal(scan, SCAN_QR, "QR scanning is unavailable. Enter the pairing address instead.")
    }

    internal fun pair(address: String) {
        val owner = service
        if (owner == null) {
            pendingPair = address
            return
        }
        pendingPair = null
        if (owner.pair(address.trim())) {
            promoteService()
            show(Page.DEVICE)
            offerNotificationPermission()
        } else {
            message("This pairing address is invalid. Get a fresh QR or address from your Mac.")
        }
    }

    private fun promoteService() {
        if (service?.isOngoing == false) PaperClipService.keepConnected(this)
    }

    internal fun openFilePicker() {
        val chooser = Intent(Intent.ACTION_OPEN_DOCUMENT).setType("*/*")
            .addCategory(Intent.CATEGORY_OPENABLE).putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
        startExternal(chooser, PICK_FILES, "No file picker is available.")
    }

    internal fun chooseFolder() {
        startExternal(Intent(Intent.ACTION_OPEN_DOCUMENT_TREE), PICK_FOLDER, "No folder picker is available.")
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, results: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, results)
        if (requestCode == BLUETOOTH_PERMISSION) service?.refreshBluetoothFallback()
        service?.features?.refreshPermissions()
        render()
    }

    internal fun capturePhoto() {
        val directory = File(cacheDir, "camera")
        try {
            directory.mkdirs()
            directory.listFiles()?.filter { System.currentTimeMillis() - it.lastModified() > 24 * 60 * 60 * 1000L }
                ?.forEach { it.delete() }
            val file = File.createTempFile("PaperClip_", ".jpg", directory)
            capture = file
            val uri = photoUri(file)
            val camera = Intent(MediaStore.ACTION_IMAGE_CAPTURE).putExtra(MediaStore.EXTRA_OUTPUT, uri)
                .apply { clipData = ClipData.newRawUri("Photo", uri) }
                .addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION or Intent.FLAG_GRANT_READ_URI_PERMISSION)
            if (!startExternal(camera, TAKE_PHOTO, "No camera is available.")) {
                file.delete()
                capture = null
            }
        } catch (_: java.io.IOException) {
            message("PaperClip couldn't prepare the photo.")
        }
    }

    @Deprecated("Framework Activity callback used for document, camera and QR results")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == SCAN_QR) {
            if (resultCode == RESULT_OK) data?.getStringExtra(Intents.Scan.RESULT)?.let(::pair)
            return
        }
        if (requestCode == TAKE_PHOTO) {
            val photo = capture
            capture = null
            if (photo != null) {
                if (resultCode == RESULT_OK && photo.length() > 0) {
                    presentShare(SharedContent(listOf(photoUri(photo)), null))
                } else {
                    photo.delete()
                }
            }
        } else if (resultCode == RESULT_OK && data != null) {
            when (requestCode) {
                PICK_FILES -> {
                    val files = documentUris(data)
                    if (files.isNotEmpty()) presentShare(SharedContent(files, null))
                }
                PICK_FOLDER -> data.data?.let { uri ->
                    try {
                        contentResolver.takePersistableUriPermission(
                            uri, Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION,
                        )
                        if (service == null) pendingFolder = uri else service?.transfers?.receiveFolder = uri
                        render()
                    } catch (_: SecurityException) {
                        message("PaperClip couldn't use that folder.")
                    }
                }
            }
        }
    }

    internal fun startExternal(intent: Intent, requestCode: Int? = null, error: String): Boolean =
        try {
            if (requestCode == null) startActivity(intent) else startActivityForResult(intent, requestCode)
            true
        } catch (_: android.content.ActivityNotFoundException) {
            message(error)
            false
        } catch (_: SecurityException) {
            message(error)
            false
        }

    internal fun message(text: String) = Toast.makeText(this, text, Toast.LENGTH_SHORT).show()

    private fun photoUri(file: File): Uri = FileProvider.getUriForFile(this, "$packageName.photo", file)

    private fun handleIntent(intent: Intent?) {
        when (intent?.action) {
            Intent.ACTION_SEND, Intent.ACTION_SEND_MULTIPLE -> readShare(intent)
            ACTION_TRANSFERS -> {
                page = Page.TRANSFERS
                settingsPane = null
            }
            ACTION_TAKE_PHOTO, ACTION_CLIPBOARD -> entryAction = intent.action
        }
    }

    private fun presentShare(content: SharedContent) {
        if (share == null && entryAction == null && settingsPane == null) routeScroll[page.ordinal] = scroll.scrollY
        share = content
        entryAction = null
        render(resetScroll = true)
    }

    private fun clearEntry() {
        share = null
        entryAction = null
        setIntent(Intent(this, MainActivity::class.java).setAction(Intent.ACTION_MAIN))
    }

    @Suppress("DEPRECATION")
    private fun restoreShare(state: Bundle?) {
        val uris = state?.getParcelableArrayList<Uri>("shareUris") ?: return
        share = SharedContent(uris, state.getString("shareText"))
        entryAction = null
    }

    @Suppress("DEPRECATION")
    private fun readShare(intent: Intent) {
        val uris = runCatching {
            if (intent.action == Intent.ACTION_SEND_MULTIPLE) {
                if (Build.VERSION.SDK_INT >= 33) intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java).orEmpty()
                else intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM).orEmpty().filterIsInstance<Uri>()
            } else {
                if (Build.VERSION.SDK_INT >= 33) listOfNotNull(intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java))
                else listOfNotNull(intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM))
            }
        }.getOrDefault(emptyList())
        val privateProviders = setOf("$packageName.clipboard", "$packageName.photo")
        val files = (uris + documentUris(intent)).filter {
            it.scheme == "content" && it.authority !in privateProviders
        }.distinct()
        val text = runCatching { intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString() }
            .getOrNull()?.takeIf(String::isNotBlank)
        if (files.isEmpty() && text == null) message("There’s nothing to share.")
        else presentShare(SharedContent(files, text))
    }

    private fun documentUris(intent: Intent): List<Uri> {
        val clip = intent.clipData
        val items = if (clip == null) emptyList() else (0 until clip.itemCount).mapNotNull { clip.getItemAt(it).uri }
        return (items + listOfNotNull(intent.data)).filter { it.scheme == "content" }.distinct()
    }

    companion object {
        const val ACTION_TAKE_PHOTO = "dev.paperclip.TAKE_PHOTO"
        const val ACTION_CLIPBOARD = "dev.paperclip.SEND_CLIPBOARD"
        const val ACTION_TRANSFERS = "dev.paperclip.SHOW_TRANSFERS"
        private const val PICK_FILES = 30
        private const val PICK_FOLDER = 31
        private const val TAKE_PHOTO = 32
        private const val SCAN_QR = 33
    }
}
