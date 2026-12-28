package dev.abraham.roam

import android.content.Context
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel

/**
 * The one Flutter engine of this process, for the screen, playback, and downloads.
 *
 * Because there is never a second one, only one isolate ever writes to the database. It
 * lives as long as the process, so closing the screen doesn't stop playback or lose the
 * position. Only used on the main thread.
 */
object DartRuntime {
    private var engine: FlutterEngine? = null

    lateinit var player: PlayerChannel
        private set

    lateinit var downloads: DownloadChannel
        private set

    lateinit var refreshes: RefreshChannel
        private set

    lateinit var browser: BrowserChannel
        private set

    /** Starts Dart if nothing did yet. */
    fun start(context: Context): FlutterEngine {
        engine?.let { return it }
        val app = context.applicationContext
        val created = FlutterEngine(app)
        engine = created
        val messenger = created.dartExecutor.binaryMessenger
        player = PlayerChannel(app, messenger)
        downloads = DownloadChannel(app, messenger)
        refreshes = RefreshChannel(app, messenger)
        browser = BrowserChannel(messenger)
        MethodChannel(messenger, "dev.abraham.roam/storage")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "freeSpace" -> result.success(app.filesDir.usableSpace)
                    else -> result.notImplemented()
                }
            }
        created.dartExecutor.executeDartEntrypoint(
            DartExecutor.DartEntrypoint.createDefault(),
        )
        return created
    }
}
