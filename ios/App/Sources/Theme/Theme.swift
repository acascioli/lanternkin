import Observation
import PorchlightKit
import SwiftUI

/// Colours and letters of one look. Words, times and warnings never change with it.
struct Theme: Equatable {
    enum Name: String { case porchlight, eye }

    let name: Name
    let isDark: Bool
    /// The map style, without its extension.
    let map: String

    let background, sheet, ink, soft, line, fill, action, land, float, danger: Color
    /// A person with a signal, and the area where they may be.
    let lamp, onLamp, lampEdge, halo: Color
    /// A person without a signal.
    let off: Color
    /// The base of a figure: its side when lit, and its top when not.
    let lampSide, offBase: Color

    var isEye: Bool { name == .eye }

    /// Times and numbers always stay in the system font.
    func title(_ size: CGFloat, relativeTo style: Font.TextStyle = .largeTitle) -> Font {
        isEye ? .custom("Almendra-Bold", size: size * 1.08, relativeTo: style) : .system(style, weight: .bold)
    }

    static let day = Theme(
        name: .porchlight, isDark: false, map: "porchlight-light",
        background: .hex(0xFFFFFF), sheet: .hex(0xFFFFFF), ink: .hex(0x14283F), soft: .hex(0x566575), line: .hex(0xDFE5EA),
        fill: .hex(0xEEF2F5), action: .hex(0x17508F), land: .hex(0xEDF0E6), float: .hex(0xFFFFFF), danger: .hex(0xB3261E),
        lamp: .hex(0xFFC02E), onLamp: .hex(0x14283F), lampEdge: .hex(0xFFFFFF), halo: .hex(0xFFB300), off: .hex(0x74808C),
        lampSide: .hex(0xC98500), offBase: .hex(0xD5DBE0)
    )
    static let night = Theme(
        name: .porchlight, isDark: true, map: "porchlight-dark",
        background: .hex(0x0D1B2E), sheet: .hex(0x13233A), ink: .hex(0xF2F5F8), soft: .hex(0xA9B7C6), line: .hex(0x2A3D57),
        fill: .hex(0x1E3149), action: .hex(0x9CC7F5), land: .hex(0x14263C), float: .hex(0x2F4766), danger: .hex(0xFFB4AB),
        lamp: .hex(0xFFCB4D), onLamp: .hex(0x14283F), lampEdge: .hex(0xFFFFFF), halo: .hex(0xFFC02E), off: .hex(0x8593A2),
        lampSide: .hex(0xB9811A), offBase: .hex(0x33475F)
    )
    static let eye = Theme(
        name: .eye, isDark: true, map: "porchlight-eye",
        background: .hex(0x1B1719), sheet: .hex(0x1F1A1C), ink: .hex(0xF4EADF), soft: .hex(0xBCADA1), line: .hex(0x3B3234),
        fill: .hex(0x2E2729), action: .hex(0xFFB67A), land: .hex(0x292325), float: .hex(0x3B3234), danger: .hex(0xFFB4AB),
        lamp: .hex(0xF47A20), onLamp: .hex(0x1B1012), lampEdge: .hex(0xFFE3C2), halo: .hex(0xFF6A14), off: .hex(0x94877F),
        lampSide: .hex(0x9C420A), offBase: .hex(0x4A3F41)
    )
    static let all = [day, night, eye]
}

extension Color {
    static func hex(_ value: UInt32) -> Color {
        Color(red: Double(value >> 16 & 255) / 255, green: Double(value >> 8 & 255) / 255, blue: Double(value & 255) / 255)
    }

    /// Something needs attention, in every theme.
    static let warning = Color.hex(0xF0A000)
}

/// What was chosen in the settings.
@MainActor @Observable
final class ThemeStore {
    enum Appearance: String { case system, light, dark }

    /// The Eye theme is always dark, whatever this says.
    var appearance = Appearance(rawValue: UserDefaults.standard.string(forKey: "appearance") ?? "") ?? .system {
        didSet { UserDefaults.standard.set(appearance.rawValue, forKey: "appearance") }
    }
    var isEye = UserDefaults.standard.bool(forKey: "eyeTheme") {
        didSet { UserDefaults.standard.set(isEye, forKey: "eyeTheme") }
    }
    var eyeMoves = UserDefaults.standard.object(forKey: "eyeMoves") as? Bool ?? true {
        didSet { UserDefaults.standard.set(eyeMoves, forKey: "eyeMoves") }
    }

    var isMapDetailed = UserDefaults.standard.bool(forKey: "mapDetailed") {
        didSet { UserDefaults.standard.set(isMapDetailed, forKey: "mapDetailed") }
    }

    /// The app that gives directions. Nil: asked every time.
    var navigator = Navigator(rawValue: UserDefaults.standard.string(forKey: "navigator") ?? "") {
        didSet { UserDefaults.standard.set(navigator?.rawValue, forKey: "navigator") }
    }

    /// Nil: the one of the phone.
    var scheme: ColorScheme? {
        if isEye { return .dark }
        return switch appearance {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    func theme(_ phone: ColorScheme) -> Theme {
        if isEye { return .eye }
        return (scheme ?? phone) == .dark ? .night : .day
    }
}

extension EnvironmentValues {
    @Entry var theme = Theme.day
}

/// Hands the right theme to everything inside. Sheets need it again: they do not
/// inherit the appearance chosen in the settings.
struct Themed: ViewModifier {
    @Environment(ThemeStore.self) private var themes
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let theme = themes.theme(scheme)
        content
            .environment(\.theme, theme)
            .foregroundStyle(theme.ink)
            .tint(theme.action)
            .preferredColorScheme(themes.scheme)
    }
}

extension View {
    func themed() -> some View { modifier(Themed()) }
}
