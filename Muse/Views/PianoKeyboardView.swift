import SwiftUI

/// A compact 88-key keyboard that highlights held and pedal-sustained notes.
///
/// Drawn with `Canvas` (one view instead of 88) so redraws stay cheap during fast playing.
/// When `onPress`/`onRelease` are set, you can drag across it to play simulated notes.
struct PianoKeyboardView: View {
    var held: Set<UInt8>
    var sustained: Set<UInt8>
    var convention: OctaveConvention
    var range: ClosedRange<UInt8> = MIDINote.pianoRange
    var onPress: ((UInt8) -> Void)?
    var onRelease: ((UInt8) -> Void)?

    @State private var touchedNote: UInt8?

    var body: some View {
        GeometryReader { proxy in
            let layout = KeyboardLayout(range: range, size: proxy.size)
            Canvas { context, _ in
                draw(layout, in: &context)
            }
            .contentShape(Rectangle())
            .gesture(touchGesture(layout), including: onPress == nil ? .none : .all)
        }
        .accessibilityElement()
        .accessibilityLabel("Keyboard")
        .accessibilityValue(held.sorted().map { MIDINote.name($0, convention: convention) }.joined(separator: ", "))
    }

    private func draw(_ layout: KeyboardLayout, in context: inout GraphicsContext) {
        let accent = Color.accentColor

        for note in layout.whiteNotes {
            let rect = layout.rect(for: note).insetBy(dx: 0.5, dy: 0)
            let path = Path(roundedRect: rect, cornerRadii: .init(bottomLeading: 4, bottomTrailing: 4))
            let fill: Color = held.contains(note) ? accent
                : sustained.contains(note) ? accent.opacity(0.45)
                : Color(white: 0.86)
            context.fill(path, with: .color(fill))

            if MIDINote.pitchClass(note) == 0 {
                let label = Text(MIDINote.name(note, convention: convention))
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(Color(white: 0.35))
                context.draw(label, at: CGPoint(x: rect.midX, y: rect.maxY - 9))
            }
        }

        for note in layout.blackNotes {
            let rect = layout.rect(for: note)
            let path = Path(roundedRect: rect, cornerRadii: .init(bottomLeading: 3, bottomTrailing: 3))
            let fill: Color = held.contains(note) ? accent
                : sustained.contains(note) ? accent.opacity(0.6)
                : Color(white: 0.12)
            context.fill(path, with: .color(fill))
        }
    }

    private func touchGesture(_ layout: KeyboardLayout) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let note = layout.note(at: value.location)
                guard note != touchedNote else { return }
                if let previous = touchedNote { onRelease?(previous) }
                if let note { onPress?(note) }
                touchedNote = note
            }
            .onEnded { _ in
                if let previous = touchedNote { onRelease?(previous) }
                touchedNote = nil
            }
    }
}

/// Key geometry for a given note range and size. Black keys sit centred on the boundary
/// between their neighbouring white keys.
private struct KeyboardLayout {
    let whiteNotes: [UInt8]
    let blackNotes: [UInt8]
    let size: CGSize
    private let whiteIndex: [UInt8: Int]
    private let whiteWidth: CGFloat

    init(range: ClosedRange<UInt8>, size: CGSize) {
        let notes = Array(range)
        whiteNotes = notes.filter { !MIDINote.isBlackKey($0) }
        blackNotes = notes.filter { MIDINote.isBlackKey($0) }
        self.size = size
        whiteIndex = Dictionary(uniqueKeysWithValues: whiteNotes.enumerated().map { ($1, $0) })
        whiteWidth = size.width / CGFloat(max(whiteNotes.count, 1))
    }

    func rect(for note: UInt8) -> CGRect {
        if let index = whiteIndex[note] {
            return CGRect(x: CGFloat(index) * whiteWidth, y: 0, width: whiteWidth, height: size.height)
        }
        // Black key: centred on the right edge of the white key below it.
        let below = whiteIndex[note - 1] ?? 0
        let width = whiteWidth * 0.62
        let centerX = CGFloat(below + 1) * whiteWidth
        return CGRect(x: centerX - width / 2, y: 0, width: width, height: size.height * 0.62)
    }

    func note(at point: CGPoint) -> UInt8? {
        guard point.y >= 0, point.y <= size.height else { return nil }
        // Black keys are on top, so test them first.
        if let black = blackNotes.first(where: { rect(for: $0).contains(point) }) {
            return black
        }
        let index = Int(point.x / whiteWidth)
        return whiteNotes.indices.contains(index) ? whiteNotes[index] : nil
    }
}

#Preview {
    PianoKeyboardView(held: [60, 64, 67], sustained: [48], convention: .middleC4)
        .frame(height: 120)
        .padding()
        .preferredColorScheme(.dark)
}
