import SwiftUI

/// What the updater has to say, as a card in the main window: a new version, its progress, and the
/// answer to "Check for Updates…" whatever that turns out to be.
struct UpdateCard: View {
    /// Over a film, only what was asked for is worth interrupting it.
    var onlyIfAsked = false
    @State private var updater = Updater.shared

    private var shown: Updater.Phase? { onlyIfAsked && !updater.wasAsked ? nil : updater.cardPhase }

    var body: some View {
        Group {
            if let shown {
                card(shown)
                    .transition(.scale(scale: 0.94).combined(with: .opacity))
            }
        }
        .animation(.pill, value: shown)
    }

    @ViewBuilder
    private func card(_ phase: Updater.Phase) -> some View {
        switch phase {
        case .idle:
            EmptyView()
        case .checking:
            row(title: "Checking for updates…", detail: nil) { ProgressView().controlSize(.small) }
        case .upToDate:
            row(symbol: "checkmark", title: "You're up to date",
                detail: Updater.currentVersion.map { "Grabbit \($0) is the latest version." }, canClose: true)
                .task {
                    try? await Task.sleep(for: .seconds(5))
                    if !Task.isCancelled { updater.dismissCard() }
                }
        case .available(let release):
            row(title: "Grabbit \(release.version) is available",
                detail: Updater.installBlocker ?? "Get the newest features and fixes.", notes: release.page, canClose: true) {
                if Updater.installBlocker == nil {
                    Button("Update") { Task { await updater.download(release) } }.prominentGlassButton()
                }
            }
        case .downloading(let release, let progress):
            row(title: "Downloading Grabbit \(release.version)", detail: nil, progress: progress) {
                Text("\(Int(progress * 100))%").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            }
        case .ready(let release):
            row(title: "Grabbit \(release.version) is ready", detail: "It installs when you restart, or the next time you quit.",
                notes: release.page, canClose: true) {
                Button("Restart Now") { updater.installAndRelaunch() }.prominentGlassButton()
            }
        case .failed(let message):
            row(symbol: "exclamationmark", title: "Couldn't update right now", detail: message, canClose: true) {
                Button("Try Again") { Task { await updater.check(userInitiated: true) } }
                    .glassButton().buttonBorderShape(.capsule)
            }
        }
    }

    private func row(symbol: String? = nil, title: String, detail: String?, notes: URL? = nil, progress: Double? = nil,
                     canClose: Bool = false, @ViewBuilder action: () -> some View = { EmptyView() }) -> some View {
        HStack(spacing: 14) {
            ZStack {
                if let symbol {
                    Image(systemName: symbol).font(.system(size: 17, weight: .bold)).foregroundStyle(.white)
                } else {
                    GrabbitMark().fill(.white).padding(8)
                }
            }
            .frame(width: 42, height: 42)
            .background(brandGradient, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                if let progress { GlassProgressBar(value: progress, tint: .red).padding(.top, 3) }
                if let detail {
                    Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if let notes {
                    Link("What's new", destination: notes).font(.callout.weight(.medium)).foregroundStyle(.red)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            action().fixedSize()
            if canClose {
                Button { updater.dismissCard() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .bold)).foregroundStyle(.secondary)
                        .frame(width: 28, height: 28).contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Close")
                .accessibilityLabel("Close")
            }
        }
        .padding(.leading, 14).padding(.trailing, 12).padding(.vertical, 12)
        .frame(maxWidth: 720)
        .pane(cornerRadius: 24)
    }
}

/// Opens the main window with the answer, even when only the menu bar item was left.
struct UpdateCommands: Commands {
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            Button("Check for Updates…") {
                openWindow(id: "main")
                Task { await Updater.shared.check(userInitiated: true) }
            }
        }
    }
}
