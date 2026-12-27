package app

import android.animation.ValueAnimator
import android.annotation.SuppressLint
import android.content.Context
import android.view.View
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.waitForUpOrCancellation
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import kit.DemoMap
import kit.Figure
import kit.Language
import kit.MapArea
import kit.PinLayout
import kit.Place
import kit.Point
import kit.ServerAddress
import message.DeviceId
import org.maplibre.android.MapLibre
import org.maplibre.android.camera.CameraPosition
import org.maplibre.android.camera.CameraUpdateFactory
import org.maplibre.android.geometry.LatLng
import org.maplibre.android.geometry.LatLngBounds
import org.maplibre.android.log.Logger
import org.maplibre.android.maps.MapLibreMap
import org.maplibre.android.maps.MapLibreMapOptions
import org.maplibre.android.maps.MapView
import org.maplibre.android.maps.Style
import org.maplibre.android.module.http.HttpRequestUtil
import org.maplibre.android.offline.OfflineManager
import org.maplibre.android.style.layers.FillLayer
import org.maplibre.android.style.layers.LineLayer
import org.maplibre.android.style.layers.Property
import org.maplibre.android.style.layers.PropertyFactory.fillColor
import org.maplibre.android.style.layers.PropertyFactory.fillOpacity
import org.maplibre.android.style.layers.PropertyFactory.lineColor
import org.maplibre.android.style.layers.PropertyFactory.lineOpacity
import org.maplibre.android.style.layers.PropertyFactory.lineWidth
import org.maplibre.android.style.layers.PropertyFactory.visibility
import org.maplibre.android.style.layers.SymbolLayer
import org.maplibre.android.style.sources.GeoJsonSource
import org.maplibre.geojson.Feature
import org.maplibre.geojson.FeatureCollection
import org.maplibre.geojson.Polygon
import kotlin.math.abs
import kotlin.math.roundToInt

/** Somebody on the map. */
data class Pin(
    /** Null: me. */
    val id: DeviceId?,
    val name: String,
    val figure: Figure?,
    val place: Place,
    val accuracyM: Double,
    val isLit: Boolean,
    /** Read by TalkBack. */
    val sentence: String,
) {
    val isMe get() = id == null
}

/** What the map shows. Setting it again brings the map back after it was moved by hand. */
data class MapTarget(val person: DeviceId? = null, val request: Int = 0)

/** How much of the map is under the buttons and under the panel, in pixels. */
data class Covered(val top: Int, val bottom: Int)

/** Tells where a place is on the screen. Whoever asks while drawing or placing is called again when the map moves. */
class MapEyes {
    internal var map: MapLibreMap? = null
    internal var moves by mutableIntStateOf(0)

    fun point(place: Place): Offset? {
        // Read on purpose, to be called again.
        if (moves < 0) return null
        val point = map?.projection?.toScreenLocation(place.latLng) ?: return null
        return Offset(point.x, point.y)
    }
}

private val Place.latLng get() = LatLng(lat, lon)

@Composable
fun FamilyMap(
    server: ServerAddress, area: MapArea, isDetailed: Boolean, pins: List<Pin>, target: MapTarget, covered: Covered, eyes: MapEyes,
    compass: Compass, select: (DeviceId) -> Unit,
) {
    val context = LocalContext.current
    val theme = theme
    val language = Words.language
    val keeper = remember { MapKeeper(context, eyes, area) }
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    DisposableEffect(keeper) {
        val observer = LifecycleEventObserver { _, event -> keeper.follow(event) }
        // It also hears of what has already happened.
        lifecycle.addObserver(observer)
        onDispose {
            lifecycle.removeObserver(observer)
            keeper.close()
        }
    }
    SideEffect {
        keeper.setStyle(Look(server, area, theme, language))
        keeper.showDetails(isDetailed)
        keeper.show(pins, theme)
        keeper.look(target, covered)
    }
    Pins(pins, eyes, compass, select) {
        AndroidView({ keeper.view }, Modifier.fillMaxSize())
    }
}

/** The pieces of map kept on this phone say where one has looked. */
fun forgetTiles(context: Context) {
    MapLibre.getInstance(context)
    OfflineManager.getInstance(context).clearAmbientCache(null)
}

/** Milliseconds after which the last frame of the map has surely been handed over. */
private const val SETTLED = 100L

/** Everything that is written in the style. */
private data class Look(val server: ServerAddress, val area: MapArea, val theme: Theme, val language: Language)

private val MapArea.camera get() = CameraPosition.Builder().target(start.center.latLng).zoom(start.zoom).build()

/** Holds the map, which is not made of Compose, and gives it what changes. */
@SuppressLint("ViewConstructor")
private class MapKeeper(private val context: Context, private val eyes: MapEyes, area: MapArea) {
    val view: MapView
    private var map: MapLibreMap? = null
    private var style: Style? = null
    private var reached = Lifecycle.State.INITIALIZED

    private var look: Look? = null
    private var isDetailed = false
    private var theme = Theme.DAY
    private var pins: List<Pin> = emptyList()
    private var target: MapTarget? = null
    private var covered = Covered(0, 0)

    /** True until the map is moved by hand. */
    private var isFollowing = true
    private var hasLooked = false

    init {
        MapLibre.getInstance(context)
        // Its messages can contain the addresses of the tiles, which say where one is looking.
        Logger.setVerbosity(Logger.NONE)
        HttpRequestUtil.setLogEnabled(false)
        HttpRequestUtil.setPrintRequestUrlOnFailure(false)
        val options = MapLibreMapOptions.createFromAttributes(context)
            // Drawn like everything else, or the map would stay behind while a screen slides over it.
            .textureMode(true)
            .rotateGesturesEnabled(false).tiltGesturesEnabled(false).compassEnabled(false).logoEnabled(false)
            // The credit is always written on the map, by the screen.
            .attributionEnabled(false)
            .maxZoomPreference(18.0)
            .camera(area.camera)
        view = MapView(context, options)
        // The people are read one by one from what is drawn over it.
        view.importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
        // With a keyboard Android would put a grey veil over the whole map.
        view.defaultFocusHighlightEnabled = false
        view.onCreate(null)
        view.contentDescription = null
        view.addOnStyleImageMissingListener { name -> style?.let { loaded -> MapDrawings.image(name, context)?.let { loaded.addImage(name, it) } } }
        view.addOnLayoutChangeListener { _, left, top, right, bottom, oldLeft, oldTop, oldRight, oldBottom ->
            // The people can be known before the map has a size. Nothing else may happen after that, with the phone still.
            if (right - left != oldRight - oldLeft || bottom - top != oldBottom - oldTop) {
                view.post {
                    limitedZoom = null
                    limit()
                    if (isFollowing) move(animated = false)
                }
            }
        }
        // Inside Compose a new frame of the map does not always reach the screen by itself: the map was
        // ready, and stayed empty until something else was drawn.
        view.addOnDidFinishRenderingFrameListener { _, _, _ -> view.postInvalidateOnAnimation() }
        view.addOnDidBecomeIdleListener { view.postInvalidateDelayed(SETTLED) }
        view.getMapAsync { ready ->
            map = ready
            eyes.map = ready
            ready.addOnCameraMoveStartedListener { reason ->
                if (reason == MapLibreMap.OnCameraMoveStartedListener.REASON_API_GESTURE) isFollowing = false
            }
            ready.addOnCameraMoveListener {
                if (!isFollowing) limit()
                eyes.moves++
            }
            ready.addOnCameraIdleListener {
                limit()
                eyes.moves++
            }
            look = null
            wanted?.let(::setStyle)
        }
    }

    // Lifecycle

    fun follow(event: Lifecycle.Event) {
        when (event) {
            Lifecycle.Event.ON_START -> view.onStart()
            Lifecycle.Event.ON_RESUME -> view.onResume()
            Lifecycle.Event.ON_PAUSE -> view.onPause()
            Lifecycle.Event.ON_STOP -> view.onStop()
            else -> return
        }
        reached = event.targetState
    }

    /** Goes down every step, also when the screen goes away while it is in front. */
    fun close() {
        if (reached == Lifecycle.State.RESUMED) view.onPause()
        if (reached.isAtLeast(Lifecycle.State.STARTED)) view.onStop()
        eyes.map = null
        map = null
        style = null
        view.onDestroy()
    }

    // Style

    private var wanted: Look? = null

    fun setStyle(new: Look) {
        wanted = new
        val map = map ?: return
        val old = look
        if (new == old) return
        look = new
        style = null
        if (new.server == ServerAddress.DEMO) {
            limitedZoom = null
            limit()
        } else if (new.area != old?.area) {
            goToStart()
        }
        map.setStyle(Style.Builder().fromJson(text(new))) { loaded ->
            style = loaded
            applyDetails()
            drawAreas()
            // Before the style is there the map does not change its zoom.
            goToStart()
            if (isFollowing) move(animated = false)
            eyes.moves++
        }
    }

    /** The server can say late where its map is. Whoever has nobody to look at would stay over another country. */
    private fun goToStart() {
        val look = look ?: return
        if (!hasLooked && isFollowing && look.server != ServerAddress.DEMO) map?.cameraPosition = look.area.camera
    }

    /** The zoom at which the limits below were counted. */
    private var limitedZoom: Double? = null

    /**
     * There is little map inside the app, and the closer one looks, the further the middle of the
     * screen can go. Not while the app itself moves the map: a limit that changes on the way would
     * leave it beside the place where it was going.
     */
    private fun limit() {
        val map = map ?: return
        if (wanted?.server != ServerAddress.DEMO || view.height == 0) return
        val zoom = map.cameraPosition.zoom
        if (limitedZoom?.let { abs(it - zoom) < 0.01 } == true) return
        limitedZoom = zoom
        val dp = context.resources.displayMetrics.density.toDouble()
        val (width, height) = view.width / dp to view.height / dp
        val widest = DemoMap.widest(width, height)
        map.setMinZoomPreference(widest)
        val reach = DemoMap.reach(maxOf(zoom, widest), width, height)
        map.setLatLngBoundsForCameraTarget(LatLngBounds.from(reach.north, reach.east, reach.south, reach.west))
    }

    private fun text(look: Look): String {
        var text = context.assets.open("${look.theme.map}.json").bufferedReader().use { it.readText() }
        text = look.area.writtenIn(text).replace("{server}", look.server.text)
        // The map inside the app stops one level earlier.
        if (look.server == ServerAddress.DEMO) text = text.replace("\"maxzoom\":15", "\"maxzoom\":14")
        // Names are chosen in this order: Italian, English, the one of the place. Streets and shops only have the last.
        return if (look.language == Language.ITALIAN) text else text.replace("[\"get\",\"name:it\"],", "")
    }

    fun showDetails(wanted: Boolean) {
        if (wanted == isDetailed) return
        isDetailed = wanted
        applyDetails()
    }

    /** Their layers are in every style, hidden. */
    private fun applyDetails() {
        for (layer in style?.layers.orEmpty()) {
            if (layer.id.startsWith("detail_")) layer.setProperties(visibility(if (isDetailed) Property.VISIBLE else Property.NONE))
        }
    }

    // People

    fun show(new: List<Pin>, theme: Theme) {
        if (new == pins && theme == this.theme) return
        val haveMoved = new.map { it.place } != pins.map { it.place }
        pins = new
        this.theme = theme
        drawAreas()
        if (isFollowing && haveMoved) move()
    }

    /** Where each person can be. */
    private fun drawAreas() {
        val style = style ?: return
        val areas = FeatureCollection.fromFeatures(
            pins.filter { it.isLit && !it.isMe }.map { pin ->
                val corners = pin.place.circle(pin.accuracyM, points = 72).map { org.maplibre.geojson.Point.fromLngLat(it.lon, it.lat) }
                Feature.fromGeometry(Polygon.fromLngLats(listOf(corners + corners.first())))
            },
        )
        val source = style.getSourceAs<GeoJsonSource>(AREAS)
        if (source != null) return source.setGeoJson(areas)
        style.addSource(GeoJsonSource(AREAS, areas))
        val color = theme.halo.toArgb()
        val fill = FillLayer(AREAS, AREAS).withProperties(fillColor(color), fillOpacity(0.28f))
        val edge = LineLayer("area-edges", AREAS).withProperties(lineColor(color), lineOpacity(0.5f), lineWidth(1f))
        // Under the names of the streets.
        val names = style.layers.firstOrNull { it is SymbolLayer }
        if (names == null) style.addLayer(fill) else style.addLayerBelow(fill, names.id)
        style.addLayerAbove(edge, AREAS)
    }

    // Camera

    fun look(new: MapTarget, covered: Covered) {
        val isNew = new != target
        if (!isNew && covered == this.covered && hasLooked) return
        target = new
        this.covered = covered
        if (isNew) isFollowing = true
        if (isFollowing) move()
    }

    private fun move(animated: Boolean = true) {
        val map = map ?: return
        val person = target?.person
        val wanted = if (person == null) pins else pins.filter { it.id == person }
        if (wanted.isEmpty() || view.height == 0) return
        val bounds = LatLngBounds.Builder()
        // At least 250 m around: closer than that, one street would fill the screen.
        for (pin in wanted) pin.place.circle(maxOf(pin.accuracyM * 1.2, 250.0), points = 4).forEach { bounds.include(it.latLng) }
        val dp = context.resources.displayMetrics.density
        // A figure stands above its place, a lamp is around it.
        val above = if (wanted.any { it.figure != null }) 62 else 30
        var top = covered.top + above * dp
        val bottom = covered.bottom + 40 * dp
        val side = (46 * dp).roundToInt()
        // With very large text the panel is tall: the pins can then come closer to the buttons.
        top -= (110 * dp - (view.height - top - bottom)).coerceIn(0f, 60 * dp)
        // Before the panel is measured there can be no room left.
        if (view.height - top - bottom <= 40 * dp) return
        val camera = map.getCameraForLatLngBounds(bounds.build(), intArrayOf(side, top.roundToInt(), side, bottom.roundToInt())) ?: return
        val update = CameraUpdateFactory.newCameraPosition(camera)
        limitedZoom?.let {
            limitedZoom = null
            map.setLatLngBoundsForCameraTarget(null)
        }
        if (animated && hasLooked && ValueAnimator.areAnimatorsEnabled()) map.easeCamera(update, 500) else map.moveCamera(update)
        // Without a style the zoom does not change: then this has to be done again.
        hasLooked = style != null
    }

    private companion object {
        const val AREAS = "areas"
    }
}

/** The people over the map, which stays below and gets every gesture. */
@Composable
private fun Pins(pins: List<Pin>, eyes: MapEyes, compass: Compass, select: (DeviceId) -> Unit, map: @Composable () -> Unit) {
    val current by rememberUpdatedState(pins)
    val choose by rememberUpdatedState(select)
    val places = remember { mutableMapOf<DeviceId, Placed>() }
    Box(
        // It only watches: a touch that is not on a person, or that moves, belongs to the map.
        Modifier.fillMaxSize().pointerInput(Unit) {
            awaitEachGesture {
                val down = awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
                val up = waitForUpOrCancellation(PointerEventPass.Initial) ?: return@awaitEachGesture
                val isTap = (up.position - down.position).getDistance() < viewConfiguration.touchSlop &&
                    up.uptimeMillis - down.uptimeMillis < viewConfiguration.longPressTimeoutMillis
                if (!isTap) return@awaitEachGesture
                val touched = current.mapNotNull { pin -> pin.id?.let { id -> places[id]?.let { id to it } } }
                    .filter { (_, placed) -> placed.isTouched(down.position, density) }.maxByOrNull { (_, placed) -> placed.depth }
                touched?.let { (id, _) -> choose(id) }
            }
        },
    ) {
        map()
        val slides = pins.associate { pin -> pin.id to key(pin.id) { slide(pin.place) } }
        Layout({ for (pin in pins) key(pin.id) { PinLabel(pin, compass) { pin.id?.let(choose) } } }, Modifier.fillMaxSize()) { items, limits ->
            val size = Constraints.fixed(PIN_WIDTH.roundToPx(), PIN_HEIGHT.roundToPx())
            val labels = items.map { it.measure(size) }
            layout(limits.maxWidth, limits.maxHeight) {
                places.clear()
                val points = pins.map { pin -> slides[pin.id]?.invoke()?.let(eyes::point) }
                // The order never changes, so that people do not swap places while the map moves.
                val people = pins.indices.filter { !pins[it].isMe && points[it] != null }
                // A figure rises above its place, and the name of a lamp hangs lower: one over the other needs the most room.
                val figures = people.count { pins[it].figure != null }
                val beside = 62.dp.toPx().toDouble()
                val above = (if (figures == 0) 62.dp else if (figures == people.size) 88.dp else 101.dp).toPx().toDouble()
                val shifts = PinLayout.shifts(people.map { Point(points[it]!!.x.toDouble(), points[it]!!.y.toDouble()) }, Point(beside, above))
                for ((index, pin) in pins.withIndex()) {
                    val shift = people.indexOf(index).takeIf { it >= 0 }?.let { Offset(shifts[it].x.toFloat(), shifts[it].y.toFloat()) } ?: Offset.Zero
                    val ground = (points[index] ?: continue) + shift
                    val x = ground.x - PIN_WIDTH.toPx() / 2
                    val y = ground.y - pin.ground.toPx()
                    // Far away the numbers are too large to be placed, and nobody would see them.
                    if (abs(x) > 20_000 || abs(y) > 20_000) continue
                    // Whoever is lower on the screen is in front, as on a table.
                    val depth = if (pin.isMe) 0f else (if (pin.isLit) 2f else 1f) + (ground.y / 6_000).coerceIn(0f, 0.9f)
                    labels[index].place(x.roundToInt(), y.roundToInt(), depth)
                    pin.id?.let { places[it] = Placed(Offset(ground.x, y), pin.height.toPx(), depth) }
                }
            }
        }
    }
}

/** Where a person was drawn: the middle of the top. */
private class Placed(val top: Offset, val height: Float, val depth: Float) {
    /** Only the lamp and its name answer to a touch, not the empty corners. */
    fun isTouched(at: Offset, density: Float) =
        abs(at.x - top.x) <= 32 * density && at.y - top.y in -4 * density..height + 26 * density
}
