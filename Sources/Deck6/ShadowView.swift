import AppKit

/// The widget's drop shadow, drawn by Deck6 instead of the window server (§5.2).
/// macOS's window shadow can't be tuned and gets a hard 1 pt rim in Dark mode. This one sits
/// under the widget in the window's transparent padding and moves with it (wiggle, pulse).
/// Shaped like an active macOS window's (measured against System Settings), a little lighter:
/// a wide soft shadow dropped well below (top corners nearly clear, heaviest under the middle)
/// plus a faint tight contact shadow that defines the edge. Fixed `shadowPath`s, so Core
/// Animation never has to work out the shape: cheap to animate.
final class ShadowView: NSView {
    /// Transparent room around the widget for the shadow to fall into: most below, least on top.
    /// (AppKit coordinates: `bottom` is below the widget.)
    static let insets = NSEdgeInsets(top: 40, left: 56, bottom: 80, right: 56)

    /// The widget's rect inside a window-sized rect.
    static func widgetRect(in window: CGRect) -> CGRect {
        CGRect(x: window.minX + insets.left, y: window.minY + insets.bottom,
               width: window.width - insets.left - insets.right,
               height: window.height - insets.top - insets.bottom)
    }

    /// The window's frame around a widget frame.
    static func windowFrame(around widget: CGRect) -> CGRect {
        CGRect(x: widget.minX - insets.left, y: widget.minY - insets.bottom,
               width: widget.width + insets.left + insets.right,
               height: widget.height + insets.top + insets.bottom)
    }

    var cornerRadius: CGFloat = 36 { didSet { needsLayout = true } }
    /// Plain sublayers: AppKit resets shadow settings on a view's own layer (from `NSView.shadow`).
    private let key = CALayer()
    private let contact = CALayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        for (layer, opacity, radius, drop) in [(key, Float(0.30), CGFloat(18), CGFloat(16)),
                                               (contact, Float(0.16), CGFloat(1), CGFloat(0.5))] {
            layer.shadowColor = NSColor.black.cgColor
            layer.shadowOpacity = opacity
            layer.shadowRadius = radius
            layer.shadowOffset = CGSize(width: 0, height: -drop)
            self.layer?.addSublayer(layer)
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // The view fills the window (macOS 13 views clip to their bounds); the shape is the widget's.
        let widget = Self.widgetRect(in: bounds)
        let path = CGPath(roundedRect: widget, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
        for layer in [key, contact] {
            layer.frame = bounds
            layer.shadowPath = path
        }
        CATransaction.commit()
    }
}
