package kit

import java.time.Instant
import java.time.ZoneId
import java.time.ZonedDateTime
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotEquals
import kotlin.test.assertTrue

private val rome = ZoneId.of("Europe/Rome")
private fun date(day: Int, hour: Int, minute: Int = 0): Instant = ZonedDateTime.of(2027, 1, day, hour, minute, 0, 0, rome).toInstant()
private val now = date(12, 14, 32)

private fun PersonStatus.words() = listOf(title, time, sentence)
private fun PersonStatus.facts() = facts.map { it.label to it.value }

class ItalianTest {
    private fun status(presence: Presence, moving: Boolean = false, battery: Int? = 62): PersonStatus {
        val sent = position(counter = 1, isMoving = moving).copy(battery = battery, accuracyM = 143)
        return PersonStatus.of(presence, Received(sent, receivedAt = 0), Wording(Language.ITALIAN, now, rome))
    }

    @Test
    fun live() {
        val moving = status(Presence.Live(date(12, 14, 31)), moving = true)
        assertEquals(listOf("In movimento", "1 min fa", "In movimento, 1 minuto fa"), moving.words())
        assertEquals(listOf("Posizione delle" to "14:31", "Può trovarsi entro" to "150 m", "Batteria" to "62%"), moving.facts())
        assertEquals("adesso", status(Presence.Live(now), moving = true).time)
        val still = status(Presence.Live(date(12, 14, 5)))
        assertEquals(listOf("In sosta", "14:05", "In sosta, segnale delle 14:05"), still.words())
        assertEquals("In sosta, segnale dell'1:05", status(Presence.Live(date(12, 1, 5))).sentence)
        assertEquals("ieri alle 22:10", status(Presence.Live(date(11, 22, 10))).time)
        assertEquals("Posizione di" to "ieri alle 22:10", status(Presence.Live(date(11, 22, 10))).facts().first())
        assertEquals("In sosta, segnale dell'8 gennaio", status(Presence.Live(date(8, 22, 10))).sentence)
        assertEquals("In sosta, segnale del 9 gennaio", status(Presence.Live(date(9, 22, 10))).sentence)
    }

    /** Everything is in the past tense: it no longer says where they are. */
    @Test
    fun silent() {
        val night = status(Presence.Silent(date(12, 1, 50)), battery = null)
        assertEquals(listOf("Nessun segnale recente", "dall'1:50", "Nessun segnale dall'1:50"), night.words())
        assertEquals(listOf("Ultimo segnale" to "1:50", "In quel momento era entro" to "150 m"), night.facts())
        assertEquals("dalle 22:10 di ieri", status(Presence.Silent(date(11, 22, 10))).time)
        assertEquals("Batteria in quel momento" to "62%", status(Presence.Silent(date(11, 22, 10))).facts().last())
        assertEquals("dall'8 gennaio", status(Presence.Silent(date(8, 22, 10))).time)
        assertEquals("dal 9 gennaio", status(Presence.Silent(date(9, 22, 10))).time)
    }

    @Test
    fun pauses() {
        val since = date(12, 13)
        assertEquals("fino alle 15:32", status(Presence.Paused(since, date(12, 15, 32))).time)
        assertEquals("In pausa dalle 13:00, fino a domani alle 8:00", status(Presence.Paused(since, date(13, 8))).sentence)
        assertEquals("dalle 13:00", status(Presence.Paused(since, null)).time)
        assertEquals("fino al 20 gennaio", status(Presence.Paused(since, date(20, 8))).time)
        val ended = status(Presence.PauseEnded(since))
        assertEquals("Pausa finita alle 13:00, la posizione non è ancora arrivata", ended.sentence)
        assertTrue(ended.facts.isEmpty())
    }

    @Test
    fun unknownAgeIsSaid() {
        val unknown = status(Presence.Undated)
        assertEquals("Ultimo segnale: ora sconosciuta", unknown.title)
        assertEquals("", unknown.time)
        assertEquals("Per sapere a quando risale l'ultimo segnale serve la connessione", unknown.sentence)
        assertTrue(unknown.facts.isEmpty())
    }

    @Test
    fun distancesAreNeverRoundedDown() {
        val expected = listOf(
            0L to "10 m", 80L to "80 m", 81L to "90 m", 995L to "1 km", 1_000L to "1 km", 1_401L to "1,5 km", 12_000L to "12 km",
        )
        for ((metres, text) in expected) assertEquals(text, Wording.distance(metres, Language.ITALIAN))
    }

    @Test
    fun namesAndNumbers() {
        fun list(vararg names: String) = Wording.list(names.toList(), Language.ITALIAN)
        assertEquals(listOf("", "Marco"), listOf(list(), list("Marco")))
        assertEquals("Marco, Anna e Giulia", list("Marco", "Anna", "Giulia"))
        assertEquals("Marco ed Elena", list("Marco", "Elena"))
        assertEquals(listOf("una", "tre", "12"), listOf(1, 3, 12).map { Wording.count(it, Language.ITALIAN) })
        assertEquals("uno", Wording.count(1, Language.ITALIAN, feminine = false))
    }

    /** In Italian the clock always has 24 hours, whatever the phone does. */
    @Test
    fun onAnAmericanPhone() {
        val words = Wording(Language.ITALIAN, now, rome, Habits(twelveHours = true, monthFirst = true))
        assertEquals("dalle 22:10 di ieri", words.from(date(11, 22, 10)))
        assertEquals("dall'8 gennaio", words.from(date(8, 22, 10)))
    }
}

class EnglishTest {
    private fun status(presence: Presence, moving: Boolean = false, habits: Habits = Habits()): PersonStatus {
        val sent = position(counter = 1, isMoving = moving).copy(battery = 62, accuracyM = 1_401)
        return PersonStatus.of(presence, Received(sent, receivedAt = 0), Wording(Language.ENGLISH, now, rome, habits))
    }

    /** The first of the two that the phone knows. Whoever reads neither gets English. */
    @Test
    fun automaticFollowsThePhone() {
        val expected = listOf(
            listOf("it-IT", "en-GB") to Language.ITALIAN, listOf("en-US", "it-IT") to Language.ENGLISH,
            listOf("fr-FR", "it-CH") to Language.ITALIAN, listOf("de-DE") to Language.ENGLISH, emptyList<String>() to Language.ENGLISH,
        )
        for ((phone, language) in expected) assertEquals(language, Language.preferred(phone))
    }

    @Test
    fun live() {
        val moving = status(Presence.Live(date(12, 14, 31)), moving = true)
        assertEquals(listOf("Moving", "1 min ago", "Moving, 1 minute ago"), moving.words())
        assertEquals(listOf("Updated" to "14:31", "May be within" to "1.5 km", "Battery" to "62%"), moving.facts())
        assertEquals("now", status(Presence.Live(now), moving = true).time)
        assertEquals(
            listOf("Not moving", "14:05", "Not moving, signal from 14:05"), status(Presence.Live(date(12, 14, 5))).words(),
        )
        assertEquals("Not moving, signal from yesterday at 22:10", status(Presence.Live(date(11, 22, 10))).sentence)
        assertEquals("Not moving, signal from 3 January", status(Presence.Live(date(3, 22, 10))).sentence)
        assertEquals("Updated" to "on 3 January", status(Presence.Live(date(3, 22, 10))).facts().first())
    }

    @Test
    fun silentAndPaused() {
        assertEquals("No signal since 1:50", status(Presence.Silent(date(12, 1, 50))).sentence)
        assertEquals("since 22:10 yesterday", status(Presence.Silent(date(11, 22, 10))).time)
        assertEquals(
            listOf("Last signal", "At that time within", "Battery at that time"),
            status(Presence.Silent(date(11, 22, 10))).facts().map { it.first },
        )
        assertEquals("since 8 January", status(Presence.Silent(date(8, 22, 10))).time)
        assertEquals("until 15:32", status(Presence.Paused(date(12, 13), date(12, 15, 32))).time)
        assertEquals(
            "Paused since 13:00, until tomorrow at 8:00", status(Presence.Paused(date(12, 13), date(13, 8))).sentence,
        )
        assertEquals("Pause ended at 13:00, no location has arrived yet", status(Presence.PauseEnded(date(12, 13))).sentence)
    }

    /** Hours and dates are written as the phone writes them. The time never breaks in two lines. */
    @Test
    fun americanPhones() {
        val american = Habits(twelveHours = true, monthFirst = true)
        fun time(presence: Presence) = status(presence, habits = american).time
        assertEquals("since 10:10\u00A0PM yesterday", time(Presence.Silent(date(11, 22, 10))))
        assertEquals("since 12:05\u00A0AM", time(Presence.Silent(date(12, 0, 5))))
        assertEquals("12:05\u00A0PM", time(Presence.Live(date(12, 12, 5))))
        assertEquals("since January 8", time(Presence.Silent(date(8, 22, 10))))
        assertEquals(listOf(true, false), listOf("US", "GB").map { Habits.of(it, twelveHours = false).monthFirst })
    }

    @Test
    fun namesAndNumbers() {
        assertEquals("Marco and Elena", Wording.list(listOf("Marco", "Elena"), Language.ENGLISH))
        assertEquals(listOf("one", "three", "12"), listOf(1, 3, 12).map { Wording.count(it, Language.ENGLISH) })
    }
}

class TroubleTest {
    private val good = Permissions(Permissions.Location.ALWAYS, isPrecise = true, isLocationOn = true, isBatteryFree = true)

    private fun all(
        permissions: Permissions = good, sending: Sharing.Problem? = null, reading: PairingProblem? = null,
        unreadable: Boolean = false, goodbyesPending: Boolean = false,
    ) = Trouble.all(permissions, sending, reading, unreadable, goodbyesPending)

    @Test
    fun nothingToFix() = assertTrue(all().isEmpty())

    @Test
    fun eachTroubleIsFound() {
        assertEquals(listOf(Trouble.APPROXIMATE), all(good.copy(isPrecise = false)))
        assertEquals(listOf(Trouble.BATTERY_LIMITED), all(good.copy(isBatteryFree = false)))
        assertEquals(listOf(Trouble.LOCATION_OFF), all(good.copy(isLocationOn = false)))
        assertEquals(listOf(Trouble.ONLY_WHILE_USING), all(good.copy(location = Permissions.Location.WHILE_USING)))
        // Without any permission, precision means nothing.
        assertEquals(listOf(Trouble.NO_LOCATION), all(good.copy(location = Permissions.Location.NEVER, isPrecise = false)))
        assertEquals(listOf(Trouble.NOT_REGISTERED), all(sending = Sharing.Problem.NotRegistered, reading = PairingProblem.NotRegistered))
        assertEquals(listOf(Trouble.STORAGE), all(sending = Sharing.Problem.Storage))
        val silent = PairingProblem.Server(ServerError.Unreachable)
        assertEquals(listOf(Trouble.SERVER_UNREACHABLE), all(sending = Sharing.Problem.Server(ServerError.Broken), reading = silent))
        assertEquals(listOf(Trouble.SERVER_UNREACHABLE), all(reading = silent))
        assertEquals(listOf(Trouble.MUST_UPDATE), all(unreadable = true))
        assertEquals(listOf(Trouble.GOODBYE_PENDING), all(goodbyesPending = true))
    }

    /** The server deletes the position of a phone without the permission, and answers nothing about the others. */
    @Test
    fun theWorstComesFirst() {
        val found = all(good.copy(location = Permissions.Location.WHILE_USING, isBatteryFree = false), Sharing.Problem.NotRegistered)
        assertEquals(listOf(Trouble.NOT_REGISTERED, Trouble.ONLY_WHILE_USING, Trouble.BATTERY_LIMITED), found)
    }

    @Test
    fun everyTroubleIsTranslated() {
        for (trouble in Trouble.entries) {
            assertNotEquals(trouble.title(Language.ITALIAN), trouble.title(Language.ENGLISH))
            assertNotEquals(trouble.detail(Language.ITALIAN), trouble.detail(Language.ENGLISH))
        }
    }
}
