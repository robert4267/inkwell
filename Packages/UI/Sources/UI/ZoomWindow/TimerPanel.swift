import Accessibility
import AudioToolbox
import Observation
import SwiftUI

/// The time of one window. It goes on while the panel is closed.
@MainActor
@Observable
final class PageTimer {
    private(set) var clock = TimerClock()
    private(set) var hasEnded = false
    /// Counts endings, to set off the haptic and to open the panel.
    private(set) var endings = 0
    @ObservationIgnored private var wait: Task<Void, Never>?

    func change(_ change: (inout TimerClock) -> Void) {
        hasEnded = false
        change(&clock)
        wait?.cancel()
        wait = nil
        guard let end = clock.end else { return }
        // One wait for the exact moment. If it passes while the app is suspended, this
        // continues as soon as the app is back.
        wait = Task { [weak self] in
            try? await Task.sleep(until: end, clock: .continuous)
            guard !Task.isCancelled else { return }
            self?.finish()
        }
    }

    private func finish() {
        clock.pause(at: .now)
        hasEnded = true
        endings += 1
        // The iPad cannot vibrate, so the end needs a sound.
        AudioServicesPlayAlertSound(1005)
        AccessibilityNotification.Announcement("Time is up").post()
    }
}

/// Small countdown and stopwatch that floats over the page. Closing it lets the time go on.
struct TimerPanel: View {
    let model: EditorModel
    let onClose: () -> Void

    private var clock: TimerClock { model.timer.clock }
    private var hasEnded: Bool { model.timer.hasEnded }

    private static let presets = [1, 5, 10, 25, 45]

    var body: some View {
        VStack(spacing: 10) {
            header
            face
            if clock.mode == .countdown { presets.transition(.opacity) }
            buttons
        }
        .padding(12)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .frame(width: 264)
        .motion(Motion.standard, value: clock.mode)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .overlay {
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(hasEnded ? Color.red : Color.primary.opacity(0.12), lineWidth: hasEnded ? 3 : 1)
        }
        .shadow(color: .black.opacity(0.15), radius: 10, y: 3)
        .sensoryFeedback(.success, trigger: model.timer.endings)
    }

    private var header: some View {
        HStack(spacing: 4) {
            Picker("Mode", selection: Binding(get: { clock.mode }, set: { setMode($0) })) {
                Text("Timer").tag(TimerClock.Mode.countdown)
                Text("Stopwatch").tag(TimerClock.Mode.stopwatch)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .semibold))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Close timer"))
        }
    }

    private var face: some View {
        let clock = clock, hasEnded = hasEnded, endings = model.timer.endings
        // Redraws only while the time runs.
        return TimelineView(.animation(minimumInterval: 0.1, paused: !clock.isRunning)) { @Sendable _ in
            // A new text each time, or SwiftUI would see nothing to redraw.
            TimerFace(text: clock.text(at: .now), isCountdown: clock.mode == .countdown, hasEnded: hasEnded,
                      endings: endings)
        }
    }

    private var presets: some View {
        let timer = model.timer
        return HStack(spacing: 0) {
            ForEach(Self.presets, id: \.self) { @Sendable minutes in TimerPreset(timer: timer, minutes: minutes) }
        }
    }

    private var buttons: some View {
        HStack(spacing: 10) {
            Button(action: reset) {
                Text("Reset").frame(maxWidth: .infinity, minHeight: 32)
            }
            .buttonStyle(.bordered)
            .disabled(clock.isAtStart)
            Button(action: toggle) {
                Text(clock.isRunning ? "Pause" : "Start").frame(maxWidth: .infinity, minHeight: 32)
            }
            .buttonStyle(.borderedProminent)
        }
    }

    // MARK: Actions

    private func toggle() {
        model.timer.change { if $0.isRunning { $0.pause(at: .now) } else { $0.start(at: .now) } }
    }

    private func reset() { model.timer.change { $0.reset() } }
    private func setMode(_ mode: TimerClock.Mode) { model.timer.change { $0.setMode(mode) } }
}

private struct TimerFace: View {
    let text: String
    let isCountdown: Bool
    let hasEnded: Bool
    let endings: Int

    /// SwiftUI may make this view off the main thread.
    nonisolated init(text: String, isCountdown: Bool, hasEnded: Bool, endings: Int) {
        self.text = text
        self.isCountdown = isCountdown
        self.hasEnded = hasEnded
        self.endings = endings
    }

    var body: some View {
        HStack(spacing: 8) {
            if isCountdown {
                Image(systemName: hasEnded ? "bell.fill" : "bell")
                    .font(.system(size: 20))
                    .symbolEffect(.bounce, value: endings)
            }
            Text(text)
                .font(.system(size: 42, weight: .light).monospacedDigit())
                .minimumScaleFactor(0.6)
                .lineLimit(1)
                // The digits change on their own and must not blur into each other.
                .contentTransition(.identity)
        }
        .foregroundStyle(hasEnded ? Color.red : Color.primary)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(hasEnded ? Text("Time is up") : Text("Time"))
        .accessibilityValue(Text(text))
    }
}

private struct TimerPreset: View {
    let timer: PageTimer
    let minutes: Int

    nonisolated init(timer: PageTimer, minutes: Int) {
        self.timer = timer
        self.minutes = minutes
    }

    var body: some View {
        let isChosen = timer.clock.duration == .seconds(minutes * 60)
        Button { timer.change { $0.setDuration(.seconds(minutes * 60)) } } label: {
            Text("\(minutes)")
                .font(.system(size: 15, weight: isChosen ? .semibold : .regular))
                .frame(width: 36, height: 32)
                .background(isChosen ? Color.accentColor.opacity(0.18) : .clear, in: Capsule())
                .motion(Motion.quick, value: isChosen)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(minutes == 1 ? "1 minute" : "\(minutes) minutes"))
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}
