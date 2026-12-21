import SwiftUI

/// Кнопка повтора дня на модели. Figma ReplayButton 30:121.
struct ReplayButton: View {
    var title = "Повтор дня на карте"
    var caption = "Все треки за день одновременно, час за минуту"
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Spacing.m) {
                Image(systemName: "play.rectangle.fill")
                    .font(.system(size: 24, weight: .bold))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(Typo.headline)
                    Text(caption)
                        .font(Typo.caption1)
                        .opacity(0.8)
                        .multilineTextAlignment(.leading)
                }
                Spacer()
                Image(systemName: "chevron.right")
            }
            .foregroundStyle(Palette.onAccent)
            .padding(Spacing.l)
            .background(Palette.accent, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}
