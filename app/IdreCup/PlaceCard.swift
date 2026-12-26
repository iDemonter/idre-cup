import SwiftUI

/// Карточка места на карте, у которого есть часы: открыто ли сейчас и меню ресторана. Figma PlaceCard 330:7127.
/// Остальные места показывает `MapScreen.placeCard`.
struct PlaceCard: View {
    let place: SceneryData.Place
    let line: ResortHoursLine
    let close: () -> Void
    @State private var page: WebPage?

    /// Где это, видно на самой карте. Метка может называться иначе, чем заведение: «Pernilla Wiberg Hotel»
    /// и ресторан «PW Kök & Bar» в нём.
    private var details: String {
        let isSame = place.name?.localizedCaseInsensitiveContains(line.place.name) == true
        return [isSame ? place.kindTitle : line.place.name, line.span ?? line.second]
            .compactMap { $0 }.joined(separator: " · ")
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: Spacing.m) {
                Image(systemName: place.symbol)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Palette.personInkDark)
                    .frame(width: 40, height: 40)
                    .background(Palette.personInk, in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(place.name ?? line.place.name)
                        .font(Typo.headline)
                        .foregroundStyle(Palette.textPrimary)
                    HStack(spacing: 5) {
                        HoursStateIcon(state: line.state)
                        Text(line.status)
                            .font(Typo.subheadline)
                            .foregroundStyle(Palette.textPrimary)
                    }
                    Text(details)
                        .font(Typo.footnote)
                        .foregroundStyle(Palette.textSecondary)
                    if let note = line.note {
                        Text(note)
                            .font(Typo.footnote)
                            .foregroundStyle(Palette.textSecondary)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(Typo.subheadline)
                        .foregroundStyle(Palette.textPrimary)
                        .frame(width: 44, height: 44)
                        .background(Palette.raised, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Закрыть карточку")
            }
            if let menu = line.place.menu {
                Button {
                    page = WebPage(menu)
                } label: {
                    Text("Меню")
                        .font(Typo.subheadline)
                        .foregroundStyle(Palette.accentText)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(Palette.accentSoft, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(Spacing.m)
        .background(Palette.raised.opacity(0.6), in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .webPage($page)
    }
}
