package app

import android.Manifest.permission.POST_NOTIFICATIONS
import android.app.ActivityManager
import android.app.ApplicationExitInfo
import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import engine.DetailKey
import engine.EngineState
import engine.PauseStore
import engine.SendReason
import kit.AccountState
import kit.AccountStore
import kit.AskAnswer
import kit.Asking
import kit.Demo
import kit.Figure
import kit.FileVault
import kit.Inbox
import kit.MapArea
import kit.MapAreaStore
import kit.OutageWatch
import kit.Pairing
import kit.PairingProblem
import kit.PauseLength
import kit.PeopleStore
import kit.Permissions
import kit.Person
import kit.PersonCard
import kit.PersonStatus
import kit.Presence
import kit.Scanned
import kit.SendReport
import kit.ServerAddress
import kit.ServerClient
import kit.ServerError
import kit.Sharing
import kit.SharingState
import kit.Trouble
import kit.UNTIL_RESUMED
import kit.code
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import message.DeviceId
import message.MessageError
import java.io.File
import java.io.IOException
import java.time.Duration
import java.time.Instant
import kotlin.time.Duration.Companion.minutes
import kotlin.time.Duration.Companion.seconds

/** One person, as the screens show them. */
data class PersonRow(
    val person: Person,
    val presence: Presence,
    val status: PersonStatus,
    /** Their box cannot be read by this version of the app. */
    val needsUpdate: Boolean,
) {
    val id get() = person.id
    val name get() = person.card.name
}

/**
 * Puts the pieces together and tells the screens what to show. Everything happens on the main thread.
 *
 * With a [demo] it shows made-up people. A model like that never has an account and never starts, so
 * nothing it does can reach a server or a sensor.
 */
class AppModel(private val context: Context, val choices: Choices = Choices(context), private val demo: Demo? = null) {
    enum class Stage {
        /** The data cannot be read. */
        WAITING,

        /** Nobody is registered on this phone. */
        NEW,
        READY,
    }

    /** Where the removal of this phone from the server has got to. */
    enum class Deletion { NONE, TRAVELLING, WAITING, DONE }

    enum class NotificationAccess { NOT_ASKED, ALLOWED, REFUSED }

    var stage by mutableStateOf(Stage.WAITING)
        private set
    var myName by mutableStateOf("")
        private set

    /** How the others see me. Null: with my initial. */
    var myFigure by mutableStateOf<Figure?>(null)
        private set

    /** Known from the first code on: the maps are there too. */
    var server by mutableStateOf<ServerAddress?>(null)
        private set

    /** Where that server has a detailed map. */
    var mapArea by mutableStateOf(MapArea.ITALY)
        private set
    var people by mutableStateOf<List<PersonRow>>(emptyList())
        private set
    var sharingStatus by mutableStateOf(Sharing.Status())
        private set
    var readingProblem by mutableStateOf<PairingProblem?>(null)
        private set
    var permissions by mutableStateOf(context.readPermissions())
        private set
    var notifications by mutableStateOf(NotificationAccess.NOT_ASKED)
        private set

    /** The server is being told about a pause that has just begun. */
    var isTellingServer by mutableStateOf(false)
        private set

    /** Somebody was removed, and the server could not be told. */
    var hasGoodbyes by mutableStateOf(false)
        private set

    /** People removed whom the server still shows my last position to. */
    private var goodbyes by mutableIntStateOf(0)

    /** Something was here before and could not be used: a new installation, or another phone. */
    var startsOver by mutableStateOf(false)
        private set

    /** The requests for a fresh position still shown. */
    var asks by mutableStateOf<Map<DeviceId, Asking>>(emptyMap())
        private set

    /** False until the server says so: an older one, or one without a key of Apple, cannot. */
    var canAsk by mutableStateOf(demo != null)
        private set

    /** The server has said whether it can ask, since the app was opened. */
    private var knowsCanAsk = false
    var deletion by mutableStateOf(Deletion.NONE)
        private set

    /** What the administrator of the server needs to remove this phone. */
    var myCode by mutableStateOf("")
        private set

    /** Somebody stopped the app from the settings of the phone, and until now nothing was sent. */
    var stoppedSince by mutableStateOf<Instant?>(null)
        private set

    val isDemo get() = demo != null
    val tracker: Tracker
    val notices = Notices(context) { this }
    val pairing: Pairing

    private val scope: CoroutineScope = MainScope()
    private val accounts: AccountStore
    private val pause: PauseStore
    private val sharing: Sharing
    private val inbox: Inbox
    private val outage: OutageWatch
    private val areas: MapAreaStore
    private var askingArea: Job? = null
    private var reading: Job? = null
    private var tellingFigure: Job? = null
    private var isDeleting = false
    private var isOnline = false

    /** When to try again to say goodbye to somebody, or to delete an earlier phone. */
    private var errandAtMs: Long? = null

    /** The app is on the screen. */
    private val isOpen get() = reading != null
    private var demoPausedSince by mutableStateOf<Instant?>(null)

    init {
        // Android never copies this folder elsewhere.
        val folder = File(context.noBackupFilesDir, if (demo == null) "lanternkin" else "demo").apply { mkdirs() }
        tracker = Tracker(context, folder)
        accounts = AccountStore(
            vault = FileVault(File(folder, "account"), ChipKey("account")),
            old = FileVault(File(folder, "previous"), ChipKey("previous")),
            people = PeopleStore(folder),
        )
        pause = PauseStore(folder)
        outage = OutageWatch(folder)
        areas = MapAreaStore(folder)
        pairing = Pairing(accounts)
        inbox = Inbox(accounts, folder, clock = ::sinceBoot)
        sharing = Sharing(
            accounts, pause, folder, allowed = isAllowed, clock = ::sinceBoot,
            report = { report ->
                scope.launch {
                    tracker.record(report)
                    heard(report.error)
                }
            },
        )
    }

    // MARK: Demonstration

    /** In the place of [start] and [opened]: the made-up people move while somebody is looking. */
    suspend fun runDemo() {
        permissions = Permissions(Permissions.Location.ALWAYS, isPrecise = true, isLocationOn = true, isBatteryFree = true)
        server = ServerAddress.DEMO
        stage = Stage.READY
        while (true) {
            if (sharingStatus.pausedUntil?.let { it <= Instant.now() } == true) endPause()
            tracker.stand(Demo.MY_PLACE)
            showPeople()
            delay(1.seconds)
        }
    }

    private fun askInDemo(demo: Demo, id: DeviceId, isAlert: Boolean) {
        val now = Instant.now()
        val answer: AskAnswer = demo.ask(id, now)
        asks = asks + (id to (asks[id] ?: Asking()).took(answer, isAlert, row(id)?.person?.last, serverNow = now.epochSecond, now))
    }

    // MARK: Start

    fun start() {
        tracker.beforeEvent = ::endPauseIfOver
        tracker.onAccessChanged = ::checkPermissions
        tracker.send = { fix, reason, isMoving, done ->
            scope.launch {
                try {
                    val isSaid = sharing.submit(fix, reason, isMoving, context.batteryLevel())
                    readSharing()
                    // Somebody has agreed, or has stopped, while the app was closed.
                    if (isSaid && !isOpen && people.any { (it.person.status == null) != (it.id in sharingStatus.notShared) }) read()
                } finally {
                    done()
                }
            }
        }
        loadAccount()
        readStop()
        deletion = if (pairing.hasPrevious) Deletion.WAITING else Deletion.NONE
        context.getSystemService(ConnectivityManager::class.java).registerDefaultNetworkCallback(
            object : ConnectivityManager.NetworkCallback() {
                override fun onAvailable(network: Network) {
                    scope.launch { isOnline = true }
                    held("retry") { tryAgain() }
                }

                override fun onLost(network: Network) {
                    scope.launch { isOnline = false }
                }
            },
        )
        // A pause or a permission may have changed while the app was closed.
        held("start") { finishWhatIsLeft() }
    }

    private fun loadAccount() {
        when (val state = accounts.load()) {
            is AccountState.Ready -> {
                val account = state.account
                myName = account.name
                myFigure = account.figure
                myCode = account.identity.id.code
                server = account.server
                mapArea = areas.area(account.server) ?: MapArea.ITALY
                stage = if (account.isRegistered || accounts.people.all.isNotEmpty()) Stage.READY else Stage.NEW
            }
            is AccountState.New -> {
                stage = Stage.NEW
                if (state.startsOver) startsOver = true
            }
            AccountState.Locked -> stage = Stage.WAITING
        }
        showPeople()
        hasGoodbyes = goodbyes > 0
    }

    /** Only the last one counts: after that this app has worked. */
    private fun readStop() {
        val last = context.getSystemService(ActivityManager::class.java)
            .getHistoricalProcessExitReasons(context.packageName, 0, 1).firstOrNull() ?: return
        if (stage == Stage.READY && last.reason == ApplicationExitInfo.REASON_USER_REQUESTED) stoppedSince = Instant.ofEpochMilli(last.timestamp)
    }

    fun forgetStop() {
        stoppedSince = null
    }

    /** One piece of work, with the phone awake until it ends. */
    private fun held(work: String, block: suspend () -> Unit): Job {
        val hold = WakeHold(context, work)
        return scope.launch { block() }.apply { invokeOnCompletion { hold.release() } }
    }

    // MARK: Service

    private val isAllowed get() = permissions.location == Permissions.Location.ALWAYS

    /** Without an account there is nobody to tell where this phone is, so no sensor works. */
    fun mayTrack(): Boolean {
        permissions = context.readPermissions()
        return isAllowed && stage != Stage.NEW
    }

    fun startTracking() {
        val end = pause.endMs?.takeIf { pause.isActive(System.currentTimeMillis()) }
        if (end == null) {
            // It may have ended while the app was closed.
            quietly { pause.set(null) }
            choices.pausedSince = null
        }
        if (end != null && end != PauseStore.UNTIL_RESUMED) tracker.alarms.setPauseEnd(end)
        tracker.start(isPaused = end != null)
        choices.wasTracking = true
        notices.forget(Notices.STOPPED)
    }

    /** The service was stopped, here or by Android. */
    fun stopTracking() = tracker.stop(isBlocked = !isAllowed && stage != Stage.NEW)

    private fun follow() {
        if (mayTrack()) {
            if (!tracker.isRunning && !EngineService.start(context)) serviceRefused()
        } else {
            EngineService.stop(context)
            stopTracking()
        }
    }

    /** Android did not let the service work: a permission is missing, or the battery limits are on. */
    fun serviceRefused() {
        permissions = context.readPermissions()
        if (stage == Stage.NEW) return
        // Only an opening is sure to work, but without the limits a later attempt does too.
        if (isAllowed) tracker.alarms.setCheck(sinceBoot() + ERRANDS_EVERY.inWholeMilliseconds)
        held("refused") {
            tellServerIfAllowed()
            tellStopped()
        }
    }

    private suspend fun tellServerIfAllowed() {
        // Read again here: by now it may have changed once more.
        sharing.setAllowed(isAllowed)
        sharing.retry()
        readSharing()
    }

    /** Said once. With the app open, the screen already says it. */
    private fun tellStopped() {
        if (tracker.isRunning || !choices.wasTracking || stage == Stage.NEW) return
        if (!isOpen) {
            if (!notices.areAllowed) return
            if (isAllowed) notices.tellStopped() else notices.tellBlocked()
        }
        choices.wasTracking = false
    }

    fun alarmRang(what: String?) {
        // Android keeps the phone awake only until this returns.
        val hold = WakeHold(context, "alarm")
        when {
            !tracker.isRunning -> checkPermissions()
            what == Alarms.CHECK -> tracker.check()
            what == Alarms.PAUSE_END -> endPauseIfOver()
        }
        if (what == Alarms.RETRY) {
            tracker.alarms.retryHasRung()
            held("retry") { finishWhatIsLeft(now = false) }
        }
        scope.launch {
            // The service, when it had to start, is there by now.
            delay(3.seconds)
            hold.release()
        }
    }

    fun startedByAndroid(cause: String) {
        tracker.record("boot", DetailKey.CAUSE to cause)
        checkPermissions()
    }

    /** Android says nothing when a permission changes: it is read at every opening and at every start. */
    fun checkPermissions() {
        follow()
        held("permission") {
            tellServerIfAllowed()
            if (!isAllowed) tellStopped()
        }
    }

    // MARK: Screens

    /** The app is on the screen: everything is read again, and then every 15 seconds. */
    fun opened() {
        tracker.record("opened")
        if (stage == Stage.WAITING) loadAccount()
        // What is on the screen may be hours old.
        showPeople()
        endPauseIfOver()
        scope.launch { sendIfOld() }
        askMapArea()
        knowsCanAsk = false
        startReading(asksOld = true)
    }

    /** Whoever runs the server can change it at any time. */
    private fun askMapArea() {
        val server = (accounts.load() as? AccountState.Ready)?.account?.server ?: return
        askingArea?.cancel()
        askingArea = scope.launch {
            val area = MapArea.askedOf(server) ?: return@launch
            mapArea = area
            areas.keep(area, server)
        }
    }

    private fun startReading(asksOld: Boolean = false) {
        reading?.cancel()
        reading = scope.launch {
            read()
            learnCanAsk()
            if (asksOld) askOldPositions()
            while (isActive) {
                delay(if (isWaitingForSomebody) READ_OFTEN_EVERY else READ_EVERY)
                read()
                learnCanAsk()
            }
        }
    }

    fun closed() {
        reading?.cancel()
        reading = null
    }

    val isPaused get() = sharingStatus.state == SharingState.PAUSED

    /** Paused or without the permission: I see nobody and nobody sees me. */
    val isHidden get() = sharingStatus.state != SharingState.ACTIVE

    val pausedSince get() = if (isDemo) demoPausedSince else choices.pausedSince?.let(Instant::ofEpochMilli)

    val troubles
        get() = Trouble.all(
            permissions, sharingStatus.problem, readingProblem, unreadable = people.any { it.needsUpdate }, goodbyesPending = hasGoodbyes,
        )

    /** Those who really see me: they agreed, and the server does not know that I stopped. */
    val watcherCount get() = people.count { it.person.status != null } + goodbyes

    fun row(id: DeviceId) = people.firstOrNull { it.id == id }

    /** Asks the server now, without leaving it to the next round. */
    suspend fun hasAgreed(id: DeviceId): Boolean {
        read()
        if (!isHidden) return row(id)?.person?.status != null
        return try {
            pairing.hasAgreed(id)
        } catch (_: PairingProblem) {
            false
        }
    }

    private suspend fun read() {
        if (deletion == Deletion.WAITING) finishDeletion()
        if (stage != Stage.READY) return
        sayGoodbyes()
        try {
            val me = inbox.refresh()
            readingProblem = null
            heard(null)
            showPeople()
            sharing.serverBelieves(me.state)
            sharing.agreed(accounts.people.all.filter { it.status != null }.map { it.id }.toSet())
        } catch (problem: PairingProblem) {
            readingProblem = problem
            if (problem is PairingProblem.Server) heard(problem.error)
            showPeople()
        }
        sharing.retry()
        readSharing()
        showPeople()
    }

    private suspend fun readSharing() {
        val found = sharing.status()
        if (found == sharingStatus) return planRetry()
        val mustTell = found.state != sharingStatus.state || found.pausedUntil != sharingStatus.pausedUntil ||
            found.mayStillBeVisible != sharingStatus.mayStillBeVisible
        sharingStatus = found
        planRetry()
        if (mustTell) notices.refreshOngoing()
    }

    /**
     * With the app closed, and the network always there, nothing else would try again. Without the
     * network there is no need: its return does.
     */
    private fun planRetry() {
        val now = sinceBoot()
        errandAtMs = when {
            goodbyes == 0 && deletion != Deletion.WAITING -> null
            else -> errandAtMs?.takeIf { it > now } ?: (now + ERRANDS_EVERY.inWholeMilliseconds)
        }
        tracker.alarms.setRetry(listOfNotNull(sharingStatus.retryAtMs, errandAtMs).minOrNull().takeIf { isOnline })
    }

    private fun showPeople() {
        val now = Instant.now()
        val words = Words.at(now)
        val before = watcherCount
        goodbyes = accounts.people.revokedWatchers
        val found = demo?.people(now) ?: accounts.people.all.map { Demo.Member(it, inbox.presence(it)) }
        people = found.map { (person, presence) ->
            PersonRow(
                person, presence, PersonStatus.of(presence, person.last, words),
                needsUpdate = inbox.problemWith(person.id) == MessageError.UNSUPPORTED,
            )
        }
        asks = asks.filter { (id, asking) -> row(id)?.let { it.presence.canBeAsked && !asking.isAnsweredBy(it.person.last) } == true }
        tracker.checkMyFix()
        if (watcherCount != before) notices.refreshOngoing()
    }

    /** Most words are read again by the screens. These were already written. */
    fun languageChanged() {
        showPeople()
        notices.refreshOngoing()
    }

    private suspend fun tryAgain() {
        finishWhatIsLeft()
        if (isOpen) read()
    }

    /** Whatever the server has not heard yet: a pause, somebody removed, the phone of an earlier installation. */
    private suspend fun finishWhatIsLeft(now: Boolean = true) {
        sharing.retry(now)
        sayGoodbyes()
        finishDeletion()
        readSharing()
    }

    private suspend fun sayGoodbyes() {
        try {
            pairing.finishRevocations()
        } catch (_: PairingProblem) {
            // It is tried again at every reading, and by an alarm.
        }
        showPeople()
        hasGoodbyes = goodbyes > 0
        planRetry()
    }

    fun tryAgainNow() {
        if (deletion == Deletion.WAITING) deletion = Deletion.TRAVELLING
        scope.launch { tryAgain() }
    }

    // MARK: My figure

    /**
     * The others see it with the next position, so the last one goes again.
     *
     * @throws IOException when it cannot be stored.
     */
    fun choose(figure: Figure?) {
        if (figure == myFigure) return
        if (isDemo) {
            myFigure = figure
            return
        }
        accounts.change { it.copy(figure = figure) }
        myFigure = figure
        tellingFigure?.cancel()
        tellingFigure = held("figure") {
            // One can try several: only the last is sent.
            delay(2.seconds)
            if (!sharing.sendAgain()) tracker.want("figure")
            readSharing()
        }
    }

    // MARK: Fresh positions

    fun ask(id: DeviceId, isAlert: Boolean) {
        if (demo != null) return askInDemo(demo, id, isAlert)
        scope.launch {
            ask(listOf(id), isAlert, isAutomatic = false)
            // The answer can come in a few seconds.
            if (isOpen) startReading()
        }
    }

    private suspend fun learnCanAsk() {
        if (knowsCanAsk) return
        val phone = myCode
        val answer = client()?.canAsk() ?: return
        // It may be about a phone erased meanwhile.
        if (phone != myCode) return
        canAsk = answer
        knowsCanAsk = true
    }

    /** The map has just been opened: whoever has an old position is asked for another one. */
    private suspend fun askOldPositions() {
        if (!canAsk || isHidden || readingProblem != null) return
        val now = Instant.now()
        val old = people.filter { row ->
            (asks[row.id] ?: Asking()).step(now) == Asking.Step.Ready &&
                row.presence.isWorthAsking(isMoving = row.person.last?.position?.isMoving == true, now)
        }
        ask(old.map { it.id }, isAlert = false, isAutomatic = true)
    }

    /** Nobody pressed anything when it is automatic: then a refusal is not shown. */
    private suspend fun ask(ids: List<DeviceId>, isAlert: Boolean, isAutomatic: Boolean) {
        val client = client()
        if (ids.isEmpty() || client == null) return
        asks = asks + ids.associateWith { (asks[it] ?: Asking()).begin() }
        try {
            val answer = client.ask(ids, isAlert)
            for (one in answer.asks) {
                val asking = asks[one.id] ?: continue
                asks = asks + (one.id to asking.took(one, isAlert, row(one.id)?.person?.last, serverNow = answer.now, now = Instant.now()))
            }
        } catch (_: ServerError.NotFound) {
            canAsk = false
            asks = emptyMap()
        } catch (_: ServerError) {
            asks = asks.mapValues { (id, asking) -> if (id in ids) asking.failed() else asking }
        } catch (e: CancellationException) {
            // The app was closed meanwhile. Nobody must find a request that travels for ever.
            asks = asks - ids.toSet()
            throw e
        }
        if (isAutomatic) asks = asks.filter { (id, asking) -> id !in ids || asking.isPending(Instant.now()) }
        // It may have arrived meanwhile.
        showPeople()
    }

    private val isWaitingForSomebody get() = asks.values.any { it.step(Instant.now()) is Asking.Step.Waiting }

    private fun client(): ServerClient? =
        (accounts.load() as? AccountState.Ready)?.account?.takeIf { it.isRegistered }?.let { ServerClient(it.server, it.token) }

    /** Whoever opens the app, perhaps because somebody asked, shows where they are now. */
    private suspend fun sendIfOld() {
        val last = sharing.status().lastSentAt ?: return
        if (tracker.state != EngineState.STILL || Duration.between(last, Instant.now()).abs() <= Duration.ofMinutes(1)) return
        sharing.retry(now = true)
        tracker.want("answer")
    }

    // MARK: Notifications

    fun readNotifications() {
        notifications = when {
            notices.areAllowed -> NotificationAccess.ALLOWED
            !choices.hasAskedNotifications && !context.isGranted(POST_NOTIFICATIONS) -> NotificationAccess.NOT_ASKED
            else -> NotificationAccess.REFUSED
        }
    }

    // MARK: Server stopped

    /** Every answer of the server passes here, and every silence. */
    private fun heard(error: ServerError?) {
        if (error == null || !error.meansStopped) {
            if (outage.worked()) notices.forget(Notices.OUTAGE)
            return
        }
        if (!isOnline) return
        val since = outage.failed() ?: return
        // With the app open the map already says it.
        if (isOpen || !notices.areAllowed) return
        val from = Words.at().from(since)
        notices.tellOutage(
            say("Lanternkin non raggiunge il server", "Lanternkin cannot reach the server"),
            say("Non risponde $from. Gli altri vedono la tua ultima posizione.", "No answer $from. The others see your last location."),
        )
        outage.told()
    }

    // MARK: Leaving

    /**
     * Empties the app at once. The server is told now, or as soon as it answers.
     *
     * @throws IOException when nothing could be erased.
     */
    fun erasePhone() {
        accounts.retire()
        reading?.cancel()
        choices.forgetPerson()
        readingProblem = null
        asks = emptyMap()
        startsOver = false
        hasGoodbyes = false
        goodbyes = 0
        stoppedSince = null
        myName = ""
        myFigure = null
        myCode = ""
        server = null
        quietly { pause.set(null) }
        tracker.alarms.setPauseEnd(null)
        outage.worked()
        askingArea?.cancel()
        areas.erase()
        canAsk = false
        knowsCanAsk = false
        loadAccount()
        // Nobody is registered any more: this stops the sensors and the service.
        follow()
        notices.forget(Notices.OUTAGE)
        tracker.journal.erase()
        sharedLog(context).delete()
        forgetTiles(context)
        // The server may have forgotten this phone before.
        deletion = if (pairing.hasPrevious) Deletion.TRAVELLING else Deletion.NONE
        held("deletion") {
            sharing.forget()
            finishDeletion()
            readSharing()
        }
        startReading()
    }

    private suspend fun finishDeletion() {
        if (!pairing.hasPrevious || isDeleting) return
        isDeleting = true
        try {
            pairing.deletePrevious()
            deletion = if (pairing.hasPrevious) Deletion.WAITING else Deletion.DONE
        } finally {
            isDeleting = false
        }
    }

    // MARK: Pairing

    /**
     * Goes on even if the screen that asked is closed: half of it done, the server and this phone
     * would believe different things.
     */
    private suspend fun <T> toTheEnd(work: suspend () -> T): T = scope.async { work() }.await()

    /** @throws PairingProblem */
    suspend fun scan(text: String, name: String): Scanned = toTheEnd {
        val result = pairing.scan(text, name)
        loadAccount()
        askMapArea()
        knowsCanAsk = false
        follow()
        result
    }

    /**
     * True when both have agreed.
     *
     * @throws PairingProblem
     */
    suspend fun confirm(card: PersonCard, replacing: DeviceId?): Boolean = toTheEnd {
        val isActive = pairing.confirm(card, replacing)
        read()
        // Whoever has just been added has never received anything.
        tracker.myFix?.let { fix ->
            sharing.submit(fix, SendReason.START, isMoving = tracker.state == EngineState.MOVING, context.batteryLevel())
            readSharing()
        }
        isActive
    }

    /**
     * The person disappears at once; the server is told as soon as it answers.
     *
     * @throws PairingProblem when it cannot be stored.
     */
    fun stopSharing(id: DeviceId) {
        if (demo != null) {
            demo.leave(id)
            return showPeople()
        }
        pairing.leave(id)
        showPeople()
        held("goodbye") { sayGoodbyes() }
    }

    // MARK: Pause

    /** @throws IOException when the pause cannot be stored: then it has not begun. */
    fun startPause(length: PauseLength) {
        val now = Instant.now()
        val end = length.end(now)
        if (isDemo) {
            if (demoPausedSince == null) demoPausedSince = now
            sharingStatus = Sharing.Status(state = SharingState.PAUSED, pausedUntil = end)
            return
        }
        // Stored first, so that nothing leaves from this moment on.
        pause.set(end.toEpochMilli())
        if (choices.pausedSince == null) choices.pausedSince = now.toEpochMilli()
        tracker.alarms.setPauseEnd(if (end == UNTIL_RESUMED) null else end.toEpochMilli())
        tracker.pauseChanged(isPaused = true)
        isTellingServer = true
        held("pause") {
            // Shown at once: telling the server can take a while.
            readSharing()
            try {
                sharing.startPause(end)
            } catch (_: IOException) {
                // It is already stored.
            }
            readSharing()
            isTellingServer = false
        }
    }

    fun endPause() {
        if (isDemo) {
            demoPausedSince = null
            sharingStatus = Sharing.Status()
            return
        }
        resume()
        held("resume") {
            try {
                sharing.endPause()
            } catch (_: IOException) {
                // The pause goes on, and the screen says so.
            }
            readSharing()
            if (isOpen) read()
        }
    }

    /** An alarm rings when a pause ends. It can be late, so every event and every opening checks it. */
    private fun endPauseIfOver() {
        if (tracker.state != EngineState.PAUSED || pause.isActive(System.currentTimeMillis())) return
        resume()
        held("resume") {
            sharing.retry(now = true)
            readSharing()
        }
    }

    private fun resume() {
        choices.pausedSince = null
        tracker.alarms.setPauseEnd(null)
        quietly { pause.set(null) }
        tracker.pauseChanged(isPaused = false)
    }

    private fun quietly(work: () -> Unit) = try {
        work()
    } catch (_: IOException) {
        // The disk is full: what counts has already been done.
    }

    private companion object {
        val READ_EVERY = 15.seconds

        /** Somebody was asked for a position a moment ago. */
        val READ_OFTEN_EVERY = 5.seconds

        /** What was left undone is tried again this often, with the app closed. */
        val ERRANDS_EVERY = 15.minutes
    }
}

private fun Tracker.record(report: SendReport) {
    val (type, reason) = when (val kind = report.kind) {
        is SendReport.Kind.Position -> "send" to kind.reason.name
        is SendReport.Kind.Status -> "status" to kind.state.name
    }
    val detail = listOfNotNull(
        DetailKey.REASON to reason, DetailKey.OK to "${report.error == null}", DetailKey.MS to "${report.milliseconds}",
        report.error?.let { DetailKey.MESSAGE to it.javaClass.simpleName },
    )
    record(type, *detail.toTypedArray())
}
