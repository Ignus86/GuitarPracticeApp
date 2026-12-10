#if canImport(SwiftUI)
import SwiftUI

/// The scrolling tablature: six lines, notes moving right to left under a fixed "now" line.
public struct ScrollingTabView: View {
    public let layout: TabLayout
    /// Current position in the phrase, seconds (negative during the count-in).
    public let position: Double
    /// Horizontal scale.
    public var pixelsPerSecond: CGFloat = 160
    /// Where the "now" line sits, as a fraction of the width.
    public var nowLine: CGFloat = 0.25

    public init(layout: TabLayout, position: Double, pixelsPerSecond: CGFloat = 160) {
        self.layout = layout
        self.position = position
        self.pixelsPerSecond = pixelsPerSecond
    }

    public static func color(for state: NoteState) -> Color {
        switch state {
        case .upcoming: .primary
        case .hit: .green
        case .early, .late: .yellow
        case .wrong, .missed: .red
        case .skipped: .secondary
        }
    }

    public var body: some View {
        Canvas { context, size in
            let top: CGFloat = 28, bottom: CGFloat = 12
            let rows = CGFloat(max(layout.stringCount - 1, 1))
            let spacing = (size.height - top - bottom) / rows
            let nowX = size.width * nowLine
            func x(_ time: Double) -> CGFloat { nowX + CGFloat(time - position) * pixelsPerSecond }
            let visibleStart = position - Double(nowX / pixelsPerSecond)
            let visibleEnd = position + Double((size.width - nowX) / pixelsPerSecond)

            // Strings.
            for row in 0..<layout.stringCount {
                let y = top + CGFloat(row) * spacing
                var line = Path()
                line.move(to: CGPoint(x: 0, y: y))
                line.addLine(to: CGPoint(x: size.width, y: y))
                context.stroke(line, with: .color(.secondary.opacity(0.5)), lineWidth: 1)
            }
            // Beat lines and bar lines with numbers.
            for beat in layout.beats where beat >= visibleStart - 1 && beat <= visibleEnd + 1 {
                var line = Path()
                line.move(to: CGPoint(x: x(beat), y: top))
                line.addLine(to: CGPoint(x: x(beat), y: top + rows * spacing))
                context.stroke(line, with: .color(.secondary.opacity(0.15)), lineWidth: 1)
            }
            for bar in layout.bars where bar.time >= visibleStart - 1 && bar.time <= visibleEnd + 1 {
                var line = Path()
                line.move(to: CGPoint(x: x(bar.time), y: top))
                line.addLine(to: CGPoint(x: x(bar.time), y: top + rows * spacing))
                context.stroke(line, with: .color(.secondary), lineWidth: 1.5)
                context.draw(Text("\(bar.number)").font(.caption2).foregroundStyle(.secondary),
                             at: CGPoint(x: x(bar.time) + 8, y: top - 14))
            }
            // Notes.
            for note in layout.notes(from: visibleStart, to: visibleEnd) {
                let center = CGPoint(x: x(note.time), y: top + CGFloat(note.row) * spacing)
                let color = Self.color(for: note.state)
                let text = Text(note.label).font(.system(size: 17, weight: .semibold, design: .rounded))
                    .foregroundStyle(note.isTied ? color.opacity(0.6) : color)
                let resolved = context.resolve(text)
                let box = resolved.measure(in: size)
                let rect = CGRect(x: center.x - box.width / 2 - 3, y: center.y - box.height / 2, width: box.width + 6, height: box.height)
                context.fill(Path(roundedRect: rect, cornerRadius: 4), with: .color(Color(white: 0.08).opacity(0.85)))
                context.draw(resolved, at: center)
            }
            // "Now" line.
            var now = Path()
            now.move(to: CGPoint(x: nowX, y: 4))
            now.addLine(to: CGPoint(x: nowX, y: size.height - 4))
            context.stroke(now, with: .color(.accentColor), lineWidth: 3)
        }
        .accessibilityElement()
        .accessibilityIdentifier("practice.tab")
    }
}
#endif
