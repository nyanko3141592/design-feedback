// Synthetic travel app screens for the two-branch iPad walkthrough.
import AppKit

let compact = CommandLine.arguments[1] == "compact"
let file = URL(fileURLWithPath: CommandLine.arguments[2])
let bitmap = NSBitmapImageRep(
  bitmapDataPlanes: nil, pixelsWide: 720, pixelsHigh: 1080, bitsPerSample: 8, samplesPerPixel: 4,
  hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
func color(_ hex: Int) -> NSColor {
  NSColor(
    srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 255) / 255,
    blue: CGFloat(hex & 255) / 255, alpha: 1)
}
func rect(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ c: Int, _ radius: Int = 0) {
  color(c).setFill()
  NSBezierPath(
    roundedRect: NSRect(x: x, y: 1080 - y - h, width: w, height: h), xRadius: CGFloat(radius),
    yRadius: CGFloat(radius)
  ).fill()
}
func label(
  _ text: String, _ x: Int, _ y: Int, _ size: CGFloat, _ c: Int, _ weight: NSFont.Weight = .medium
) {
  (text as NSString).draw(
    at: NSPoint(x: x, y: 1080 - y - Int(size * 1.25)),
    withAttributes: [
      .foregroundColor: color(c), .font: NSFont.systemFont(ofSize: size, weight: weight),
    ])
}
func hills(_ points: [(Int, Int)], _ bottom: Int, _ c: Int) {
  let path = NSBezierPath()
  path.move(to: NSPoint(x: 0, y: 1080 - bottom))
  for (x, y) in points { path.line(to: NSPoint(x: x, y: 1080 - y)) }
  path.line(to: NSPoint(x: 720, y: 1080 - bottom))
  path.close()
  color(c).setFill()
  path.fill()
}
let dark = 0x173F39
let end = compact ? 425 : 555
rect(0, 0, 720, 1080, 0xFCFAF4)
rect(0, 0, 720, end, 0xF5D9AA)
rect(452, end - 330, 158, 158, 0xEB794A, 79)
hills(
  [(0, end - 133), (176, end - 247), (345, end - 145), (524, end - 204), (720, end - 114)], end,
  0xBE9979)
hills(
  [(0, end - 172), (99, end - 204), (300, end - 87), (415, end - 119), (720, end - 245)], end,
  0x628873)
hills(
  [(0, end - 121), (178, end - 91), (310, end - 37), (491, end - 73), (720, end - 147)], end, dark)
label("FIELDNOTES", 42, 30, 26, dark, .heavy)
label("01   /   06", 566, 30, 23, dark, .semibold)
label("上高地を歩く", 40, end + 35, 52, dark, .bold)
label("長野県   /   日帰り   /   6.8 km", 43, end + 123, 26, 0x56716A)
let rows = compact ? ["大正池から出発", "梓川沿いの散策路", "河童橋でひと休み"] : ["大正池から出発", "梓川沿いの散策路"]
for (i, text) in rows.enumerated() {
  let y = end + 210 + i * 78
  rect(42, y, 636, 2, 0xD9DED4)
  label(["08:30", "10:00", "11:30"][i], 44, y + 19, 24, 0x64796C, .semibold)
  label(text, 186, y + 16, 28, dark, .semibold)
}
rect(40, 955, 640, 86, dark, 43)
label("旅程に追加", 278, 977, 31, 0xFFFFFF, .bold)
try bitmap.representation(using: .png, properties: [:])!.write(to: file)
