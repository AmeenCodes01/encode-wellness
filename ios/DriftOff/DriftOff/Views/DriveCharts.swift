import Charts
import SwiftUI

struct DriveCharts: View {
    let history: [DriveRecord]
    let currentId: UUID?
    let answers: [AnswerSample]

    @State private var selectedPosition: Double?

    private var selectedAnswer: Int? {
        guard let selectedPosition else { return nil }
        let index = Int(selectedPosition.rounded())
        return answers.contains(where: { $0.index == index }) ? index : nil
    }

    private var recent: [DriveRecord] { Array(history.suffix(7)) }

    private var averageSeconds: Double? {
        guard !answers.isEmpty else { return nil }
        return answers.map(\.seconds).reduce(0, +) / Double(answers.count)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            card(title: "Driving time", subtitle: "Your last \(recent.count == 1 ? "drive" : "\(recent.count) drives"), in minutes") {
                Chart(Array(recent.enumerated()), id: \.element.id) { position, record in
                    BarMark(
                        x: .value("Drive", "\(position)"),
                        y: .value("Minutes", record.minutes),
                        width: .fixed(barWidth)
                    )
                    .cornerRadius(4)
                    .foregroundStyle(record.id == currentId ? DG.accent : DG.ring)
                    .annotation(position: .top, spacing: 4) {
                        if record.id == currentId {
                            Text(Self.minutesLabel(record.minutes))
                                .font(AppFont.bold(13, relativeTo: .caption))
                                .foregroundStyle(DG.text)
                                .fixedSize()
                        }
                    }
                }
                .chartXAxis {
                    AxisMarks { value in
                        AxisValueLabel(centered: true) {
                            if let key = value.as(String.self), let position = Int(key), recent.indices.contains(position) {
                                Text(Self.dayLabel(recent[position].endedAt))
                                    .font(AppFont.regular(11, relativeTo: .caption2))
                                    .foregroundStyle(DG.muted)
                                    .fixedSize()
                            }
                        }
                    }
                }
                .chartYAxis { recessiveYAxis(decimals: (recent.map(\.minutes).max() ?? 0) < 3) }
                .chartYScale(domain: 0...Self.ceiling(recent.map(\.minutes).max() ?? 1))
                .frame(height: 170)
                .accessibilityLabel("Driving time for your last \(recent.count) drives")
            }

            card(title: "Answer speed", subtitle: averageSeconds.map { "Seconds until you answered. Dashed line: average \(Self.secondsLabel($0))." } ?? "Seconds until you answered. Lower is quicker.") {
                if answers.isEmpty {
                    Text("No spoken answers were recorded on this drive.")
                        .font(AppFont.regular(15, relativeTo: .subheadline))
                        .foregroundStyle(DG.muted)
                        .frame(maxWidth: .infinity, minHeight: 120)
                } else {
                    Chart {
                        ForEach(answers) { sample in
                            BarMark(
                                x: .value("Answer", Double(sample.index)),
                                y: .value("Seconds", sample.seconds),
                                width: .fixed(answerBarWidth)
                            )
                            .cornerRadius(4)
                            .foregroundStyle(selectedAnswer == nil || selectedAnswer == sample.index ? DG.green : DG.green.opacity(0.35))
                        }
                        if let averageSeconds {
                            RuleMark(y: .value("Average", averageSeconds))
                                .lineStyle(StrokeStyle(lineWidth: 2, dash: [5, 4]))
                                .foregroundStyle(DG.muted)
                        }
                        if let selectedAnswer, let sample = answers.first(where: { $0.index == selectedAnswer }) {
                            RuleMark(x: .value("Answer", Double(sample.index)))
                                .foregroundStyle(DG.divider.opacity(0))
                                .annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("Answer \(sample.index)").font(AppFont.bold(12, relativeTo: .caption))
                                        Text(Self.secondsLabel(sample.seconds)).font(AppFont.regular(12, relativeTo: .caption))
                                        Text("Minute \(Int(sample.minute))").font(AppFont.regular(12, relativeTo: .caption))
                                    }
                                    .foregroundStyle(DG.text)
                                    .padding(8)
                                    .background(DG.surface2)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                }
                        }
                    }
                    .chartXSelection(value: $selectedPosition)
                    .chartXAxis {
                        AxisMarks(values: Self.answerTicks(answers.count)) { value in
                            AxisValueLabel(centered: false) {
                                if let position = value.as(Double.self) {
                                    Text("#\(Int(position))")
                                        .font(AppFont.regular(11, relativeTo: .caption2))
                                        .foregroundStyle(DG.muted)
                                }
                            }
                        }
                    }
                    .chartYAxis { recessiveYAxis(decimals: (answers.map(\.seconds).max() ?? 0) < 3) }
                    .chartYScale(domain: 0...Self.ceiling(answers.map(\.seconds).max() ?? 1))
                    .chartXScale(domain: 0.4...(Double(answers.count) + 0.6))
                    .frame(height: 170)
                    .accessibilityLabel("Answer speed. Average \(averageSeconds.map(Self.secondsLabel) ?? "") over \(answers.count) answers")
                }
            }
        }
    }

    private var barWidth: CGFloat { recent.count <= 3 ? 36 : 22 }

    private var answerBarWidth: CGFloat {
        switch answers.count {
        case ..<6: return 26
        case ..<12: return 18
        case ..<24: return 10
        default: return 6
        }
    }

    private func recessiveYAxis(decimals: Bool) -> some AxisContent {
        AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
            AxisGridLine(stroke: StrokeStyle(lineWidth: 1)).foregroundStyle(DG.divider)
            AxisValueLabel {
                if let number = value.as(Double.self) {
                    Text(number, format: .number.precision(.fractionLength(decimals ? 1 : 0)))
                        .font(AppFont.regular(11, relativeTo: .caption2))
                        .foregroundStyle(DG.muted)
                }
            }
        }
    }

    private func card<Content: View>(title: String, subtitle: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(AppFont.bold(17, relativeTo: .headline)).foregroundStyle(DG.text)
            Text(subtitle).font(AppFont.regular(13, relativeTo: .footnote)).foregroundStyle(DG.muted)
                .padding(.bottom, 8)
            content()
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DG.surface)
        .clipShape(RoundedRectangle(cornerRadius: DG.radius))
    }

    static func ceiling(_ maxValue: Double) -> Double {
        max(1, maxValue * 1.3)
    }

    static func answerTicks(_ count: Int) -> [Double] {
        guard count > 0 else { return [] }
        let step = max(1, Int((Double(count) / 5).rounded(.up)))
        return Array(stride(from: 1, through: count, by: step)).map(Double.init)
    }

    static func dayLabel(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) { return "Today" }
        if Calendar.current.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }

    static func minutesLabel(_ minutes: Double) -> String {
        minutes < 10 ? String(format: "%.1f min", minutes) : "\(Int(minutes.rounded())) min"
    }

    static func secondsLabel(_ seconds: Double) -> String {
        String(format: "%.1f s", seconds)
    }
}
