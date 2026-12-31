import ActionGlassCore
import AppKit

enum IconState: Equatable {
    case idle, offline, success, failure
    case queued(count: Int)
    case running(fraction: Double?, count: Int)

    var isAnimated: Bool {
        switch self { case .running, .queued: true; default: false }
    }
}

/// Draws the menu bar icon for a state. `phase` runs 0..<1 and drives the animation.
enum StatusIcon {
    static func image(_ state: IconState, prefs: Preferences, phase: Double, badge: Bool) -> NSImage {
        let running = NSColor(hex: prefs.runningColor), good = NSColor(hex: prefs.successColor), bad = NSColor(hex: prefs.failureColor)
        let stateColor: NSColor = switch state {
        case .running, .queued: running
        case .success: good
        case .failure: bad
        case .idle, .offline: .labelColor
        }
        let color = prefs.colorIcon ? stateColor : .black
        let style = prefs.iconStyle
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            draw(state, style: style, color: color, track: prefs.colorIcon ? .labelColor : .black, phase: phase, in: rect)
            if badge {
                let dot = NSRect(x: 11.5, y: 11.5, width: 6, height: 6)
                NSGraphicsContext.current?.compositingOperation = .clear
                NSBezierPath(ovalIn: dot.insetBy(dx: -1.2, dy: -1.2)).fill()
                NSGraphicsContext.current?.compositingOperation = .sourceOver
                (prefs.colorIcon ? bad : .black).setFill()
                NSBezierPath(ovalIn: dot).fill()
            }
            return true
        }
        image.isTemplate = !prefs.colorIcon
        return image
    }

    private static func draw(_ state: IconState, style: IconStyle, color: NSColor, track: NSColor, phase: Double, in rect: NSRect) {
        if style == .symbol { return drawSymbol(state, color: color, phase: phase, in: rect) }
        let center = NSPoint(x: rect.midX, y: rect.midY)
        let radius: CGFloat = 7

        let ring = NSBezierPath(ovalIn: NSRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        ring.lineWidth = style == .pie ? 1.4 : 2

        func arc(from: Double, length: Double) {
            let path = NSBezierPath()
            path.appendArc(withCenter: center, radius: radius, startAngle: 90 - from * 360, endAngle: 90 - (from + length) * 360, clockwise: true)
            path.lineWidth = 2
            path.lineCapStyle = .round
            color.setStroke()
            path.stroke()
        }

        switch state {
        case .running(let fraction, let count):
            if style == .pie {
                color.setStroke(); ring.stroke()
                let wedge = NSBezierPath()
                wedge.move(to: center)
                let start = fraction == nil ? phase : 0
                wedge.appendArc(withCenter: center, radius: 5, startAngle: 90 - start * 360,
                                endAngle: 90 - (start + max(fraction ?? 0.25, 0.03)) * 360, clockwise: true)
                wedge.close()
                color.setFill(); wedge.fill()
                return
            }
            track.withAlphaComponent(0.25).setStroke(); ring.stroke()
            if let fraction { arc(from: 0, length: max(fraction, 0.04)) } else { arc(from: phase, length: 0.28) }
            let pulse = 0.55 + 0.45 * cos(phase * 2 * .pi)
            if count > 1 {
                glyph(text: "\(min(count, 9))", color: color, center: center)
            } else {
                play(center: center, color: color.withAlphaComponent(pulse))
            }
        case .queued:
            track.withAlphaComponent(0.25).setStroke(); ring.stroke()
            arc(from: phase, length: 0.12)
        case .success, .failure:
            color.setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1)).fill()
            NSGraphicsContext.current?.compositingOperation = .destinationOut
            let mark = NSBezierPath()
            if state == .success {
                mark.move(to: NSPoint(x: 5.4, y: 8.9)); mark.line(to: NSPoint(x: 8, y: 6.3)); mark.line(to: NSPoint(x: 12.6, y: 11.7))
            } else {
                mark.move(to: NSPoint(x: 6.2, y: 6.2)); mark.line(to: NSPoint(x: 11.8, y: 11.8))
                mark.move(to: NSPoint(x: 11.8, y: 6.2)); mark.line(to: NSPoint(x: 6.2, y: 11.8))
            }
            mark.lineWidth = 1.9
            mark.lineCapStyle = .round
            mark.lineJoinStyle = .round
            NSColor.black.setStroke(); mark.stroke()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
        case .idle, .offline:
            let faded = color.withAlphaComponent(state == .offline ? 0.4 : 0.85)
            faded.setStroke()
            ring.lineWidth = 1.5
            if state == .offline { ring.setLineDash([2.5, 2.5], count: 2, phase: 0) }
            ring.stroke()
            play(center: center, color: faded)
        }
    }

    private static func play(center: NSPoint, color: NSColor) {
        let path = NSBezierPath()
        path.move(to: NSPoint(x: center.x - 1.9, y: center.y + 3))
        path.line(to: NSPoint(x: center.x + 3.1, y: center.y))
        path.line(to: NSPoint(x: center.x - 1.9, y: center.y - 3))
        path.close()
        path.lineJoinStyle = .round
        color.setFill(); path.fill()
    }

    private static func glyph(text: String, color: NSColor, center: NSPoint) {
        let string = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 9, weight: .bold), .foregroundColor: color,
        ])
        let size = string.size()
        string.draw(at: NSPoint(x: center.x - size.width / 2, y: center.y - size.height / 2))
    }

    private static func drawSymbol(_ state: IconState, color: NSColor, phase: Double, in rect: NSRect) {
        let name = switch state {
        case .running: "arrow.triangle.2.circlepath"
        case .queued: "clock"
        case .success: "checkmark.circle.fill"
        case .failure: "xmark.octagon.fill"
        case .idle: "play.circle"
        case .offline: "wifi.slash"
        }
        let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
            .applying(.init(paletteColors: [color]))
        guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config) else { return }
        NSGraphicsContext.saveGraphicsState()
        if case .running = state {
            let turn = NSAffineTransform()
            turn.translateX(by: rect.midX, yBy: rect.midY)
            turn.rotate(byDegrees: -phase * 180) // the symbol looks the same after half a turn
            turn.translateX(by: -rect.midX, yBy: -rect.midY)
            turn.concat()
        }
        symbol.draw(in: NSRect(x: rect.midX - symbol.size.width / 2, y: rect.midY - symbol.size.height / 2,
                               width: symbol.size.width, height: symbol.size.height))
        NSGraphicsContext.restoreGraphicsState()
    }
}
