package app.jiyi.jiyi_demo

import kotlin.math.*

internal data class TrackFix(val latitude: Double, val longitude: Double, val timeMillis: Long, val segment: Int, val accuracy: Double?)

internal object HikeMetrics {
    fun between(a: TrackFix, b: TrackFix): Double {
        val lat = Math.toRadians(b.latitude - a.latitude)
        val lon = Math.toRadians(b.longitude - a.longitude)
        val h = sin(lat / 2).pow(2) + cos(Math.toRadians(a.latitude)) * cos(Math.toRadians(b.latitude)) * sin(lon / 2).pow(2)
        return 6371008.8 * 2 * atan2(sqrt(h.coerceIn(0.0, 1.0)), sqrt((1-h).coerceIn(0.0, 1.0)))
    }
    fun distance(points: List<TrackFix>): Double {
        var total = 0.0
        var previous: TrackFix? = null
        for (point in points) {
            if (!point.latitude.isFinite() || !point.longitude.isFinite() || point.latitude !in -90.0..90.0 || point.longitude !in -180.0..180.0 || point.accuracy?.let { !it.isFinite() || it < 0 || it > 100 } == true) { previous = null; continue }
            val last = previous
            if (last != null && last.segment == point.segment) {
                val seconds = (point.timeMillis - last.timeMillis) / 1000.0
                if (seconds <= 0) continue
                val distance = between(last, point)
                if (seconds <= 180 && distance / seconds > 15) continue
                if (seconds <= 180) total += distance
            }
            previous = point
        }
        return total
    }
    fun clock(seconds: Long): String = "%02d:%02d:%02d".format(java.util.Locale.US, seconds.coerceAtLeast(0)/3600, seconds.coerceAtLeast(0)%3600/60, seconds.coerceAtLeast(0)%60)
}

internal object PhotoScrubPolicy {
    fun index(start: Int, deltaY: Float, step: Float, count: Int): Int =
        if (count <= 0) -1 else (start + (deltaY / step.coerceAtLeast(1f)).toInt()).coerceIn(0, count - 1)
}
