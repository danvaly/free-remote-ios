import SwiftUI
import UIKit

enum Haptics {
    static func tap() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }
}

/// Large touch surface: swipe (and keep swiping) to move, tap to select.
struct TrackpadView: View {
    let model: RemoteViewModel

    @State private var origin: CGSize = .zero
    @State private var stepped = false
    private let stepDistance: CGFloat = 44

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 36).fill(Color(white: 0.18))
            statusOverlay
        }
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
                .foregroundStyle(.secondary)
        }
    }
}

/// Second page: transport and navigation extras.
struct MediaPage: View {
    let model: RemoteViewModel

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 36).fill(Color(white: 0.18))
            Grid(horizontalSpacing: 18, verticalSpacing: 18) {
                GridRow {
                    CircleButton(symbol: "backward.end.fill", label: "Previous") { model.press(.previous) }
                    CircleButton(symbol: "backward.fill", label: "Rewind") { model.press(.rewind) }
                    CircleButton(symbol: "forward.fill", label: "Fast forward") { model.press(.fastForward) }
                    CircleButton(symbol: "forward.end.fill", label: "Next") { model.press(.next) }
                }
                GridRow {
                    CircleButton(symbol: "stop.fill", label: "Stop") { model.press(.stop) }
                    CircleButton(symbol: "info", label: "Info") { model.press(.info) }
                    CircleButton(symbol: "list.bullet.rectangle", label: "Guide") { model.press(.guide) }
                    CircleButton(symbol: "return", label: "Enter") { model.press(.select) }
                }
            }
            .padding(.horizontal, 12)
        }
    }
}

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
                .font(.title2)
                .foregroundStyle(.white)
                .frame(width: 66, height: 66)
                .background(Color(white: 0.24), in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// Fires once on touch-down, then repeats while held (for volume and channel).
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
struct RockerView: View {
    let top: String
    let label: String
    let bottom: String
    let up: () -> Void
    let down: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HoldRepeatButton(action: up) {
                Image(systemName: top).font(.title2).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .accessibilityLabel("\(label) up")
            Text(label).font(.callout).foregroundStyle(.secondary)
            HoldRepeatButton(action: down) {
                Image(systemName: bottom).font(.title2).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .accessibilityLabel("\(label) down")
        }
        .foregroundStyle(.white)
        .frame(width: 66, height: 200)
        .background(Color(white: 0.18), in: Capsule())
    }
}
