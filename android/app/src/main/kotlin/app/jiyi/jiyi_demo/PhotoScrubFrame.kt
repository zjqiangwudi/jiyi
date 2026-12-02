package app.jiyi.jiyi_demo

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.HapticFeedbackConstants
import android.view.MotionEvent
import android.view.ViewConfiguration
import android.widget.FrameLayout
import kotlin.math.hypot

/** Observe normal map touches, take ownership only after a stationary long press. */
internal class PhotoScrubFrame(context: Context) : FrameLayout(context) {
    var hitTest: (Float, Float) -> String? = { _, _ -> null }
    var onScrubStart: (String) -> Unit = {}
    var onScrubMove: (Float) -> Unit = {}
    var onScrubEnd: () -> Unit = {}
    var gestureEnabled = false
    var scrubbing = false
        private set
    var ignoreTapUntil = 0L
        private set
    private val handler = Handler(Looper.getMainLooper())
    private val slop = ViewConfiguration.get(context).scaledTouchSlop
    private var candidate: String? = null
    private var originX = 0f
    private var originY = 0f
    private var swallow = false
    private val hold = Runnable {
        val id = candidate
        if (gestureEnabled && id != null) {
            scrubbing = true; swallow = true
            super.requestDisallowInterceptTouchEvent(false)
            parent?.requestDisallowInterceptTouchEvent(true)
            onScrubStart(id)
            performHapticFeedback(HapticFeedbackConstants.LONG_PRESS)
        }
    }
    override fun dispatchTouchEvent(event: MotionEvent): Boolean {
        if (event.actionMasked == MotionEvent.ACTION_DOWN) {
            cancelScrub()
            originX = event.x; originY = event.y
            candidate = if (gestureEnabled) hitTest(event.x, event.y) else null
            if (candidate != null) handler.postDelayed(hold, ViewConfiguration.getLongPressTimeout().toLong())
        } else if (!scrubbing && (event.pointerCount > 1 || event.actionMasked == MotionEvent.ACTION_MOVE && hypot(event.x-originX, event.y-originY) > slop)) {
            handler.removeCallbacks(hold); candidate = null
        }
        if (event.pointerCount > 1 && scrubbing) finishScrub()
        val result = super.dispatchTouchEvent(event)
        if (event.actionMasked == MotionEvent.ACTION_UP || event.actionMasked == MotionEvent.ACTION_CANCEL) cancelScrub()
        return result
    }
    override fun onInterceptTouchEvent(event: MotionEvent): Boolean = swallow || super.onInterceptTouchEvent(event)
    override fun onTouchEvent(event: MotionEvent): Boolean {
        if (!swallow) return super.onTouchEvent(event)
        if (event.actionMasked == MotionEvent.ACTION_MOVE && scrubbing && event.pointerCount == 1) onScrubMove(event.y-originY)
        if (event.actionMasked == MotionEvent.ACTION_UP || event.actionMasked == MotionEvent.ACTION_CANCEL) finishScrub()
        return true
    }
    private fun finishScrub() {
        if (scrubbing) { scrubbing = false; ignoreTapUntil = SystemClock.elapsedRealtime()+300; onScrubEnd() }
    }
    fun cancelScrub() {
        handler.removeCallbacks(hold); candidate = null
        finishScrub(); swallow = false
        parent?.requestDisallowInterceptTouchEvent(false)
    }
    override fun onDetachedFromWindow() { cancelScrub(); super.onDetachedFromWindow() }
}
