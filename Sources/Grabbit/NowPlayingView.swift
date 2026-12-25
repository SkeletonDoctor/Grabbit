import SwiftUI

/// The side pane's player: picture or cover, controls, and what comes next.
struct NowPlayingView: View {
    @Environment(Player.self) private var player
    @State private var hoveringVideo = false

    var body: some View {
        if let track = player.track {
            ScrollView {
                VStack(spacing: 16) {
                    stage(track)
                    VStack(spacing: 3) {
                        Text(track.title)
                            .font(.title3.weight(.semibold))
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                            .textSelection(.enabled)
                        Text(subtitle(track)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    SeekBar()
                    Transport()
                    HStack(spacing: 10) {
                        VolumeControl()
                        SpeedMenu()
                        moreMenu(track)
                    }
                    upNext
                }
                .padding(16)
            }
            .scrollBounceBehavior(.basedOnSize)
        } else {
            ContentUnavailableView {
                Label("Nothing playing", systemImage: "play.circle")
            } description: {
                Text("Press play on a finished download to listen or watch it here.")
            }
            .frame(maxHeight: .infinity)
        }
    }

    private func subtitle(_ track: Track) -> String {
        [track.source, track.url.pathExtension.uppercased()].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    // MARK: Cover or picture

    @ViewBuilder
    private func stage(_ track: Track) -> some View {
        if track.isAudio {
            Artwork(url: track.artwork, width: 210, height: 210, cornerRadius: 24)
                .background {
                    // The cover's own colors glow around it.
                    Artwork(url: track.artwork, width: 210, height: 210, cornerRadius: 24)
                        .blur(radius: 34)
                        .opacity(player.isPlaying ? 0.65 : 0.25)
                }
                .scaleEffect(player.isPlaying ? 1 : 0.92)
                .animation(.spring(response: 0.45, dampingFraction: 0.7), value: player.isPlaying)
                .padding(.top, 10)
        } else if player.isTheater {
            Button { withAnimation { player.setTheater(false) } } label: {
                Label("Bring the video back here", systemImage: "arrow.down.right.and.arrow.up.left")
                    .font(.callout)
                    .frame(maxWidth: .infinity)
                    .frame(height: 90)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
        } else {
            VideoHost(player: player, active: !player.isTheater)
                .background(.black)
                .aspectRatio(max(player.aspectRatio, 0.75), contentMode: .fit)
                .overlay {
                    Color.clear.contentShape(Rectangle())
                        .onTapGesture(count: 2) { withAnimation { player.setTheater(true) } }
                        .onTapGesture { player.toggle() }
                }
                .overlay(alignment: .topTrailing) {
                    HStack(spacing: 6) {
                        if player.surface.canPictureInPicture {
                            RoundGlassButton(symbol: "pip.enter", help: "Picture in picture", size: 30) {
                                player.surface.togglePictureInPicture()
                            }
                        }
                        RoundGlassButton(symbol: "arrow.up.left.and.arrow.down.right", help: "Fill the window", size: 30) {
                            withAnimation { player.setTheater(true) }
                        }
                    }
                    .padding(8)
                    .opacity(hoveringVideo || !player.isPlaying ? 1 : 0.55)
                }
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .shadow(color: .black.opacity(0.25), radius: 12, y: 5)
                .onHover { hoveringVideo = $0 }
        }
    }

    private func moreMenu(_ track: Track) -> some View {
        DropdownButton(name: "More", sections: {
            [[.init(title: "Open in Default App", symbol: "arrow.up.forward.app") { player.openInDefaultApp() },
              .init(title: "Show in Finder", symbol: "folder") { NSWorkspace.shared.activateFileViewerSelecting([track.url]) }],
             [.init(title: "Stop", symbol: "stop.fill") { withAnimation { player.stop() } }]]
        }) {
            Image(systemName: "ellipsis")
                .font(.caption.weight(.semibold))
                .frame(width: 28, height: 28)
                .contentShape(Circle())
        }
        .glass(Circle(), interactive: true)
    }

    // MARK: Up Next

    private var upNext: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text("Up Next").font(.headline)
                Spacer()
                RoundGlassButton(symbol: "shuffle", help: player.shuffle ? "Shuffle is on" : "Shuffle", size: 28, isOn: player.shuffle) {
                    withAnimation { player.toggleShuffle() }
                }
                RoundGlassButton(symbol: player.repeatMode == .one ? "repeat.1" : "repeat", help: repeatHelp,
                                 size: 28, isOn: player.repeatMode != .off) { player.cycleRepeat() }
            }
            .padding(.bottom, 4)
            if player.upNext.isEmpty {
                Text(player.repeatMode == .off ? "Nothing else is lined up." : "Starts over when this ends.")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                LazyVStack(spacing: 2) {
                    ForEach(player.upNext) { QueueTrackRow(track: $0) }
                }
            }
        }
        .padding(.top, 6)
    }

    private var repeatHelp: String {
        switch player.repeatMode {
        case .off: return "Repeat"
        case .all: return "Repeating everything"
        case .one: return "Repeating this one"
        }
    }
}

private struct QueueTrackRow: View {
    let track: Track
    @Environment(Player.self) private var player
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 10) {
            Button { player.jump(to: track) } label: {
                HStack(spacing: 10) {
                    Artwork(url: track.artwork, symbol: track.isAudio ? "music.note" : "film", width: 34, height: 34, cornerRadius: 8)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(track.title).font(.callout).lineLimit(1)
                        Text(track.source).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if hovering {
                Button { withAnimation { player.removeFromQueue(track) } } label: {
                    Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Remove from Up Next")
                .accessibilityLabel("Remove from Up Next")
            }
        }
        .padding(6)
        .background(.primary.opacity(hovering ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .onHover { hovering = $0 }
        .contextMenu {
            Button("Play Now") { player.jump(to: track) }
            Button("Remove from Up Next") { player.removeFromQueue(track) }
        }
    }
}

// MARK: - Theater

/// Controls floating over a video that fills the window. They fade away while nobody moves the pointer.
struct TheaterControls: View {
    @Environment(Player.self) private var player
    @Environment(Dropdown.self) private var dropdown
    @State private var visible = true
    @State private var overBar = false
    @State private var hideTask: Task<Void, Never>?

    private var shown: Bool { visible || overBar || !player.isPlaying || dropdown.menu != nil }

    var body: some View {
        Color.clear
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { NSApp.keyWindow?.toggleFullScreen(nil) }
            .onTapGesture { player.toggle() }
            .onContinuousHover { phase in
                if case .active = phase { wake() }
            }
            .overlay(alignment: .top) { UpdateCard(onlyIfAsked: true) }
            .overlay(alignment: .bottom) {
                bar
                    .opacity(shown ? 1 : 0)
                    .offset(y: shown ? 0 : 12)
                    .onHover { overBar = $0 }
            }
            // An open menu takes these keys itself: escape should close it, not leave the theater.
            .background { shortcuts.disabled(dropdown.menu != nil) }
            .onChange(of: dropdown.menu == nil) { wake() }
            .animation(.easeInOut(duration: 0.25), value: shown)
            .onAppear(perform: wake)
            .onDisappear { hideTask?.cancel() }
    }

    private func wake() {
        visible = true
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled else { return }
            visible = false
            if player.isPlaying, !overBar { NSCursor.setHiddenUntilMouseMoves(true) }
        }
    }

    private var bar: some View {
        VStack(spacing: 10) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(player.title).font(.headline).lineLimit(1)
                    Text(player.track?.source ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Transport(playSize: 48)
                HStack(spacing: 8) {
                    VolumeControl().frame(maxWidth: 110)
                    SpeedMenu()
                    if player.surface.canPictureInPicture {
                        RoundGlassButton(symbol: "pip.enter", help: "Picture in picture", size: 30) {
                            player.surface.togglePictureInPicture()
                        }
                    }
                    RoundGlassButton(symbol: "arrow.up.left.and.arrow.down.right", help: "Full screen", size: 30) {
                        NSApp.keyWindow?.toggleFullScreen(nil)
                    }
                    RoundGlassButton(symbol: "sidebar.right", help: "Back to the side pane (esc)", size: 30) { leave() }
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            SeekBar(inline: true)
        }
        .padding(16)
        .frame(maxWidth: 940)
        .pane(cornerRadius: 26)
    }

    private func leave() { withAnimation { player.setTheater(false) } }

    /// The usual keys work here because nothing else can take typing.
    private var shortcuts: some View {
        Group {
            Button("Play or Pause") { player.toggle() }.keyboardShortcut(.space, modifiers: [])
            Button("Back 15 Seconds") { player.skip(-15); wake() }.keyboardShortcut(.leftArrow, modifiers: [])
            Button("Forward 15 Seconds") { player.skip(15); wake() }.keyboardShortcut(.rightArrow, modifiers: [])
            Button("Leave") { leave() }.keyboardShortcut(.cancelAction)
        }
        .opacity(0)
        .accessibilityHidden(true)
    }
}

// MARK: - Playback menu

struct PlaybackCommands: Commands {
    let player: Player

    var body: some Commands {
        CommandMenu("Playback") {
            let idle = player.track == nil
            Group {
                Button(player.isPlaying ? "Pause" : "Play") { player.toggle() }.keyboardShortcut("p")
                Button("Next") { player.next() }.keyboardShortcut(.rightArrow, modifiers: [.command, .option]).disabled(!player.hasNext)
                Button("Previous") { player.previous() }.keyboardShortcut(.leftArrow, modifiers: [.command, .option])
                Divider()
                Button("Forward 15 Seconds") { player.skip(15) }.keyboardShortcut("]", modifiers: [.command, .option])
                Button("Back 15 Seconds") { player.skip(-15) }.keyboardShortcut("[", modifiers: [.command, .option])
                Divider()
                Button("Volume Up") { player.volume = min(1, player.volume + 0.1) }.keyboardShortcut(.upArrow, modifiers: [.command, .option])
                Button("Volume Down") { player.volume = max(0, player.volume - 0.1) }.keyboardShortcut(.downArrow, modifiers: [.command, .option])
                Divider()
                Button(player.isTheater ? "Video in Side Pane" : "Video Fills Window") { withAnimation { player.setTheater(!player.isTheater) } }
                    .keyboardShortcut("f", modifiers: [.command, .shift])
                    .disabled(player.isAudio)
                Button("Stop") { withAnimation { player.stop() } }.keyboardShortcut(".")
            }
            .disabled(idle)
        }
    }
}
