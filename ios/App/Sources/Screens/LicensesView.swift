import SwiftUI

/// The licences of the software of others inside the app. They ask to be shown, in their own words.
struct LicensesView: View {
    @Environment(\.theme) private var theme
    @State private var parts: [String] = []

    var body: some View {
        Page(title: say("Licenze", "Licenses"), backLabel: say("Torna alle impostazioni", "Back to the settings")) {
            Text(say(
                "Porchlight è un programma libero, con licenza Apache 2.0. Contiene il lavoro di altri, con queste licenze.",
                "Porchlight is free software under the Apache License 2.0. It contains the work of others, under these licenses."
            ))
            LazyVStack(alignment: .leading, spacing: 28) {
                ForEach(parts.indices, id: \.self) { index in
                    Text(verbatim: parts[index]).font(.footnote).foregroundStyle(theme.soft)
                }
            }
        } footer: {}
        .task {
            guard let file = Bundle.main.url(forResource: "licenses", withExtension: "txt"),
                  let text = try? String(contentsOf: file, encoding: .utf8) else { return }
            parts = text.components(separatedBy: "\n==========\n")
        }
    }
}
