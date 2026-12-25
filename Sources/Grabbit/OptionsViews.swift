import SwiftUI

// MARK: - Quick options

/// The choices made on nearly every download, as one row of glass controls.
struct QuickOptions: View {
    @Binding var options: DownloadOptions
    let info: MediaInfo?
    var customAvailable: Bool
    /// False for audio-only sources, where the video modes can't produce anything.
    var videoAvailable = true

    var body: some View {
        GlassSegmented(options: DownloadMode.allCases, selection: $options.mode, isAvailable: available) { $0.rawValue }
            .help(videoAvailable ? options.mode.subtitle : "This link is audio only")
        switch options.mode {
        case .video, .videoOnly:
            GlassMenuPicker(options: qualities, selection: $options.quality) { $0.label }
                .help("Quality")
            containerPicker
        case .audio:
            GlassMenuPicker(options: AudioFormat.allCases, selection: $options.audioFormat) {
                $0 == .best ? "Original" : $0.rawValue.uppercased()
            }
            .help("Format")
            if options.audioFormat.isLossy {
                GlassMenuPicker(options: AudioBitrate.allCases, selection: $options.audioBitrate) { $0.label }
                    .help("Bitrate")
            }
        case .custom:
            containerPicker
        }
    }

    private var containerPicker: some View {
        GlassMenuPicker(options: VideoContainer.allCases, selection: $options.container) {
            $0.rawValue.uppercased()
        }
        .help("Container")
    }

    private func available(_ mode: DownloadMode) -> Bool {
        switch mode {
        case .video, .videoOnly: return videoAvailable
        case .custom: return customAvailable
        case .audio: return true
        }
    }

    private var qualities: [VideoQuality] {
        guard let top = info?.availableTiers.first else { return VideoQuality.allCases }
        // Show every tier up to the one that contains the source's top resolution.
        let ceiling = VideoQuality.allCases.filter { $0 != .best && $0.rawValue >= top }.map(\.rawValue).min() ?? top
        return VideoQuality.allCases.filter { $0 == .best || $0.rawValue <= ceiling }
    }
}

// MARK: - Custom format list

struct FormatList: View {
    enum Filter: String, CaseIterable, Sendable { case all = "All", video = "Video", audio = "Audio" }

    let formats: [MediaFormat]
    @Binding var selection: String?
    @State private var filter: Filter = .all

    private var rows: [MediaFormat] {
        formats.reversed().filter {
            switch filter {
            case .all: return true
            case .video: return $0.hasVideo
            case .audio: return !$0.hasVideo && $0.hasAudio
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Pick an exact stream. Video-only streams are merged with the best audio.")
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
                GlassSegmented(options: Filter.allCases, selection: $filter) { $0.rawValue }
            }
            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(rows) { f in row(f) }
                }
                .padding(4)
            }
            .frame(minHeight: 74, maxHeight: 210)
        }
    }

    private func row(_ f: MediaFormat) -> some View {
        let selected = selection == f.id
        return Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { selection = f.id }
        } label: {
            ViewThatFits(in: .horizontal) {
                columns(f, selected: selected, detailed: true)
                columns(f, selected: selected, detailed: false)   // narrow window
            }
            .font(.callout)
            .tintedLabel(selected)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .glass(Capsule(), tint: selected ? Color.red.opacity(0.8) : nil, interactive: true)
    }

    private func columns(_ f: MediaFormat, selected: Bool, detailed: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: f.hasVideo ? (f.hasAudio ? "film" : "video") : "waveform")
                .frame(width: 22)
            Text(f.resolutionLabel).fontWeight(.semibold).frame(width: detailed ? 80 : 66, alignment: .leading)
            Text(f.kindLabel).lineLimit(1).frame(width: detailed ? 100 : 82, alignment: .leading)
            Text(f.ext.uppercased()).frame(width: 50, alignment: .leading)
            Text(f.shortCodec).lineLimit(1).frame(minWidth: detailed ? 90 : 40, alignment: .leading)
            Spacer()
            Text(f.filesize.map(formatBytes) ?? "—").monospacedDigit().frame(width: 80, alignment: .trailing)
            if detailed {
                Text(f.tbr.map { "\(Int($0)) kbps" } ?? "—").monospacedDigit().frame(width: 80, alignment: .trailing)
                Text(f.id).font(.caption.monospaced()).frame(width: 44, alignment: .trailing)
                    .opacity(selected ? 0.8 : 0.4)
            }
        }
    }
}

// MARK: - Extras

/// Everything that isn't needed for every download; opens above the main controls.
struct ExtrasPanel: View {
    @Binding var options: DownloadOptions
    /// SponsorBlock only has data for YouTube.
    var sponsorAvailable = true
    /// Shows the yt-dlp command; nil while there is no link to build one for.
    var showCommand: (() -> Void)?

    private var isVideo: Bool { options.mode != .audio }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            GlassGroup(spacing: 8) {
                FlowLayout(spacing: 8) {
                    GlassChip(title: "Cover art", symbol: "photo", isOn: $options.embedThumbnail)
                    GlassChip(title: "Metadata", symbol: "tag", isOn: $options.embedMetadata)
                    GlassChip(title: "Chapters", symbol: "list.bullet.indent", isOn: $options.embedChapters)
                        .disabled(!isVideo)
                    GlassChip(title: "Skip sponsors", symbol: "forward.end", isOn: $options.sponsorBlock)
                        .disabled(!sponsorAvailable)
                        .help(sponsorAvailable ? "Cut sponsor segments using SponsorBlock" : "SponsorBlock only works for YouTube")
                    GlassChip(title: "Subtitles", symbol: "captions.bubble", isOn: $options.subtitles)
                        .disabled(!isVideo)
                    GlassChip(title: "Trim", symbol: "scissors", isOn: $options.trimEnabled)
                    if options.mode == .video || options.mode == .videoOnly {
                        GlassChip(title: "Prefer H.264 / AAC", symbol: "play.rectangle", isOn: $options.preferH264)
                    }
                }
            }

            if options.subtitles && isVideo {
                HStack(spacing: 10) {
                    Label("Languages", systemImage: "globe").fontWeight(.medium)
                    GlassField(placeholder: "en.*", text: $options.subtitleLangs, width: 150)
                        .help("Comma separated, regex allowed — e.g. en.*,es,fr")
                    GlassChip(title: "Auto-generated", symbol: "wand.and.stars", isOn: $options.autoSubs)
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            if options.trimEnabled {
                HStack(spacing: 10) {
                    Label("Section", systemImage: "timeline.selection").fontWeight(.medium)
                    GlassField(placeholder: "Start", text: $options.trimStart, width: 100, monospaced: true)
                    Image(systemName: "arrow.right").foregroundStyle(.secondary)
                    GlassField(placeholder: "End", text: $options.trimEnd, width: 100, monospaced: true)
                    Text("HH:MM:SS").font(.caption).foregroundStyle(.secondary)
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(hint)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("Show Command") { showCommand?() }
                    .buttonStyle(.link)
                    .fixedSize()
                    .disabled(showCommand == nil)
                    .help("Show the yt-dlp command that will run")
            }
            .font(.caption)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var hint: String {
        switch options.mode {
        case .custom: return "The container is used when separate video and audio streams are merged."
        case .video, .videoOnly:
            if options.container == .mov {
                return "MOV only holds H.264, which YouTube offers up to 1080p. Choose MP4 or MKV for 4K."
            }
            return options.preferH264
                ? "H.264 plays everywhere (QuickTime, iPhone, Final Cut). YouTube only offers it up to 1080p."
                : "Above 1080p, videos often come as VP9 or AV1, which QuickTime can't always play."
        case .audio:
            switch options.audioFormat {
            case .mp3: return "MP3 works on every device. 320 kbps is the highest MP3 bitrate."
            case .m4a: return "AAC in M4A — great for Apple Music & iPhone. Often no re-encode needed."
            case .opus: return "Opus is YouTube's native audio codec — smallest files, excellent quality."
            case .flac: return "Lossless container. Most sites stream lossy audio, so this won't add quality."
            case .wav: return "Uncompressed PCM — large files, ideal for editing in a DAW."
            case .best: return "Keeps the site's original audio stream without re-encoding."
            }
        }
    }
}

/// Wraps chips onto new lines as needed.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(proposal.width ?? .infinity, subviews)
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(bounds.width, subviews) {
            var x = bounds.minX
            for i in row.indices {
                let size = subviews[i].sizeThatFits(.unspecified)
                subviews[i].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row { var indices: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(_ maxWidth: CGFloat, _ subviews: Subviews) -> [Row] {
        var rows: [Row] = [Row()]
        for i in subviews.indices {
            let size = subviews[i].sizeThatFits(.unspecified)
            let extra = rows[rows.count - 1].indices.isEmpty ? size.width : size.width + spacing
            if rows[rows.count - 1].width + extra > maxWidth, !rows[rows.count - 1].indices.isEmpty {
                rows.append(Row())
            }
            let isFirst = rows[rows.count - 1].indices.isEmpty
            rows[rows.count - 1].indices.append(i)
            rows[rows.count - 1].width += isFirst ? size.width : size.width + spacing
            rows[rows.count - 1].height = max(rows[rows.count - 1].height, size.height)
        }
        return rows
    }
}
