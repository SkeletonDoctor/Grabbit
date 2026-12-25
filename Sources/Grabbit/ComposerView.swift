import AppKit
import SwiftUI

struct ComposerView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(DownloadManager.self) private var manager
    @Environment(Player.self) private var player
    @Binding var showQueue: Bool
    let stage: Stage

    @State private var urlText = ""
    @State private var info: MediaInfo?
    @State private var fetchedURL: String?
    @State private var isFetching = false
    @State private var errorText: String?
    @State private var options = DownloadOptions()
    @State private var clipboardSuggestion: String?
    @State private var showCommand = false
    @State private var showExtras = false
    @State private var excluded: Set<Int> = []   // playlist entries that are unticked
    @State private var batch = BatchLoader()
    @State private var addedToast = false
    @State private var fetchTask: Task<Void, Never>?
    @State private var missingTools: [ToolInstaller.Tool] = []
    @State private var installer = ToolInstaller.shared
    @State private var updater = Updater.shared
    @State private var dismissedUpdate: String?
    @State private var modeBeforeAudioOnly: DownloadMode?   // restored when the next link has video again
    @State private var dismissedClipboardChange = -1   // don't re-suggest a clipboard link once it's been used
    @FocusState private var urlFocused: Bool

    private var trimmedURL: String { urlText.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var urlLooksValid: Bool {
        guard let u = URL(string: trimmedURL), let scheme = u.scheme?.lowercased() else { return false }
        return (scheme == "http" || scheme == "https") && u.host != nil
    }
    private var urlHasPlaylist: Bool {
        !isBatch && (trimmedURL.contains("list=") || YTDLP.isCollectionLink(trimmedURL))
    }
    /// More than one link pasted → batch mode (everything queued with the same settings).
    private var batchURLs: [String] {
        let urls = YTDLP.extractURLs(from: urlText)
        return urls.count > 1 ? urls : []
    }
    private var isBatch: Bool { !batchURLs.isEmpty }
    /// The fetched media (or, before fetching, the site itself) has no video at all.
    private var audioOnlySource: Bool {
        if isBatch { return false }
        return info?.isAudioOnly ?? (MediaSite.match(trimmedURL)?.audioOnly ?? false)
    }
    /// SponsorBlock has data for YouTube only; batches may mix sites, so leave it available there.
    private var sponsorAvailable: Bool {
        isBatch || !urlLooksValid || MediaSite.match(trimmedURL)?.name == "YouTube"
    }
    private var canDownload: Bool {
        if isBatch { return options.mode != .custom }
        if let info, !info.entries.isEmpty, chosenEntries.isEmpty { return false }
        return urlLooksValid && (options.mode != .custom || options.customFormatID != nil)
    }

    /// The fetched media's artwork; with nothing fetched, the colors of the music that is playing.
    private var picture: Stage.Picture {
        if let info, !isBatch { return .init(url: info.thumbnail) }
        return .init(url: player.isAudio ? player.track?.artwork : nil, ambient: true)
    }

    /// Nothing pasted that we know anything about yet: the link field takes the middle of the window.
    private var isEmpty: Bool { info == nil && !isFetching && !isBatch && errorText == nil }

    var body: some View {
        VStack(spacing: 14) {
            if isEmpty {
                Spacer(minLength: 0)
                if missingTools.isEmpty { hero }
            }
            urlBar
                .id(player.isTheater)   // hidden glass keeps stale accessibility frames; start fresh after the theater
                .layoutPriority(2)
            if urlHasPlaylist && !YTDLP.isCollectionLink(trimmedURL) { playlistToggle }
            if let clipboardSuggestion, urlText.isEmpty { clipboardChip(clipboardSuggestion) }
            updateBanner
            if !missingTools.isEmpty { dependencyBanner }
            if let errorText { errorBanner(errorText) }
            if isBatch {
                BatchPane(urls: batchURLs, loader: batch, remove: removeFromBatch)
            } else if let info, !info.entries.isEmpty {
                PlaylistPane(info: info, excluded: $excluded)
            } else if !isEmpty, let image = stage.image, !stage.fillsWindow {
                artwork(image)
            } else {
                Spacer(minLength: 0)
            }
            sheet
                .overlay(alignment: .top) { toast }
                .layoutPriority(1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: isEmpty)
        .task(id: batchURLs) {
            if settings.autoFetchOnPaste { await batch.load(batchURLs, settings: settings) }
        }
        .task(id: picture) { await stage.show(picture) }
        .onAppear {
            options = settings.lastOptions
            options.includePlaylist = false
            options.playlistItems = nil
            options.customFormatID = nil
            if options.mode == .custom { options.mode = .video }   // needs a fetched link
            urlFocused = true
            checkClipboard()
            checkTools()
        }
        .onChange(of: options) { _, new in settings.lastOptions = new }
        .onChange(of: urlText) { _, _ in scheduleAutoFetch() }
        .onChange(of: audioOnlySource) { _, audioOnly in
            withAnimation(.spring(response: 0.4, dampingFraction: 0.75)) {
                if audioOnly, options.mode == .video || options.mode == .videoOnly {
                    modeBeforeAudioOnly = options.mode
                    options.mode = .audio
                } else if !audioOnly, let previous = modeBeforeAudioOnly {
                    if options.mode == .audio { options.mode = previous }
                    modeBeforeAudioOnly = nil
                }
            }
        }
        .onChange(of: options.includePlaylist) { _, _ in
            if info != nil || isFetching { fetch() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            checkClipboard()
            checkTools()
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard !urls.isEmpty else { return false }
            urlText = urls.map(\.absoluteString).joined(separator: "\n")
            if urls.count == 1 { fetch() }
            return true
        }
        .sheet(isPresented: $showCommand) { CommandSheet(command: commandPreview) }
        .onChange(of: installer.revision) { _, _ in checkTools() }
    }

    // MARK: Sections

    /// Portrait, square or small artwork (TikTok, Reels, album covers), whole, over its blurred copy.
    private func artwork(_ image: NSImage) -> some View {
        Image(nsImage: image)
            .resizable()
            .aspectRatio(contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .shadow(color: .black.opacity(0.35), radius: 20, y: 8)
            .padding(.vertical, 8)
            .frame(maxWidth: 520, maxHeight: .infinity)
            .transition(.opacity)
            .accessibilityHidden(true)
    }

    private var hero: some View {
        HStack(spacing: 14) {
            GrabbitMark()
                .fill(.white)
                .padding(9)
                .frame(width: 50, height: 50)
                .background(brandGradient, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                .shadow(color: Color(red: 0.95, green: 0.22, blue: 0.50).opacity(0.35), radius: 8, y: 3)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Grabbit").font(.system(size: 28, weight: .bold, design: .rounded))
                Text("Video and audio from YouTube, TikTok, Instagram, SoundCloud and 1,000+ more sites.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// Shown when a new version has been downloaded (or found, with automatic installs off).
    @ViewBuilder
    private var updateBanner: some View {
        switch updater.phase {
        case .ready(let release) where dismissedUpdate != release.version:
            updateCard(release, title: "Grabbit \(release.version) is ready",
                       detail: "It installs when you restart — or automatically the next time you quit.") {
                Button("Restart Now") { updater.installAndRelaunch() }
                    .prominentGlassButton(tint: .blue).buttonBorderShape(.capsule)
            }
        case .available(let release) where dismissedUpdate != release.version:
            updateCard(release, title: "Grabbit \(release.version) is available",
                       detail: Updater.installBlocker ?? "A newer version has been published on GitHub.") {
                if Updater.installBlocker == nil {
                    Button("Download Update") { Task { await updater.download(release) } }
                        .prominentGlassButton(tint: .blue).buttonBorderShape(.capsule)
                } else {
                    Link("View Release", destination: release.page)
                }
            }
        case .downloading(let release, let progress):
            HStack(spacing: 12) {
                ProgressView(value: progress).tint(.blue).frame(maxWidth: 220)
                Text("Downloading Grabbit \(release.version)… \(Int(progress * 100))%")
                    .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            }
            .card(padding: 14, tint: .blue.opacity(0.14))
        default:
            EmptyView()
        }
    }

    private func updateCard<Action: View>(_ release: Updater.Release, title: String, detail: String,
                                          @ViewBuilder action: () -> Action) -> some View {
        HStack(spacing: 14) {
            Image(systemName: "arrow.down.app.fill")
                .font(.title3)
                .tintedLabel()
                .frame(width: 40, height: 40)
                .glass(Circle(), tint: .blue.opacity(0.9))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Link("What's New", destination: release.page).font(.callout)
            action()
            Button { withAnimation { dismissedUpdate = release.version } } label: {
                Image(systemName: "xmark").font(.caption.weight(.bold)).frame(width: 20, height: 20)
            }
            .glassCircleButton()
            .help("Later")
        }
        .card(padding: 14, tint: .blue.opacity(0.14))
        .transition(.scale(scale: 0.96).combined(with: .opacity))
    }

    private var urlBar: some View {
        GlassGroup(spacing: 10) {
            HStack(spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: isBatch ? "link.badge.plus" : "link")
                        .foregroundStyle(.secondary)
                        .font(.title3)
                        .contentTransition(.symbolEffect(.replace))
                    TextField("Paste a link — or several, one per line", text: $urlText, axis: .vertical)
                        .lineLimit(1...(isBatch ? 2 : 4))
                        .textFieldStyle(.plain)
                        .font(.title3)
                        .focused($urlFocused)
                        .onSubmit { fetch() }
                    if !urlText.isEmpty {
                        Button { reset() } label: {
                            Image(systemName: "xmark")
                                .font(.caption.weight(.bold))
                                .frame(width: 22, height: 22)
                        }
                        .glassCircleButton()
                        .help("Clear")
                        .transition(.scale.combined(with: .opacity))
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 13)
                .glass(RoundedRectangle(cornerRadius: 26, style: .continuous), interactive: true)

                Button {
                    if let s = NSPasteboard.general.string(forType: .string) {
                        let urls = YTDLP.extractURLs(from: s)
                        urlText = urls.count > 1 ? urls.joined(separator: "\n") : s.trimmingCharacters(in: .whitespacesAndNewlines)
                        if urls.count <= 1 { fetch() }
                    }
                } label: {
                    Label("Paste", systemImage: "doc.on.clipboard")
                        .padding(.horizontal, 4).padding(.vertical, 5)
                }
                .glassButton()
                .buttonBorderShape(.capsule)
                .controlSize(.large)
                .keyboardShortcut("v", modifiers: [.command, .shift])
                .help("Paste from clipboard and fetch (⇧⌘V)")

                Button { fetch() } label: {
                    Group {
                        if isFetching {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("Fetch").fontWeight(.semibold)
                        }
                    }
                    .frame(width: 48, height: 20)
                    .padding(.vertical, 3)
                }
                .prominentGlassButton()
                .buttonBorderShape(.capsule)
                .controlSize(.large)
                .disabled(!urlLooksValid || isFetching || isBatch)
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: urlText.isEmpty)
    }

    private var playlistToggle: some View {
        HStack(spacing: 10) {
            GlassChip(title: "Download entire playlist", symbol: "list.bullet.rectangle", isOn: $options.includePlaylist)
            Text("This link is part of a playlist.").font(.callout).foregroundStyle(.secondary)
        }
        .padding(.leading, 4)
    }

    private func clipboardChip(_ link: String) -> some View {
        Button {
            urlText = link
            fetch()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                Text("Use copied link")
                    .fontWeight(.medium)
                SiteBadge(link: link, compact: true)
                Text(link).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
            }
            .font(.callout)
            .padding(.horizontal, 16).padding(.vertical, 9)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .glass(Capsule(), interactive: true)
        .transition(.scale(scale: 0.9).combined(with: .opacity))
    }

    private func errorBanner(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(text).textSelection(.enabled)
            Spacer()
            Button { withAnimation { errorText = nil } } label: {
                Image(systemName: "xmark").font(.caption.weight(.bold)).frame(width: 20, height: 20)
            }
            .glassCircleButton()
        }
        .font(.callout)
        .card(padding: 14, tint: .orange.opacity(0.25))
    }

    /// Short confirmations, just above the sheet.
    @ViewBuilder
    private var toast: some View {
        if let note = installer.updateNote {
            Label(note, systemImage: "arrow.triangle.2.circlepath.circle.fill")
                .font(.callout.weight(.medium))
                .padding(.horizontal, 16).padding(.vertical, 10)
                .glassBar(cornerRadius: 22)
                .offset(y: -54)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .task {
                    try? await Task.sleep(for: .seconds(5))
                    withAnimation { installer.updateNote = nil }
                }
        } else if addedToast {
            Label("Added to downloads", systemImage: "checkmark.circle.fill")
                .font(.callout.weight(.medium))
                .padding(.horizontal, 16).padding(.vertical, 10)
                .glassBar(cornerRadius: 22)
                .offset(y: -54)
                .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    /// What will be downloaded and how, floating over the artwork.
    private var sheet: some View {
        VStack(alignment: .leading, spacing: 16) {
            if options.mode == .custom, let info, !info.formats.isEmpty {
                FormatList(formats: info.formats, selection: $options.customFormatID)
            }
            if showExtras {
                FittingScroll(maxHeight: 190) {
                    ExtrasPanel(options: $options, sponsorAvailable: sponsorAvailable,
                                showCommand: urlLooksValid || isBatch ? { showCommand = true } : nil)
                }
                .transition(.opacity)
            }
            HStack(spacing: 18) {
                headline
                Spacer(minLength: 0)
                if !isBatch, let size = info?.estimatedSize(for: effectiveOptions) {
                    Text("≈ \(formatBytes(size))")
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .fixedSize()
                        .contentTransition(.numericText())
                        .help("Estimated file size, based on the sizes the site reports")
                        .animation(.snappy, value: size)
                }
                downloadButton
            }
            FlowLayout(spacing: 6) {
                QuickOptions(options: $options, info: info,
                             customAvailable: !isBatch && info != nil && !(info?.isPlaylist ?? false),
                             videoAvailable: !audioOnlySource)
                GlassChip(title: "Extras", symbol: "slider.horizontal.3", isOn: $showExtras)
                    .help("Cover art, subtitles, trimming and more")
                folderButton
            }
        }
        .padding(20)
        .pane()
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: options.mode)
    }

    @ViewBuilder
    private var headline: some View {
        if isBatch {
            Text("\(batchURLs.count) links").font(.title2.weight(.bold))
        } else if isFetching {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("Fetching info…").font(.title3).foregroundStyle(.secondary)
            }
        } else if let info {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    SiteBadge(link: info.pageURL)
                    Text(details(info)).lineLimit(1)
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                Text(info.title)
                    .font(.title2.weight(.bold))
                    .lineLimit(2)
                    .textSelection(.enabled)
            }
        } else {
            Text("Choose a format, then paste a link").font(.title3).foregroundStyle(.secondary)
        }
    }

    private func details(_ info: MediaInfo) -> String {
        var parts: [String] = []
        if let uploader = info.uploader { parts.append(uploader) }
        if info.isPlaylist { parts.append("\(info.entryCount) items") }
        if let duration = info.durationText { parts.append(duration) }
        if let top = info.availableHeights.first { parts.append("Up to \(String(top))p") }
        if let views = info.viewCount { parts.append(views.formatted(.number.notation(.compactName)) + " views") }
        return parts.joined(separator: " · ")
    }

    private var folderButton: some View {
        Button { chooseFolder() } label: {
            Label(settings.outputDirectory.lastPathComponent, systemImage: "folder")
                .font(.callout.weight(.medium))
                .lineLimit(1)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .glass(Capsule(), interactive: true)
        .help("Save to \(settings.outputDirectory.path)")
        .contextMenu {
            Button("Show in Finder") { NSWorkspace.shared.open(settings.outputDirectory) }
            Button("Choose Folder…") { chooseFolder() }
        }
    }

    private var downloadButton: some View {
        Button(action: startDownload) {
            Label(downloadButtonTitle, systemImage: "arrow.down.circle.fill")
                .font(.headline)
                .padding(.horizontal, 8).padding(.vertical, 5)
        }
        .prominentGlassButton()
        .fixedSize()
        .keyboardShortcut(.return, modifiers: [.command])
        .disabled(!canDownload)
        .help("Start download (⌘↩)")
    }

    private var downloadButtonTitle: String {
        if isBatch { return "Download \(batchURLs.count) Links" }
        if options.includePlaylist || (info?.isPlaylist ?? false) {
            guard let info, !info.entries.isEmpty else { return "Download Playlist" }
            let n = chosenEntries.count
            return "Download \(n) \(info.isAlbum ? "Song" : "Item")\(n == 1 ? "" : "s")"
        }
        switch options.mode {
        case .audio: return options.audioFormat == .best ? "Download Audio" : "Download \(options.audioFormat.rawValue.uppercased())"
        default: return "Download"
        }
    }

    private var commandPreview: String {
        let args = YTDLP.downloadArguments(url: batchURLs.first ?? trimmedURL, options: effectiveOptions, formats: info?.formats ?? [], settings: settings)
        return YTDLP.shellCommand(args)
    }

    private var effectiveOptions: DownloadOptions {
        var o = options
        if info?.isPlaylist == true || YTDLP.isCollectionLink(trimmedURL) { o.includePlaylist = true }
        if let info, chosenEntries.count < info.entries.count { o.playlistItems = YTDLP.itemRanges(chosenEntries.map(\.index)) }
        return o
    }

    private var chosenEntries: [PlaylistEntry] {
        info?.entries.filter { !excluded.contains($0.index) && !$0.isUnavailable } ?? []
    }

    private func removeFromBatch(_ url: String) {
        withAnimation { urlText = batchURLs.filter { $0 != url }.joined(separator: "\n") }
    }

    // MARK: Actions

    private func scheduleAutoFetch() {
        // The preview belongs to the link it was fetched for; never let it stand in for another one.
        if trimmedURL != fetchedURL {
            fetchTask?.cancel()
            isFetching = false
            errorText = nil
            fetchedURL = nil
            withAnimation { info = nil }
        }
        if isBatch {
            if options.mode == .custom { options.mode = .video }
            info = nil
            errorText = nil
            isFetching = false
            fetchedURL = nil
            return
        }
        guard settings.autoFetchOnPaste else { return }
        fetchTask?.cancel()
        let current = trimmedURL
        guard urlLooksValid, current != fetchedURL else { return }
        fetchTask = Task {
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled, current == trimmedURL else { return }
            fetch()
        }
    }

    private func fetch() {
        guard urlLooksValid else {
            if !trimmedURL.isEmpty { errorText = "That doesn't look like a valid link." }
            return
        }
        let target = trimmedURL
        let playlist = options.includePlaylist || YTDLP.isCollectionLink(target)
        fetchedURL = target
        errorText = nil
        info = nil
        isFetching = true
        clipboardSuggestion = nil
        dismissedClipboardChange = NSPasteboard.general.changeCount
        fetchTask?.cancel()
        fetchTask = Task {
            do {
                let result = try await YTDLP.fetchInfo(url: target, playlist: playlist, settings: settings)
                guard !Task.isCancelled, target == trimmedURL else { return }
                withAnimation(.spring(duration: 0.35)) {
                    info = result
                    excluded = []
                    options.customFormatID = nil
                    if result.isPlaylist && options.mode == .custom { options.mode = .video }
                    isFetching = false
                }
            } catch {
                guard !Task.isCancelled else { return }
                withAnimation {
                    info = nil
                    errorText = error.localizedDescription
                    isFetching = false
                }
            }
        }
    }

    private func startDownload() {
        guard canDownload else { return }
        if isBatch {
            manager.enqueue(batch: batchURLs.map { ($0, batch.info($0)) }, options: options)
            reset()
        } else {
            manager.enqueue(url: trimmedURL, info: info, options: effectiveOptions)
        }
        withAnimation(.spring) {
            addedToast = true
            showQueue = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
            withAnimation { addedToast = false }
        }
    }

    private func reset() {
        fetchTask?.cancel()
        withAnimation {
            urlText = ""
            info = nil
            fetchedURL = nil
            errorText = nil
            isFetching = false
            options.includePlaylist = false
            options.customFormatID = nil
            if options.mode == .custom { options.mode = .video }
        }
        urlFocused = true
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = settings.outputDirectory
        panel.prompt = "Choose"
        if panel.runModal() == .OK, let url = panel.url {
            settings.outputDirectory = url
        }
    }

    private func checkTools() {
        let missing = installer.missingTools(settings: settings)
        withAnimation(.spring) { missingTools = missing }
    }

    private var dependencyBanner: some View {
        let names = missingTools.map(\.rawValue)
        let needsYTDLP = missingTools.contains(.ytdlp)
        return HStack(alignment: .top, spacing: 14) {
            Image(systemName: "shippingbox.fill")
                .font(.title3)
                .tintedLabel()
                .frame(width: 40, height: 40)
                .glass(Circle(), tint: .orange.opacity(0.9))
            VStack(alignment: .leading, spacing: 8) {
                Text(needsYTDLP ? "One-time setup needed" : "\(names.joined(separator: " & ")) not found")
                    .font(.headline)
                Text(needsYTDLP
                     ? "Grabbit uses yt-dlp to download and ffmpeg to merge video and convert audio. Install them with one click (about 170 MB, checksum-verified)."
                     : "ffmpeg is needed to merge video with audio and to convert to MP3.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                switch installer.phase {
                case .downloading(let tool, let progress):
                    VStack(alignment: .leading, spacing: 4) {
                        ProgressView(value: progress).tint(.orange)
                        Text("Downloading \(tool.rawValue)… \(Int(progress * 100))%")
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: 360)
                case .verifying(let tool):
                    Label("Verifying \(tool.rawValue)…", systemImage: "checkmark.shield")
                        .font(.caption).foregroundStyle(.secondary)
                default:
                    HStack(spacing: 10) {
                        Button {
                            Task { await installer.install(missingTools) }
                        } label: {
                            Label("Install \(names.joined(separator: ", "))", systemImage: "arrow.down.app.fill")
                                .padding(.horizontal, 6).padding(.vertical, 3)
                        }
                        .prominentGlassButton(tint: .orange)
                        .buttonBorderShape(.capsule)
                        .controlSize(.large)

                        if YTDLP.locate("brew") != nil {
                            Button {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString("brew install yt-dlp ffmpeg", forType: .string)
                            } label: {
                                Label("Copy Homebrew command", systemImage: "doc.on.doc")
                            }
                            .glassButton()
                            .buttonBorderShape(.capsule)
                        }
                        SettingsLink { Text("Set Path…") }
                            .glassButton()
                            .buttonBorderShape(.capsule)
                    }
                    if case .failed(let message) = installer.phase {
                        Label(message, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption).foregroundStyle(.red)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .card(padding: 18, tint: .orange.opacity(0.18))
        .transition(.scale(scale: 0.96).combined(with: .opacity))
    }

    private func checkClipboard() {
        guard urlText.isEmpty, NSPasteboard.general.changeCount != dismissedClipboardChange,
              let s = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
              s.count < 500, !s.contains(where: \.isWhitespace), MediaSite.match(s) != nil
        else { return }
        withAnimation { clipboardSuggestion = s }
    }
}

// MARK: - Command sheet

struct CommandSheet: View {
    let command: String
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("yt-dlp command").font(.title2.weight(.semibold))
            Text("This is exactly what Grabbit will run. You can paste it into Terminal.")
                .foregroundStyle(.secondary)
            ScrollView {
                Text(command)
                    .font(.system(.body, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }
            .frame(minHeight: 160)
            .background(.black.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
            HStack {
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(command, forType: .string)
                    withAnimation { copied = true }
                } label: {
                    Label(copied ? "Copied!" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .contentTransition(.symbolEffect(.replace))
                }
                .glassButton().buttonBorderShape(.capsule)
                Button("Done") { dismiss() }
                    .prominentGlassButton().buttonBorderShape(.capsule)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 640)
    }
}
