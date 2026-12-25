package kit

import message.Identity
import java.time.Instant
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

private val start: Instant = Instant.ofEpochSecond(50_000)

/** The clock of the server is another one. */
private const val SERVER_START = 9_000L

private fun answer(result: AskAnswer.Result, askedAt: Long? = SERVER_START) = AskAnswer(Identity.create().id, result, askedAt)

class AskingTest {
    private val sent = Asking().took(answer(AskAnswer.Result.SENT), isAlert = false, serverNow = SERVER_START, now = start)
    private fun after(seconds: Long): Instant = start.plusSeconds(seconds)

    @Test
    fun aRequestIsFirstOnItsWayAndThenWaits() {
        assertEquals(Asking.Step.Ready, Asking().step(start))
        assertEquals(Asking.Step.Travelling, Asking().begin().step(start))
        assertEquals(Asking.Step.Waiting(start), sent.step(after(119)))
        assertTrue(sent.isPending(after(119)))
    }

    @Test
    fun afterTwoMinutesNobodyHasAnswered() = assertEquals(Asking.Step.Unanswered(start), sent.step(after(120)))

    @Test
    fun theServerAllowsAnotherOneAfterTwentyMinutes() {
        assertEquals(Asking.Step.Unanswered(start), sent.step(after(1_199)))
        assertEquals(Asking.Step.Ready, sent.step(after(1_200)))
    }

    /** Somebody else asked ten minutes ago: that request counts for me too. */
    @Test
    fun anEarlierRequestKeepsItsTime() {
        val earlier = answer(AskAnswer.Result.RECENT, SERVER_START - 600)
        val asking = Asking().took(earlier, isAlert = false, serverNow = SERVER_START, now = start)
        assertEquals(Asking.Step.Unanswered(after(-600)), asking.step(start))
    }

    /** The numbers come from the server, and nonsense must not stop the app. */
    @Test
    fun impossibleTimesCountAsNow() {
        val (first, last) = Long.MIN_VALUE to Long.MAX_VALUE
        for ((now, askedAt) in listOf(last to first, last to -1L, first to last, 0L to first)) {
            val answer = answer(AskAnswer.Result.SENT, askedAt)
            assertEquals(Asking.Step.Waiting(start), Asking().took(answer, isAlert = false, serverNow = now, now = start).step(start))
            assertEquals(Asking.Step.Alerted(start), Asking().took(answer, isAlert = true, serverNow = now, now = start).step(start))
        }
    }

    @Test
    fun anAlertIsToldForHalfAnHour() {
        val alert = answer(AskAnswer.Result.SENT, SERVER_START + 300)
        val asking = sent.took(alert, isAlert = true, serverNow = SERVER_START + 300, now = after(300))
        assertEquals(Asking.Step.Alerted(after(300)), asking.step(after(300)))
        assertEquals(Asking.Step.Alerted(after(300)), asking.step(after(2_099)))
        assertEquals(Asking.Step.Ready, asking.step(after(2_100)))
    }

    @Test
    fun aRefusalSaysWhyAndTheNextRequestForgetsIt() {
        val refused = Asking().took(answer(AskAnswer.Result.UNAVAILABLE, null), isAlert = false, serverNow = SERVER_START, now = start)
        assertEquals(Asking.Problem.UNAVAILABLE, refused.problem)
        assertEquals(Asking.Step.Ready, refused.step(start))
        assertNull(refused.begin().problem)
    }

    /** The first request stays on the screen, with the reason why the alert did not leave. */
    @Test
    fun aPhoneWithoutNotificationsRefusesOnlyTheAlert() {
        val refused = sent.begin()
            .took(answer(AskAnswer.Result.UNAVAILABLE, null), isAlert = true, serverNow = SERVER_START + 200, now = after(200))
        assertEquals(Asking.Problem.ALERTS_OFF, refused.problem)
        assertEquals(Asking.Step.Unanswered(start), refused.step(after(200)))
    }

    @Test
    fun aRequestLostOnTheWayCanBeRepeated() {
        val lost = Asking().begin().failed()
        assertEquals(Asking.Step.Ready, lost.step(start))
        assertEquals(Asking.Problem.FAILED, lost.problem)
    }

    @Test
    fun onlyAPositionThatArrivedLaterIsAnAnswer() {
        val before = Received(position(counter = 1), receivedAt = SERVER_START - 1)
        // Read a moment before the request, by the clock of that phone: it is an answer all the same.
        val after = Received(position(counter = 2, fixedAt = 0, sentAt = 40), receivedAt = SERVER_START + 20)
        assertFalse(Asking().isAnsweredBy(after))
        assertFalse(sent.isAnsweredBy(null))
        assertFalse(sent.isAnsweredBy(before))
        assertTrue(sent.isAnsweredBy(after))
    }

    /** Without this the button could be pressed, and nothing at all would happen. */
    @Test
    fun whoHasJustAnsweredCanBeAskedAgainLater() {
        val last = Received(position(counter = 1), receivedAt = SERVER_START - 290)
        val recent = answer(AskAnswer.Result.RECENT, SERVER_START - 300)
        val asking = Asking().took(recent, isAlert = false, last = last, serverNow = SERVER_START, now = start)
        assertEquals(Asking.Step.Answered(after(900)), asking.step(start))
        // It must stay on the screen, though the answer is there.
        assertFalse(asking.isAnsweredBy(last))
        assertEquals(Asking.Step.Ready, asking.step(after(900)))
    }

    @Test
    fun openingTheMapAsksOnlyForOldPositions() {
        for ((isMoving, age, expected) in listOf(
            Triple(true, 299L, false), Triple(true, 300L, true), Triple(false, 899L, false), Triple(false, 900L, true),
        )) {
            assertEquals(expected, Presence.Live(after(-age)).isWorthAsking(isMoving, start))
            assertEquals(expected, Presence.Silent(after(-age)).isWorthAsking(isMoving, start))
        }
    }

    @Test
    fun nothingIsAskedToWhoDoesNotShare() {
        val quiet = listOf(
            Presence.NotAgreed, Presence.Stopped, Presence.Undated, Presence.Paused(start, null),
            Presence.PauseEnded(start), Presence.Blocked(start),
        )
        assertTrue(quiet.none { it.canBeAsked || it.isWorthAsking(isMoving = false, now = start) })
        assertTrue(Presence.Waiting.canBeAsked && Presence.Waiting.isWorthAsking(isMoving = false, now = start))
    }
}
