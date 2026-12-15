import Combine
import SwiftUI
import DaylineCore

@MainActor
final class StateBox<Value>: ObservableObject {
    @Published var value: Value
    init(_ initial: Value) { self.value = initial }
}

enum DaylineTheme {
    static let canvas = Color(red: 0.969, green: 0.973, blue: 0.961)         // #F7F8F5
    static let surface = Color.white                                        // #FFFFFF
    static let ink = Color(red: 0.090, green: 0.149, blue: 0.125)           // #172620
    static let muted = Color(red: 0.337, green: 0.408, blue: 0.373)         // #56685F
    static let mutedStrong = Color(red: 0.224, green: 0.314, blue: 0.271)   // #395045
    static let line = Color(red: 0.894, green: 0.914, blue: 0.886)          // #E4E9E2
    static let lineStrong = Color(red: 0.796, green: 0.843, blue: 0.808)    // #CBD7CE
    static let green = Color(red: 0.094, green: 0.369, blue: 0.286)         // #185E49
    static let greenHover = Color(red: 0.067, green: 0.294, blue: 0.224)    // #114B39
    static let greenSoft = Color(red: 0.918, green: 0.953, blue: 0.925)     // #EAF3EC
    static let heroTint = Color(red: 0.878, green: 0.945, blue: 0.906)      // soft emerald gradient
    static let overdue = Color(red: 0.722, green: 0.325, blue: 0.184)       // #B8532F
    static let overdueSoft = Color(red: 0.992, green: 0.949, blue: 0.929)   // #FDF2ED
    static let warm = Color(red: 0.549, green: 0.322, blue: 0.106)          // #8C521B
    static let warmSoft = Color(red: 0.992, green: 0.957, blue: 0.902)      // #FDF4E6
    static let workAccent = Color(red: 0.357, green: 0.298, blue: 0.835)    // #5B4CD5
    static let workSoft = Color(red: 0.937, green: 0.929, blue: 0.992)      // #EFEDFD
    static let personalAccent = Color(red: 0.094, green: 0.431, blue: 0.318)
    static let personalSoft = Color(red: 0.906, green: 0.961, blue: 0.933)

    static func spaceForeground(_ space: TaskSpace) -> Color {
        switch space {
        case .work: return workAccent
        case .personal: return personalAccent
        case .inbox: return mutedStrong
        }
    }

    static func spaceBackground(_ space: TaskSpace) -> Color {
        switch space {
        case .work: return workSoft
        case .personal: return personalSoft
        case .inbox: return Color(red: 0.933, green: 0.945, blue: 0.933)
        }
    }
}

struct TagPill: View {
    let text: String
    var icon: String? = nil
    var dotColor: Color? = nil
    var foreground: Color = DaylineTheme.mutedStrong
    var background: Color = DaylineTheme.greenSoft

    var body: some View {
        HStack(spacing: 4) {
            if let dotColor {
                Circle()
                    .fill(dotColor)
                    .frame(width: 6, height: 6)
            }
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
            }
            Text(text)
                .font(.system(size: 11.5, weight: .semibold))
                .lineLimit(1)
        }
        .foregroundStyle(foreground)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(background, in: Capsule())
    }
}

struct PrimaryActionButtonStyle: ButtonStyle {
    var compact: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: compact ? 12.5 : 13.5, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, compact ? 11 : 14)
            .padding(.vertical, compact ? 6 : 8)
            .background(
                configuration.isPressed ? DaylineTheme.greenHover : DaylineTheme.green,
                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
            )
    }
}

struct SecondaryActionButtonStyle: ButtonStyle {
    var compact: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: compact ? 12.5 : 13.5, weight: .semibold))
            .foregroundStyle(DaylineTheme.mutedStrong)
            .padding(.horizontal, compact ? 10 : 13)
            .padding(.vertical, compact ? 6 : 8)
            .background(
                configuration.isPressed ? DaylineTheme.greenSoft : DaylineTheme.surface,
                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(DaylineTheme.lineStrong, lineWidth: 1)
            )
    }
}
