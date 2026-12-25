import PorchlightKit
import SwiftUI

/// Where one chooses how the others see them.
struct FigureView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var hasFailed = false

    var body: some View {
        Page(title: say("Il tuo personaggio", "Your character"), backLabel: say("Torna alle impostazioni", "Back to the settings")) {
            Text(say(
                "Così ti vedono gli altri, sulla mappa e nell'elenco. La scelta viaggia cifrata con la tua posizione: il server non la conosce.",
                "This is how the others see you, on the map and in the list. Your choice travels encrypted with your location: the server does not know it."
            ))
            if hasFailed {
                ProblemCard(text: say(
                    "Non è cambiato niente: il telefono non riesce a salvare. Libera un po' di spazio e riprova.",
                    "Nothing has changed: the phone cannot save. Free up some space and try again."
                ))
            }
            // Three in a row. With very large text one, with the name beside it.
            LazyVGrid(columns: [GridItem(.adaptive(minimum: isLarge ? 300 : 100), spacing: 10, alignment: .top)], spacing: 10) {
                option(nil, say("Iniziale", "Initial"))
                ForEach(Figure.allCases, id: \.self) { option($0, $0.title) }
            }
            Text(say(
                "Chi usa una versione precedente di Lanternkin continua a vedere la tua iniziale.",
                "Whoever uses an earlier version of Lanternkin still sees your initial."
            ))
                .font(.footnote)
                .foregroundStyle(theme.soft)
        } footer: {}
    }

    private var isLarge: Bool { textSize.isAccessibilitySize }

    private func option(_ figure: Figure?, _ title: String) -> some View {
        let isChosen = model.myFigure == figure
        let layout = isLarge ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 6))
        return Button {
            do {
                try model.choose(figure)
                hasFailed = false
            } catch {
                hasFailed = true
            }
        } label: {
            layout {
                Group {
                    if let figure {
                        Miniature(figure: figure, isLit: true, width: 80)
                    } else {
                        Lamp(model.myName.initial, isLit: true, size: 60)
                    }
                }
                .frame(width: 84, height: 90)
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .multilineTextAlignment(isLarge ? .leading : .center)
                    .frame(maxWidth: .infinity, minHeight: isLarge ? 0 : 40, alignment: isLarge ? .leading : .top)
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 10)
            .background(isChosen ? theme.fill : .clear, in: .rect(cornerRadius: 18))
            .overlay { if isChosen { RoundedRectangle(cornerRadius: 18).strokeBorder(theme.action, lineWidth: 2) } }
            .overlay(alignment: .topTrailing) {
                if isChosen {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 20)).foregroundStyle(theme.background, theme.action).padding(7)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isChosen ? [.isButton, .isSelected] : .isButton)
    }
}
