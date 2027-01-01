package dev.abraham.roam

import android.app.PendingIntent
import android.content.Intent
import android.os.Handler
import androidx.annotation.OptIn
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.ForwardingSimpleBasePlayer
import androidx.media3.common.MediaItem
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.common.util.Util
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
 * Those only see the chapter that plays, through a [ChapterPlayer]. [PlayerChannel] tells
 * [player] what to play, which has the whole book.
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
        PlaybackService.player = player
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
        player = null
        session?.run {
            chapterPlayer.release()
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
    }

    companion object {
        /** Only for this app, and only while the service runs. */
        var player: Player? = null
            private set
    }
}

/** Where the chapters of an item start, in milliseconds. */
const val CHAPTER_STARTS = "dev.abraham.roam.CHAPTER_STARTS"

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
 * What Android and headsets see of a book: the chapter that plays, as if it was all there is.
 * A book without chapters is there as a whole.
 *
 * Next and previous lead to chapters, and the skip buttons go as far as [Skips] says, also
 * into another chapter.
 */
@OptIn(UnstableApi::class)
private class ChapterPlayer(player: Player) : ForwardingSimpleBasePlayer(player) {
    private class Chapter(val index: Int, val startMs: Long, val endMs: Long?) {
        val lengthMs = endMs?.let { it - startMs }

        /** As time in the chapter. */
        fun place(bookMs: Long) = (bookMs - startMs).coerceIn(0, lengthMs ?: Long.MAX_VALUE)
    }

    private val starts get() = chapterStarts(player.currentMediaItem)
    private val durationMs get() = player.duration.takeIf { it != C.TIME_UNSET }

    /** What the last state was about, which is what a position from outside is in. */
    private var shown: Chapter? = null

    private val handler = Handler(player.applicationLooper)

    /** The player says nothing when one chapter goes on into the next. */
    private val enterNext = Runnable { invalidateState() }

    fun updateSkips() = invalidateState()

    override fun getState(): State {
        val state = super.getState()
        val chapter = chapter()
        shown = chapter
        enterNextLater(chapter)
        val commands =
            state.availableCommands.buildUpon()
                .addIf(Player.COMMAND_SEEK_TO_PREVIOUS, chapter != null)
                .addIf(Player.COMMAND_SEEK_TO_NEXT, chapter != null)
        if (chapter == null) {
            commands.removeAll(Player.COMMAND_SEEK_TO_PREVIOUS, Player.COMMAND_SEEK_TO_NEXT)
        }
        // These are about whole books.
        commands.removeAll(
            Player.COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM,
            Player.COMMAND_SEEK_TO_NEXT_MEDIA_ITEM,
        )
        val builder =
            state.buildUpon()
                .setAvailableCommands(commands.build())
                .setSeekBackIncrementMs(Skips.backMs)
                .setSeekForwardIncrementMs(Skips.forwardMs)
        if (chapter != null) builder.show(chapter, state)
        return builder.build()
    }

    /** Each chapter is another item, so Android hears about its length and position. */
    private fun State.Builder.show(
        chapter: Chapter,
        state: State,
    ) {
        val item = player.currentMediaItem ?: return
        setPlaylist(
            listOf(
                MediaItemData.Builder(item.mediaId to chapter.index)
                    .setMediaItem(item)
                    .setMediaMetadata(player.mediaMetadata)
                    .setTracks(player.currentTracks)
                    .setIsSeekable(player.isCurrentMediaItemSeekable)
                    .setDurationUs(chapter.lengthMs?.let(Util::msToUs) ?: C.TIME_UNSET)
                    .build(),
            ),
        )
        setContentPositionMs { chapter.place(state.contentPositionMsSupplier.get()) }
        setContentBufferedPositionMs {
            chapter.place(state.contentBufferedPositionMsSupplier.get())
        }
        if (state.hasPositionDiscontinuity) {
            setPositionDiscontinuity(
                state.positionDiscontinuityReason,
                chapter.place(state.discontinuityPositionMs),
            )
        }
    }

    /** Null for a book without chapters. */
    private fun chapter(): Chapter? {
        val starts = starts
        if (starts.size <= 1) return null
        val index = starts.indexOfLast { it <= player.currentPosition }
        if (index < 0) return null
        val start = starts[index]
        // The file can be shorter than its chapters.
        val end = listOfNotNull(starts.getOrNull(index + 1), durationMs).minOrNull()
        return Chapter(index, start, end?.coerceAtLeast(start))
    }

    /** The device is awake while something plays, so a [Handler] is on time. */
    private fun enterNextLater(chapter: Chapter?) {
        handler.removeCallbacks(enterNext)
        if (chapter == null || !player.isPlaying) return
        val next = starts.getOrNull(chapter.index + 1) ?: return
        val left = (next - player.currentPosition) / player.playbackParameters.speed
        handler.postDelayed(enterNext, left.toLong().coerceAtLeast(MIN_WAIT_MS))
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
                // The given position would be one in the same chapter.
                Player.COMMAND_SEEK_BACK -> (now - Skips.backMs).coerceAtLeast(0)
                Player.COMMAND_SEEK_FORWARD ->
                    (now + Skips.forwardMs).coerceAtMost(durationMs ?: Long.MAX_VALUE)
                Player.COMMAND_SEEK_IN_CURRENT_MEDIA_ITEM, Player.COMMAND_SEEK_TO_MEDIA_ITEM ->
                    (shown?.startMs ?: 0) + positionMs.takeIf { it != C.TIME_UNSET }.orZero()
                else -> return super.handleSeek(mediaItemIndex, positionMs, seekCommand)
            }
        // There is no chapter after the last one.
        if (target != null) player.seekTo(target)
        return Futures.immediateVoidFuture()
    }

    override fun handleRelease(): ListenableFuture<*> {
        handler.removeCallbacks(enterNext)
        return super.handleRelease()
    }

    private fun Long?.orZero() = this ?: 0

    private companion object {
        /** Further into a chapter than this, previous leads to its start. Also in AppStore. */
        const val CHAPTER_START_MS = 3_000L

        /** In case the player isn't there yet when it should be. */
        const val MIN_WAIT_MS = 10L
    }
}
