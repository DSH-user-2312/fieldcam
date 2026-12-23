import SwiftUI

struct CompassDialView: View {
    let heading: Double
    private let cardinals = ["N", "E", "S", "W"]

    var body: some View {
        ZStack {
            Circle()
                .fill(Theme.surfaceAlt)
                .frame(width: 228, height: 228)
            Circle()
                .stroke(Theme.hairline, lineWidth: 1)
                .frame(width: 228, height: 228)

            ZStack {
                ForEach(0..<72, id: \.self) { index in
                    Capsule()
                        .fill(index % 18 == 0 ? Theme.accent : Theme.textPrimary.opacity(index % 6 == 0 ? 0.55 : 0.24))
                        .frame(width: index % 18 == 0 ? 3 : 1.5, height: index % 18 == 0 ? 15 : (index % 6 == 0 ? 10 : 6))
                        .offset(y: -82)
                        .rotationEffect(.degrees(Double(index) * 5))
                }
                ForEach(Array(cardinals.enumerated()), id: \.offset) { index, label in
                    Text(label)
                        .font(.system(size: index == 0 ? 17 : 13, weight: .heavy, design: .rounded))
                        .foregroundStyle(index == 0 ? Theme.accent : Theme.textPrimary.opacity(0.82))
                        .offset(y: -126)
                        .rotationEffect(.degrees(Double(index) * 90))
                }
            }
            .frame(width: 200, height: 200)
            .rotationEffect(.degrees(-Self.normalized(heading)))

            Triangle()
                .fill(Theme.accent)
                .frame(width: 12, height: 13)
                .offset(y: -108)
                .shadow(color: Theme.accent.opacity(0.5), radius: 4)

            Circle()
                .fill(Theme.surface)
                .frame(width: 112, height: 112)
                .overlay(Circle().stroke(Theme.hairline, lineWidth: 1))

            VStack(spacing: 1) {
                Text("\(Int(Self.normalized(heading).rounded()))°")
                    .font(.system(size: 30, weight: .black, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Theme.textPrimary)
                Text("HEADING")
                    .font(.system(size: 8, weight: .heavy, design: .rounded))
                    .tracking(1.5)
                    .foregroundStyle(Theme.textTertiary)
            }
        }
        .frame(width: 280, height: 280)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Compass heading")
        .accessibilityValue("\(Int(Self.normalized(heading).rounded())) degrees")
    }

    static func normalized(_ degrees: Double) -> Double {
        let value = degrees.truncatingRemainder(dividingBy: 360)
        return value < 0 ? value + 360 : value
    }
}

struct Triangle: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}
