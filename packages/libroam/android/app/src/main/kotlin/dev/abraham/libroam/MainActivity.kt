package dev.abraham.libroam

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    /** Shared, so it isn't destroyed with this activity. */
    override fun provideFlutterEngine(context: Context): FlutterEngine = DartRuntime.start(context)

    override fun onStart() {
        super.onStart()
        DartRuntime.downloads.askForNotifications = ::askForNotifications
    }

    override fun onStop() {
        DartRuntime.downloads.askForNotifications = null
        super.onStop()
    }

    /** For the progress of downloads, which also work without. Android asks at most twice. */
    private fun askForNotifications() {
        val permission = Manifest.permission.POST_NOTIFICATIONS
        if (checkSelfPermission(permission) != PackageManager.PERMISSION_GRANTED) {
            requestPermissions(arrayOf(permission), 0)
        }
    }
}
