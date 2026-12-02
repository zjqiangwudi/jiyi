package app.jiyi.jiyi_demo

import org.junit.Assert.*
import org.junit.Test

class HikeMetricsTest {
    private fun fix(lat: Double, lon: Double, second: Long, segment: Int = 0, accuracy: Double? = 5.0) = TrackFix(lat, lon, second*1000, segment, accuracy)
    @Test fun distanceFollowsBendsAndDoesNotCountPauseOrSignalGap() {
        val start=fix(0.0,0.0,0)
        val corner=fix(0.0,0.001,60)
        val end=fix(0.001,0.001,120)
        assertEquals(222.39,HikeMetrics.distance(listOf(start,corner,end)),0.1)
        assertEquals(0.0,HikeMetrics.distance(listOf(start,corner.copy(segment=1))),0.001)
        assertEquals(0.0,HikeMetrics.distance(listOf(start,corner.copy(timeMillis=181000))),0.001)
    }
    @Test fun spikeAndBadAccuracyNeverInflateDistance() {
        val start=fix(0.0,0.0,0)
        val spike=fix(1.0,1.0,10)
        val end=fix(0.0,0.001,60)
        assertEquals(111.195,HikeMetrics.distance(listOf(start,spike,end)),0.1)
        assertEquals(0.0,HikeMetrics.distance(listOf(start,spike.copy(accuracy=200.0),end)),0.001)
        assertEquals("01:00:01",HikeMetrics.clock(3601))
    }
    @Test fun scrubbingUsesDeliberateStepsAndClampsInsteadOfWrapping() {
        assertEquals(2,PhotoScrubPolicy.index(2,-47f,48f,5))
        assertEquals(3,PhotoScrubPolicy.index(2,48f,48f,5))
        assertEquals(1,PhotoScrubPolicy.index(2,-48f,48f,5))
        assertEquals(4,PhotoScrubPolicy.index(2,1000f,48f,5))
        assertEquals(0,PhotoScrubPolicy.index(2,-1000f,48f,5))
        assertEquals(-1,PhotoScrubPolicy.index(0,0f,48f,0))
    }
}
