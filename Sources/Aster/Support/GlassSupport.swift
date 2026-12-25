import AppKit
import SwiftUI

/// Shared checks for the system Liquid Glass design introduced in macOS 26.
/// The app still deploys to macOS 15, so every glass surface has a legacy
/// fallback that keeps the earlier appearance. The glass APIs only exist in
/// the macOS 26 SDK (Xcode 26 / Swift 6.2), so compile-time guards keep the
/// legacy path buildable with older supported toolchains.
enum GlassSupport {
    static var isAvailable: Bool {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) { return true }
        #endif
        return false
    }

    static var reduceTransparency: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
    }

    static var increaseContrast: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
    }
}

#if compiler(>=6.2)
/// Decorative glass backgrounds must never intercept clicks meant for the
/// host view or the controls above them.
@available(macOS 26.0, *)
private final class PassThroughGlassEffectView: NSGlassEffectView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
#endif

@MainActor
enum GlassSurface {
    /// Installs a system glass background behind the host's existing content.
    /// Returns nil on macOS 15 or when built with an older toolchain, where
    /// callers keep their legacy fill.
    @discardableResult
    static func install(
        in host: NSView,
        cornerRadius: CGFloat,
        interactive: Bool = false,
        insets: NSEdgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
    ) -> NSView? {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            let glass = PassThroughGlassEffectView()
            glass.translatesAutoresizingMaskIntoConstraints = false
            glass.cornerRadius = cornerRadius
            glass.style = .regular
            #if compiler(>=6.4)
            if #available(macOS 27.0, *), interactive {
                glass.effectIsInteractive = true
            }
            #endif
            host.addSubview(glass, positioned: .below, relativeTo: nil)
            NSLayoutConstraint.activate([
                glass.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: insets.left),
                glass.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -insets.right),
                glass.topAnchor.constraint(equalTo: host.topAnchor, constant: insets.top),
                glass.bottomAnchor.constraint(equalTo: host.bottomAnchor, constant: -insets.bottom)
            ])
            return glass
        }
        #endif
        return nil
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
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            let glass = PassThroughGlassEffectView()
            glass.translatesAutoresizingMaskIntoConstraints = false
            glass.cornerRadius = cornerRadius
            glass.style = .regular
            #if compiler(>=6.4)
            if #available(macOS 27.0, *), interactive {
                glass.effectIsInteractive = true
            }
            #endif
            self.view = glass
            self.host = host
            self.constraints = [
                glass.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: insets.left),
                glass.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -insets.right),
                glass.topAnchor.constraint(equalTo: host.topAnchor, constant: insets.top),
                glass.bottomAnchor.constraint(equalTo: host.bottomAnchor, constant: -insets.bottom)
            ]
            setVisible(true)
            return
        }
        #endif
        return nil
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
/// rounded fill on macOS 15 or older toolchains.
struct AsterGlassSurface<S: Shape>: ViewModifier {
    let shape: S
    var tint: Color?
    var interactive: Bool
    var fallbackFill: Color
    var fallbackStroke: Color?

    @ViewBuilder
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            content.glassEffect(glassValue, in: shape)
        } else {
            legacySurface(content)
        }
        #else
        legacySurface(content)
        #endif
    }

    private func legacySurface(_ content: Content) -> some View {
        content
            .background(fallbackFill, in: shape)
            .overlay(shape.stroke(fallbackStroke ?? Color.clear))
    }

    #if compiler(>=6.2)
    @available(macOS 26.0, *)
    private var glassValue: Glass {
        var glass = Glass.regular
        if let tint { glass = glass.tint(tint) }
        if interactive { glass = glass.interactive() }
        return glass
    }
    #endif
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
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            glassEffectID(id, in: namespace)
        } else {
            self
        }
        #else
        self
        #endif
    }
}

/// Groups nearby custom glass elements so they sample each other on macOS 26.
struct AsterGlassGroup<Content: View>: View {
    var spacing: CGFloat?
    @ViewBuilder var content: () -> Content

    @ViewBuilder
    var body: some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing, content: content)
        } else {
            content()
        }
        #else
        content()
        #endif
    }
}

/// Circular glass badge behind a large symbol. On macOS 15 the symbol renders
/// exactly as before with no added frame.
struct GlassIconBadge<Content: View>: View {
    var size: CGFloat = 72
    var tint: Color?
    @ViewBuilder var content: () -> Content

    @ViewBuilder
    var body: some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            content()
                .frame(width: size, height: size)
                .asterGlassSurface(in: Circle(), tint: tint, fallbackFill: .clear, fallbackStroke: nil)
        } else {
            content()
        }
        #else
        content()
        #endif
    }
}
