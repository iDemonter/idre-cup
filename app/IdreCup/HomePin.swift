import SwiftUI

/// Метка, под остриём которой ставится жильё. Figma HomePin 337:13695.
struct HomePin: View {
    /// Насколько остриё ниже середины метки: с таким сдвигом вверх оно стоит точно в точке.
    static let lift: CGFloat = 26

    var body: some View {
        Image(systemName: "house.fill")
            .font(.system(size: 18, weight: .bold))
            .foregroundStyle(Palette.onAccent)
            .frame(width: 44, height: 44)
            .frame(width: 44, height: 54, alignment: .top)
            .background(Palette.accent, in: PinShape())
            .overlay(PinShape().stroke(Palette.base, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)))
            .accessibilityHidden(true)
    }
}

/// Капля: круг 42 pt и остриё под ним. Стороны острия — касательные к кругу.
private struct PinShape: Shape {
    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.minY + 22)
        var path = Path()
        path.addArc(center: center, radius: 21, startAngle: .degrees(137.36), endAngle: .degrees(402.64), clockwise: false)
        path.addLine(to: CGPoint(x: rect.midX, y: rect.minY + 53))
        path.closeSubpath()
        return path
    }
}
