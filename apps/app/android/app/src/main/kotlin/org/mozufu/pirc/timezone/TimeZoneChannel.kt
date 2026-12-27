package org.mozufu.pirc.timezone

import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.mozufu.pirc.PlatformFeature
import java.util.TimeZone

/**
 * `org.mozufu.pirc/timezone`: `name` answers the IANA name of the device's time zone, which
 * Dart's `DateTime` does not give.
 */
class TimeZoneChannel(
    private val zone: () -> String = { TimeZone.getDefault().id },
) : PlatformFeature {
    override val name = "timezone"

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method == "name") result.success(zone()) else result.notImplemented()
    }
}
