package kit

import java.time.Duration
import java.time.Instant

/**
 * What is known about somebody at one moment. Every date is on the clock of this phone, and is
 * obtained from an age: clocks of different phones, and of the server, are never compared.
 */
sealed interface Presence {
    /** They have not agreed yet: they still have to read my code. */
    data object NotAgreed : Presence

    /** They agreed, and then stopped. */
    data object Stopped : Presence

    /** Without the time of the server nobody can say how old the last signal is. */
    data object Undated : Presence

    /** Sharing, but nothing has arrived yet. */
    data object Waiting : Presence
    data class Live(override val seen: Instant) : Presence

    /** Too old to say where they are now. */
    data class Silent(override val seen: Instant) : Presence
    data class Paused(val since: Instant, val until: Instant?) : Presence

    /** The pause is over, but their phone has not said anything since. */
    data class PauseEnded(val at: Instant) : Presence

    /** Their phone does not have the permission to read its position. */
    data class Blocked(val since: Instant) : Presence

    /** When the last position was taken. */
    val seen: Instant? get() = null
    val isLive get() = this is Live

    /** Somebody who is paused or does not share is asked nothing. */
    val canBeAsked get() = this is Live || this is Silent || this == Waiting

    /** Old enough to be asked again when the map is opened, without anybody pressing anything. */
    fun isWorthAsking(isMoving: Boolean, now: Instant): Boolean {
        val seen = seen ?: return canBeAsked
        return Duration.between(seen, now) >= if (isMoving) OLD_MOVING else OLD_STILL
    }

    companion object {
        private val OLD_MOVING = Duration.ofMinutes(5)
        private val OLD_STILL = Duration.ofMinutes(15)
        private const val SILENCE_MOVING_S = 30 * 60L

        /** A still iPhone and one that is switched off look the same for a long time. */
        private fun silenceStillS(platform: Platform) = when (platform) {
            Platform.IOS -> 12 * 3_600L
            Platform.ANDROID -> 2 * 3_600L
        }

        /** [serverNow] is the time of the server at this moment, [now] the same moment on this phone. */
        internal fun of(person: Person, serverNow: Long?, now: Instant): Presence {
            val status = person.status ?: return if (person.hasAgreed) Stopped else NotAgreed
            val last = person.last
            if (status.state == SharingState.ACTIVE && last == null) return Waiting
            if (serverNow == null) return Undated
            fun here(moment: Long) = now.minusSeconds(gap(moment, serverNow))

            return when (status.state) {
                SharingState.BLOCKED -> Blocked(here(status.since))
                SharingState.PAUSED -> {
                    val until = status.until
                    if (until != null && until <= serverNow) {
                        PauseEnded(here(until))
                    } else {
                        Paused(here(status.since), until?.let { now.plusSeconds(gap(serverNow, it)) })
                    }
                }
                SharingState.ACTIVE -> {
                    if (last == null) return Waiting
                    val age = last.age(serverNow)
                    val seen = now.minusSeconds(age)
                    val limit = if (last.position.isMoving) SILENCE_MOVING_S else silenceStillS(person.card.platform)
                    if (age < limit) Live(seen) else Silent(seen)
                }
            }
        }
    }
}

/**
 * Seconds since the position was taken: the first part is measured by the server, the second by
 * the phone that sent it.
 */
private fun Received.age(serverNow: Long) = gap(receivedAt, serverNow) + gap(position.fixedAt, position.sentAt)

/**
 * Seconds from one moment to a later one: never negative, and ten years at most. The numbers come
 * from other phones, and nonsense must not stop this one.
 */
private fun gap(start: Long, end: Long): Long {
    if (end <= start) return 0
    val seconds = end - start
    // Below zero when the difference does not fit.
    return if (seconds < 0) LONGEST_GAP_S else minOf(seconds, LONGEST_GAP_S)
}

private const val LONGEST_GAP_S = 10 * 366 * 24 * 3_600L
