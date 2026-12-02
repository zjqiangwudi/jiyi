package app.jiyi.jiyi_demo

import android.app.Activity
import android.content.Intent
import android.os.Bundle

/** Non-exported entry point: only app-created widget PendingIntents can queue actions. */
class WidgetEntryActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val destination = when (intent.action) {
            JiyiWidgets.START -> "start"; JiyiWidgets.MOMENT -> "moment"
            JiyiWidgets.DISCOVER -> "discover"; JiyiWidgets.ROUTE -> "route"; else -> null
        }
        if (destination != null) JiyiWidgetStore.queue(this, destination, intent.getStringExtra("discoveryId"))
        startActivity(Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP))
        finish()
    }
}
