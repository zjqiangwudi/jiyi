package app.jiyi.jiyi_demo

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.view.View
import android.widget.RemoteViews

open class JiyiWidgetProvider : AppWidgetProvider() {
    open val kind = "start"
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) { ids.forEach { JiyiWidgets.update(context, manager, it, kind) } }
    override fun onAppWidgetOptionsChanged(context: Context, manager: AppWidgetManager, id: Int, options: android.os.Bundle) { JiyiWidgets.update(context, manager, id, kind) }
    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        if (intent.action == JiyiWidgets.NEXT) {
            val id = intent.getIntExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, -1)
            val manager = AppWidgetManager.getInstance(context)
            val actual = manager.getAppWidgetInfo(id)?.provider
            if (actual == ComponentName(context, DiscoveryWidgetProvider::class.java)) {
                val views = RemoteViews(context.packageName, R.layout.widget_discovery).apply { setDisplayedChild(R.id.widget_flipper, JiyiWidgetStore.nextIndex(context, id)) }
                manager.partiallyUpdateAppWidget(id, views)
            }
        }
    }
}
class StartHikeWidgetProvider : JiyiWidgetProvider()
class MomentWidgetProvider : JiyiWidgetProvider() { override val kind = "moment" }
class DiscoveryWidgetProvider : JiyiWidgetProvider() { override val kind = "discovery" }

object JiyiWidgets {
    const val START = "app.jiyi.widget.START"
    const val MOMENT = "app.jiyi.widget.MOMENT"
    const val DISCOVER = "app.jiyi.widget.DISCOVER"
    const val ROUTE = "app.jiyi.widget.ROUTE"
    const val NEXT = "app.jiyi.widget.NEXT"
    private val types get() = listOf("start" to StartHikeWidgetProvider::class.java, "moment" to MomentWidgetProvider::class.java, "discovery" to DiscoveryWidgetProvider::class.java)

    fun open(context: Context, action: String, request: Int, mutable: Boolean = false): PendingIntent {
        val intent = Intent(context, WidgetEntryActivity::class.java).setAction(action)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            .setData(Uri.parse("jiyi-widget://open/$request/${action.substringAfterLast('.')}"))
        val flag = if (mutable && Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else if (mutable) 0 else PendingIntent.FLAG_IMMUTABLE
        return PendingIntent.getActivity(context, request, intent, PendingIntent.FLAG_UPDATE_CURRENT or flag)
    }

    fun refreshAll(context: Context, dataChanged: Boolean = false) {
        val manager = AppWidgetManager.getInstance(context)
        for ((kind, provider) in types) {
            val ids = manager.getAppWidgetIds(ComponentName(context, provider))
            ids.forEach { update(context, manager, it, kind) }
            if (kind == "discovery" && dataChanged && ids.isNotEmpty()) {
                @Suppress("DEPRECATION")
                manager.notifyAppWidgetViewDataChanged(ids, R.id.widget_flipper)
            }
        }
    }

    fun pin(context: Context, kind: String): Boolean {
        if (Build.VERSION.SDK_INT < 26) return false
        val provider = types.firstOrNull { it.first == kind }?.second ?: return false
        val manager = AppWidgetManager.getInstance(context)
        return manager.isRequestPinAppWidgetSupported && manager.requestPinAppWidget(ComponentName(context, provider), null, null)
    }

    fun update(context: Context, manager: AppWidgetManager, id: Int, kind: String) {
        val tracking = TrackingStore.read(context)
        val active = tracking != null && tracking.optString("status") in setOf("recording", "paused")
        val signedIn = JiyiWidgetStore.scope(context).isNotEmpty()
        val title = if (!signedIn) "登录后徒步" else if (active) "查看徒步" else "开始徒步"
        val description = if (!active) "迹忆 · 一点出发" else if (tracking?.optString("status") == "paused") "已暂停 · 点击查看" else if (!RecordingService.isRunning) "记录待检查 · 点击查看" else "正在记录 · 点击查看"
        val views = RemoteViews(context.packageName, when (kind) { "moment" -> R.layout.widget_moment; "discovery" -> R.layout.widget_discovery; else -> R.layout.widget_start })
        if (kind != "discovery") {
            if (!signedIn) { views.setTextViewText(R.id.widget_quick_title, if (kind == "moment") "登录后记一刻" else title); views.setTextViewText(R.id.widget_quick_subtitle, "点击打开迹忆并登录") }
            else if (kind == "start") { views.setTextViewText(R.id.widget_quick_title, title); views.setTextViewText(R.id.widget_quick_subtitle, description) }
            views.setOnClickPendingIntent(R.id.widget_quick_root, open(context, if (kind == "moment") MOMENT else START, id * 10 + 1))
        } else {
            views.setTextViewText(R.id.widget_start_button, title)
            views.setOnClickPendingIntent(R.id.widget_start_button, open(context, START, id * 10 + 1))
            views.setOnClickPendingIntent(R.id.widget_moment_button, open(context, MOMENT, id * 10 + 2))
            views.setOnClickPendingIntent(R.id.widget_refresh_button, open(context, DISCOVER, id * 10 + 3))
            views.setOnClickPendingIntent(R.id.widget_brand, open(context, DISCOVER, id * 10 + 4))
            views.setOnClickPendingIntent(R.id.widget_empty, open(context, DISCOVER, id * 10 + 5))
            val service = Intent(context, DiscoveryWidgetService::class.java).putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id)
                .setData(Uri.parse("jiyi-widget://feed/$id"))
            @Suppress("DEPRECATION")
            views.setRemoteAdapter(R.id.widget_flipper, service)
            views.setEmptyView(R.id.widget_flipper, R.id.widget_empty)
            views.setPendingIntentTemplate(R.id.widget_flipper, open(context, ROUTE, id * 10 + 6, true))
            val next = Intent(context, DiscoveryWidgetProvider::class.java).setAction(NEXT).putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id)
                .setData(Uri.parse("jiyi-widget://next/$id"))
            views.setOnClickPendingIntent(R.id.widget_next_button, PendingIntent.getBroadcast(context, id, next, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE))
            views.setViewVisibility(R.id.widget_next_button, if (JiyiWidgetStore.cards(context).size > 1) View.VISIBLE else View.GONE)
        }
        manager.updateAppWidget(id, views)
    }
}
