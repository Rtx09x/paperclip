package dev.paperclip

import android.annotation.SuppressLint
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.service.quicksettings.TileService
import android.widget.RemoteViews

class DeviceWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        ids.forEach { redraw(context, manager, it) }
    }

    override fun onAppWidgetOptionsChanged(context: Context, manager: AppWidgetManager, id: Int, options: Bundle) {
        redraw(context, manager, id)
    }

    companion object {
        private var lastStatus: String? = null

        fun update(context: Context, status: String) {
            if (lastStatus == status) return
            lastStatus = status
            val manager = AppWidgetManager.getInstance(context)
            val ids = manager.getAppWidgetIds(ComponentName(context, DeviceWidget::class.java))
            ids.forEach { redraw(context, manager, it) }
        }

        private fun redraw(context: Context, manager: AppWidgetManager, id: Int) {
            val options = manager.getAppWidgetOptions(id)
            val expanded = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH) >= 210 &&
                options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT) >= 120
            val layout = if (expanded) R.layout.device_widget_expanded else R.layout.device_widget
            val views = RemoteViews(context.packageName, layout)
            views.setTextViewText(R.id.widget_status, lastStatus ?: "Open companion")
            views.setOnClickPendingIntent(R.id.widget_root, openPaperClip(context, requestCode = 2))
            if (expanded) {
                views.setOnClickPendingIntent(R.id.widget_clipboard, openPaperClip(context, MainActivity.ACTION_CLIPBOARD, 3))
                views.setOnClickPendingIntent(R.id.widget_transfers, openPaperClip(context, MainActivity.ACTION_TRANSFERS, 1))
            }
            manager.updateAppWidget(id, views)
        }
    }
}

class ClipboardTile : TileService() {
    @SuppressLint("StartActivityAndCollapseDeprecated")
    @Suppress("DEPRECATION")
    override fun onClick() {
        unlockAndRun {
            if (Build.VERSION.SDK_INT >= 34) {
                startActivityAndCollapse(openPaperClip(this, MainActivity.ACTION_CLIPBOARD, 3))
            } else {
                startActivityAndCollapse(paperClipIntent(this, MainActivity.ACTION_CLIPBOARD))
            }
        }
    }
}

internal fun openPaperClip(context: Context, action: String = Intent.ACTION_MAIN, requestCode: Int = 0): PendingIntent =
    PendingIntent.getActivity(
        context, requestCode, paperClipIntent(context, action),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
    )

private fun paperClipIntent(context: Context, action: String): Intent =
    Intent(context, MainActivity::class.java).setAction(action)
        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
