import SwiftUI

// What the main window shows when a link is more than one thing: an album, a playlist, or several links at once.

/// An album or playlist, with a checkbox for everything in it.
struct PlaylistPane: View {
    let info: MediaInfo
    @Binding var excluded: Set<Int>

    private var selectable: [PlaylistEntry] { info.entries.filter { !$0.isUnavailable } }
    private var allSelected: Bool { selectable.allSatisfy { !excluded.contains($0.index) } }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                if info.isAlbum {
                    Artwork(url: info.thumbnail, width: 76, height: 76, cornerRadius: 14)
                        .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(info.isAlbum ? "Album" : "Playlist").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Text(info.title).font(.headline).lineLimit(2)
                    Text(summary).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Button(allSelected ? "Select None" : "Select All") {
                    excluded = allSelected ? Set(info.entries.map(\.index)) : Set(info.entries.filter(\.isUnavailable).map(\.index))
                }
                .glassButton()
                .buttonBorderShape(.capsule)
                .fixedSize()
            }
            .padding(16)
            ScrollView {
                LazyVStack(spacing: 1) {
                    ForEach(info.entries) { row($0) }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 10)
            }
        }
        .frame(maxWidth: 720)
        .pane(cornerRadius: 24)
    }

    private var summary: String {
        let chosen = selectable.filter { !excluded.contains($0.index) }
        let noun = info.isAlbum ? "songs" : "items"
        var parts = [chosen.count == info.entries.count ? "\(chosen.count) \(noun)" : "\(chosen.count) of \(info.entries.count) \(noun)"]
        let known = chosen.compactMap(\.duration)
        if !known.isEmpty, known.count == chosen.count { parts.append(formatDuration(known.reduce(0, +))) }
        return parts.joined(separator: " · ")
    }

    private func row(_ entry: PlaylistEntry) -> some View {
        let on = !excluded.contains(entry.index) && !entry.isUnavailable
        return Button {
            if on { excluded.insert(entry.index) } else { excluded.remove(entry.index) }
        } label: {
            HStack(spacing: 11) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(on ? AnyShapeStyle(.red) : AnyShapeStyle(.tertiary))
                Text("\(entry.index)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    .frame(minWidth: 20, alignment: .trailing)
                if !info.isAlbum {
                    Artwork(url: entry.thumbnail, symbol: "film", width: 52, height: 30, cornerRadius: 6)
                }
                Text(entry.isUnavailable ? "Unavailable" : entry.title).lineLimit(1)
                Spacer(minLength: 8)
                if let duration = entry.duration {
                    Text(formatDuration(duration)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            .font(.callout)
            .padding(.horizontal, 8).padding(.vertical, info.isAlbum ? 7 : 5)
            .contentShape(Rectangle())
            .opacity(on ? 1 : 0.55)
        }
        .buttonStyle(.plain)
        .disabled(entry.isUnavailable)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Looks up title and artwork for each pasted link, a few at a time.
@MainActor @Observable
final class BatchLoader {
    enum State { case loading, ready(MediaInfo), failed(String) }
    private(set) var states: [String: State] = [:]

    func info(_ url: String) -> MediaInfo? {
        if case .ready(let info) = states[url] { return info }
        return nil
    }

    /// Runs until every link is looked up; cancelled and restarted when the list changes.
    func load(_ urls: [String], settings: AppSettings) async {
        states = states.filter { entry in
            guard urls.contains(entry.key) else { return false }
            if case .loading = entry.value { return false }   // its lookup was cancelled with the previous list
            return true
        }
        let missing = urls.filter { states[$0] == nil }
        guard !missing.isEmpty, (try? await Task.sleep(for: .milliseconds(400))) != nil else { return }
        for url in missing { states[url] = .loading }
        await withTaskGroup(of: Void.self) { group in
            for (i, url) in missing.enumerated() {
                if i >= 3 { await group.next() }
                if Task.isCancelled { break }
                group.addTask { await self.look(up: url, settings: settings) }
            }
        }
    }

    private func look(up url: String, settings: AppSettings) async {
        do {
            let info = try await YTDLP.fetchInfo(url: url, playlist: YTDLP.isCollectionLink(url), settings: settings)
            if !Task.isCancelled { states[url] = .ready(info) }
        } catch {
            if !Task.isCancelled { states[url] = .failed(error.localizedDescription) }
        }
    }
}

/// Several pasted links, each with what it turned out to be.
struct BatchPane: View {
    let urls: [String]
    let loader: BatchLoader
    let remove: (String) -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(urls.count) links").font(.headline)
                    Text("All of them download with the settings below.").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(16)
            ScrollView {
                LazyVStack(spacing: 1) {
                    ForEach(urls, id: \.self) { BatchLinkRow(url: $0, state: loader.states[$0], remove: remove) }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 10)
            }
        }
        .frame(maxWidth: 720)
        .pane(cornerRadius: 24)
    }
}

private struct BatchLinkRow: View {
    let url: String
    let state: BatchLoader.State?
    let remove: (String) -> Void

    var body: some View {
        HStack(spacing: 11) {
            Artwork(url: info?.thumbnail, symbol: MediaSite.match(url)?.symbol ?? "link", width: 64, height: 38, cornerRadius: 8)
            VStack(alignment: .leading, spacing: 2) {
                Text(info?.title ?? url)
                    .font(.callout.weight(info == nil ? .regular : .medium))
                    .lineLimit(1).truncationMode(info == nil ? .middle : .tail)
                HStack(spacing: 5) {
                    if failure != nil { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                    Text(detail).lineLimit(1)
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if case .loading = state { ProgressView().controlSize(.small) }
            Button { remove(url) } label: {
                Image(systemName: "xmark").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                    .frame(width: 24, height: 24).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Remove this link")
            .accessibilityLabel("Remove this link")
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .help(failure ?? url)
    }

    private var info: MediaInfo? { if case .ready(let info) = state { return info } else { return nil } }
    private var failure: String? { if case .failed(let message) = state { return message } else { return nil } }

    private var detail: String {
        if let failure { return failure }
        var parts = [MediaSite.displayName(for: url) ?? "Link"]
        if let info {
            if info.isPlaylist { parts.append("\(info.isAlbum ? "Album" : "Playlist") of \(info.entryCount)") }
            if let duration = info.durationText { parts.append(duration) }
            if let uploader = info.uploader { parts.append(uploader) }
        }
        return parts.joined(separator: " · ")
    }
}
