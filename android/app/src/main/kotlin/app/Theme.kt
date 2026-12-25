package app

import android.app.UiModeManager
import android.content.Context
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.LocalTextStyle
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.LineBreak
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.sp
import app.porchlightmap.mobile.R

/** Colours and letters of one look. Words, times and warnings never change with it. */
@Immutable
data class Theme(
    val isEye: Boolean,
    val isDark: Boolean,
    /** The map style, without its extension. */
    val map: String,
    val background: Color, val sheet: Color, val ink: Color, val soft: Color, val line: Color, val fill: Color,
    val action: Color, val land: Color, val float: Color, val danger: Color,
    /** A person with a signal, and the area where they may be. */
    val lamp: Color, val onLamp: Color, val lampEdge: Color, val halo: Color,
    /** A person without a signal. */
    val off: Color,
    /** The base of a figure: its side when lit, and its top when not. */
    val lampSide: Color, val offBase: Color,
) {
    /** Times and numbers always stay in the letters of the phone. */
    fun title(size: TextUnit): TextStyle = if (isEye) {
        TextStyle(color = ink, fontFamily = ALMENDRA, fontSize = size * 1.08f, lineHeight = size * 1.22f, lineBreak = LineBreak.Heading)
    } else {
        TextStyle(color = ink, fontWeight = FontWeight.Bold, fontSize = size, lineHeight = size * 1.2f, lineBreak = LineBreak.Heading)
    }

    companion object {
        /** Something needs attention, in every theme: always with the ink of the day. */
        val WARNING = Color(0xFFF0A000)
        val PROBLEM = Color(0xFFFFE7A8)

        private val ALMENDRA = FontFamily(Font(R.font.almendra_bold, FontWeight.Bold))

        val DAY = Theme(
            isEye = false, isDark = false, map = "porchlight-light",
            background = Color(0xFFFFFFFF), sheet = Color(0xFFFFFFFF), ink = Color(0xFF14283F), soft = Color(0xFF566575),
            line = Color(0xFFDFE5EA), fill = Color(0xFFEEF2F5), action = Color(0xFF17508F), land = Color(0xFFEDF0E6),
            float = Color(0xFFFFFFFF), danger = Color(0xFFB3261E), lamp = Color(0xFFFFC02E), onLamp = Color(0xFF14283F),
            lampEdge = Color(0xFFFFFFFF), halo = Color(0xFFFFB300), off = Color(0xFF74808C), lampSide = Color(0xFFC98500),
            offBase = Color(0xFFD5DBE0),
        )
        val NIGHT = Theme(
            isEye = false, isDark = true, map = "porchlight-dark",
            background = Color(0xFF0D1B2E), sheet = Color(0xFF13233A), ink = Color(0xFFF2F5F8), soft = Color(0xFFA9B7C6),
            line = Color(0xFF2A3D57), fill = Color(0xFF1E3149), action = Color(0xFF9CC7F5), land = Color(0xFF14263C),
            float = Color(0xFF2F4766), danger = Color(0xFFFFB4AB), lamp = Color(0xFFFFCB4D), onLamp = Color(0xFF14283F),
            lampEdge = Color(0xFFFFFFFF), halo = Color(0xFFFFC02E), off = Color(0xFF8593A2), lampSide = Color(0xFFB9811A),
            offBase = Color(0xFF33475F),
        )
        val EYE = Theme(
            isEye = true, isDark = true, map = "porchlight-eye",
            background = Color(0xFF1B1719), sheet = Color(0xFF1F1A1C), ink = Color(0xFFF4EADF), soft = Color(0xFFBCADA1),
            line = Color(0xFF3B3234), fill = Color(0xFF2E2729), action = Color(0xFFFFB67A), land = Color(0xFF292325),
            float = Color(0xFF3B3234), danger = Color(0xFFFFB4AB), lamp = Color(0xFFF47A20), onLamp = Color(0xFF1B1012),
            lampEdge = Color(0xFFFFE3C2), halo = Color(0xFFFF6A14), off = Color(0xFF94877F), lampSide = Color(0xFF9C420A),
            offBase = Color(0xFF4A3F41),
        )
        val ALL = listOf(DAY, NIGHT, EYE)
    }
}

/** The sizes of the plain text. They grow with the text size of the phone. */
object Letters {
    val body = TextStyle(fontSize = 16.sp, lineHeight = 22.5.sp)
    val strong = body.copy(fontWeight = FontWeight.SemiBold)
    val small = TextStyle(fontSize = 14.sp, lineHeight = 19.sp)
    val note = TextStyle(fontSize = 13.sp, lineHeight = 18.sp)
}

val LocalTheme = staticCompositionLocalOf { Theme.DAY }

val theme: Theme @Composable get() = LocalTheme.current

@Composable
fun Themed(choices: Choices, content: @Composable () -> Unit) {
    // The appearance chosen in the settings is already in this answer: see `applyAppearance`.
    val isDark = isSystemInDarkTheme()
    Themed(if (choices.isEye) Theme.EYE else if (isDark) Theme.NIGHT else Theme.DAY, content)
}

/** The menus, the switches and the questions of Material take the same colours. */
@Composable
fun Themed(theme: Theme, content: @Composable () -> Unit) {
    val scheme = (if (theme.isDark) darkColorScheme() else lightColorScheme()).copy(
        primary = theme.action, onPrimary = theme.background, background = theme.background, onBackground = theme.ink,
        surface = theme.sheet, onSurface = theme.ink, onSurfaceVariant = theme.soft, surfaceTint = theme.sheet,
        surfaceContainer = theme.sheet, surfaceContainerLow = theme.sheet, surfaceContainerHigh = theme.sheet,
        surfaceContainerHighest = theme.fill, outline = theme.off, outlineVariant = theme.line, error = theme.danger,
    )
    MaterialTheme(scheme) {
        CompositionLocalProvider(LocalTheme provides theme, LocalContentColor provides theme.ink, LocalTextStyle provides Letters.body, content = content)
    }
}

/** Android remembers it, and uses it also for what is seen before the first screen. */
fun Context.applyAppearance(choices: Choices) {
    val mode = when {
        choices.isEye || choices.appearance == Choices.Appearance.DARK -> UiModeManager.MODE_NIGHT_YES
        choices.appearance == Choices.Appearance.LIGHT -> UiModeManager.MODE_NIGHT_NO
        else -> UiModeManager.MODE_NIGHT_AUTO
    }
    getSystemService(UiModeManager::class.java).setApplicationNightMode(mode)
}
