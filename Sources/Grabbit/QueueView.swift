import AppKit
import SwiftUI

// MARK: - Playing downloads

extension DownloadItem {
    /// What this download can play: every song of an album in order, or just the file.
    var tracks: [Track] {
        let source = MediaSite.displayName(for: url) ?? ""
        guard outputFiles.count > 1 else {
            return outputFiles.map { Track(url: $0, title: fileTitle($0), source: source, artwork: artwork(for: $0), group: id) }
        }
        return outputFiles.enumerated()
            .sorted { (entryIndexes[$0.element.path] ?? $0.offset, $0.offset) < (entryIndexes[$1.element.path] ?? $1.offset, $1.offset) }
            .map { Track(url: $0.element, title: fileTitle($0.element), source: title, artwork: artwork(for: $0.element), group: id) }
    }

    private func entry(for file: URL) -> PlaylistEntry? {
        entryIndexes[file.path].flatMap { index in entries.first { $0.index == index } }
    }

    private func artwork(for file: URL) -> URL? { entry(for: file)?.thumbnail ?? thumbnail }

    private func fileTitle(_ file: URL) -> String {
        guard isCollection else { return title }
        // "003 - Song.mp3" → "Song"
        let entry = entry(for: file)
        if let entry, entry.isGuess != true { return entry.title }
        return file.deletingPathExtension().lastPathComponent
            .replacingOccurrences(of: #"^\d{2,4} - "#, with: "", options: .regularExpression)
    }

    var isMusic: Bool { options.mode == .audio || outputFiles.first.map { Track(url: $0, title: "").isAudio } == true }

    /// One line of an album's track list, whether or not it has been downloaded yet.
    struct Line: Identifiable {
        enum State { case waiting, active, done, missing }
        let id: Int
        let title: String
        let track: Track?
        let state: State
    }

    var lines: [Line] {
        let tracks = tracks
        guard !entries.isEmpty else {
            return tracks.enumerated().map { Line(id: $0.offset + 1, title: $0.element.title, track: $0.element, state: .done) }
        }
        let byIndex = Dictionary(tracks.compactMap { t in entryIndexes[t.url.path].map { ($0, t) } }, uniquingKeysWith: { a, _ in a })
        let position = playlistIndex.flatMap { current in entries.firstIndex { $0.index == current } } ?? -1
        return entries.enumerated().map { i, entry in
            let track = byIndex[entry.index]
            let state: Line.State = track != nil ? .done
                : status.isDone || i < position ? .missing
                : status.isActive && i == position ? .active : .waiting
            return Line(id: entry.index, title: track?.title ?? entry.title, track: track, state: state)
        }
    }
}

// MARK: - Downloads tab

struct QueueView: View {
    enum Filter: String, CaseIterable { case all = "All", video = "Video", music = "Music" }

    @Environment(DownloadManager.self) private var manager
    @Environment(AppSettings.self) private var settings
    @Environment(Player.self) private var player
    @State private var filter = Filter.all
    @State private var searching = false
    @State private var query = ""
    @FocusState private var searchFocused: Bool
    @Namespace private var filterSpace

    /// A download on its own, or links that were pasted together (in the order they were pasted).
    private struct Group: Identifiable {
        let id: UUID
        var items: [DownloadItem]
        var isPending: Bool { items.contains { !$0.status.isDone } }
        var needsAttention: Bool { items.allSatisfy { $0.status.needsAttention } }
    }

    private struct Section: Identifiable {
        let title: String
        var groups: [Group]
        var id: String { title }
    }

    var body: some View {
        VStack(spacing: 0) {
            if manager.items.isEmpty {
                ContentUnavailableView {
                    Label("No downloads yet", systemImage: "arrow.down.circle.dotted")
                } description: {
                    Text("Downloads you start will appear here with live progress.")
                }
                .frame(maxHeight: .infinity)
            } else {
                header
                list
            }
        }
    }

    // MARK: Header

    private var header: some View {
        VStack(spacing: 10) {
            HStack(spacing: 4) {
                HStack(spacing: 4) {
                    ForEach(Filter.allCases, id: \.self) { f in
                        Button { withAnimation(.pill) { filter = f } } label: {
                            Text(f.rawValue).fontWeight(.semibold).hidden()
                                .overlay {
                                    Text(f.rawValue)
                                        .fontWeight(filter == f ? .semibold : .regular)
                                        .foregroundStyle(filter == f ? .primary : .secondary)
                                }
                                .font(.callout)
                                .padding(.horizontal, 11).padding(.vertical, 5)
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(f.rawValue)
                        .accessibilityAddTraits(filter == f ? .isSelected : [])
                        .pillSlot(f, in: filterSpace)
                    }
                }
                .slidingPill(at: filter, in: filterSpace) { Capsule().fill(.primary.opacity(0.12)) }
                Spacer()
                GlassGroup(spacing: 8) {
                    HStack(spacing: 8) {
                        RoundGlassButton(symbol: searching ? "xmark" : "magnifyingglass", help: searching ? "Close search" : "Search downloads", size: 30) {
                            withAnimation(.snappy) { searching.toggle() }
                            query = ""
                            searchFocused = searching
                        }
                        RoundGlassButton(symbol: "folder", help: "Open download folder", size: 30) {
                            NSWorkspace.shared.open(settings.outputDirectory)
                        }
                        actionsMenu
                    }
                }
            }
            if searching {
                TextField("Search by title or site", text: $query)
                    .textFieldStyle(.plain)
                    .focused($searchFocused)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .glass(Capsule())
                    .onExitCommand { withAnimation(.snappy) { searching = false; query = "" } }
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 14)
        .padding(.bottom, 8)
    }

    private var actionsMenu: some View {
        DropdownButton(name: "More", sections: {
            [[.init(title: "Play All", symbol: "play.fill", isEnabled: !playable.isEmpty) { play(from: nil) }],
             [.init(title: "Retry Failed", symbol: "arrow.clockwise",
                    isEnabled: manager.items.contains { $0.status.needsAttention || $0.missed > 0 }) { manager.retryFailed() },
              .init(title: "Clear Finished", symbol: "checkmark.circle",
                    isEnabled: manager.items.contains { $0.status.isDone }) { withAnimation { manager.clearFinished() } }],
             [.init(title: "Cancel All", symbol: "xmark", isDestructive: true, isEnabled: manager.pendingCount > 0) { manager.cancelAll() }]]
        }) {
            Image(systemName: "ellipsis")
                .font(.system(size: 11.5, weight: .semibold))
                .frame(width: 30, height: 30)
                .contentShape(Circle())
        }
        .glass(Circle(), interactive: true)
    }

    // MARK: List

    @ViewBuilder
    private var list: some View {
        let sections = sections
        if sections.isEmpty {
            ContentUnavailableView {
                Label(query.isEmpty ? "No \(filter.rawValue.lowercased()) here yet" : "No matches", systemImage: "magnifyingglass")
            } description: {
                Text(query.isEmpty ? "Switch to All to see every download." : "Nothing in this list matches “\(query)”.")
            }
            .frame(maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(sections) { section in
                        HStack {
                            Text(section.title)
                            Spacer()
                            if section.title == Self.inProgress { Text(progressSummary) }
                        }
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.top, 8)
                        ForEach(section.groups) { group in
                            row(for: group)
                                .transition(.asymmetric(insertion: .move(edge: .top).combined(with: .opacity), removal: .opacity))
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 12)
                .animation(.spring(duration: 0.35), value: sections.map { $0.groups.map(\.id) })
            }
        }
    }

    @ViewBuilder
    private func row(for group: Group) -> some View {
        if group.items.count > 1 {
            BatchRow(items: group.items) { play(from: $0) }
        } else if let item = group.items.first {
            DownloadRow(item: item) { play(from: $0) }
        }
    }

    private static let inProgress = "In progress"

    private var progressSummary: String {
        var parts: [String] = []
        if manager.pendingCount > 1, let overall = manager.overallProgress { parts.append("\(Int(overall * 100))% of \(manager.pendingCount)") }
        if manager.totalSpeed > 0 { parts.append(formatBytes(Int64(manager.totalSpeed)) + "/s") }
        return parts.joined(separator: " · ")
    }

    private var visible: [DownloadItem] {
        manager.items.filter { item in
            switch filter {
            case .all: break
            case .video: if item.isMusic { return false }
            case .music: if !item.isMusic { return false }
            }
            guard !query.isEmpty else { return true }
            return item.title.localizedCaseInsensitiveContains(query)
                || (MediaSite.displayName(for: item.url) ?? "").localizedCaseInsensitiveContains(query)
        }
    }

    private var groups: [Group] {
        var result: [Group] = []
        for item in visible {
            if let batch = item.batch, let i = result.firstIndex(where: { $0.id == batch }) {
                result[i].items.insert(item, at: 0)   // the list is newest first; a batch reads top to bottom
            } else {
                result.append(Group(id: item.batch ?? item.id, items: [item]))
            }
        }
        return result
    }

    private var sections: [Section] {
        let groups = groups
        var result = [
            Section(title: Self.inProgress, groups: groups.filter(\.isPending)),
            Section(title: "Needs attention", groups: groups.filter(\.needsAttention)),
        ].filter { !$0.groups.isEmpty }
        for group in groups where !group.isPending && !group.needsAttention {
            let day = Self.dayLabel(group.items[0].createdAt)
            if let i = result.firstIndex(where: { $0.title == day }) {
                result[i].groups.append(group)
            } else {
                result.append(Section(title: day, groups: [group]))
            }
        }
        return result
    }

    private static func dayLabel(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        if let week = calendar.date(byAdding: .day, value: -6, to: calendar.startOfDay(for: .now)), date >= week {
            return date.formatted(.dateTime.weekday(.wide))
        }
        return date.formatted(.dateTime.month(.wide).year())
    }

    // MARK: Playback

    /// Everything finished in the list as it is shown now, top to bottom.
    private var playable: [Track] {
        sections.flatMap(\.groups).flatMap(\.items).filter(\.status.isDone).flatMap(\.tracks)
        .filter { FileManager.default.fileExists(atPath: $0.url.path) }
    }

    private func play(from track: Track?) {
        let tracks = playable
        player.play(tracks, startingAt: track.flatMap { t in tracks.firstIndex { $0.url == t.url && $0.group == t.group } } ?? 0)
    }
}

// MARK: - Links pasted together

private struct BatchRow: View {
    @Environment(DownloadManager.self) private var manager
    let items: [DownloadItem]
    let play: (Track) -> Void
    @State private var open: Bool?

    private var done: Int { items.filter(\.status.isDone).count }
    private var failed: Int { items.filter { $0.status.needsAttention || $0.missed > 0 }.count }
    private var isPending: Bool { done < items.count }
    private var isOpen: Bool { open ?? true }
    private var firstTrack: Track? {
        items.lazy.filter(\.status.isDone).flatMap(\.tracks).first { FileManager.default.fileExists(atPath: $0.url.path) }
    }

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 11) {
                covers
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(items.count) links").font(.callout.weight(.semibold))
                    Text(summary).font(.caption.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Button { withAnimation(.snappy) { open = !isOpen } } label: {
                    Image(systemName: "chevron.right")
                        .font(.callout.weight(.semibold)).foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                        .frame(width: 24, height: 28).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(isOpen ? "Hide links" : "Show links")
                .accessibilityLabel(isOpen ? "Hide links" : "Show links")
                DropdownButton(name: "More for these links", help: "More", sections: { menuSections }) {
                    Image(systemName: "ellipsis")
                        .font(.callout.weight(.semibold)).foregroundStyle(.secondary)
                        .frame(width: 24, height: 28).contentShape(Rectangle())
                }
            }
            .padding(8)
            .contextMenu { ContextMenuItems(sections: menuSections) }
            if isPending {
                GlassProgressBar(value: items.reduce(0) { $0 + ($1.status.isDone ? 1 : $1.fraction) } / Double(items.count), tint: .red)
                    .padding(.horizontal, 8).padding(.bottom, 4)
            }
            if isOpen {
                ForEach(items) { DownloadRow(item: $0, play: play) }
            }
        }
        .padding(4)
        .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var covers: some View {
        ZStack {
            ForEach(Array(items.prefix(3).enumerated().reversed()), id: \.element.id) { i, item in
                Artwork(url: item.thumbnail, symbol: item.options.mode.symbol, width: 44, height: 34, cornerRadius: 8)
                    .rotationEffect(.degrees(Double(i) * 7 - 5))
                    .offset(x: CGFloat(i) * 9 - 9)
                    .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
            }
        }
        .frame(width: 74, height: 48)
    }

    private var summary: String {
        if isPending { return "\(done) of \(items.count) done" }
        return failed > 0 ? "\(failed) with problems" : "Pasted together"
    }

    private var menuSections: [[Dropdown.Item]] {
        var first: [Dropdown.Item] = []
        if let firstTrack { first.append(.init(title: "Play", symbol: "play.fill") { play(firstTrack) }) }
        if failed > 0 {
            first.append(.init(title: "Retry Failed", symbol: "arrow.clockwise") {
                items.filter { $0.status.needsAttention || $0.missed > 0 }.forEach(manager.retry)
            })
        }
        first.append(.init(title: "Copy Links", symbol: "link") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(items.map(\.url).joined(separator: "\n"), forType: .string)
        })
        let last: Dropdown.Item = isPending
            ? .init(title: "Cancel the Rest", symbol: "xmark", isDestructive: true) { items.filter { !$0.status.isDone }.forEach(manager.cancel) }
            : .init(title: "Remove from List", symbol: "minus.circle") { items.forEach(manager.remove) }
        return [first, [last]]
    }
}

// MARK: - Row

struct DownloadRow: View {
    @Environment(DownloadManager.self) private var manager
    @Environment(Player.self) private var player
    let item: DownloadItem
    /// Plays a track and lines up the rest of the list behind it.
    let play: (Track) -> Void
    @State private var showLog = false
    /// nil until toggled by hand: an album is open while it downloads and closed afterwards.
    @State private var tracksOpen: Bool?
    @State private var showAllTracks = false
    @State private var hovering = false
    /// Which files are still there and how big they are; nil until checked.
    @State private var facts: (files: [URL], bytes: Int64)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 11) {
                thumbnail
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(isCurrent ? AnyShapeStyle(.red) : AnyShapeStyle(.primary))
                        .lineLimit(2)
                    detail
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 0) { accessory }
            }
            switch item.status {
            case .downloading: GlassProgressBar(value: item.isLive ? nil : item.fraction, tint: .red)
            case .processing: GlassProgressBar(value: item.isCollection ? item.fraction : nil, tint: item.isCollection ? .red : .purple)
            default: EmptyView()
            }
            if showTracks, item.isCollection { trackList }
        }
        .padding(8)
        .background(background, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .animation(.easeOut(duration: 0.15), value: hovering)
        .onHover { hovering = $0 }
        .contextMenu { ContextMenuItems(sections: menuSections) }
        .sheet(isPresented: $showLog) { LogSheet(item: item) }
        .onTapGesture(count: 2) { playOrPause() }
        .onDrag {
            // Drag a finished download straight into Finder, Mail, Final Cut, etc.
            guard let f = files.last else { return NSItemProvider() }
            return NSItemProvider(contentsOf: f) ?? NSItemProvider()
        }
        .task(id: item.outputFiles) { checkFiles() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in checkFiles() }
    }

    private var background: Color {
        if !item.status.isDone { return .primary.opacity(0.09) }
        if item.status.needsAttention { return .orange.opacity(hovering ? 0.2 : 0.13) }
        return .primary.opacity(isCurrent ? 0.1 : hovering ? 0.07 : 0)
    }

    // MARK: Files

    private func checkFiles() {
        let there = item.outputFiles.filter { FileManager.default.fileExists(atPath: $0.path) }
        let bytes = there.reduce(Int64(0)) { sum, file in
            // A fresh URL, because URLs cache their size.
            sum + Int64((try? URL(fileURLWithPath: file.path).resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        facts = (there, bytes)
    }

    private var files: [URL] { facts?.files ?? item.outputFiles }
    private var isFinished: Bool { if case .finished = item.status { return true } else { return false } }
    /// Also what was saved before a playlist was cancelled or failed.
    private var canPlay: Bool { item.status.isDone && !files.isEmpty }
    private var showTracks: Bool { tracksOpen ?? !item.status.isDone }
    private var isMissing: Bool { isFinished && !item.outputFiles.isEmpty && files.isEmpty }
    private var isCurrent: Bool { player.track?.group == item.id }

    private func playOrPause() {
        guard canPlay else { return }
        if isCurrent {
            player.toggle()
        } else if let first = item.tracks.first(where: { files.contains($0.url) }) {
            play(first)
        }
    }

    // MARK: Pieces

    /// Albums and playlists are square with the edges of more covers behind them.
    @ViewBuilder
    private var cover: some View {
        let symbol = item.options.mode.symbol
        if item.isCollection {
            Artwork(url: item.thumbnail, symbol: symbol, width: 60, height: 60, cornerRadius: 12)
                .background(alignment: .top) {
                    ZStack(alignment: .top) {
                        RoundedRectangle(cornerRadius: 9, style: .continuous).fill(.primary.opacity(0.16))
                            .frame(width: 42, height: 20).offset(y: -8)
                        RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.primary.opacity(0.28))
                            .frame(width: 51, height: 20).offset(y: -4)
                    }
                }
                .padding(.top, 8)
                .padding(.horizontal, 7)
        } else {
            Artwork(url: item.thumbnail, symbol: symbol, width: 74, height: 48, cornerRadius: 11)
        }
    }

    private var thumbnail: some View {
        Button(action: playOrPause) {
            cover
                .overlay {
                    if canPlay, hovering || isCurrent {
                        ZStack {
                            Color.black.opacity(0.45)
                            Image(systemName: isCurrent && player.isPlaying ? (hovering ? "pause.fill" : "waveform") : "play.fill")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(.white)
                                .contentTransition(.symbolEffect(.replace))
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                        .padding(.top, item.isCollection ? 8 : 0)
                        .padding(.horizontal, item.isCollection ? 7 : 0)
                    }
                }
                .opacity(isMissing ? 0.4 : 1)
        }
        .buttonStyle(.plain)
        .disabled(!canPlay)
        .help(isCurrent && player.isPlaying ? "Pause" : "Play")
        .accessibilityLabel(isCurrent && player.isPlaying ? "Pause \(item.title)" : "Play \(item.title)")
    }

    @ViewBuilder
    private var detail: some View {
        switch item.status {
        case .queued: caption("Waiting")
        case .downloading: caption(progressText).monospacedDigit()
        case .processing(let what): caption(what + "…")
        case .failed(let message): Text(message).font(.caption).foregroundStyle(.secondary).lineLimit(3).textSelection(.enabled)
        case .cancelled: caption("Cancelled")
        case .finished where isMissing: caption("File was moved or deleted")
        case .finished:
            HStack(spacing: 5) {
                Image(systemName: MediaSite.match(item.url)?.symbol ?? "globe")
                    .foregroundStyle(MediaSite.match(item.url)?.tint ?? .secondary)
                caption(finishedText)
            }
            .font(.caption)
            if item.missed > 0 {
                Label("\(item.missed) missing", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.orange).lineLimit(1)
                    .help("Couldn't be downloaded. Open the list to see which, or use Retry to try again.")
            }
        }
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary).lineLimit(1)
    }

    @ViewBuilder
    private var accessory: some View {
        if !item.status.isDone {
            plainButton(item.isLive ? "stop.circle" : "xmark", help: item.isLive ? "Stop and save" : "Cancel") { manager.cancel(item) }
        } else if item.status.needsAttention || isMissing || item.missed > 0 {
            plainButton("arrow.clockwise", help: isMissing ? "Download again" : "Retry") { manager.retry(item) }
        }
        if item.isCollection {
            plainButton("chevron.right", help: showTracks ? "Hide tracks" : "Show tracks") {
                withAnimation(.snappy) { tracksOpen = !showTracks }
            }
            .rotationEffect(.degrees(showTracks ? 90 : 0))
        }
        DropdownButton(name: "More for \(item.title)", help: "More", sections: { menuSections }) {
            Image(systemName: "ellipsis")
                .font(.callout.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 24, height: 28)
                .contentShape(Rectangle())
        }
    }

    private func plainButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.callout.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 24, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }

    private var trackList: some View {
        let lines = item.lines
        // A long playlist stays short, around what is downloading now.
        let limit = 8
        let current = lines.firstIndex { $0.state == .active } ?? 0
        let start = showAllTracks || lines.count <= limit ? 0 : min(max(0, current - 3), lines.count - limit)
        let shown = showAllTracks ? lines[...] : lines[start..<min(lines.count, start + limit)]
        return VStack(alignment: .leading, spacing: 0) {
            if lines.isEmpty { caption("Looking up what's in it…").padding(.leading, 8) }
            ForEach(shown) { trackLine($0) }
            if lines.count > limit {
                Button(showAllTracks ? "Show fewer" : "Show all \(lines.count)") { withAnimation(.snappy) { showAllTracks.toggle() } }
                    .buttonStyle(.plain)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 32).padding(.vertical, 5)
            }
        }
        .transition(.opacity)
    }

    private func trackLine(_ line: DownloadItem.Line) -> some View {
        let current = isCurrent && line.track != nil && player.url == line.track?.url
        let there = line.track.map { files.contains($0.url) } ?? false
        return Button {
            guard let track = line.track else { return }
            if current { player.toggle() } else { play(track) }
        } label: {
            HStack(spacing: 10) {
                Group {
                    if current { PlayingIndicator() } else { Text("\(line.id)").foregroundStyle(.tertiary) }
                }
                .font(.caption.monospacedDigit())
                .frame(width: 22, alignment: .trailing)
                Text(line.title)
                    .font(.callout.weight(current ? .semibold : .regular))
                    .foregroundStyle(there || line.state == .active ? .primary : .secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                switch line.state {
                case .active: Text("\(Int(item.progress * 100))%").font(.caption.monospacedDigit()).foregroundStyle(.red)
                case .missing: Image(systemName: "exclamationmark.circle").foregroundStyle(.orange).help("Not downloaded")
                case .done where !item.status.isDone: Image(systemName: "checkmark").font(.caption).foregroundStyle(.green)
                case .done, .waiting: EmptyView()
                }
            }
            .padding(.vertical, 5)
            .padding(.trailing, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!there)
    }

    private var menuSections: [[Dropdown.Item]] {
        var file: [Dropdown.Item] = []
        if canPlay {
            let playing = isCurrent && player.isPlaying
            file = [
                .init(title: playing ? "Pause" : "Play", symbol: playing ? "pause.fill" : "play.fill", action: playOrPause),
                .init(title: "Open in Default App", symbol: "arrow.up.forward.app") {
                    if isCurrent { player.pause() }   // don't play the same file twice
                    files.forEach { NSWorkspace.shared.open($0) }
                },
                .init(title: "Show in Finder", symbol: "folder") { NSWorkspace.shared.activateFileViewerSelecting(files) },
            ]
        }
        var link: [Dropdown.Item] = [.init(title: "Copy Link", symbol: "link") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(item.url, forType: .string)
        }]
        if let page = URL(string: item.url) {
            link.append(.init(title: "Open Web Page", symbol: "safari") { NSWorkspace.shared.open(page) })
        }
        // Logs only last until the app quits.
        link.append(.init(title: "Show Log…", symbol: "text.alignleft", isEnabled: !item.log.isEmpty) { showLog = true })

        var state: [Dropdown.Item]
        if item.status.isDone {
            state = [
                .init(title: isFinished ? "Download Again" : "Retry", symbol: "arrow.clockwise") { manager.retry(item) },
                .init(title: "Remove from List", symbol: "minus.circle") { manager.remove(item) },
            ]
            if canPlay {
                state.append(.init(title: "Move to Trash", symbol: "trash", isDestructive: true) {
                    let doomed = files
                    manager.remove(item)
                    NSWorkspace.shared.recycle(doomed)
                })
            }
        } else if item.isLive {
            state = [.init(title: "Stop and Save", symbol: "stop.circle") { manager.cancel(item) }]
        } else {
            state = [.init(title: "Cancel Download", symbol: "xmark", isDestructive: true) { manager.cancel(item) }]
        }
        return [file, link, state]
    }

    // MARK: Text

    private var progressText: String {
        if item.isLive { return item.isStopping ? "Stopping…" : "Recording live" }
        var parts: [String] = []
        if item.isCollection {
            let total = item.entries.isEmpty ? item.playlistCount ?? 0 : item.entries.count
            let position = item.entries.firstIndex { $0.index == item.playlistIndex }.map { $0 + 1 } ?? item.playlistIndex ?? 1
            if total > 0 { parts.append("\(position) of \(total)") }
        } else {
            parts.append("\(Int(item.progress * 100))%")
        }
        if let s = item.speed, s > 0 { parts.append(formatBytes(Int64(s)) + "/s") }
        if let e = item.eta { parts.append(formatDuration(Double(e)) + " left") }
        return parts.joined(separator: " · ")
    }

    private var finishedText: String {
        var parts: [String] = []
        if let site = MediaSite.displayName(for: item.url) { parts.append(site) }
        if item.isCollection {
            let n = files.count, noun = item.isMusic ? "song" : "video"
            parts.append("\(n) \(noun)\(n == 1 ? "" : "s")")
        }
        else if let ext = files.last?.pathExtension, !ext.isEmpty { parts.append(ext.uppercased()) }
        if let bytes = facts?.bytes, bytes > 0 { parts.append(formatBytes(bytes)) }
        return parts.joined(separator: " · ")
    }
}

struct LogSheet: View {
    let item: DownloadItem
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Log — \(item.title)").font(.headline).lineLimit(1)
            ScrollView {
                Text(item.log.joined(separator: "\n"))
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .background(.black.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
            HStack {
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(item.log.joined(separator: "\n"), forType: .string)
                }
                .glassButton().buttonBorderShape(.capsule)
                Spacer()
                Button("Done") { dismiss() }
                    .prominentGlassButton().buttonBorderShape(.capsule)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 700, height: 440)
    }
}

/// A capsule progress bar: a glass track with a tinted, glowing fill. `nil` = indeterminate.
struct GlassProgressBar: View {
    let value: Double?
    var tint: Color = .red
    @State private var phase: CGFloat = -0.4

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(.primary.opacity(0.08))
                if let value {
                    Capsule()
                        .fill(LinearGradient(colors: [tint.opacity(0.75), tint], startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(8, w * min(max(value, 0), 1)))
                        .shadow(color: tint.opacity(0.5), radius: 4)
                        .animation(.spring(response: 0.4, dampingFraction: 0.9), value: value)
                } else {
                    Capsule()
                        .fill(LinearGradient(colors: [tint.opacity(0), tint, tint.opacity(0)], startPoint: .leading, endPoint: .trailing))
                        .frame(width: w * 0.4)
                        .offset(x: w * phase)
                        .onAppear {
                            withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) { phase = 1.0 }
                        }
                }
            }
            .clipShape(Capsule())
        }
        .frame(height: 6)
        .overlay(Capsule().stroke(.white.opacity(0.15), lineWidth: 0.5))
    }
}
