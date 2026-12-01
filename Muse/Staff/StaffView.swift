import SwiftUI

/// A grand staff showing the notes currently sounding, with their names and the chord name underneath.
/// Held notes are drawn in the primary colour, pedal-sustained notes dimmed.
///
/// Scales with its frame: the staff spacing is chosen so that A0 and C8 with all their ledger
/// lines still fit inside the bounds.
struct StaffView: View {
    var held: Set<UInt8>
    var sustained: Set<UInt8>
    var convention: OctaveConvention

    var body: some View {
        let notes = StaffLayout.chord(held.union(sustained))
        VStack(spacing: 4) {
            Canvas { context, size in
                draw(notes, in: &context, size: size)
            }
            Text(names(notes))
                .font(.system(size: 22, weight: .light, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .frame(height: 28)
            // Keys actually down name the chord; pedal leftovers only count when they don't.
            Text(ChordNamer.name(for: held) ?? ChordNamer.name(for: notes.map(\.pitch)) ?? " ")
                .font(.system(size: 22, weight: .semibold, design: .rounded))
                .frame(height: 28)
        }
        .accessibilityElement()
        .accessibilityLabel(notes.isEmpty ? "No notes playing" : "Playing \(notes.map { MIDINote.name($0.pitch, convention: convention) }.joined(separator: ", "))")
    }

    private func names(_ notes: [StaffNote]) -> AttributedString {
        var result = AttributedString(notes.isEmpty ? " " : "")
        for (index, note) in notes.enumerated() {
            if index > 0 { result += AttributedString("  ") }
            var name = AttributedString(MIDINote.name(note.pitch, convention: convention))
            name.foregroundColor = held.contains(note.pitch) ? .primary : .secondary
            result += name
        }
        return result
    }

    private func draw(_ notes: [StaffNote], in context: inout GraphicsContext, size: CGSize) {
        // Vertical budget in staff spaces: 10 above the treble staff (C8 needs 9 ledger lines),
        // 4 + 3 + 4 for the two staves and the gap, 7.5 below the bass staff (A0 needs 6).
        let s = min(size.height / 28.5, size.width / 24)
        let lineWidth = max(1, s / 12)
        let bottomLine: [StaffNote.Staff: CGFloat] = [.treble: 14 * s, .bass: 21 * s]
        let column = size.width / 2
        let headWidth = 1.25 * s

        var staffLines = Path()
        for y in bottomLine.values {
            for line in 0..<5 {
                staffLines.move(to: CGPoint(x: s, y: y - CGFloat(line) * s))
                staffLines.addLine(to: CGPoint(x: size.width - s, y: y - CGFloat(line) * s))
            }
        }
        context.stroke(staffLines, with: .color(.primary.opacity(0.6)), lineWidth: lineWidth)
        // Glyph boxes are not centred on the clef's reference line, hence the fudge offsets.
        context.draw(Text("𝄞").font(.system(size: 7.5 * s)).foregroundStyle(.primary),
                     at: CGPoint(x: 3.5 * s, y: bottomLine[.treble]! - 4 * s))
        context.draw(Text("𝄢").font(.system(size: 5.6 * s)).foregroundStyle(.primary),
                     at: CGPoint(x: 3.5 * s, y: bottomLine[.bass]! - 2.6 * s))

        for note in notes {
            let y = bottomLine[note.staff]! - CGFloat(note.position) * s / 2
            let x = column + (note.isShifted ? headWidth : 0)
            let color: Color = held.contains(note.pitch) ? .primary : .secondary

            var ledgers = Path()
            let above = (0..<note.ledgerLinesAbove).map { 10 + 2 * $0 }
            let below = (0..<note.ledgerLinesBelow).map { -2 - 2 * $0 }
            for position in above + below {
                let ly = bottomLine[note.staff]! - CGFloat(position) * s / 2
                ledgers.move(to: CGPoint(x: x - headWidth, y: ly))
                ledgers.addLine(to: CGPoint(x: x + headWidth, y: ly))
            }
            context.stroke(ledgers, with: .color(color), lineWidth: lineWidth)

            let head = Path(ellipseIn: CGRect(x: -headWidth / 2, y: -0.42 * s, width: headWidth, height: 0.84 * s))
                .applying(CGAffineTransform(translationX: x, y: y).rotated(by: -0.35))
            context.fill(head, with: .color(color))

            if let accidental = note.accidental {
                let isFlat = accidental == .flat
                let text = Text(isFlat ? "♭" : "♯").font(.system(size: 2.2 * s)).foregroundStyle(color)
                // A flat's bowl, not its stem, sits on the note's line.
                context.draw(text, at: CGPoint(x: column - headWidth * (1.2 + 0.9 * CGFloat(note.accidentalColumn)),
                                               y: y - (isFlat ? 0.35 * s : 0)))
            }
        }
    }
}

#Preview {
    StaffView(held: [48, 55, 64, 67, 71, 73], sustained: [36, 60, 62], convention: .middleC4)
        .frame(width: 600, height: 260)
        .padding()
        .preferredColorScheme(.dark)
}
