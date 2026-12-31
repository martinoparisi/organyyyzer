import SwiftUI

/// Colore dell'app scelto in Impostazioni → Aspetto. Sta nel contenitore condiviso: i widget lo leggono da lì.
enum Theme {
    static let key = "tint"
    static let colors: [(name: String, label: String, color: Color)] = [
        ("teal", "Verde acqua", .teal), ("blue", "Blu", .blue), ("indigo", "Indaco", .indigo), ("purple", "Viola", .purple),
        ("pink", "Rosa", .pink), ("orange", "Arancione", .orange), ("green", "Verde", .green),
    ]

    static func color(_ name: String?) -> Color { colors.first { $0.name == name }?.color ?? .teal }
    static var current: Color { color(Store.defaults.string(forKey: key)) }
}
