package dev.abraham.libroam

import android.content.ComponentName
import android.content.Context
import android.net.Uri
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.util.Log
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.common.util.Util
import androidx.media3.session.MediaController
import androidx.media3.session.MediaSession.MediaItemsWithStartPosition
import androidx.media3.session.SessionToken
import com.google.common.util.concurrent.ListenableFuture
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.ExecutionException

/** Lets Dart control [PlaybackService], and tells it what the player does. */
@OptIn(UnstableApi::class)
class PlayerChannel(private val context: Context, messenger: BinaryMessenger) :
    MethodChannel.MethodCallHandler,
    MediaController.Listener,
    Player.Listener {
    private val channel = MethodChannel(messenger, "dev.abraham.libroam/player")
    private val handler = Handler(Looper.getMainLooper())

    /** Null until something is played, since connecting starts the service. */
    private var connection: ListenableFuture<MediaController>? = null

    /** Before that, Dart would miss what it is asked. */
    private var isAttached = false
    private val waiting = mutableListOf<() -> Unit>()

    /** Where a book was started, until its duration is known. */
    private var unverifiedStart: Long? = null

    /** Limits how much of the position is lost if Android kills the app. */
    private val sendRegularly =
        object : Runnable {
            override fun run() {
                sendState()
                handler.postDelayed(this, SAVE_INTERVAL_MS)
            }
        }

    init {
        channel.setMethodCallHandler(this)
    }

    override fun onMethodCall(
        call: MethodCall,
        result: MethodChannel.Result,
    ) {
        when (call.method) {
            "attach" -> {
                isAttached = true
                sendState()
                waiting.toList().also { waiting.clear() }.forEach { it() }
            }
            "play" -> play(call)
            "resume" -> withController(Util::handlePlayButtonAction)
            "pause" -> withController(Player::pause)
            // Without a connection, there is nothing to stop.
            "stop" -> if (connection != null) withController(::stop)
            "seekTo" -> {
                val position = (call.arguments as Number).toLong()
                withController { it.seekTo(position) }
            }
            else -> return result.notImplemented()
        }
        result.success(null)
    }

    private fun play(call: MethodCall) {
        val item = item(call.arguments as Map<*, *>)
        val start = start(call.arguments as Map<*, *>)
        withController {
            // The last chance to save where the listener was in the other book.
            sendState()
            unverifiedStart = start
            it.setMediaItem(item, start)
            it.prepare()
            it.play()
        }
    }

    /**
     * Asks Dart what was played last, and calls [onDone] with it, or null.
     *
     * If the player [willPlay] it, this has to follow along, since Dart didn't ask for it.
     */
    fun findLastPlayed(
        willPlay: Boolean,
        onDone: (MediaItemsWithStartPosition?) -> Unit,
    ) {
        if (!isAttached) {
            waiting += { findLastPlayed(willPlay, onDone) }
            return
        }
        channel.invokeMethod(
            "lastPlayed",
            null,
            object : MethodChannel.Result {
                override fun success(result: Any?) {
                    val last = result as Map<*, *>? ?: return onDone(null)
                    if (willPlay) withController {}
                    onDone(
                        MediaItemsWithStartPosition(listOf(playable(item(last))), 0, start(last)),
                    )
                }

                override fun error(
                    code: String,
                    message: String?,
                    details: Any?,
                ) = onDone(null)

                override fun notImplemented() = onDone(null)
            },
        )
    }

    private fun start(arguments: Map<*, *>) = (arguments["startMs"] as Number).toLong()

    private fun item(arguments: Map<*, *>): MediaItem {
        val uri = Uri.fromFile(File(arguments["path"] as String))
        val cover = arguments["coverPath"] as String?
        val metadata =
            MediaMetadata.Builder()
                .setTitle(arguments["title"] as String)
                .setArtist(arguments["authors"] as String)
                .setArtworkUri(cover?.let { Uri.fromFile(File(it)) })
                .setMediaType(MediaMetadata.MEDIA_TYPE_AUDIO_BOOK)
                .setExtras(
                    Bundle().apply {
                        putLongArray(CHAPTER_STARTS, arguments["chapterStartsMs"] as LongArray)
                    },
                ).build()
        return MediaItem.Builder()
            .setMediaId(arguments["isbn"] as String)
            .setMediaMetadata(metadata)
            .setRequestMetadata(
                MediaItem.RequestMetadata.Builder().setMediaUri(uri).build(),
            ).build()
    }

    private fun stop(controller: MediaController) {
        controller.stop()
        controller.clearMediaItems()
        channel.invokeMethod("state", null)
    }

    private fun withController(action: (MediaController) -> Unit) {
        val future =
            connection ?: MediaController.Builder(
                context,
                SessionToken(context, ComponentName(context, PlaybackService::class.java)),
            ).setListener(this).buildAsync().also { future ->
                connection = future
                future.addListener({ connected(future) }, context.mainExecutor)
            }
        future.addListener({ controller(future)?.let(action) }, context.mainExecutor)
    }

    private fun connected(future: ListenableFuture<MediaController>) {
        when (val controller = controller(future)) {
            // The next call tries again.
            null -> connection = null
            else -> controller.addListener(this)
        }
    }

    private fun controller(future: ListenableFuture<MediaController>): MediaController? =
        try {
            future.get()
        } catch (e: ExecutionException) {
            Log.e("libroam", "PLAYER_NOT_CONNECTED", e)
            null
        }

    /** The service stopped. */
    override fun onDisconnected(controller: MediaController) {
        connection = null
        handler.removeCallbacks(sendRegularly)
        channel.invokeMethod("state", null)
    }

    override fun onEvents(
        player: Player,
        events: Player.Events,
    ) {
        val isRelevant =
            events.containsAny(
                Player.EVENT_IS_PLAYING_CHANGED,
                Player.EVENT_POSITION_DISCONTINUITY,
                Player.EVENT_PLAYBACK_STATE_CHANGED,
                Player.EVENT_PLAYER_ERROR,
                Player.EVENT_TIMELINE_CHANGED,
            )
        if (!isRelevant) return
        startOverIfFinished(player)
        handler.removeCallbacks(sendRegularly)
        if (player.isPlaying) sendRegularly.run() else sendState()
    }

    /** Without this, playing a finished book again would end right away. */
    private fun startOverIfFinished(player: Player) {
        val start = unverifiedStart ?: return
        if (player.duration == C.TIME_UNSET) return
        unverifiedStart = null
        if (start >= player.duration - FINISHED_MS) player.seekTo(0)
    }

    private fun sendState() {
        val controller = connection?.takeIf { it.isDone }?.let(::controller) ?: return
        val item = controller.currentMediaItem ?: return
        channel.invokeMethod(
            "state",
            mapOf(
                "isbn" to item.mediaId,
                "title" to item.mediaMetadata.title?.toString().orEmpty(),
                "isPlaying" to controller.isPlaying,
                "positionMs" to controller.currentPosition,
                "durationMs" to controller.duration.takeIf { it != C.TIME_UNSET },
                "hasFailed" to (controller.playerError != null),
            ),
        )
    }

    private companion object {
        const val SAVE_INTERVAL_MS = 5_000L

        /** A book is finished when less than this is left. */
        const val FINISHED_MS = 1_000L
    }
}
