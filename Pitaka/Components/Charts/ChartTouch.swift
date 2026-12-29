import SwiftUI

extension View {
    /// Reports where a chart is being read: one place, or two to compare. Empty when nobody is reading it.
    func readsChart(_ onChange: @escaping ([CGFloat]) -> Void) -> some View {
        #if os(macOS)
        modifier(ChartPointer(onChange: onChange))
        #else
        gesture(ChartTouch(onChange: onChange))
        #endif
    }
}

#if os(macOS)
/// Point to read a price, drag to compare two dates.
private struct ChartPointer: ViewModifier {
    let onChange: ([CGFloat]) -> Void
    @State private var isDragging = false

    func body(content: Content) -> some View {
        content
            .onContinuousHover { phase in
                guard !isDragging else { return }
                if case let .active(place) = phase { onChange([place.x]) } else { onChange([]) }
            }
            .gesture(DragGesture(minimumDistance: 3).onChanged { drag in
                isDragging = true
                onChange([drag.startLocation.x, drag.location.x])
            }.onEnded { drag in
                isDragging = false
                onChange([drag.location.x])
            })
    }
}
#else
import UIKit

/// One finger to read a chart, two to compare. A UIKit recognizer, because it can settle the contest with
/// scrolling: moving up or down scrolls the page; moving sideways, resting, or a second finger belongs to the chart.
struct ChartTouch: UIGestureRecognizerRepresentable {
    /// Where each finger is, left to right not guaranteed. Empty when the last one lifts.
    let onChange: ([CGFloat]) -> Void

    func makeUIGestureRecognizer(context: Context) -> Recognizer { Recognizer() }

    func handleUIGestureRecognizerAction(_ recognizer: Recognizer, context: Context) {
        switch recognizer.state {
        case .began, .changed:
            // The converter only gives the middle of all fingers, so each one is placed by its distance from that.
            let middle = recognizer.location(in: recognizer.view).x, local = context.converter.localLocation.x
            onChange(recognizer.fingers.map { local + $0.location(in: recognizer.view).x - middle })
        case .ended, .cancelled, .failed: onChange([])
        default: break
        }
    }

    final class Recognizer: UIGestureRecognizer {
        private(set) var fingers: [UITouch] = []
        private var start = CGPoint.zero
        private var rest: Task<Void, Never>?

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            for touch in touches {
                if fingers.count < 2 { fingers.append(touch) } else { ignore(touch, for: event) }
            }
            if fingers.count == 2 { advance() } else if state == .possible {
                start = fingers[0].location(in: view)
                rest = Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(140))
                    guard !Task.isCancelled, let self, self.state == .possible, !self.fingers.isEmpty else { return }
                    self.state = .began
                }
            }
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
            guard state == .possible, let finger = fingers.first else { return advance() }
            let place = finger.location(in: view), across = abs(place.x - start.x), down = abs(place.y - start.y)
            if down > 8, down > across { state = .failed } else if across > 5 { advance() }
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
            fingers.removeAll(where: touches.contains)
            guard fingers.isEmpty else { return advance() }
            state = state == .possible ? .failed : .ended
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { state = state == .possible ? .failed : .cancelled }

        override func reset() {
            rest?.cancel()
            fingers = []
        }

        private func advance() { state = state == .possible ? .began : .changed }
    }
}
#endif
