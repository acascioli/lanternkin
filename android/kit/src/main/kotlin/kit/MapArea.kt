package kit

import engine.replaceWith
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import java.io.File
import java.io.IOException
import kotlin.math.PI
import kotlin.math.asinh
import kotlin.math.atan
import kotlin.math.ln
import kotlin.math.sinh
import kotlin.math.tan

/** Where the map of a server is detailed. Whoever installs a server chooses it. */
@ConsistentCopyVisibility
data class MapArea private constructor(
    /** At least one. The first is where the map opens. */
    val boxes: List<Box>,
) {
    /** In degrees. */
    data class Box(val west: Double, val south: Double, val east: Double, val north: Double)

    data class Start(val center: Place, val zoom: Double)

    @Serializable
    private data class Answer(val boxes: List<List<Double>>)

    internal val text get() = Json.encodeToString(Answer(boxes.map { listOf(it.west, it.south, it.east, it.north) }))

    /** The styles have two empty places: the box that holds everything, and the shape of the area. */
    fun writtenIn(style: String): String {
        val bounds = listOf(boxes.minOf { it.west }, boxes.minOf { it.south }, boxes.maxOf { it.east }, boxes.maxOf { it.north })
        val shapes = boxes.joinToString(",", "[", "]") { (west, south, east, north) ->
            "[[[$west,$south],[$east,$south],[$east,$north],[$west,$north],[$west,$south]]]"
        }
        return style.replace("\"{bounds}\"", bounds.joinToString(",", "[", "]")).replace("\"{area}\"", shapes)
    }

    /** The first box, as large as it can be on a phone. */
    val start: Start
        get() {
            val box = boxes.first()
            // On the square map of the world, from 0 to 1.
            fun height(lat: Double) = asinh(tan(lat.coerceIn(-85.0, 85.0) * PI / 180)) / (2 * PI)
            val (bottom, top) = height(box.south) to height(box.north)
            val zoom = minOf(ln(390.0 / 512 / ((box.east - box.west) / 360)), ln(500.0 / 512 / maxOf(top - bottom, 1e-9))) / ln(2.0)
            val middle = atan(sinh((bottom + top) * PI)) * 180 / PI
            return Start(Place.of(middle, (box.west + box.east) / 2), zoom.coerceIn(0.0, 14.0))
        }

    companion object {
        /** What every server had before there was a choice. */
        val ITALY = MapArea(listOf(Box(6.5, 35.3, 18.7, 47.2)))
        private const val MOST = 20
        private val json = Json { ignoreUnknownKeys = true }

        /** Null unless every box is good: the numbers come from a server, and end up inside the style of the map. */
        fun read(data: ByteArray): MapArea? {
            val answer = try {
                json.decodeFromString<Answer>(data.decodeToString())
            } catch (_: IllegalArgumentException) {
                return null
            }
            if (answer.boxes.size !in 1..MOST) return null
            return MapArea(answer.boxes.map { box(it) ?: return null })
        }

        /** The comparisons are false for whatever is not a number. */
        private fun box(sides: List<Double>): Box? {
            if (sides.size != 4) return null
            val (west, south, east, north) = sides
            val isGood = west >= -180 && east <= 180 && west < east && south >= -90 && north <= 90 && south < north
            return if (isGood) Box(west, south, east, north) else null
        }

        /** Asks a server for its area. Null when nothing certain is known, so that what was known stays. */
        suspend fun askedOf(server: ServerAddress, transport: Transport = Network): MapArea? {
            val answer = try {
                transport.send(Request("GET", "${server.text}/maps/area.json", token = null))
            } catch (_: IOException) {
                return null
            }
            return when (answer.status) {
                200 -> read(answer.body)
                404 -> ITALY
                else -> null
            }
        }
    }
}

/** The area of the last answer, for when the app opens without a network. */
class MapAreaStore(folder: File) {
    @Serializable
    private data class Record(val server: String, val area: String)

    private val file = File(folder, "map-area.json")

    fun area(server: ServerAddress): MapArea? = try {
        Json.decodeFromString<Record>(file.readText()).takeIf { it.server == server.text }?.let { MapArea.read(it.area.toByteArray()) }
    } catch (_: IOException) {
        null
    } catch (_: IllegalArgumentException) {
        null
    }

    fun keep(area: MapArea, server: ServerAddress) {
        try {
            file.replaceWith(Json.encodeToString(Record(server.text, area.text)).toByteArray())
        } catch (_: IOException) {
            // It is asked again at the next opening.
        }
    }

    fun erase() {
        file.delete()
    }
}
