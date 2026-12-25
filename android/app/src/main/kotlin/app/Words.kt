package app

import android.app.LocaleManager
import android.content.Context
import android.os.LocaleList
import android.provider.Settings
import android.text.format.DateFormat
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.edit
import kit.Habits
import kit.Language
import kit.LanguageChoice
import kit.Trouble
import kit.Wording
import java.time.Instant
import java.util.Locale

/** The language chosen in the settings, or the one of the phone. The settings of Android show and change it too. */
object Words {
    var language by mutableStateOf(Language.ENGLISH)
        private set

    /** Null: the one of the phone. */
    var choice by mutableStateOf<Language?>(null)
        private set
    private var habits by mutableStateOf(Habits())
    private lateinit var locales: LocaleManager

    fun start(context: Context) {
        locales = context.getSystemService(LocaleManager::class.java)
        read(context)
    }

    /** They may have been changed in the settings of the phone. */
    fun read(context: Context) {
        val chosen = locales.applicationLocales
        val android = if (chosen.isEmpty) null else Language.preferred(chosen.tags)
        val now = LanguageChoice.now(android, context.keptLanguage, context.boot)
        context.keptLanguage = now
        choice = now.language
        if (now.isLostBy(android)) tellAndroid()
        language = choice ?: Language.preferred(locales.systemLocales.tags)
        habits = Habits.of(locales.systemLocales[0]?.country.orEmpty(), twelveHours = !DateFormat.is24HourFormat(context))
    }

    fun choose(wanted: Language?, context: Context) {
        context.keptLanguage = LanguageChoice(wanted, context.boot)
        choice = wanted
        language = wanted ?: Language.preferred(locales.systemLocales.tags)
        tellAndroid()
    }

    private fun tellAndroid() {
        locales.applicationLocales = choice?.let { LocaleList.forLanguageTags(it.code) } ?: LocaleList.getEmptyLocaleList()
    }

    /** How many times the phone was switched on. */
    private val Context.boot get() = Settings.Global.getInt(contentResolver, Settings.Global.BOOT_COUNT, 0)

    private var Context.keptLanguage: LanguageChoice?
        get() {
            val store = getSharedPreferences("language", Context.MODE_PRIVATE)
            if (!store.contains("boot")) return null
            val code = store.getString("code", null)
            return LanguageChoice(Language.entries.firstOrNull { it.code == code }, store.getInt("boot", 0))
        }
        set(value) = getSharedPreferences("language", Context.MODE_PRIVATE).edit {
            putString("code", value?.language?.code)
            putInt("boot", value?.boot ?: 0)
        }

    val locale: Locale get() = if (language == Language.ITALIAN) Locale.ITALIAN else Locale.ENGLISH

    fun at(now: Instant = Instant.now()) = Wording(language, now, habits = habits)

    private val LocaleList.tags get() = (0 until size()).map { this[it].toLanguageTag() }
}

/** The words in the language of the app. A screen that uses them is drawn again when it changes. */
fun say(italian: String, english: String): String = Words.language(italian, english)

val Trouble.title get() = title(Words.language)
val Trouble.detail get() = detail(Words.language)
