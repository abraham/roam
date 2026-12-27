package dev.abraham.libroam

import android.content.Context
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor

/**
 * The one Flutter engine of this process, for the screen, playback, and downloads.
 *
 * Because there is never a second one, only one isolate ever writes to the database. It
 * lives as long as the process, so closing the screen doesn't stop playback or lose the
 * position. Only used on the main thread.
 */
object DartRuntime {
    private var engine: FlutterEngine? = null

    lateinit var downloads: DownloadChannel
        private set

    lateinit var refreshes: RefreshChannel
        private set

    /** Starts Dart if nothing did yet. */
    fun start(context: Context): FlutterEngine {
        engine?.let { return it }
        val app = context.applicationContext
        val created = FlutterEngine(app)
        engine = created
        val messenger = created.dartExecutor.binaryMessenger
        PlayerChannel(app, messenger)
        downloads = DownloadChannel(app, messenger)
        refreshes = RefreshChannel(app, messenger)
        created.dartExecutor.executeDartEntrypoint(
            DartExecutor.DartEntrypoint.createDefault(),
        )
        return created
    }
}
