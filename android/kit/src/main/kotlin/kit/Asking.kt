package kit

import message.DeviceId
import java.time.Duration
import java.time.Instant

/**
 * The requests made to one person, as the screen tells them. Nobody promises an answer: the words
 * can only say what was asked, and when.
 */
@ConsistentCopyVisibility
data class Asking private constructor(
    val problem: Problem?,
    private val asked: Moment?,
    private val alerted: Moment?,
    private val answeredUntil: Instant?,
    private val isTravelling: Boolean,
) {
    constructor() : this(problem = null, asked = null, alerted = null, answeredUntil = null, isTravelling = false)

    sealed interface Step {
        data object Ready : Step
        data object Travelling : Step
        data class Waiting(val since: Instant) : Step
        data class Unanswered(val since: Instant) : Step
        data class Alerted(val at: Instant) : Step

        /** They answered the last request: until then the server passes on no other. */
        data class Answered(val until: Instant) : Step
    }

    enum class Problem {
        /** Their phone has an older version, or its system gives it no requests. */
        UNAVAILABLE,

        /** Their phone does not show notifications. */
        ALERTS_OFF,
        FAILED,
    }

    /** [date] is on the clock of this phone, [server] on the one of the server. */
    private data class Moment(val date: Instant, val server: Long)

    fun begin() = copy(isTravelling = true, problem = null, answeredUntil = null)

    /** The request never reached the server, or its answer was lost. */
    fun failed() = copy(isTravelling = false, problem = Problem.FAILED)

    /** [last] is the position already here. */
    fun took(answer: AskAnswer, isAlert: Boolean, last: Received? = null, serverNow: Long, now: Instant): Asking {
        val arrived = copy(isTravelling = false)
        return when (answer.result) {
            AskAnswer.Result.UNAVAILABLE -> arrived.copy(problem = if (isAlert) Problem.ALERTS_OFF else Problem.UNAVAILABLE)
            AskAnswer.Result.FAILED -> arrived.copy(problem = Problem.FAILED)
            AskAnswer.Result.SENT, AskAnswer.Result.RECENT -> {
                val server = answer.askedAt ?: serverNow
                // The number comes from outside: a day is already more than the server ever says.
                val age = if (server in (serverNow - DAY_S)..serverNow) serverNow - server else 0
                val moment = Moment(now.minusSeconds(age), server)
                val isAnswered = answer.result == AskAnswer.Result.RECENT && last != null && last.receivedAt >= server
                when {
                    isAlert -> arrived.copy(problem = null, alerted = moment)
                    isAnswered -> arrived.copy(problem = null, asked = null, answeredUntil = moment.date + ASK_AGAIN_AFTER)
                    else -> arrived.copy(problem = null, asked = moment)
                }
            }
        }
    }

    fun step(now: Instant): Step {
        if (isTravelling) return Step.Travelling
        if (alerted != null && Duration.between(alerted.date, now) < ALERT_AGAIN_AFTER) return Step.Alerted(alerted.date)
        if (answeredUntil != null && now < answeredUntil) return Step.Answered(answeredUntil)
        if (asked == null) return Step.Ready
        val elapsed = Duration.between(asked.date, now)
        return when {
            elapsed < PATIENCE -> Step.Waiting(asked.date)
            elapsed < ASK_AGAIN_AFTER -> Step.Unanswered(asked.date)
            else -> Step.Ready
        }
    }

    /** A request really left, and its answer has still to come. */
    fun isPending(now: Instant): Boolean = problem == null && when (step(now)) {
        is Step.Waiting, is Step.Unanswered, is Step.Alerted -> true
        Step.Ready, Step.Travelling, is Step.Answered -> false
    }

    /**
     * Both times are of the server. The time of the position itself would not do: a phone can hand
     * over one read a few seconds before the request.
     */
    fun isAnsweredBy(last: Received?): Boolean = asked != null && last != null && last.receivedAt >= asked.server

    private companion object {
        val PATIENCE: Duration = Duration.ofMinutes(2)

        /** The same limits as the server: before that, asking again would do nothing. */
        val ASK_AGAIN_AFTER: Duration = Duration.ofMinutes(20)
        val ALERT_AGAIN_AFTER: Duration = Duration.ofMinutes(30)
        const val DAY_S = 24 * 3_600L
    }
}

/** What the administrator of the server types to remove a lost phone. */
val DeviceId.code get() = hex.take(8)
