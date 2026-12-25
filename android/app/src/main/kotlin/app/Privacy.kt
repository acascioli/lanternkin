package app

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp

/** The same facts as PRIVACY.md: change them together. */
@Composable
fun PrivacyPage() {
    val route = LocalRoute.current
    Page(say("Informativa", "Privacy"), route::back, leaveLabel = say("Torna alle impostazioni", "Back to the settings")) {
        Text(
            say("Lanternkin mostra dove sei solo alle persone che scegli tu.", "Lanternkin shows where you are only to the people you choose."),
            style = Letters.strong,
        )
        for ((title, text) in parts()) {
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(title, Modifier.semantics { heading() }, style = Letters.strong)
                Soft(text)
            }
        }
    }
}

private fun parts(): List<Pair<String, String>> = listOf(
    say("Chi risponde dei dati", "Who is responsible") to say(
        "Chi gestisce il server a cui è collegato il tuo telefono. Se non sai chi è, chiedilo a chi ti ha mostrato il primo codice.",
        "Whoever runs the server your phone is connected to. If you do not know who that is, ask the person who showed you the first code.",
    ),
    say("Che cosa viene inviato", "What is sent") to say(
        "Quando la condivisione è attiva, il telefono invia al server la tua posizione, l'ora, la precisione, il livello della batteria, se " +
            "sei in movimento e il personaggio che hai scelto. Tutto è cifrato sul telefono, separatamente per ogni persona che ti vede. " +
            "Il server non può leggerlo.",
        "While sharing is on, your phone sends the server your location, the time, the accuracy, the battery level, whether you are moving " +
            "and the character you chose. Everything is encrypted on your phone, separately for each person who can see you. The server " +
            "cannot read it.",
    ),
    say("Che cosa conosce il server", "What the server knows") to say(
        "Un numero casuale per ogni telefono, chi condivide con chi, le pause e l'ora di ogni invio. Da quegli orari chi gestisce il server " +
            "può capire quando ti sposti. Nomi e chiavi non gli arrivano. Il server vede l'indirizzo di rete del telefono, ma non lo registra.",
        "A random number for each phone, who shares with whom, pauses and the time of each update. From those times, whoever runs the server " +
            "can tell when you are moving. Names and keys never reach it. The server sees the network address of the phone, but does not " +
            "record it.",
    ),
    say("Che cosa ricevono Google e Apple", "What Google and Apple receive") to say(
        "Lanternkin non usa i servizi di Google. La posizione gliela dà Android: se nel telefono è accesa la posizione di rete, Android può " +
            "chiederla al servizio scelto nelle sue impostazioni. Quando chiedi a un iPhone una posizione aggiornata, la richiesta gli arriva " +
            "tramite Apple, che non sa chi l'ha fatta né dove siete.",
        "Lanternkin does not use Google services. It gets your location from Android: if network location is on in the phone, Android may ask " +
            "the service chosen in its settings. When you ask an iPhone for a fresh location, the request reaches it through Apple, which " +
            "does not know who made it or where you are.",
    ),
    say("Quando chiedi indicazioni", "When you ask for directions") to say(
        "Se tocchi \"Indicazioni\", l'app che scegli riceve la posizione della persona che vuoi raggiungere, senza il nome. Da lì vale " +
            "l'informativa di quell'app.",
        "If you tap \"Directions\", the app you choose receives the location of the person you want to reach, without their name. From there, " +
            "the privacy policy of that app applies.",
    ),
    say("Per quanto tempo", "For how long") to say(
        "Il server tiene solo l'ultima posizione. La nuova sostituisce la precedente e dopo 7 giorni senza invii viene cancellata. Non esiste " +
            "una cronologia dei tuoi spostamenti. Le copie di sicurezza contengono telefoni, condivisioni e pause, con l'ora dell'ultima " +
            "richiesta di ogni telefono, mai posizioni. Quanto durano lo decide chi gestisce il server.",
        "The server keeps only the latest location. A new one replaces it, and after 7 days without updates it is deleted. There is no " +
            "history of your movements. Backups contain phones, shares and pauses, with the time of the last request of each phone, never " +
            "locations. Whoever runs the server decides how long they last.",
    ),
    say("Sul tuo telefono", "On your phone") to say(
        "Restano le ultime posizioni ricevute, le persone che hai aggiunto con il loro personaggio, i pezzi di mappa già visti e un registro " +
            "tecnico di 72 ore senza posizioni né nomi. Lo mandi a qualcuno solo se lo decidi tu.",
        "It keeps the latest locations it received, the people you added with their character, the pieces of map already seen and a 72-hour " +
            "technical log without locations or names. The log is sent to somebody only if you decide to.",
    ),
    say("Mappe, pubblicità e statistiche", "Maps, advertising and analytics") to say(
        "Le mappe vengono dallo stesso server. L'app gli chiede la zona intorno a te e alle persone che guardi: registrando quelle richieste, " +
            "chi gestisce il server potrebbe capire la zona, con la precisione di circa un chilometro. Il server non le registra, a meno che " +
            "chi lo gestisce non ne cambi la configurazione. Pubblicità e statistiche non ce ne sono. I dati non vengono venduti.",
        "Maps come from the same server. The app asks it for the area around you and the people you look at: by recording those requests, " +
            "whoever runs the server could tell that area, to about a kilometre. The server does not record them unless they change how it " +
            "is set up. There is no advertising and there are no analytics. Data is not sold.",
    ),
    say("Le tue scelte", "Your choices") to say(
        "Puoi metterti in pausa, togliere una persona o cancellare questo telefono in qualsiasi momento, senza chiedere a nessuno. Le " +
            "posizioni sul server vengono cancellate appena la richiesta arriva. Nelle copie di sicurezza il numero del telefono resta fino " +
            "alla loro scadenza. Eliminare l'app non basta: prima tocca \"Cancella questo telefono\" nelle impostazioni. Chi ha già ricevuto " +
            "la tua posizione può averla conservata.",
        "You can pause, remove a person or delete this phone at any time, without asking anybody. The locations on the server are deleted as " +
            "soon as the request arrives. Backups keep the number of the phone until they expire. Removing the app is not enough: tap " +
            "\"Delete this phone\" in the settings first. Whoever already received your location can have kept it.",
    ),
)
