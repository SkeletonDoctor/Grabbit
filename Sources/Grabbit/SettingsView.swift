import AppKit
import SwiftUI

/// Settings in the app's own look: the backdrop, glass cards, and the sliding pill to move between pages.
struct SettingsView: View {
    enum Page: String, CaseIterable { case general = "General", appearance = "Appearance", network = "Network", tools = "Tools", about = "About" }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var page = Page.general
    /// Which way the pages move: forward when going right along the pill.
    @State private var forward = true
    @State private var opening = false
    @State private var dropdown = Dropdown()

    var body: some View {
        VStack(spacing: 0) {
            GlassSegmented(options: Page.allCases, selection: Binding(get: { page }, set: select), title: \.rawValue)
                .padding(.top, 6)
                .padding(.bottom, 14)
            ZStack {
                ScrollView {
                    VStack(spacing: 14) { content }
                        .padding(.horizontal, 22)
                        .padding(.bottom, 22)
                }
                .scrollBounceBehavior(.basedOnSize)
                .id(page)
                .transition(reduceMotion ? .opacity : .asymmetric(
                    insertion: .move(edge: forward ? .trailing : .leading).combined(with: .opacity),
                    removal: .move(edge: forward ? .leading : .trailing).combined(with: .opacity)))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
        }
        .frame(width: 620, height: 600)
        .dropdownHost(dropdown)
        .background(Backdrop())
        .hiddenToolbarBackground()
        // macOS puts the cursor in the first text field, where a stray key would replace a file name template.
        .onAppear { opening = true }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            guard opening, let window = note.object as? NSWindow else { return }
            opening = false
            DispatchQueue.main.async { window.makeFirstResponder(nil) }
        }
    }

    private func select(_ new: Page) {
        let pages = Page.allCases
        forward = pages.firstIndex(of: new)! > pages.firstIndex(of: page)!
        // The direction has to be in place before the pages change over.
        DispatchQueue.main.async { withAnimation(.pill) { page = new } }
    }

    @ViewBuilder
    private var content: some View {
        switch page {
        case .general: GeneralSettings()
        case .appearance: AppearanceSettings()
        case .network: NetworkSettings()
        case .tools: ToolsSettings()
        case .about: AboutSettings()
        }
    }
}

// MARK: - Building blocks

/// A titled glass card; `note` explains the whole card underneath its rows.
private struct SettingsCard<Content: View>: View {
    var title: String?
    var symbol: String?
    var note: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let title {
                HStack(spacing: 9) {
                    if let symbol {
                        Image(systemName: symbol)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 28, height: 28)
                            .background(brandGradient, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .accessibilityHidden(true)
                    }
                    Text(title).font(.headline)
                }
            }
            content
            if let note {
                Text(note)
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .pane(cornerRadius: 24)
    }
}

/// A label on the left and its control on the right.
private struct SettingsRow<Control: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder var control: Control

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let detail {
                    Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            control
        }
        .frame(minHeight: 28)
    }
}

private struct SettingsToggle: View {
    let title: String
    var detail: String?
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                    if let detail {
                        Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 14)
            }
        }
        .toggleStyle(.switch)
        .tint(.red)
        .frame(minHeight: 28)
    }
}

/// A label with a full-width field under it, for paths and templates.
private struct SettingsField: View {
    let title: String
    let placeholder: String
    @Binding var text: String
    var monospaced = true

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(monospaced ? .callout.monospaced() : .body)
                .padding(.horizontal, 14).padding(.vertical, 9)
                .background(.primary.opacity(0.06), in: Capsule())
                .accessibilityLabel(title)
        }
    }
}

private struct Failure: View {
    let message: String
    var body: some View {
        Label(message, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.red)
    }
}

// MARK: - Pages

private struct GeneralSettings: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        SettingsCard(title: "Downloads", symbol: "arrow.down") {
            SettingsRow(title: "Save to", detail: settings.outputDirectory.path) {
                Button("Choose…", action: chooseFolder).glassButton().buttonBorderShape(.capsule)
            }
            SettingsRow(title: "At the same time") {
                HStack(spacing: 10) {
                    RoundGlassButton(symbol: "minus", help: "Fewer", size: 28) { settings.maxConcurrent -= 1 }
                        .disabled(settings.maxConcurrent <= 1)
                    Text("\(settings.maxConcurrent)").font(.headline.monospacedDigit()).frame(width: 18)
                        .contentTransition(.numericText(value: Double(settings.maxConcurrent)))
                    RoundGlassButton(symbol: "plus", help: "More", size: 28) { settings.maxConcurrent += 1 }
                        .disabled(settings.maxConcurrent >= 6)
                }
                .animation(.snappy, value: settings.maxConcurrent)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Simultaneous downloads: \(settings.maxConcurrent)")
            }
            SettingsToggle(title: "Look up links as soon as they're pasted", isOn: $settings.autoFetchOnPaste)
            SettingsToggle(title: "Notify when downloads finish", isOn: $settings.notifyOnFinish)
        }
        SettingsCard(title: "In the background", symbol: "moon.fill",
                     note: "With the menu bar item on, closing the window keeps downloads and music going; quit from the menu bar or with ⌘Q.") {
            SettingsToggle(title: "Show Grabbit in the menu bar", isOn: $settings.showMenuBarIcon)
            SettingsToggle(title: "Keep the Mac awake while downloading", isOn: $settings.preventSleep)
        }
        SettingsCard(title: "File names", symbol: "textformat",
                     note: "yt-dlp output templates. Useful fields: %(title)s, %(id)s, %(uploader)s, %(upload_date)s, %(playlist_index)s.") {
            SettingsField(title: "Single files", placeholder: AppSettings.defaultTemplate, text: $settings.filenameTemplate)
            SettingsField(title: "Albums and playlists", placeholder: AppSettings.defaultPlaylistTemplate, text: $settings.playlistTemplate)
            Button("Restore Defaults") {
                settings.filenameTemplate = AppSettings.defaultTemplate
                settings.playlistTemplate = AppSettings.defaultPlaylistTemplate
            }
            .glassButton().buttonBorderShape(.capsule)
            .disabled(settings.filenameTemplate == AppSettings.defaultTemplate && settings.playlistTemplate == AppSettings.defaultPlaylistTemplate)
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = settings.outputDirectory
        if panel.runModal() == .OK, let url = panel.url { settings.outputDirectory = url }
    }
}

private struct AppearanceSettings: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        SettingsCard(title: "Backdrop", symbol: "paintpalette.fill",
                     note: "Shown while there is no artwork to fill the window with.") {
            HStack(spacing: 12) {
                ForEach(BackdropStyle.allCases) { swatch($0) }
            }
            SettingsToggle(title: "Animate the backdrop", detail: "It pauses while the window is in the background.",
                           isOn: $settings.animateBackdrop)
        }
    }

    private func swatch(_ style: BackdropStyle) -> some View {
        let selected = settings.backdropStyle == style
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return Button {
            withAnimation(.pill) { settings.backdropStyle = style }
        } label: {
            VStack(spacing: 8) {
                shape
                    .fill(LinearGradient(colors: [style.palette[0], style.palette[2], style.palette[4]],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(height: 74)
                    .overlay(alignment: .bottomTrailing) {
                        if selected {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.title3)
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white, .red)
                                .padding(7)
                                .transition(.scale.combined(with: .opacity))
                        }
                    }
                    .overlay { shape.strokeBorder(selected ? Color.red : .white.opacity(0.6), lineWidth: selected ? 2.5 : 1) }
                    .shadow(color: style.palette[2].opacity(selected ? 0.4 : 0.15), radius: selected ? 10 : 4, y: 3)
                Text(style.label)
                    .font(.callout.weight(selected ? .semibold : .regular))
                    .foregroundStyle(selected ? .primary : .secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(style.label) backdrop")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct NetworkSettings: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        SettingsCard(title: "Signed-in sites", symbol: "person.crop.circle.fill",
                     note: "Lets yt-dlp use your signed-in browser session. Instagram, private or age-restricted posts and members-only videos usually need this. Safari may require Full Disk Access for Grabbit.") {
            SettingsRow(title: "Use cookies from") {
                GlassMenuPicker(name: "Use cookies from", options: CookieBrowser.allCases, selection: $settings.cookieBrowser) { $0.label }
                    .fixedSize()
            }
        }
        SettingsCard(title: "Speed", symbol: "speedometer",
                     note: "The most each download may use, such as 5M (5 MB/s) or 500K. Leave it empty for no limit.") {
            SettingsRow(title: "Speed limit") {
                TextField("Unlimited", text: $settings.rateLimit)
                    .textFieldStyle(.plain)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .frame(width: 130)
                    .background(.primary.opacity(0.06), in: Capsule())
                    .accessibilityLabel("Speed limit")
            }
        }
    }
}

private struct ToolsSettings: View {
    @Environment(AppSettings.self) private var settings
    @State private var version: String?
    @State private var updating = false
    @State private var updateOutput: String?
    @State private var installer = ToolInstaller.shared

    var body: some View {
        @Bindable var settings = settings
        SettingsCard(title: "yt-dlp", symbol: "arrow.down.circle.fill") {
            SettingsRow(title: version.map { "Version \($0)" } ?? "Checking…",
                        detail: YTDLP.locate("yt-dlp", override: settings.ytdlpPath) ?? "Not found") {
                Button(updating ? "Updating…" : "Update Now", action: update)
                    .glassButton().buttonBorderShape(.capsule)
                    .disabled(updating)
            }
            if let updateOutput {
                Text(updateOutput).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
            }
            SettingsToggle(title: "Keep it up to date automatically",
                           detail: "Checked every few days. Homebrew installs are updated with “brew upgrade yt-dlp”; a custom path is left alone.",
                           isOn: $settings.autoUpdateTools)
            SettingsField(title: "Custom path", placeholder: "/opt/homebrew/bin/yt-dlp", text: $settings.ytdlpPath)
        }
        SettingsCard(title: "ffmpeg", symbol: "film.fill", note: "Merges video with audio and converts to MP3.") {
            SettingsRow(title: YTDLP.locate("ffmpeg", override: settings.ffmpegPath) == nil ? "Not found" : "Found",
                        detail: YTDLP.locate("ffmpeg", override: settings.ffmpegPath)) { EmptyView() }
            SettingsField(title: "Custom path", placeholder: "/opt/homebrew/bin/ffmpeg", text: $settings.ffmpegPath)
        }
        SettingsCard(title: "Built-in copies", symbol: "shippingbox.fill",
                     note: "Downloads the official yt-dlp release and static ffmpeg builds into Application Support, checking each SHA-256 checksum. A Homebrew install, if there is one, is used first.") {
            SettingsRow(title: managedSummary) {
                Button(installer.isBusy ? "Installing…" : hasManaged ? "Reinstall Latest" : "Install") {
                    Task {
                        await installer.install(ToolInstaller.Tool.allCases)
                        version = await YTDLP.version(settings: settings)
                    }
                }
                .glassButton().buttonBorderShape(.capsule)
                .disabled(installer.isBusy)
            }
            switch installer.phase {
            case .downloading(let tool, let progress):
                VStack(alignment: .leading, spacing: 6) {
                    Text("Downloading \(tool.rawValue)… \(Int(progress * 100))%").font(.caption.monospacedDigit())
                    GlassProgressBar(value: progress, tint: .red)
                }
            case .verifying(let tool):
                Label("Verifying \(tool.rawValue)…", systemImage: "checkmark.shield").font(.caption)
            case .failed(let message):
                Failure(message: message)
            case .done:
                Label("Installed and verified.", systemImage: "checkmark.seal.fill").font(.caption).foregroundStyle(.green)
            case .idle:
                EmptyView()
            }
        }
        .task { version = await YTDLP.version(settings: settings) ?? "unknown" }
    }

    private var hasManaged: Bool {
        FileManager.default.fileExists(atPath: ToolInstaller.binDirectory.appendingPathComponent("yt-dlp").path)
    }

    private var managedSummary: String {
        _ = installer.revision   // re-evaluate after installs
        let names = ToolInstaller.Tool.allCases.map(\.rawValue).filter {
            FileManager.default.fileExists(atPath: ToolInstaller.binDirectory.appendingPathComponent($0).path)
        }
        return names.isEmpty ? "Not installed — using system tools" : "Installed: " + names.joined(separator: ", ")
    }

    private func update() {
        guard let bin = YTDLP.locate("yt-dlp", override: settings.ytdlpPath) else { return }
        updating = true
        Task {
            // Homebrew installs must be updated through brew; standalone binaries self-update.
            let result: YTDLP.Output?
            if bin.hasPrefix("/opt/homebrew") || bin.hasPrefix("/usr/local"),
               let brew = YTDLP.locate("brew") {
                result = try? await YTDLP.run(brew, ["upgrade", "yt-dlp"])
            } else {
                result = try? await YTDLP.run(bin, ["-U"])
            }
            let text = [result.map { String(decoding: $0.stdout, as: UTF8.self) }, result?.stderr]
                .compactMap { $0 }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            updateOutput = text.isEmpty ? "Already up to date." : String(text.suffix(600))
            version = await YTDLP.version(settings: settings)
            updating = false
        }
    }
}

private struct AboutSettings: View {
    @Environment(AppSettings.self) private var settings
    @State private var updater = Updater.shared

    var body: some View {
        @Bindable var settings = settings
        SettingsCard {
            HStack(spacing: 14) {
                GrabbitMark()
                    .fill(.white)
                    .padding(10)
                    .frame(width: 54, height: 54)
                    .background(brandGradient, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Grabbit \(Updater.currentVersion ?? "(development build)")").font(.title3.weight(.semibold))
                    Text(statusText).font(.callout).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                actionButton
            }
            if case .downloading(_, let progress) = updater.phase { GlassProgressBar(value: progress, tint: .red) }
            if case .failed(let message) = updater.phase { Failure(message: message) }
            if let blocker = Updater.installBlocker {
                Label(blocker, systemImage: "info.circle").font(.caption).foregroundStyle(.secondary)
            }
        }
        SettingsCard(title: "Automatic updates", symbol: "arrow.triangle.2.circlepath",
                     note: "Updates come from github.com/\(Updater.repository) and are only installed if their signature verifies. A downloaded update is applied the next time Grabbit restarts or quits.") {
            SettingsToggle(title: "Check for updates", isOn: $settings.autoCheckUpdates)
            SettingsToggle(title: "Download and install them", isOn: $settings.autoInstallUpdates)
                .disabled(!settings.autoCheckUpdates)
            Link("Release notes on GitHub", destination: Updater.releasesPage).foregroundStyle(.red)
        }
        SettingsCard(title: "Copyright and disclaimer", symbol: "c.circle.fill") {
            VStack(alignment: .leading, spacing: 10) {
                Text("Only download what you have the right to: your own work, work whose licence allows it or that is in the public domain, or with the owner's permission.")
                Text("Everything you download still belongs to its copyright owner. You are responsible for how you use Grabbit, including following the law where you live and the terms of each site.")
                Text("Grabbit isn't affiliated with or endorsed by YouTube, TikTok, Instagram, SoundCloud or any other site. Their names and logos are trademarks of their owners.")
                Text("Downloads are handled by yt-dlp and ffmpeg, which are separate open-source projects. Grabbit is provided as is, without any warranty.")
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
        }
    }

    private var statusText: String {
        switch updater.phase {
        case .checking: return "Checking…"
        case .available(let r): return "Version \(r.version) is available"
        case .downloading(let r, let p): return "Downloading \(r.version)… \(Int(p * 100))%"
        case .ready(let r): return "Version \(r.version) is ready to install"
        case .upToDate: return "You're up to date" + (lastCheckedText.map { " · checked \($0)" } ?? "")
        case .idle, .failed: return lastCheckedText.map { "Last checked \($0)" } ?? "Not checked yet"
        }
    }

    private var lastCheckedText: String? {
        updater.lastChecked?.formatted(.relative(presentation: .named))
    }

    @ViewBuilder
    private var actionButton: some View {
        switch updater.phase {
        case .ready:
            Button("Restart to Update") { updater.installAndRelaunch() }
                .prominentGlassButton(tint: .red).buttonBorderShape(.capsule)
        case .available(let release):
            if Updater.installBlocker == nil {
                Button("Download") { Task { await updater.download(release) } }
                    .prominentGlassButton(tint: .red).buttonBorderShape(.capsule)
            } else {
                Link("View Release", destination: release.page)
            }
        default:
            Button(updater.isBusy ? "Checking…" : "Check Now") { Task { await updater.check(userInitiated: true) } }
                .glassButton().buttonBorderShape(.capsule)
                .disabled(updater.isBusy)
        }
    }
}
