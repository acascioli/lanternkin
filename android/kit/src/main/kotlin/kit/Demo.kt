package kit

import message.Contact
import message.DeviceId
import message.Position
import java.time.Duration
import java.time.Instant
import kotlin.math.roundToInt

/**
 * Three made-up people in the centre of Rome, to see how the app works without a server and
 * without sharing anything. Everything comes from the time that has passed: there is no network here.
 */
class Demo(private val start: Instant) {
    data class Member(val person: Person, val presence: Presence)

    private class Character(
        number: Int,
        val name: String,
        val platform: Platform,
        val figure: Figure?,
        val battery: Int,
        val accuracyM: Long,
        /** How old the last position is at the beginning. Null: walking, with a new one every few seconds. */
        val age: Duration?,
        val place: Place = Place.of(0.0, 0.0),
        val answers: Boolean = true,
    ) {
        val id = DeviceId.fromBytes(ByteArray(DeviceId.SIZE) { number.toByte() })
        val card = checkNotNull(PersonCard.of(Contact(id, ByteArray(32) { number.toByte() }), name, platform))
    }

    private val answered = mutableMapOf<DeviceId, Instant>()
    private val gone = mutableSetOf<DeviceId>()

    fun people(now: Instant): List<Member> = CHARACTERS.filter { it.id !in gone }.map { character ->
        val (place, moment) = whereabouts(character, now)
        val time = moment.epochSecond
        val since = start - Duration.ofDays(40)
        val person = Person(
            character.card, since, lastCounter = time,
            last = Received(
                Position(
                    isMoving = character.age == null, character.battery, counter = time, fixedAt = time, sentAt = time,
                    (place.lat * 1e7).roundToInt(), (place.lon * 1e7).roundToInt(), character.accuracyM,
                ),
                receivedAt = time,
            ),
            figureNumber = character.figure?.number, status = PeerStatus(SharingState.ACTIVE, since.epochSecond), hasAgreed = true,
        )
        Member(person, Presence.of(person, serverNow = now.epochSecond, now))
    }

    /** What a server would say. The answer, if there is one, is in [people] a moment later. */
    fun ask(id: DeviceId, now: Instant): AskAnswer {
        if (CHARACTERS.any { it.id == id && it.answers }) answered[id] = now + ANSWERS_AFTER
        return AskAnswer(id, AskAnswer.Result.SENT, askedAt = now.epochSecond)
    }

    fun leave(id: DeviceId) {
        gone += id
    }

    private fun whereabouts(character: Character, now: Instant): Pair<Place, Instant> {
        if (character.age == null) {
            val elapsed = maxOf(0, Duration.between(start, now).seconds) / EVERY_S * EVERY_S
            val lap = (elapsed + HEAD_S) % (2 * WALK_S) / WALK_S
            val part = if (lap > 1) 2 - lap else lap
            val place = Place.of(FROM.lat + (TO.lat - FROM.lat) * part, FROM.lon + (TO.lon - FROM.lon) * part)
            return place to start.plusSeconds(elapsed)
        }
        return character.place to (answered[character.id]?.takeIf { it <= now } ?: (start - character.age))
    }

    companion object {
        /** Where whoever tries the app is shown: beside the Trevi fountain, not where they really are. */
        val MY_PLACE = Place.of(41.9009, 12.4833)
        internal val ANSWERS_AFTER: Duration = Duration.ofSeconds(3)

        private val CHARACTERS = listOf(
            Character(0xE1, "Emma", Platform.IOS, figure = null, battery = 76, accuracyM = 12, age = null),
            Character(
                0x1E, "Leo", Platform.IOS, Figure.DRAGON, battery = 48, accuracyM = 25, age = Duration.ofMinutes(4),
                place = Place.of(41.8955, 12.4722),
            ),
            // Switched off: the app must show how it tells an old position from a new one.
            Character(
                0xA0, "Nora", Platform.ANDROID, figure = null, battery = 9, accuracyM = 40, age = Duration.ofHours(3),
                place = Place.of(41.8885, 12.4650), answers = false,
            ),
        )

        /** Via del Corso, which is straight, from Piazza del Popolo to Piazza Venezia and back. */
        private val FROM = Place.of(41.9098, 12.4768)
        private val TO = Place.of(41.8970, 12.4817)
        private const val WALK_S = 1_140.0

        /** Already on the way when the demonstration begins. */
        private const val HEAD_S = 400
        private const val EVERY_S = 10L
    }
}
