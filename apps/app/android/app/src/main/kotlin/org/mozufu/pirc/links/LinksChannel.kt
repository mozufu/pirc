package org.mozufu.pirc.links

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.net.URI
import java.net.URISyntaxException
import org.mozufu.pirc.PlatformFeature

/** An address the browser may open: http or https with a host. */
internal fun browserAddressOf(url: String?): String? {
    if (url.isNullOrBlank() || url.length > MAX_LINK_LENGTH) return null
    val uri = try {
        URI(url)
    } catch (_: URISyntaxException) {
        return null
    }
    val scheme = uri.scheme?.lowercase()
    return url.takeIf { (scheme == "https" || scheme == "http") && !uri.host.isNullOrEmpty() }
}

private const val MAX_LINK_LENGTH = 4096

/**
 * `org.mozufu.pirc/links`: addresses out to the browser.
 * - `openBrowser {url}`: opens an http(s) address in the browser (the pairing approval
 *   page, a release). Errors: `INVALID`, `NO_BROWSER`.
 */
class LinksChannel internal constructor(private val openUrl: (String) -> Unit) : PlatformFeature {
    override val name = "links"

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "openBrowser" -> {
                val url = browserAddressOf(call.argument<String>("url"))
                if (url == null) {
                    result.error("INVALID", "url must be an http or https address", null)
                    return
                }
                try {
                    openUrl(url)
                    result.success(null)
                } catch (_: ActivityNotFoundException) {
                    result.error("NO_BROWSER", "No app can open this address", null)
                }
            }
            else -> result.notImplemented()
        }
    }

    companion object {
        fun create(activity: Activity) = LinksChannel(
            openUrl = { url ->
                activity.startActivity(
                    Intent(Intent.ACTION_VIEW, Uri.parse(url)).addCategory(Intent.CATEGORY_BROWSABLE),
                )
            },
        )
    }
}
