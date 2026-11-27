import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The menu-bar A and its extended crossbar, paired with a small lowercase i.
/// One vector master for both platforms; no tile, gradient, or baked-in color.
struct BrandAIShape: Shape {
    func path(in rect: CGRect) -> Path {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * rect.width / 24, y: rect.minY + y * rect.height / 24)
        }
        var path = Path()
        path.move(to: p(2.5, 21)); path.addLine(to: p(9.5, 6)); path.addLine(to: p(16.5, 21))
        path.move(to: p(5.7, 16.5)); path.addLine(to: p(20, 16.5))
        // A compact lowercase i, with a separated dot and a subtly hooked foot.
        path.move(to: p(19.5, 6)); path.addLine(to: p(19.5, 11))
        path.addQuadCurve(to: p(21, 12), control: p(19.5, 12))
        path.move(to: p(19.5, 2.5)); path.addLine(to: p(19.5, 2.6))
        return path
    }
}

struct BrandAIIcon: View {
    var size: CGFloat = 16
    var body: some View {
        Self.image(size: size).resizable().frame(width: size, height: size)
            .accessibilityHidden(true)
    }
    /// Image-backed labels also work in native tab bars and toolbars.
    static func image(size: CGFloat = 16) -> Image {
        let bounds = CGRect(x: 0, y: 0, width: size, height: size)
        let shape = BrandAIShape().path(in: bounds).cgPath
        func draw(_ context: CGContext) {
            context.setStrokeColor(CGColor(gray: 0, alpha: 1))
            context.setLineWidth(size * 0.085)
            context.setLineCap(.round); context.setLineJoin(.round)
            context.addPath(shape); context.strokePath()
        }
        #if os(macOS)
        let image = NSImage(size: bounds.size, flipped: true) { _ in
            if let context = NSGraphicsContext.current?.cgContext { draw(context) }
            return true
        }
        image.isTemplate = true
        return Image(nsImage: image)
        #else
        let image = UIGraphicsImageRenderer(size: bounds.size).image { draw($0.cgContext) }
        return Image(uiImage: image.withRenderingMode(.alwaysTemplate))
        #endif
    }
}
