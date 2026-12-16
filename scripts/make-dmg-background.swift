// Draws Resources/dmg-background.png: the DMG window's background (an arrow from Deck6 to
// Applications, and the first-open hint). Run once after changing it:
//   swiftc scripts/make-dmg-background.swift -o /tmp/dmgbg && /tmp/dmgbg Resources/dmg-background.png
// Laid out for scripts/make-dmg.sh: a 540 pt wide window, icons at (140, 150) and (400, 150).
// Taller than the window so it still covers when Finder hides its tab and path bars.
import AppKit

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "dmg-background.png"
let size = NSSize(width: 540, height: 520)
let scale: CGFloat = 2
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
rep.size = size  // 144 dpi: Finder shows it sharp on Retina.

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

// "Move" over an arrow between the icons (centered on the icons' artwork, which Finder draws
// a little above the position it's given).
let gray = NSColor(calibratedWhite: 0.6, alpha: 1)
gray.setStroke()
let arrowY: CGFloat = 151
let arrow = NSBezierPath()
arrow.lineWidth = 3
arrow.lineCapStyle = .round
arrow.lineJoinStyle = .round
arrow.move(to: NSPoint(x: 232, y: arrowY))
arrow.line(to: NSPoint(x: 302, y: arrowY))
arrow.move(to: NSPoint(x: 291, y: arrowY - 9))
arrow.line(to: NSPoint(x: 303, y: arrowY))
arrow.line(to: NSPoint(x: 291, y: arrowY + 9))
arrow.stroke()

func centered(_ text: NSAttributedString, y: CGFloat, x: CGFloat = size.width / 2) {
    let s = text.size()
    text.draw(at: NSPoint(x: x - s.width / 2, y: y))
}
centered(NSAttributedString(string: "Move", attributes: [
    .font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: gray]), y: arrowY - 30, x: 267)

// The first open, under the icons and their names.
let dark = NSColor(calibratedWhite: 0.13, alpha: 1)
func part(_ t: String, bold: Bool) -> NSAttributedString {
    var a: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 18, weight: bold ? .semibold : .regular), .foregroundColor: dark]
    if bold { a[.underlineStyle] = NSUnderlineStyle.single.rawValue }
    return NSAttributedString(string: t, attributes: a)
}
let hint = NSMutableAttributedString()
hint.append(part("In Applications  →  ", bold: false))
hint.append(part("right-click", bold: true))
hint.append(part("  →  ", bold: false))
hint.append(part("Open", bold: false))
let hintY: CGFloat = 330
centered(hint, y: hintY)

// Step numbers in a column on the left: 1 beside the icons, 2 beside the hint.
func step(_ n: String, midY: CGFloat) {
    let t = NSAttributedString(string: n, attributes: [
        .font: NSFont.systemFont(ofSize: 22, weight: .semibold), .foregroundColor: gray])
    let s = t.size()
    t.draw(at: NSPoint(x: 34 - s.width / 2, y: midY - s.height / 2))
}
step("1", midY: arrowY)
step("2", midY: hintY + hint.size().height / 2)

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("Wrote \(out)")
