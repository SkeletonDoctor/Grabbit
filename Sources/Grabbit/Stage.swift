import AppKit
import SwiftUI

/// The artwork of the fetched media, shared by the window background and the preview in front of it.
@MainActor @Observable
final class Stage {
    private(set) var image: NSImage?
    /// Wide and detailed enough to fill the window as it is. Anything else is shown whole over a blurred copy.
    private(set) var fillsWindow = false
    @ObservationIgnored private var url: URL?

    /// What to show, and whether it is only there for its colors (the cover of the music that is playing).
    struct Picture: Equatable {
        var url: URL?
        var ambient = false
    }
    @ObservationIgnored private var ambient = false

    func show(_ picture: Picture) async {
        let newURL = picture.url
        ambient = picture.ambient
        guard newURL != url || (newURL != nil && image == nil) else { set(image); return }
        url = newURL
        guard let newURL else { set(nil); return }
        let data = try? await URLSession.shared.data(from: newURL).0
        guard url == newURL, !Task.isCancelled else { return }   // something else is being shown by now
        set(data.flatMap(NSImage.init(data:)))
    }

    private func set(_ new: NSImage?) {
        // Pixels, not points: thumbnails often carry an odd DPI.
        let width = new?.representations.map(\.pixelsWide).max() ?? 0
        let height = new?.representations.map(\.pixelsHigh).max() ?? 0
        withAnimation(.easeInOut(duration: 0.6)) {
            image = new
            fillsWindow = !ambient && width >= 1000 && Double(width) >= Double(height) * 1.3
        }
    }
}

/// Fills the window with the artwork, or with the colorful backdrop while there is none.
struct StageBackground: View {
    let stage: Stage
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            Backdrop()
            if let image = stage.image {
                Color.clear
                    .overlay {
                        Image(nsImage: image)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fill)
                            .blur(radius: stage.fillsWindow ? 0 : 40, opaque: true)
                    }
                    .overlay {
                        // Calms the picture down where the glass sits, so text on it stays readable.
                        let shade: Color = scheme == .dark ? .black : .white
                        LinearGradient(colors: [shade.opacity(0.35), shade.opacity(0.1), shade.opacity(0.45)],
                                       startPoint: .top, endPoint: .bottom)
                    }
                    .clipped()
                    .id(ObjectIdentifier(image))
                    .transition(.opacity)
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

extension View {
    /// A large floating glass pane.
    func pane(cornerRadius: CGFloat = 28) -> some View { modifier(Pane(cornerRadius: cornerRadius)) }
}

private struct Pane: ViewModifier {
    let cornerRadius: CGFloat
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .clipShape(shape)
            // Any picture can end up behind this: a hint of shade keeps secondary text readable on all of them.
            .background(scheme == .dark ? Color.black.opacity(0.28) : Color.white.opacity(0.35), in: shape)
            .glass(shape)
    }
}

/// Scrolls only when its content is taller than `maxHeight`; otherwise it is exactly as tall as the content.
struct FittingScroll<Content: View>: View {
    let maxHeight: CGFloat
    @ViewBuilder var content: Content
    @State private var contentHeight: CGFloat = 0

    var body: some View {
        ScrollView {
            content
                .background {
                    GeometryReader { g in
                        Color.clear
                            .onAppear { contentHeight = g.size.height }
                            .onChange(of: g.size.height) { _, h in contentHeight = h }
                    }
                }
        }
        .frame(maxHeight: min(max(contentHeight, 1), maxHeight))
        .scrollDisabled(contentHeight <= maxHeight)
    }
}
