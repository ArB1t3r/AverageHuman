import AverageHumanCore
import SwiftUI

struct TagPill: View {
    let name: String
    let colorIndex: Int
    var compact = false

    var body: some View {
        let color = Theme.color(colorIndex)
        Text(name)
            .font(.system(size: compact ? 10.5 : 11.5, weight: .medium))
            .foregroundStyle(color)
            .lineLimit(1)
            .padding(.horizontal, compact ? 6 : 8)
            .padding(.vertical, compact ? 1.5 : 3)
            .background(color.opacity(0.13), in: Capsule())
    }
}

struct Avatar: View {
    let name: String
    let email: String
    var size: CGFloat = 32

    @ObservedObject private var photos = AvatarImages.shared
    @State private var photo: NSImage?
    @State private var photoEmail = ""

    var body: some View {
        // Initials always, with the photo on top when there's a real one. A missing or broken photo leaves the initials.
        let color = Theme.color(for: email)
        Text(Addresses.initials(name: name, email: email))
            .font(.system(size: size * 0.38, weight: .semibold, design: .rounded))
            .foregroundStyle(color)
            .frame(width: size, height: size)
            .background(color.opacity(0.15), in: Circle())
            .overlay {
                if let photo, photoEmail == email {
                    Image(nsImage: photo)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFill()
                        .frame(width: size, height: size)
                        .clipShape(Circle())
                }
            }
            .task(id: "\(email)-\(photos.version)") {
                let image = await photos.image(for: email)
                if !Task.isCancelled { photo = image; photoEmail = email }
            }
    }
}

/// A keyboard key, for hints.
struct KeyCap: View {
    let label: String

    init(_ label: String) {
        self.label = label
    }

    var body: some View {
        Text(label)
            .font(.system(size: 10.5, weight: .medium, design: .rounded))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 5)
            .frame(minWidth: 18, minHeight: 18)
            .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
    }
}

struct AccountDot: View {
    let colorIndex: Int
    var size: CGFloat = 7

    var body: some View {
        Circle().fill(Theme.color(colorIndex)).frame(width: size, height: size)
    }

    /// A colored dot for AppKit menus, which tint template images. This one isn't a template, so it keeps its color.
    static func menuImage(colorIndex: Int) -> NSImage {
        let image = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            NSColor(Theme.color(colorIndex)).setFill()
            NSBezierPath(ovalIn: NSRect(x: rect.midX - 4, y: rect.midY - 4, width: 8, height: 8)).fill()
            return true
        }
        image.isTemplate = false
        return image
    }
}

/// A borderless icon button. Hovering shows what it does and its shortcut, quickly, in AverageHuman's own tooltip:
/// the system tooltip takes about two seconds to appear, which is too slow to teach anyone a shortcut.
struct IconButton: View {
    let systemImage: String
    let title: String
    var shortcut: String?
    var isActive = false
    var brandedAI = false
    /// Where the tooltip lines up. Use `.trailing` for buttons at the right edge of the window, so it stays on screen.
    var tooltipAlignment: HorizontalAlignment = .center
    var tooltipAbove = false
    let action: () -> Void

    @State private var hovering = false
    @State private var showTooltip = DemoData.showAllTooltips

    var body: some View {
        Button(action: action) {
            Group {
                if brandedAI { BrandAIIcon(size: 16) }
                else { Image(systemName: systemImage) }
            }
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(isActive ? Theme.accent : (hovering ? .primary : .secondary))
                .frame(width: 30, height: 28)
                .background(hovering ? Color.primary.opacity(0.06) : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.quiet)
        .accessibilityLabel(title)
        .onHover { hovering = $0 }
        .task(id: hovering) {
            guard hovering else {
                showTooltip = DemoData.showAllTooltips
                return
            }
            try? await Task.sleep(for: .milliseconds(350))
            if !Task.isCancelled { withAnimation(.easeOut(duration: 0.12)) { showTooltip = true } }
        }
        .overlay(alignment: Alignment(horizontal: tooltipAlignment, vertical: tooltipAbove ? .top : .bottom)) {
            if showTooltip {
                Tooltip(title: title, shortcut: shortcut)
                    .fixedSize()
                    .offset(y: tooltipAbove ? -34 : 34)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        .zIndex(showTooltip ? 1 : 0)
    }
}

/// A small label with an action's name and shortcut.
struct Tooltip: View {
    let title: String
    var shortcut: String?

    var body: some View {
        HStack(spacing: 6) {
            Text(title).font(.system(size: 12, weight: .medium))
            if let shortcut { KeyCap(shortcut) }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.primary.opacity(0.1)))
        .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
    }
}

struct ToastView: View {
    let toast: Toast
    let onUndo: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            if toast.isError {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
            Text(toast.message)
                .font(.system(size: 13, weight: .medium))
                .lineLimit(2)
            if toast.canUndo {
                Button(action: onUndo) {
                    HStack(spacing: 6) {
                        Text("Undo").font(.system(size: 13, weight: .semibold))
                        KeyCap("Z")
                    }
                }
                .buttonStyle(.quiet)
                .foregroundStyle(Theme.accent)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.primary.opacity(0.08)))
        .shadow(color: .black.opacity(0.12), radius: 16, y: 6)
    }
}

/// The translucent sidebar material.
struct VisualEffectBackground: NSViewRepresentable {
    var material: NSVisualEffectView.Material

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = material
    }
}

/// Reads the hosting `NSWindow` so the key router can tell which window an event belongs to.
struct WindowReader: NSViewRepresentable {
    let onWindow: (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView {
        HostingWindowProbe(onWindow: onWindow)
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        (nsView as? HostingWindowProbe)?.onWindow = onWindow
    }

    private final class HostingWindowProbe: NSView {
        var onWindow: (NSWindow) -> Void
        init(onWindow: @escaping (NSWindow) -> Void) {
            self.onWindow = onWindow
            super.init(frame: .zero)
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self, let window, self.window === window else { return }
                self.onWindow(window)
            }
        }
    }
}

/// Finds the `NSScrollView` a SwiftUI `ScrollView` is built on. Place it inside the scroll view's content.
struct EnclosingScrollViewReader: NSViewRepresentable {
    let onScrollView: (NSScrollView) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            if let scrollView = view.enclosingScrollView { onScrollView(scrollView) }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            if let scrollView = nsView.enclosingScrollView { onScrollView(scrollView) }
        }
    }
}

/// The window's top row. AverageHuman hides the system toolbar, so this leaves room for the traffic lights
/// and keeps mailbox navigation in the top bar.
struct TopBar<Leading: View, Trailing: View>: View {
    @EnvironmentObject private var store: AppStore
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 8) {
            leading
            Spacer(minLength: 12)
            trailing
        }
        .padding(.leading, store.isFullScreen ? 14 : 80)
        .padding(.trailing, 14)
        // Centered on the traffic lights, which sit about 16pt below the top of the window.
        .frame(height: 32)
        .padding(.top, 1)
        .padding(.bottom, 8)
        // Tooltips hang below the bar; keep it above the content that follows it.
        .zIndex(1)
    }
}

/// Content that spans the window, with the list's side margins.
struct ContentColumn<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 20)
    }
}

// MARK: - Button styles
//
// Every custom control in AverageHuman uses one of these, so they all behave the same way: a pointing-hand cursor
// on hover, visible feedback while pressed, and a clearly dimmed look when disabled.

/// Borderless controls: icon buttons, rows, tabs, chips. Their own views draw any hover background.
struct QuietButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        QuietButtonBody(configuration: configuration)
    }

    private struct QuietButtonBody: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .opacity(isEnabled ? (configuration.isPressed ? 0.6 : 1) : 0.4)
                .pointerStyle(isEnabled ? .link : nil)
        }
    }
}

/// Text that acts like a link: accent color, underlined on hover.
struct TextLinkButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        TextLinkBody(configuration: configuration)
    }

    private struct TextLinkBody: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovering = false

        var body: some View {
            configuration.label
                .foregroundStyle(Theme.accent)
                .underline(hovering && isEnabled)
                .opacity(isEnabled ? (configuration.isPressed ? 0.6 : 1) : 0.4)
                .pointerStyle(isEnabled ? .link : nil)
                .onHover { hovering = $0 }
        }
    }
}

extension ButtonStyle where Self == QuietButtonStyle {
    static var quiet: QuietButtonStyle { QuietButtonStyle() }
}

extension ButtonStyle where Self == TextLinkButtonStyle {
    static var textLink: TextLinkButtonStyle { TextLinkButtonStyle() }
}

extension View {
    /// For things that are clickable without being a `Button` (rows with tap gestures): show the pointing hand.
    func clickable() -> some View {
        pointerStyle(.link)
    }
}

/// A cut-crossbar A: the app's compact command mark, drawn locally at any scale.
struct AverageHumanCommandMark: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * rect.width, y: rect.minY + y * rect.height) }
        p.move(to: point(0.12, 0.88)); p.addLine(to: point(0.48, 0.12))
        p.addLine(to: point(0.58, 0.12)); p.addLine(to: point(0.9, 0.88))
        p.move(to: point(0.29, 0.62)); p.addLine(to: point(0.59, 0.62))
        return p
    }
}

struct AverageHumanCommandButton: View {
    var action: () -> Void
    @State private var hovering = false
    @State private var showTooltip = false
    var body: some View {
        Button(action: action) {
            AverageHumanCommandMark().stroke(style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                .frame(width: 14, height: 14)
                .foregroundStyle(hovering ? Theme.accent : Color.secondary)
                .frame(width: 30, height: 28)
                .background(hovering ? Theme.accent.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.quiet)
        .clickable()
        .onHover { hovering = $0 }
        .task(id: hovering) {
            guard hovering else { showTooltip = false; return }
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            showTooltip = true
        }
        .overlay(alignment: .bottomTrailing) {
            if showTooltip {
                Tooltip(title: "AverageHuman Command", shortcut: "⌘K")
                    .fixedSize().offset(y: 34).allowsHitTesting(false)
            }
        }
        .zIndex(showTooltip ? 1 : 0)
        .accessibilityLabel("AverageHuman Command")
        .accessibilityHint("Open the command menu. Command K.")
    }
}
