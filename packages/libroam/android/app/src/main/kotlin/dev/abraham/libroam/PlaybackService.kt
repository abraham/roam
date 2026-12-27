package dev.abraham.libroam

import android.app.PendingIntent
import android.content.Intent
import androidx.annotation.OptIn
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.ForwardingSimpleBasePlayer
import androidx.media3.common.MediaItem
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.session.CommandButton
import androidx.media3.session.MediaSession
import androidx.media3.session.MediaSession.MediaItemsWithStartPosition
import androidx.media3.session.MediaSessionService
import com.google.common.util.concurrent.Futures
import com.google.common.util.concurrent.ListenableFuture
import com.google.common.util.concurrent.SettableFuture

/**
 * Plays audio, and lets the notification, lock screen, and headsets control it.
 *
 * Knows nothing about books. [PlayerChannel] tells it what to play.
 */
@OptIn(UnstableApi::class)
class PlaybackService : MediaSessionService() {
    private var session: MediaSession? = null

    override fun onCreate() {
        super.onCreate()
        val speech =
            AudioAttributes.Builder()
                .setUsage(C.USAGE_MEDIA)
                .setContentType(C.AUDIO_CONTENT_TYPE_SPEECH)
                .build()
        val player =
            ExoPlayer.Builder(this)
                .setAudioAttributes(speech, /* handleAudioFocus= */ true)
                .setHandleAudioBecomingNoisy(true)
                .setWakeMode(C.WAKE_MODE_LOCAL)
                // Also in AppStore.
                .setSeekBackIncrementMs(15_000)
                .setSeekForwardIncrementMs(30_000)
                .build()
        val openApp =
            PendingIntent.getActivity(
                this,
                0,
                Intent(this, MainActivity::class.java),
                PendingIntent.FLAG_IMMUTABLE,
            )
        session =
            MediaSession.Builder(this, ChapterPlayer(player))
                .setCallback(Callback())
                .setSessionActivity(openApp)
                .setMediaButtonPreferences(
                    listOf(
                        CommandButton.Builder(CommandButton.ICON_SKIP_BACK_15)
                            .setPlayerCommand(Player.COMMAND_SEEK_BACK)
                            .setDisplayName(getString(R.string.skip_back))
                            .setSlots(CommandButton.SLOT_BACK)
                            .build(),
                        CommandButton.Builder(CommandButton.ICON_SKIP_FORWARD_30)
                            .setPlayerCommand(Player.COMMAND_SEEK_FORWARD)
                            .setDisplayName(getString(R.string.skip_forward))
                            .setSlots(CommandButton.SLOT_FORWARD)
                            .build(),
                    ),
                )
                .build()
    }

    /** Other apps can only control it if Android lets them control all media. */
    override fun onGetSession(controllerInfo: MediaSession.ControllerInfo): MediaSession? =
        session.takeIf { controllerInfo.isTrusted || controllerInfo.packageName == packageName }

    override fun onDestroy() {
        session?.run {
            player.release()
            release()
        }
        session = null
        super.onDestroy()
    }

    private inner class Callback : MediaSession.Callback {
        /** The last book, for a headset or Android's controls while nothing is loaded. */
        override fun onPlaybackResumption(
            mediaSession: MediaSession,
            controller: MediaSession.ControllerInfo,
            isForPlayback: Boolean,
        ): ListenableFuture<MediaItemsWithStartPosition> {
            val future = SettableFuture.create<MediaItemsWithStartPosition>()
            DartRuntime.start(applicationContext)
            DartRuntime.player.findLastPlayed(willPlay = isForPlayback) { last ->
                if (last == null) {
                    future.setException(IllegalStateException("Nothing to continue"))
                } else {
                    future.set(last)
                }
            }
            return future
        }

        /** Controllers can't send where a file is, except as a request like this. */
        override fun onAddMediaItems(
            mediaSession: MediaSession,
            controller: MediaSession.ControllerInfo,
            mediaItems: List<MediaItem>,
        ): ListenableFuture<List<MediaItem>> {
            if (controller.packageName != packageName) {
                return Futures.immediateFailedFuture(SecurityException())
            }
            return Futures.immediateFuture(mediaItems.map(::playable))
        }
    }
}

/** An item with its file where the player looks for it. */
fun playable(item: MediaItem): MediaItem =
    item.buildUpon().setUri(item.requestMetadata.mediaUri).build()

/** Where the chapters of an item start, in milliseconds. */
const val CHAPTER_STARTS = "dev.abraham.libroam.CHAPTER_STARTS"

/**
 * Makes next and previous lead to chapters, for headsets and Android's controls. A book is
 * one item, so they would do nothing, or throw the listener back to its start.
 */
@OptIn(UnstableApi::class)
private class ChapterPlayer(player: Player) : ForwardingSimpleBasePlayer(player) {
    private val starts: LongArray
        get() =
            player.currentMediaItem?.mediaMetadata?.extras?.getLongArray(CHAPTER_STARTS)
                ?: LongArray(0)

    override fun getState(): State {
        val state = super.getState()
        val commands =
            state.availableCommands.buildUpon()
                .addIf(Player.COMMAND_SEEK_TO_PREVIOUS, starts.size > 1)
                .addIf(Player.COMMAND_SEEK_TO_NEXT, starts.size > 1)
        if (starts.size <= 1) {
            commands.removeAll(Player.COMMAND_SEEK_TO_PREVIOUS, Player.COMMAND_SEEK_TO_NEXT)
        }
        // These are about whole books.
        commands.removeAll(
            Player.COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM,
            Player.COMMAND_SEEK_TO_NEXT_MEDIA_ITEM,
        )
        return state.buildUpon().setAvailableCommands(commands.build()).build()
    }

    override fun handleSeek(
        mediaItemIndex: Int,
        positionMs: Long,
        seekCommand: Int,
    ): ListenableFuture<*> {
        val now = player.currentPosition
        val target =
            when (seekCommand) {
                Player.COMMAND_SEEK_TO_NEXT -> starts.firstOrNull { it > now }
                Player.COMMAND_SEEK_TO_PREVIOUS ->
                    starts.lastOrNull { it <= now - CHAPTER_START_MS } ?: 0
                else -> return super.handleSeek(mediaItemIndex, positionMs, seekCommand)
            }
        // There is no chapter after the last one.
        if (target != null) player.seekTo(target)
        return Futures.immediateVoidFuture()
    }

    private companion object {
        /** Further into a chapter than this, previous leads to its start. Also in AppStore. */
        const val CHAPTER_START_MS = 3_000L
    }
}
