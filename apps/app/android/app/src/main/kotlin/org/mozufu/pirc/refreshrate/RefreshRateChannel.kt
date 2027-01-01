package org.mozufu.pirc.refreshrate

import android.app.Activity
import android.os.Build
import android.view.Display
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.mozufu.pirc.PlatformFeature
import kotlin.math.abs

/** The choices of Settings. */
enum class RefreshRate(val wire: String) {
    SYSTEM("system"),
    SIXTY("sixty"),
    HIGHEST("highest"),
    ;

    companion object {
        fun of(wire: Any?): RefreshRate? = entries.firstOrNull { it.wire == wire }
    }
}

/** One display mode: its ID for the window, its size and its rate. */
data class RateMode(val id: Int, val width: Int, val height: Int, val hz: Float)

/** What the window asks for where it has no wish of its own. */
const val NO_PREFERENCE = 0

/**
 * The mode to ask for, of the [modes] in the size of [current]: another size would change
 * the resolution of the screen. [NO_PREFERENCE] leaves the rate to the system, also where
 * the display has no mode near 60 Hz.
 */
fun modeFor(rate: RefreshRate, modes: List<RateMode>, current: RateMode?): Int {
    if (rate == RefreshRate.SYSTEM || current == null) return NO_PREFERENCE
    val same = modes.filter { it.width == current.width && it.height == current.height }
    val chosen = when (rate) {
        RefreshRate.HIGHEST -> same.maxByOrNull { it.hz }
        else -> same.minByOrNull { abs(it.hz - 60f) }?.takeIf { abs(it.hz - 60f) < 1.5f }
    }
    return chosen?.id ?: NO_PREFERENCE
}

/** The display modes of the app's window; tests give a fake. */
interface RateWindow {
    fun modes(): List<RateMode>

    fun current(): RateMode?

    fun prefer(id: Int)
}

class ActivityRateWindow(private val activity: Activity) : RateWindow {
    private val display: Display?
        get() = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            activity.display
        } else {
            @Suppress("DEPRECATION")
            activity.windowManager.defaultDisplay
        }

    private fun Display.Mode.asRateMode() = RateMode(modeId, physicalWidth, physicalHeight, refreshRate)

    override fun modes() = display?.supportedModes?.map { it.asRateMode() }.orEmpty()

    override fun current() = display?.mode?.asRateMode()

    override fun prefer(id: Int) {
        val window = activity.window
        if (window.attributes.preferredDisplayModeId == id) return
        window.attributes = window.attributes.apply { preferredDisplayModeId = id }
    }
}

/**
 * The refresh rate (`org.mozufu.pirc/refreshrate`): `select` with `rate` `system`, `sixty`
 * or `highest`. It is a wish of the window: Android may show another rate, for example to
 * save power. The wish ends with the activity, so Dart asks again at each start.
 */
class RefreshRateChannel(private val window: RateWindow) : PlatformFeature {
    override val name = "refreshrate"

    private var wanted = RefreshRate.SYSTEM

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "select") return result.notImplemented()
        wanted = RefreshRate.of(call.argument<String>("rate"))
            ?: return result.error("BAD_ARGUMENT", "rate is system, sixty or highest", null)
        apply()
        result.success(null)
    }

    /** The app may come back on another display, such as the inner one of a foldable. */
    override fun foreground() {
        if (wanted != RefreshRate.SYSTEM) apply()
    }

    private fun apply() = window.prefer(modeFor(wanted, window.modes(), window.current()))

    companion object {
        fun create(activity: Activity) = RefreshRateChannel(ActivityRateWindow(activity))
    }
}
