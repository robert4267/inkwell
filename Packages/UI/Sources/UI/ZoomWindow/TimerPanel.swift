import Accessibility
import AudioToolbox
import SwiftUI

/// Small countdown and stopwatch that floats over the page. Closing it stops the time.
struct TimerPanel: View {
    let model: EditorModel
    let onClose: () -> Void

    @State private var clock = TimerClock()
    @State private var hasEnded = false
    /// Counts endings, to set off the haptic and the bell.
    @State private var endings = 0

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
        .sensoryFeedback(.success, trigger: endings)
        .task(id: clock) { await waitForEnd() }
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
        // Redraws only while the time runs.
        TimelineView(.animation(minimumInterval: 0.1, paused: !clock.isRunning)) { _ in
            HStack(spacing: 8) {
                if clock.mode == .countdown {
                    Image(systemName: hasEnded ? "bell.fill" : "bell")
                        .font(.system(size: 20))
                        .symbolEffect(.bounce, value: endings)
                }
                Text(clock.text(at: .now))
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
            .accessibilityValue(Text(clock.text(at: .now)))
        }
    }

    private var presets: some View {
        HStack(spacing: 0) {
            ForEach(Self.presets, id: \.self) { minutes in
                let isChosen = clock.duration == .seconds(minutes * 60)
                Button { setMinutes(minutes) } label: {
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
        hasEnded = false
        if clock.isRunning { clock.pause(at: .now) } else { clock.start(at: .now) }
    }

    private func reset() {
        hasEnded = false
        clock.reset()
    }

    private func setMode(_ mode: TimerClock.Mode) {
        hasEnded = false
        clock.setMode(mode)
    }

    private func setMinutes(_ minutes: Int) {
        hasEnded = false
        clock.setDuration(.seconds(minutes * 60))
    }

    /// One wait for the exact moment. If it passes while the app is suspended, this
    /// continues as soon as the app is back.
    private func waitForEnd() async {
        guard let end = clock.end else { return }
        try? await Task.sleep(until: end, clock: .continuous)
        guard !Task.isCancelled else { return }
        clock.pause(at: .now)
        hasEnded = true
        endings += 1
        // The iPad cannot vibrate, so the end needs a sound.
        AudioServicesPlayAlertSound(1005)
        AccessibilityNotification.Announcement("Time is up").post()
    }
}
