package kit

import java.time.Duration
import java.time.Instant
import java.time.ZoneId
import java.time.temporal.ChronoUnit

/** How this phone writes hours and dates, whatever the language of the app. They only count in English. */
data class Habits(val twelveHours: Boolean = false, val monthFirst: Boolean = false) {
    companion object {
        /** [region] is the one of the phone, as in "US". */
        fun of(region: String, twelveHours: Boolean) = Habits(twelveHours, monthFirst = region in setOf("US", "CA", "PH"))
    }
}

/** Times and distances as a reader of that language writes them. */
class Wording(
    val language: Language,
    val now: Instant = Instant.now(),
    private val zone: ZoneId = ZoneId.systemDefault(),
    private val habits: Habits = Habits(),
) {
    /** "14:05". In English also "2:05 PM", when the phone writes it so. */
    fun hour(date: Instant): String {
        val time = date.atZone(zone)
        val minutes = time.minute.toString().padStart(2, '0')
        if (language != Language.ENGLISH || !habits.twelveHours) return "${time.hour}:$minutes"
        return "${(time.hour + 11) % 12 + 1}:$minutes\u00A0${if (time.hour < 12) "AM" else "PM"}"
    }

    /** "3 gennaio", "3 January", "January 3" */
    fun day(date: Instant): String {
        val day = date.atZone(zone)
        val month = language(ITALIAN_MONTHS[day.monthValue - 1], ENGLISH_MONTHS[day.monthValue - 1])
        return if (language == Language.ENGLISH && habits.monthFirst) "$month ${day.dayOfMonth}" else "${day.dayOfMonth} $month"
    }

    /**
     * "alle 14:05", "ieri alle 22:10", "il 3 gennaio";
     * "at 14:05", "yesterday at 22:10", "on 3 January"
     */
    fun at(date: Instant): String = when (daysTo(date)) {
        0L -> language(withHour("all", date), "at " + hour(date))
        -1L -> language("ieri " + withHour("all", date), "yesterday at " + hour(date))
        1L -> language("domani " + withHour("all", date), "tomorrow at " + hour(date))
        else -> language(elided(date, "il ", "l'"), "on ") + day(date)
    }

    /**
     * "dalle 14:05", "dalle 22:10 di ieri", "dal 3 gennaio";
     * "since 14:05", "since 22:10 yesterday", "since 3 January"
     */
    fun from(date: Instant): String = when (daysTo(date)) {
        0L -> language(withHour("dall", date), "since " + hour(date))
        -1L -> language(withHour("dall", date) + " di ieri", "since " + hour(date) + " yesterday")
        else -> language(elided(date, "dal ", "dall'"), "since ") + day(date)
    }

    /**
     * "fino alle 15:32", "fino a domani alle 8:00", "fino al 3 gennaio";
     * "until 15:32", "until tomorrow at 8:00", "until 3 January"
     */
    fun until(date: Instant): String = when (daysTo(date)) {
        0L -> language("fino " + withHour("all", date), "until " + hour(date))
        1L -> language("fino a domani " + withHour("all", date), "until tomorrow at " + hour(date))
        else -> language("fino " + elided(date, "al ", "all'"), "until ") + day(date)
    }

    /** "adesso", "1 min fa" */
    fun ago(date: Instant, short: Boolean): String {
        val minutes = maxOf(0, Duration.between(date, now).toMinutes())
        return when {
            minutes == 0L -> language("adesso", "now")
            short -> language("$minutes min fa", "$minutes min ago")
            minutes == 1L -> language("1 minuto fa", "1 minute ago")
            else -> language("$minutes minuti fa", "$minutes minutes ago")
        }
    }

    /** Days between today and that date. */
    internal fun daysTo(date: Instant): Long =
        ChronoUnit.DAYS.between(now.atZone(zone).toLocalDate(), date.atZone(zone).toLocalDate())

    /** Only one o'clock takes the apostrophe, in Italian. */
    internal fun withHour(stem: String, date: Instant): String =
        stem + (if (date.atZone(zone).hour == 1) "'" else "e ") + hour(date)

    /** The eighth and the eleventh begin with a vowel, in Italian. */
    internal fun elided(date: Instant, plain: String, vowel: String) =
        if (date.atZone(zone).dayOfMonth in setOf(8, 11)) vowel else plain

    companion object {
        /** Rounded up, so that the area is never smaller than it is: "80 m", "1,5 km". */
        fun distance(metres: Long, language: Language): String {
            if (metres < 1_000) {
                val rounded = (metres + 9) / 10 * 10
                return if (rounded < 1_000) "${maxOf(10, rounded)} m" else "1 km"
            }
            val tenths = (metres + 99) / 100
            return if (tenths % 10 == 0L) "${tenths / 10} km" else "${tenths / 10}${language(",", ".")}${tenths % 10} km"
        }

        /** "una", "due", … "dieci", "11" */
        fun count(number: Int, language: Language, feminine: Boolean = true): String = when {
            number !in ITALIAN_NUMBERS.indices -> "$number"
            language == Language.ITALIAN && !feminine && number < 2 -> if (number == 0) "nessuno" else "uno"
            else -> language(ITALIAN_NUMBERS[number], ENGLISH_NUMBERS[number])
        }

        /** "Marco", "Marco e Anna", "Marco, Anna e Giulia" */
        fun list(names: List<String>, language: Language): String {
            if (names.size < 2) return names.firstOrNull().orEmpty()
            val last = names.last()
            val and = language(if (last.startsWith("e", ignoreCase = true)) " ed " else " e ", " and ")
            return names.dropLast(1).joinToString(", ") + and + last
        }

        private val ITALIAN_NUMBERS =
            listOf("nessuna", "una", "due", "tre", "quattro", "cinque", "sei", "sette", "otto", "nove", "dieci")
        private val ENGLISH_NUMBERS =
            listOf("no", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten")
        private val ITALIAN_MONTHS = listOf(
            "gennaio", "febbraio", "marzo", "aprile", "maggio", "giugno",
            "luglio", "agosto", "settembre", "ottobre", "novembre", "dicembre",
        )
        private val ENGLISH_MONTHS = listOf(
            "January", "February", "March", "April", "May", "June",
            "July", "August", "September", "October", "November", "December",
        )
    }
}

/** The same words on the map, in the list and in the page of a person. */
data class PersonStatus(
    /** "In movimento" */
    val title: String,
    /** "1 min fa", next to the title in the list. It can be empty. */
    val time: String,
    /** "In movimento, 1 minuto fa" */
    val sentence: String,
    val facts: List<Fact> = emptyList(),
) {
    data class Fact(val label: String, val value: String)

    companion object {
        fun of(presence: Presence, last: Received?, words: Wording): PersonStatus {
            val language = words.language
            fun alone(title: String, sentence: String = title) = PersonStatus(title, "", sentence)
            return when (presence) {
                Presence.NotAgreed -> alone(language("Deve ancora inquadrare il tuo codice", "Still has to scan your code"))
                Presence.Stopped -> alone(language("Non condivide più con te", "No longer shares with you"))
                Presence.Undated -> alone(
                    language("Ultimo segnale: ora sconosciuta", "Last signal: time unknown"),
                    language(
                        "Per sapere a quando risale l'ultimo segnale serve la connessione",
                        "Without a connection there is no telling how old the last signal is",
                    ),
                )
                Presence.Waiting -> alone(language("In attesa della prima posizione", "Waiting for the first location"))
                is Presence.Live -> live(presence.seen, last, words)
                is Presence.Silent -> PersonStatus(
                    language("Nessun segnale recente", "No recent signal"),
                    words.from(presence.seen),
                    language("Nessun segnale ", "No signal ") + words.from(presence.seen),
                    facts(last, language, isNow = false, Fact(language("Ultimo segnale", "Last signal"), hourOrDay(presence.seen, words))),
                )
                is Presence.Paused -> {
                    val title = language("In pausa", "Paused")
                    val since = words.from(presence.since)
                    val until = presence.until?.let(words::until)
                    PersonStatus(title, until ?: since, "$title $since" + until?.let { ", $it" }.orEmpty())
                }
                is Presence.PauseEnded -> {
                    val end = words.at(presence.at)
                    PersonStatus(
                        language("Pausa finita", "Pause over"), end,
                        language("Pausa finita $end, la posizione non è ancora arrivata", "Pause ended $end, no location has arrived yet"),
                    )
                }
                is Presence.Blocked -> {
                    val since = words.from(presence.since)
                    val sentence = language(
                        "Il suo telefono non dà la posizione a Lanternkin ", "Their phone has not given its location to Lanternkin ",
                    )
                    PersonStatus(language("Posizione spenta", "Location off"), since, sentence + since)
                }
            }
        }

        private fun live(seen: Instant, last: Received?, words: Wording): PersonStatus {
            val language = words.language
            val isMoving = last?.position?.isMoving ?: false
            // Somebody who is still is described by the hour, not by how long ago.
            val byAge = isMoving && Duration.between(seen, words.now) < Duration.ofHours(1)
            val title = if (isMoving) language("In movimento", "Moving") else language("In sosta", "Not moving")
            return PersonStatus(
                title,
                if (byAge) words.ago(seen, short = true) else hourOrDay(seen, words),
                "$title, " + if (byAge) words.ago(seen, short = false) else signal(seen, words),
                facts(last, language, isNow = true, positionTime(seen, words)),
            )
        }

        private fun hourOrDay(date: Instant, words: Wording) = if (words.daysTo(date) == 0L) words.hour(date) else words.at(date)

        /** "segnale delle 14:05", "segnale di ieri alle 22:10" */
        private fun signal(date: Instant, words: Wording): String = when (words.daysTo(date)) {
            0L -> words.language("segnale " + words.withHour("dell", date), "signal from " + words.hour(date))
            -1L -> words.language("segnale di ", "signal from ") + words.at(date)
            else -> words.language("segnale " + words.elided(date, "del ", "dell'"), "signal from ") + words.day(date)
        }

        private fun positionTime(seen: Instant, words: Wording): Fact {
            if (words.daysTo(seen) != 0L) return Fact(words.language("Posizione di", "Updated"), words.at(seen))
            val article = words.withHour("dell", seen).removeSuffix(words.hour(seen)).trim()
            return Fact(words.language("Posizione $article", "Updated"), words.hour(seen))
        }

        /** In the past tense when the position no longer says where they are. */
        private fun facts(last: Received?, language: Language, isNow: Boolean, time: Fact): List<Fact> {
            val position = last?.position ?: return emptyList()
            val within = if (isNow) language("Può trovarsi entro", "May be within") else language("In quel momento era entro", "At that time within")
            val battery = if (isNow) language("Batteria", "Battery") else language("Batteria in quel momento", "Battery at that time")
            return listOfNotNull(
                time, Fact(within, Wording.distance(position.accuracyM, language)), position.battery?.let { Fact(battery, "$it%") },
            )
        }
    }
}
