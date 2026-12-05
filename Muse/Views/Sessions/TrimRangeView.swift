import SwiftUI

/// The whole session as a strip, with a yellow handle at each end of the part to keep.
/// Drag the handles to trim; the kept part stays clear and what will be cut is grayed out.
/// A thin line marks the playhead, and tapping the strip moves the playhead there.
struct TrimRangeView: View {
    let notes: [TimedNote]
    let duration: TimeInterval
    let playhead: TimeInterval
    @Binding var start: TimeInterval
    @Binding var end: TimeInterval
    /// Moves the playhead: called when a handle is let go (to that cut) or the strip is tapped.
    var onSeek: (TimeInterval) -> Void = { _ in }

    static let minimumLength: TimeInterval = 0.1
    private let handleWidth: CGFloat = 16
    private let hitWidth: CGFloat = 44
    private let height: CGFloat = 60

    /// Where a drag began and where its handle was then.
    private struct DragStart { var location: CGPoint; var time: TimeInterval }
    /// One per handle, so dragging both at once works. Matched on the touch's start location, so
    /// a drag SwiftUI cancelled (no `onEnded`) doesn't carry into the next one.
    @State private var startDrag: DragStart?
    @State private var endDrag: DragStart?

    var body: some View {
        GeometryReader { geo in
            let scale = Scale(inset: handleWidth,
                              width: max(geo.size.width - handleWidth * 2, 1),
                              duration: max(duration, 0.01))
            ZStack(alignment: .topLeading) {
                overview
                    .frame(width: scale.width, height: height)
                    .background(Color(.secondarySystemBackground))
                    .contentShape(Rectangle())
                    .onTapGesture(coordinateSpace: .named("trimStrip")) { location in
                        onSeek(scale.time(at: location.x))
                    }
                    .offset(x: scale.inset)

                // What will be cut is grayed out on both sides; what is kept stays clear, framed in yellow.
                Group {
                    Rectangle()
                        .fill(Color.black.opacity(0.55))
                        .frame(width: max(0, scale.x(start) - scale.inset), height: height)
                        .offset(x: scale.inset)
                    Rectangle()
                        .fill(Color.black.opacity(0.55))
                        .frame(width: max(0, scale.inset + scale.width - scale.x(end)), height: height)
                        .offset(x: scale.x(end))
                    Rectangle()
                        .strokeBorder(Color.yellow, lineWidth: 3)
                        .frame(width: max(0, scale.x(end) - scale.x(start)), height: height)
                        .offset(x: scale.x(start))
                    Rectangle()
                        .fill(Color.white)
                        .shadow(color: .black.opacity(0.6), radius: 1)
                        .frame(width: 2, height: height + 8)
                        .offset(x: scale.x(min(max(playhead, 0), duration)) - 1, y: -4)
                }
                .allowsHitTesting(false)

                handle(.leading, time: $start, scale: scale)
                    .offset(x: scale.x(start) - handleWidth / 2 - hitWidth / 2)
                handle(.trailing, time: $end, scale: scale)
                    .offset(x: scale.x(end) + handleWidth / 2 - hitWidth / 2)
            }
            .frame(width: geo.size.width, height: height, alignment: .topLeading)
            .coordinateSpace(.named("trimStrip"))
        }
        .frame(height: height)
        .padding(.vertical, 4)
    }

    /// Every note as a short bar, pitch upward, so you can see where the playing is.
    private var overview: some View {
        Canvas { context, size in
            guard let low = notes.map(\.pitch).min(), let high = notes.map(\.pitch).max() else { return }
            let rows = CGFloat(Int(high) - Int(low) + 1)
            let rowHeight = max(2, (size.height - 8) / rows)
            let total = max(duration, 0.01)
            for note in notes {
                let x0 = CGFloat(note.onset / total) * size.width
                let x1 = CGFloat((note.release ?? duration) / total) * size.width
                let row = CGFloat(Int(high) - Int(note.pitch))
                let y = 4 + row * (size.height - 8 - rowHeight) / max(rows - 1, 1)
                let rect = CGRect(x: x0, y: y, width: max(x1 - x0, 1.5), height: rowHeight)
                context.fill(Path(rect), with: .color(Color.accentColor.opacity(0.8)))
            }
        }
    }

    private func handle(_ edge: HorizontalEdge, time: Binding<TimeInterval>, scale: Scale) -> some View {
        let isStart = edge == .leading
        let radius: CGFloat = 6
        return ZStack {
            UnevenRoundedRectangle(topLeadingRadius: isStart ? radius : 0,
                                   bottomLeadingRadius: isStart ? radius : 0,
                                   bottomTrailingRadius: isStart ? 0 : radius,
                                   topTrailingRadius: isStart ? 0 : radius)
                .fill(Color.yellow)
                .frame(width: handleWidth, height: height)
            Image(systemName: isStart ? "chevron.compact.left" : "chevron.compact.right")
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(Color.black.opacity(0.7))
        }
        .frame(width: hitWidth, height: height)
        .contentShape(Rectangle())
        .gesture(
            // Global space: the handle moves under the finger, so its own space would drift.
            DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .onChanged { value in
                    var drag = isStart ? startDrag : endDrag
                    if drag?.location != value.startLocation {
                        drag = DragStart(location: value.startLocation, time: time.wrappedValue)
                        if isStart { startDrag = drag } else { endDrag = drag }
                    }
                    let origin = drag?.time ?? time.wrappedValue
                    set(isStart, to: origin + Double(value.translation.width / scale.width) * scale.duration)
                }
                .onEnded { _ in
                    if isStart { startDrag = nil } else { endDrag = nil }
                    onSeek(isStart ? start : end)
                }
        )
        .accessibilityElement()
        .accessibilityLabel(isStart ? "Trim start" : "Trim end")
        .accessibilityValue(time.wrappedValue.clockString)
        .accessibilityAdjustableAction { direction in
            let step: TimeInterval = direction == .increment ? 1 : -1
            set(isStart, to: time.wrappedValue + step)
        }
    }

    /// Moves one cut, keeping it inside the session and at least `minimumLength` from the other.
    private func set(_ isStart: Bool, to proposed: TimeInterval) {
        if isStart {
            start = max(0, min(proposed, end - Self.minimumLength))
        } else {
            end = min(duration, max(proposed, start + Self.minimumLength))
        }
    }

    /// Maps session time to x in the strip, which is inset by a handle width on each side.
    private struct Scale {
        var inset: CGFloat
        var width: CGFloat
        var duration: TimeInterval

        func x(_ time: TimeInterval) -> CGFloat { inset + CGFloat(time / duration) * width }
        func time(at x: CGFloat) -> TimeInterval {
            min(max(Double((x - inset) / width) * duration, 0), duration)
        }
    }
}
