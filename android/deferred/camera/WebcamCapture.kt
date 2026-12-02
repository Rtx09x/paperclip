package dev.paperclip.features

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.pm.PackageManager
import android.graphics.ImageFormat
import android.graphics.Rect
import android.graphics.YuvImage
import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CameraManager
import android.media.Image
import android.media.ImageReader
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.os.SystemClock
import android.util.Size
import android.view.Surface
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.abs

/** Capture and encode on the camera thread. Keep at most one frame in the socket writer. */
internal class WebcamCapture(
    private val context: Context,
    private val rotation: () -> Int,
    private val send: (ByteArray, Int) -> Boolean,
    private val ready: () -> Unit,
    private val failed: (String) -> Unit,
) : AutoCloseable {
    private val thread = HandlerThread("PaperClip camera").also { it.start() }
    private val cameraHandler = Handler(thread.looper)
    private val main = Handler(Looper.getMainLooper())
    private val sender = Executors.newSingleThreadExecutor { Thread(it, "PaperClip camera network") }
    private val closed = AtomicBoolean()
    private val inFlight = AtomicBoolean()
    private var camera: CameraDevice? = null
    private var capture: CameraCaptureSession? = null
    private var reader: ImageReader? = null
    private var lastFrameAt = 0L
    private var frameBytes = ByteArray(0)

    fun start() {
        cameraHandler.post {
            if (closed.get()) return@post
            if (context.checkSelfPermission(Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) {
                fail("Allow camera access on your phone.")
                return@post
            }
            runCatching(::open).onFailure { fail("Android couldn’t open the phone camera.") }
        }
    }

    @SuppressLint("MissingPermission")
    private fun open() {
        val manager = context.getSystemService(CameraManager::class.java)
        val choices = manager.cameraIdList.map { it to manager.getCameraCharacteristics(it) }
        val (id, config) = choices.firstOrNull { (_, properties) ->
            properties.get(CameraCharacteristics.LENS_FACING) == CameraCharacteristics.LENS_FACING_FRONT
        } ?: choices.firstOrNull() ?: error("No camera")
        val sensor = config.get(CameraCharacteristics.SENSOR_ORIENTATION) ?: 0
        val front = config.get(CameraCharacteristics.LENS_FACING) == CameraCharacteristics.LENS_FACING_FRONT
        val size = config.get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP)
            ?.getOutputSizes(ImageFormat.YUV_420_888).orEmpty()
            .filter { it.width <= 640 && it.height <= 480 && it.width % 2 == 0 && it.height % 2 == 0 }
            .minByOrNull { abs(640 - it.width) + abs(480 - it.height) } ?: error("No camera format")
        val output = ImageReader.newInstance(size.width, size.height, ImageFormat.YUV_420_888, 3)
        reader = output
        frameBytes = ByteArray(size.width * size.height * 3 / 2)
        output.setOnImageAvailableListener({ source -> frame(source, size, sensor, front) }, cameraHandler)
        manager.openCamera(id, object : CameraDevice.StateCallback() {
            override fun onOpened(device: CameraDevice) {
                if (closed.get() || !cameraHandler.post {
                        if (closed.get()) {
                            device.close()
                        } else {
                            camera = device
                            runCatching { configure(device, output.surface) }.onFailure { fail() }
                        }
                    }) device.close()
            }

            override fun onDisconnected(device: CameraDevice) {
                device.close()
                fail("The phone camera disconnected.")
            }

            override fun onError(device: CameraDevice, error: Int) {
                device.close()
                fail("The phone camera is busy or unavailable.")
            }
        }, main)
    }

    @Suppress("DEPRECATION")
    private fun configure(device: CameraDevice, surface: Surface) {
        device.createCaptureSession(listOf(surface), object : CameraCaptureSession.StateCallback() {
            override fun onConfigured(session: CameraCaptureSession) {
                if (closed.get()) {
                    session.close()
                    return
                }
                capture = session
                runCatching {
                    val request = device.createCaptureRequest(CameraDevice.TEMPLATE_PREVIEW).apply { addTarget(surface) }
                    session.setRepeatingRequest(request.build(), null, cameraHandler)
                }.onSuccess {
                    main.post { if (!closed.get()) ready() }
                }.onFailure { fail() }
            }

            override fun onConfigureFailed(session: CameraCaptureSession) = fail()
        }, cameraHandler)
    }

    private fun frame(source: ImageReader, size: Size, sensor: Int, front: Boolean) {
        if (closed.get()) return
        val image = runCatching { source.acquireLatestImage() }.getOrNull() ?: return
        val bytes = image.use {
            val now = SystemClock.elapsedRealtime()
            if (inFlight.get() || now - lastFrameAt < FRAME_INTERVAL_MS) return
            lastFrameAt = now
            runCatching { encode(it, size) }.getOrNull() ?: return
        }
        val displayDegrees = when (rotation()) {
            Surface.ROTATION_90 -> 90
            Surface.ROTATION_180 -> 180
            Surface.ROTATION_270 -> 270
            else -> 0
        }
        val degrees = (sensor + if (front) displayDegrees else -displayDegrees).mod(360)
        inFlight.set(true)
        try {
            sender.execute {
                try {
                    if (!closed.get() && !send(bytes, degrees)) fail("The Mac connection was interrupted.")
                } finally {
                    inFlight.set(false)
                }
            }
        } catch (_: RejectedExecutionException) {
            inFlight.set(false)
        }
    }

    private fun encode(image: Image, size: Size): ByteArray? {
        val (y, u, v) = image.planes
        val width = size.width
        val height = size.height
        val luma = y.buffer
        val blue = u.buffer
        val red = v.buffer
        val lumaStart = luma.position()
        val blueStart = blue.position()
        val redStart = red.position()
        for (row in 0 until height) {
            luma.position(lumaStart + row * y.rowStride)
            luma.get(frameBytes, row * width, width)
        }
        var position = width * height
        for (row in 0 until height / 2) {
            val redRow = redStart + row * v.rowStride
            val blueRow = blueStart + row * u.rowStride
            for (column in 0 until width / 2) {
                frameBytes[position++] = red.get(redRow + column * v.pixelStride)
                frameBytes[position++] = blue.get(blueRow + column * u.pixelStride)
            }
        }
        val frame = YuvImage(frameBytes, ImageFormat.NV21, width, height, null)
        val output = ByteArrayOutputStream(32_768)
        val bounds = Rect(0, 0, width, height)
        for (quality in intArrayOf(70, 52, 35)) {
            if (frame.compressToJpeg(bounds, quality, output) && output.size() in 1..MAX_JPEG_BYTES) {
                return output.toByteArray()
            }
            output.reset()
        }
        return null
    }

    private fun fail(message: String = "The phone camera couldn’t start.") {
        main.post { if (!closed.get()) failed(message) }
    }

    override fun close() {
        if (!closed.compareAndSet(false, true)) return
        sender.shutdownNow()
        cameraHandler.post {
            capture?.close()
            camera?.close()
            reader?.close()
            thread.quitSafely()
        }
    }

    private companion object {
        const val FRAME_INTERVAL_MS = 62L
        const val MAX_JPEG_BYTES = 120_000
    }
}
