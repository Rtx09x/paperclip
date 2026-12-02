package dev.paperclip.features

import android.app.Notification
import android.app.NotificationManager
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.drawable.Icon
import android.media.MediaMetadata
import android.media.VolumeProvider
import android.media.session.MediaController
import android.media.session.MediaSession
import android.media.session.MediaSessionManager
import android.media.session.PlaybackState
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Base64
import android.view.KeyEvent
import org.json.JSONArray
import org.json.JSONObject
import kotlin.math.roundToInt

internal class PhoneMedia(private val context: Context, private val send: (JSONObject) -> Boolean, private val changed: (JSONObject?) -> Unit) {
    private val manager = context.getSystemService(MediaSessionManager::class.java)
    private val handler = Handler(Looper.getMainLooper())
    private val component = PaperClipNotificationListener.component(context)
    private val controllers = mutableMapOf<MediaSession.Token, Observation>()
    private var ordered = listOf<MediaSession.Token>()
    private var selected: MediaController? = null
    private var lastPacket: String? = null
    private var observing = false
    private val listener = MediaSessionManager.OnActiveSessionsChangedListener { update(it.orEmpty()) }

    fun start() {
        if (observing) return
        observing = runCatching {
            manager.addOnActiveSessionsChangedListener(listener, component, handler)
        }.isSuccess
        if (observing) update(runCatching { manager.getActiveSessions(component) }.getOrDefault(emptyList()))
    }

    fun stop(notifyPeer: Boolean = false) {
        if (!observing) return
        observing = false
        runCatching { manager.removeOnActiveSessionsChangedListener(listener) }
        controllers.values.forEach { it.controller.unregisterCallback(it) }
        controllers.clear()
        ordered = emptyList()
        selected = null
        changed(null)
        if (notifyPeer) send(message("mediaState").put("available", false))
        lastPacket = null
    }

    fun replay() {
        if (observing) {
            lastPacket = null
            publish()
        } else {
            send(message("mediaState").put("available", false))
        }
    }

    fun command(input: JSONObject): Boolean {
        val controller = selected ?: return false
        val action = input.optString("action")
        val state = controller.playbackState ?: return false
        if (action !in actions(controller, state)) return false
        return runCatching {
            val transport = controller.transportControls
            when (action) {
                "play", "pause" -> {
                    val flag = if (action == "play") PlaybackState.ACTION_PLAY else PlaybackState.ACTION_PAUSE
                    if (state.actions and flag != 0L) {
                        if (action == "play") transport.play() else transport.pause()
                    } else if ((state.state == PlaybackState.STATE_PLAYING) != (action == "play")) {
                        controller.dispatchMediaButtonEvent(KeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE))
                        controller.dispatchMediaButtonEvent(KeyEvent(KeyEvent.ACTION_UP, KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE))
                    }
                }
                "next" -> transport.skipToNext()
                "previous" -> transport.skipToPrevious()
                "seek" -> {
                    val position = input.optLong("position", -1L)
                    val duration = controller.metadata?.getLong(MediaMetadata.METADATA_KEY_DURATION) ?: 0L
                    if (position < 0 || duration > 0 && position > duration) return false
                    transport.seekTo(position)
                }
                "volume" -> {
                    val volume = input.optInt("volume", -1)
                    if (volume !in 0..100) return false
                    val info = controller.playbackInfo ?: return false
                    controller.setVolumeTo((volume.toDouble() / 100 * info.maxVolume).roundToInt(), 0)
                }
            }
        }.isSuccess
    }

    private fun update(sessions: List<MediaController>) {
        if (!observing) return
        val visible = sessions.filter { it.packageName != context.packageName }
        ordered = visible.map(MediaController::getSessionToken)
        (controllers.keys - ordered.toSet()).forEach(::removeController)
        for (controller in visible) {
            val token = controller.sessionToken
            if (token in controllers) continue
            val observation = Observation(controller)
            if (runCatching { controller.registerCallback(observation, handler) }.isSuccess) controllers[token] = observation
        }
        publish()
    }

    private fun removeController(token: MediaSession.Token) {
        controllers.remove(token)?.let { it.controller.unregisterCallback(it) }
    }

    private fun publish() {
        if (!observing) return
        val available = ordered.mapNotNull { controllers[it]?.controller }.filter { controller ->
            val state = controller.playbackState?.state ?: return@filter false
            state != PlaybackState.STATE_NONE && state != PlaybackState.STATE_ERROR
        }
        val controller = available.firstOrNull { it.playbackState?.state == PlaybackState.STATE_PLAYING }
            ?: available.firstOrNull()
        selected = controller
        val state = controller?.playbackState
        val packet = if (controller != null && state != null) describe(controller, state)
        else message("mediaState").put("available", false)
        val signature = packet.toString()
        if (signature != lastPacket) {
            changed(packet.takeIf { controller != null })
            if (send(packet)) lastPacket = signature
        }
    }

    private fun describe(controller: MediaController, state: PlaybackState): JSONObject {
        val metadata = controller.metadata
        val duration = metadata?.takeIf { it.containsKey(MediaMetadata.METADATA_KEY_DURATION) }
            ?.getLong(MediaMetadata.METADATA_KEY_DURATION)?.coerceAtLeast(0) ?: -1
        val playing = state.state == PlaybackState.STATE_PLAYING
        var position = state.position
        if (playing && position >= 0 && state.lastPositionUpdateTime > 0 && state.playbackSpeed.isFinite()) {
            val elapsed = (SystemClock.elapsedRealtime() - state.lastPositionUpdateTime).coerceAtLeast(0)
            position = (position + elapsed * state.playbackSpeed).toLong().coerceAtLeast(0)
        }
        if (duration >= 0 && position >= 0) position = position.coerceAtMost(duration)
        val volume = controller.playbackInfo?.takeIf {
            it.volumeControl == VolumeProvider.VOLUME_CONTROL_ABSOLUTE && it.maxVolume > 0
        }?.let { (100.0 * it.currentVolume / it.maxVolume).roundToInt().coerceIn(0, 100) }
        return message("mediaState")
            .put("available", true)
            .put("title", metadata?.description?.title?.toString().orEmpty().take(300))
            .put("artist", metadata?.getString(MediaMetadata.METADATA_KEY_ARTIST)
                ?.take(300) ?: metadata?.description?.subtitle?.toString().orEmpty().take(300))
            .put("source", applicationLabel(context, controller.packageName))
            .put("playing", playing)
            .put("position", position.takeIf { it >= 0 })
            .put("duration", duration.takeIf { it >= 0 })
            .put("actions", JSONArray(actions(controller, state)))
            .put("volume", volume)
    }

    private fun actions(controller: MediaController, state: PlaybackState): Set<String> = buildSet {
        val actions = state.actions
        if (actions and (PlaybackState.ACTION_PLAY or PlaybackState.ACTION_PLAY_PAUSE) != 0L) add("play")
        if (actions and (PlaybackState.ACTION_PAUSE or PlaybackState.ACTION_PLAY_PAUSE) != 0L) add("pause")
        if (actions and PlaybackState.ACTION_SKIP_TO_NEXT != 0L) add("next")
        if (actions and PlaybackState.ACTION_SKIP_TO_PREVIOUS != 0L) add("previous")
        if (actions and PlaybackState.ACTION_SEEK_TO != 0L) add("seek")
        val playbackInfo = controller.playbackInfo
        if (playbackInfo.maxVolume > 0 && playbackInfo.volumeControl == VolumeProvider.VOLUME_CONTROL_ABSOLUTE) add("volume")
    }

    private inner class Observation(val controller: MediaController) : MediaController.Callback() {
        override fun onMetadataChanged(metadata: MediaMetadata?) = publish()
        override fun onPlaybackStateChanged(state: PlaybackState?) = publish()
        override fun onAudioInfoChanged(info: MediaController.PlaybackInfo) = publish()
        override fun onSessionDestroyed() {
            removeController(controller.sessionToken)
            publish()
        }
    }
}

/** Exposes Mac playback as a native remote Android media session when the user enables media sync. */
internal class ComputerMedia(
    private val context: Context,
    private val notifications: FeatureNotifications,
    private val command: (String, Long?, Int?) -> Boolean,
) {
    private var session: MediaSession? = null
    private var volumeProvider: VolumeProvider? = null
    private var lastArtwork: String? = null
    var artwork: Bitmap? = null
        private set

    fun show(media: AndroidFeatures.RemoteMedia, encodedArtwork: String?) {
        val session = session ?: createSession().also { session = it }
        if (encodedArtwork != lastArtwork) {
            lastArtwork = encodedArtwork
            artwork = encodedArtwork?.let(::decodeArtwork)
        }
        updateVolume(session, media.volume?.takeIf { "volume" in media.actions })
        val playbackSubtitle = listOf("Playing on Mac", media.artist).filter(String::isNotBlank).joinToString(" · ")
        session.setMetadata(MediaMetadata.Builder()
            .putString(MediaMetadata.METADATA_KEY_TITLE, media.title.ifBlank { "Mac playback" })
            .putString(MediaMetadata.METADATA_KEY_ARTIST, playbackSubtitle)
            .putString(MediaMetadata.METADATA_KEY_DISPLAY_SUBTITLE, playbackSubtitle)
            .apply {
                if (media.duration >= 0) putLong(MediaMetadata.METADATA_KEY_DURATION, media.duration)
                artwork?.let { putBitmap(MediaMetadata.METADATA_KEY_ART, it) }
            }
            .build())
        session.setPlaybackState(PlaybackState.Builder()
            .setState(
                if (media.playing) PlaybackState.STATE_PLAYING else PlaybackState.STATE_PAUSED,
                media.position,
                if (media.playing) 1f else 0f,
                media.updatedAt,
            )
            .setActions(stateActions(media.actions)).build())
        session.isActive = true

        val controls = notifications.make("mac_media", "Mac playback", NotificationManager.IMPORTANCE_LOW)
            .setContentTitle(media.title.ifBlank { "Mac playback" })
            .setContentText(playbackSubtitle)
            .setOnlyAlertOnce(true)
        artwork?.let { controls.setLargeIcon(it) }
        val shortcuts = listOf("previous", if (media.playing) "pause" else "play", "next").filter(media.actions::contains)
        for (action in shortcuts) {
            val title = action.replaceFirstChar(Char::uppercaseChar)
            val icon = when (action) {
                "previous" -> android.R.drawable.ic_media_previous
                "pause" -> android.R.drawable.ic_media_pause
                "next" -> android.R.drawable.ic_media_next
                else -> android.R.drawable.ic_media_play
            }
            val button = Notification.Action.Builder(Icon.createWithResource(context, icon), title, notifications.action(action))
            controls.addAction(button.build())
        }
        val style = Notification.MediaStyle().setMediaSession(session.sessionToken)
        if (shortcuts.isNotEmpty()) style.setShowActionsInCompactView(*shortcuts.indices.toList().toIntArray())
        controls.setStyle(style)
        notifications.post(FeatureNotifications.MEDIA_ID, controls.build())
    }

    fun close() {
        session?.isActive = false
        session?.release()
        session = null
        volumeProvider = null
        artwork = null
        lastArtwork = null
        notifications.hideMedia()
    }

    private fun createSession(): MediaSession = MediaSession(context, "PaperClip Mac playback").apply {
        setCallback(object : MediaSession.Callback() {
            override fun onPlay() { command("play", null, null) }
            override fun onPause() { command("pause", null, null) }
            override fun onSkipToNext() { command("next", null, null) }
            override fun onSkipToPrevious() { command("previous", null, null) }
            override fun onSeekTo(pos: Long) { command("seek", pos, null) }
        })
        setPlaybackToRemote(object : VolumeProvider(VOLUME_CONTROL_FIXED, 1, 0) {})
    }

    private fun updateVolume(session: MediaSession, volume: Int?) {
        if (volume == null) {
            if (volumeProvider != null) session.setPlaybackToRemote(object : VolumeProvider(VOLUME_CONTROL_FIXED, 1, 0) {})
            volumeProvider = null
            return
        }
        val provider = volumeProvider ?: object : VolumeProvider(VOLUME_CONTROL_ABSOLUTE, 100, volume) {
            override fun onSetVolumeTo(volume: Int) {
                command("volume", null, volume.coerceIn(0, 100))
            }
            override fun onAdjustVolume(direction: Int) {
                onSetVolumeTo(currentVolume + direction.coerceIn(-1, 1) * 5)
            }
        }.also {
            volumeProvider = it
            session.setPlaybackToRemote(it)
        }
        provider.currentVolume = volume
    }

    private fun decodeArtwork(encoded: String): Bitmap? = runCatching {
        if (encoded.length > 400_000) return null
        val bytes = Base64.decode(encoded, Base64.DEFAULT)
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
        var sample = 1
        while (maxOf(bounds.outWidth, bounds.outHeight) / sample > 320) sample *= 2
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, BitmapFactory.Options().apply { inSampleSize = sample })
    }.getOrNull()

    private fun stateActions(actions: Set<String>): Long {
        var flags = 0L
        if ("play" in actions) flags = flags or PlaybackState.ACTION_PLAY
        if ("pause" in actions) flags = flags or PlaybackState.ACTION_PAUSE
        if ("previous" in actions) flags = flags or PlaybackState.ACTION_SKIP_TO_PREVIOUS
        if ("next" in actions) flags = flags or PlaybackState.ACTION_SKIP_TO_NEXT
        if ("seek" in actions) flags = flags or PlaybackState.ACTION_SEEK_TO
        return flags
    }
}
