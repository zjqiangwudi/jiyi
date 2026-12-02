package app.jiyi.jiyi_demo

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.SystemClock
import android.view.View
import android.widget.RemoteViews
import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap

class RecordingService : Service(), LocationListener {
    private lateinit var locations: LocationManager
    private var state: JSONObject? = null
    private var subscribed = false
    private var recordingWakeLock: android.os.PowerManager.WakeLock? = null
    private var recoveringRecording = false
    private var metricPointCount = -1
    private var notificationDistance = 0.0

    override fun onCreate() {
        super.onCreate()
        isRunning = true
        locations = getSystemService(LOCATION_SERVICE) as LocationManager
        state = TrackingStore.read(this)
        recoveringRecording = state?.optString("status") == "recording"
        if (Build.VERSION.SDK_INT >= 26) getSystemService(NotificationManager::class.java).createNotificationChannel(
            NotificationChannel(CHANNEL, "徒步记录", NotificationManager.IMPORTANCE_LOW).apply {
                description = "徒步时显示记录状态，可暂停；打开 App 后长按结束。"
                setShowBadge(false)
            }
        )
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val token = intent?.getStringExtra("token")
        try {
            when (intent?.action) {
                ACTION_START -> start(intent.getStringExtra("id") ?: throw IllegalArgumentException("缺少徒步编号。"))
                ACTION_PAUSE -> pause()
                ACTION_RESUME -> resume()
                ACTION_STOP -> stop()
                null -> {
                    if (state?.optString("status") == "recording") {
                        // A restart begins a new segment, never connecting unobserved movement.
                        markRecoverySegment()
                        persist()
                        foreground()
                        subscribe()
                    } else if (state?.optString("status") == "paused") foreground()
                    else stopSelf()
                }
            }
            try { JiyiWidgets.refreshAll(this) } catch (_: Exception) { /* Widget rendering must never interrupt location recording. */ }
            complete(token, null)
        } catch (error: Exception) {
            unsubscribe()
            state?.takeIf { it.optString("status") != "stopped" }?.let {
                settleElapsed(it)
                it.put("status", "paused")
                it.put("warning", "记录已暂停：${error.message ?: "定位暂不可用"}")
                try { persist() } catch (_: Exception) {}
            }
            complete(token, error.message ?: "暂时无法启动徒步记录，请检查定位权限。")
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf()
        }
        return if (state?.optString("status") in listOf("recording", "paused")) START_STICKY else START_NOT_STICKY
    }

    private fun start(id: String) {
        requireLocationPermission()
        val previous = state
        if (previous != null && previous.optString("status") != "stopped") {
            require(previous.optString("id") == id) { "上一段徒步尚未结束。" }
            if (previous.optString("status") == "paused") resume() else {
                markRecoverySegment(); persist(); foreground(); subscribe()
            }
            return
        }
        val now = System.currentTimeMillis()
        state = JSONObject().put("id", id).put("status", "recording")
            .put("startedAt", TrackingStore.iso(now)).put("activeSinceMillis", now)
            .put("activeSinceElapsedMillis", SystemClock.elapsedRealtime())
            .put("accumulatedMillis", 0L).put("segment", 0).put("points", JSONArray())
            .put("warning", "正在等待定位信号。")
        recoveringRecording = false
        persist()
        foreground()
        subscribe()
    }

    private fun pause() {
        val current = state ?: return stopSelf()
        if (current.optString("status") == "stopped") return stopSelf()
        settleElapsed(current)
        current.put("status", "paused").put("warning", "")
        unsubscribe()
        persist()
        foreground()
    }

    private fun resume() {
        requireLocationPermission()
        val current = state ?: throw IllegalStateException("没有可继续的徒步记录。")
        require(current.optString("status") != "stopped") { "这段徒步已结束，请开始新的记录。" }
        if (current.optString("status") == "paused") {
            current.put("segment", current.optInt("segment", 0) + 1)
            current.put("activeSinceMillis", System.currentTimeMillis()).put("status", "recording")
            current.put("activeSinceElapsedMillis", SystemClock.elapsedRealtime())
            current.put("warning", "正在等待定位信号。")
        } else markRecoverySegment()
        persist()
        foreground()
        subscribe()
    }

    private fun stop() {
        state?.let {
            settleElapsed(it)
            it.put("status", "stopped").put("warning", "")
            persist()
        }
        unsubscribe()
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    private fun settleElapsed(current: JSONObject) {
        // Ending or pausing a recovered record must not add time while the
        // service was absent, even though this new service instance is running.
        val elapsed = if (recoveringRecording && current.optString("status") == "recording")
            TrackingStore.checkpointMillis(current)
        else TrackingStore.elapsedMillis(current)
        current.put("accumulatedMillis", elapsed)
        current.put("activeSinceMillis", System.currentTimeMillis())
        current.put("activeSinceElapsedMillis", SystemClock.elapsedRealtime())
        recoveringRecording = false
    }

    private fun persist() { state?.let { TrackingStore.write(this, it) } }

    private fun markRecoverySegment() {
        if (!recoveringRecording) return
        state?.let {
            it.put("accumulatedMillis", TrackingStore.checkpointMillis(it))
            it.put("activeSinceMillis", System.currentTimeMillis())
            it.put("activeSinceElapsedMillis", SystemClock.elapsedRealtime())
            it.put("segment", it.optInt("segment", 0) + 1)
            it.put("warning", "记录服务已恢复，已分开保存中断前后的路线。")
        }
        recoveringRecording = false
    }

    private fun requireLocationPermission() {
        check(checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED) {
            "请允许精确位置后再记录徒步。"
        }
    }

    private fun subscribe() {
        if (subscribed) return
        requireLocationPermission()
        val providers = listOf(LocationManager.GPS_PROVIDER, LocationManager.NETWORK_PROVIDER)
            .filter { locations.allProviders.contains(it) }
        check(providers.any { locations.isProviderEnabled(it) }) { "定位服务已关闭，请打开手机定位。" }
        // Listen to disabled providers too, so enabling GPS mid-walk starts
        // precise fixes without requiring a manual pause/resume.
        for (provider in providers) locations.requestLocationUpdates(provider, 3000L, 0f, this, Looper.getMainLooper())
        if (recordingWakeLock?.isHeld != true) {
            recordingWakeLock = (getSystemService(POWER_SERVICE) as android.os.PowerManager).newWakeLock(android.os.PowerManager.PARTIAL_WAKE_LOCK, "jiyi:recording").apply { setReferenceCounted(false); acquire(6 * 60 * 60 * 1000L) }
        }
        subscribed = true
    }

    private fun unsubscribe() {
        if (::locations.isInitialized) try { locations.removeUpdates(this) } catch (_: Exception) {}
        recordingWakeLock?.let { if (it.isHeld) it.release() }; recordingWakeLock = null
        subscribed = false
    }

    override fun onLocationChanged(location: Location) {
        val current = state ?: return
        if (current.optString("status") != "recording" || !TrackingStore.isValid(location)) return
        val now = System.currentTimeMillis()
        if (now - location.time > 30_000 || location.time - now > 5000 || !location.hasAccuracy() || location.accuracy > 100f) {
            current.put("warning", "定位精度较低，正在等待更准确的信号。")
            persist(); updateNotification(); return
        }
        val points = current.optJSONArray("points") ?: JSONArray().also { current.put("points", it) }
        var segment = current.optInt("segment", 0)
        val last = points.optJSONObject(points.length() - 1)
        val lastTime = current.optLong("lastPointTime", 0L)
        if (lastTime > 0 && location.time <= lastTime) return
        if (last != null && last.optInt("segment", 0) == segment && location.time - lastTime > 180_000L) {
            // Keep a signal-loss gap separate in both the map and the stats.
            segment++
            current.put("segment", segment)
        }
        if (last != null && last.optInt("segment", 0) == segment) {
            val distance = FloatArray(1)
            Location.distanceBetween(last.getDouble("latitude"), last.getDouble("longitude"), location.latitude, location.longitude, distance)
            val seconds = (location.time - lastTime) / 1000.0
            if (seconds > 0 && distance[0] / seconds > 15.0) {
                current.put("warning", "检测到定位跳动，已跳过这个点。")
                persist(); updateNotification(); return
            }
        }
        points.put(JSONObject(TrackingStore.sample(location, segment)))
        current.put("lastPointTime", location.time).put("warning", "")
        persist()
        updateNotification()
    }

    override fun onProviderEnabled(provider: String) {
        if (state?.optString("status") == "recording") {
            state?.put("warning", "定位已开启，正在等待信号。")
            persist(); updateNotification()
        }
    }

    override fun onProviderDisabled(provider: String) {
        if (state?.optString("status") != "recording") return
        state?.put("warning", "定位服务变化，请确认手机定位保持开启。")
        persist(); updateNotification()
    }

    @Deprecated("Android legacy callback")
    override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) {}

    private fun notification(): Notification {
        val current = state
        val paused = current?.optString("status") == "paused"
        val open = PendingIntent.getActivity(this, 1, Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        fun serviceAction(action: String, code: Int): PendingIntent = PendingIntent.getService(
            this, code, Intent(this, RecordingService::class.java).setAction(action),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val builder = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, CHANNEL) else Notification.Builder(this)
        val warning = current?.optString("warning", "") ?: ""
        val pointCount = current?.optJSONArray("points")?.length() ?: 0
        if (pointCount != metricPointCount) {
            val points = current?.optJSONArray("points") ?: JSONArray()
            val parser = java.text.SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", java.util.Locale.US).apply { timeZone = java.util.TimeZone.getTimeZone("UTC") }
            notificationDistance = HikeMetrics.distance((0 until points.length()).mapNotNull { i ->
                val p = points.optJSONObject(i) ?: return@mapNotNull null
                val time = try { parser.parse(p.optString("timestamp"))?.time } catch (_: Exception) { null } ?: return@mapNotNull null
                TrackFix(p.optDouble("latitude", Double.NaN), p.optDouble("longitude", Double.NaN), time, p.optInt("segment", 0), if (p.isNull("accuracy")) null else p.optDouble("accuracy"))
            })
            metricPointCount = pointCount
        }
        val elapsed = current?.let { if (recoveringRecording) TrackingStore.checkpointMillis(it) else TrackingStore.elapsedMillis(it) } ?: 0L
        val distance = "已走 %.2f km".format(java.util.Locale.US, notificationDistance / 1000)
        val status = (if (paused) "徒步已暂停" else "正在记录徒步") + if (warning.isNotBlank()) " · $warning" else " · 点此查看路线"
        val content = RemoteViews(packageName, R.layout.recording_notification).apply {
            setTextViewText(R.id.notification_distance, distance)
            setTextViewText(R.id.notification_status, status)
            setChronometer(R.id.notification_clock, SystemClock.elapsedRealtime() - elapsed, "用时 %s", !paused)
            setViewVisibility(R.id.notification_clock, if (paused) View.GONE else View.VISIBLE)
            setViewVisibility(R.id.notification_paused_time, if (paused) View.VISIBLE else View.GONE)
            setTextViewText(R.id.notification_paused_time, "用时 " + HikeMetrics.clock(elapsed / 1000))
        }
        builder.setSmallIcon(R.drawable.ic_walk_notification)
            .setContentTitle(if (paused) "迹忆 · 徒步已暂停" else "迹忆 · 正在记录徒步")
            .setContentText("$distance · 用时 ${HikeMetrics.clock(elapsed / 1000)} · $status")
            .setCustomContentView(content).setCustomBigContentView(content)
            .setStyle(Notification.DecoratedCustomViewStyle()).setShowWhen(false)
            .setContentIntent(open).setOngoing(true).setOnlyAlertOnce(true)
            .setCategory(Notification.CATEGORY_SERVICE).setVisibility(Notification.VISIBILITY_PRIVATE)
            .addAction(Notification.Action.Builder(null, if (paused) "继续" else "暂停", serviceAction(if (paused) ACTION_RESUME else ACTION_PAUSE, 2)).build())
            // Ending must always pass through the app's hold/confirmation control.
            // A notification tap only brings that screen forward.
            .addAction(Notification.Action.Builder(null, "打开 App 结束", open).build())
        return builder.build()
    }

    private fun foreground() {
        if (Build.VERSION.SDK_INT >= 29) startForeground(NOTIFICATION_ID, notification(), ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION)
        else startForeground(NOTIFICATION_ID, notification())
    }

    private fun updateNotification() {
        getSystemService(NotificationManager::class.java).notify(NOTIFICATION_ID, notification())
    }

    override fun onDestroy() { isRunning = false; unsubscribe(); super.onDestroy() }
    override fun onBind(intent: Intent?): IBinder? = null

    companion object {
        const val ACTION_START = "app.jiyi.START_RECORDING"
        const val ACTION_PAUSE = "app.jiyi.PAUSE_RECORDING"
        const val ACTION_RESUME = "app.jiyi.RESUME_RECORDING"
        const val ACTION_STOP = "app.jiyi.STOP_RECORDING"
        private const val CHANNEL = "jiyi_walk_recording"
        private const val NOTIFICATION_ID = 1841
        @Volatile var isRunning = false
            private set
        private val callbacks = ConcurrentHashMap<String, (String?) -> Unit>()
        private val handler = Handler(Looper.getMainLooper())

        fun dispatch(context: Context, action: String, id: String?, callback: (String?) -> Unit) {
            val token = UUID.randomUUID().toString()
            callbacks[token] = callback
            val intent = Intent(context, RecordingService::class.java).setAction(action).putExtra("token", token)
            if (id != null) intent.putExtra("id", id)
            try {
                if (Build.VERSION.SDK_INT >= 26 && (action == ACTION_START || action == ACTION_RESUME)) context.startForegroundService(intent)
                else context.startService(intent)
                handler.postDelayed({ complete(token, "记录服务没有及时响应，请重试。") }, 12_000)
            } catch (error: Exception) { complete(token, error.message ?: "暂时无法启动记录服务。") }
        }

        private fun complete(token: String?, error: String?) {
            if (token != null) callbacks.remove(token)?.invoke(error)
        }
    }
}
