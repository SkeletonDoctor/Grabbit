<img src="docs/icon.png" width="96" alt="Grabbit icon">

# Grabbit

A native macOS app that grabs video and audio from YouTube, TikTok, Instagram, SoundCloud and [more than a thousand other sites](https://github.com/yt-dlp/yt-dlp/blob/master/supportedsites.md) — paste a link, pick a format, go. Built in SwiftUI with a Liquid Glass interface on top of [yt-dlp](https://github.com/yt-dlp/yt-dlp), and it keeps itself up to date from this repository.

![Grabbit with a film ready to download and another in progress](docs/screenshots/main.png)

## Install

1. Download **Grabbit.zip** from the [latest release](https://github.com/SkeletonDoctor/Grabbit/releases/latest) and unzip it.
2. Move **Grabbit.app** to your **Applications** folder.
3. Open it. Grabbit isn't notarized by Apple, so the first launch is blocked: open **System Settings → Privacy & Security**, scroll down and click **Open Anyway**. (Or run `xattr -dr com.apple.quarantine /Applications/Grabbit.app` once in Terminal.)

Requires macOS 14 or later, Apple Silicon or Intel. If yt-dlp and ffmpeg aren't installed, the app offers to download them for you (checksum-verified, no Homebrew needed).

After that you never need to come back here: the app updates itself.

## Features

**Sites**
- Anything yt-dlp supports works: YouTube, TikTok, Instagram, SoundCloud, X, Facebook, Twitch, Vimeo, Reddit, Bandcamp, Mixcloud, Dailymotion, Bilibili, Kick, Rumble and many more
- Every download is labelled with the site it came from, and a copied link from a known site is offered as soon as you switch to the app
- Audio-only sources such as SoundCloud and Bandcamp switch to Audio automatically
- The artwork of the link you paste fills the window; portrait clips and square covers are shown whole
- When a site wants you signed in (Instagram often does), the error says so and points to **Settings → Network → Use cookies from**

**Downloading**
- Paste or drag in a link and it fetches the title, artwork, duration and available quality
- **Video** (best video + best audio, merged), **Audio only**, **Video only**, or **Custom** (pick any exact stream from the format table)
- Quality from 240p to 8K · MP4, MKV, WebM, MOV · "Prefer H.264/AAC" for QuickTime, iPhone and Final Cut
- Audio as MP3, M4A, Opus, FLAC, WAV or the original stream, 128–320 kbps or best VBR
- Extras: cover art, metadata, chapters, subtitles (including auto-generated), SponsorBlock removal (YouTube), download only a time range
- Whole playlists and albums into their own folder, with numbered files and track-number tags so players keep the running order
- Pick just the songs or videos you want from an album or playlist
- Paste several links, one per line, see what each one is, and queue them all at once
- Browser cookies for age-restricted or members-only videos, optional speed limit
- Live streams: record until you press stop, and get a finished file
- The same link again in another quality or format is saved next to the first one, never over it
- Estimated file size before you download, and a button that shows the exact yt-dlp command

**Queue**
- Live progress, speed and ETA per download and for the whole queue
- Cancel, retry, reveal in Finder, per-download log; drag finished files straight out of the list
- History survives a relaunch, and interrupted downloads resume with Retry
- Albums, playlists and links pasted together stay together in the list, with the state of every song; a missing one doesn't fail the rest
- Search, filter by video or music, and grouping by day

**Built-in player**
- Up Next from your downloads, with albums in order, shuffle, repeat and playback speed
- Video in the side pane, filling the window, full screen, or picture in picture
- Media keys and Control Center work, and music keeps playing with the window closed (controls in the menu bar)
- Formats macOS can't play (WebM, MKV) open in your default player

**In the background**
- Menu bar item with live progress and one-click download of a copied link
- Close the window and downloads keep running; the Mac stays awake until they finish
- Notifications and a Dock badge when downloads complete
- Links queued without a preview get their title and thumbnail filled in automatically
- yt-dlp is kept current automatically, whether the app installed it or Homebrew did

**Look**
- Liquid Glass throughout on macOS 26+ (material fallback on macOS 14–15), in a light design
- Five backdrops — Aurora, Sunset, Ocean, Forest, Graphite — for when there is no artwork to show; they pause when the window is in the background

| Pick what you want from a playlist | Watch in the app | Settings |
| --- | --- | --- |
| ![A playlist with two films unticked, and music playing in the corner](docs/screenshots/playlist.png) | ![A film filling the window, with floating controls](docs/screenshots/player.png) | ![Appearance settings](docs/screenshots/appearance.png) |

<sub>The screenshots show open movies by the Blender Foundation ([studio.blender.org](https://studio.blender.org), CC BY) and music by Kevin MacLeod ([incompetech.com](https://incompetech.com), CC BY).</sub>

## Automatic updates

Grabbit checks this repository's [releases](https://github.com/SkeletonDoctor/Grabbit/releases) when it starts and once a day after that. When a newer version exists it downloads it in the background, verifies it, and installs it the next time the app restarts or quits — a banner offers **Restart Now** if you'd rather not wait.

Every release archive is signed with an Ed25519 key, and the app refuses anything whose signature doesn't match the public key built into it, so an update can only come from the maintainer. Both automatic checking and automatic installing can be turned off in **Settings → About**; **Grabbit → Check for Updates…** checks on demand.

The app must live in a folder you can write to (such as Applications) for updates to install.

## Keyboard shortcuts

| | |
| --- | --- |
| ⌘↩ | Download |
| ⇧⌘V | Paste and fetch |
| ⌘J | Show or hide the queue |
| ⌘P | Play or pause |
| ⌥⌘→ / ⌥⌘← | Next / previous |
| ⌥⌘] / ⌥⌘[ | Forward / back 15 seconds |
| ⌥⌘↑ / ⌥⌘↓ | Volume |
| ⇧⌘F | Video fills the window (then space, ← →, esc) |
| ⌘, | Settings |

## Build from source

Requires full Xcode (for the SwiftUI macros).

```
./Scripts/build_app.sh
cp -R build/Grabbit.app /Applications/
```

`swift run` works for development, and `open Package.swift` opens the project in Xcode.

### Publishing a release

1. Bump the number in `VERSION`, commit and push.
2. Run `./Scripts/release.sh` (optionally with release notes as an argument).

The script builds a universal app, zips and signs it, and creates the GitHub release; installed copies pick it up within a day. It needs the [GitHub CLI](https://cli.github.com) and the signing key at `~/.config/ytdown/update_signing_key` (the folder keeps the app's old name).

If you fork this, generate your own key with `swift Scripts/sign_update.swift keygen` and put the printed public key and your repository name at the top of `Sources/Grabbit/Updater.swift`.

## Copyright and disclaimer

- **Only download what you have the right to:** your own work, work whose licence allows it or that is in the public domain, or with the owner's permission.
- Everything you download still belongs to its copyright owner. You are responsible for how you use Grabbit, including following the law where you live and the terms of each site.
- Grabbit doesn't get around copy protection (DRM), and hosts no content.
- Grabbit isn't affiliated with or endorsed by YouTube, TikTok, Instagram, SoundCloud or any other site it works with. Their names and logos are trademarks of their owners.
- Downloads are handled by [yt-dlp](https://github.com/yt-dlp/yt-dlp) and [ffmpeg](https://ffmpeg.org), which are separate open-source projects. Grabbit is provided as is, without any warranty.
