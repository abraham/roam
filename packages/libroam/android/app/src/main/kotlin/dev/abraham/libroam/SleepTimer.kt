package dev.abraham.libroam

import android.os.Handler
import android.os.SystemClock
import androidx.media3.common.C
import androidx.media3.common.Player

/**
 * Pauses after some time of playing, or where a chapter ends. Fades out before.
 *
 * Time only counts while something plays. The device is awake then, so a [Handler] is
 * on time also when the screen is off.
 */
class SleepTimer(
    private val handler: Handler,
    private val onChanged: () -> Unit,
    /** Called with the book and the position after pausing. */
    private val onPaused: (isbn: String, positionMs: Long) -> Unit,
) {
    private sealed interface Goal

    /** [since] is when it last started to play, and null while it doesn't. */
    private class Countdown(var leftMs: Long, var since: Long?) : Goal

    private class ChapterEnd(var positionMs: Long) : Goal

    private var goal: Goal? = null
    private var player: Player? = null

    /** When the player was paused, or null while it plays. */
    private var pausedAt: Long? = null
    private val nextTick = Runnable { tick() }

    val isActive get() = goal != null

    /** Null at the end of a chapter, or without a goal. */
    val leftMs: Long?
        get() = (goal as? Countdown)?.let(::left)?.coerceAtLeast(0)

    fun start(
        player: Player,
        durationMs: Long,
    ) = set(player, Countdown(durationMs, now().takeIf { player.isPlaying }))

    fun startUntilChapterEnds(player: Player) = set(player, ChapterEnd(chapterEnd(player)))

    private fun set(
        player: Player,
        goal: Goal,
    ) {
        this.goal = goal
        this.player = player
        pausedAt = if (player.isPlaying) null else now()
        tick()
        onChanged()
    }

    fun cancel() {
        if (goal == null) return
        clear()
        onChanged()
    }

    /** The service stopped, and the player with it. */
    fun forget() {
        player = null
        clear()
    }

    private fun clear() {
        goal = null
        handler.removeCallbacks(nextTick)
        player?.volume = 1f
        player = null
    }

    /**
     * Has to be called after everything that the player does, except for changes of the
     * volume. Those come from here, so they would lead back here without a break.
     */
    fun update(
        player: Player,
        events: Player.Events,
    ) {
        val goal = goal ?: return
        if (player.currentMediaItem == null || player.playbackState == Player.STATE_ENDED) {
            return cancel()
        }
        val now = now()
        if (player.isPlaying) {
            // The listener fell asleep, or did something else. This is another evening.
            if (pausedAt?.let { now - it > FORGET_AFTER_MS } == true) return cancel()
            pausedAt = null
        } else if (pausedAt == null) {
            pausedAt = now
        }
        when (goal) {
            is Countdown ->
                if (player.isPlaying != (goal.since != null)) {
                    goal.leftMs = left(goal)
                    goal.since = now.takeIf { player.isPlaying }
                }
            is ChapterEnd ->
                // Also when the length of another book is known.
                if (events.containsAny(
                        Player.EVENT_POSITION_DISCONTINUITY,
                        Player.EVENT_TIMELINE_CHANGED,
                    )
                ) {
                    goal.positionMs = chapterEnd(player)
                }
        }
        tick()
    }

    /** The end of the chapter comes sooner or later than before. */
    fun checkAgain() = tick()

    private fun tick() {
        handler.removeCallbacks(nextTick)
        val goal = goal ?: return
        val player = player ?: return
        val (left, fade) =
            when (goal) {
                is Countdown -> left(goal) to FADE_MS
                is ChapterEnd -> left(goal, player) to CHAPTER_FADE_MS
            }
        if (left <= 0) return pause(player)
        val volume = (left.toFloat() / fade).coerceAtMost(1f)
        if (player.volume != volume) player.volume = volume
        if (!player.isPlaying) return
        handler.postDelayed(nextTick, if (left > fade) left - fade else left.coerceAtMost(STEP_MS))
    }

    private fun pause(player: Player) {
        val isbn = player.currentMediaItem?.mediaId
        val position = player.currentPosition
        // First, since pausing calls update right away.
        goal = null
        player.pause()
        clear()
        onChanged()
        if (isbn != null) onPaused(isbn, position)
    }

    private fun left(goal: Countdown) = goal.leftMs - (goal.since?.let { now() - it } ?: 0)

    private fun left(
        goal: ChapterEnd,
        player: Player,
    ) = ((goal.positionMs - player.currentPosition) / player.playbackParameters.speed).toLong()

    /** The end of the book if there are no more chapters, where it stops anyway. */
    private fun chapterEnd(player: Player): Long {
        // After pausing at the end of a chapter, the player can be right before it.
        val position = player.currentPosition + AT_END_MS
        return chapterStarts(player.currentMediaItem).firstOrNull { it > position }
            ?: player.duration.takeIf { it != C.TIME_UNSET }
            ?: Long.MAX_VALUE
    }

    private fun now() = SystemClock.elapsedRealtime()

    private companion object {
        const val FADE_MS = 10_000L

        /** Short, since the chapter is still being read. */
        const val CHAPTER_FADE_MS = 2_000L
        const val STEP_MS = 100L
        const val AT_END_MS = 1_000L
        const val FORGET_AFTER_MS = 30 * 60_000L
    }
}
