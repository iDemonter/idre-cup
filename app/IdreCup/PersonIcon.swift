import SwiftUI
import UIKit

/// Значок участника без фото: свой цвет и свой символ, чтобы на карте было видно, кто где, без имён.
/// Номер берётся по порядку участника в кубке, поэтому у 16 человек — полной группы — значки не повторяются.
struct PersonIcon: Equatable {
    let symbol: String
    let color: UIColor
    /// На светлом фоне символ тёмный.
    let ink: UIColor
    /// Первая буква имени: в строгом стиле она стоит вместо символа.
    var letter = ""

    private static let symbols = [
        "hare.fill", "tortoise.fill", "bird.fill", "fish.fill", "pawprint.fill", "ladybug.fill",
        "ant.fill", "leaf.fill", "snowflake", "flame.fill", "bolt.fill", "star.fill",
        "moon.fill", "drop.fill", "cloud.fill", "heart.fill",
    ]
    private static let colors: [(UInt32, Bool)] = [
        (0xF03E64, false), (0x4F8BFF, false), (0x2FC27A, false), (0xFF8A3D, false),
        (0x9B6BFF, false), (0xFFC94D, true), (0x2EC4B6, false), (0xFF6FB5, false),
        (0xB07D4F, false), (0x6B7AA1, false), (0xE04BE0, false), (0x7BD3FF, true),
        (0xB4DC4A, true), (0xC9B8FF, true), (0x7F8F2A, false), (0xFFC2B3, true),
    ]

    static var count: Int { colors.count }

    static func of(index: Int) -> PersonIcon {
        let slot = max(index, 0)
        let (hex, light) = colors[slot % colors.count]
        let color = UIColor(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
        // Цвета и символы сдвинуты относительно друг друга, чтобы после 16-го пары не повторялись.
        let symbol = symbols[(slot + slot / colors.count) % symbols.count]
        return PersonIcon(symbol: symbol, color: color, ink: light ? UIColor(white: 0.1, alpha: 1) : .white)
    }

    /// Картинка значка для 3D-модели.
    func image(side: CGFloat) -> UIImage? {
        if DesignStyle.isStrict, !letter.isEmpty {
            let text = NSAttributedString(string: letter, attributes: [
                .font: UIFont.token(size: side * 0.42, weight: .semibold),
                .foregroundColor: ink,
            ])
            let size = text.size()
            return UIGraphicsImageRenderer(size: size).image { _ in text.draw(at: .zero) }
        }
        let configuration = UIImage.SymbolConfiguration(pointSize: side * 0.46, weight: .bold)
        return UIImage(systemName: symbol, withConfiguration: configuration)?.withTintColor(ink, renderingMode: .alwaysOriginal)
    }
}

extension Session {
    /// Значок участника по его месту в списке кубка.
    func icon(for id: String) -> PersonIcon {
        // Ребёнок в профиле взрослого известен по профилю, а место в группе — у участника.
        let members = kid(id)?.groups.compactMap(\.member) ?? []
        let place = people.firstIndex { $0.id == id || members.contains($0.id) }
        var icon = PersonIcon.of(index: place ?? abs(id.hashValue) % PersonIcon.count)
        icon.letter = people.first { $0.id == id }?.name.first.map { String($0).uppercased() } ?? ""
        return icon
    }
}
