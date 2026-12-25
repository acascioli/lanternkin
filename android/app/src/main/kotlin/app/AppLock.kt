package app

import android.app.Activity
import android.app.KeyguardManager
import android.hardware.biometrics.BiometricManager.Authenticators.BIOMETRIC_WEAK
import android.hardware.biometrics.BiometricManager.Authenticators.DEVICE_CREDENTIAL
import android.hardware.biometrics.BiometricPrompt
import android.os.CancellationSignal
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kit.LockRule

/**
 * Hides the screens until the owner of the phone shows who they are. It concerns who looks: the
 * position of this phone keeps being sent.
 */
class AppLock(private val activity: Activity, private val choices: Choices) {
    val isOn get() = choices.isLocking
    var isLocked by mutableStateOf(choices.isLocking)
        private set
    var isAsking by mutableStateOf(false)
        private set

    /** Nothing can be locked on a phone without a PIN. */
    var needsPin by mutableStateOf(false)
        private set

    private var leftAtMs: Long? = null

    /** Asked once at every opening. Afterwards the person presses the button. */
    private var hasAsked = false

    private val isPhoneLocked get() = activity.getSystemService(KeyguardManager::class.java).isDeviceSecure

    /** Before anything is drawn. */
    fun opened() {
        needsPin = false
        // Deleting this phone also turns the lock off.
        showInRecents()
        if (isOn && !isLocked && LockRule.mustAsk(leftAtMs, sinceBoot())) isLocked = true
        if (isLocked) hasAsked = false
    }

    fun askOnce() {
        if (isLocked && !hasAsked) unlock()
    }

    fun closed() {
        if (!isLocked) leftAtMs = sinceBoot()
    }

    fun unlock() {
        if (isAsking) return
        if (!isPhoneLocked) {
            // Taking the PIN away needs the PIN itself. Nobody must be left outside.
            set(false)
            isLocked = false
            return
        }
        hasAsked = true
        ask(say("Per vedere dove sono le persone", "To see where people are")) { isLocked = false }
    }

    /** Both ways: the first proves that it works, the second that it is the owner who opens it. */
    fun turn(on: Boolean) {
        if (on == isOn || isAsking) return
        needsPin = !isPhoneLocked
        if (needsPin) {
            if (!on) set(false)
            return
        }
        ask(if (on) say("Per accendere il blocco", "To turn on the lock") else say("Per spegnere il blocco", "To turn off the lock")) { set(on) }
    }

    private fun set(on: Boolean) {
        choices.isLocking = on
        // Turned on from inside: it does not close in front of who has just done it.
        if (on) leftAtMs = sinceBoot()
        showInRecents()
    }

    /** The list of the open apps keeps a picture of each one. */
    private fun showInRecents() = activity.setRecentsScreenshotEnabled(!isOn)

    /** The fingerprint or the face, and the PIN when they do not work. */
    private fun ask(why: String, then: () -> Unit) {
        isAsking = true
        val answer = object : BiometricPrompt.AuthenticationCallback() {
            override fun onAuthenticationSucceeded(result: BiometricPrompt.AuthenticationResult?) {
                isAsking = false
                then()
            }

            override fun onAuthenticationError(errorCode: Int, errString: CharSequence?) {
                isAsking = false
            }
        }
        BiometricPrompt.Builder(activity).setTitle("Lanternkin").setSubtitle(why)
            .setAllowedAuthenticators(BIOMETRIC_WEAK or DEVICE_CREDENTIAL).build()
            .authenticate(CancellationSignal(), activity.mainExecutor, answer)
    }
}

val LocalLock = staticCompositionLocalOf<AppLock> { error("Only inside the activity") }

@Composable
fun LockCover(lock: AppLock) {
    val theme = theme
    Column(
        Modifier.fillMaxSize().background(theme.background).safeDrawingPadding().padding(20.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Column(
            Modifier.weight(1f).verticalScroll(rememberScrollState()), Arrangement.spacedBy(22.dp, Alignment.CenterVertically), Alignment.CenterHorizontally,
        ) {
            Box(Modifier.size(144.dp).background(theme.halo.copy(alpha = 0.3f), CircleShape), Alignment.Center) {
                Box(Modifier.size(84.dp).background(theme.lamp, CircleShape), Alignment.Center) { Sign(Icons.lock, size = 38.dp, color = theme.onLamp) }
            }
            Text(
                say("Lanternkin è bloccata", "Lanternkin is locked"), Modifier.semantics { heading() }, textAlign = TextAlign.Center,
                style = theme.title(28.sp),
            )
        }
        BigButton(say("Sblocca", "Unlock"), Modifier.fillMaxWidth(), kind = Kind.LAMP, isEnabled = !lock.isAsking, onClick = lock::unlock)
    }
}
