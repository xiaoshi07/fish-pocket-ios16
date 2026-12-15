import CoreGraphics
import Foundation

/// SVG path data (the `d` of a `<path>`) as a CGPath: a connector's mark comes from the Fish Pocket
/// service this way (`ConnectorList`), so a new one needs no update. Every command of the SVG
/// spec, absolute and relative, with its shorthands (numbers run together as `-.5.5`, arc flags
/// as `0011`); nil for data it cannot read, rather than half a mark.
enum SVGPath {
    static func parse(_ data: String) -> CGPath? {
        var scanner = Scanner(bytes: Array(data.utf8))
        let path = CGMutablePath()
        var command: UInt8?
        var current = CGPoint.zero
        var start = CGPoint.zero
        // The last control points, for S and T to mirror.
        var cubic: CGPoint?
        var quad: CGPoint?

        while true {
            scanner.skipSeparators()
            if scanner.atEnd { break }
            if let letter = scanner.letter() {
                command = letter
            } else if command == nil {
                return nil
            }
            guard let letter = command else { return nil }
            let relative = letter >= UInt8(ascii: "a")
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                relative ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
            }
            // Anything but a move needs a place to start from.
            if path.isEmpty, letter != UInt8(ascii: "M"), letter != UInt8(ascii: "m") { return nil }
            var nextCubic: CGPoint?
            var nextQuad: CGPoint?
            switch letter | 0x20 {
            case UInt8(ascii: "m"):
                guard let x = scanner.number(), let y = scanner.number() else { return nil }
                current = point(x, y)
                start = current
                path.move(to: current)
                // Pairs after a move are lines.
                command = relative ? UInt8(ascii: "l") : UInt8(ascii: "L")
            case UInt8(ascii: "l"):
                guard let x = scanner.number(), let y = scanner.number() else { return nil }
                current = point(x, y)
                path.addLine(to: current)
            case UInt8(ascii: "h"):
                guard let x = scanner.number() else { return nil }
                current = CGPoint(x: relative ? current.x + x : x, y: current.y)
                path.addLine(to: current)
            case UInt8(ascii: "v"):
                guard let y = scanner.number() else { return nil }
                current = CGPoint(x: current.x, y: relative ? current.y + y : y)
                path.addLine(to: current)
            case UInt8(ascii: "c"):
                guard let x1 = scanner.number(), let y1 = scanner.number(), let x2 = scanner.number(), let y2 = scanner.number(),
                      let x = scanner.number(), let y = scanner.number() else { return nil }
                let control1 = point(x1, y1), control2 = point(x2, y2), end = point(x, y)
                path.addCurve(to: end, control1: control1, control2: control2)
                current = end
                nextCubic = control2
            case UInt8(ascii: "s"):
                guard let x2 = scanner.number(), let y2 = scanner.number(), let x = scanner.number(), let y = scanner.number() else { return nil }
                let control1 = cubic.map { CGPoint(x: 2 * current.x - $0.x, y: 2 * current.y - $0.y) } ?? current
                let control2 = point(x2, y2), end = point(x, y)
                path.addCurve(to: end, control1: control1, control2: control2)
                current = end
                nextCubic = control2
            case UInt8(ascii: "q"):
                guard let x1 = scanner.number(), let y1 = scanner.number(), let x = scanner.number(), let y = scanner.number() else { return nil }
                let control = point(x1, y1), end = point(x, y)
                path.addQuadCurve(to: end, control: control)
                current = end
                nextQuad = control
            case UInt8(ascii: "t"):
                guard let x = scanner.number(), let y = scanner.number() else { return nil }
                let control = quad.map { CGPoint(x: 2 * current.x - $0.x, y: 2 * current.y - $0.y) } ?? current
                let end = point(x, y)
                path.addQuadCurve(to: end, control: control)
                current = end
                nextQuad = control
            case UInt8(ascii: "a"):
                guard let rx = scanner.number(), let ry = scanner.number(), let rotation = scanner.number(),
                      let large = scanner.flag(), let sweep = scanner.flag(),
                      let x = scanner.number(), let y = scanner.number() else { return nil }
                let end = point(x, y)
                arc(path, from: current, to: end, rx: rx, ry: ry, rotation: rotation, large: large, sweep: sweep)
                current = end
            case UInt8(ascii: "z"):
                path.closeSubpath()
                current = start
                // Nothing follows a close but another command.
                command = nil
            default:
                return nil
            }
            cubic = nextCubic
            quad = nextQuad
        }
        return path.isEmpty ? nil : path
    }

    /// An elliptical arc as cubic curves, a quarter turn at most each (SVG 1.1, implementation notes F.6.5).
    private static func arc(_ path: CGMutablePath, from p0: CGPoint, to p1: CGPoint, rx: CGFloat, ry: CGFloat, rotation: CGFloat, large: Bool, sweep: Bool) {
        guard p0 != p1 else { return }
        var rx = abs(rx), ry = abs(ry)
        guard rx > 0, ry > 0 else { path.addLine(to: p1); return }
        let phi = rotation * .pi / 180
        let cosPhi = cos(phi), sinPhi = sin(phi)
        let dx = (p0.x - p1.x) / 2, dy = (p0.y - p1.y) / 2
        let x1 = cosPhi * dx + sinPhi * dy
        let y1 = -sinPhi * dx + cosPhi * dy
        // Radii too small to reach are scaled up until they do.
        let lambda = x1 * x1 / (rx * rx) + y1 * y1 / (ry * ry)
        if lambda > 1 { rx *= lambda.squareRoot(); ry *= lambda.squareRoot() }
        let numerator = rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1
        let denominator = rx * rx * y1 * y1 + ry * ry * x1 * x1
        let coefficient = (large != sweep ? 1 : -1) * (max(0, numerator / denominator)).squareRoot()
        let cxp = coefficient * rx * y1 / ry
        let cyp = coefficient * -ry * x1 / rx
        let cx = cosPhi * cxp - sinPhi * cyp + (p0.x + p1.x) / 2
        let cy = sinPhi * cxp + cosPhi * cyp + (p0.y + p1.y) / 2
        func angle(_ ux: CGFloat, _ uy: CGFloat, _ vx: CGFloat, _ vy: CGFloat) -> CGFloat {
            atan2(ux * vy - uy * vx, ux * vx + uy * vy)
        }
        let ux = (x1 - cxp) / rx, uy = (y1 - cyp) / ry
        let vx = (-x1 - cxp) / rx, vy = (-y1 - cyp) / ry
        let theta = angle(1, 0, ux, uy)
        var delta = angle(ux, uy, vx, vy)
        if !sweep, delta > 0 { delta -= 2 * .pi }
        if sweep, delta < 0 { delta += 2 * .pi }
        let segments = max(1, Int((abs(delta) / (.pi / 2)).rounded(.up)))
        let step = delta / CGFloat(segments)
        let handle = 4 / 3 * tan(step / 4)
        func onEllipse(_ a: CGFloat) -> CGPoint {
            CGPoint(x: cx + rx * cos(a) * cosPhi - ry * sin(a) * sinPhi, y: cy + rx * cos(a) * sinPhi + ry * sin(a) * cosPhi)
        }
        func tangent(_ a: CGFloat) -> CGPoint {
            CGPoint(x: -rx * sin(a) * cosPhi - ry * cos(a) * sinPhi, y: -rx * sin(a) * sinPhi + ry * cos(a) * cosPhi)
        }
        for index in 0..<segments {
            let a1 = theta + CGFloat(index) * step, a2 = a1 + step
            let e1 = onEllipse(a1), d1 = tangent(a1), d2 = tangent(a2)
            let e2 = index == segments - 1 ? p1 : onEllipse(a2)
            path.addCurve(to: e2,
                          control1: CGPoint(x: e1.x + handle * d1.x, y: e1.y + handle * d1.y),
                          control2: CGPoint(x: e2.x - handle * d2.x, y: e2.y - handle * d2.y))
        }
    }

    private struct Scanner {
        let bytes: [UInt8]
        var index = 0

        var atEnd: Bool { index >= bytes.count }

        mutating func skipSeparators() {
            while index < bytes.count, [0x20, 0x09, 0x0A, 0x0D, 0x0C, UInt8(ascii: ",")].contains(bytes[index]) { index += 1 }
        }

        /// The command letter next, if that is what comes.
        mutating func letter() -> UInt8? {
            guard index < bytes.count else { return nil }
            let byte = bytes[index] | 0x20
            guard byte >= UInt8(ascii: "a"), byte <= UInt8(ascii: "z"), byte != UInt8(ascii: "e") else { return nil }
            index += 1
            return bytes[index - 1]
        }

        mutating func number() -> CGFloat? {
            skipSeparators()
            let begin = index
            if index < bytes.count, bytes[index] == UInt8(ascii: "-") || bytes[index] == UInt8(ascii: "+") { index += 1 }
            var digits = false, dot = false
            while index < bytes.count {
                let byte = bytes[index]
                if byte >= UInt8(ascii: "0"), byte <= UInt8(ascii: "9") {
                    digits = true
                } else if byte == UInt8(ascii: "."), !dot {
                    dot = true
                } else {
                    break
                }
                index += 1
            }
            guard digits else { index = begin; return nil }
            if index < bytes.count, bytes[index] | 0x20 == UInt8(ascii: "e") {
                var probe = index + 1
                if probe < bytes.count, bytes[probe] == UInt8(ascii: "-") || bytes[probe] == UInt8(ascii: "+") { probe += 1 }
                if probe < bytes.count, bytes[probe] >= UInt8(ascii: "0"), bytes[probe] <= UInt8(ascii: "9") {
                    index = probe
                    while index < bytes.count, bytes[index] >= UInt8(ascii: "0"), bytes[index] <= UInt8(ascii: "9") { index += 1 }
                }
            }
            guard let value = Double(String(decoding: bytes[begin..<index], as: UTF8.self)) else { index = begin; return nil }
            return CGFloat(value)
        }

        /// An arc's flag: one digit, which may run into what follows.
        mutating func flag() -> Bool? {
            skipSeparators()
            guard index < bytes.count, bytes[index] == UInt8(ascii: "0") || bytes[index] == UInt8(ascii: "1") else { return nil }
            index += 1
            return bytes[index - 1] == UInt8(ascii: "1")
        }
    }
}
