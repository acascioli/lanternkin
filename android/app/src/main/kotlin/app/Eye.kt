package app

import android.animation.ValueAnimator
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.res.AssetManager
import android.graphics.Bitmap
import android.graphics.BitmapShader
import android.graphics.Paint
import android.graphics.RuntimeShader
import android.graphics.Shader
import android.os.PowerManager
import android.os.SystemClock
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameMillis
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.drawIntoCanvas
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.DpOffset
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleResumeEffect
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import kotlinx.coroutines.delay
import message.DeviceId
import kotlin.math.PI
import kotlin.math.atan2
import kotlin.math.exp
import kotlin.math.sin

/** Where the eye looks, in pixels, and how strong its light is. */
private data class Gaze(val at: Offset, val light: Float) {
    fun approach(goal: Gaze, part: Float) = Gaze(at + (goal.at - at) * part, light + (goal.light - light) * part)
}

/**
 * The eye above the map, for the Eye theme. It is not a place on the map: it is the button that
 * shows everybody.
 */
@Composable
fun EyeOverlay(
    pins: List<Pin>, selected: DeviceId?, eyes: MapEyes, center: DpOffset, moves: Boolean,
    /** False while another screen covers the map. */
    isOnScreen: Boolean, showEveryone: () -> Unit,
) {
    val eye = rememberEye()
    val canMove = canMove()
    val isMoving = moves && isOnScreen && canMove
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    var frame by remember { mutableLongStateOf(0L) }
    LaunchedEffect(isMoving, lifecycle) {
        if (isMoving) {
            lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
                while (true) {
                    withFrameMillis { frame = SystemClock.uptimeMillis() }
                    // About thirty times a second: fire does not need more.
                    delay(25)
                }
            }
        }
    }
    val current by rememberUpdatedState(pins)
    val chosen by rememberUpdatedState(selected)
    val follower = remember { Follower() }
    // On a layer of its own: only this is drawn again at every movement.
    Canvas(Modifier.fillMaxSize().graphicsLayer {}.clearAndSetSemantics {}) {
        val middle = Offset(center.x.toPx(), center.y.toPx())
        val goal = { now: Long -> goal(current, chosen, eyes, middle, now, 200.dp.toPx()) }
        // Still, it looks at whoever is chosen, as soon as the map stops.
        val gaze = if (isMoving) follower.follow(frame, goal(frame)) else goal(0)
        val time = if (isMoving) seconds(frame) else STILL
        air(middle, gaze, time)
        eye.draw(this, middle, 78.dp, gaze.at - middle, time)
    }
    Box(
        Modifier.offset { IntOffset((center.x - 78.dp).roundToPx(), (center.y - 37.dp).roundToPx()) }.size(156.dp, 74.dp).clip(CircleShape)
            .clickable(null, null, role = Role.Button, onClick = showEveryone)
            .semantics { contentDescription = say("Mostra tutti sulla mappa", "Show everybody on the map") },
    )
}

/**
 * The map during a pause: whoever puts on the ring disappears, and the sleepy eye looks only at the
 * ring. Nothing moves.
 */
@Composable
fun RingOverlay(
    /** The middle of the eye, the same as when it is open. */
    eye: DpOffset,
    /** Where the panel begins. */
    floor: Dp,
) {
    val drawing = rememberEye()
    // The ring fills about half of the height of its picture.
    val top = eye.y + 42.dp
    val side = ((floor - top) * 1.6f).coerceIn(150.dp, 270.dp)
    val ring = DpOffset(eye.x, maxOf((eye.y + floor) / 2, top + side * 0.27f))
    Box(Modifier.fillMaxSize().clearAndSetSemantics {}) {
        Canvas(Modifier.fillMaxSize().graphicsLayer { alpha = 0.55f }) {
            air(Offset(eye.x.toPx(), eye.y.toPx()), Gaze(Offset(ring.x.toPx(), ring.y.toPx()), 0.8f), STILL)
        }
        Canvas(Modifier.fillMaxSize()) {
            drawing.draw(this, Offset(eye.x.toPx(), eye.y.toPx()), 78.dp, Offset(0f, 100f), STILL, open = 0.42f)
        }
        Ring(Modifier.offset(ring.x - side / 2, ring.y - side / 2).size(side))
    }
}

/** The eye alone, still, for the settings. */
@Composable
fun StillEye(center: DpOffset, unit: Dp, look: DpOffset) {
    val eye = rememberEye()
    Canvas(Modifier.fillMaxSize()) {
        eye.draw(this, Offset(center.x.toPx(), center.y.toPx()), unit, Offset(look.x.toPx(), look.y.toPx()), STILL)
    }
}

/** It never changes, and takes a lot of work: it is drawn once, and kept while it is on the screen. */
@Composable
private fun Ring(modifier: Modifier) {
    val context = LocalContext.current
    val ring = remember { shader(context.assets, "ring") }
    val paint = remember { Paint() }
    Canvas(modifier.graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen }) {
        ring.setFloatUniform("side", size.width)
        paint.shader = ring
        drawIntoCanvas { it.nativeCanvas.drawRect(0f, 0f, size.width, size.height, paint) }
    }
}

@Composable
private fun rememberEye(): EyeDrawing {
    val context = LocalContext.current
    return remember { EyeDrawing(shader(context.assets, "eye")) }
}

private class EyeDrawing(private val shader: RuntimeShader) {
    private val paint = Paint()

    /** @param look from the eye to what it looks at. */
    fun draw(scope: DrawScope, center: Offset, unit: Dp, look: Offset, time: Float, open: Float = 1f) = with(scope) {
        val size = Size(unit.toPx() * 3.2f, unit.toPx() * 2.05f)
        val far = maxOf(1f, look.getDistance())
        shader.setFloatUniform("size", size.width, size.height)
        shader.setFloatUniform("unit", unit.toPx())
        shader.setFloatUniform("time", time)
        shader.setFloatUniform("gaze", look.x / far * 0.3f, look.y / far * 0.1f)
        shader.setFloatUniform("open", open)
        paint.shader = shader
        translate(center.x - size.width / 2, center.y - size.height / 2) {
            drawIntoCanvas { it.nativeCanvas.drawRect(0f, 0f, size.width, size.height, paint) }
        }
    }
}

/** What the gaze was at the last picture. Drawing does not listen to it. */
private class Follower {
    private var gaze: Gaze? = null
    private var last = 0L

    fun follow(now: Long, goal: Gaze): Gaze {
        val passed = ((now - last) / 1_000f).coerceIn(0f, 0.2f)
        last = now
        return (gaze?.approach(goal, 1 - exp(-passed * 5.8f)) ?: goal).also { gaze = it }
    }
}

private fun goal(pins: List<Pin>, selected: DeviceId?, eyes: MapEyes, center: Offset, now: Long, below: Float): Gaze {
    val chosen = pins.firstOrNull { !it.isMe && it.id == selected }
    chosen?.let { eyes.point(it.place) }?.let { return Gaze(it, if (chosen.isLit) 1f else 0.35f) }
    // With nobody chosen it looks around, at people with a signal.
    val lit = pins.filter { it.isLit && !it.isMe }
    val point = if (lit.isEmpty()) null else eyes.point(lit[(now / 5_000 % lit.size).toInt()].place)
    return if (point == null) Gaze(center + Offset(0f, below), 0f) else Gaze(point, 0.62f)
}

/** Small numbers: the graphics chip works with 32 bits. */
private fun seconds(ms: Long) = ms % 6_000_000 / 1_000f

/** The moment shown when nothing moves. */
private const val STILL = 2f

/** False with Battery Saver, or when animations were taken away in the settings of the phone. */
@Composable
private fun canMove(): Boolean {
    val context = LocalContext.current
    val power = remember { context.getSystemService(PowerManager::class.java) }
    var isSaving by remember { mutableStateOf(power.isPowerSaveMode) }
    var isAnimated by remember { mutableStateOf(ValueAnimator.areAnimatorsEnabled()) }
    LifecycleResumeEffect(Unit) {
        isAnimated = ValueAnimator.areAnimatorsEnabled()
        onPauseOrDispose {}
    }
    DisposableEffect(Unit) {
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                isSaving = power.isPowerSaveMode
            }
        }
        context.registerReceiver(receiver, IntentFilter(PowerManager.ACTION_POWER_SAVE_MODE_CHANGED), Context.RECEIVER_NOT_EXPORTED)
        onDispose { context.unregisterReceiver(receiver) }
    }
    return isAnimated && !isSaving
}

// Glow, beam and sparks

private fun DrawScope.air(center: Offset, gaze: Gaze, time: Float) {
    val glow = Color(0xFFFF6014)
    drawCircle(Brush.radialGradient(0.13f to glow.copy(alpha = 0.34f), 1f to glow.copy(alpha = 0f), center = center, radius = 150.dp.toPx()), 150.dp.toPx(), center)
    beam(center, gaze)
    for (index in 0 until 11) {
        val speed = 0.5f + index * 7 % 10 / 14f
        val start = (index * 37 % 130 - 65).toFloat()
        val rise = (index / 11f + time * 0.11f * speed) % 1
        val at = center + Offset((start + sin(time * speed + start) * 7).dp.toPx(), -(9 + rise * 74).dp.toPx())
        val color = Color(1f, (150 + 60 * (1 - rise)) / 255, 80 / 255f, 0.8f * sin(rise * PI.toFloat()))
        drawCircle(color, (1.3f * speed + 0.3f).dp.toPx(), at)
    }
}

/** Many thin layers, one inside the other: soft edges without a blur. */
private fun DrawScope.beam(center: Offset, gaze: Gaze) {
    val away = gaze.at - center
    val far = away.getDistance()
    if (gaze.light <= 0.01f || far <= 1f) return
    val side = Offset(-away.y / far, away.x / far)
    val light = Brush.linearGradient(
        0f to Color(0x00FFAA50), 0.3f to Color(0xFFFF963C).copy(alpha = 0.05f * gaze.light), 1f to Color(0xFFFF963C).copy(alpha = 0.034f * gaze.light),
        start = center, end = gaze.at,
    )
    val angle = Math.toDegrees(atan2(side.y, side.x).toDouble()).toFloat()
    for (layer in 1..16) {
        val near = (layer * 0.5f).dp.toPx()
        val wide = (layer * 2.8f).dp.toPx()
        val path = Path().apply {
            moveTo(center.x + side.x * near, center.y + side.y * near)
            arcTo(Rect(gaze.at, wide), angle, -180f, forceMoveTo = false)
            lineTo(center.x - side.x * near, center.y - side.y * near)
            close()
        }
        drawPath(path, light)
    }
}

// Shaders

private fun shader(assets: AssetManager, name: String) =
    RuntimeShader(assets.open("$name.agsl").bufferedReader().use { it.readText() }).apply { setInputBuffer("clouds", clouds) }

/** Clouds that repeat at the edges, the same as in the iPhone app. */
private val clouds: BitmapShader by lazy {
    val side = 256
    val values = FloatArray(side * side)
    var seed = 7L
    fun random(): Float {
        seed = seed * 16_807 % 2_147_483_647
        return (seed / 2_147_483_647.0).toFloat()
    }
    for ((cells, strength) in listOf(8 to 0.5f, 16 to 0.27f, 32 to 0.15f, 64 to 0.08f)) {
        val grid = FloatArray(cells * cells) { random() }
        for (y in 0 until side) for (x in 0 until side) {
            val fx = x * cells / side.toFloat()
            val fy = y * cells / side.toFloat()
            val (i, j) = fx.toInt() to fy.toInt()
            val (a, b) = fx - i to fy - j
            val (sa, sb) = a * a * (3 - 2 * a) to b * b * (3 - 2 * b)
            val right = (i + 1) % cells
            val below = (j + 1) % cells
            val top = grid[j * cells + i] * (1 - sa) + grid[j * cells + right] * sa
            val bottom = grid[below * cells + i] * (1 - sa) + grid[below * cells + right] * sa
            values[y * side + x] += strength * (top * (1 - sb) + bottom * sb)
        }
    }
    val pixels = IntArray(values.size) {
        val grey = (values[it] * 255).toInt().coerceIn(0, 255)
        0xFF shl 24 or (grey shl 16) or (grey shl 8) or grey
    }
    val picture = Bitmap.createBitmap(pixels, side, side, Bitmap.Config.ARGB_8888)
    BitmapShader(picture, Shader.TileMode.REPEAT, Shader.TileMode.REPEAT).apply { filterMode = BitmapShader.FILTER_MODE_LINEAR }
}
