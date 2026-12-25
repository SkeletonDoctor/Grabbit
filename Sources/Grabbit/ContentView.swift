import SwiftUI

struct ContentView: View {
    @Environment(DownloadManager.self) private var manager
    @Environment(Player.self) private var player
    @State private var showQueue = true
    @State private var tab = SidebarTab.downloads
    @State private var stage = Stage()

    enum SidebarTab: String, CaseIterable { case downloads = "Downloads", nowPlaying = "Now Playing" }

    var body: some View {
        HStack(spacing: 14) {
            ComposerView(showQueue: $showQueue, stage: stage)
            if showQueue {
                sidePane
                    .frame(width: 330)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .padding([.horizontal, .bottom], 14)
        .padding(.top, 4)
        .background { StageBackground(stage: stage) }
        .hiddenToolbarBackground()
        .onChange(of: player.url) { _, url in
            // Video has to be seen; music gets the small player under the downloads.
            guard url != nil else { return }
            withAnimation {
                if !player.isAudio { tab = .nowPlaying }
                showQueue = true
            }
        }
        .onChange(of: manager.items.count) {
            // Removing a download from the list also closes it in the player.
            if let playing = player.url, !manager.items.contains(where: { $0.outputFiles.contains(playing) }) {
                player.stop()
            }
        }
        // Closing the window leaves no controls on screen (the app can live on in the menu bar).
        .onDisappear { player.pause() }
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
        }
    }

    private var sidePane: some View {
        VStack(spacing: 0) {
            GlassSegmented(options: SidebarTab.allCases, selection: $tab, title: \.rawValue)
                .padding(.top, 14)
            switch tab {
            case .downloads:
                QueueView()
                if player.url != nil {
                    MiniPlayer { withAnimation { tab = .nowPlaying } }
                        .padding(12)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            case .nowPlaying:
                NowPlayingView()
            }
        }
        .frame(maxHeight: .infinity)
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: player.url)
        .pane()
    }
}
