import SwiftUI

/// Where a held card is, and which slot it would drop into. Plain numbers, so it can be tested.
struct CardDrag: Equatable {
    let id: UUID
    let source: Int
    /// Each card's height, top to bottom, as the stack stood when the card was lifted.
    let heights: [CGFloat]
    var spacing: CGFloat = 0
    private(set) var offset: CGFloat = 0
    private(set) var target: Int

    init(id: UUID, source: Int, heights: [CGFloat], spacing: CGFloat = 0) {
        self.id = id
        self.source = source
        self.heights = heights
        self.spacing = spacing
        target = source
    }

    private func top(_ index: Int) -> CGFloat { heights[..<index].reduce(0) { $0 + $1 + spacing } }

    /// Follows the finger, stopping just past either end of the stack.
    mutating func follow(_ distance: CGFloat) {
        let slack: CGFloat = 24
        offset = min(max(distance, -top(source) - slack), top(heights.count - 1) + (heights.last ?? 0) - top(source) - heights[source] + slack)
    }

    /// A card gives way once the held card's leading edge passes its middle. A few points of give
    /// keep a trembling finger from swapping back and forth.
    var nextTarget: Int {
        let give: CGFloat = 4
        let raw = slot(at: offset)
        if raw > target { return max(target, slot(at: offset - give)) }
        if raw < target { return min(target, slot(at: offset + give)) }
        return target
    }
    mutating func moveToNextTarget() { target = nextTarget }

    private func slot(at offset: CGFloat) -> Int {
        let start = top(source) + offset, end = start + heights[source]
        let below = heights.indices.filter { $0 > source && end > top($0) + heights[$0] / 2 }.count
        let above = heights.indices.filter { $0 < source && start < top($0) + heights[$0] / 2 }.count
        return source + below - above
    }

    /// The slot a card occupies right now.
    func slot(of index: Int) -> Int {
        if index == source { return target }
        if index > source, index <= target { return index - 1 }
        if index < source, index >= target { return index + 1 }
        return index
    }

    /// How far a card sits from where it started.
    func shift(of index: Int) -> CGFloat {
        index == source ? offset : CGFloat(slot(of: index) - index) * (heights[source] + spacing)
    }
}

enum CardHold { case lifted, moved, dropped, cancelled }

extension View {
    /// Lifts a card and drags it: hold first on iPhone, where moving early scrolls. On the Mac, just drag.
    func dragsCards(canLift: @escaping (CGFloat) -> Bool, onChange: @escaping (CardHold, CGFloat) -> Void) -> some View {
        #if os(macOS)
        modifier(PointerDrag(canLift: canLift, onChange: onChange))
        #else
        gesture(HoldAndDrag(canLift: canLift, onChange: onChange))
        #endif
    }
}

#if os(macOS)
private struct PointerDrag: ViewModifier {
    let canLift: (CGFloat) -> Bool
    let onChange: (CardHold, CGFloat) -> Void
    @State private var isLifted = false

    func body(content: Content) -> some View {
        content.highPriorityGesture(DragGesture(minimumDistance: 6).onChanged { drag in
            if !isLifted {
                guard canLift(drag.startLocation.y) else { return }
                isLifted = true
                onChange(.lifted, drag.startLocation.y)
            }
            onChange(.moved, drag.location.y)
        }.onEnded { drag in
            guard isLifted else { return }
            isLifted = false
            onChange(.dropped, drag.location.y)
        })
    }
}
#else
/// Hold, then drag. A UIKit recognizer, because it settles the contest with scrolling: moving early scrolls,
/// and once a card is lifted, neither the scroll view nor the card's own button gets the touch.
struct HoldAndDrag: UIGestureRecognizerRepresentable {
    /// Whether there is a card to lift at this height.
    let canLift: (CGFloat) -> Bool
    let onChange: (CardHold, CGFloat) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        let converter: CoordinateSpaceConverter
        var canLift: (CGFloat) -> Bool = { _ in false }
        init(converter: CoordinateSpaceConverter) { self.converter = converter }
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool { canLift(converter.localLocation.y) }

        /// A card is a button, and it takes the touch first. The hold may start alongside it, but never alongside scrolling.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            guard !(other is UIPanGestureRecognizer) else { return false }
            if other.view === recognizer.view { pressed.add(other) }
            return true
        }

        private let pressed = NSHashTable<UIGestureRecognizer>.weakObjects()
        /// Lifting a card lets go of its button, so dropping it isn't also a tap.
        func releaseButtons() {
            for recognizer in pressed.allObjects {
                recognizer.isEnabled = false
                recognizer.isEnabled = true
            }
            pressed.removeAllObjects()
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator(converter: converter) }

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let recognizer = UILongPressGestureRecognizer()
        recognizer.minimumPressDuration = 0.3
        recognizer.delegate = context.coordinator
        context.coordinator.canLift = canLift
        return recognizer
    }

    func updateUIGestureRecognizer(_ recognizer: UILongPressGestureRecognizer, context: Context) { context.coordinator.canLift = canLift }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        let y = context.converter.localLocation.y
        switch recognizer.state {
        case .began:
            context.coordinator.releaseButtons()
            onChange(.lifted, y)
        case .changed: onChange(.moved, y)
        case .ended: onChange(.dropped, y)
        case .cancelled, .failed: onChange(.cancelled, y)
        default: break
        }
    }
}
#endif
