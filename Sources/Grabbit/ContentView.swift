import SwiftUI

struct ContentView: View {
    @Environment(DownloadManager.self) private var manager
    @Environment(Player.self) private var player
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showQueue = true
    @State private var tab = SidebarTab.downloads
    @State private var stage = Stage()
    @State private var dropdown = Dropdown()

    enum SidebarTab: String, CaseIterable { case downloads = "Downloads", nowPlaying = "Now Playing" }

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                // Kept alive under the theater, so a half-finished choice survives watching something.
                ComposerView(showQueue: $showQueue, stage: stage)
                    .opacity(player.isTheater ? 0 : 1)
                    .disabled(player.isTheater)
                if player.isTheater { TheaterControls().transition(.opacity) }
            }
            if showQueue {
                sidePane
                    .frame(width: 330)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .padding([.horizontal, .bottom], 14)
        .padding(.top, 4)
        .background {
            ZStack {
                StageBackground(stage: stage)
                if player.isTheater {
                    Color.black
                    VideoHost(player: player, active: true)
                }
            }
            .ignoresSafeArea()
        }
        .dropdownHost(dropdown)
        .hiddenToolbarBackground()
        .onChange(of: showQueue) { dropdown.close() }
        .onChange(of: player.url) { _, url in
            // Video has to be seen; music gets the small player under the downloads.
            guard url != nil else { return }
            withAnimation {
                if !player.isAudio { tab = .nowPlaying }
                showQueue = !player.isTheater
            }
        }
        .onChange(of: player.isTheater) { _, theater in
            withAnimation { showQueue = !theater }
        }
        .onChange(of: manager.items.count) {
            // Removing a download from the list also takes it out of the player.
            player.keepOnly(Set(manager.items.flatMap(\.outputFiles)))
        }
        // Music plays on with the window closed (the menu bar and media keys control it); video has nowhere to show.
        .onDisappear { if !player.isAudio { player.pause() } }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    withAnimation { showQueue.toggle() }
                } label: {
                    Label("Downloads", systemImage: "arrow.down.circle")
                        .overlay(alignment: .topTrailing) {
                            if manager.pendingCount > 0 {
                                Text("\(manager.pendingCount)")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 4).padding(.vertical, 1)
                                    .background(.red, in: Capsule())
                                    .offset(x: 8, y: -6)
                            }
                        }
                }
                .help("Show or hide the download queue")
                .keyboardShortcut("j", modifiers: [.command])
            }
            ToolbarItem(placement: .primaryAction) {
                SettingsLink { Label("Settings", systemImage: "gearshape") }
                    .help("Settings (⌘,)")
            }
        }
    }

    private func page(from edge: Edge) -> AnyTransition {
        reduceMotion ? .opacity : .move(edge: edge).combined(with: .opacity)
    }

    private var sidePane: some View {
        VStack(spacing: 0) {
            GlassSegmented(options: SidebarTab.allCases, selection: $tab, title: \.rawValue)
                .padding(.top, 14)
            // Both pages move the way the pill does: Downloads lives on the left, Now Playing on the right.
            ZStack {
                switch tab {
                case .downloads:
                    VStack(spacing: 0) {
                        QueueView()
                        if player.track != nil {
                            MiniPlayer { withAnimation(.pill) { tab = .nowPlaying } }
                                .padding(12)
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                    }
                    .transition(page(from: .leading))
                case .nowPlaying:
                    NowPlayingView()
                        .transition(page(from: .trailing))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
        }
        .frame(maxHeight: .infinity)
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: player.url)
        .pane()
    }
}
