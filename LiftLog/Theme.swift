import SwiftUI

/// App-wide look, picked in Me › Theme. Solid surfaces only (no materials or glass).
enum AppTheme: String, CaseIterable, Identifiable {
    case ember, volt, ocean, chalk
    var id: String { rawValue }

    static let key = "theme"
    static var current: AppTheme { AppTheme(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .ember }

    var name: String { rawValue.capitalized }
    var isLight: Bool { self == .chalk }
    var scheme: ColorScheme { isLight ? .light : .dark }

    var accent: Color {
        switch self {
        case .ember: return Color(hex: 0xFF6B4A)
        case .volt: return Color(hex: 0xC6F432)
        case .ocean: return Color(hex: 0x3DA9FC)
        case .chalk: return Color(hex: 0xE2502F)
        }
    }
    var background: Color {
        switch self {
        case .ember: return Color(hex: 0x0E0F12)
        case .volt: return Color(hex: 0x0B0D0A)
        case .ocean: return Color(hex: 0x0A0F16)
        case .chalk: return Color(hex: 0xF6F5F2)
        }
    }
    /// Cards and rows.
    var surface: Color {
        switch self {
        case .ember: return Color(hex: 0x17191F)
        case .volt: return Color(hex: 0x161A12)
        case .ocean: return Color(hex: 0x132030)
        case .chalk: return Color(hex: 0xFFFFFF)
        }
    }
    /// The hero block at the top of Home and other tinted panels.
    var hero: Color {
        switch self {
        case .ember: return Color(hex: 0x1C1512)
        case .volt: return Color(hex: 0x151A0F)
        case .ocean: return Color(hex: 0x0F1A26)
        case .chalk: return Color(hex: 0xFFFFFF)
        }
    }
    /// Chips and inner tiles on top of a surface or hero.
    var chip: Color {
        switch self {
        case .ember: return Color(hex: 0x24201D)
        case .volt: return Color(hex: 0x1F2617)
        case .ocean: return Color(hex: 0x172434)
        case .chalk: return Color(hex: 0xEDEBE6)
        }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
    static var accent: Color { AppTheme.current.accent }
    static var themeBackground: Color { AppTheme.current.background }
    static var surface: Color { AppTheme.current.surface }
    static var hero: Color { AppTheme.current.hero }
    static var chip: Color { AppTheme.current.chip }
    /// Text and icons drawn on the accent color. Every accent is bright, so this is always near-black.
    static let onAccent = Color(hex: 0x0E0F12)
}

extension View {
    /// Theme background behind a tab's scroll view or list.
    func themedScreen() -> some View {
        self.scrollContentBackground(.hidden)
            .background(Color.themeBackground.ignoresSafeArea())
    }
}

/// Filled accent pill: the main action on a screen.
struct PrimaryButtonStyle: ButtonStyle {
    var height: CGFloat = 50
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.bold))
            .foregroundStyle(Color.onAccent)
            .padding(.horizontal, 18)
            .frame(minHeight: height)
            .background(Color.accent, in: Capsule())
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

/// Outlined pill: the secondary action next to a primary one.
struct SecondaryButtonStyle: ButtonStyle {
    var height: CGFloat = 50
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(.primary)
            .padding(.horizontal, 16)
            .frame(minHeight: height)
            .overlay(Capsule().stroke(Color.secondary.opacity(0.35), lineWidth: 1))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// Small uppercase heading above a group of cards.
struct Eyebrow: View {
    let text: String
    var body: some View {
        Text(text.uppercased()).font(.footnote.weight(.bold)).tracking(0.8).foregroundStyle(.secondary)
    }
}

/// Theme picker: four swatches. Changing it rebuilds the app's views (see RootView).
struct ThemePicker: View {
    @AppStorage(AppTheme.key) private var themeRaw = AppTheme.ember.rawValue
    var body: some View {
        HStack(spacing: 8) {
            ForEach(AppTheme.allCases) { t in
                Button { TabBarLook.apply(t); themeRaw = t.rawValue } label: {
                    VStack(spacing: 6) {
                        Circle().fill(t.accent).frame(width: 26, height: 26)
                        Text(t.name).font(.caption.weight(.semibold)).foregroundStyle(t.isLight ? Color.black : Color.white)
                    }
                    .frame(maxWidth: .infinity, minHeight: 72)
                    .background(t.background, in: RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(themeRaw == t.rawValue ? t.accent : .clear, lineWidth: 2))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(t.name) theme")
                .accessibilityAddTraits(themeRaw == t.rawValue ? .isSelected : [])
            }
        }
    }
}
