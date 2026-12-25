package app

import android.content.Context
import android.content.SharedPreferences
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.edit
import kit.Navigator
import kotlin.properties.ReadWriteProperty
import kotlin.reflect.KProperty

/** What was chosen in the settings, and the little things to remember between one opening and the next. */
class Choices(context: Context) {
    enum class Appearance { SYSTEM, LIGHT, DARK }

    private val store = context.getSharedPreferences("choices", Context.MODE_PRIVATE)

    /** The Eye theme is always dark, whatever this says. */
    var appearance by kept("appearance", { name -> Appearance.entries.firstOrNull { it.name == name } ?: Appearance.SYSTEM }, { it.name })
    var isEye by keptFlag("eyeTheme", false)
    var eyeMoves by keptFlag("eyeMoves", true)
    var isMapDetailed by keptFlag("mapDetailed", false)

    /** The app that gives directions. Null: asked every time. */
    var navigator by kept("navigator", { name -> Navigator.entries.firstOrNull { it.name == name } }, { it?.name })

    /** The screens stay hidden until the owner of the phone shows who they are. */
    var isLocking by keptFlag("lock", false)

    /** The service worked, and nobody was told that it stopped. Android can close the app before it can say so. */
    var wasTracking by keptFlag("wasTracking", false)

    var isWelcomed by keptFlag("isWelcomed", false)
    var draftName by kept("draftName", { it.orEmpty() }, { it })

    /** Milliseconds, by the clock of the phone. */
    var pausedSince by kept("pausedSince", { it?.toLongOrNull() }, { it?.toString() })

    /** Android asks again only a few times: after that, the choice is in its settings. */
    var hasAskedLocation by keptFlag("askedLocation", false)
    var hasAskedAlways by keptFlag("askedAlways", false)
    var hasAskedNotifications by keptFlag("askedNotifications", false)

    /** Forgets what belongs to the phone just erased, and keeps the appearance. */
    fun forgetPerson() {
        draftName = ""
        pausedSince = null
        wasTracking = false
        isWelcomed = false
        isLocking = false
    }

    private fun keptFlag(key: String, default: Boolean) = kept(key, { it?.toBooleanStrictOrNull() ?: default }, { "$it" })

    private fun <T> kept(key: String, read: (String?) -> T, write: (T) -> String?) = Kept(store, key, read, write)

    private class Kept<T>(
        private val store: SharedPreferences, private val key: String, read: (String?) -> T, private val write: (T) -> String?,
    ) : ReadWriteProperty<Any?, T> {
        private var value by mutableStateOf(read(store.getString(key, null)))

        override fun getValue(thisRef: Any?, property: KProperty<*>) = value

        override fun setValue(thisRef: Any?, property: KProperty<*>, value: T) {
            this.value = value
            store.edit { putString(key, write(value)) }
        }
    }
}
