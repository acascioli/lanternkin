package kit

/** What Android lets the app do. */
data class Permissions(
    val location: Location,
    val isPrecise: Boolean,
    /** The switch of the whole phone. */
    val isLocationOn: Boolean,
    /** Android does not put the app to sleep to save the battery. */
    val isBatteryFree: Boolean,
) {
    enum class Location { NEVER, WHILE_USING, ALWAYS }
}

/**
 * Something that keeps the others from seeing the right position, or me from seeing theirs. The
 * most serious comes first.
 */
enum class Trouble(val remedy: Remedy?) {
    NOT_REGISTERED(Remedy.INVITE),
    STORAGE(null),
    GOODBYE_PENDING(null),
    NO_LOCATION(Remedy.APP_SETTINGS),
    LOCATION_OFF(Remedy.LOCATION_SETTINGS),
    ONLY_WHILE_USING(Remedy.APP_SETTINGS),
    APPROXIMATE(Remedy.APP_SETTINGS),
    BATTERY_LIMITED(Remedy.BATTERY),
    SERVER_UNREACHABLE(null),
    MUST_UPDATE(null);

    enum class Remedy { INVITE, APP_SETTINGS, LOCATION_SETTINGS, BATTERY }

    fun title(language: Language): String = when (this) {
        NOT_REGISTERED -> language("Il server non riconosce più questo telefono.", "The server no longer recognises this phone.")
        STORAGE -> language("Lanternkin non riesce a leggere i suoi dati.", "Lanternkin cannot read its data.")
        GOODBYE_PENDING -> language(
            "Il server non sa ancora che hai smesso di condividere.", "The server does not know yet that you stopped sharing.",
        )
        NO_LOCATION -> language("Lanternkin non può leggere la posizione.", "Lanternkin cannot read your location.")
        LOCATION_OFF -> language("La posizione del telefono è spenta.", "Location is off on this phone.")
        ONLY_WHILE_USING -> language(
            "La posizione è permessa solo mentre usi l'app.", "Location is allowed only while you use the app.",
        )
        APPROXIMATE -> language("La posizione esatta è spenta.", "Precise location is off.")
        BATTERY_LIMITED -> language(
            "Android può fermare Lanternkin per risparmiare batteria.", "Android may stop Lanternkin to save battery.",
        )
        SERVER_UNREACHABLE -> language("Il server non risponde.", "The server is not answering.")
        MUST_UPDATE -> language(
            "Qualcuno usa una versione più recente di Lanternkin.", "Somebody is using a newer version of Lanternkin.",
        )
    }

    fun detail(language: Language): String = when (this) {
        NOT_REGISTERED -> language(
            "Inquadra di nuovo il codice di una persona che lo usa già. Poi le condivisioni vanno confermate un'altra volta.",
            "Scan again the code of somebody who already uses it. Then sharing has to be confirmed once more.",
        )
        STORAGE -> language(
            "Sblocca il telefono e riapri l'app. Se non basta, libera un po' di spazio.",
            "Unlock the phone and open the app again. If that is not enough, free up some space.",
        )
        GOODBYE_PENDING -> language(
            "Chi hai tolto può ancora vedere l'ultima posizione inviata. Lanternkin riprova da sola.",
            "Whoever you removed can still see the last location you sent. Lanternkin keeps trying on its own.",
        )
        NO_LOCATION, ONLY_WHILE_USING -> language(
            "Così non vedi gli altri e loro non vedono te. Scegli \"Consenti sempre\".",
            "You cannot see the others and they cannot see you. Choose \"Allow all the time\".",
        )
        LOCATION_OFF -> language(
            "Gli altri vedono l'ultima posizione inviata, che invecchia. Accendila nelle impostazioni del telefono.",
            "The others see the last location you sent, which grows old. Turn it on in the settings of the phone.",
        )
        APPROXIMATE -> language(
            "Gli altri ti vedono dentro un'area larga alcuni chilometri.", "The others see you inside an area a few kilometres wide.",
        )
        BATTERY_LIMITED -> language(
            "Quando l'app è chiusa, gli altri potrebbero vederti dove non sei più.",
            "When the app is closed, the others may see you where you no longer are.",
        )
        SERVER_UNREACHABLE -> language(
            "Può dipendere dalla tua connessione. Lanternkin riprova da sola.",
            "It may be your connection. Lanternkin keeps trying on its own.",
        )
        MUST_UPDATE -> language("Aggiorna l'app per vedere la sua posizione.", "Update the app to see their location.")
    }

    companion object {
        fun all(
            permissions: Permissions, sending: Sharing.Problem?, reading: PairingProblem?,
            unreadable: Boolean = false, goodbyesPending: Boolean = false,
        ): List<Trouble> {
            val isAllowed = permissions.location != Permissions.Location.NEVER
            return listOf(
                NOT_REGISTERED to (sending == Sharing.Problem.NotRegistered || reading == PairingProblem.NotRegistered),
                STORAGE to (sending == Sharing.Problem.Storage || reading == PairingProblem.Storage),
                GOODBYE_PENDING to goodbyesPending,
                NO_LOCATION to !isAllowed,
                LOCATION_OFF to !permissions.isLocationOn,
                ONLY_WHILE_USING to (permissions.location == Permissions.Location.WHILE_USING),
                APPROXIMATE to (isAllowed && !permissions.isPrecise),
                BATTERY_LIMITED to !permissions.isBatteryFree,
                SERVER_UNREACHABLE to (sending is Sharing.Problem.Server || reading is PairingProblem.Server),
                MUST_UPDATE to unreadable,
            ).filter { it.second }.map { it.first }
        }
    }
}
