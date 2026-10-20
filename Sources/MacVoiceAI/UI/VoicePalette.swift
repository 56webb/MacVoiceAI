import SwiftUI

/// 灰黑銀透明語音助理配色。HUD 與剪貼簿共用。
enum VoicePalette {
    static let charcoal = Color(red: 0.08, green: 0.085, blue: 0.09)
    static let silverBright = Color(red: 0.93, green: 0.94, blue: 0.96)
    static let silver = Color(red: 0.78, green: 0.80, blue: 0.84)
    static let silverDim = Color(red: 0.62, green: 0.64, blue: 0.68)

    static var metal: LinearGradient {
        LinearGradient(
            colors: [
                Color(red: 0.94, green: 0.95, blue: 0.97),
                Color(red: 0.72, green: 0.74, blue: 0.78),
                Color(red: 0.86, green: 0.88, blue: 0.91)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    static var hairline: LinearGradient {
        LinearGradient(
            colors: [
                silverBright.opacity(0.62),
                silver.opacity(0.14),
                silverBright.opacity(0.32)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    static var waveform: LinearGradient {
        LinearGradient(
            colors: [
                Color(white: 0.48),
                Color(white: 0.94),
                Color(white: 0.70)
            ],
            startPoint: .bottom,
            endPoint: .top
        )
    }
}
