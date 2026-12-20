import SwiftUI
import Charts

struct ChartPoint: Identifiable {
    let id: String
    let x: Double
    let y: Double
}

struct ChartSeries: Identifiable {
    let id = UUID()
    let name: String
    let color: Color
    let points: [ChartPoint]
}

enum ChartData {
    static let maxPoints = 260

    static func sampleIndices(count: Int, maxCount: Int = maxPoints) -> [Int] {
        guard count > 0 else { return [] }
        guard count > maxCount, maxCount > 1 else { return Array(0..<count) }
        let step = Double(count - 1) / Double(maxCount - 1)
        var indices: [Int] = []
        indices.reserveCapacity(maxCount)
        var previous = -1
        for i in 0..<maxCount {
            let index = Int((Double(i) * step).rounded())
            if index != previous {
                indices.append(min(index, count - 1))
                previous = index
            }
        }
        return indices
    }

    static func series(name: String, color: Color, x: [Double], y: [Double]) -> ChartSeries {
        let count = min(x.count, y.count)
        let indices = sampleIndices(count: count)
        let points = indices.map { ChartPoint(id: "\(name)-\($0)", x: x[$0], y: y[$0]) }
        return ChartSeries(name: name, color: color, points: points)
    }

    static func singleSeries(name: String, color: Color, x: [Double], y: [Double]) -> [ChartSeries] {
        [series(name: name, color: color, x: x, y: y)]
    }

    /// Heading in degrees clockwise from north, unwrapped so a 359° -> 0° crossing does not draw a vertical spike.
    static func unwrappedHeading(elapsed: [Double], headings: [Double]) -> [Double] {
        var result: [Double] = []
        result.reserveCapacity(headings.count)
        var offset = 0.0
        var previous: Double?
        for (index, raw) in headings.enumerated() {
            let normalized = normalize(raw)
            if let prev = previous {
                let delta = shortestDelta(from: prev, to: normalized)
                offset += delta - (normalized - prev)
            }
            let unwrapped = normalized + offset
            result.append(unwrapped)
            previous = normalized
            _ = index
        }
        return result
    }

    static func normalize(_ degrees: Double) -> Double {
        let value = degrees.truncatingRemainder(dividingBy: 360)
        return value < 0 ? value + 360 : value
    }

    static func shortestDelta(from: Double, to: Double) -> Double {
        var delta = (to - from).truncatingRemainder(dividingBy: 360)
        if delta > 180 { delta -= 360 }
        if delta < -180 { delta += 360 }
        return delta
    }
}

struct TelemetryChartCard: View {
    let title: String
    let unit: String
    let series: [ChartSeries]
    var height: CGFloat = 180
    var footnote: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                Spacer()
                Text(unit)
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.textTertiary)
            }

            Chart {
                ForEach(Array(series.enumerated()), id: \.element.id) { _, item in
                    ForEach(item.points) { point in
                        LineMark(
                            x: .value("Time", point.x),
                            y: .value("Value", point.y)
                        )
                        .foregroundStyle(by: .value("Series", item.name))
                        .interpolationMethod(.linear)
                        .lineStyle(StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                    }
                }
            }
            .chartForegroundStyleScale(domain: series.map { $0.name }, range: series.map { $0.color })
            .chartLegend(.hidden)
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { value in
                    AxisGridLine().foregroundStyle(Theme.hairline)
                    AxisValueLabel {
                        if let seconds = value.as(Double.self) {
                            Text(String(format: "%.1fs", seconds))
                                .font(.system(size: 9, weight: .medium, design: .monospaced))
                                .foregroundStyle(Theme.textTertiary)
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                    AxisGridLine().foregroundStyle(Theme.hairline)
                    AxisValueLabel {
                        if let number = value.as(Double.self) {
                            Text(Self.axisLabel(number))
                                .font(.system(size: 9, weight: .medium, design: .monospaced))
                                .foregroundStyle(Theme.textTertiary)
                        }
                    }
                }
            }
            .frame(height: height)

            if series.count > 1 {
                HStack(spacing: 14) {
                    ForEach(series) { item in
                        HStack(spacing: 5) {
                            Circle().fill(item.color).frame(width: 7, height: 7)
                            Text(item.name)
                                .font(.system(size: 10, weight: .semibold, design: .rounded))
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                    Spacer(minLength: 0)
                }
            }

            if let footnote {
                Text(footnote)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Theme.textTertiary)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Theme.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Theme.hairline, lineWidth: 1)
        )
    }

    private static func axisLabel(_ value: Double) -> String {
        let magnitude = abs(value)
        if magnitude >= 100 { return String(format: "%.0f", value) }
        if magnitude >= 10 { return String(format: "%.1f", value) }
        return String(format: "%.2f", value)
    }
}
