#if canImport(SwiftUI)
import SwiftUI

/// The scrolling tablature: string lines, notes moving right to left under a fixed "now" line.
/// Always drawn on its own dark background (readable in light and dark mode).
public struct ScrollingTabView: View {
    public let layout: TabLayout
    /// Current position in the phrase, seconds (negative during the count-in).
    public let position: Double
    /// Loop: the start of the next pass is shown coming in from the right near the end of a pass.
    public let loops: Bool
    /// Horizontal scale.
    public var pixelsPerSecond: CGFloat
    /// Where the "now" line sits, as a fraction of the width.
    public var nowLine: CGFloat = 0.25

    public init(layout: TabLayout, position: Double, loops: Bool = false, pixelsPerSecond: CGFloat = 160) {
        self.layout = layout
        self.position = position
        self.loops = loops
        self.pixelsPerSecond = pixelsPerSecond
    }

    static let background = Color(white: 0.1)
    static let noteBackground = Color(white: 0.06)

    public static func color(for state: NoteState) -> Color {
        switch state {
        case .upcoming: .white
        case .hit: .green
        case .early, .late: .yellow
        case .wrong, .missed: .red
        case .skipped: Color(white: 0.55)
        }
    }

    public var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Self.background))
            let top: CGFloat = 28, bottom: CGFloat = 14
            let rows = CGFloat(max(layout.stringCount - 1, 1))
            let spacing = (size.height - top - bottom) / rows
            let nowX = size.width * nowLine
            let visibleStart = position - Double(nowX / pixelsPerSecond)
            let visibleEnd = position + Double((size.width - nowX) / pixelsPerSecond)
            let lineColor = Color(white: 0.6)

            for row in 0..<layout.stringCount {
                let y = top + CGFloat(row) * spacing
                var line = Path()
                line.move(to: CGPoint(x: 0, y: y))
                line.addLine(to: CGPoint(x: size.width, y: y))
                context.stroke(line, with: .color(lineColor.opacity(0.5)), lineWidth: 1)
            }

            // The current pass, plus the next one when looping (the same notes, one pass later, not yet played).
            let copies: [Double] = loops && layout.duration > 0 ? [0, layout.duration] : [0]
            for offset in copies {
                func x(_ time: Double) -> CGFloat { nowX + CGFloat(time + offset - position) * pixelsPerSecond }
                let from = visibleStart - offset, to = visibleEnd - offset
                for beat in layout.beats where beat >= from - 1 && beat <= to + 1 {
                    var line = Path()
                    line.move(to: CGPoint(x: x(beat), y: top))
                    line.addLine(to: CGPoint(x: x(beat), y: top + rows * spacing))
                    context.stroke(line, with: .color(lineColor.opacity(0.15)), lineWidth: 1)
                }
                for bar in layout.bars where bar.time >= from - 1 && bar.time <= to + 1 {
                    var line = Path()
                    line.move(to: CGPoint(x: x(bar.time), y: top))
                    line.addLine(to: CGPoint(x: x(bar.time), y: top + rows * spacing))
                    context.stroke(line, with: .color(lineColor), lineWidth: 1.5)
                    context.draw(Text(verbatim: "\(bar.number)").font(.caption2).foregroundStyle(lineColor),
                                 at: CGPoint(x: x(bar.time) + 8, y: top - 14))
                }
                for note in layout.notes(from: from, to: to) {
                    let center = CGPoint(x: x(note.time), y: top + CGFloat(note.row) * spacing)
                    let state = offset > 0 && note.state != .skipped ? NoteState.upcoming : note.state
                    let color = Self.color(for: state)
                    let text = Text(verbatim: note.label).font(.system(size: 17, weight: .semibold, design: .rounded))
                        .foregroundStyle(note.isTied ? color.opacity(0.6) : color)
                    let resolved = context.resolve(text)
                    let box = resolved.measure(in: size)
                    let rect = CGRect(x: center.x - box.width / 2 - 3, y: center.y - box.height / 2, width: box.width + 6, height: box.height)
                    context.fill(Path(roundedRect: rect, cornerRadius: 4), with: .color(Self.noteBackground))
                    context.draw(resolved, at: center)
                }
            }

            var now = Path()
            now.move(to: CGPoint(x: nowX, y: 4))
            now.addLine(to: CGPoint(x: nowX, y: size.height - 4))
            context.stroke(now, with: .color(.accentColor), lineWidth: 3)
        }
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .accessibilityElement()
        .accessibilityIdentifier("practice.tab")
    }
}
#endif
