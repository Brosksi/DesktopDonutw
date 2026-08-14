import SwiftUI
import AppKit
import CoreAudio

struct ClickHandler: NSViewRepresentable {
    let onSingle: () -> Void
    let onDouble: () -> Void
    let onTriple: () -> Void

    func makeNSView(context: Context) -> NSView {
        let v = ClickHandlerView()
        v.onSingle = onSingle
        v.onDouble = onDouble
        v.onTriple = onTriple
        return v
    }
    func updateNSView(_: NSView, context: Context) {}
}

private class ClickHandlerView: NSView {
    var onSingle: (() -> Void)?
    var onDouble: (() -> Void)?
    var onTriple: (() -> Void)?
    private var work: DispatchWorkItem?
    private var lastClick = Date.distantPast

    override var acceptsFirstResponder: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let g = NSClickGestureRecognizer(target: self, action: #selector(clicked))
        g.numberOfClicksRequired = 1
        self.addGestureRecognizer(g)
    }

    @objc private func clicked() {
        let now = Date()
        let gap = now.timeIntervalSince(lastClick)
        lastClick = now

        if gap < 0.3 {
            work?.cancel()
            work = nil
            lastClick = .distantPast
            onDouble?()
        } else {
            work?.cancel()
            let w = DispatchWorkItem { [weak self] in self?.onSingle?() }
            work = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: w)
        }
    }

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        if event.clickCount >= 3 { onTriple?() }
    }

    override func rightMouseDown(with event: NSEvent) {
        let isLocked = UserDefaults.standard.bool(forKey: "widget_locked")
        let menu = NSMenu()
        let title = isLocked ? "Unlock Position" : "Lock Position"
        let item = NSMenuItem(title: title, action: #selector(toggleLock), keyEquivalent: "")
        item.target = self
        menu.addItem(item)

        menu.addItem(NSMenuItem.separator())

        let quitItem = NSMenuItem(title: "Quit", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        let point = convert(event.locationInWindow, from: nil)
        menu.popUp(positioning: nil, at: point, in: self)
    }

    @objc private func quitApp() {
        // Unload launchd agent so KeepAlive doesn't restart us
        let task = Process()
        task.launchPath = "/bin/launchctl"
        task.arguments = ["unload", "/Users/divayagarwal/Library/LaunchAgents/com.desktopdonutw.plist"]
        try? task.run()
        task.waitUntilExit()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            NSApplication.shared.terminate(nil)
        }
    }

    @objc private func toggleLock() {
        let isLocked = UserDefaults.standard.bool(forKey: "widget_locked")
        UserDefaults.standard.set(!isLocked, forKey: "widget_locked")

        if !isLocked {
            if let w = window {
                let f = w.frame
                UserDefaults.standard.set(Double(f.origin.x), forKey: "widget_x")
                UserDefaults.standard.set(Double(f.origin.y), forKey: "widget_y")
                UserDefaults.standard.synchronize()
            }
        }

        window?.isMovable = isLocked
    }
}

struct ContentView: View {
    @State private var showStats = false
    @State private var isTorus = true
    @State private var statsText = ""
    @State private var angleA: Double = 0
    @State private var angleB: Double = 0
    @State private var networkHistory: [NetworkSpeed] = []
    @State private var showHP = false
    @State private var hpForce = false
    private let netMonitor = NetworkMonitor()

private let renderTimer = Timer.publish(every: 1 / 15, on: .main, in: .common).autoconnect()
private let statsTimer  = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        ZStack {
            Color(white: 0.12).ignoresSafeArea()
                .allowsHitTesting(false)

            Text(isTorus ?
                 renderTorus(A: angleA, B: angleB, headphones: showHP) :
                 renderSaddle(A: angleA, B: angleB, headphones: showHP))
                .font(.system(size: 7, design: .monospaced))
                .foregroundColor(Color(white: 0.85))
                .lineSpacing(0)
                .fixedSize()
                .position(x: showStats ? 180 : 280, y: 135)
                .allowsHitTesting(false)

            // System info
            if showStats {
                Text(statsText)
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundColor(Color(white: 0.85))
                    .lineSpacing(1)
                    .padding(.top, 26)
                    .fixedSize()
                    .position(x: 430, y: 125)
                    .transition(.opacity)
                    .allowsHitTesting(false)

            // Network graph
                NetworkGraph(history: networkHistory)
                    .transition(.opacity)
                    .position(x: 410, y: 50)
                    .allowsHitTesting(false)
            }

            ClickHandler(onSingle: {
                withAnimation(.spring(response: 0.12, dampingFraction: 0.7)) {
                    showStats.toggle()
                }
                if showStats {
                    netMonitor.warmup()
                    refreshStats()
                }
            }, onDouble: {
                isTorus.toggle()
            }, onTriple: {
                hpForce.toggle()
                if !hpForce { showHP = isHeadphoneOutput() }
                else { showHP = true }
            })
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 560, height: 270)
        .onAppear {
            showHP = isHeadphoneOutput()
        }
        .onReceive(renderTimer) { _ in
            angleA += 0.04
            angleB += 0.02
            if !hpForce { showHP = isHeadphoneOutput() }
        }
        .onReceive(statsTimer) { _ in
            if showStats { refreshStats() }
        }
    }

    private func refreshStats() {
        let labels = ["CPU", "MEM", "GPU", "WIFI", "VPN", "DSK"]
        let stats = SystemStats.fetch()
        let filtered = stats.formattedLines.filter { line in
            for label in labels { if line.hasPrefix(label) { return true } }
            return true
        }
        let top = "\u{250C}\u{2500} SYSTEM \u{2500}\u{2500}\u{2500}\u{2500}\u{2500}\u{2500}\u{2500}\u{2500}\u{2500}\u{2500}\u{2500}\u{2500}\u{2500}\u{2500}\u{2500}\u{2500}\u{2500}\u{2500}\u{2500}\u{2500}\u{2500}\u{2500}\u{2510}"
        let body = filtered.map { "\u{2502} \($0)" }.joined(separator: "\n")
        let bot = "\u{2514}\u{2500}\u{2500}\u{2500}\u{2500}\u{2500}\u{2500}\u{2500}\u{2500}\u{2500}\u{2500}\u{2500}\u{2500}\u{2500}\u{2500}\u{2500}\u{2500}\u{2500}\u{2500}\u{2500}\u{2500}\u{2500}\u{2500}\u{2500}\u{2500}\u{2500}\u{2500}\u{2500}\u{2500}\u{2500}\u{2518}"
        statsText = "\(top)\n\(body)\n\(bot)"

        let speed = netMonitor.sample()
        if networkHistory.isEmpty || abs(speed.down - networkHistory.last!.down) > 1 ||
           abs(speed.up - networkHistory.last!.up) > 1 {
            networkHistory.append(speed)
        } else {
            if networkHistory.count > 0 {
                networkHistory[networkHistory.count - 1] = speed
            } else {
                networkHistory.append(speed)
            }
        }
        if networkHistory.count > 30 {
            networkHistory.removeFirst()
        }
    }
}

// ── Render: Torus ───────────────────────────────────────────

func renderTorus(A: Double, B: Double, headphones: Bool = false) -> String {
    let sw = 50, sh = 25
    let r = 5.0, R = 10.0, K1 = 50.0
    let K2 = Double(min(sw, sh)) * K1 * 3.0 / (8.0 * (R + r))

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
            let xp = sw / 2 + Int(K2 * ooz * x)
            let yp = sh / 2 - Int(K2 * ooz * y)
            let nx0 = cos(theta) * cos(phi)
            let ny0 = cos(theta) * sin(phi)
            let nz0 = sin(theta)
            let nx1 = nx0
            let ny1 = ny0 * cos(A) - nz0 * sin(A)
            let nz1 = ny0 * sin(A) + nz0 * cos(A)
            let ndx = nx1 * cos(B) - ny1 * sin(B)
            let ndy = nx1 * sin(B) + ny1 * cos(B)
            let ndz = nz1
            let nlen = sqrt(ndx*ndx + ndy*ndy + ndz*ndz)
            let lx = ndx/nlen, ly = ndy/nlen, lz = ndz/nlen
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

    if headphones { renderHeadphones3D(into: &chars, zbuf: &zbuf, A: A, B: B, sw: sw, sh: sh, K1: K1, K2: K2) }
    return chars.map { String($0) }.joined(separator: "\n")
}

// ── Render: Saddle ──────────────────────────────────────────

func renderSaddle(A: Double, B: Double, headphones: Bool = false) -> String {
    let sw = 50, sh = 25
    let a = 3.5, b = 2.5, K1: Double = 80
    let K2 = Double(min(sw, sh)) * K1 * 3.0 / (5.0 * (a + b))
    let zoom: Double = 1.8

    var chars = [[Character]](repeating: [Character](repeating: " ", count: sw), count: sh)
    var zbuf  = [[Double]](repeating: [Double](repeating: 0, count: sw), count: sh)
    let shades: [Character] = Array(".,-~:;=!*#$@")

    var u = -a
    while u <= a {
        var v = -b
        while v <= b {
            let sq = (u/a)*(u/a) + (v/b)*(v/b)
            if sq > 0.5 { v += 0.02; continue }
            let x0 = u
            let y0 = v
            let z0 = (u*u)/(a*a) - (v*v)/(b*b)
            let x1 = x0
            let y1 = y0 * cos(A) - z0 * sin(A)
            let z1 = y0 * sin(A) + z0 * cos(A)
            let x  = x1 * cos(B) - y1 * sin(B)
            let y  = x1 * sin(B) + y1 * cos(B)
            let z  = z1 + K1
            let ooz = 1.0 / z
            let xp = sw / 2 + Int(zoom * K2 * ooz * x)
            let yp = sh / 2 - Int(zoom * K2 * ooz * y)
            let nx0 = -2.0 * u / (a * a)
            let ny0 = 2.0 * v / (b * b)
            let nz0 = 1.0
            let nx1 = nx0
            let ny1 = ny0 * cos(A) - nz0 * sin(A)
            let nz1 = ny0 * sin(A) + nz0 * cos(A)
            let ndx = nx1 * cos(B) - ny1 * sin(B)
            let ndy = nx1 * sin(B) + ny1 * cos(B)
            let ndz = nz1
            let nlen = sqrt(ndx*ndx + ndy*ndy + ndz*ndz)
            let lx = ndx/nlen, ly = ndy/nlen, lz = ndz/nlen
            let illum = lx * 0 + ly * 1 + lz * (-1)
            var idx = Int((illum + 1) * 6)
            idx = max(0, min(11, idx))
            if xp >= 0, xp < sw, yp >= 0, yp < sh, ooz > zbuf[yp][xp] {
                zbuf[yp][xp] = ooz
                chars[yp][xp] = shades[idx]
            }
            v += 0.02
        }
        u += 0.02
    }

    if headphones { renderHeadphones3D(into: &chars, zbuf: &zbuf, A: A, B: B, sw: sw, sh: sh, K1: K1, K2: K2, zoom: zoom, wired: true) }
    return chars.map { String($0) }.joined(separator: "\n")
}

func isHeadphoneOutput() -> Bool {
    var propAddr = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultOutputDevice,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )
    var deviceID: AudioDeviceID = 0
    var dataSize = UInt32(MemoryLayout<AudioDeviceID>.size)
    let status = AudioObjectGetPropertyData(
        AudioObjectID(kAudioObjectSystemObject),
        &propAddr, 0, nil, &dataSize, &deviceID
    )
    guard status == noErr, deviceID > 0 else { return false }

    var uid: CFString? = nil
    var uidSize = UInt32(MemoryLayout<CFString?>.size)
    var uidAddr = AudioObjectPropertyAddress(
        mSelector: kAudioDevicePropertyDeviceUID,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )
    let uidStatus = AudioObjectGetPropertyData(
        deviceID, &uidAddr, 0, nil, &uidSize, &uid
    )
    guard uidStatus == noErr, let uid = uid else { return false }
    let deviceUID = uid as String

    if deviceUID.contains("BuiltInSpeakerDevice") || deviceUID.contains("AppleHDA") {
        return false
    }

    var name: CFString? = nil
    var nameSize = UInt32(MemoryLayout<CFString?>.size)
    var nameAddr = AudioObjectPropertyAddress(
        mSelector: kAudioDevicePropertyDeviceNameCFString,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )
    let nameStatus = AudioObjectGetPropertyData(
        deviceID, &nameAddr, 0, nil, &nameSize, &name
    )
    var deviceName = ""
    if nameStatus == noErr, let n = name { deviceName = (n as String) }
    let upperName = deviceName.uppercased()
    if upperName.contains("SPEAKER") || upperName.contains("DISPLAY") || upperName.contains("TV") || upperName.contains("HDMI") {
        return false
    }

    return !deviceUID.contains("AppleUSBAudio")
}

func renderHeadphones3D(
    into chars: inout [[Character]], zbuf: inout [[Double]],
    A: Double, B: Double, sw: Int, sh: Int, K1: Double, K2: Double,
    zoom: Double = 1.0, wired: Bool = false
) {
    let hpShades: [Character] = [" ", "░", "░", "▒", "▒", "▓", "▓", "▓", "█", "█", "█", "█"]
    let eps: Double = 2.0 / 3.0

    func sp(_ x: Double, _ e: Double) -> Double {
        return x >= 0 ? pow(x, e) : -pow(-x, e)
    }

    func writeHP(_ lx: Double, _ ly: Double, _ lz: Double,
                 _ nx: Double, _ ny: Double, _ nz: Double, bias: Int = 3) {
        let y2 = ly * cos(A) - lz * sin(A)
        let z2 = ly * sin(A) + lz * cos(A)
        let xr = lx * cos(B) - y2 * sin(B)
        let yr = lx * sin(B) + y2 * cos(B)
        let zr = z2 + K1
        guard zr > 0 else { return }
        let ooz = 1.0 / zr
        let xp = sw / 2 + Int(zoom * K2 * ooz * xr)
        let yp = sh / 2 - Int(zoom * K2 * ooz * yr)

        let ny2 = ny * cos(A) - nz * sin(A)
        let nz2 = ny * sin(A) + nz * cos(A)
        let nrotx = nx * cos(B) - ny2 * sin(B)
        let nroty = nx * sin(B) + ny2 * cos(B)

        let illum = nrotx * 0 + nroty * 1 + nz2 * (-1)
        var idx = Int((illum + 1) * 6) + bias
        idx = max(0, min(11, idx))

        if xp >= 0, xp < sw, yp >= 0, yp < sh, ooz > zbuf[yp][xp] {
            zbuf[yp][xp] = ooz
            chars[yp][xp] = hpShades[idx]
        }
    }

    if wired {
        let ez: Double = -0.8
        let ey: Double = 2.2
        let erx: Double = 0.20, ery: Double = 0.55, erz: Double = 0.30
        for side in [-1.0, 1.0] {
            let cy = side * ey
            let st = 0.08
            var u = -Double.pi / 2
            while u <= Double.pi / 2 {
                let cu = cos(u), su = sin(u)
                var v = 0.0
                while v <= 2 * Double.pi {
                    let cv = cos(v), sv = sin(v)
                    let sx = sp(cu, eps) * sp(cv, eps)
                    let sy = sp(su, eps)
                    let sz = sp(cu, eps) * sp(sv, eps)
                    let px = erx * sx
                    let py = cy + ery * sy
                    let pz = ez + erz * sz
                    let gx = sx * abs(sx) / erx
                    let gy = sy * abs(sy) / ery
                    let gz = sz * abs(sz) / erz
                    let gn = sqrt(gx*gx + gy*gy + gz*gz)
                    if gn > 0.0001 {
                        writeHP(px, py, pz, gx/gn, gy/gn, gz/gn, bias: 5)
                    }
                    v += st
                }
                u += st
            }
        }

        func drawWireLine(from fx: Double, _ fy: Double,
                           to tx: Double, _ ty: Double) {
            let n = max(1, Int(hypot(tx - fx, ty - fy) / 0.04))
            for i in 0...n {
                let t = Double(i) / Double(n)
                let px = fx + (tx - fx) * t
                let py = fy + (ty - fy) * t
                let pz = px*px/12.25 - py*py/6.25 - 0.2
                let y2 = py * cos(A) - pz * sin(A)
                let z2 = py * sin(A) + pz * cos(A)
                let xr = px * cos(B) - y2 * sin(B)
                let yr = px * sin(B) + y2 * cos(B)
                let zr = z2 + K1
                guard zr > 0 else { continue }
                let ooz = 1.0 / zr
                let xp = sw / 2 + Int(zoom * K2 * ooz * xr)
                let yp = sh / 2 - Int(zoom * K2 * ooz * yr)
                if xp >= 0, xp < sw, yp >= 0, yp < sh, ooz > zbuf[yp][xp] {
                    zbuf[yp][xp] = ooz
                    chars[yp][xp] = hpShades[8]
                }
            }
        }

        let jx = 3.2, jy = 0.0
        drawWireLine(from: 0, ey, to: jx, jy)
        drawWireLine(from: 0, -ey, to: jx, jy)
        drawWireLine(from: jx, jy, to: jx, -6.0)
        return
    }

    let cupX: Double = 16.0
    let rx = 3.5, ry = 4.0, rz = 3.0

    for side in [-1.0, 1.0] {
        let cx = side * cupX
        let st = 0.08
        var u = -Double.pi / 2
        while u <= Double.pi / 2 {
            let cu = cos(u), su = sin(u)
            var v = -Double.pi
            while v <= Double.pi {
                let cv = cos(v), sv = sin(v)
                let px = cx + rx * sp(cu, eps) * sp(cv, eps)
                let py = ry * sp(su, eps)
                let pz = rz * sp(cu, eps) * sp(sv, eps)
                let lx = px - cx
                let gx = lx * abs(lx) / (rx*rx*rx)
                let gy = py * abs(py) / (ry*ry*ry)
                let gz = pz * abs(pz) / (rz*rz*rz)
                let gn = sqrt(gx*gx + gy*gy + gz*gz)
                if gn > 0.0001 {
                    writeHP(px, py, pz, gx/gn, gy/gn, gz/gn)
                }
                v += st
            }
            u += st
        }
    }

    // Band — arcs in front of the donut (XZ plane, y=0), 90° rotated
    // from the original XY equator arc. Right cup → front of donut → left cup.
    let torusR: Double = 10.0
    let torusr: Double = 5.0
    let bandR: Double = 17.0
    let bandTubeR: Double = 0.8
    let bandSides = 10

    var u = 0.0
    while u <= Double.pi {
        let bx = bandR * cos(u)
        let bz = -bandR * sin(u)
        let by = 0.0
        for i in 0..<bandSides {
            let a = Double(i) * 2 * Double.pi / Double(bandSides)
            let rx = cos(a) * cos(u)
            let rz = -cos(a) * sin(u)
            let ry = sin(a)
            writeHP(bx + bandTubeR * rx, by + bandTubeR * ry, bz + bandTubeR * rz,
                    rx, ry, rz)
        }
        u += 0.04
    }

    // Connection arms — from each band endpoint to its cup
    let armR: Double = 0.4
    for uEnd in [0.0, Double.pi] {
        let ex = bandR * cos(uEnd)
        let ez = -bandR * sin(uEnd)
        let cx = cupX * cos(uEnd)
        let cy = 0.0
        for j in 0...6 {
            let fr = Double(j) / 6.0
            let xp = ex + (cx - ex) * fr
            let yp = cy
            let rn = armR * (1.0 - 0.3 * fr)
            for i in 0..<6 {
                let a = Double(i) * 2 * Double.pi / 6
                let rx = cos(a) * cos(uEnd)
                let rz = -cos(a) * sin(uEnd)
                let ry = sin(a)
                writeHP(xp + rn * rx, yp + rn * ry, rn * rz,
                        rx, ry, rz)
            }
        }
    }
}
