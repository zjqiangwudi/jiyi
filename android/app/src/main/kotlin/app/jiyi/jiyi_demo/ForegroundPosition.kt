package app.jiyi.jiyi_demo

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.location.GnssStatus
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock

/** Foreground map status only. No service, disk writes or automatic permission prompts. */
internal class ForegroundPosition(private val context: Context) : LocationListener {
    private val locations = context.getSystemService(Context.LOCATION_SERVICE) as LocationManager
    private var subscribed = false
    private var gnssRegistered = false
    private var best: Location? = null
    private var used: Int? = null
    private var visible: Int? = null
    private var satelliteTime = 0L
    private fun fine() = context.checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED
    private fun coarse() = context.checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED
    private fun enabled(provider: String) = try { locations.isProviderEnabled(provider) } catch (_: Exception) { false }
    private val gnss = object : GnssStatus.Callback() {
        override fun onSatelliteStatusChanged(status: GnssStatus) {
            used = (0 until status.satelliteCount).count { status.usedInFix(it) }
            visible = status.satelliteCount
            satelliteTime = SystemClock.elapsedRealtime()
        }
        override fun onStopped() { used = null; visible = null }
    }
    fun start() {
        if (subscribed || (!fine() && !coarse())) return
        for (provider in listOf(LocationManager.GPS_PROVIDER, LocationManager.NETWORK_PROVIDER)) {
            if (!locations.allProviders.contains(provider) || (provider == LocationManager.GPS_PROVIDER && !fine())) continue
            try {
                locations.getLastKnownLocation(provider)?.let(::onLocationChanged)
                locations.requestLocationUpdates(provider, 5000L, 0f, this, Looper.getMainLooper())
                subscribed = true
            } catch (_: Exception) { /* Status still explains permission/provider failure. */ }
        }
        if (fine()) try { gnssRegistered = locations.registerGnssStatusCallback(gnss, Handler(Looper.getMainLooper())) } catch (_: Exception) {}
    }
    fun stop() {
        try { locations.removeUpdates(this) } catch (_: Exception) {}
        if (gnssRegistered) try { locations.unregisterGnssStatusCallback(gnss) } catch (_: Exception) {}
        subscribed = false; gnssRegistered = false
        best = null; used = null; visible = null; satelliteTime = 0L
    }
    override fun onLocationChanged(location: Location) {
        if (!TrackingStore.isValid(location)) return
        val age = (SystemClock.elapsedRealtimeNanos() - location.elapsedRealtimeNanos) / 1_000_000_000.0
        if (age < 0 || age > 120) return
        val previous = best
        val previousAge = previous?.let { (SystemClock.elapsedRealtimeNanos()-it.elapsedRealtimeNanos)/1_000_000_000.0 } ?: Double.POSITIVE_INFINITY
        val accuracy = if (location.hasAccuracy()) location.accuracy else Float.POSITIVE_INFINITY
        val oldAccuracy = if (previous?.hasAccuracy() == true) previous.accuracy else Float.POSITIVE_INFINITY
        if (previous == null || previousAge > 15 || accuracy <= oldAccuracy || (location.provider == LocationManager.GPS_PROVIDER && previous.provider != LocationManager.GPS_PROVIDER && accuracy <= 40)) best = Location(location)
    }
    fun snapshot(): Map<String, Any?> {
        val permission = if (fine()) "fine" else if (coarse()) "coarse" else "none"
        val fix = if (permission == "none") null else best
        val freshSatellite = permission == "fine" && SystemClock.elapsedRealtime() - satelliteTime <= 15_000
        return mapOf("permission" to permission, "gpsEnabled" to enabled(LocationManager.GPS_PROVIDER), "networkEnabled" to enabled(LocationManager.NETWORK_PROVIDER),
            "sample" to fix?.let { TrackingStore.sample(it, 0) },
            "ageSeconds" to fix?.let { ((SystemClock.elapsedRealtimeNanos()-it.elapsedRealtimeNanos)/1_000_000_000.0).coerceAtLeast(0.0) },
            "satellitesUsed" to if (freshSatellite) used else null, "satellitesVisible" to if (freshSatellite) visible else null)
    }
    override fun onProviderEnabled(provider: String) {}
    override fun onProviderDisabled(provider: String) { if (provider == LocationManager.GPS_PROVIDER) { used = null; visible = null } }
    @Deprecated("Android legacy callback")
    override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) {}
}
