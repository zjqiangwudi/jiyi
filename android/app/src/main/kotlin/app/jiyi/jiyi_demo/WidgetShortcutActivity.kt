package app.jiyi.jiyi_demo

import android.app.Activity
import android.content.Intent
import android.os.Bundle

/** Public launcher shortcuts only request a widget pin dialog, never record GPS. */
class WidgetShortcutActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val destination = when (intent.action) {
            "app.jiyi.ADD_START_WIDGET" -> "widget_start"
            "app.jiyi.ADD_MOMENT_WIDGET" -> "widget_moment"
            "app.jiyi.ADD_DISCOVERY_WIDGET" -> "widget_discovery"
            else -> null
        }
        if (destination != null) {
            JiyiWidgetStore.queue(this, destination)
            startActivity(Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP))
        }
        finish()
    }
}
