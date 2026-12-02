package dev.paperclip

import android.app.Activity
import android.content.ComponentName
import android.content.Context
import android.content.res.Configuration
import android.content.Intent
import android.content.ServiceConnection
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.IBinder
import android.widget.Toast
import com.google.android.material.color.DynamicColors
import com.google.zxing.client.android.Intents
import com.journeyapps.barcodescanner.ScanOptions
import dev.paperclip.features.AndroidFeatures.ClipboardSendMode
import dev.paperclip.features.transfer.TransferEntry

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
    private val photoCapture by lazy {
        CompanionPhotoCapture(this, { entryAction == ACTION_TAKE_PHOTO }, ::clearEntry, ::presentShare)
    }
    private var pendingPair: String? = null
    private var pendingFolder: Uri? = null
    private var attemptedAutoShare: SharedContent? = null
    private var share: SharedContent? = null
    private var entryAction: String? = null
    private val shell by lazy { CompanionShell(this, ::closeNestedScreen) }

    private val automaticClipboard by lazy {
        CompanionClipboard(this, canSend = {
            val owner = service
            started && hasWindowFocus() && owner?.isConnected == true &&
                owner.features.clipboardSendMode == ClipboardSendMode.AUTOMATIC
        }) {
            service?.features?.sendClipboard(this, explicit = false) == true
        }
    }

    private val observer: () -> Unit = {
        automaticClipboard.reconcile()
        shell.requestRender()
    }

    private val binding = object : ServiceConnection {
        override fun onServiceConnected(name: ComponentName, binder: IBinder) {
            service = (binder as PaperClipService.LocalBinder).service
            photoCapture.flushCancellation()
            service?.features?.photos?.openInForeground = { id ->
                started && hasWindowFocus() && photoCapture.beginPhotoCapture(id)
            }
            photoCapture.openRequestedCameraIfAutomatic()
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
        DynamicColors.applyToActivityIfAvailable(this)
        skipStartupConnectionCheck = savedInstanceState?.getBoolean("themeChanging") == true
        page = savedInstanceState?.getString("page")?.let(Page::valueOf) ?: Page.DEVICE
        settingsPane = savedInstanceState?.getString("settingsPane")?.let(SettingsPane::valueOf)
        if (savedInstanceState?.getBoolean("settingsFromDevice") == true) page = Page.DEVICE
        savedInstanceState?.getIntArray("routeScroll")?.takeIf { it.size == routeScroll.size }?.copyInto(routeScroll)
        photoCapture.restore(savedInstanceState)
        shell.install()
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
        photoCapture.openRequestedCameraIfAutomatic()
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
        if (hasFocus) shell.applyBarAppearance()
        automaticClipboard.reconcile()
    }

    override fun onStop() {
        service?.features?.photos?.openInForeground = null
        started = false
        automaticClipboard.stop()
        shell.cancelRender()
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
        outState.putInt("scroll", shell.scrollY)
        outState.putIntArray("routeScroll", routeScroll)
        photoCapture.save(outState)
        share?.let {
            outState.putParcelableArrayList("shareUris", ArrayList(it.uris))
            outState.putString("shareText", it.text)
            outState.putString("sharePhotoRequestId", it.photoRequestId)
            outState.putBoolean("shareFromMenu", it.fromShareMenu)
        }
        super.onSaveInstanceState(outState)
    }

    @Suppress("DEPRECATION", "OVERRIDE_DEPRECATION")
    override fun onBackPressed() {
        if (hasNestedScreen()) closeNestedScreen() else super.onBackPressed()
    }

    override fun onDestroy() {
        shell.dispose()
        super.onDestroy()
    }

    private fun hasNestedScreen(): Boolean =
        share != null || entryAction != null || settingsPane != null || page != Page.DEVICE

    private fun closeNestedScreen() {
        when {
            share != null || entryAction != null -> {
                val requestId = share?.photoRequestId ?: intent.getStringExtra(EXTRA_PHOTO_REQUEST_ID)
                service?.features?.photos?.cancel(requestId)
                clearEntry()
                render(restoreScroll = routeScroll[page.ordinal], animate = true)
            }
            settingsPane != null -> showSettings(null)
            else -> show(Page.DEVICE)
        }
    }

    internal fun show(next: Page) {
        val overlay = share != null || entryAction != null
        if (!overlay && settingsPane == null) routeScroll[page.ordinal] = shell.scrollY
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
        if (settingsPane == null) routeScroll[page.ordinal] = shell.scrollY
        settingsPane = pane
        render(restoreScroll = if (pane == null) routeScroll[page.ordinal] else 0, animate = true)
    }

    internal fun render(
        resetScroll: Boolean = false,
        restoreScroll: Int? = if (resetScroll) 0 else null,
        animate: Boolean = false,
    ) {
        if (!started && isFinishing) return
        shell.updateBackNavigation(hasNestedScreen())
        val owner = service
        val shared = share
        if (shared?.fromShareMenu == true && shared.uris.isNotEmpty() && started &&
            owner?.hasPeer == true && shared !== attemptedAutoShare) {
            attemptedAutoShare = shared
            val queued = runCatching { PaperClipService.queueFiles(this, shared.uris) }.isSuccess
            if (queued) {
                clearEntry()
                message(if (shared.uris.size == 1) "File queued for your Mac" else "${shared.uris.size} files queued for your Mac")
                finish()
                return
            }
            message("Couldn’t start the transfer. Try again from this screen.")
        }
        if (shared != null && shared.uris.isEmpty() && owner?.isConnected == true &&
            owner.features.autoOpenSharedLinks && shared !== attemptedAutoShare) {
            attemptedAutoShare = shared
            val url = shared.text?.let(::selectedWebLink)
            if (url != null && owner.features.sendLink(url.toString())) {
                clearEntry()
                message("Opening link on Mac")
                finish()
                return
            }
        }
        shell.render(shared, entryAction, restoreScroll, animate)
    }

    internal fun observeProgress(entry: TransferEntry, update: (TransferEntry) -> Unit) =
        shell.observeProgress(entry, update)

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
        photoCapture.onPermissionResult(requestCode, results)
        if (requestCode == BLUETOOTH_PERMISSION) service?.refreshBluetoothFallback()
        service?.features?.refreshPermissions()
        render()
    }

    internal fun capturePhoto() = photoCapture.capturePhoto()

    @Deprecated("Framework Activity callback used for document, camera and QR results")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == DIRECT_LINK_REQUEST) {
            render(resetScroll = true)
            return
        }
        if (requestCode == SCAN_QR) {
            if (resultCode == RESULT_OK) data?.getStringExtra(Intents.Scan.RESULT)?.let(::pair)
            return
        }
        if (photoCapture.onActivityResult(requestCode, resultCode)) return
        if (resultCode == RESULT_OK && data != null) {
            when (requestCode) {
                FIND_TONE_REQUEST -> {
                    @Suppress("DEPRECATION")
                    val uri = data.getParcelableExtra<Uri>(android.media.RingtoneManager.EXTRA_RINGTONE_PICKED_URI)
                    getSharedPreferences("phone_sounds", MODE_PRIVATE).edit().putString("findTone", uri?.toString()).apply()
                }
                PICK_FILES -> {
                    val files = documentUris(data)
                    if (files.isNotEmpty()) {
                        if (service?.hasPeer == true && runCatching { PaperClipService.queueFiles(this, files) }.isSuccess) {
                            show(Page.TRANSFERS)
                        } else {
                            presentShare(SharedContent(files, null))
                        }
                    }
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
        if (share == null && entryAction == null && settingsPane == null) routeScroll[page.ordinal] = shell.scrollY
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
        share = SharedContent(
            uris, state.getString("shareText"), state.getString("sharePhotoRequestId"), state.getBoolean("shareFromMenu"),
        )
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
        else presentShare(SharedContent(files, text, fromShareMenu = true))
    }

    private fun documentUris(intent: Intent): List<Uri> {
        val clip = intent.clipData
        val items = if (clip == null) emptyList() else (0 until clip.itemCount).mapNotNull { clip.getItemAt(it).uri }
        return (items + listOfNotNull(intent.data)).filter { it.scheme == "content" }.distinct()
    }

    companion object {
        const val ACTION_TAKE_PHOTO = "dev.paperclip.TAKE_PHOTO"
        const val EXTRA_PHOTO_REQUEST_ID = "dev.paperclip.PHOTO_REQUEST_ID"
        const val ACTION_CLIPBOARD = "dev.paperclip.SEND_CLIPBOARD"
        const val ACTION_TRANSFERS = "dev.paperclip.SHOW_TRANSFERS"
        private const val PICK_FILES = 30
        private const val PICK_FOLDER = 31
        private const val SCAN_QR = 33
    }
}
