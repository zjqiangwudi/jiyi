package app.jiyi.jiyi_demo

import android.content.Context
import android.location.Location
import android.os.Build
import android.os.SystemClock
import android.util.AtomicFile
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone

internal object TrackingStore {
    @Synchronized fun clear(context: Context) { file(context).delete() }
    private fun file(context: Context) = AtomicFile(File(context.filesDir, "tracking-state.json"))
    @Synchronized fun read(context: Context): JSONObject? = try {
        file(context).openRead().bufferedReader(Charsets.UTF_8).use { JSONObject(it.readText()) }
    } catch (_: Exception) { null }

    @Synchronized fun write(context: Context, state: JSONObject) {
        // A durable liveness checkpoint is the last duration we can trust if
        // Android later terminates the service without an onDestroy callback.
        state.put("lastKnownElapsedMillis", elapsedMillis(state))
        val atomic = file(context)
        val stream = atomic.startWrite()
        try {
            stream.write(state.toString().toByteArray(Charsets.UTF_8))
            atomic.finishWrite(stream)
        } catch (error: Exception) { atomic.failWrite(stream); throw error }
    }

    fun elapsedMillis(state: JSONObject): Long {
        val accumulated = state.optLong("accumulatedMillis", 0L)
        val uptime = SystemClock.elapsedRealtime()
        val since = state.optLong("activeSinceElapsedMillis", uptime)
        // Elapsed realtime is immune to manual clock changes. A device reboot
        // resets uptime; time while the device was off is not hiking time.
        val active = if (state.optString("status") == "recording" && uptime >= since) uptime - since else 0L
        return accumulated + active
    }

    fun checkpointMillis(state: JSONObject): Long =
        state.optLong("lastKnownElapsedMillis", state.optLong("accumulatedMillis", 0L)).coerceAtLeast(0L)

    fun snapshot(context: Context): Map<String, Any?>? {
        val state = read(context) ?: return null
        val elapsed = if (state.optString("status") == "recording" && !RecordingService.isRunning)
            checkpointMillis(state)
        else elapsedMillis(state)
        return mutableMapOf<String, Any?>(
            "id" to state.optString("id"), "status" to state.optString("status", "stopped"),
            "startedAt" to state.optString("startedAt"), "elapsedSeconds" to elapsed / 1000L,
            "segment" to state.optInt("segment", 0), "points" to jsonList(state.optJSONArray("points") ?: JSONArray()),
            "warning" to state.optString("warning", ""), "serviceRunning" to RecordingService.isRunning
        )
    }

    fun isValid(location: Location) = location.latitude.isFinite() && location.longitude.isFinite() &&
        location.latitude in -90.0..90.0 && location.longitude in -180.0..180.0 &&
        location.time > 0 && (!location.hasAccuracy() || (location.accuracy.isFinite() && location.accuracy >= 0))

    fun iso(time: Long) = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", Locale.US).apply {
        timeZone = TimeZone.getTimeZone("UTC")
    }.format(Date(time))

    fun sample(location: Location, segment: Int): Map<String, Any?> = linkedMapOf(
        "latitude" to location.latitude, "longitude" to location.longitude,
        "altitude" to if (location.hasAltitude() && location.altitude.isFinite()) location.altitude else null,
        "accuracy" to if (location.hasAccuracy()) location.accuracy.toDouble() else null,
        "altitudeAccuracy" to if (Build.VERSION.SDK_INT >= 26 && location.hasVerticalAccuracy() && location.verticalAccuracyMeters.isFinite() && location.verticalAccuracyMeters >= 0f) location.verticalAccuracyMeters.toDouble() else null,
        "timestamp" to iso(location.time), "provider" to (location.provider ?: "device"), "segment" to segment
    )

    private fun jsonList(array: JSONArray): List<Map<String, Any?>> = (0 until array.length()).mapNotNull { index ->
        val value = array.optJSONObject(index) ?: return@mapNotNull null
        value.keys().asSequence().associateWith { key -> value.opt(key).let { if (it == JSONObject.NULL) null else it } }
    }
}
