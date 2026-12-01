import SwiftUI

struct ContentView: View {
    @State private var link = PhoneLink()

    var body: some View {
        TabView {
            NavigationPage(link: link)
            VolumePage(link: link)
            ButtonsPage(link: link)
            ChannelsPage(link: link)
            AppsPage(link: link)
        }
        .tabViewStyle(.verticalPage)
        .task { link.start() }
    }
}

// MARK: - Shared pieces

/// Connection dot and TV name shown at the top of each page.
private struct StatusBar: View {
    let link: PhoneLink

    private var color: Color {
        guard link.isReachable, !link.sendFailed else { return .orange }
        switch link.snapshot.status {
        case .connected: return .green
        case .connecting: return .orange
        case .failed: return .red
        case .disconnected: return .gray
        }
    }

    private var text: String {
        if !link.isReachable || link.sendFailed { return "iPhone not reachable" }
        return link.snapshot.tvName ?? "Choose a TV on iPhone"
    }

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text).font(.footnote).lineLimit(1)
        }
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
    }
}

/// Round dark button used across the pages.
private struct KeyButton: View {
    let link: PhoneLink
    let key: WatchKey
    var symbol: String?
    var title: String?
    var label: String
    var tint: Color = .white
    var size: CGFloat = 46

    var body: some View {
        Button { link.press(key) } label: {
            Group {
                if let symbol {
                    Image(systemName: symbol).font(.system(size: size * 0.4, weight: .semibold))
                } else if let title {
                    Text(title).font(.system(size: size * 0.32, weight: .semibold))
                }
            }
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(Color.white.opacity(0.18), in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

// MARK: - Pages

/// D-Pad for moving around the TV's menus.
private struct NavigationPage: View {
    let link: PhoneLink

    var body: some View {
        VStack(spacing: 8) {
            StatusBar(link: link)
            Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                GridRow {
                    Color.clear.frame(width: 46, height: 46)
                    KeyButton(link: link, key: .up, symbol: "chevron.up", label: "Up")
                    Color.clear.frame(width: 46, height: 46)
                }
                GridRow {
                    KeyButton(link: link, key: .left, symbol: "chevron.left", label: "Left")
                    KeyButton(link: link, key: .select, title: "OK", label: "Select")
                    KeyButton(link: link, key: .right, symbol: "chevron.right", label: "Right")
                }
                GridRow {
                    Color.clear.frame(width: 46, height: 46)
                    KeyButton(link: link, key: .down, symbol: "chevron.down", label: "Down")
                    Color.clear.frame(width: 46, height: 46)
                }
            }
        }
    }
}

/// Turn the Digital Crown to change the volume.
private struct VolumePage: View {
    let link: PhoneLink
    @State private var crown = 0.0

    private var fraction: Double {
        Double(link.snapshot.volumePercent ?? 0) / 100
    }

    var body: some View {
        VStack(spacing: 6) {
            StatusBar(link: link)
            ZStack {
                Circle().stroke(Color.white.opacity(0.15), lineWidth: 9)
                Circle()
                    .trim(from: 0, to: link.snapshot.isMuted ? 0 : fraction)
                    .stroke(
                        AngularGradient(colors: [Color(red: 0.2, green: 0.4, blue: 0.7), Color(red: 0.35, green: 0.6, blue: 1)], center: .center),
                        style: StrokeStyle(lineWidth: 9, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.2), value: fraction)
                VStack(spacing: 0) {
                    Text(link.snapshot.isMuted ? "Mute" : link.snapshot.volumePercent.map { "\($0)%" } ?? "–")
                        .font(.title3.weight(.semibold).monospacedDigit())
                    Text("Turn the crown").font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }
            .frame(width: 104, height: 104)

            HStack(spacing: 8) {
                KeyButton(link: link, key: .volumeDown, symbol: "minus", label: "Volume down", size: 40)
                KeyButton(link: link, key: .mute, symbol: "speaker.slash.fill", label: "Mute", size: 40)
                KeyButton(link: link, key: .volumeUp, symbol: "plus", label: "Volume up", size: 40)
            }
        }
        .focusable()
        .digitalCrownRotation($crown, from: 0, through: 100, by: 1, sensitivity: .medium, isContinuous: true, isHapticFeedbackEnabled: true)
        .onChange(of: crown) { old, new in
            // The crown value wraps around at 0 and 100, so fold a jump across the seam back into a small step.
            var delta = new - old
            if delta > 50 { delta -= 100 } else if delta < -50 { delta += 100 }
            let steps = min(3, Int(abs(delta).rounded(.up)))
            for _ in 0..<steps {
                link.send(.key(delta > 0 ? .volumeUp : .volumeDown), haptic: false)
            }
        }
    }
}

/// Everyday buttons that aren't on the D-Pad.
private struct ButtonsPage: View {
    let link: PhoneLink

    var body: some View {
        VStack(spacing: 8) {
            StatusBar(link: link)
            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow {
                    KeyButton(link: link, key: .back, symbol: "arrow.uturn.backward", label: "Back", size: 44)
                    KeyButton(link: link, key: .home, symbol: "house.fill", label: "Home", size: 44)
                    KeyButton(link: link, key: .playPause, symbol: "playpause.fill", label: "Play or pause", size: 44)
                }
                GridRow {
                    KeyButton(link: link, key: .channelDown, symbol: "chevron.down", label: "Channel down", size: 44)
                    KeyButton(link: link, key: .mute, symbol: "speaker.slash.fill", label: "Mute", size: 44)
                    KeyButton(link: link, key: .channelUp, symbol: "chevron.up", label: "Channel up", size: 44)
                }
                GridRow {
                    Color.clear.frame(width: 44, height: 44)
                    KeyButton(link: link, key: .power, symbol: "power", label: "Power", tint: .red, size: 44)
                    Color.clear.frame(width: 44, height: 44)
                }
            }
        }
    }
}

/// The channels saved on the iPhone.
private struct ChannelsPage: View {
    let link: PhoneLink

    var body: some View {
        VStack(spacing: 4) {
            StatusBar(link: link)
            if link.snapshot.channels.isEmpty {
                Spacer()
                Text("Add channels in the iPhone app.")
                    .font(.footnote)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                Spacer()
            } else {
                List(link.snapshot.channels) { channel in
                    Button { link.send(.channel(channel.id)) } label: {
                        HStack(spacing: 10) {
                            Text(channel.number).font(.headline).monospacedDigit()
                            Text(channel.name).lineLimit(1).foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityLabel("Channel \(channel.number), \(channel.name)")
                }
            }
        }
    }
}

/// The app shortcuts chosen on the iPhone.
private struct AppsPage: View {
    let link: PhoneLink

    var body: some View {
        VStack(spacing: 4) {
            StatusBar(link: link)
            if link.snapshot.apps.isEmpty {
                Spacer()
                Text("Choose apps in the iPhone app's Settings.")
                    .font(.footnote)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                Spacer()
            } else {
                List(link.snapshot.apps) { app in
                    Button { link.send(.launch(app.id)) } label: {
                        Label(app.name, systemImage: app.symbol)
                    }
                }
            }
        }
    }
}

#Preview {
    ContentView()
}
