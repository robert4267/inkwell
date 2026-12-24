import SwiftUI

/// The app's few animation curves. Springs, so that a change of mind halfway continues from where things are.
@MainActor
enum Motion {
    /// Answers a tap: selected tiles, swatches, toggles.
    static let quick = Animation.snappy(duration: 0.22)
    /// Things that change size or content in place: option pills, menus beside a selection.
    static let standard = Animation.smooth(duration: 0.3)
    /// Large surfaces that slide: page panel, zoom window, ruler, timer.
    static let panel = Animation.spring(duration: 0.38, bounce: 0.1)
    /// Stands in for all of them when Reduce Motion is on.
    static let reduced = Animation.easeOut(duration: 0.15)

    /// Changes state with an animation that respects Reduce Motion.
    static func perform<Result>(_ animation: Animation, _ change: () throws -> Result) rethrows -> Result {
        try withAnimation(UIAccessibility.isReduceMotionEnabled ? reduced : animation, change)
    }
}

extension View {
    /// Animates changes of `value`, gently when Reduce Motion is on.
    func motion<Value: Equatable>(_ animation: Animation, value: Value) -> some View {
        modifier(MotionModifier(animation: animation, value: value))
    }

    /// Slides in from `edge`, or only fades when Reduce Motion is on.
    func slides(from edge: Edge) -> some View {
        modifier(SlideModifier(edge: edge))
    }
}

private struct MotionModifier<Value: Equatable>: ViewModifier {
    let animation: Animation
    let value: Value
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.animation(reduceMotion ? Motion.reduced : animation, value: value)
    }
}

private struct SlideModifier: ViewModifier {
    let edge: Edge
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.transition(reduceMotion ? .opacity : .move(edge: edge).combined(with: .opacity))
    }
}
