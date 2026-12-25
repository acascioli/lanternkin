package kit

import java.util.Locale

/** The languages of the app. Every text is written in both, side by side: without its translation it does not compile. */
enum class Language(val code: String) {
    ITALIAN("it"), ENGLISH("en");

    /** `language("Pausa", "Pause")` */
    operator fun invoke(italian: String, english: String): String = if (this == ITALIAN) italian else english

    companion object {
        /** The first of the two among the languages of the phone. Whoever reads neither gets English. */
        fun preferred(phone: List<String>): Language = phone.firstNotNullOfOrNull { tag ->
            entries.firstOrNull { it.code == Locale.forLanguageTag(tag).language }
        } ?: ENGLISH
    }
}

/**
 * The language chosen for the app alone, null for the one of the phone, and the start of the phone at
 * which it was last seen. Android keeps the choice, but forgets it at a restart when the app has
 * chosen an appearance too, so the app remembers it as well.
 */
data class LanguageChoice(val language: Language?, val boot: Int) {
    /** Android has to be told again. */
    fun isLostBy(android: Language?) = android == null && language != null

    companion object {
        /** Between two restarts Android is right even when it has none: it was removed in the settings of the phone. */
        fun now(android: Language?, kept: LanguageChoice?, boot: Int) =
            LanguageChoice(android ?: kept?.takeIf { it.boot != boot }?.language, boot)
    }
}
