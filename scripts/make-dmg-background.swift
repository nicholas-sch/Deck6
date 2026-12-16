// Draws Resources/dmg-background.png: the DMG window's background (an arrow from Deck6 to
// Applications, and the first-open hint). Run once after changing it:
//   swiftc scripts/make-dmg-background.swift -o /tmp/dmgbg && /tmp/dmgbg Resources/dmg-background.png
// Laid out for scripts/make-dmg.sh: a 540 × 332 pt window, icons centered at (140, 160) and (400, 160).
import AppKit

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "dmg-background.png"
let size = NSSize(width: 540, height: 332)
let scale: CGFloat = 2
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
rep.size = size  // 144 dpi: Finder shows it sharp on Retina at 540 × 332 pt.

NSGraphicsContext.saveGraphicsState()
let bitmap = NSGraphicsContext(bitmapImageRep: rep)!
NSGraphicsContext.current = NSGraphicsContext(cgContext: bitmap.cgContext, flipped: true)
// Finder's icon positions count from the top; flip so this file does too.
let flip = NSAffineTransform()
flip.translateX(by: 0, yBy: size.height)
flip.scaleX(by: 1, yBy: -1)
flip.concat()

NSColor(calibratedWhite: 0.965, alpha: 1).setFill()
NSRect(origin: .zero, size: size).fill()

// Arrow between the icons.
let gray = NSColor(calibratedWhite: 0.62, alpha: 1)
gray.setStroke()
let arrow = NSBezierPath()
arrow.lineWidth = 3
arrow.lineCapStyle = .round
arrow.lineJoinStyle = .round
arrow.move(to: NSPoint(x: 226, y: 150))
arrow.line(to: NSPoint(x: 314, y: 150))
arrow.move(to: NSPoint(x: 302, y: 140))
arrow.line(to: NSPoint(x: 315, y: 150))
arrow.line(to: NSPoint(x: 302, y: 160))
arrow.stroke()

func centered(_ text: NSAttributedString, y: CGFloat) {
    let s = text.size()
    text.draw(at: NSPoint(x: (size.width - s.width) / 2, y: y))
}
let dark = NSColor(calibratedWhite: 0.13, alpha: 1)
let hint = NSMutableAttributedString(string: "Then in Applications, ", attributes: [
    .font: NSFont.systemFont(ofSize: 15), .foregroundColor: dark])
hint.append(NSAttributedString(string: "right-click Deck6 → Open", attributes: [
    .font: NSFont.systemFont(ofSize: 15, weight: .semibold), .foregroundColor: dark]))
centered(hint, y: 262)
centered(NSAttributedString(string: "Double-clicking only shows a warning", attributes: [
    .font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor(calibratedWhite: 0.5, alpha: 1)]), y: 286)

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("Wrote \(out)")
