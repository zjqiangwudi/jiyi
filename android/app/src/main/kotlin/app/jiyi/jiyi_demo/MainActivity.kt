package app.jiyi.jiyi_demo

import android.Manifest
import android.content.ClipData
import android.content.Intent
import android.content.pm.PackageManager
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    private val handler = Handler(Looper.getMainLooper())
    private var permissionResult: MethodChannel.Result? = null
    private var locationResult: MethodChannel.Result? = null
    private var currentListener: LocationListener? = null
    private var bestLocation: Location? = null
    private var currentTimeout: Runnable? = null
    private val locations: LocationManager by lazy { getSystemService(LOCATION_SERVICE) as LocationManager }
    private val foregroundPosition by lazy { ForegroundPosition(this) }
    private var previewRequested = false
    private var activityVisible = false

    override fun onResume() { super.onResume(); activityVisible = true; if (previewRequested) foregroundPosition.start() }
    override fun onPause() { activityVisible = false; foregroundPosition.stop(); super.onPause() }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        flutterEngine.platformViewsController.registry.registerViewFactory(
            "app.jiyi/amap", AmapViewFactory(this, flutterEngine.dartExecutor.binaryMessenger)
        )
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.jiyi/platform")
            .setMethodCallHandler { call, result -> handle(call, result) }
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "setLocationPreview" -> {
                    previewRequested = call.argument<Boolean>("enabled") == true
                    if (previewRequested && activityVisible) foregroundPosition.start() else foregroundPosition.stop()
                    result.success(null)
                }
                "locationStatus" -> result.success(foregroundPosition.snapshot())
                "clearLocalAccount" -> {
                    previewRequested = false; foregroundPosition.stop()
                    val clear: () -> Unit = {
                        val app = applicationContext
                        JiyiWidgetStore.worker.execute {
                            try {
                                TrackingStore.clear(app)
                                JiyiWidgetStore.clear(app)
                                // Explicit app-generated cache names only; never traverse links.
                                val cacheBoundary = app.cacheDir.canonicalPath + File.separator
                                fun removeCache(file: File) {
                                    if (!file.canonicalPath.startsWith(cacheBoundary)) return
                                    if (file.isDirectory) file.listFiles()?.forEach { removeCache(it) }
                                    file.delete()
                                }
                                app.cacheDir.listFiles()?.filter { it.name in setOf("shares", "gpx") || it.name.startsWith("public-poster-") || it.name.startsWith("jiyi-route-") || (it.isFile && it.extension.lowercase() in setOf("jpg", "jpeg", "png", "webp", "heic", "mp4", "mov")) }?.forEach {
                                    removeCache(it)
                                }
                                handler.post { JiyiWidgets.refreshAll(app, true); result.success(null) }
                            } catch (e: Exception) { handler.post { result.error("CLEAR_FAILED", "本机缓存暂未清理完成，请重试退出。", null) } }
                        }
                    }
                    if (RecordingService.isRunning) RecordingService.dispatch(this, RecordingService.ACTION_STOP, null) { error ->
                        if (error == null) clear() else result.error("STOP_FAILED", "请先结束徒步，再退出账号。", null)
                    } else clear()
                }
                "takeWidgetAction" -> result.success(JiyiWidgetStore.takeAction(this))
                "pinHomeWidget" -> result.success(JiyiWidgets.pin(this, call.argument<String>("kind") ?: ""))
                "refreshHomeWidgets" -> { JiyiWidgets.refreshAll(this); result.success(null) }
                "prepareWidgets" -> {
                    val scope = call.argument<String>("scope").orEmpty()
                    val app = applicationContext
                    JiyiWidgetStore.worker.execute {
                        try {
                            if (JiyiWidgetStore.scope(app) != scope) {
                                JiyiWidgetStore.save(app, mapOf("scope" to scope, "cards" to emptyList<Any>()))
                                handler.post { JiyiWidgets.refreshAll(app, true); result.success(null) }
                            } else handler.post { JiyiWidgets.refreshAll(app); result.success(null) }
                        } catch (_: Exception) { handler.post { result.error("WIDGET_UPDATE", "桌面小组件暂未更新。", null) } }
                    }
                }
                "updateWidgetSnapshot" -> {
                    val payload = call.arguments as? Map<*, *> ?: emptyMap<String, Any>()
                    val app = applicationContext
                    JiyiWidgetStore.worker.execute {
                        try {
                            JiyiWidgetStore.save(app, payload)
                            handler.post { JiyiWidgets.refreshAll(app, true); result.success(null) }
                        } catch (_: Exception) {
                            handler.post { result.error("WIDGET_UPDATE", "桌面小组件暂未更新，请稍后刷新。", null) }
                        }
                    }
                }
                "amapStatus" -> result.success(AmapConsent.status(this))
                "saveAmapKey" -> {
                    AmapConsent.saveKey(this, call.argument<String>("key").orEmpty().trim())
                    result.success(AmapConsent.status(this))
                }
                "setAmapConsent" -> {
                    AmapConsent.setAccepted(this, call.argument<Boolean>("accepted") == true)
                    result.success(null)
                }
                "ensureLocationPermission" -> ensurePermission(result)
                "currentPosition" -> currentPosition(result)
                "snapshot" -> result.success(TrackingStore.snapshot(this))
                "startRecording" -> {
                    val id = call.argument<String>("id")?.trim()
                    if (id.isNullOrEmpty()) result.error("INVALID_ID", "这次徒步没有有效编号，请重新开始。", null)
                    else if (!hasFineLocation()) result.error("PRECISE_LOCATION_REQUIRED", "记录轨迹需要精确位置，请在权限设置中开启“精确位置”。", null)
                    else if (!hasEnabledProvider()) result.error("LOCATION_OFF", "请先打开手机的定位服务。", null)
                    else {
                        val current = TrackingStore.snapshot(this)
                        if (current != null && current["status"] != "stopped" && current["id"] != id)
                            result.error("ALREADY_RECORDING", "还有一段徒步尚未结束，请先结束当前记录。", null)
                        else dispatch(RecordingService.ACTION_START, id, result)
                    }
                }
                "pauseRecording" -> dispatch(RecordingService.ACTION_PAUSE, null, result)
                "resumeRecording" -> {
                    if (!hasFineLocation()) result.error("PRECISE_LOCATION_REQUIRED", "请开启精确位置后继续记录。", null)
                    else if (!hasEnabledProvider()) result.error("LOCATION_OFF", "请打开手机定位后继续记录。", null)
                    else dispatch(RecordingService.ACTION_RESUME, null, result)
                }
                "stopRecording" -> dispatch(RecordingService.ACTION_STOP, null, result)
                "shareFile" -> {
                    val file = ownFile(call.argument<String>("path"))
                    val mime = call.argument<String>("mime") ?: "application/octet-stream"
                    val uri = FileProvider.getUriForFile(this, "$packageName.files", file)
                    val intent = Intent(Intent.ACTION_SEND).apply {
                        type = mime
                        putExtra(Intent.EXTRA_STREAM, uri)
                        putExtra(Intent.EXTRA_TEXT, call.argument<String>("text"))
                        clipData = ClipData.newUri(contentResolver, file.name, uri)
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    }
                    startActivity(Intent.createChooser(intent, "分享路线"))
                    result.success(null)
                }
                "shareText" -> {
                    startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).apply {
                        type = "text/plain"
                        putExtra(Intent.EXTRA_TEXT, call.argument<String>("text") ?: "")
                    }, "分享路线"))
                    result.success(null)
                }
                "openUrl" -> {
                    val uri = Uri.parse(call.argument<String>("url") ?: "")
                    require(uri.scheme == "https" || uri.scheme == "http") { "只支持打开网页链接。" }
                    startActivity(Intent(Intent.ACTION_VIEW, uri))
                    result.success(null)
                }
                "previewHtml" -> {
                    val file = ownFile(call.argument<String>("path"))
                    require(file.extension.lowercase() in setOf("html", "htm")) { "请选择 HTML 分享页。" }
                    startActivity(Intent(this, HtmlPreviewActivity::class.java).putExtra("path", file.absolutePath))
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        } catch (error: Exception) {
            result.error("PLATFORM_ERROR", error.message ?: "手机暂时无法完成这个操作，请稍后重试。", null)
        }
    }

    private fun dispatch(action: String, id: String?, result: MethodChannel.Result) {
        RecordingService.dispatch(this, action, id) { error ->
            if (error == null) result.success(null) else result.error("RECORDING_ERROR", error, null)
        }
    }

    private fun hasFineLocation() = checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED
    private fun hasLocation() = hasFineLocation() || checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED

    private fun ensurePermission(result: MethodChannel.Result) {
        if (permissionResult != null) {
            result.error("PERMISSION_PENDING", "请先完成手机上的权限选择。", null)
            return
        }
        val permissions = mutableListOf<String>()
        if (!hasFineLocation()) {
            permissions.add(Manifest.permission.ACCESS_FINE_LOCATION)
            permissions.add(Manifest.permission.ACCESS_COARSE_LOCATION)
        }
        if (Build.VERSION.SDK_INT >= 33 && checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED)
            permissions.add(Manifest.permission.POST_NOTIFICATIONS)
        if (permissions.isEmpty()) result.success(hasLocation())
        else {
            permissionResult = result
            requestPermissions(permissions.toTypedArray(), REQUEST_PERMISSION)
        }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQUEST_PERMISSION) {
            // Notification consent is independent from permission to locate.
            permissionResult?.success(hasLocation())
            permissionResult = null
        }
    }

    private fun hasEnabledProvider(): Boolean =
        listOf(LocationManager.GPS_PROVIDER, LocationManager.NETWORK_PROVIDER).any {
            try { locations.isProviderEnabled(it) } catch (_: Exception) { false }
        }

    private fun currentPosition(result: MethodChannel.Result) {
        if (!hasLocation()) { result.error("LOCATION_PERMISSION", "请先允许使用位置，再获取当前地点。", null); return }
        if (locationResult != null) { result.error("LOCATION_PENDING", "正在获取位置，请稍等一下。", null); return }
        val providers = listOf(LocationManager.GPS_PROVIDER, LocationManager.NETWORK_PROVIDER).filter {
            (it != LocationManager.GPS_PROVIDER || hasFineLocation()) &&
                try { locations.isProviderEnabled(it) } catch (_: Exception) { false }
        }
        if (providers.isEmpty()) { result.error("LOCATION_OFF", "请先打开手机的定位服务。", null); return }
        locationResult = result
        bestLocation = null
        val listener = object : LocationListener {
            override fun onLocationChanged(location: Location) {
                val now = System.currentTimeMillis()
                if (!TrackingStore.isValid(location) || now - location.time > 120_000 || location.time - now > 5000) return
                val previous = bestLocation
                if (previous == null || location.accuracy < previous.accuracy || location.time - previous.time > 30_000) bestLocation = location
                if (location.hasAccuracy() && location.accuracy <= 80 && System.currentTimeMillis() - location.time <= 15_000) finishPosition(location, null)
            }
            override fun onProviderEnabled(provider: String) {}
            override fun onProviderDisabled(provider: String) {}
            @Deprecated("Android legacy callback")
            override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) {}
        }
        currentListener = listener
        var requested = false
        try {
            for (provider in providers) {
                try {
                    val last = locations.getLastKnownLocation(provider)
                    if (last != null && TrackingStore.isValid(last) && System.currentTimeMillis() - last.time in 0L..120_000L)
                        if (bestLocation == null || last.accuracy < bestLocation!!.accuracy) bestLocation = last
                    locations.requestLocationUpdates(provider, 1000L, 0f, listener, Looper.getMainLooper())
                    requested = true
                } catch (_: SecurityException) { /* Another provider may still be permitted. */ }
            }
            if (!requested) { finishPosition(null, "暂时无法使用定位，请检查手机定位权限。"); return }
            val timeout = Runnable { finishPosition(bestLocation, if (bestLocation == null) "暂时没有收到定位信号，请到开阔处再试。" else null) }
            currentTimeout = timeout
            handler.postDelayed(timeout, 20_000)
        } catch (error: Exception) { finishPosition(null, error.message ?: "暂时无法获取位置。") }
    }

    private fun finishPosition(location: Location?, error: String?) {
        val result = locationResult ?: return
        locationResult = null
        currentListener?.let { try { locations.removeUpdates(it) } catch (_: Exception) {} }
        currentListener = null
        currentTimeout?.let(handler::removeCallbacks)
        currentTimeout = null
        bestLocation = null
        if (location == null || System.currentTimeMillis() - location.time > 120_000 || location.time - System.currentTimeMillis() > 5000)
            result.error("LOCATION_UNAVAILABLE", error ?: "暂时无法获取新的位置，请到开阔处再试。", null)
        else result.success(TrackingStore.sample(location, 0))
    }

    private fun ownFile(path: String?): File {
        require(!path.isNullOrBlank()) { "文件路径为空。" }
        val file = File(path).canonicalFile
        val roots = listOfNotNull(filesDir, cacheDir, getExternalFilesDir(null), externalCacheDir).map { it.canonicalFile }
        require(roots.any { file.path.startsWith(it.path + File.separator) }) { "只能分享本应用导出的文件。" }
        require(file.isFile) { "分享文件尚未生成，请重试。" }
        return file
    }

    override fun onDestroy() {
        foregroundPosition.stop()
        if (locationResult != null) finishPosition(null, "页面已关闭，请重新获取位置。")
        permissionResult?.error("ACTIVITY_CLOSED", "页面已关闭，请重新选择定位权限。", null)
        permissionResult = null
        super.onDestroy()
    }

    companion object { private const val REQUEST_PERMISSION = 4021 }
}
