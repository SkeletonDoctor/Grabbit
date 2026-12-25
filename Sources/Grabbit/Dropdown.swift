import SwiftUI

/// The app's own drop-down menu: a glass card that springs out of the button that opened it.
/// One is open at a time, drawn above everything in the window by `dropdownHost`.
@MainActor @Observable
final class Dropdown {
    struct Item {
        let title: String
        /// Nil in a list of choices, where that column shows a checkmark instead.
        var symbol: String?
        var isSelected = false
        var isDestructive = false
        var isEnabled = true
        let action: () -> Void
    }

    struct Menu {
        /// Where the button is, in window coordinates.
        let anchor: CGRect
        let label: String
        /// Lines up with the left edge of the button instead of the right.
        let leading: Bool
        /// Groups of items with a line between them.
        let sections: [[Item]]
    }

    fileprivate(set) var menu: Menu?

    func open(_ sections: [[Item]], from anchor: CGRect, label: String, leading: Bool = false) {
        let sections = sections.filter { !$0.isEmpty }
        guard !sections.isEmpty else { return }
        menu = Menu(anchor: anchor, label: label, leading: leading, sections: sections)
    }

    func close() { menu = nil }
}

/// A button that opens a drop-down with whatever `sections` says at that moment.
struct DropdownButton<Label: View>: View {
    let name: String
    var help: String?
    var leading = false
    let sections: () -> [[Dropdown.Item]]
    @ViewBuilder var label: Label
    @Environment(Dropdown.self) private var dropdown
    @State private var frame = FrameBox()

    /// Holds the position without redrawing the button each time the list scrolls.
    private final class FrameBox { var rect = CGRect.zero }

    var body: some View {
        Button { dropdown.open(sections(), from: frame.rect, label: name, leading: leading) } label: { label }
            .buttonStyle(.plain)
            .background {
                GeometryReader { g in
                    Color.clear
                        .onAppear { frame.rect = g.frame(in: .global) }
                        .onChange(of: g.frame(in: .global)) { _, rect in frame.rect = rect }
                }
            }
            .help(help ?? name)
            .accessibilityLabel(name)
    }
}

/// The same items for a right-click, where the system's menu belongs.
struct ContextMenuItems: View {
    let sections: [[Dropdown.Item]]

    var body: some View {
        let shown = sections.filter { !$0.isEmpty }
        ForEach(shown.indices, id: \.self) { s in
            if s > 0 { Divider() }
            ForEach(shown[s].indices, id: \.self) { i in
                let item = shown[s][i]
                Button(role: item.isDestructive ? .destructive : nil, action: item.action) {
                    SwiftUI.Label(item.title, systemImage: item.symbol ?? "circle")
                }
                .disabled(!item.isEnabled)
            }
        }
    }
}

extension View {
    /// Shows `dropdown` above this view, which should fill the window.
    func dropdownHost(_ dropdown: Dropdown) -> some View {
        environment(dropdown).overlay { DropdownLayer(dropdown: dropdown) }
    }
}

private struct DropdownLayer: View {
    let dropdown: Dropdown
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .topLeading) {
                if let menu = dropdown.menu {
                    // Anything outside the card closes it, and nothing underneath reacts meanwhile.
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { dropdown.close() }
                        .accessibilityHidden(true)
                    let place = Self.place(menu, in: g.frame(in: .global))
                    DropdownCard(menu: menu) { dropdown.close() }
                        // Padding, not an offset: the scale is measured on this whole frame, so its anchor can
                        // sit exactly at the corner nearest the button.
                        .padding(.leading, place.origin.x)
                        .padding(.top, place.origin.y)
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.6, anchor: place.corner).combined(with: .opacity))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .onChange(of: g.size) { dropdown.close() }   // the button has moved
        }
        .animation(.spring(response: 0.28, dampingFraction: 0.78), value: dropdown.menu == nil)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in dropdown.close() }
    }

    /// Under the button with their right edges lined up, or above it when there is no room below.
    private static func place(_ menu: Dropdown.Menu, in window: CGRect) -> (origin: CGPoint, corner: UnitPoint) {
        let size = DropdownCard.size(of: menu), margin: CGFloat = 10
        let anchor = menu.anchor.offsetBy(dx: -window.minX, dy: -window.minY)
        let opensUp = anchor.maxY + 6 + size.height > window.height - margin
        let x = min(max(menu.leading ? anchor.minX : anchor.maxX - size.width, margin), window.width - size.width - margin)
        let y = opensUp ? max(anchor.minY - 6 - size.height, margin) : anchor.maxY + 6
        return (CGPoint(x: x, y: y), UnitPoint(x: menu.leading ? x / (x + size.width) : 1, y: opensUp ? 1 : y / (y + size.height)))
    }
}

private struct DropdownCard: View {
    let menu: Dropdown.Menu
    let close: () -> Void
    @State private var highlighted: Int?
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let row: CGFloat = 34, gap: CGFloat = 11, inset: CGFloat = 7

    static func size(of menu: Dropdown.Menu) -> CGSize {
        let rows = menu.sections.reduce(0) { $0 + $1.count }
        let font = NSFont.systemFont(ofSize: NSFont.preferredFont(forTextStyle: .callout).pointSize, weight: .medium)
        let text = menu.sections.joined().map { ($0.title as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        let width = max((text + 84).rounded(.up), menu.leading ? menu.anchor.width : 0, menu.leading ? 130 : 200)
        return CGSize(width: width, height: CGFloat(rows) * row + CGFloat(menu.sections.count - 1) * gap + inset * 2)
    }

    private var items: [Dropdown.Item] { menu.sections.flatMap { $0 } }

    /// Top of the row with this position among all items, below the lines that come before it.
    private func top(of index: Int) -> CGFloat {
        var before = 0, lines = 0
        for section in menu.sections {
            if index < before + section.count { break }
            before += section.count
            lines += 1
        }
        return CGFloat(index) * Self.row + CGFloat(lines) * Self.gap
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        let size = Self.size(of: menu)
        ZStack(alignment: .topLeading) {
            // One highlight that glides from row to row, like the pills elsewhere.
            if let highlighted {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(items[highlighted].isDestructive ? AnyShapeStyle(.red.opacity(0.14)) : AnyShapeStyle(.primary.opacity(0.08)))
                    .frame(height: Self.row)
                    .offset(y: top(of: highlighted))
                    .transition(.opacity)
            }
            ForEach(items.indices, id: \.self) { i in
                row(items[i], index: i).offset(y: top(of: i))
            }
            ForEach(menu.sections.indices.dropFirst(), id: \.self) { s in
                let first = menu.sections[..<s].reduce(0) { $0 + $1.count }
                Rectangle().fill(.primary.opacity(0.1))
                    .frame(height: 1)
                    .padding(.horizontal, 10)
                    .offset(y: top(of: first) - Self.gap / 2 - 0.5)
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.85), value: highlighted)
        .padding(Self.inset)
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .background(.white.opacity(0.72), in: shape)
        .glass(shape)
        .shadow(color: .black.opacity(0.18), radius: 22, y: 10)
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onAppear {
            focused = true
            highlighted = items.firstIndex(where: \.isSelected)
        }
        .onKeyPress(.downArrow) { move(1); return .handled }
        .onKeyPress(.upArrow) { move(-1); return .handled }
        .onKeyPress(keys: [.return, .space]) { _ in
            if let highlighted { choose(items[highlighted]) }
            return .handled
        }
        .onKeyPress(.escape) { close(); return .handled }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(menu.label)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { close() }
    }

    private func row(_ item: Dropdown.Item, index: Int) -> some View {
        Button { choose(item) } label: {
            HStack(spacing: 11) {
                Image(systemName: item.symbol ?? "checkmark")
                    .font(.system(size: 13, weight: item.symbol == nil ? .bold : .semibold))
                    .foregroundStyle(item.isDestructive || item.isSelected ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                    .frame(width: 20)
                    .opacity(item.symbol == nil && !item.isSelected ? 0 : 1)
                Text(item.title)
                    .font(.callout.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(item.isDestructive ? AnyShapeStyle(.red) : AnyShapeStyle(.primary))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: Self.row)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!item.isEnabled)
        .opacity(item.isEnabled ? 1 : 0.35)
        .accessibilityAddTraits(item.isSelected ? .isSelected : [])
        .onHover { inside in
            if inside, item.isEnabled { highlighted = index } else if highlighted == index { highlighted = nil }
        }
    }

    /// Arrow keys: skips what can't be chosen, and wraps around.
    private func move(_ step: Int) {
        guard items.contains(where: \.isEnabled) else { return }
        var i = highlighted ?? (step > 0 ? -1 : items.count)
        repeat { i = (i + step + items.count) % items.count } while !items[i].isEnabled
        highlighted = i
    }

    private func choose(_ item: Dropdown.Item) {
        guard item.isEnabled else { return }
        close()
        item.action()
    }
}
