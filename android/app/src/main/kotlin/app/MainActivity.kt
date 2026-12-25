package app

import android.content.res.Configuration
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.SideEffect
import androidx.core.view.WindowCompat

class MainActivity : ComponentActivity() {
    private val route = Route()
    private val lock by lazy { AppLock(this, model.choices) }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        val asker = Asker(this, model)
        setContent {
            Themed(model.choices) {
                val isDark = LocalTheme.current.isDark
                SideEffect {
                    WindowCompat.getInsetsController(window, window.decorView).apply {
                        isAppearanceLightStatusBars = !isDark
                        isAppearanceLightNavigationBars = !isDark
                    }
                }
                CompositionLocalProvider(
                    LocalModel provides model, LocalAsker provides asker, LocalRoute provides route, LocalLock provides lock,
                ) {
                    // Not only covered: a question or a menu would stay above anything drawn here.
                    if (lock.isLocked) LockCover(lock) else Root()
                }
            }
        }
    }

    override fun onStart() {
        super.onStart()
        lock.opened()
        model.opened()
    }

    override fun onResume() {
        super.onResume()
        lock.askOnce()
        // Also after a question of Android, or after its settings.
        model.checkPermissions()
        model.readNotifications()
    }

    override fun onStop() {
        lock.closed()
        model.closed()
        super.onStop()
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        Words.read(this)
        model.languageChanged()
    }
}
