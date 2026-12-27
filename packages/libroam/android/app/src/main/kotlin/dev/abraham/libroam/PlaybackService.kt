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
import androidx.media3.session.DefaultMediaNotificationProvider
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
    private lateinit var chapterPlayer: ChapterPlayer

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
                .build()
        chapterPlayer = ChapterPlayer(player)
        val openApp =
            PendingIntent.getActivity(
                this,
                0,
                Intent(this, MainActivity::class.java),
                PendingIntent.FLAG_IMMUTABLE,
            )
        session =
            MediaSession.Builder(this, chapterPlayer)
                .setCallback(Callback())
                .setSessionActivity(openApp)
                .setMediaButtonPreferences(skipButtons())
                .build()
        setMediaNotificationProvider(
            DefaultMediaNotificationProvider(this).apply { setSmallIcon(R.drawable.ic_notification) },
        )
        Skips.onChanged = {
            chapterPlayer.updateSkips()
            session?.setMediaButtonPreferences(skipButtons())
        }
    }

    private fun skipButtons(): List<CommandButton> {
        val back = Skips.backMs / 1000
        val forward = Skips.forwardMs / 1000
        // Media3 has numbers for some only.
        val backIcon =
            when (back) {
                5L -> CommandButton.ICON_SKIP_BACK_5
                10L -> CommandButton.ICON_SKIP_BACK_10
                15L -> CommandButton.ICON_SKIP_BACK_15
                30L -> CommandButton.ICON_SKIP_BACK_30
                else -> CommandButton.ICON_SKIP_BACK
            }
        val forwardIcon =
            when (forward) {
                5L -> CommandButton.ICON_SKIP_FORWARD_5
                10L -> CommandButton.ICON_SKIP_FORWARD_10
                15L -> CommandButton.ICON_SKIP_FORWARD_15
                30L -> CommandButton.ICON_SKIP_FORWARD_30
                else -> CommandButton.ICON_SKIP_FORWARD
            }
        return listOf(
            CommandButton.Builder(backIcon)
                .setPlayerCommand(Player.COMMAND_SEEK_BACK)
                .setDisplayName(getString(R.string.skip_back, back))
                .setSlots(CommandButton.SLOT_BACK)
                .build(),
            CommandButton.Builder(forwardIcon)
                .setPlayerCommand(Player.COMMAND_SEEK_FORWARD)
                .setDisplayName(getString(R.string.skip_forward, forward))
                .setSlots(CommandButton.SLOT_FORWARD)
                .build(),
        )
    }

    /** Other apps can only control it if Android lets them control all media. */
    override fun onGetSession(controllerInfo: MediaSession.ControllerInfo): MediaSession? =
        session.takeIf { controllerInfo.isTrusted || controllerInfo.packageName == packageName }

    override fun onDestroy() {
        Skips.onChanged = {}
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
                    if (isForPlayback) mediaSession.player.setPlaybackSpeed(last.speed)
                    future.set(last.items)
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

fun chapterStarts(item: MediaItem?): LongArray =
    item?.mediaMetadata?.extras?.getLongArray(CHAPTER_STARTS) ?: LongArray(0)

/** How far the skip buttons go. Dart says so when it starts, and on every change. */
object Skips {
    var backMs = 15_000L
        private set
    var forwardMs = 30_000L
        private set
    var onChanged: () -> Unit = {}

    fun set(
        backMs: Long,
        forwardMs: Long,
    ) {
        this.backMs = backMs
        this.forwardMs = forwardMs
        onChanged()
    }
}

/**
 * Makes next and previous lead to chapters, for headsets and Android's controls. A book is
 * one item, so they would do nothing, or throw the listener back to its start.
 *
 * Also skips as far as [Skips] says, which ExoPlayer can't change once it is built.
 */
@OptIn(UnstableApi::class)
private class ChapterPlayer(player: Player) : ForwardingSimpleBasePlayer(player) {
    private val starts get() = chapterStarts(player.currentMediaItem)

    fun updateSkips() = invalidateState()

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
        return state.buildUpon()
            .setAvailableCommands(commands.build())
            .setSeekBackIncrementMs(Skips.backMs)
            .setSeekForwardIncrementMs(Skips.forwardMs)
            .build()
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
                Player.COMMAND_SEEK_BACK, Player.COMMAND_SEEK_FORWARD -> positionMs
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
