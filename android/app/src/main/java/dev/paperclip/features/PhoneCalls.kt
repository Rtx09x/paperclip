package dev.paperclip.features

import android.Manifest
import android.app.Notification
import android.app.Person
import android.content.Context
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.service.notification.StatusBarNotification
import android.telecom.TelecomManager
import android.telephony.PhoneStateListener
import android.telephony.TelephonyCallback
import android.telephony.TelephonyManager
import androidx.annotation.RequiresApi
import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID
import java.util.concurrent.Executor

/** Call audio stays on the phone. Telecom may reject controls for a specific call or handset. */
@Suppress("DEPRECATION")
internal class PhoneCalls(private val context: Context, private val send: (JSONObject) -> Boolean) {
    private val telecom get() = context.getSystemService(TelecomManager::class.java)
    private var unregister: (() -> Unit)? = null
    val isObserving: Boolean get() = unregister != null
    private var current: ObservedCall? = null

    val isSupported: Boolean get() = context.packageManager.hasSystemFeature(PackageManager.FEATURE_TELEPHONY) &&
        (Build.VERSION.SDK_INT < 33 || context.packageManager.hasSystemFeature(PackageManager.FEATURE_TELEPHONY_CALLING))

    val hasStateAccess: Boolean get() = isSupported &&
        context.checkSelfPermission(Manifest.permission.READ_PHONE_STATE) == PackageManager.PERMISSION_GRANTED

    val hasAnswerAccess: Boolean get() =
        context.checkSelfPermission(Manifest.permission.ANSWER_PHONE_CALLS) == PackageManager.PERMISSION_GRANTED

    fun start() {
        if (isObserving || !hasStateAccess) return
        val manager = context.getSystemService(TelephonyManager::class.java) ?: return
        val settings = runCatching {
            if (Build.VERSION.SDK_INT >= 31) {
                ModernCallObservation(manager, context.mainExecutor, ::stateChanged).register()
            } else {
                val listener = object : PhoneStateListener() {
                    override fun onCallStateChanged(state: Int, phoneNumber: String?) = stateChanged(state)
                }
                manager.listen(listener, PhoneStateListener.LISTEN_CALL_STATE)
                val cancel = { manager.listen(listener, PhoneStateListener.LISTEN_NONE) }
                cancel
            }
        }.getOrNull() ?: return
        unregister = settings
        PaperClipNotificationListener.onCallPosted = ::onDialerNotification
    }

    fun stop(notifyPeer: Boolean = false) {
        val cancel = unregister ?: return
        unregister = null
        runCatching { cancel() }
        PaperClipNotificationListener.onCallPosted = null
        if (notifyPeer) current?.let(::ended)
        current = null
    }

    fun owns(id: String): Boolean = current?.id == id

    private fun hasManagedCall(): Boolean =
        try { telecom?.isInManagedCall == true } catch (_: SecurityException) { false }

    fun replay(preferredID: String? = null): Boolean {
        val call = current ?: return false
        if (!hasManagedCall() || (preferredID != null && call.id != preferredID)) return false
        publish(call)
        return true
    }

    fun command(input: JSONObject): Boolean {
        val call = current?.takeIf { it.id == input.optString("id") } ?: return false
        val action = input.optString("action")
        if (!isObserving || action !in actions(call)) return false
        if (context.checkSelfPermission(Manifest.permission.READ_PHONE_STATE) != PackageManager.PERMISSION_GRANTED) return false
        if (context.checkSelfPermission(Manifest.permission.ANSWER_PHONE_CALLS) != PackageManager.PERMISSION_GRANTED) return false
        return try {
            val manager = telecom ?: return false
            if (!manager.isInManagedCall) return false
            val phone = context.getSystemService(TelephonyManager::class.java) ?: return false
            val actualState = if (Build.VERSION.SDK_INT >= 31) phone.callStateForSubscription else phone.callState
            if (actualState != call.state) return false
            when (action) {
                "answer" -> {
                    manager.acceptRingingCall()
                    true
                }
                "decline", "end" -> manager.endCall()
                else -> false
            }
        } catch (_: SecurityException) {
            false
        } catch (_: UnsupportedOperationException) {
            false
        }
    }

    private fun stateChanged(state: Int) {
        if (!isObserving) return
        val previous = current
        // Some phones report app-owned Telecom calls to the telephony observer as well.
        // Only a managed call can be controlled by this handler.
        if (state != TelephonyManager.CALL_STATE_IDLE && !hasManagedCall()) {
            current = null
            previous?.let(::ended)
            return
        }
        when (state) {
            TelephonyManager.CALL_STATE_IDLE -> {
                previous?.let(::ended)
                current = null
            }
            TelephonyManager.CALL_STATE_RINGING -> {
                if (previous?.state == state) return
                previous?.let(::ended)
                val incoming = ObservedCall(UUID.randomUUID().toString(), state, System.currentTimeMillis())
                current = incoming
                findDialerNotification()?.let(::onDialerNotification)
                if (current === incoming) publish(incoming)
            }
            TelephonyManager.CALL_STATE_OFFHOOK -> {
                if (previous?.state == state) return
                current = (previous?.copy(state = state, startedAt = System.currentTimeMillis())
                    ?: ObservedCall(UUID.randomUUID().toString(), state, System.currentTimeMillis())).also(::publish)
                if (current?.name == null) findDialerNotification()?.let(::onDialerNotification)
            }
        }
    }

    private fun findDialerNotification(): StatusBarNotification? {
        val listener = PaperClipNotificationListener.current ?: return null
        return runCatching { listener.activeNotifications?.filter(::isDialerCall)?.maxByOrNull { it.postTime } }.getOrNull()
    }

    private fun isDialerCall(item: StatusBarNotification): Boolean =
        (item.packageName == telecom?.defaultDialerPackage || item.packageName == "com.samsung.android.incallui") &&
            item.notification.category == Notification.CATEGORY_CALL &&
            item.notification.visibility != Notification.VISIBILITY_SECRET

    private fun onDialerNotification(item: StatusBarNotification) {
        if (!isDialerCall(item) || !hasManagedCall()) return
        if (current == null) {
            val phone = context.getSystemService(TelephonyManager::class.java) ?: return
            val state = try {
                if (Build.VERSION.SDK_INT >= 31) phone.callStateForSubscription else phone.callState
            } catch (_: SecurityException) { return }
            if (state != TelephonyManager.CALL_STATE_RINGING && state != TelephonyManager.CALL_STATE_OFFHOOK) return
            current = ObservedCall(UUID.randomUUID().toString(), state, System.currentTimeMillis())
        }
        val call = current ?: return
        if (item.postTime < call.seenAt - 4000) return
        val details = item.notification.extras
        val person = if (Build.VERSION.SDK_INT >= 33) details.getParcelable(Notification.EXTRA_CALL_PERSON, Person::class.java)
            else details.getParcelable<Person>("android.callPerson")
        val name = (person?.name?.takeIf { it.isNotBlank() } ?: details.getCharSequence(Notification.EXTRA_TITLE))?.toString()?.take(200)
        val uri = person?.uri?.let(Uri::parse)
        val number = uri?.takeIf { it.scheme == "tel" }?.schemeSpecificPart?.take(80)
        if (name == null && number == null) return
        val identified = call.copy(photo = callerPhoto(context, person, item.notification) ?: call.photo, name = name ?: call.name, number = number ?: call.number)
        if (identified == call) return
        current = identified
        publish(identified)
    }

    private fun ended(call: ObservedCall) {
        send(message("callState").put("id", call.id).put("state", "ended").put("actions", JSONArray()))
    }

    private fun publish(call: ObservedCall) {
        val state = if (call.state == TelephonyManager.CALL_STATE_RINGING) "ringing" else "active"
        send(message("callState").put("id", call.id).put("state", state)
            .put("photo", call.photo).put("name", call.name).put("number", call.number).put("startedAt", call.startedAt)
            .put("actions", JSONArray(actions(call))))
    }

    private fun actions(call: ObservedCall): Set<String> = buildSet {
        if (call.state == TelephonyManager.CALL_STATE_RINGING) {
            if (hasAnswerAccess) {
                add("answer")
                add("decline")
            }
        } else if (call.state == TelephonyManager.CALL_STATE_OFFHOOK && hasAnswerAccess) {
            add("end")
        }
    }

    private data class ObservedCall(
        val id: String,
        val state: Int,
        val seenAt: Long,
        val name: String? = null,
        val number: String? = null,
        val photo: String? = null,
        val startedAt: Long? = null,
    )
}

@RequiresApi(31)
private class ModernCallObservation(
    private val manager: TelephonyManager,
    private val executor: Executor,
    private val changed: (Int) -> Unit,
) : TelephonyCallback(), TelephonyCallback.CallStateListener {
    fun register(): () -> Unit {
        manager.registerTelephonyCallback(executor, this)
        return { manager.unregisterTelephonyCallback(this) }
    }

    override fun onCallStateChanged(state: Int) = changed(state)
}
