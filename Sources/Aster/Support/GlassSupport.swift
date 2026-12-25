import AppKit
import SwiftUI

/// Shared checks for the system Liquid Glass design introduced in macOS 26.
/// The app still deploys to macOS 15, so every glass surface has a legacy
/// fallback that keeps the earlier appearance.
enum GlassSupport {
    static var isAvailable: Bool {
        if #available(macOS 26.0, *) { return true }
        return false
    }

    static var reduceTransparency: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
    }

    static var increaseContrast: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
    }
}

@MainActor
enum GlassSurface {
    /// Installs a system glass background behind the host's existing content.
    /// Returns nil on macOS 15, where callers keep their legacy fill.
    @discardableResult
    static func install(
        in host: NSView,
        cornerRadius: CGFloat,
        interactive: Bool = false,
        insets: NSEdgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
    ) -> NSView? {
        guard #available(macOS 26.0, *) else { return nil }
        let glass = NSGlassEffectView()
        glass.translatesAutoresizingMaskIntoConstraints = false
        glass.cornerRadius = cornerRadius
        glass.style = .regular
        if #available(macOS 27.0, *), interactive {
            glass.effectIsInteractive = true
        }
        host.addSubview(glass, positioned: .below, relativeTo: nil)
        NSLayoutConstraint.activate([
            glass.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: insets.left),
            glass.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -insets.right),
            glass.topAnchor.constraint(equalTo: host.topAnchor, constant: insets.top),
            glass.bottomAnchor.constraint(equalTo: host.bottomAnchor, constant: -insets.bottom)
        ])
        return glass
    }
}

/// A glass background that can be removed and re-added without rebuilding it.
/// Removing the view (instead of hiding it) keeps offscreen window captures
/// from drawing a hidden glass surface.
@MainActor
final class GlassBackground {
    let view: NSView
    private let host: NSView
    private let constraints: [NSLayoutConstraint]
    private var installed = false

    init?(
        host: NSView,
        cornerRadius: CGFloat,
        interactive: Bool = false,
        insets: NSEdgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
    ) {
        guard #available(macOS 26.0, *) else { return nil }
        let glass = NSGlassEffectView()
        glass.translatesAutoresizingMaskIntoConstraints = false
        glass.cornerRadius = cornerRadius
        glass.style = .regular
        if #available(macOS 27.0, *), interactive {
            glass.effectIsInteractive = true
        }
        self.view = glass
        self.host = host
        self.constraints = [
            glass.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: insets.left),
            glass.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -insets.right),
            glass.topAnchor.constraint(equalTo: host.topAnchor, constant: insets.top),
            glass.bottomAnchor.constraint(equalTo: host.bottomAnchor, constant: -insets.bottom)
        ]
        setVisible(true)
    }

    func setVisible(_ visible: Bool) {
        if visible {
            guard !installed else { return }
            installed = true
            host.addSubview(view, positioned: .below, relativeTo: nil)
            NSLayoutConstraint.activate(constraints)
        } else {
            guard installed else { return }
            installed = false
            NSLayoutConstraint.deactivate(constraints)
            view.removeFromSuperview()
        }
    }
}

/// Applies the system Liquid Glass surface on macOS 26 and the previous
/// rounded fill on macOS 15.
struct AsterGlassSurface<S: Shape>: ViewModifier {
    let shape: S
    var tint: Color?
    var interactive: Bool
    var fallbackFill: Color
    var fallbackStroke: Color?

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.glassEffect(glassValue, in: shape)
        } else {
            content
                .background(fallbackFill, in: shape)
                .overlay(shape.stroke(fallbackStroke ?? Color.clear))
        }
    }

    @available(macOS 26.0, *)
    private var glassValue: Glass {
        var glass = Glass.regular
        if let tint { glass = glass.tint(tint) }
        if interactive { glass = glass.interactive() }
        return glass
    }
}

extension View {
    func asterGlassSurface<S: Shape>(
        in shape: S,
        tint: Color? = nil,
        interactive: Bool = false,
        fallbackFill: Color = Color(nsColor: .controlBackgroundColor),
        fallbackStroke: Color? = Color.secondary.opacity(0.25)
    ) -> some View {
        modifier(AsterGlassSurface(
            shape: shape,
            tint: tint,
            interactive: interactive,
            fallbackFill: fallbackFill,
            fallbackStroke: fallbackStroke
        ))
    }

    /// Stable identity for glass elements inside a `GlassEffectContainer`.
    @ViewBuilder
    func asterGlassID<ID: Hashable & Sendable>(_ id: ID, in namespace: Namespace.ID) -> some View {
        if #available(macOS 26.0, *) {
            glassEffectID(id, in: namespace)
        } else {
            self
        }
    }
}

/// Groups nearby custom glass elements so they sample each other on macOS 26.
struct AsterGlassGroup<Content: View>: View {
    var spacing: CGFloat?
    @ViewBuilder var content: () -> Content

    var body: some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing, content: content)
        } else {
            content()
        }
    }
}

/// Circular glass badge behind a large symbol. On macOS 15 the symbol renders
/// exactly as before with no added frame.
struct GlassIconBadge<Content: View>: View {
    var size: CGFloat = 72
    var tint: Color?
    @ViewBuilder var content: () -> Content

    var body: some View {
        if #available(macOS 26.0, *) {
            content()
                .frame(width: size, height: size)
                .asterGlassSurface(in: Circle(), tint: tint, fallbackFill: .clear, fallbackStroke: nil)
        } else {
            content()
        }
    }
}
