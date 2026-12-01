import SwiftUI

/// A grand staff that scrolls left as `position` advances. Every note of the session stays on
/// it: past notes dimmed, sounding notes bright, upcoming notes to the right of the playhead.
/// Each note has a bar for how long the key was held, its name in a stack under the staff, and the chord name below that.
struct ScrollingStaffView: View {
    var notes: [TimedNote]
    var position: TimeInterval
    var convention: OctaveConvention
    /// Horizontal scale.
    var pointsPerSecond: CGFloat = 110

    var body: some View {
        let chords = StaffTimeline.chords(notes)
        Canvas { context, size in
            draw(chords, in: &context, size: size)
        }
        .accessibilityElement()
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        let sounding = notes.filter { $0.isSounding(at: position) }.map { MIDINote.name($0.pitch, convention: convention) }
        return sounding.isEmpty ? "No notes playing" : "Playing \(sounding.joined(separator: ", "))"
    }

    private func draw(_ chords: [[TimedNote]], in context: inout GraphicsContext, size: CGSize) {
        // Vertical budget in staff spaces: 10 above treble, 11 for staves and gap, 7.5 below
        // bass, then 6 rows of note names and one for the chord name.
        let nameRows: CGFloat = 6
        let s = size.height / (28.5 + (nameRows + 1) * 1.7)
        let lineWidth = max(1, s / 12)
        let bottomLine: [StaffNote.Staff: CGFloat] = [.treble: 14 * s, .bass: 21 * s]
        let headWidth = 1.25 * s
        let clefWidth = 7 * s
        let playheadX = clefWidth + (size.width - clefWidth) * 0.3
        let nameFont = Font.system(size: 1.5 * s, weight: .regular, design: .rounded)
        let chordFont = Font.system(size: 1.5 * s, weight: .semibold, design: .rounded)

        var staffLines = Path()
        for y in bottomLine.values {
            for line in 0..<5 {
                staffLines.move(to: CGPoint(x: s, y: y - CGFloat(line) * s))
                staffLines.addLine(to: CGPoint(x: size.width - s, y: y - CGFloat(line) * s))
            }
        }
        context.stroke(staffLines, with: .color(.primary.opacity(0.6)), lineWidth: lineWidth)

        // Notes, clipped so they scroll under the clefs rather than over them.
        var notesLayer = context
        notesLayer.clip(to: Path(CGRect(x: clefWidth, y: 0, width: size.width - clefWidth, height: size.height)))
        let visible = (clefWidth - playheadX) / pointsPerSecond ... (size.width - playheadX) / pointsPerSecond
        for chord in chords {
            let onset = chord[0].onset
            let x = playheadX + CGFloat(onset - position) * pointsPerSecond
            let lastRelease = chord.map { $0.release ?? .infinity }.max() ?? onset
            guard onset - position <= visible.upperBound,
                  (lastRelease - position) * 1 >= visible.lowerBound else { continue }

            let layout = StaffLayout.chord(chord.map(\.pitch))
            let byPitch = Dictionary(chord.map { ($0.pitch, $0) }, uniquingKeysWith: { a, _ in a })
            for note in layout {
                guard let timed = byPitch[note.pitch] else { continue }
                let y = bottomLine[note.staff]! - CGFloat(note.position) * s / 2
                let hx = x + (note.isShifted ? headWidth : 0)
                let sounding = timed.isSounding(at: position)
                let color: Color = sounding ? .primary : (timed.onset < position ? .secondary : .primary.opacity(0.75))

                if let release = timed.release ?? Optional(position + visible.upperBound) {
                    let endX = playheadX + CGFloat(release - position) * pointsPerSecond
                    if endX > hx + headWidth / 2 {
                        var bar = Path()
                        bar.move(to: CGPoint(x: hx + headWidth / 2, y: y))
                        bar.addLine(to: CGPoint(x: endX, y: y))
                        notesLayer.stroke(bar, with: .color(color.opacity(0.5)), lineWidth: max(1.5, s / 5))
                    }
                }

                var ledgers = Path()
                let above = (0..<note.ledgerLinesAbove).map { 10 + 2 * $0 }
                let below = (0..<note.ledgerLinesBelow).map { -2 - 2 * $0 }
                for p in above + below {
                    let ly = bottomLine[note.staff]! - CGFloat(p) * s / 2
                    ledgers.move(to: CGPoint(x: hx - headWidth, y: ly))
                    ledgers.addLine(to: CGPoint(x: hx + headWidth, y: ly))
                }
                notesLayer.stroke(ledgers, with: .color(color), lineWidth: lineWidth)

                let head = Path(ellipseIn: CGRect(x: -headWidth / 2, y: -0.42 * s, width: headWidth, height: 0.84 * s))
                    .applying(CGAffineTransform(translationX: hx, y: y).rotated(by: -0.35))
                notesLayer.fill(head, with: .color(color))

                if let accidental = note.accidental {
                    let isFlat = accidental == .flat
                    let text = Text(isFlat ? "♭" : "♯").font(.system(size: 2.2 * s)).foregroundStyle(color)
                    notesLayer.draw(text, at: CGPoint(x: x - headWidth * (1.2 + 0.9 * CGFloat(note.accidentalColumn)),
                                                      y: y - (isFlat ? 0.35 * s : 0)))
                }
            }

            // Names under the staff, highest pitch on top, one column per chord.
            for (row, note) in layout.reversed().prefix(Int(nameRows)).enumerated() {
                let sounding = byPitch[note.pitch]?.isSounding(at: position) ?? false
                let text = Text(MIDINote.name(note.pitch, convention: convention)).font(nameFont)
                    .foregroundStyle(sounding ? Color.primary : Color.secondary)
                notesLayer.draw(text, at: CGPoint(x: x, y: 28.5 * s + (CGFloat(row) + 0.5) * 1.7 * s))
            }
            // Chord name from everything sounding once the whole strike has landed, so rolled
            // chords and notes added over a held bass still get named.
            let landed = chord.map(\.onset).max() ?? onset
            let sounding = notes.lazy.filter { $0.onset <= landed && ($0.release ?? .infinity) > landed }.map(\.pitch)
            if let chord = ChordNamer.name(for: sounding) {
                notesLayer.draw(Text(chord).font(chordFont).foregroundStyle(Color.primary),
                                at: CGPoint(x: x, y: 28.5 * s + (nameRows + 0.5) * 1.7 * s))
            }
        }

        // Clefs and playhead on top.
        context.draw(Text("𝄞").font(.system(size: 7.5 * s)).foregroundStyle(.primary),
                     at: CGPoint(x: 3.5 * s, y: bottomLine[.treble]! - 4 * s))
        context.draw(Text("𝄢").font(.system(size: 5.6 * s)).foregroundStyle(.primary),
                     at: CGPoint(x: 3.5 * s, y: bottomLine[.bass]! - 2.6 * s))
        var playhead = Path()
        playhead.move(to: CGPoint(x: playheadX, y: 4 * s))
        playhead.addLine(to: CGPoint(x: playheadX, y: 28.5 * s))
        context.stroke(playhead, with: .color(.accentColor), lineWidth: max(1.5, s / 6))
    }
}

#Preview {
    let events: [RecordedMIDIEvent] = [
        .init(time: 0.0, sourceID: 1, channel: 0, message: .noteOn(note: 48, velocity: 90)),
        .init(time: 0.0, sourceID: 1, channel: 0, message: .noteOn(note: 64, velocity: 90)),
        .init(time: 0.02, sourceID: 1, channel: 0, message: .noteOn(note: 67, velocity: 90)),
        .init(time: 0.9, sourceID: 1, channel: 0, message: .noteOff(note: 64, velocity: 0)),
        .init(time: 1.0, sourceID: 1, channel: 0, message: .noteOn(note: 66, velocity: 90)),
        .init(time: 1.5, sourceID: 1, channel: 0, message: .noteOff(note: 48, velocity: 0)),
        .init(time: 2.0, sourceID: 1, channel: 0, message: .noteOn(note: 36, velocity: 90)),
        .init(time: 2.0, sourceID: 1, channel: 0, message: .noteOn(note: 70, velocity: 90)),
        .init(time: 2.5, sourceID: 1, channel: 0, message: .noteOff(note: 70, velocity: 0)),
        .init(time: 3.0, sourceID: 1, channel: 0, message: .noteOn(note: 108, velocity: 90)),
    ]
    return ScrollingStaffView(notes: StaffTimeline.notes(from: events), position: 1.2, convention: .middleC4)
        .frame(width: 700, height: 320)
        .padding()
        .preferredColorScheme(.dark)
}
