import PorchlightKit
import SwiftUI

/// The same facts as PRIVACY.md: change them together.
struct PrivacyView: View {
    @Environment(\.theme) private var theme

    var body: some View {
        Page(title: say("Informativa", "Privacy"), backLabel: say("Torna alle impostazioni", "Back to the settings")) {
            Text(say(
                "Lanternkin mostra dove sei solo alle persone che scegli tu.",
                "Lanternkin shows where you are only to the people you choose."
            ))
                .fontWeight(.semibold)
            ForEach(Self.parts, id: \.title) { part in
                VStack(alignment: .leading, spacing: 4) {
                    Text(part.title).fontWeight(.semibold).accessibilityAddTraits(.isHeader)
                    Text(part.text).foregroundStyle(theme.soft)
                }
            }
        } footer: {}
    }

    private static var parts: [(title: String, text: String)] {
        [
            (say("Chi risponde dei dati", "Who is responsible"), say(
                "Chi gestisce il server a cui è collegato il tuo telefono. Se non sai chi è, chiedilo a chi ti ha mostrato il primo codice.",
                "Whoever runs the server your phone is connected to. If you do not know who that is, ask the person who showed you the first code."
            )),
            (say("Che cosa viene inviato", "What is sent"), say(
                """
                Quando la condivisione è attiva, il telefono invia al server la tua posizione, l'ora, la precisione, il livello della \
                batteria, se sei in movimento e il personaggio che hai scelto. Tutto è cifrato sul telefono, separatamente per ogni persona che ti vede. Il server non può leggerlo.
                """,
                """
                While sharing is on, your phone sends the server your location, the time, the accuracy, the battery level, whether \
                you are moving and the character you chose. Everything is encrypted on your phone, separately for each person who can see you. The server cannot read it.
                """
            )),
            (say("Che cosa conosce il server", "What the server knows"), say(
                """
                Un numero casuale per ogni telefono, chi condivide con chi, le pause, l'ora di ogni invio, l'indirizzo con cui Apple \
                raggiunge il telefono, quando è stata chiesta l'ultima volta la tua posizione e se permetti gli avvisi. Da quegli orari chi gestisce il server può capire quando ti sposti. Nomi e chiavi \
                non gli arrivano. Il server vede l'indirizzo di rete del telefono, ma non lo registra.
                """,
                """
                A random number for each phone, who shares with whom, pauses, the time of each update, the address Apple uses to reach \
                the phone, when somebody last asked for your location and whether you allow notifications. From those times, whoever runs the server can tell when you are moving. Names and keys \
                never reach it. The server sees the network address of the phone, but does not record it.
                """
            )),
            (say("Che cosa riceve Apple", "What Apple receives"), say(
                """
                Quando qualcuno chiede dove sei, la richiesta arriva al tuo iPhone tramite Apple, che sa quando è arrivata ma non chi l'ha \
                fatta né dove sei.
                """,
                """
                When somebody asks where you are, the request reaches your iPhone through Apple, which knows when it arrived but not who \
                made it or where you are.
                """
            )),
            (say("Quando chiedi indicazioni", "When you ask for directions"), say(
                """
                Se tocchi "Indicazioni", l'app che scegli fra Mappe di Apple, Google Maps, Waze e HERE WeGo riceve la \
                posizione della persona che vuoi raggiungere, senza il nome. Da lì vale l'informativa di quell'app.
                """,
                """
                If you tap "Directions", the app you choose among Apple Maps, Google Maps, Waze and HERE WeGo receives the \
                location of the person you want to reach, without their name. From there, the privacy policy of that app applies.
                """
            )),
            (say("Per quanto tempo", "For how long"), say(
                """
                Il server tiene solo l'ultima posizione. La nuova sostituisce la precedente e dopo 7 giorni senza invii viene cancellata. Non \
                esiste una cronologia dei tuoi spostamenti. Le copie di sicurezza contengono telefoni, condivisioni e pause, con l'ora dell'ultima \
                richiesta di ogni telefono, mai posizioni. Quanto durano lo decide chi gestisce il server.
                """,
                """
                The server keeps only the latest location. A new one replaces it, and after 7 days without updates it is deleted. There is \
                no history of your movements. Backups contain phones, shares and pauses, with the time of the last request of each phone, never \
                locations. Whoever runs the server decides how long they last.
                """
            )),
            (say("Sul tuo telefono", "On your phone"), say(
                """
                Restano le ultime posizioni ricevute, le persone che hai aggiunto con il loro personaggio, i pezzi di mappa già visti e un registro tecnico di 72 ore \
                senza posizioni né nomi. Lo mandi a qualcuno solo se lo decidi tu.
                """,
                """
                It keeps the latest locations it received, the people you added with their character, the pieces of map already seen and a 72-hour technical log \
                without locations or names. The log is sent to somebody only if you decide to.
                """
            )),
            (say("Mappe, pubblicità e statistiche", "Maps, advertising and analytics"), say(
                """
                Le mappe vengono dallo stesso server. L'app gli chiede la zona intorno a te e alle persone che guardi: registrando quelle richieste, \
                chi gestisce il server potrebbe capire la zona, con la precisione di circa un chilometro. Il server non le registra, a meno che chi lo gestisce non ne cambi la configurazione. Pubblicità e statistiche non ce ne sono. I dati non vengono venduti.
                """,
                """
                Maps come from the same server. The app asks it for the area around you and the people you look at: by recording those requests, \
                whoever runs the server could tell that area, to about a kilometre. The server does not record them unless they change how it is set up. There is no advertising and there are no analytics. Data is not sold.
                """
            )),
            (say("Le tue scelte", "Your choices"), say(
                """
                Puoi metterti in pausa, togliere una persona o cancellare questo telefono in qualsiasi momento, senza chiedere a nessuno. \
                Le posizioni sul server vengono cancellate appena la richiesta arriva. Nelle copie di sicurezza il numero del telefono resta \
                fino alla loro scadenza. \
                Eliminare l'app non basta: prima tocca "Cancella questo telefono" nelle impostazioni. Chi ha già ricevuto la tua posizione può averla conservata.
                """,
                """
                You can pause, remove a person or delete this phone at any time, without asking anybody. The locations on the server are \
                deleted as soon as the request arrives. Backups keep the number of the phone until they expire. \
                Removing the app is not enough: tap "Delete this phone" in the settings first. Whoever already received your location can have kept it.
                """
            )),
        ]
    }
}
