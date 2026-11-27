import AppKit
let output = CommandLine.arguments[1]
let image = NSImage(size: NSSize(width: 1024, height: 1024), flipped: false) { rect in
    let tile = NSBezierPath(roundedRect: rect.insetBy(dx: 88, dy: 88), xRadius: 190, yRadius: 190)
    NSColor(calibratedRed: 0.105, green: 0.10, blue: 0.15, alpha: 1).setFill(); tile.fill()
    let mark = NSBezierPath()
    mark.move(to: NSPoint(x: 290, y: 340)); mark.line(to: NSPoint(x: 500, y: 740)); mark.line(to: NSPoint(x: 710, y: 340))
    mark.lineWidth = 65; mark.lineCapStyle = .round; mark.lineJoinStyle = .round
    NSColor(calibratedRed: 0.68, green: 0.60, blue: 1, alpha: 1).setStroke(); mark.stroke()
    let cross = NSBezierPath()
    cross.move(to: NSPoint(x: 385, y: 445)); cross.line(to: NSPoint(x: 770, y: 445)); cross.lineWidth = 60; cross.lineCapStyle = .round
    NSColor.white.setStroke(); cross.stroke()
    return true
}
let bitmap = NSBitmapImageRep(data: image.tiffRepresentation!)!
try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: output))
