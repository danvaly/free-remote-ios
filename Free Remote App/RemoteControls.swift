import SwiftUI
import UIKit

/// How strongly the phone taps on a button press.
enum HapticStrength: String, CaseIterable, Identifiable {
    case soft = "Soft"
    case medium = "Medium"
    case strong = "Strong"

    var id: String { rawValue }

    fileprivate var style: UIImpactFeedbackGenerator.FeedbackStyle {
        switch self {
        case .soft: .soft
        case .medium: .medium
        case .strong: .rigid
        }
    }
}

/// Haptic feedback for every button press. Both settings live in UserDefaults so the Settings
/// screen (via @AppStorage) and every button agree without passing values around.
enum Haptics {
    static let enabledKey = "hapticsEnabled"
    static let strengthKey = "hapticsStrength"

    private static var generators: [HapticStrength: UIImpactFeedbackGenerator] = [:]

    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
    }

    static var strength: HapticStrength {
        UserDefaults.standard.string(forKey: strengthKey).flatMap(HapticStrength.init) ?? .medium
    }

    static func tap() {
        guard isEnabled else { return }
        play(strength)
    }

    /// Plays a tap at a specific strength, used for the preview in Settings.
    static func play(_ strength: HapticStrength) {
        let generator = generators[strength] ?? UIImpactFeedbackGenerator(style: strength.style)
        generators[strength] = generator
        generator.impactOccurred()
        generator.prepare() // keeps the Taptic Engine warm so the next tap has no delay
    }
}

/// Which control the main page shows for moving around the TV's menus.
enum ControlStyle: String, CaseIterable, Identifiable {
    case touchpad = "Touchpad"
    case dpad = "D-Pad"

    var id: String { rawValue }
}

/// Gives buttons a slight shrink and dim while pressed.
struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.93 : 1)
            .opacity(configuration.isPressed ? 0.75 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

// MARK: - Navigation controls

/// Large touch surface: swipe (and keep swiping) to move, tap to select.
struct TrackpadView: View {
    let model: RemoteViewModel

    @State private var origin: CGSize = .zero
    @State private var stepped = false
    private let stepDistance: CGFloat = 44

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 36).fill(Theme.control)
            // Faint arrows hint that the surface responds to swipes in every direction.
            VStack {
                Image(systemName: "chevron.up")
                Spacer()
                Image(systemName: "chevron.down")
            }
            .padding(.vertical, 22)
            HStack {
                Image(systemName: "chevron.left")
                Spacer()
                Image(systemName: "chevron.right")
            }
            .padding(.horizontal, 22)
            Circle().stroke(Color.white.opacity(0.1), lineWidth: 2).frame(width: 96, height: 96)
            statusOverlay
        }
        .font(.body.weight(.semibold))
        .foregroundStyle(.white.opacity(0.28))
        .contentShape(RoundedRectangle(cornerRadius: 36))
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    // Every `stepDistance` of travel sends another arrow press, so long swipes scroll lists quickly.
                    let dx = value.translation.width - origin.width
                    let dy = value.translation.height - origin.height
                    guard max(abs(dx), abs(dy)) >= stepDistance else { return }
                    stepped = true
                    Haptics.tap()
                    if abs(dx) > abs(dy) {
                        model.press(dx > 0 ? .right : .left)
                    } else {
                        model.press(dy > 0 ? .down : .up)
                    }
                    origin = value.translation
                }
                .onEnded { value in
                    let moved = max(abs(value.translation.width), abs(value.translation.height))
                    if !stepped, moved < 12 {
                        Haptics.tap()
                        model.press(.select)
                    }
                    origin = .zero
                    stepped = false
                }
        )
        .accessibilityElement()
        .accessibilityLabel("Directional pad")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: "Up") { model.press(.up) }
        .accessibilityAction(named: "Down") { model.press(.down) }
        .accessibilityAction(named: "Left") { model.press(.left) }
        .accessibilityAction(named: "Right") { model.press(.right) }
        .accessibilityAction(named: "Select") { model.press(.select) }
    }

    @ViewBuilder
    private var statusOverlay: some View {
        switch model.state {
        case .connected:
            EmptyView()
        case .connecting:
            ProgressView().tint(.white)
        case .failed(let message):
            VStack(spacing: 14) {
                Text(message).multilineTextAlignment(.center)
                Button("Try again") { model.retry() }.buttonStyle(.borderedProminent)
            }
            .padding(24)
            .foregroundStyle(.white)
        case .disconnected:
            Text(model.selectedDevice == nil ? "Choose your TV at the top" : "Not connected")
                .foregroundStyle(Theme.controlMuted)
        }
    }
}

/// Classic circular D-Pad: four arrows around a Select button. Holding an arrow repeats it.
struct DPadView: View {
    let model: RemoteViewModel

    var body: some View {
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height)
            let reach = side * 0.37 // distance from the centre to each arrow

            ZStack {
                Circle().fill(Theme.control)
                arrow("chevron.up", label: "Up", key: .up).offset(y: -reach)
                arrow("chevron.down", label: "Down", key: .down).offset(y: reach)
                arrow("chevron.left", label: "Left", key: .left).offset(x: -reach)
                arrow("chevron.right", label: "Right", key: .right).offset(x: reach)

                Button {
                    Haptics.tap()
                    model.press(.select)
                } label: {
                    Text("Select")
                        .font(.title3.weight(.medium))
                        .foregroundStyle(.white)
                        .frame(width: side * 0.42, height: side * 0.42)
                        .background(Circle().stroke(Color.white.opacity(0.12), lineWidth: 1.5))
                        .contentShape(Circle())
                }
                .buttonStyle(PressableStyle())
                .accessibilityLabel("Select")
            }
            .frame(width: side, height: side)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func arrow(_ symbol: String, label: String, key: RemoteKey) -> some View {
        HoldRepeatButton(action: { model.press(key) }) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(.white.opacity(0.85))
                .frame(width: 64, height: 64)
        }
        .accessibilityLabel(label)
    }
}

// MARK: - Buttons

struct CircleButton: View {
    let symbol: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(.white)
                .frame(width: 62, height: 62)
                .background(Theme.control, in: Circle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel(label)
    }
}

/// Small rounded button used for keyboard, media and info keys.
struct PillButton: View {
    let symbol: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Image(systemName: symbol)
                .font(.body.weight(.medium))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .background(Theme.control, in: Capsule())
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel(label)
    }
}

/// Fires once on touch-down, then repeats while held (for volume, channel and arrows).
struct HoldRepeatButton<Label: View>: View {
    let action: () -> Void
    @ViewBuilder let label: () -> Label
    @State private var repeatTask: Task<Void, Never>?

    var body: some View {
        label()
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in if repeatTask == nil { begin() } }
                    .onEnded { _ in end() }
            )
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { action() }
    }

    private func begin() {
        Haptics.tap()
        action()
        repeatTask = Task {
            try? await Task.sleep(for: .milliseconds(450))
            while !Task.isCancelled {
                Haptics.tap()
                action()
                try? await Task.sleep(for: .milliseconds(130))
            }
        }
    }

    private func end() {
        repeatTask?.cancel()
        repeatTask = nil
    }
}

/// Tall pill with up/down buttons, used for volume and channel.
/// When `fill` is set, a gradient rises from the bottom to that fraction (0...1) of the pill,
/// so the pill doubles as a level gauge.
struct RockerView: View {
    let top: String
    let label: String
    let bottom: String
    var valueText: String?
    var fill: Double?
    var isMuted = false
    var height: CGFloat = 150
    let up: () -> Void
    let down: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HoldRepeatButton(action: up) {
                Image(systemName: top).font(.title3).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .accessibilityLabel("\(label) up")
            VStack(spacing: 1) {
                Text(label).font(.caption.weight(.medium)).foregroundStyle(Theme.controlMuted)
                if let valueText {
                    Text(valueText).font(.caption.weight(.semibold).monospacedDigit())
                }
            }
            HoldRepeatButton(action: down) {
                Image(systemName: bottom).font(.title3).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .accessibilityLabel("\(label) down")
        }
        .foregroundStyle(.white)
        .frame(width: 66, height: height)
        .background {
            ZStack(alignment: .bottom) {
                Theme.control
                if let fill {
                    LinearGradient(
                        colors: isMuted
                            ? [Color(white: 0.28), Color(white: 0.4)]
                            : [Color(red: 0.2, green: 0.35, blue: 0.6).opacity(0.5), Color(red: 0.3, green: 0.55, blue: 0.95)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: height * fill)
                    .animation(.easeOut(duration: 0.2), value: fill)
                }
            }
            .clipShape(Capsule())
        }
        .accessibilityElement(children: .contain)
        .accessibilityValue(valueText ?? "")
    }
}
