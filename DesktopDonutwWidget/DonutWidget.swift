import WidgetKit
import SwiftUI
import AppKit

// MARK: - Timeline Entry

struct DonutEntry: TimelineEntry {
    let date: Date
    let A: Double
    let B: Double
    let isTorus: Bool
    let cpu: String
    let mem: String
    let gpu: String
    let dsk: String
    let netDown: String
    let netUp: String
    let screenHours: [Double]
}

// MARK: - Timeline Provider

struct DonutProvider: TimelineProvider {
    func placeholder(in context: Context) -> DonutEntry {
        DonutEntry(date: Date(), A: 0, B: 0, isTorus: true,
                   cpu: "CPU —", mem: "MEM —", gpu: "GPU —", dsk: "DSK —",
                   netDown: "0", netUp: "0", screenHours: [])
    }

    func getSnapshot(in context: Context, completion: @escaping (DonutEntry) -> Void) {
        let s = fetchStats()
        completion(DonutEntry(date: Date(), A: 0, B: 0, isTorus: true,
                              cpu: s.cpu, mem: s.mem, gpu: s.gpu, dsk: s.dsk,
                              netDown: s.down, netUp: s.up, screenHours: fetchScreenHours()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<DonutEntry>) -> Void) {
        var entries: [DonutEntry] = []
        let now = Date()
        var A = 0.0, B = 0.0
        let isTorus = Calendar.current.component(.minute, from: now) % 2 == 0

        let s = fetchStats()
        let screen = fetchScreenHours()

        for i in 0..<20 {
            let entryDate = Calendar.current.date(byAdding: .second, value: i * 3, to: now)!
            entries.append(DonutEntry(date: entryDate, A: A, B: B, isTorus: isTorus,
                                      cpu: s.cpu, mem: s.mem, gpu: s.gpu, dsk: s.dsk,
                                      netDown: s.down, netUp: s.up, screenHours: screen))
            A += 0.08
            B += 0.04
        }

        let timeline = Timeline(entries: entries, policy: .atEnd)
        completion(timeline)
    }

    private func fetchStats() -> (cpu: String, mem: String, gpu: String, dsk: String, down: String, up: String) {
        var cpuStr = "CPU --%"
        var memStr = "MEM --"
        var gpuStr = "GPU --"
        var dskStr = "DSK --"
        var downStr = "0 KB/s"
        var upStr = "0 KB/s"

        // CPU
        var infoCount = UInt32(CPU_STATE_MAX)
        var info = host_cpu_load_info_data_t()
        let host = mach_host_self()
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(infoCount)) { p in
                host_statistics(host, HOST_CPU_LOAD_INFO, p, &infoCount)
            }
        }
        if kr == KERN_SUCCESS {
            let total = UInt64(info.cpu_ticks.0 + info.cpu_ticks.1 + info.cpu_ticks.2 + info.cpu_ticks.3)
            let idle = UInt64(info.cpu_ticks.3)
            let used = total >= idle ? total - idle : 0
            if total > 0 {
                cpuStr = "CPU \(used * 100 / total)%"
            }
        }

        // MEM
        var vmStats = vm_statistics64_data_t()
        var vmCount = UInt32(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let kr2 = withUnsafeMutablePointer(to: &vmStats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(vmCount)) { p in
                host_statistics64(host, HOST_VM_INFO64, p, &vmCount)
            }
        }
        if kr2 == KERN_SUCCESS {
            let pageSize = UInt64(vm_page_size)
            let usedPages = UInt64(vmStats.active_count + vmStats.wire_count + vmStats.compressor_page_count)
            let totalPages = usedPages + UInt64(vmStats.inactive_count + vmStats.free_count + vmStats.purgeable_count)
            if totalPages > 0 {
                let usedGB = Double(usedPages * pageSize) / 1_073_741_824
                let totalGB = Double(totalPages * pageSize) / 1_073_741_824
                memStr = String(format: "MEM %.1f/%.1f GB %d%%", usedGB, totalGB, usedPages * 100 / totalPages)
            }
        }

        gpuStr = "GPU Apple"

        // DSK
        if let attrs = try? FileManager.default.attributesOfFileSystem(forPath: "/") {
            if let total = attrs[.systemSize] as? NSNumber, let free = attrs[.systemFreeSize] as? NSNumber {
                let usedGB = (total.uint64Value - free.uint64Value) / 1_073_741_824
                let totalGB = total.uint64Value / 1_073_741_824
                let pct = total.uint64Value > 0 ? Int((total.uint64Value - free.uint64Value) * 100 / total.uint64Value) : 0
                dskStr = "DSK \(usedGB)/\(totalGB) GB \(pct)%"
            }
        }

        // NET
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        if getifaddrs(&ifaddr) == 0, let start = ifaddr {
            var totalBytes: UInt64 = 0
            var ptr: UnsafeMutablePointer<ifaddrs>? = start
            while let p = ptr {
                if let name = p.pointee.ifa_name {
                    let n = String(cString: name)
                    if n.hasPrefix("en") || n.hasPrefix("en0") {
                        let data = p.pointee.ifa_data?.assumingMemoryBound(to: if_data.self)
                        if let d = data {
                            totalBytes += UInt64(d.pointee.ifi_ibytes) + UInt64(d.pointee.ifi_obytes)
                        }
                    }
                }
                ptr = p.pointee.ifa_next
            }
            freeifaddrs(start)

            let mb = Double(totalBytes) / 1_048_576
            if mb >= 1024 {
                downStr = String(format: "%.1f GB", mb / 1024)
            } else {
                downStr = String(format: "%.0f MB", mb)
            }
            upStr = ""
        }

        return (cpuStr, memStr, gpuStr, dskStr, downStr, upStr)
    }

    private func fetchScreenHours() -> [Double] {
        // Simplified: return placeholder
        return []
    }
}

// MARK: - Widget Views

struct DonutWidgetEntryView: View {
    var entry: DonutEntry
    @Environment(\.widgetFamily) var family

    var body: some View {
        switch family {
        case .systemSmall:
            smallView
        case .systemMedium:
            mediumView
        default:
            mediumView
        }
    }

    private var smallView: some View {
        VStack(spacing: 2) {
            Text(renderShape(A: entry.A, B: entry.B, isTorus: entry.isTorus, sw: 30, sh: 15, fontSize: 5))
                .font(.system(size: 5, design: .monospaced))
                .foregroundColor(Color(white: 0.85))
                .lineSpacing(0)

            Text("\(entry.cpu)  \(entry.mem.prefix(12))")
                .font(.system(size: 7, design: .monospaced))
                .foregroundColor(Color(white: 0.7))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(white: 0.12).opacity(0.88))
    }

    private var mediumView: some View {
        HStack(spacing: 8) {
            Text(renderShape(A: entry.A, B: entry.B, isTorus: entry.isTorus, sw: 22, sh: 22, fontSize: 5))
                .font(.system(size: 5, design: .monospaced))
                .foregroundColor(Color(white: 0.85))
                .lineSpacing(0)

            VStack(alignment: .leading, spacing: 2) {
                Text(entry.cpu).font(.system(size: 7, design: .monospaced)).foregroundColor(Color(white: 0.8))
                Text(entry.mem).font(.system(size: 7, design: .monospaced)).foregroundColor(Color(white: 0.8))
                Text(entry.gpu).font(.system(size: 7, design: .monospaced)).foregroundColor(Color(white: 0.8))
                Text(entry.dsk).font(.system(size: 7, design: .monospaced)).foregroundColor(Color(white: 0.8))
                Spacer()
                if entry.isTorus {
                    Text(renderTorusMini(A: entry.A, B: entry.B))
                        .font(.system(size: 6, design: .monospaced))
                        .foregroundColor(Color(white: 0.6))
                        .lineSpacing(0)
                }
            }
            .padding(.vertical, 6)
        }
        .padding(.leading, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(white: 0.12).opacity(0.88))
    }
}

// MARK: - Widget Configuration

@main struct DonutWidget: Widget {
    let kind = "com.divayagarwal.DesktopDonutw.donut"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: DonutProvider()) { entry in
            DonutWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("Spinning Donut")
        .description("A spinning ASCII donut with live system stats")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

// MARK: - Shape Renderers

func renderShape(A: Double, B: Double, isTorus: Bool, sw: Int, sh: Int, fontSize: Double) -> String {
    if isTorus {
        return renderTorusWidget(A: A, B: B, sw: sw, sh: sh)
    } else {
        return renderSaddleWidget(A: A, B: B, sw: sw, sh: sh)
    }
}

func renderTorusMini(A: Double, B: Double) -> String {
    return renderTorusWidget(A: A, B: B, sw: 16, sh: 8)
}

func renderTorusWidget(A: Double, B: Double, sw: Int, sh: Int) -> String {
    let r = 2.0, R = min(Double(sw), Double(sh)) * 0.3
    let K1 = 40.0
    let K2 = Double(sw) * K1 * 3.0 / (8.0 * (R + r))

    var chars = [[Character]](repeating: [Character](repeating: " ", count: sw), count: sh)
    var zbuf  = [[Double]](repeating: [Double](repeating: 0, count: sw), count: sh)
    let shades: [Character] = Array(".,-~:;=!*#$@")

    var theta = 0.0
    while theta < 2 * Double.pi {
        var phi = 0.0
        while phi < 2 * Double.pi {
            let circX = R + r * cos(theta)
            let circY = r * sin(theta)
            let x1 = circX * cos(phi)
            let y1 = circY
            let z1 = circX * sin(phi)
            let y2 = y1 * cos(A) - z1 * sin(A)
            let z2 = y1 * sin(A) + z1 * cos(A)
            let x2 = x1
            let x  = x2 * cos(B) - y2 * sin(B)
            let y  = x2 * sin(B) + y2 * cos(B)
            let z  = z2 + K1
            let ooz = 1.0 / z
            let xp  = sw / 2 + Int(K2 * ooz * x)
            let yp  = sh / 2 - Int(K2 * ooz * y)
            let nx0 = cos(theta) * cos(phi)
            let ny0 = cos(theta) * sin(phi)
            let nz0 = sin(theta)
            let nx1 = nx0
            let ny1 = ny0 * cos(A) - nz0 * sin(A)
            let nz1 = ny0 * sin(A) + nz0 * cos(A)
            let ndx = nx1 * cos(B) - ny1 * sin(B)
            let ndy = nx1 * sin(B) + ny1 * cos(B)
            let ndz = nz1
            let nlen = sqrt(ndx * ndx + ndy * ndy + ndz * ndz)
            let lx = ndx / nlen, ly = ndy / nlen, lz = ndz / nlen
            let illum = lx * 0 + ly * 1 + lz * (-1)
            var idx = Int((illum + 1) * 6)
            idx = max(0, min(11, idx))
            if xp >= 0, xp < sw, yp >= 0, yp < sh, ooz > zbuf[yp][xp] {
                zbuf[yp][xp] = ooz
                chars[yp][xp] = shades[idx]
            }
            phi += 0.02
        }
        theta += 0.07
    }
    return chars.map { String($0) }.joined(separator: "\n")
}

func renderSaddleWidget(A: Double, B: Double, sw: Int, sh: Int) -> String {
    let a = 3.5, b = 2.5, K1 = 100.0, K2 = 5.0 * (a + b), zoom = 1.8

    var chars = [[Character]](repeating: [Character](repeating: " ", count: sw), count: sh)
    var zbuf  = [[Double]](repeating: [Double](repeating: 0, count: sw), count: sh)
    let shades: [Character] = Array(".,-~:;=!*#$@")

    var u = -a
    while u <= a {
        var v = -b
        while v <= b {
            let x0 = u * cos(B) - v * sin(B)
            let y0 = u * sin(B) + v * cos(B)
            let z0 = (x0 * x0) / (a * a) - (y0 * y0) / (b * b)

            let x1 = x0
            let y1 = y0 * cos(A) - z0 * sin(A)
            let z1 = y0 * sin(A) + z0 * cos(A)

            let x = x1 * zoom
            let y = y1 * zoom
            let z = z1 + K1 * 0.5

            let ooz = 1.0 / z
            let K2s = K2 * zoom
            let xp = sw / 2 + Int(K2s * ooz * x)
            let yp = sh / 2 - Int(K2s * ooz * y)

            let nx = 2 * x0 / (a * a)
            let ny = 2 * y0 / (b * b)
            let nz = Double(1)
            let nlen = sqrt(nx * nx + ny * ny + nz * nz)
            let lx = nx / nlen, ly = ny / nlen, lz = nz / nlen
            var illum = lx * 0 + ly * (-1) + lz * 1
            illum = max(-1, min(1, illum))
            var idx = Int((illum + 1) * 6)
            idx = max(0, min(11, idx))

            if xp >= 0, xp < sw, yp >= 0, yp < sh, ooz > zbuf[yp][xp] {
                zbuf[yp][xp] = ooz
                chars[yp][xp] = shades[idx]
            }
            v += 0.04
        }
        u += 0.04
    }
    return chars.map { String($0) }.joined(separator: "\n")
}
