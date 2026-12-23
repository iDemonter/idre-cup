import SwiftUI

/// Спуск или подъём в списке дня: название трассы или лифта, время, перепад, длительность; у спуска — скорость.
/// Figma SegmentRow 106:628. Один и тот же вид на «Главной» и в прошлом дне из «Моих сезонов».
struct SegmentRow: View {
    let segment: TrackSegment
    /// «28 Carvingsvängen», «Nord 6:an»; без названия — «Спуск» или «Подъём».
    var name: String?
    /// Зачётное время по створам, с: его же видит рейтинг.
    var lap: Double?
    /// Пояс места для прошлого дня; у сегодняшнего — время телефона.
    var zone: String?

    private var isRun: Bool { segment.kind == .run }

    private var details: String {
        let clock = zone.map { Format.clock(segment.start.timeIntervalSince1970, zone: $0) } ?? Format.clock(segment.start)
        let height = "\(clock) · \(isRun ? "−" : "+")\(Format.meters(segment.vertical)) м"
        // Время спуска на телефоне ребёнка не показываем.
        return isRun && KidMode.hidesSpeed ? height : "\(height) · \(Format.duration(segment.duration))"
    }

    var body: some View {
        HStack(spacing: Spacing.m) {
            Image(systemName: isRun ? "arrow.down.right" : "arrow.up.right")
                .font(.system(size: 13, weight: .heavy))
                .foregroundStyle(isRun ? Palette.onAccent : Palette.textSecondary)
                .frame(width: 30, height: 30)
                .background(isRun ? Palette.accent : Palette.raised, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(name ?? (isRun ? "Спуск" : "Подъём"))
                    .font(Typo.headline)
                    .foregroundStyle(Palette.textPrimary)
                    .lineLimit(1)
                Text(details)
                    .font(Typo.footnote)
                    .foregroundStyle(Palette.textSecondary)
                if let lap, !KidMode.hidesSpeed {
                    Text("в зачёт \(Format.lap(lap))")
                        .font(Typo.footnote)
                        .foregroundStyle(Palette.accentText)
                }
            }
            Spacer(minLength: 0)
            if isRun, !KidMode.hidesSpeed {
                Text(Format.kmh(segment.topSpeed))
                    .font(Typo.numberM)
                    .foregroundStyle(Palette.accentText)
            }
        }
        .padding(.vertical, Spacing.s)
        .accessibilityElement(children: .combine)
    }
}
