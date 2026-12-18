package org.mozufu.pirc.appicon

import android.content.ComponentName
import android.content.Context
import android.content.pm.PackageManager
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.mozufu.pirc.PlatformFeature

/**
 * The two launcher icons. Each is an `activity-alias` of `.MainActivity` in the manifest
 * (`.IconDark`, enabled by default, and `.IconLight`); exactly one is enabled at a time.
 */
enum class AppIcon(val wire: String, val alias: String, val enabledByDefault: Boolean) {
    DARK("dark", "org.mozufu.pirc.IconDark", true),
    LIGHT("light", "org.mozufu.pirc.IconLight", false),
    ;

    val other: AppIcon get() = if (this == DARK) LIGHT else DARK

    companion object {
        fun of(wire: Any?): AppIcon? = entries.firstOrNull { it.wire == wire }
    }
}

/** The enabled state of the launcher aliases; tests give a fake. */
interface LauncherAliases {
    fun isEnabled(icon: AppIcon): Boolean

    /** Changes the state without stopping the app. */
    fun setEnabled(icon: AppIcon, enabled: Boolean)
}

class PackageManagerAliases(private val context: Context) : LauncherAliases {
    private fun component(icon: AppIcon) = ComponentName(context, icon.alias)

    override fun isEnabled(icon: AppIcon): Boolean =
        when (context.packageManager.getComponentEnabledSetting(component(icon))) {
            PackageManager.COMPONENT_ENABLED_STATE_ENABLED -> true
            PackageManager.COMPONENT_ENABLED_STATE_DEFAULT -> icon.enabledByDefault
            else -> false
        }

    override fun setEnabled(icon: AppIcon, enabled: Boolean) {
        context.packageManager.setComponentEnabledSetting(
            component(icon),
            if (enabled) PackageManager.COMPONENT_ENABLED_STATE_ENABLED else PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
            PackageManager.DONT_KILL_APP,
        )
    }
}

/** Makes one alias the launcher entry. The app is never left without one. */
class AppIconSwitcher(private val aliases: LauncherAliases) {
    /** Returns false when [icon] was already the only enabled entry and nothing changed. */
    fun apply(icon: AppIcon): Boolean {
        val enabled = aliases.isEnabled(icon)
        val otherEnabled = aliases.isEnabled(icon.other)
        if (enabled && !otherEnabled) return false
        // The target first: if the second call fails the app still has a launcher entry.
        if (!enabled) aliases.setEnabled(icon, true)
        if (otherEnabled) aliases.setEnabled(icon.other, false)
        return true
    }
}

/**
 * The launcher icon (`org.mozufu.pirc/appicon`): `select` with `variant` `dark` or `light`.
 * A launcher may close the task of an app whose icon changes under it, so a choice made
 * while the app is in front waits until the activity stops. A choice made while it is
 * already stopped (the system theme changed) applies at once.
 */
class AppIconChannel(private val switcher: AppIconSwitcher) : PlatformFeature {
    override val name = "appicon"

    private var inFront = true
    private var wanted: AppIcon? = null

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "select") return result.notImplemented()
        val icon = AppIcon.of(call.argument<String>("variant"))
            ?: return result.error("BAD_ARGUMENT", "variant is dark or light", null)
        wanted = icon
        if (!inFront) flush()
        result.success(null)
    }

    override fun foreground() {
        inFront = true
    }

    override fun stopped() {
        inFront = false
        flush()
    }

    override fun detach() {
        wanted = null
    }

    private fun flush() {
        val icon = wanted ?: return
        wanted = null
        // A failed change keeps the icon as it is; Dart asks again on the next launch.
        try {
            switcher.apply(icon)
        } catch (_: RuntimeException) {
        }
    }

    companion object {
        fun create(context: Context) = AppIconChannel(AppIconSwitcher(PackageManagerAliases(context)))
    }
}
