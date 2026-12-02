package dev.paperclip

import android.Manifest
import android.app.Activity
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.os.Bundle
import android.os.IBinder
import android.view.Gravity
import android.view.Surface
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.Toast
import com.google.android.material.R as MaterialR
import com.google.android.material.button.MaterialButton
import com.google.android.material.color.DynamicColors
import com.google.android.material.dialog.MaterialAlertDialogBuilder
import com.google.android.material.textview.MaterialTextView
import dev.paperclip.features.PhoneWebcam
import dev.paperclip.features.WebcamCapture

/** The phone shows explicit approval and a visible Stop control while its camera is on. */
class WebcamActivity : Activity() {
    private var webcam: PhoneWebcam? = null
    private var camera: WebcamCapture? = null
    private var bound = false
    private var visible = false
    private var approvalShown = false
    private var approved = false
    private lateinit var requestID: String
    private lateinit var title: MaterialTextView
    private lateinit var detail: MaterialTextView
    @Volatile private var displayRotation = Surface.ROTATION_0

    private val connection = object : ServiceConnection {
        override fun onServiceConnected(name: ComponentName, binder: IBinder) {
            webcam = (binder as? PaperClipService.LocalBinder)?.service?.features?.webcam
            showApproval()
        }

        override fun onServiceDisconnected(name: ComponentName) = finish()
    }

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        val id = intent.getStringExtra(EXTRA_REQUEST_ID)
        if (id == null) {
            finish()
            return
        }
        requestID = id
        DynamicColors.applyToActivityIfAvailable(this)
        showStatus()
    }

    override fun onStart() {
        super.onStart()
        if (!::requestID.isInitialized || isFinishing) return
        visible = true
        displayRotation = window.decorView.display?.rotation ?: Surface.ROTATION_0
        bound = bindService(Intent(this, PaperClipService::class.java), connection, 0)
        if (!bound) finish()
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        displayRotation = window.decorView.display?.rotation ?: Surface.ROTATION_0
    }

    override fun onStop() {
        visible = false
        closeCapture()
        if (::requestID.isInitialized) webcam?.finish(requestID)
        webcam = null
        if (bound) {
            unbindService(connection)
            bound = false
        }
        if (::requestID.isInitialized) finish()
        super.onStop()
    }

    @Suppress("DEPRECATION")
    private fun showStatus() {
        title = MaterialTextView(this).apply {
            setTextAppearance(MaterialR.style.TextAppearance_Material3_HeadlineSmall)
            text = "Phone camera"
            gravity = Gravity.CENTER
        }
        detail = MaterialTextView(this).apply {
            setTextAppearance(MaterialR.style.TextAppearance_Material3_BodyMedium)
            text = "Ready to share with your paired Mac."
            gravity = Gravity.CENTER
            setPadding(0, dp(8), 0, dp(20))
        }
        val stop = MaterialButton(this).apply {
            text = "Stop sharing"
            setOnClickListener { finish() }
        }
        val controls = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            setPadding(dp(24), dp(24), dp(24), dp(24))
            addView(title)
            addView(detail)
            addView(stop, LinearLayout.LayoutParams(-2, -2))
        }
        setContentView(FrameLayout(this).apply {
            addView(controls, FrameLayout.LayoutParams(-1, -2, Gravity.CENTER))
        })
    }

    private fun showApproval() {
        if (!visible || approvalShown || isFinishing) return
        if (webcam?.present(requestID) {
                closeCapture()
                finish()
            } != true) {
            Toast.makeText(this, "This camera request expired.", Toast.LENGTH_SHORT).show()
            finish()
            return
        }
        approvalShown = true
        MaterialAlertDialogBuilder(this)
            .setTitle("Share your phone camera?")
            .setMessage("Your paired Mac can see live video while this screen stays open.")
            .setNegativeButton("Cancel") { _, _ -> finish() }
            .setPositiveButton("Start camera") { _, _ ->
                if (checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) {
                    beginCapture()
                } else {
                    requestPermissions(arrayOf(Manifest.permission.CAMERA), CAMERA_PERMISSION)
                }
            }
            .setOnCancelListener { finish() }
            .show()
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<String>, results: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, results)
        if (requestCode != CAMERA_PERMISSION) return
        if (results.firstOrNull() == PackageManager.PERMISSION_GRANTED) beginCapture()
        else fail("Allow camera access on your phone to share video.")
    }

    private fun beginCapture() {
        val owner = webcam ?: return finish()
        if (!visible || approved || !owner.approve(requestID)) return finish()
        approved = true
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        detail.text = "Starting camera…"
        camera = WebcamCapture(
            applicationContext,
            rotation = { displayRotation },
            send = { jpeg, rotation -> owner.frame(requestID, jpeg, rotation) },
            ready = {
                detail.text = "Sharing live video with your paired Mac."
                owner.streaming(requestID)
            },
            failed = ::fail,
        ).also { it.start() }
    }

    private fun closeCapture() {
        camera?.close()
        camera = null
        window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
    }

    private fun fail(message: String) {
        webcam?.finish(requestID, message)
        Toast.makeText(this, message, Toast.LENGTH_SHORT).show()
        finish()
    }

    private fun dp(value: Int) = (value * resources.displayMetrics.density).toInt()

    companion object {
        const val EXTRA_REQUEST_ID = "webcam_request_id"
        private const val CAMERA_PERMISSION = 1
    }
}
