package kit

import engine.Fix
import engine.PauseStore
import engine.SendReason
import engine.replaceWith
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import message.DeviceId
import message.MessageException
import message.Position
import message.PositionMessage
import java.io.File
import java.io.IOException
import java.time.Duration
import java.time.Instant
import java.time.LocalTime
import java.time.ZoneId
import kotlin.math.ceil
import kotlin.math.roundToInt

/** The end of a pause that has none. */
val UNTIL_RESUMED: Instant = Instant.ofEpochMilli(PauseStore.UNTIL_RESUMED)

enum class PauseLength {
    HOUR, UNTIL_TOMORROW, UNTIL_RESUMED;

    /**
     * Tomorrow begins at eight. Before four in the morning it is still the same
     * night, so the next eight o'clock is the one that is meant.
     */
    fun end(from: Instant, zone: ZoneId = ZoneId.systemDefault()): Instant = when (this) {
        HOUR -> from + Duration.ofHours(1)
        UNTIL_TOMORROW -> {
            val late = from.atZone(zone).plusHours(4)
            val day = if (late.toLocalTime() < EIGHT) late.toLocalDate() else late.toLocalDate().plusDays(1)
            day.atTime(EIGHT).atZone(zone).toInstant()
        }
        UNTIL_RESUMED -> kit.UNTIL_RESUMED
    }

    private companion object {
        val EIGHT: LocalTime = LocalTime.of(8, 0)
    }
}

class SendReport(val kind: Kind, val error: ServerError?, val milliseconds: Long) {
    sealed interface Kind {
        data class Position(val reason: SendReason) : Kind
        data class Status(val state: SharingState) : Kind
    }
}

/**
 * The only way out of the phone. It compares what the person wants with what
 * the server was last told, and sends whatever closes the gap: first the state,
 * then at most one position, the most recent.
 *
 * [clock] is in milliseconds, never goes back and counts while the phone sleeps.
 */
class Sharing(
    private val accounts: AccountStore,
    private val pause: PauseStore,
    folder: File,
    private var allowed: Boolean = true,
    private val transport: Transport = Network,
    private val date: () -> Instant = Instant::now,
    private val clock: () -> Long,
    private val report: (SendReport) -> Unit = {},
) {
    data class Status(
        val state: SharingState = SharingState.ACTIVE,
        /** End of the pause; [UNTIL_RESUMED] when it has none. */
        val pausedUntil: Instant? = null,
        /** Paused or blocked here, but the server does not know yet. */
        val mayStillBeVisible: Boolean = false,
        val lastSentAt: Instant? = null,
        val lastReason: SendReason? = null,
        val problem: Problem? = null,
        /** By the clock of [Sharing]: when what is still unsaid can be tried again. Null when only something new helps. */
        val retryAtMs: Long? = null,
        /** They have not agreed, or have stopped sharing. */
        val notShared: Set<DeviceId> = emptySet(),
    )

    sealed interface Problem {
        data class Server(val error: ServerError) : Problem

        /** The server does not know this phone: a new invite is needed. */
        data object NotRegistered : Problem
        data object Storage : Problem
    }

    @Serializable
    private data class Goal(val state: SharingState, val untilMs: Long? = null)

    private class Outgoing(val fix: Fix, val reason: SendReason, val isMoving: Boolean, val battery: Int?)

    /** Survives the process, so that a pause the server never heard of is declared later. */
    @Serializable
    private data class Memory(
        /** What the server was last told. Nothing yet: it takes every new phone as active. */
        val declared: Goal? = null,
        val lastSentAtMs: Long? = null,
        val lastReason: SendReason? = null,
        /** A position has left this phone, even if no answer came back: the server may have it. */
        val hasTried: Boolean = false,
    )

    /** One thread at a time touches what follows. While one waits for the network, the others go on. */
    private val lane = Dispatchers.Default.limitedParallelism(1)
    private val scope = CoroutineScope(SupervisorJob() + lane)
    private val turn = Mutex()

    private val file = File(folder, "sharing.json")
    private var memory = try {
        Json.decodeFromString<Memory>(file.readText())
    } catch (_: IOException) {
        Memory()
    } catch (_: IllegalArgumentException) {
        Memory()
    }
    private var pending: Outgoing? = null

    /** The last position sent, for whoever agrees later. Forgotten as soon as nothing is shared. */
    private var latest: Outgoing? = null
    private var problem: Problem? = null
    private var notShared: Set<DeviceId> = emptySet()

    /** Grows when the person changes their mind. */
    private var generation = 0
    private var flight: Deferred<*>? = null
    private var failures = 0
    private var waitUntil = Long.MIN_VALUE

    // MARK: What the person wants

    /**
     * The pause is stored before anything else, and from then on no position
     * leaves. False when the server could not be told yet.
     *
     * @throws IOException when it cannot be stored: then there is no pause.
     */
    suspend fun startPause(until: Instant): Boolean = withContext(lane) {
        pause.set(until.toEpochMilli())
        changedMind()
    }

    /** @throws IOException when it cannot be stored: then the pause goes on. */
    suspend fun endPause(): Boolean = withContext(lane) {
        pause.set(null)
        changedMind()
    }

    /** Without the permission to read the position always, there is nothing to share. */
    suspend fun setAllowed(allowed: Boolean): Boolean = withContext(lane) {
        if (allowed == this@Sharing.allowed) return@withContext true
        this@Sharing.allowed = allowed
        changedMind()
    }

    /** Replaces the position still waiting, if any. True when nothing is left to say. */
    suspend fun submit(fix: Fix, reason: SendReason, isMoving: Boolean, battery: Int?): Boolean = withContext(lane) {
        pending = Outgoing(fix, reason, isMoving, battery)
        run()
    }

    /**
     * People who share with me now. Whoever was left out of the last position, because
     * they had not agreed yet, receives it: at home a new one could take an hour.
     */
    suspend fun agreed(ids: Set<DeviceId>) = withContext(lane) {
        val last = latest
        if (last == null || notShared.none { it in ids }) return@withContext
        notShared -= ids
        if (pending == null) pending = last
        run()
        Unit
    }

    /**
     * The last position goes again, with its own age: something else in the message has changed.
     * False when there is none.
     */
    suspend fun sendAgain(): Boolean = withContext(lane) {
        val last = pending ?: latest
        if (last == null || goal().state != SharingState.ACTIVE) return@withContext false
        // A new one: the same position may be travelling right now, as it was before the change.
        pending = Outgoing(last.fix, last.reason, last.isMoving, last.battery)
        run()
        true
    }

    /** [now] skips the wait after a failure: the network is back, or somebody is looking. */
    suspend fun retry(now: Boolean = false): Boolean = withContext(lane) {
        if (now) waitUntil = Long.MIN_VALUE
        run()
    }

    /** What the server believes about this phone. The phone is right. */
    suspend fun serverBelieves(state: SharingState) = withContext(lane) {
        if (state == goal().state) return@withContext
        remember { it.copy(declared = Goal(if (state == SharingState.ACTIVE) state else SharingState.BLOCKED)) }
        run()
        Unit
    }

    /** The account is gone, and with it what its server was told. */
    suspend fun forget() = withContext(lane) {
        pending = null
        latest = null
        problem = null
        notShared = emptySet()
        waitUntil = Long.MIN_VALUE
        failures = 0
        flight?.cancel()
        remember { Memory() }
    }

    suspend fun status(): Status = withContext(lane) {
        val goal = goal()
        Status(
            state = goal.state,
            pausedUntil = goal.untilMs?.let(Instant::ofEpochMilli),
            mayStillBeVisible = goal.state != SharingState.ACTIVE && memory.declared != goal && (memory.hasTried || memory.lastSentAtMs != null),
            lastSentAt = memory.lastSentAtMs?.let(Instant::ofEpochMilli),
            lastReason = memory.lastReason,
            problem = problem,
            retryAtMs = waitUntil.takeIf { problem is Problem.Server && (pending != null || mustDeclare(goal)) },
            notShared = notShared,
        )
    }

    // MARK: Closing the gap

    private fun goal(): Goal {
        val end = pause.endMs
        return when {
            end != null && date().toEpochMilli() < end -> Goal(SharingState.PAUSED, end)
            allowed -> Goal(SharingState.ACTIVE)
            else -> Goal(SharingState.BLOCKED)
        }
    }

    /** The server believes something else. */
    private fun mustDeclare(goal: Goal): Boolean {
        val declared = memory.declared
        return if (goal.state == SharingState.ACTIVE) declared != null && declared.state != SharingState.ACTIVE else declared != goal
    }

    private suspend fun changedMind(): Boolean {
        generation += 1
        waitUntil = Long.MIN_VALUE
        failures = 0
        flight?.cancel()
        return run()
    }

    /** The runs queue up here. Whoever asked may go away: the work goes on without them. */
    private suspend fun run(): Boolean = scope.async { turn.withLock { work() } }.await()

    /** True when nothing is left to say. */
    private suspend fun work(): Boolean {
        var corrections = 0
        while (true) {
            val account = when (val state = accounts.load()) {
                is AccountState.Ready -> state.account
                is AccountState.New -> {
                    pending = null
                    latest = null
                    return true
                }
                AccountState.Locked -> return stop(Problem.Storage)
            }
            if (!account.isRegistered) return stop(Problem.NotRegistered)
            val goal = goal()
            if (goal.state != SharingState.ACTIVE) {
                pending = null
                latest = null
            }
            val mustDeclare = mustDeclare(goal)
            val item = pending
            if (!mustDeclare && item == null) return true
            if (clock() < waitUntil) return false

            val startedWith = generation
            try {
                if (mustDeclare) declare(goal, account) else if (item != null) send(item, account)
                failures = 0
                problem = null
            } catch (error: ServerError) {
                if (generation != startedWith) continue
                when {
                    error is ServerError.OutOfOrder && corrections < MAX_CORRECTIONS -> {
                        corrections += 1
                        try {
                            accounts.nextOrder(after = error.last)
                        } catch (_: IOException) {
                            return stop(Problem.Storage)
                        }
                    }
                    error == ServerError.NotActive && corrections < MAX_CORRECTIONS -> {
                        corrections += 1
                        remember { it.copy(declared = Goal(SharingState.BLOCKED)) }
                    }
                    error == ServerError.Unauthorized -> {
                        try {
                            accounts.change { it.copy(isRegistered = false) }
                        } catch (_: IOException) {
                            // The server will say it again.
                        }
                        remember { it.copy(declared = null) }
                        return stop(Problem.NotRegistered)
                    }
                    else -> {
                        // The same request would be refused again: only a new position may differ.
                        if (error is ServerError.Refused) pending = null
                        waitUntil = clock() + minOf(LONGEST_WAIT_MS, FIRST_WAIT_MS shl minOf(failures, 10))
                        failures += 1
                        return stop(Problem.Server(error))
                    }
                }
            } catch (_: IOException) {
                if (generation != startedWith) continue
                return stop(Problem.Storage)
            }
        }
    }

    private fun stop(why: Problem): Boolean {
        problem = why
        return false
    }

    private suspend fun declare(goal: Goal, account: Account) {
        val status = when (goal.state) {
            SharingState.ACTIVE -> DeclaredStatus.Active
            SharingState.BLOCKED -> DeclaredStatus.Blocked
            SharingState.PAUSED -> DeclaredStatus.Paused(goal.untilMs.takeIf { it != PauseStore.UNTIL_RESUMED }?.let(::secondsUntil))
        }
        val order = accounts.nextOrder()
        travel(SendReport.Kind.Status(goal.state), account) { it.declare(status, order) }
        remember { it.copy(declared = goal) }
    }

    private fun secondsUntil(endMs: Long) = ((endMs - date().toEpochMilli() + 999) / 1_000).coerceIn(1, LONGEST_PAUSE_S)

    private suspend fun send(item: Outgoing, account: Account) {
        val order = accounts.nextOrder()
        val now = date().epochSecond
        val position = Position(
            isMoving = item.isMoving, battery = item.battery, counter = order,
            fixedAt = minOf(Math.floorDiv(item.fix.atMs, 1_000L), now), sentAt = now,
            latE7 = (item.fix.lat * 1e7).roundToInt(), lonE7 = (item.fix.lon * 1e7).roundToInt(),
            accuracyM = ceil(item.fix.accuracyM).toLong().coerceIn(0, 1_000_000), figure = account.figure?.number,
        )
        val boxes = mutableMapOf<DeviceId, ByteArray>()
        for (person in accounts.people.all) {
            try {
                boxes[person.id] = PositionMessage.seal(position, account.identity, person.card.contact)
            } catch (_: MessageException) {
                // A key that cannot be used: the others must not wait for it.
            }
        }
        if (boxes.isNotEmpty()) {
            if (!memory.hasTried) remember { it.copy(hasTried = true) }
            notShared = travel(SendReport.Kind.Position(item.reason), account) { it.send(boxes, order) }
            latest = item
            remember { it.copy(lastSentAtMs = date().toEpochMilli(), lastReason = item.reason) }
        }
        if (pending === item) pending = null
    }

    private suspend fun <T> travel(kind: SendReport.Kind, account: Account, request: suspend (ServerClient) -> T): T {
        val client = ServerClient(account.server, account.token, transport)
        val started = clock()
        val flight = scope.async { request(client) }
        this.flight = flight
        var error: ServerError? = null
        try {
            return flight.await()
        } catch (e: ServerError) {
            error = e
            throw e
        } catch (_: CancellationException) {
            // Only the request was stopped, by somebody who changed their mind.
            error = ServerError.Unreachable
            throw error
        } finally {
            this.flight = null
            report(SendReport(kind, error, clock() - started))
        }
    }

    private fun remember(change: (Memory) -> Memory) {
        memory = change(memory)
        try {
            // It holds times, never places.
            file.replaceWith(Json.encodeToString(memory).toByteArray())
        } catch (_: IOException) {
            // Still true in this process. In the next one the server is told once more.
        }
    }

    private companion object {
        const val MAX_CORRECTIONS = 3
        const val FIRST_WAIT_MS = 30_000L
        const val LONGEST_WAIT_MS = 15 * 60_000L
        const val LONGEST_PAUSE_S = 366 * 24 * 3_600L
    }
}
