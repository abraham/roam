package dev.abraham.roam

import android.Manifest
import android.content.Context
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    /** Shared, so it isn't destroyed with this activity. */
    override fun provideFlutterEngine(context: Context): FlutterEngine = DartRuntime.start(context)

    override fun onStart() {
        super.onStart()
        DartRuntime.downloads.askForNotifications = ::askForNotifications
        DartRuntime.browser.activity = this
    }

    override fun onStop() {
        DartRuntime.downloads.askForNotifications = null
        DartRuntime.browser.activity = null
        super.onStop()
    }

    /** For the progress of downloads, which also work without. */
    private fun askForNotifications() =
        requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 0)
}
