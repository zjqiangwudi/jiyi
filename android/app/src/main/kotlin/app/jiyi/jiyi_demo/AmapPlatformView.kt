package app.jiyi.jiyi_demo

import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.view.Surface
import android.app.Activity
import android.app.Application
import android.content.ComponentCallbacks2
import android.content.Context
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.graphics.*
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.View
import android.widget.FrameLayout
import android.widget.TextView
import androidx.exifinterface.media.ExifInterface
import com.amap.api.maps.AMap
import com.amap.api.maps.CameraUpdateFactory
import com.amap.api.maps.CoordinateConverter
import com.amap.api.maps.MapView
import com.amap.api.maps.MapsInitializer
import com.amap.api.maps.model.*
import io.flutter.FlutterInjector
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import kotlin.math.max
import kotlin.math.min

/** Reading configuration or consent must not initialize any AMap SDK class. */
internal object AmapConsent {
    private fun preferences(context: Context) = context.getSharedPreferences("amap_privacy", Context.MODE_PRIVATE)
    fun accepted(context: Context) = preferences(context).getBoolean("accepted", false)
    fun setAccepted(context: Context, accepted: Boolean) {
        check(preferences(context).edit().putBoolean("accepted", accepted).commit()) { "地图选择未保存，请重试。" }
    }
    fun configured(context: Context): Boolean {
        return key(context).isNotBlank()
    }
    fun key(context: Context): String {
        val saved = preferences(context).getString("android_key", null)
        if (saved != null) return saved
        val info = context.packageManager.getApplicationInfo(context.packageName, PackageManager.GET_META_DATA)
        return info.metaData?.getString("com.amap.api.v2.apikey").orEmpty()
    }
    fun saveKey(context: Context, key: String) {
        require(key.matches(Regex("[a-fA-F0-9]{32}"))) { "请填写 32 位 Android 地图 Key。" }
        check(preferences(context).edit().putString("android_key", key).commit()) { "Key 未保存，请重试。" }
    }
    fun status(context: Context): Map<String, Any> {
        val key = key(context)
        @Suppress("DEPRECATION")
        val signatures = context.packageManager.getPackageInfo(context.packageName, PackageManager.GET_SIGNATURES).signatures
        val fingerprint = signatures?.firstOrNull()?.let { signature ->
            java.security.MessageDigest.getInstance("SHA-1").digest(signature.toByteArray()).joinToString(":") { "%02X".format(it.toInt() and 0xff) }
        }.orEmpty()
        return mapOf("configured" to configured(context), "accepted" to accepted(context),
            "maskedKey" to if (key.length >= 9) key.take(3) + "***" + key.takeLast(3) else "",
            "packageName" to context.packageName, "sha1" to fingerprint)
    }
}

internal class AmapViewFactory(
    private val activity: Activity,
    private val messenger: BinaryMessenger
) : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView {
        // Defense in depth: Flutter cannot accidentally construct the SDK before consent.
        if (!AmapConsent.accepted(activity) || !AmapConsent.configured(activity)) {
            return object : PlatformView {
                private val view = TextView(context).apply { text = "请先选择是否启用高德地图。" }
                override fun getView(): View = view
                override fun dispose() {}
            }
        }
        return AmapPlatformView(activity, context, messenger, viewId, args as? Map<*, *> ?: emptyMap<Any, Any>())
    }
}

internal class AmapPlatformView(
    private val activity: Activity,
    context: Context,
    messenger: BinaryMessenger,
    viewId: Int,
    initial: Map<*, *>
) : PlatformView, SensorEventListener, Application.ActivityLifecycleCallbacks, ComponentCallbacks2 {
    private val root = PhotoScrubFrame(context)
    private val channel = MethodChannel(messenger, "app.jiyi/amap/$viewId")
    private val handler = Handler(Looper.getMainLooper())
    private var mapView: MapView? = null
    private var map: AMap? = null
    private var loaded = false
    private var disposed = false
    private var resumed = false
    private var registered = false
    private var pendingFit = true
    private var pendingLocation: LatLng? = null
    private var payload: Map<*, *> = initial
    private var routeSource: List<*> = emptyList<Any>()
    private var referenceSource: List<*> = emptyList<Any>()
    private var stopsSource: List<*> = emptyList<Any>()
    private var selectedId: String? = null
    private var showPhotos = true
    private var focusedStopId: String? = null
    private var scrubStart = -1
    private val polylines = mutableListOf<Polyline>()
    private val referenceLines = mutableListOf<Polyline>()
    private val referenceMarkers = mutableListOf<Marker>()
    private val endpoints = mutableListOf<Marker>()
    private val stops = mutableListOf<Marker>()
    private var currentMarker: Marker? = null
    private val sensors = context.getSystemService(Context.SENSOR_SERVICE) as SensorManager
    private val rotationSensor = sensors.getDefaultSensor(Sensor.TYPE_ROTATION_VECTOR)
    private var heading: Float? = null
    private var lastHeadingUpdate = 0L
    private fun directionIcon(): BitmapDescriptor {
        val size = dp(48)
        val bitmap = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        paint.color = Color.argb(70, 55, 125, 225)
        canvas.drawArc(0f, 0f, size.toFloat(), size.toFloat(), 235f, 70f, true, paint)
        paint.color = Color.WHITE
        canvas.drawCircle(size / 2f, size / 2f, dp(9).toFloat(), paint)
        paint.color = Color.rgb(55, 125, 225)
        canvas.drawCircle(size / 2f, size / 2f, dp(6).toFloat(), paint)
        return BitmapDescriptorFactory.fromBitmap(bitmap)
    }
    override fun onSensorChanged(event: SensorEvent) {
        if (disposed || event.sensor.type != Sensor.TYPE_ROTATION_VECTOR || event.accuracy == SensorManager.SENSOR_STATUS_UNRELIABLE) return
        val now = android.os.SystemClock.elapsedRealtime()
        if (now - lastHeadingUpdate < 120) return
        lastHeadingUpdate = now
        val matrix = FloatArray(9); val mapped = FloatArray(9); val values = FloatArray(3)
        SensorManager.getRotationMatrixFromVector(matrix, event.values)
        val rotation = activity.windowManager.defaultDisplay.rotation
        val x = when(rotation) { Surface.ROTATION_90 -> SensorManager.AXIS_Y; Surface.ROTATION_180 -> SensorManager.AXIS_MINUS_X; Surface.ROTATION_270 -> SensorManager.AXIS_MINUS_Y; else -> SensorManager.AXIS_X }
        val y = when(rotation) { Surface.ROTATION_90 -> SensorManager.AXIS_MINUS_X; Surface.ROTATION_180 -> SensorManager.AXIS_MINUS_Y; Surface.ROTATION_270 -> SensorManager.AXIS_X; else -> SensorManager.AXIS_Y }
        SensorManager.remapCoordinateSystem(matrix, x, y, mapped)
        SensorManager.getOrientation(mapped, values)
        heading = ((Math.toDegrees(values[0].toDouble()) + 360.0) % 360.0).toFloat()
        currentMarker?.rotateAngle = (360f - heading!!) % 360f
    }
    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {}

    private var routePoints = emptyList<LatLng>()
    private var referencePoints = emptyList<LatLng>()
    private var stopPoints = emptyList<LatLng>()
    private val converted = LinkedHashMap<Pair<Double, Double>, LatLng>()
    private val icons = android.util.LruCache<String, BitmapDescriptor>(80)
    private val density = context.resources.displayMetrics.density
    private val forest = Color.rgb(64, 102, 71)
    private val clay = Color.rgb(204, 100, 59)

    init {
        root.hitTest = { x, y -> hitStop(x, y) }
        root.onScrubStart = { id ->
            scrubStart = stops.indexOfFirst { it.`object` == id }
            map?.uiSettings?.setAllGesturesEnabled(false)
            focusStop(id, false)
        }
        root.onScrubMove = { dy ->
            val index = PhotoScrubPolicy.index(scrubStart, dy, dp(48).toFloat(), stops.size)
            if (scrubStart >= 0 && index >= 0) (stops[index].`object` as? String)?.let { focusStop(it, true) }
        }
        root.onScrubEnd = {
            scrubStart = -1
            map?.uiSettings?.apply { setAllGesturesEnabled(payload["interactive"] != false); isRotateGesturesEnabled = false; isTiltGesturesEnabled = false }
        }
        channel.setMethodCallHandler { call, result ->
            try {
                if (disposed) { result.success(null); return@setMethodCallHandler }
                when (call.method) {
                    "update" -> {
                        update(call.arguments as? Map<*, *> ?: emptyMap<Any, Any>())
                        result.success(null)
                    }
                    "fit" -> { pendingLocation = null; pendingFit = true; fit(); result.success(null) }
                    "locate" -> {
                        coordinate(call.arguments as? Map<*, *>)?.let {
                            pendingLocation = it; pendingFit = false; moveToLocation()
                        }
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (_: Exception) {
                result.error("MAP_ERROR", "地图暂时无法完成这个操作。", null)
            }
        }
        try {
            // No SDK calls appear before the factory's persisted-consent guard.
            MapsInitializer.updatePrivacyShow(activity, true, true)
            MapsInitializer.updatePrivacyAgree(activity, true)
            MapsInitializer.setApiKey(AmapConsent.key(activity))
            MapsInitializer.setProtocol(MapsInitializer.HTTPS)
            val view = MapView(context)
            mapView = view
            root.addView(view, FrameLayout.LayoutParams(-1, -1))
            view.onCreate(null)
            val aMap = view.map
            map = aMap
            aMap.uiSettings.apply {
                isZoomControlsEnabled = false
                isCompassEnabled = true
                isScaleControlsEnabled = true
                isMyLocationButtonEnabled = false
                isTiltGesturesEnabled = false
                isRotateGesturesEnabled = false
            }
            // Location remains Android LocationManager, not the bundled location SDK.
            aMap.isMyLocationEnabled = false
            aMap.setOnMarkerClickListener { marker ->
                val id = marker.`object` as? String
                if (root.scrubbing || android.os.SystemClock.elapsedRealtime() < root.ignoreTapUntil) return@setOnMarkerClickListener true
                if (id != null) {
                    if (!showPhotos && focusedStopId != id) focusStop(id, true)
                    else channel.invokeMethod("markerTap", mapOf("id" to id))
                }
                true
            }
            aMap.setOnMapLoadedListener {
                if (!disposed) {
                    loaded = true
                    handler.post {
                        if (!disposed) {
                            if (pendingLocation != null) moveToLocation() else fit()
                            channel.invokeMethod("ready", emptyMap<String, Any>())
                        }
                    }
                }
            }
            root.addOnLayoutChangeListener { _, _, _, _, _, _, _, _, _ ->
                if (pendingLocation != null) moveToLocation() else fit()
            }
            activity.application.registerActivityLifecycleCallbacks(this)
            activity.application.registerComponentCallbacks(this)
            registered = true
            resume()
            update(initial)
        } catch (_: Exception) {
            root.addView(TextView(context).apply {
                text = "地图加载失败，请检查网络，或切换轨迹简图。"
                setPadding(dp(24), dp(24), dp(24), dp(24))
            })
            handler.postDelayed({ if (!disposed) channel.invokeMethod("error", mapOf("message" to "地图初始化失败")) }, 500)
        }
    }

    private fun dp(value: Int) = (value * density).toInt()

    /** WGS84 -> map display coordinates only; never written back to location samples. */
    private fun coordinate(value: Map<*, *>?): LatLng? {
        val lat = (value?.get("latitude") as? Number)?.toDouble() ?: return null
        val lon = (value["longitude"] as? Number)?.toDouble() ?: return null
        if (!lat.isFinite() || !lon.isFinite() || lat !in -90.0..90.0 || lon !in -180.0..180.0) return null
        val key = Pair(lat, lon)
        converted[key]?.let { return it }
        val original = LatLng(lat, lon)
        val display = if (CoordinateConverter.isAMapDataAvailable(lat, lon)) {
            CoordinateConverter(activity).from(CoordinateConverter.CoordType.GPS).coord(original).convert()
        } else original
        if (converted.size > 20000) converted.clear()
        converted[key] = display
        return display
    }

    private fun update(value: Map<*, *>) {
        payload = value
        val aMap = map ?: return
        aMap.uiSettings.apply {
            setAllGesturesEnabled(value["interactive"] != false && !root.scrubbing)
            isRotateGesturesEnabled = false
            isTiltGesturesEnabled = false
        }
        val reference = value["referencePoints"] as? List<*> ?: emptyList<Any>()
        if (reference != referenceSource) {
            val oldFirst = referenceSource.firstOrNull()
            referenceSource = reference
            referenceLines.forEach { it.remove() }; referenceLines.clear()
            referenceMarkers.forEach { it.remove() }; referenceMarkers.clear()
            val segments = mutableListOf<MutableList<LatLng>>()
            var lastSegment: Any? = null
            for (raw in reference) {
                val point = raw as? Map<*, *> ?: continue
                val display = coordinate(point) ?: continue
                val segment = point["segment"] ?: 0
                if (segments.isEmpty() || segment != lastSegment) segments.add(mutableListOf())
                segments.last().add(display)
                lastSegment = segment
            }
            referencePoints = segments.flatten()
            val blue = Color.rgb(75,128,197)
            for (segment in segments.filter { it.size > 1 }) {
                referenceLines.add(aMap.addPolyline(PolylineOptions().addAll(segment).width(dp(5).toFloat())
                    .color(blue).setDottedLine(true).zIndex(.5f)))
                val stride = max(1,segment.size/3)
                var index = stride
                while (index < segment.size-1) {
                    val a=segment[index]; val b=segment[index+1]
                    val lat1=Math.toRadians(a.latitude); val lat2=Math.toRadians(b.latitude)
                    val delta=Math.toRadians(b.longitude-a.longitude)
                    val bearing=Math.toDegrees(Math.atan2(Math.sin(delta)*Math.cos(lat2),Math.cos(lat1)*Math.sin(lat2)-Math.sin(lat1)*Math.cos(lat2)*Math.cos(delta)))
                    referenceMarkers.add(aMap.addMarker(MarkerOptions().position(a).anchor(.5f,.5f)
                        .icon(directionIcon(blue)).rotateAngle(((360-bearing)%360).toFloat()).zIndex(2.5f).infoWindowEnable(false)))
                    index+=stride
                }
            }
            if (referencePoints.isNotEmpty()) {
                val first = referencePoints.first(); val last = referencePoints.last()
                val closed = kotlin.math.abs(first.latitude-last.latitude)<.00003 && kotlin.math.abs(first.longitude-last.longitude)<.00003
                referenceMarkers.add(aMap.addMarker(MarkerOptions().position(referencePoints.first()).anchor(.5f,.5f)
                    .icon(badge(if(closed) "起终" else "出发",blue)).zIndex(4f).infoWindowEnable(false)))
                if (!closed) referenceMarkers.add(aMap.addMarker(MarkerOptions().position(referencePoints.last()).anchor(.5f,.5f)
                    .icon(badge("目标",blue)).zIndex(4f).infoWindowEnable(false)))
            }
            if (oldFirst != reference.firstOrNull()) pendingFit = true
        }
        val points = value["points"] as? List<*> ?: emptyList<Any>()
        if (points != routeSource) {
            val previousFirst = routeSource.firstOrNull()
            routeSource = points
            polylines.forEach { it.remove() }; polylines.clear()
            endpoints.forEach { it.remove() }; endpoints.clear()
            val segments = mutableListOf<MutableList<LatLng>>()
            var lastSegment: Any? = null
            for (raw in points) {
                val point = raw as? Map<*, *> ?: continue
                val display = coordinate(point) ?: continue
                val segment = point["segment"] ?: 0
                if (segments.isEmpty() || segment != lastSegment) segments.add(mutableListOf())
                segments.last().add(display)
                lastSegment = segment
            }
            routePoints = segments.flatten()
            for (segment in segments.filter { it.size > 1 }) {
                polylines.add(aMap.addPolyline(PolylineOptions().addAll(segment).width(dp(7).toFloat()).color(Color.WHITE).zIndex(1f)))
                polylines.add(aMap.addPolyline(PolylineOptions().addAll(segment).width(dp(4).toFloat()).color(clay).zIndex(2f)))
            }
            if (routePoints.isNotEmpty()) {
                endpoints.add(aMap.addMarker(MarkerOptions().position(routePoints.first()).anchor(.5f, .5f)
                    .icon(badge("起", forest)).zIndex(3f).infoWindowEnable(false)))
                endpoints.add(aMap.addMarker(MarkerOptions().position(routePoints.last()).anchor(.5f, .5f)
                    .icon(badge("终", clay)).zIndex(3f).infoWindowEnable(false)))
            }
            if (previousFirst != points.firstOrNull()) pendingFit = true
        }
        val checkIns = value["checkIns"] as? List<*> ?: emptyList<Any>()
        val selected = value["selectedId"] as? String
        root.gestureEnabled = value["interactive"] != false && checkIns.isNotEmpty()
        val nextShowPhotos = value["showPhotos"] != false
        val nextFocus = value["focusedStopId"] as? String
        val styleChanged = !root.scrubbing && (nextShowPhotos != showPhotos || nextFocus != focusedStopId)
        if (!root.scrubbing) { showPhotos = nextShowPhotos; focusedStopId = nextFocus }
        if (checkIns != stopsSource || selected != selectedId) {
            root.cancelScrub()
            if (stopsSource.isEmpty() && checkIns.isNotEmpty()) pendingFit = true
            stopsSource = checkIns
            selectedId = selected
            stops.forEach { it.remove() }; stops.clear()
            val positions = mutableListOf<LatLng>()
            for (raw in checkIns) {
                val stop = raw as? Map<*, *> ?: continue
                val position = coordinate(stop) ?: continue
                val id = stop["id"] as? String ?: continue
                positions.add(position)
                val marker = aMap.addMarker(MarkerOptions().position(position).anchor(.5f, 1f)
                    .title(stop["title"] as? String ?: "打卡")
                    .icon(dotIcon((stop["number"] as? Number)?.toInt() ?: 1))
                    .zIndex(if (id == selected) 6f else 5f).infoWindowEnable(false))
                marker.`object` = id
                stops.add(marker)
            }
            stopPoints = positions
            styleStops()
        }
        else if (styleChanged) styleStops()
        val current = coordinate(value["currentLocation"] as? Map<*, *>)
        if (current == null) { currentMarker?.remove(); currentMarker = null }
        else if (currentMarker == null) {
            currentMarker = aMap.addMarker(MarkerOptions().position(current).anchor(.5f, .5f)
                .icon(if (rotationSensor != null) directionIcon() else badge("", Color.rgb(75, 128, 197))).setFlat(true).rotateAngle((360f - (heading ?: 0f)) % 360f).zIndex(7f).infoWindowEnable(false))
        } else currentMarker?.position = current
        fit()
    }

    private fun fit() {
        val aMap = map ?: return
        if (!loaded || !pendingFit || disposed || root.width < dp(80) || root.height < dp(80)) return
        val all = (routePoints + referencePoints + stopPoints).distinct()
        if (all.isEmpty()) {
            val current = coordinate(payload["currentLocation"] as? Map<*, *>)
            aMap.moveCamera(CameraUpdateFactory.newLatLngZoom(current ?: coordinate(mapOf("latitude" to 30.219, "longitude" to 120.106))!!, if (current == null) 13f else 15f))
        } else if (all.size == 1) {
            aMap.moveCamera(CameraUpdateFactory.newLatLngZoom(all.first(), 15f))
        } else {
            val bounds = LatLngBounds.builder().apply { all.forEach { include(it) } }.build()
            val padding = payload["fitPadding"] as? Map<*, *>
            fun inset(name: String) = max(0, ((padding?.get(name) as? Number)?.toFloat() ?: 40f).times(density).toInt())
            fun pair(first: Int, second: Int, size: Int): Pair<Int, Int> {
                val total = first.toLong() + second
                val available = max(0, size - dp(80))
                if (total <= available || total == 0L) return Pair(first, second)
                val scale = available.toDouble() / total
                return Pair((first * scale).toInt(), (second * scale).toInt())
            }
            val horizontal = pair(inset("left"), inset("right"), root.width)
            val vertical = pair(inset("top"), inset("bottom"), root.height)
            aMap.moveCamera(CameraUpdateFactory.newLatLngBoundsRect(bounds,
                horizontal.first, horizontal.second, vertical.first, vertical.second))
        }
        pendingFit = false
    }

    private fun moveToLocation() {
        val location = pendingLocation ?: return
        if (!loaded || disposed) return
        map?.animateCamera(CameraUpdateFactory.newLatLngZoom(location, 15f))
        pendingLocation = null
    }

    private fun badge(text: String, color: Int): BitmapDescriptor {
        val key = "badge:$text:$color"
        icons.get(key)?.let { return it }
        val size = dp(if (text.isEmpty()) 22 else 30)
        val bitmap = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        paint.color = Color.WHITE; canvas.drawCircle(size / 2f, size / 2f, size / 2f, paint)
        paint.color = color; canvas.drawCircle(size / 2f, size / 2f, size / 2f - dp(2), paint)
        paint.color = Color.WHITE; paint.textAlign = Paint.Align.CENTER; paint.textSize = dp(12).toFloat(); paint.isFakeBoldText = true
        canvas.drawText(text, size / 2f, size / 2f - (paint.ascent() + paint.descent()) / 2, paint)
        return BitmapDescriptorFactory.fromBitmap(bitmap).also { icons.put(key, it) }
    }

    private fun directionIcon(color: Int): BitmapDescriptor {
        val key="direction:$color"
        icons.get(key)?.let { return it }
        val width=dp(22); val height=dp(24)
        val bitmap=Bitmap.createBitmap(width,height,Bitmap.Config.ARGB_8888)
        val canvas=Canvas(bitmap)
        val path=Path().apply { moveTo(width/2f,dp(2).toFloat());lineTo(dp(20).toFloat(),dp(21).toFloat());lineTo(width/2f,dp(16).toFloat());lineTo(dp(2).toFloat(),dp(21).toFloat());close() }
        val paint=Paint(Paint.ANTI_ALIAS_FLAG).apply { this.color=Color.WHITE;style=Paint.Style.STROKE;strokeWidth=dp(3).toFloat() }
        canvas.drawPath(path,paint);paint.style=Paint.Style.FILL;paint.color=color;canvas.drawPath(path,paint)
        return BitmapDescriptorFactory.fromBitmap(bitmap).also { icons.put(key,it) }
    }

    private fun hitStop(x: Float, y: Float): String? {
        val aMap = map ?: return null
        if (!loaded || disposed) return null
        var nearest: String? = null
        var best = Float.POSITIVE_INFINITY
        for (marker in stops) {
            val id = marker.`object` as? String ?: continue
            val point = aMap.projection.toScreenLocation(marker.position)
            val expanded = showPhotos || focusedStopId == id
            val centerY = point.y - if (expanded) dp(36) else 0
            val dx = x-point.x; val dy = y-centerY
            val halfWidth = dp(if (expanded) 35 else 24)
            val halfHeight = dp(if (expanded) 39 else 24)
            if (kotlin.math.abs(dx) <= halfWidth && kotlin.math.abs(dy) <= halfHeight) {
                val score = dx*dx+dy*dy - if (focusedStopId == id) dp(4).toFloat() else 0f
                if (score < best) { best = score; nearest = id }
            }
        }
        return nearest
    }
    private fun focusStop(id: String, feedback: Boolean) {
        val marker = stops.firstOrNull { it.`object` == id } ?: return
        if (!showPhotos && focusedStopId == id) return
        showPhotos = false; focusedStopId = id
        styleStops()
        if (feedback) root.performHapticFeedback(android.view.HapticFeedbackConstants.CLOCK_TICK)
        val aMap = map
        if (aMap != null) {
            val point = aMap.projection.toScreenLocation(marker.position)
            if (point.x < dp(36) || point.x > root.width-dp(36) || point.y < dp(90) || point.y > root.height-dp(100)) aMap.moveCamera(CameraUpdateFactory.changeLatLng(marker.position))
        }
        channel.invokeMethod("previewChange", mapOf("id" to id))
    }
    private fun styleStops() {
        val data = stopsSource.mapNotNull { it as? Map<*, *> }.associateBy { it["id"] }
        for (marker in stops) {
            val id = marker.`object` as? String ?: continue
            val stop = data[id] ?: continue
            val expanded = showPhotos || focusedStopId == id
            val number = (stop["number"] as? Number)?.toInt() ?: 1
            marker.setAnchor(.5f, if (expanded) 1f else .5f)
            marker.setIcon(if (expanded) photoIcon(stop["photoPath"] as? String, number, focusedStopId == id || selectedId == id) else dotIcon(number))
            marker.zIndex = if (focusedStopId == id) 25f else if (expanded) 5f else 4.5f
        }
    }
    private fun dotIcon(number: Int): BitmapDescriptor {
        val key = "dot:$number"
        icons.get(key)?.let { return it }
        // Transparent padding gives the compact point a larger tap target.
        val size = dp(48)
        val bitmap = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        paint.color = Color.WHITE; canvas.drawCircle(size/2f,size/2f,dp(14).toFloat(),paint)
        paint.color = forest; canvas.drawCircle(size/2f,size/2f,dp(11).toFloat(),paint)
        paint.color = Color.WHITE; paint.textSize=dp(10).toFloat(); paint.textAlign=Paint.Align.CENTER
        canvas.drawText(number.toString(),size/2f,size/2f-(paint.ascent()+paint.descent())/2,paint)
        return BitmapDescriptorFactory.fromBitmap(bitmap).also { icons.put(key,it) }
    }
    private fun photoIcon(path: String?, number: Int, selected: Boolean): BitmapDescriptor {
        val key = "photo:$path:$number:$selected"
        icons.get(key)?.let { return it }
        val width = dp(64); val height = dp(74)
        val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        val frame = RectF(dp(4).toFloat(), dp(3).toFloat(), dp(60).toFloat(), dp(60).toFloat())
        paint.color = if (selected) forest else Color.WHITE
        canvas.drawRoundRect(frame, dp(15).toFloat(), dp(15).toFloat(), paint)
        val triangle = Path().apply { moveTo(dp(27).toFloat(), dp(59).toFloat()); lineTo(dp(37).toFloat(), dp(59).toFloat()); lineTo(dp(32).toFloat(), dp(69).toFloat()); close() }
        canvas.drawPath(triangle, paint)
        val photoRect = RectF(dp(8).toFloat(), dp(7).toFloat(), dp(56).toFloat(), dp(56).toFloat())
        val clip = Path().apply { addRoundRect(photoRect, dp(10).toFloat(), dp(10).toFloat(), Path.Direction.CW) }
        canvas.save(); canvas.clipPath(clip)
        paint.color = Color.rgb(219, 229, 217); canvas.drawRect(photoRect, paint)
        val photo = loadPhoto(path)
        if (photo != null) {
            val scale = max(photoRect.width() / photo.width, photoRect.height() / photo.height)
            val dx = photoRect.centerX() - photo.width * scale / 2
            val dy = photoRect.centerY() - photo.height * scale / 2
            paint.isFilterBitmap = true
            canvas.drawBitmap(photo, null, RectF(dx, dy, dx + photo.width * scale, dy + photo.height * scale), paint)
            photo.recycle()
        } else {
            paint.color = forest; paint.textSize = dp(22).toFloat(); paint.textAlign = Paint.Align.CENTER
            canvas.drawText("山", photoRect.centerX(), photoRect.centerY() - (paint.ascent() + paint.descent()) / 2, paint)
        }
        canvas.restore()
        paint.color = forest; canvas.drawCircle(dp(54).toFloat(), dp(11).toFloat(), dp(10).toFloat(), paint)
        paint.color = Color.WHITE; paint.textSize = dp(10).toFloat(); paint.textAlign = Paint.Align.CENTER; paint.isFakeBoldText = true
        canvas.drawText(number.toString(), dp(54).toFloat(), dp(11) - (paint.ascent() + paint.descent()) / 2, paint)
        return BitmapDescriptorFactory.fromBitmap(bitmap).also { icons.put(key, it) }
    }

    private fun loadPhoto(path: String?): Bitmap? {
        if (path.isNullOrBlank()) return null
        return try {
            val asset = if (path.startsWith("assets/")) FlutterInjector.instance().flutterLoader().getLookupKeyForAsset(path) else null
            fun stream() = if (asset == null) java.io.File(path).inputStream() else activity.assets.open(asset)
            val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            stream().use { BitmapFactory.decodeStream(it, null, options) }
            options.inSampleSize = 1
            while (max(options.outWidth, options.outHeight) / options.inSampleSize > dp(160)) options.inSampleSize *= 2
            options.inJustDecodeBounds = false
            val decoded = stream().use { BitmapFactory.decodeStream(it, null, options) } ?: return null
            val orientation = stream().use { ExifInterface(it).getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL) }
            val matrix = Matrix()
            when (orientation) {
                ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> matrix.postScale(-1f, 1f)
                ExifInterface.ORIENTATION_ROTATE_180 -> matrix.postRotate(180f)
                ExifInterface.ORIENTATION_FLIP_VERTICAL -> matrix.postScale(1f, -1f)
                ExifInterface.ORIENTATION_TRANSPOSE -> { matrix.postRotate(90f); matrix.postScale(-1f, 1f) }
                ExifInterface.ORIENTATION_ROTATE_90 -> matrix.postRotate(90f)
                ExifInterface.ORIENTATION_TRANSVERSE -> { matrix.postRotate(270f); matrix.postScale(-1f, 1f) }
                ExifInterface.ORIENTATION_ROTATE_270 -> matrix.postRotate(270f)
            }
            if (matrix.isIdentity) decoded else Bitmap.createBitmap(decoded, 0, 0, decoded.width, decoded.height, matrix, true).also {
                if (it !== decoded) decoded.recycle()
            }
        } catch (_: Exception) { null }
    }

    override fun getView(): View = root

    private fun resume() { if (!disposed && !resumed) { mapView?.onResume(); rotationSensor?.let { sensors.registerListener(this, it, SensorManager.SENSOR_DELAY_UI) }; resumed = true } }
    private fun pause() { root.cancelScrub(); if (resumed) { sensors.unregisterListener(this); mapView?.onPause(); resumed = false } }
    override fun dispose() {
        root.cancelScrub()
        if (disposed) return
        pause(); disposed = true
        handler.removeCallbacksAndMessages(null)
        channel.setMethodCallHandler(null)
        map?.setOnMarkerClickListener(null)
        map?.setOnMapLoadedListener(null)
        mapView?.onDestroy()
        root.removeAllViews()
        map = null; mapView = null
        icons.evictAll(); converted.clear()
        if (registered) {
            activity.application.unregisterActivityLifecycleCallbacks(this)
            activity.application.unregisterComponentCallbacks(this)
            registered = false
        }
    }
    override fun onActivityResumed(value: Activity) { if (value === activity) resume() }
    override fun onActivityPaused(value: Activity) { if (value === activity) pause() }
    override fun onActivityDestroyed(value: Activity) { if (value === activity) dispose() }
    override fun onActivityCreated(value: Activity, state: Bundle?) {}
    override fun onActivityStarted(value: Activity) {}
    override fun onActivityStopped(value: Activity) {}
    override fun onActivitySaveInstanceState(value: Activity, state: Bundle) {}
    override fun onConfigurationChanged(config: Configuration) {}
    override fun onLowMemory() { mapView?.onLowMemory() }
    override fun onTrimMemory(level: Int) { if (level >= ComponentCallbacks2.TRIM_MEMORY_RUNNING_LOW) mapView?.onLowMemory() }
}
