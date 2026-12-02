package app.jiyi.jiyi_demo

import android.content.Context
import android.content.Intent
import android.widget.RemoteViews
import android.widget.RemoteViewsService
import org.json.JSONObject
import java.nio.ByteBuffer
import java.security.MessageDigest

class DiscoveryWidgetService : RemoteViewsService() {
    override fun onGetViewFactory(intent: Intent): RemoteViewsFactory = Cards(applicationContext)
    private class Cards(val context: Context) : RemoteViewsFactory {
        private var cards = emptyList<JSONObject>()
        private var scope = ""
        private fun load() { scope = JiyiWidgetStore.scope(context); cards = JiyiWidgetStore.cards(context) }
        override fun onCreate() { load() }
        override fun onDataSetChanged() { load() }
        override fun onDestroy() { cards = emptyList() }
        override fun getCount() = cards.size
        override fun getViewTypeCount() = 1
        override fun getLoadingView(): RemoteViews? = null
        override fun hasStableIds() = true
        override fun getItemId(position: Int): Long = cards.getOrNull(position)?.let {
            ByteBuffer.wrap(MessageDigest.getInstance("SHA-256").digest(it.optString("id").toByteArray())).long
        } ?: 0L
        override fun getViewAt(position: Int): RemoteViews? {
            val card = cards.getOrNull(position) ?: return null
            // After signing out or switching accounts, a stale factory must not reveal old cards.
            if (JiyiWidgetStore.scope(context) != scope || JiyiWidgetStore.cards(context).none { it.optString("id") == card.optString("id") }) return null
            return RemoteViews(context.packageName, R.layout.widget_discovery_item).apply {
                setTextViewText(R.id.widget_card_title, card.optString("title"))
                setTextViewText(R.id.widget_card_summary, card.optString("summary"))
                setTextViewText(R.id.widget_card_author, card.optString("author"))
                val photo = JiyiWidgetStore.thumbnail(context, card)
                if (photo != null) setImageViewBitmap(R.id.widget_card_photo, photo)
                else setImageViewResource(R.id.widget_card_photo, R.drawable.widget_photo_placeholder)
                setOnClickFillInIntent(R.id.widget_card_root, Intent().putExtra("discoveryId", card.optString("id")))
            }
        }
    }
}
