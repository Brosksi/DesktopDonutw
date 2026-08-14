import SwiftUI
import AppKit
import Darwin

struct NetworkSpeed {
    let up: Double   // bytes/sec
    let down: Double
}

class NetworkMonitor {
    private var prevRx: UInt64 = 0
    private var prevTx: UInt64 = 0
    private var lastSample = Date()
    private var warmedUp = false

    /// Record baseline without returning speed
    func warmup() {
        let (rx, tx) = sampleBytes()
        prevRx = rx
        prevTx = tx
        lastSample = Date()
        warmedUp = true
    }

    func sample() -> NetworkSpeed {
        let (rx, tx) = sampleBytes()
        let now = Date()
        let interval = now.timeIntervalSince(lastSample)

        // If not warmed up yet, just record and return 0
        let down = prevRx > 0 ? Double(rx - prevRx) / interval : 0
        let up   = prevTx > 0 ? Double(tx - prevTx) / interval : 0

        prevRx = rx
        prevTx = tx
        lastSample = now
        warmedUp = true

        return NetworkSpeed(up: up, down: down)
    }

    private func sampleBytes() -> (rx: UInt64, tx: UInt64) {
        var ifaddr: UnsafeMutablePointer<ifaddrs>? = nil
        guard getifaddrs(&ifaddr) == 0 else { return (0, 0) }
        defer { freeifaddrs(ifaddr) }
        var rx: UInt64 = 0, tx: UInt64 = 0
        var ptr = ifaddr
        while let current = ptr {
            let addr = current.pointee
            if addr.ifa_addr.pointee.sa_family == AF_LINK {
                let name = String(cString: addr.ifa_name)
                if name.hasPrefix("en") || name.hasPrefix("utun") || name == "ppp0" || name == "tap0" || name == "tun0" {
                    let data = unsafeBitCast(addr.ifa_data,
                        to: UnsafeMutablePointer<if_data>.self)
                    rx += UInt64(data.pointee.ifi_ibytes)
                    tx += UInt64(data.pointee.ifi_obytes)
                }
            }
            ptr = current.pointee.ifa_next
        }
        return (rx, tx)
    }
}

struct NetworkGraph: View {
    let history: [NetworkSpeed]

    static let graphW: CGFloat = 225
    static let graphH: CGFloat = 55
    static let yLabelW: CGFloat = 36      // space for Y axis labels

    var body: some View {
        let w = Self.graphW
        let h = Self.graphH
        let plotW = w - Self.yLabelW - 8
        let plotH = h - 16

        Canvas { ctx, size in
            let speeds = history
            if speeds.isEmpty { return }

            let maxVal = max(1.0, speeds.map { max($0.up, $0.down) }.max() ?? 1.0)
            let niceMax = niceCeil(maxVal)
            let yScale = plotH / CGFloat(niceMax)

            let gridCount = 3
            for i in 0...gridCount {
                let y = CGFloat(i) * plotH / CGFloat(gridCount)
                var line = Path()
                line.move(to: CGPoint(x: Self.yLabelW, y: y))
                line.addLine(to: CGPoint(x: w - 4, y: y))
                ctx.stroke(line, with: .color(.white.opacity(0.08)), lineWidth: 0.5)

                let labelVal = niceMax - niceMax * Double(i) / Double(gridCount)
                let labelText = formatSpeed(labelVal)
                ctx.draw(
                    Text(labelText)
                        .font(.system(size: 7, design: .monospaced))
                        .foregroundColor(.white.opacity(0.35)),
                    at: CGPoint(x: Self.yLabelW - 4, y: y),
                    anchor: .trailing
                )
            }

            let stepX = plotW / max(1, CGFloat(speeds.count - 1))

            drawLine(ctx: ctx, speeds: speeds.map { $0.down },
                     stepX: stepX, yScale: yScale, plotH: plotH,
                     color: Color(white: 0.85), dash: [])

            drawLine(ctx: ctx, speeds: speeds.map { $0.up },
                     stepX: stepX, yScale: yScale, plotH: plotH,
                     color: Color(white: 0.55), dash: [3, 3])

            let legendY = CGFloat(plotH + 10)
            ctx.draw(
                Text("\u{25CF} DL")
                    .font(.system(size: 6.5, design: .monospaced))
                    .foregroundColor(.white.opacity(0.5)),
                at: CGPoint(x: Self.yLabelW + 4, y: legendY), anchor: .leading
            )
            ctx.draw(
                Text("\u{25CB} UL")
                    .font(.system(size: 6.5, design: .monospaced))
                    .foregroundColor(.white.opacity(0.4)),
                at: CGPoint(x: Self.yLabelW + 56, y: legendY), anchor: .leading
            )
        }
        .frame(width: w, height: h)
    }

    private func drawLine(ctx: GraphicsContext, speeds: [Double],
                          stepX: CGFloat, yScale: CGFloat, plotH: CGFloat,
                          color: Color, dash: [CGFloat]) {
        if speeds.count < 2 { return }
        var path = Path()
        for i in speeds.indices {
            let x = Self.yLabelW + CGFloat(i) * stepX
            let y = plotH - CGFloat(speeds[i]) * yScale
            if i == 0 { path.move(to: CGPoint(x: x, y: y)) }
            else { path.addLine(to: CGPoint(x: x, y: y)) }
        }
        ctx.stroke(path, with: .color(color), style: StrokeStyle(
            lineWidth: 1.2, dash: dash, dashPhase: 0
        ))
    }

    private func formatSpeed(_ bps: Double) -> String {
        if bps >= 1_000_000 { return String(format: "%.1fMB", bps / 1_000_000) }
        if bps >= 1_000 { return String(format: "%.0fKB", bps / 1_000) }
        return String(format: "%.0f B", bps)
    }

    private func niceCeil(_ val: Double) -> Double {
        if val <= 0 { return 1 }
        let mag = pow(10, floor(log10(val)))
        let norm = val / mag
        let nice: Double
        if norm <= 1 { nice = 1 }
        else if norm <= 2 { nice = 2 }
        else if norm <= 5 { nice = 5 }
        else { nice = 10 }
        return nice * mag
    }
}
