package dev.abraham.roam

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import androidx.browser.customtabs.CustomTabsClient
import androidx.browser.customtabs.CustomTabsIntent
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** Opens pages in the browser for Dart, and tells it when one leads back to the app. */
class BrowserChannel(messenger: BinaryMessenger) : MethodChannel.MethodCallHandler {
    private val channel = MethodChannel(messenger, "dev.abraham.roam/browser")

    /** The page belongs on top of it, so [MainActivity] sets it while it is visible. */
    var activity: Activity? = null

    /** What Dart didn't hear, since it wasn't listening yet. */
    private var waiting: String? = null
    private var isAttached = false

    init {
        channel.setMethodCallHandler(this)
    }

    fun redirect(uri: String) {
        if (isAttached) channel.invokeMethod("redirect", uri) else waiting = uri
    }

    override fun onMethodCall(
        call: MethodCall,
        result: MethodChannel.Result,
    ) {
        when (call.method) {
            "attach" -> {
                isAttached = true
                result.success(null)
                waiting?.let(::redirect)
                waiting = null
            }
            "open" -> result.success(open(Uri.parse(call.arguments as String)))
            else -> result.notImplemented()
        }
    }

    private fun open(uri: Uri): Boolean {
        val activity = activity ?: return false
        val tab =
            CustomTabsIntent.Builder()
                .setColorScheme(CustomTabsIntent.COLOR_SCHEME_DARK)
                .build()
        // Without this, an app of that website could open instead of the browser.
        tab.intent.setPackage(CustomTabsClient.getPackageName(activity, null))
        return try {
            tab.launchUrl(activity, uri)
            true
        } catch (_: ActivityNotFoundException) {
            false
        }
    }
}

/**
 * Gets what the browser leads back with. Never visible: it goes back to the app right away,
 * which also closes the page.
 */
class RedirectActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        intent.dataString?.let { uri ->
            // Android can have stopped the app in the meantime.
            DartRuntime.start(this)
            DartRuntime.browser.redirect(uri)
        }
        startActivity(
            Intent(this, MainActivity::class.java)
                .setAction(Intent.ACTION_MAIN)
                .addCategory(Intent.CATEGORY_LAUNCHER)
                .addFlags(
                    Intent.FLAG_ACTIVITY_NEW_TASK or
                        Intent.FLAG_ACTIVITY_CLEAR_TOP or
                        Intent.FLAG_ACTIVITY_SINGLE_TOP,
                ),
        )
        finish()
    }
}
