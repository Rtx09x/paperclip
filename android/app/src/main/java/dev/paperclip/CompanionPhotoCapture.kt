package dev.paperclip

import android.app.Activity
import android.content.ClipData
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Bundle
import android.provider.MediaStore
import androidx.core.content.FileProvider
import dev.paperclip.MainActivity.Companion.EXTRA_PHOTO_REQUEST_ID
import java.io.File

internal class CompanionPhotoCapture(
    private val activity: MainActivity,
    private val photoEntryIsOpen: () -> Boolean,
    private val clearEntry: () -> Unit,
    private val presentShare: (SharedContent) -> Unit,
) {
    private var capture: File? = null
    private var captureRequestId: String? = null
    private var cameraPermissionPending = false
    private var pendingPhotoCancellation: String? = null

    fun restore(state: Bundle?) {
        capture = state?.getString("capture")?.let(::File)
        captureRequestId = state?.getString("captureRequestId")
        cameraPermissionPending = state?.getBoolean("cameraPermissionPending") == true
        pendingPhotoCancellation = state?.getString("pendingPhotoCancellation")
    }

    fun save(state: Bundle) {
        state.putString("capture", capture?.absolutePath)
        state.putString("captureRequestId", captureRequestId)
        state.putBoolean("cameraPermissionPending", cameraPermissionPending)
        state.putString("pendingPhotoCancellation", pendingPhotoCancellation)
    }

    fun flushCancellation() {
        pendingPhotoCancellation?.let { activity.service?.features?.photos?.cancel(it) }
        pendingPhotoCancellation = null
    }

    fun onPermissionResult(requestCode: Int, results: IntArray) {
        if (requestCode != CAMERA_PERMISSION || !cameraPermissionPending) return
        cameraPermissionPending = false
        val requestId = captureRequestId
        captureRequestId = null
        if (results.firstOrNull() == PackageManager.PERMISSION_GRANTED) {
            if (!beginPhotoCapture(requestId)) cancelPhotoCapture(requestId)
        } else {
            cancelPhotoCapture(requestId)
            activity.message("Allow Camera in PaperClip’s app permissions to take a photo.")
        }
    }

    fun onActivityResult(requestCode: Int, resultCode: Int): Boolean {
        if (requestCode != TAKE_PHOTO) return false
        val photo = capture
        val requestId = captureRequestId
        capture = null
        captureRequestId = null
        if (photo != null) {
            if (resultCode == Activity.RESULT_OK && photo.length() > 0) {
                if (requestId != null) {
                    PaperClipService.queueFiles(activity, listOf(photoUri(photo)), requestId)
                } else presentShare(SharedContent(listOf(photoUri(photo)), null, requestId))
            } else {
                photo.delete()
                cancelPhotoCapture(requestId)
            }
        }
        return true
    }

    fun openRequestedCameraIfAutomatic() {
        val features = activity.service?.features ?: return
        if (photoEntryIsOpen() && features.photos.automatic) capturePhoto()
    }

    fun capturePhoto() {
        if (capture != null || cameraPermissionPending) return
        val requestId = activity.intent.getStringExtra(EXTRA_PHOTO_REQUEST_ID)
        if (requestId != null && activity.service?.features?.photos?.active(requestId) == null) {
            clearEntry()
            activity.message("This photo request expired. Take a photo from your Mac again.")
            activity.render()
            return
        }
        if (!beginPhotoCapture(requestId)) {
            cancelPhotoCapture(requestId)
            activity.render()
        }
    }

    fun beginPhotoCapture(requestId: String?): Boolean {
        if (capture != null || cameraPermissionPending) return false
        if (activity.checkSelfPermission(android.Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) {
            captureRequestId = requestId
            cameraPermissionPending = true
            activity.requestPermissions(arrayOf(android.Manifest.permission.CAMERA), CAMERA_PERMISSION)
            return true
        }
        val directory = File(activity.cacheDir, "camera")
        val file = try {
            directory.mkdirs()
            directory.listFiles()?.filter { System.currentTimeMillis() - it.lastModified() > 24 * 60 * 60 * 1000L }
                ?.forEach { it.delete() }
            File.createTempFile("PaperClip_", ".jpg", directory)
        } catch (_: java.io.IOException) {
            activity.message("PaperClip couldn't prepare the photo.")
            return false
        }
        val uri = photoUri(file)
        val camera = Intent(MediaStore.ACTION_IMAGE_CAPTURE).putExtra(MediaStore.EXTRA_OUTPUT, uri)
            .apply { clipData = ClipData.newRawUri("Photo", uri) }
            .addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION or Intent.FLAG_GRANT_READ_URI_PERMISSION)
        if (!activity.startExternal(camera, TAKE_PHOTO, "No camera is available.")) {
            file.delete()
            return false
        }
        capture = file
        captureRequestId = requestId
        if (photoEntryIsOpen() && requestId == activity.intent.getStringExtra(EXTRA_PHOTO_REQUEST_ID)) {
            clearEntry()
        }
        return true
    }

    private fun cancelPhotoCapture(requestId: String?) {
        if (requestId == null) return
        val features = activity.service?.features
        if (features == null) pendingPhotoCancellation = requestId else features.photos.cancel(requestId)
        if (photoEntryIsOpen() && requestId == activity.intent.getStringExtra(EXTRA_PHOTO_REQUEST_ID)) {
            clearEntry()
        }
    }

    private fun photoUri(file: File): Uri = FileProvider.getUriForFile(activity, "${activity.packageName}.photo", file)

    private companion object {
        const val TAKE_PHOTO = 32
        const val CAMERA_PERMISSION = 4941
    }
}
