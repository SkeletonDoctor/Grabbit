import SwiftUI

// Pieces shared by Now Playing, the theater, the mini player and the menu bar.

/// Cover art cropped to a rounded rectangle, with the brand gradient while there is none.
struct Artwork: View {
    let url: URL?
    var symbol = "music.note"
    var width: CGFloat
    var height: CGFloat
    var cornerRadius: CGFloat = 10

    var body: some View {
        AsyncImage(url: url) { phase in
            if case .success(let image) = phase {
                Color.clear.overlay(image.resizable().aspectRatio(contentMode: .fill))
            } else {
                brandGradient.overlay(
                    Image(systemName: symbol)
                        .font(.system(size: height * 0.36, weight: .medium))
                        .foregroundStyle(.white.opacity(0.9)))
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .accessibilityHidden(true)
    }
}

/// A round glass button with an icon.
struct RoundGlassButton: View {
    let symbol: String
    let help: String
    var size: CGFloat = 34
    var isOn = false
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.38, weight: .semibold))
                .foregroundStyle(isOn ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: size, height: size)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glass(Circle(), tint: isOn ? .red.opacity(0.85) : nil, interactive: true)
        .opacity(isEnabled ? 1 : 0.4)
        .help(help)
        .accessibilityLabel(help)
    }
}

struct PlayPauseButton: View {
    var size: CGFloat = 58
    @Environment(Player.self) private var player

    var body: some View {
        Button { player.toggle() } label: {
            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: size * 0.38, weight: .semibold))
                .foregroundStyle(.white)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: size, height: size)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glass(Circle(), tint: .red.opacity(0.85), interactive: true)
        .help(player.isPlaying ? "Pause" : "Play")
        .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
    }
}

/// Previous, back 15, play, forward 15, next.
struct Transport: View {
    var playSize: CGFloat = 58
    @Environment(Player.self) private var player

    var body: some View {
        GlassGroup(spacing: 10) {
            HStack(spacing: 10) {
                RoundGlassButton(symbol: "backward.fill", help: "Previous", size: 38) { player.previous() }
                RoundGlassButton(symbol: "gobackward.15", help: "Back 15 seconds", size: 38) { player.skip(-15) }
                PlayPauseButton(size: playSize)
                RoundGlassButton(symbol: "goforward.15", help: "Forward 15 seconds", size: 38) { player.skip(15) }
                RoundGlassButton(symbol: "forward.fill", help: "Next", size: 38) { player.next() }
                    .disabled(!player.hasNext)
            }
        }
    }
}

struct SeekBar: View {
    /// Times beside the bar instead of under it.
    var inline = false
    @Environment(Player.self) private var player
    /// Where the thumb is while it is being dragged; nil when it just follows playback.
    @State private var scrub: Double?

    var body: some View {
        let length = max(player.duration, 0.1)
        let shown = scrub ?? min(player.position, length)
        let elapsed = Text(formatDuration(shown.rounded(.down)))
        let remaining = Text(player.duration > 0 ? "-" + formatDuration((player.duration - shown).rounded(.down)) : "--:--")
        Group {
            if inline {
                HStack(spacing: 12) { elapsed; slider(shown, length); remaining }
            } else {
                VStack(spacing: 2) {
                    slider(shown, length)
                    HStack { elapsed; Spacer(); remaining }
                }
            }
        }
        .font(.caption.monospacedDigit())
        .foregroundStyle(.secondary)
    }

    private func slider(_ shown: Double, _ length: Double) -> some View {
        Slider(value: Binding(get: { shown }, set: { scrub = $0 }), in: 0...length) { editing in
            if !editing, let scrub {
                player.seek(to: scrub)
                self.scrub = nil
            }
        }
        .controlSize(.small)
        .tint(.red)
        .disabled(player.duration <= 0)
        .accessibilityLabel("Position")
    }
}

struct VolumeControl: View {
    @Environment(Player.self) private var player

    var body: some View {
        @Bindable var player = player
        let silent = player.isMuted || player.volume == 0
        HStack(spacing: 8) {
            Button { player.isMuted.toggle() } label: {
                Image(systemName: silent ? "speaker.slash.fill" : "speaker.wave.2.fill", variableValue: player.volume)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help(player.isMuted ? "Unmute" : "Mute")
            .accessibilityLabel(player.isMuted ? "Unmute" : "Mute")
            Slider(value: $player.volume, in: 0...1)
                .controlSize(.mini)
                .tint(.secondary)
                .opacity(silent ? 0.5 : 1)
                .accessibilityLabel("Volume")
        }
    }
}

struct SpeedMenu: View {
    @Environment(Player.self) private var player

    static func label(_ speed: Double) -> String { speed.formatted(.number.precision(.fractionLength(0...2))) + "×" }

    var body: some View {
        @Bindable var player = player
        Menu {
            Picker("Speed", selection: $player.speed) {
                ForEach(Player.speeds, id: \.self) { Text(Self.label($0)).tag($0) }
            }
            .pickerStyle(.inline)
        } label: {
            Text(Self.label(player.speed))
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(player.speed == 1 ? AnyShapeStyle(.primary) : AnyShapeStyle(.white))
                .padding(.horizontal, 11)
                .frame(height: 28)
                .contentShape(Capsule())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .glass(Capsule(), tint: player.speed == 1 ? nil : .red.opacity(0.85), interactive: true)
        .fixedSize()
        .help("Playback speed")
    }
}

/// Moving bars beside whatever is playing.
struct PlayingIndicator: View {
    @Environment(Player.self) private var player
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Image(systemName: "waveform")
            .symbolEffect(.variableColor.iterative, isActive: player.isPlaying && !reduceMotion)
            .foregroundStyle(.red)
            .accessibilityLabel(player.isPlaying ? "Playing" : "Paused")
    }
}

/// What is playing, in one line. Clicking it opens Now Playing.
struct MiniPlayer: View {
    let expand: () -> Void
    @Environment(Player.self) private var player

    var body: some View {
        VStack(spacing: 9) {
            HStack(spacing: 10) {
                Button(action: expand) {
                    HStack(spacing: 11) {
                        Artwork(url: player.track?.artwork, symbol: player.isAudio ? "music.note" : "film", width: 42, height: 42)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(player.title).font(.callout.weight(.semibold)).lineLimit(1)
                            Text(player.duration > 0
                                 ? "\(formatDuration(player.position.rounded(.down))) of \(formatDuration(player.duration))"
                                 : player.track?.source ?? "")
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Open Now Playing")
                PlayPauseButton(size: 36)
                RoundGlassButton(symbol: "forward.fill", help: "Next", size: 30) { player.next() }
                    .disabled(!player.hasNext)
            }
            GlassProgressBar(value: player.duration > 0 ? player.position / player.duration : 0, tint: .red)
                .frame(height: 4)
        }
        .padding(11)
        .glass(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

/// Shows the player's one video view, for whichever place is currently `active`.
struct VideoHost: NSViewRepresentable {
    let player: Player
    let active: Bool

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ host: NSView, context: Context) {
        let surface = player.surface
        guard active, surface.superview !== host else { return }
        surface.frame = host.bounds
        surface.autoresizingMask = [.width, .height]
        host.addSubview(surface)
    }
}
