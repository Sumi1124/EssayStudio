import SwiftUI
import AppKit

// MARK: - Palette (from the design canvas)

enum Theme {
    // Each colour has a lighter twin for dark mode so text and bars stay readable.
    static let accent = dynamic(light: (0.310, 0.275, 0.898), dark: (0.506, 0.549, 0.973))   // #4F46E5 / #818CF8
    static let green = dynamic(light: (0.122, 0.541, 0.298), dark: (0.290, 0.773, 0.478))    // #1F8A4C / #4AC57A
    static let orange = dynamic(light: (0.851, 0.451, 0.051), dark: (0.973, 0.616, 0.255))   // #D9730D / #F89D41

    static func dynamic(light: (Double, Double, Double), dark: (Double, Double, Double)) -> Color {
        Color(nsColor: NSColor(name: nil) { a in
            let c = a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: 1)
        })
    }
    static let card = Color(nsColor: .textBackgroundColor)
    static let border = Color.primary.opacity(0.10)
    static let fill = Color.primary.opacity(0.06)
    static let nsAccent = NSColor(red: 0.310, green: 0.275, blue: 0.898, alpha: 1)

    static func serif(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .serif)
    }
}

enum FolderColor: String, Codable, CaseIterable, Identifiable {
    case indigo, violet, orange, green, teal, pink, red, gray
    var id: String { rawValue }
    var color: Color {
        switch self {
        case .indigo: return Theme.accent
        case .violet: return Color(red: 0.545, green: 0.522, blue: 0.941)
        case .orange: return Theme.orange
        case .green: return Theme.green
        case .teal: return Color(red: 0.11, green: 0.55, blue: 0.62)
        case .pink: return Color(red: 0.85, green: 0.27, blue: 0.53)
        case .red: return Color(red: 0.82, green: 0.20, blue: 0.20)
        case .gray: return Color(red: 0.56, green: 0.55, blue: 0.60)
        }
    }
    var label: String { rawValue.capitalized }
}

extension EssayStatus {
    var color: Color {
        switch self {
        case .idea: return .gray
        case .draft: return .gray
        case .revising: return Theme.accent
        case .final: return Theme.green
        }
    }
}

extension SourceType {
    var shortLabel: String {
        switch self {
        case .book: return "Book"
        case .bookChapter: return "Chapter"
        case .journal: return "Journal"
        case .website: return "Web page"
        case .newspaper: return "Newspaper"
        case .magazine: return "Magazine"
        case .video: return "Video"
        case .interview: return "Interview"
        case .other: return "Other"
        }
    }
    var tint: Color {
        switch self {
        case .journal: return Theme.accent
        case .book: return Theme.orange
        case .bookChapter: return Color(red: 0.545, green: 0.522, blue: 0.941)
        case .website: return Color(red: 0.11, green: 0.55, blue: 0.62)
        case .newspaper, .magazine: return Color(red: 0.85, green: 0.27, blue: 0.53)
        case .video: return Color(red: 0.82, green: 0.20, blue: 0.20)
        case .interview: return Theme.green
        case .other: return .gray
        }
    }
}

// MARK: - Due-date wording

enum DueText {
    static func days(until due: Date) -> Int {
        let cal = Calendar.current
        return cal.dateComponents([.day], from: cal.startOfDay(for: Date()), to: cal.startOfDay(for: due)).day ?? 0
    }
    static func short(_ due: Date) -> String {
        let d = days(until: due)
        if d < 0 { return "Overdue" }
        if d == 0 { return "Due today" }
        if d == 1 { return "Due tomorrow" }
        if d < 7 { return "Due " + due.formatted(.dateTime.weekday(.abbreviated)) }
        return "Due " + due.formatted(.dateTime.month(.abbreviated).day())
    }
    static func isUrgent(_ due: Date) -> Bool { days(until: due) <= 3 }
}

// MARK: - Small components

struct Pill: View {
    let text: String
    var color: Color = .gray
    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .foregroundStyle(color)
            .background(color.opacity(0.14), in: Capsule())
            .lineLimit(1)
            .fixedSize()
    }
}

struct ProgressBar: View {
    let value: Double
    var color: Color = Theme.accent
    var height: CGFloat = 5
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.fill)
                Capsule().fill(color).frame(width: g.size.width * min(1, max(0, value)))
            }
        }
        .frame(height: height)
    }
}

struct RingGauge<Center: View>: View {
    let value: Double
    var color: Color = Theme.accent
    var rest: Color = Theme.fill
    var lineWidth: CGFloat = 10
    @ViewBuilder var center: () -> Center
    var body: some View {
        ZStack {
            Circle().stroke(rest, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: min(1, max(0, value)))
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            center()
        }
        .padding(lineWidth / 2)
    }
}

/// A row of bars; the last bar is highlighted.
struct MiniBars: View {
    let values: [Double]
    var color: Color = Theme.accent
    var labels: [String]? = nil
    var height: CGFloat = 56
    var body: some View {
        let maxV = max(values.max() ?? 1, 1)
        VStack(spacing: 4) {
            HStack(alignment: .bottom, spacing: 5) {
                ForEach(Array(values.enumerated()), id: \.offset) { i, v in
                    RoundedRectangle(cornerRadius: 3)
                        .fill(i == values.count - 1 ? color : color.opacity(0.28))
                        .frame(height: max(3, height * v / maxV))
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(height: height, alignment: .bottom)
            if let labels {
                HStack(spacing: 5) {
                    ForEach(Array(labels.enumerated()), id: \.offset) { _, l in
                        Text(l).font(.system(size: 9)).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                    }
                }
            }
        }
    }
}

struct Card<Content: View>: View {
    var highlighted = false
    @ViewBuilder var content: () -> Content
    var body: some View {
        content()
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(highlighted ? Theme.accent : Theme.border, lineWidth: highlighted ? 1.5 : 1))
    }
}

/// Day-of-week initials for the last `n` days ending today.
func lastDaysLabels(_ n: Int = 7) -> [String] {
    let cal = Calendar.current
    return (0..<n).reversed().map { back in
        let d = cal.date(byAdding: .day, value: -back, to: Date())!
        return String(d.formatted(.dateTime.weekday(.narrow)))
    }
}
