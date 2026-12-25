import Foundation

enum YTDLPError: LocalizedError {
    case notInstalled
    case badOutput(String)
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .notInstalled:
            return "yt-dlp was not found. Install it with `brew install yt-dlp ffmpeg`, or set its path in Settings."
        case .badOutput(let msg), .failed(let msg):
            return msg
        }
    }
}

/// Locating the binaries and building yt-dlp invocations.
enum YTDLP {
    /// GUI apps don't inherit the shell PATH, so look in the usual install locations.
    static let searchDirectories: [String] = {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        // Tools installed from inside the app live in Application Support and are checked last,
        // so an existing Homebrew install always wins.
        let managed = AppSettings.supportDirectory.appendingPathComponent("bin").path
        return ["/opt/homebrew/bin", "/usr/local/bin", "\(home)/.local/bin", "\(home)/bin", "/opt/local/bin", "/usr/bin", managed]
    }()

    static func locate(_ name: String, override: String? = nil) -> String? {
        if let override, !override.isEmpty, FileManager.default.isExecutableFile(atPath: override) {
            return override
        }
        for dir in searchDirectories {
            let path = (dir as NSString).appendingPathComponent(name)
            if FileManager.default.isExecutableFile(atPath: path) { return path }
        }
        return nil
    }

    static var environment: [String: String] {
        var env = ProcessInfo.processInfo.environment
        let existing = env["PATH"] ?? ""
        env["PATH"] = (searchDirectories + [existing]).joined(separator: ":")
        env["PYTHONUNBUFFERED"] = "1"
        env["PYTHONIOENCODING"] = "utf-8"
        env["LC_ALL"] = "en_US.UTF-8"
        return env
    }

    // MARK: Running one-shot commands

    struct Output {
        let status: Int32
        let stdout: Data
        let stderr: String
    }

    static func run(_ executable: String, _ args: [String], extraEnvironment: [String: String] = [:]) async throws -> Output {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = args
        process.environment = environment.merging(extraEnvironment) { _, new in new }
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        process.standardInput = FileHandle.nullDevice

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Output, Error>) in
                do { try process.run() } catch { cont.resume(throwing: error); return }
                DispatchQueue.global(qos: .userInitiated).async {
                    // Drain both pipes concurrently so a large JSON blob can't deadlock the child.
                    var errData = Data()
                    let group = DispatchGroup()
                    group.enter()
                    DispatchQueue.global().async {
                        errData = err.fileHandleForReading.readDataToEndOfFile()
                        group.leave()
                    }
                    let outData = out.fileHandleForReading.readDataToEndOfFile()
                    group.wait()
                    process.waitUntilExit()
                    cont.resume(returning: Output(
                        status: process.terminationStatus,
                        stdout: outData,
                        stderr: String(decoding: errData, as: UTF8.self)
                    ))
                }
            }
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
    }

    static func fetchInfo(url: String, playlist: Bool, settings: AppSettings) async throws -> MediaInfo {
        guard let bin = locate("yt-dlp", override: settings.ytdlpPath) else { throw YTDLPError.notInstalled }
        var args = ["-J", "--flat-playlist", "--no-warnings", playlist ? "--yes-playlist" : "--no-playlist"]
        args += cookieArgs(settings)
        args.append(url)
        let result = try await run(bin, args)
        guard result.status == 0 else {
            let raw = lastError(in: result.stderr) ?? "yt-dlp exited with code \(result.status)"
            throw YTDLPError.failed(explain(raw, link: url, settings: settings))
        }
        var info = try MediaInfo.parse(result.stdout)
        if info.pageURL.isEmpty { info.pageURL = url }
        return info
    }

    static func version(settings: AppSettings) async -> String? {
        guard let bin = locate("yt-dlp", override: settings.ytdlpPath),
              let out = try? await run(bin, ["--version"]), out.status == 0 else { return nil }
        return String(decoding: out.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Pulls every http(s) link out of arbitrary pasted text.
    static func extractURLs(from text: String) -> [String] {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return [] }
        var seen = Set<String>()
        return detector.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            guard let url = match.url, ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
            let s = url.absoluteString
            return seen.insert(s).inserted ? s : nil
        }
    }

    static func lastError(in text: String) -> String? {
        let lines = text.split(whereSeparator: \.isNewline).map(String.init)
        if let err = lines.last(where: { $0.hasPrefix("ERROR:") }) {
            return err.replacingOccurrences(of: "ERROR: ", with: "")
        }
        return lines.last(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty })
    }

    /// Adds a plain-language next step to the yt-dlp errors people actually hit on social sites.
    static func explain(_ raw: String, link: String, settings: AppSettings) -> String {
        let text = raw.lowercased()
        let site = MediaSite.displayName(for: link) ?? "the site"
        if text.contains("unsupported url") {
            return "This link isn't something yt-dlp can download. Make sure it points at a single video, track or playlist page."
        }
        if text.contains("drm") {
            return "This one is copy-protected (DRM), so it can't be downloaded."
        }
        let needsLogin = ["login required", "log in", "sign in", "cookies", "registered users", "private",
                          "members-only", "age-restricted", "rate-limit", "not available to you"]
        if needsLogin.contains(where: text.contains) {
            let how = settings.cookieBrowser == .none
                ? "Sign in to \(site) in your browser, then choose that browser in Settings → Network → Use cookies from."
                : "Make sure you're signed in to \(site) in \(settings.cookieBrowser.label) and can open this link there."
            return raw + "\n\n" + how
        }
        if text.contains("geo") && text.contains("restrict") || text.contains("not available in your country") {
            return raw + "\n\nThis one is blocked in your region."
        }
        return raw
    }

    static func cookieArgs(_ settings: AppSettings) -> [String] {
        settings.cookieBrowser == .none ? [] : ["--cookies-from-browser", settings.cookieBrowser.rawValue]
    }

    // MARK: Building a download command

    static let progressPrefix = "YTDP|"
    static let postprocessPrefix = "YTPP|"
    static let filePrefix = "YTITEM|"
    /// In the saved arguments of downloads made before 1.4, which can still be retried.
    static let legacyFilePrefix = "YTFILE|"

    /// The link itself is an album or playlist, not one video that happens to be in one.
    static func isCollectionLink(_ link: String) -> Bool {
        guard let parts = URLComponents(string: link) else { return false }
        if ["/playlist", "/sets/", "/album/"].contains(where: parts.path.contains) { return true }
        let names = Set((parts.queryItems ?? []).map(\.name))
        return names.contains("list") && !names.contains("v") && parts.host?.hasSuffix("youtube.com") == true
    }

    /// [1, 2, 3, 7] → "1-3,7"
    static func itemRanges(_ indexes: [Int]) -> String {
        var ranges: [ClosedRange<Int>] = []
        for i in indexes.sorted() {
            if let last = ranges.last, i <= last.upperBound + 1 {
                ranges[ranges.count - 1] = last.lowerBound...max(i, last.upperBound)
            } else {
                ranges.append(i...i)
            }
        }
        return ranges.map { $0.count == 1 ? "\($0.lowerBound)" : "\($0.lowerBound)-\($0.upperBound)" }.joined(separator: ",")
    }

    static func downloadArguments(url: String, options o: DownloadOptions, formats: [MediaFormat], settings: AppSettings,
                                  nameSuffix: String = "") -> [String] {
        var a: [String] = []

        // Machine-readable progress on stdout
        a += ["--newline", "--progress", "--quiet", "--no-warnings", "--no-mtime"]
        a += ["--progress-template",
              "download:\(progressPrefix)%(progress.status)s|%(progress.downloaded_bytes)s|%(progress.total_bytes)s|%(progress.total_bytes_estimate)s|%(progress.speed)s|%(progress.eta)s|%(info.playlist_index)s|%(info.n_entries)s|%(info.vcodec)s"]
        a += ["--progress-template", "postprocess:\(postprocessPrefix)%(progress.status)s|%(progress.postprocessor)s"]
        a += ["--print", "after_move:\(filePrefix)%(playlist_index)s|%(filepath)s"]

        if let ffmpeg = locate("ffmpeg", override: settings.ffmpegPath) {
            a += ["--ffmpeg-location", ffmpeg]
        }

        var isVideo = true
        var thumbnailOK = true

        switch o.mode {
        case .video:
            a += ["-f", "bv*+ba/b"]
            a += ["--merge-output-format", o.container.rawValue]
            a += sortArgs(for: o, formats: formats)
            thumbnailOK = o.container != .webm

        case .videoOnly:
            a += ["-f", "bv*/b"]
            a += ["--remux-video", o.container.rawValue]
            a += sortArgs(for: o, formats: formats)
            thumbnailOK = o.container != .webm

        case .audio:
            isVideo = false
            switch o.audioFormat {
            case .m4a: a += ["-f", "ba[ext=m4a]/ba/b"]
            case .opus: a += ["-f", "ba[acodec=opus]/ba/b"]
            default: a += ["-f", "ba/b"]
            }
            a += ["-x"]
            if o.audioFormat != .best {
                a += ["--audio-format", o.audioFormat.rawValue]
            }
            if o.audioFormat.isLossy {
                a += ["--audio-quality", o.audioBitrate.rawValue]
            }
            thumbnailOK = ![.wav, .best].contains(o.audioFormat)

        case .custom:
            let fid = o.customFormatID ?? "b"
            let fmt = formats.first { $0.id == fid }
            if let fmt, fmt.hasVideo, !fmt.hasAudio {
                a += ["-f", "\(fid)+ba/\(fid)"]
                a += ["--merge-output-format", o.container.rawValue]
            } else if let fmt, !fmt.hasVideo {
                isVideo = false
                a += ["-f", fid]
            } else {
                a += ["-f", fid]
            }
            thumbnailOK = fmt.map { !["webm", "wav"].contains($0.ext) } ?? false
        }

        if o.embedMetadata { a.append("--embed-metadata") }
        if o.embedThumbnail && thumbnailOK {
            a += ["--embed-thumbnail", "--convert-thumbnails", "jpg"]
        }
        if isVideo {
            // Otherwise a TikTok is tagged with the name of its sound.
            if o.embedMetadata { a += ["--parse-metadata", "title:%(meta_title)s"] }
            if o.embedChapters { a.append("--embed-chapters") }
            if o.subtitles {
                a += ["--write-subs", "--sub-langs", o.subtitleLangs.isEmpty ? "en.*" : o.subtitleLangs, "--embed-subs"]
                a += ["--compat-options", "no-keep-subs"]   // don't leave .vtt files next to the video
                if o.autoSubs { a.append("--write-auto-subs") }
            }
        }
        if o.sponsorBlock {
            a += ["--sponsorblock-remove", "sponsor,selfpromo,interaction"]
        }
        if o.trimEnabled {
            a += ["--download-sections", "*\(o.trimStart)-\(o.trimEnd)", "--force-keyframes-at-cuts"]
        }

        a += cookieArgs(settings)
        let limit = settings.rateLimit.trimmingCharacters(in: .whitespaces)
        if !limit.isEmpty { a += ["--limit-rate", limit] }
        a.append(o.includePlaylist ? "--yes-playlist" : "--no-playlist")
        if o.includePlaylist {
            if let items = o.playlistItems { a += ["--playlist-items", items] }
            // Albums: tag each file with its position so players keep the running order, and drop
            // the "Album - " prefix YouTube Music puts on album titles (it would name the folder).
            a += ["--parse-metadata", "playlist_index:%(track_number)s"]
            a += ["--replace-in-metadata", "playlist_title", "^Album - ", ""]
        }

        // Social posts use the whole caption as their title; keep file names within what Finder allows.
        a += ["--trim-filenames", "150"]
        a += ["-P", settings.outputDirectory.path]
        var template = o.includePlaylist ? settings.playlistTemplate : settings.filenameTemplate
        if !nameSuffix.isEmpty {
            if let ext = template.range(of: ".%(ext)s", options: .backwards) {
                template.insert(contentsOf: nameSuffix, at: ext.lowerBound)
            } else {
                template += nameSuffix
            }
        }
        a += ["-o", template]

        a += ["--", url]
        return a
    }

    private static func sortArgs(for o: DownloadOptions, formats: [MediaFormat]) -> [String] {
        // "res:1080" takes the best one up to 1080, measured on the shorter side, so it means the same
        // for wide, square and vertical video. A height filter would turn a vertical 1080p video into 606×1080.
        let res = o.quality == .best ? "res" : "res:\(o.quality.rawValue)"
        // MOV can't hold VP9 or AV1 at all. In MP4 they are allowed, but QuickTime and the built-in player
        // can't play VP9, so H.264 wins there whenever it is just as sharp.
        if o.container == .mp4, !o.preferH264, h264IsAsGood(for: o, formats: formats) {
            return ["-S", "\(res),fps,vcodec:h264,acodec:m4a"]
        }
        if o.preferH264 || o.container == .mov { return ["-S", "vcodec:h264,\(res),acodec:m4a"] }
        if o.container == .webm { return ["-S", "vcodec:vp9,\(res),acodec:opus"] }
        return o.quality == .best ? [] : ["-S", res]
    }

    private static func h264IsAsGood(for o: DownloadOptions, formats: [MediaFormat]) -> Bool {
        let cap = o.quality == .best ? Int.max : o.quality.rawValue
        let videos = formats.filter { $0.hasVideo && ($0.shortSide ?? 0) <= cap }
        // Nothing known about the link (a playlist, or a quick download): sites offer H.264 up to 1080p.
        guard let top = videos.compactMap(\.shortSide).max() else { return cap <= 1080 }
        return videos.contains { $0.shortSide == top && ($0.vcodec ?? "").lowercased().hasPrefix("avc1") }
    }

    /// A copy-pasteable shell rendering of the command.
    static func shellCommand(_ args: [String], binary: String = "yt-dlp") -> String {
        ([binary] + args).map { arg in
            let safe = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_./=:,+"))
            if !arg.isEmpty && arg.unicodeScalars.allSatisfy(safe.contains) { return arg }
            return "'" + arg.replacingOccurrences(of: "'", with: "'\\''") + "'"
        }.joined(separator: " ")
    }
}
