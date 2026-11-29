package dev.paperclip.features.transfer

import android.content.ContentResolver
import android.database.ContentObserver
import android.net.Uri
import android.os.Handler
import android.os.SystemClock
import android.provider.DocumentsContract
import org.json.JSONObject

internal class TransferOutbox(
    private val resolver: ContentResolver,
    private val store: TransferStorage,
    private val main: Handler,
    requestScan: () -> Unit
) {
    private val candidates = mutableMapOf<String, Pair<String, Long>>()
    private val signatures = LinkedHashMap<String, String>()
    private var watchedFolder: Uri? = null
    private val scan = Runnable(requestScan)
    private val observer = object : ContentObserver(main) {
        override fun onChange(selfChange: Boolean) = schedule()
    }

    fun restore(data: JSONObject) {
        for (key in data.keys()) signatures[key] = data.getString(key)
    }

    fun snapshot() = JSONObject(signatures as Map<*, *>)

    fun mark(uri: Uri, signature: String) { signatures[uri.toString()] = signature }
    fun forget(uri: Uri) { signatures.remove(uri.toString()) }

    fun scan(tree: Uri?, prepare: (Uri, String) -> Boolean) {
        try {
            val outbox = tree?.let(store::outbox)
            val observed = if (tree != null && outbox != null) DocumentsContract.buildChildDocumentsUriUsingTree(
                tree, DocumentsContract.getDocumentId(outbox)
            ) else null
            if (watchedFolder != observed) {
                if (watchedFolder != null) resolver.unregisterContentObserver(observer)
                watchedFolder = null
                if (observed != null) resolver.registerContentObserver(observed, true, observer)
                watchedFolder = observed
            }
            if (tree == null || outbox == null) {
                candidates.clear()
                main.removeCallbacks(scan)
                return
            }
            val now = SystemClock.elapsedRealtime()
            val items = store.outboxFiles(tree, outbox)
            val present = items.mapTo(HashSet()) { it.uri.toString() }
            candidates.keys.retainAll(present)
            var checkAgain = false
            for (item in items) {
                val key = item.uri.toString()
                val signature = item.signature
                if (signatures[key] == signature) continue
                val seen = candidates[key]
                when {
                    seen?.first != signature -> {
                        candidates[key] = signature to now
                        checkAgain = true
                    }
                    now - seen.second < SETTLE_DELAY -> checkAgain = true
                    prepare(item.uri, signature) -> candidates.remove(key)
                }
            }
            if (checkAgain) schedule()
        } catch (error: Exception) {
            android.util.Log.w("PaperClipTransfers", "Unable to read the Send folder", error)
        }
    }

    fun schedule() {
        main.removeCallbacks(scan)
        main.postDelayed(scan, SETTLE_DELAY)
    }

    fun close() {
        main.removeCallbacks(scan)
        if (watchedFolder != null) resolver.unregisterContentObserver(observer)
    }

    private companion object {
        const val SETTLE_DELAY = 1_500L
    }
}
