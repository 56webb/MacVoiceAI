import AppKit

/// 選單列甜筒。用模板色繪製，會跟著選單列深淺變色。
enum StatusBarIcon {
    static let iceCream: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            drawIceCream()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "MacVoiceAI"
        return image
    }()

    private static func drawIceCream() {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.setFillColor(NSColor.black.cgColor)

        // 上層冰淇淋
        ctx.fillEllipse(in: CGRect(x: 5.5, y: 0.3, width: 7.0, height: 5.8))
        // 下層冰淇淋
        ctx.fillEllipse(in: CGRect(x: 3.1, y: 3.5, width: 11.8, height: 7.4))

        let cone = CGMutablePath()
        cone.move(to: CGPoint(x: 4.5, y: 8.6))
        cone.addLine(to: CGPoint(x: 13.5, y: 8.6))
        cone.addLine(to: CGPoint(x: 9.0, y: 17.3))
        cone.closeSubpath()
        ctx.addPath(cone)
        ctx.fillPath()

        // 餅乾杯的橫紋挖空，讓它不像交通錐
        ctx.saveGState()
        ctx.addPath(cone)
        ctx.clip()
        ctx.setBlendMode(.destinationOut)
        ctx.setStrokeColor(NSColor.black.cgColor)
        ctx.setLineWidth(0.85)
        ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: 6.15, y: 11.0))
        ctx.addLine(to: CGPoint(x: 11.85, y: 11.0))
        ctx.move(to: CGPoint(x: 7.15, y: 13.35))
        ctx.addLine(to: CGPoint(x: 10.85, y: 13.35))
        ctx.strokePath()
        ctx.restoreGState()
    }
}
