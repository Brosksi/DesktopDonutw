import Foundation
import Darwin
import Metal
import SystemConfiguration
import CoreWLAN

struct SystemStats: Equatable {
    struct CPU: Equatable {
        let name: String
        let usagePercent: Double
    }
    struct Memory: Equatable {
        let usedGB: Double
        let totalGB: Double
        let swapUsedGB: Double
        let swapTotalGB: Double
        var percent: Double { totalGB > 0 ? usedGB / totalGB * 100 : 0 }
    }
    struct GPU: Equatable {
        let name: String
    }
    struct Network: Equatable {
        let ssid: String
        let bssid: String
        let ip: String
        let speedMbps: Double
        let rssi: Int
        let channel: Int
        let hasWifi: Bool
    }
    struct VPN: Equatable {
        let isConnected: Bool
        let name: String
        let ip: String
        let proto: String
        let rxSpeed: Double   // bytes/sec
        let txSpeed: Double   // bytes/sec
    }
    struct Storage: Equatable {
        let usedGB: Double
        let totalGB: Double
        var percent: Double { totalGB > 0 ? usedGB / totalGB * 100 : 0 }
    }

    let cpu: CPU
    let memory: Memory
    let gpu: GPU
    let network: Network
    let vpn: VPN
    let storage: Storage

    static func fetch() -> SystemStats {
        SystemStats(
            cpu: fetchCPU(),
            memory: fetchMemory(),
            gpu: fetchGPU(),
            network: fetchNetwork(),
            vpn: fetchVPN(),
            storage: fetchStorage()
        )
    }

    var formattedLines: [String] {
        let cpuStr   = String(format: "CPU  %-12s %5.1f%%", (cpu.name as NSString).utf8String ?? "?", cpu.usagePercent)
        let memStr   = String(format: "MEM  %5.1f / %5.1f GB  %5.1f%%", memory.usedGB, memory.totalGB, memory.percent)
        let swpStr: String
        if memory.swapUsedGB > 0.01 {
            swpStr = String(format: "SWP  %5.1f GB", memory.swapUsedGB)
        } else {
            swpStr = ""
        }
        let gpuStr   = String(format: "GPU  %@", gpu.name)
        let netStr: String
        if !network.ssid.isEmpty {
            let bar = network.rssi >= -50 ? "\u{2588}\u{2588}\u{2588}" : network.rssi >= -65 ? "\u{2588}\u{2588}\u{2591}" : network.rssi >= -75 ? "\u{2588}\u{2591}\u{2591}" : "\u{2591}\u{2591}\u{2591}"
            netStr = String(format: "WIFI %@ ch%ld %@ %3.0fMb", network.ssid, network.channel, bar, network.speedMbps)
        } else if network.hasWifi {
            let bar = network.rssi >= -50 ? "\u{2588}\u{2588}\u{2588}" : network.rssi >= -65 ? "\u{2588}\u{2588}\u{2591}" : network.rssi >= -75 ? "\u{2588}\u{2591}\u{2591}" : "\u{2591}\u{2591}\u{2591}"
            netStr = String(format: "WIFI ch%ld %@ %3.0fMb  %+ddBm", network.channel, bar, network.speedMbps, network.rssi)
        } else if !network.ip.isEmpty {
            netStr = String(format: "NET %@", network.ip)
        } else {
            netStr = "WIFI Not connected"
        }
        let vpnStr: String
        if vpn.isConnected {
            let rxStr = formatBytes(vpn.rxSpeed)
            let txStr = formatBytes(vpn.txSpeed)
            // Speed bar: 4 blocks, full at 100Mbps reference
            let maxSpeed = max(vpn.rxSpeed, vpn.txSpeed)
            let barCount = maxSpeed >= 100_000_000 ? 4 : maxSpeed >= 10_000_000 ? 3 : maxSpeed >= 1_000_000 ? 2 : maxSpeed >= 100_000 ? 1 : 0
            let bar = String(repeating: "\u{2588}", count: barCount)
            vpnStr = String(format: "VPN %@ %@ %@/s\u{2193} %@/s\u{2191}",
                           vpn.proto, bar, rxStr, txStr)
        } else {
            vpnStr = "VPN  Disconnected"
        }
        let diskStr  = String(format: "DSK  %5.1f / %5.1f GB  %5.1f%%", storage.usedGB, storage.totalGB, storage.percent)
        var lines = [cpuStr, memStr, gpuStr, netStr, vpnStr, diskStr]
        if !swpStr.isEmpty { lines.append(swpStr) }
        return lines
    }
}

private func fetchCPU() -> SystemStats.CPU {
    let name = cpuBrandString()
    let usage = currentCPUUsage()
    return SystemStats.CPU(name: name, usagePercent: usage)
}

private func cpuBrandString() -> String {
    var size = 0
    sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0)
    guard size > 0 else { return "Unknown" }
    var buf = [CChar](repeating: 0, count: size)
    sysctlbyname("machdep.cpu.brand_string", &buf, &size, nil, 0)
    return String(cString: buf)
}

private var prevCPUTicks: (system: UInt64, user: UInt64, idle: UInt64, nice: UInt64) = (0, 0, 0, 0)
private var prevCPUInit = false
private var smoothedCPU: Double = 0

private func currentCPUUsage() -> Double {
    var cpuInfo: processor_info_array_t?
    var cpuMsgCount: mach_msg_type_number_t = 0
    var cpuCount: natural_t = 0

    let result = host_processor_info(mach_host_self(),
                                     PROCESSOR_CPU_LOAD_INFO,
                                     &cpuCount,
                                     &cpuInfo,
                                     &cpuMsgCount)
    guard result == KERN_SUCCESS, let infoPtr = cpuInfo else { return 0 }

    let cpuLoad = UnsafeBufferPointer(
        start: UnsafePointer<integer_t>(infoPtr),
        count: Int(cpuMsgCount)
    )

    var totalSystem: UInt64 = 0
    var totalUser: UInt64 = 0
    var totalIdle: UInt64 = 0
    var totalNice: UInt64 = 0

    for i in 0..<Int(cpuCount) {
        let off = Int(CPU_STATE_MAX) * i
        totalSystem += UInt64(cpuLoad[off + Int(CPU_STATE_SYSTEM)])
        totalUser   += UInt64(cpuLoad[off + Int(CPU_STATE_USER)])
        totalIdle   += UInt64(cpuLoad[off + Int(CPU_STATE_IDLE)])
        totalNice   += UInt64(cpuLoad[off + Int(CPU_STATE_NICE)])
    }

    vm_deallocate(mach_task_self_,
                  vm_address_t(bitPattern: infoPtr),
                  vm_size_t(cpuMsgCount) * vm_size_t(MemoryLayout<integer_t>.size))

    guard prevCPUInit else {
        prevCPUTicks = (totalSystem, totalUser, totalIdle, totalNice)
        prevCPUInit = true
        return 0
    }

    let dSys = totalSystem - prevCPUTicks.system
    let dUsr = totalUser - prevCPUTicks.user
    let dIdle = totalIdle - prevCPUTicks.idle
    let dNice = totalNice - prevCPUTicks.nice
    prevCPUTicks = (totalSystem, totalUser, totalIdle, totalNice)

    let total = dSys + dUsr + dIdle + dNice
    guard total > 0 else { return 0 }
    let raw = Double(dUsr + dSys + dNice) / Double(total) * 100

    if smoothedCPU == 0 { smoothedCPU = raw }
    else { smoothedCPU = smoothedCPU * 0.7 + raw * 0.3 }
    return smoothedCPU
}

private func fetchMemory() -> SystemStats.Memory {
    var memSize: UInt64 = 0
    var size = MemoryLayout<UInt64>.size
    sysctlbyname("hw.memsize", &memSize, &size, nil, 0)
    let totalGB = Double(memSize) / 1_073_741_824

    var vmStats = vm_statistics64()
    let hostInfoCount = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
    var count = hostInfoCount
    let res = withUnsafeMutablePointer(to: &vmStats) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(hostInfoCount)) {
            host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
        }
    }
    guard res == KERN_SUCCESS else {
        return SystemStats.Memory(usedGB: 0, totalGB: totalGB, swapUsedGB: 0, swapTotalGB: 0)
    }

    struct xsw_usage {
        var xsu_total: UInt64 = 0
        var xsu_avail: UInt64 = 0
        var xsu_used: UInt64 = 0
        var xsu_flags: UInt32 = 0
        var xsu_encrypted: UInt32 = 0
    }

    let pageSize = UInt64(vm_page_size)
    let active   = UInt64(vmStats.active_count)
    let wired    = UInt64(vmStats.wire_count)
    let compressed = UInt64(vmStats.compressor_page_count)
    let usedBytes = (active + wired + compressed) * pageSize
    let usedGB = Double(usedBytes) / 1_073_741_824

    var xsw = xsw_usage()
    var xswSize = MemoryLayout<xsw_usage>.size
    _ = withUnsafeMutablePointer(to: &xsw) { ptr in
        ptr.withMemoryRebound(to: UInt8.self, capacity: xswSize) { buf in
            sysctlbyname("vm.swapusage", buf, &xswSize, nil, 0)
        }
    }
    let swapGB = Double(xsw.xsu_used) / 1_073_741_824
    let swapTotalGB = Double(xsw.xsu_total) / 1_073_741_824

    return SystemStats.Memory(usedGB: usedGB, totalGB: totalGB, swapUsedGB: swapGB, swapTotalGB: swapTotalGB)
}

private func fetchGPU() -> SystemStats.GPU {
    let name: String
    if let device = MTLCreateSystemDefaultDevice() {
        name = device.name
    } else {
        name = "Unknown"
    }
    return SystemStats.GPU(name: name)
}

private func fetchNetwork() -> SystemStats.Network {
    let (iface, ip) = activeInterfaceInfo()
    var ssid = ""
    var bssid = ""
    var txRate: Double = 0
    var rssi = 0
    var channel = 0
    let hasWifi = !ip.isEmpty && !ip.hasPrefix("127.")

    // CoreWLAN gives RSSI/TX rate instantly
    let cwIface = CWWiFiClient.shared().interface()
    if let cwIface = cwIface, cwIface.powerOn() {
        ssid = cwIface.ssid() ?? ""
        bssid = cwIface.bssid() ?? ""
        txRate = cwIface.transmitRate()
        rssi = cwIface.rssiValue()
        channel = cwIface.wlanChannel()?.channelNumber ?? 0
    }

    // system_profiler gives SSID without WiFi entitlement
    if ssid.isEmpty && hasWifi {
        let cached = wifiCache()
        ssid = cached.ssid
        if rssi == 0 { rssi = cached.rssi }
        if channel == 0 { channel = cached.channel }
    }

    return SystemStats.Network(
        ssid: ssid, bssid: bssid, ip: ip,
        speedMbps: txRate, rssi: rssi, channel: channel,
        hasWifi: hasWifi
    )
}

private struct WifiCache {
    let ssid: String; let rssi: Int; let channel: Int
}

private var _wifiCache = WifiCache(ssid: "", rssi: 0, channel: 0)
private var _lastWifiFetch: Date = .distantPast

private func wifiCache() -> WifiCache {
    let now = Date()
    if now.timeIntervalSince(_lastWifiFetch) < 30 {
        return _wifiCache
    }
    _lastWifiFetch = now
    DispatchQueue.global(qos: .utility).async {
        let task = Process()
        task.launchPath = "/usr/sbin/system_profiler"
        task.arguments = ["SPAirPortDataType"]
        let out = Pipe()
        task.standardOutput = out
        task.standardError = Pipe()
        do {
            try task.run()
            task.waitUntilExit()
            let data = out.fileHandleForReading.readDataToEndOfFile()
            if let str = String(data: data, encoding: .utf8) {
                let lines = str.components(separatedBy: "\n")
                var foundSSID = ""
                var foundRSSI = 0
                var foundChannel = 0
                var inCurrent = false
                var readSSID = false
                for line in lines {
                    let t = line.trimmingCharacters(in: .whitespaces)
                    if !inCurrent {
                        if t == "Current Network Information:" { inCurrent = true }
                        continue
                    }
                    if !readSSID {
                        if t.hasSuffix(":") {
                            foundSSID = String(t.dropLast()).trimmingCharacters(in: .whitespaces)
                        }
                        readSSID = true
                        continue
                    }
                    if t.hasPrefix("Channel:") {
                        let comps = t.components(separatedBy: " ")
                        if comps.count > 1 { foundChannel = Int(comps[1]) ?? 0 }
                    }
                    if t.hasPrefix("Signal / Noise:") {
                        let parts = t.components(separatedBy: " ")
                        if parts.count > 3 {
                            let rssiStr = parts[3].replacingOccurrences(of: "dBm", with: "")
                            foundRSSI = Int(rssiStr) ?? 0
                        }
                        break
                    }
                }
                if !foundSSID.isEmpty || foundRSSI != 0 || foundChannel != 0 {
                    _wifiCache = WifiCache(ssid: foundSSID, rssi: foundRSSI, channel: foundChannel)
                }
            }
        } catch {}
    }
    return _wifiCache
}

private func activeInterfaceInfo() -> (name: String, ip: String) {
    var ifaddrsPtr: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&ifaddrsPtr) == 0, let start = ifaddrsPtr else {
        return ("en0", "")
    }
    defer { freeifaddrs(ifaddrsPtr) }

    var foundIface = ""
    var foundIP = ""
    var ptr: UnsafeMutablePointer<ifaddrs>? = start

    while let current = ptr {
        let name = String(cString: current.pointee.ifa_name)
        let flags = current.pointee.ifa_flags
        let addr = current.pointee.ifa_addr.pointee

        if name.hasPrefix("en") && (flags & UInt32(IFF_UP)) != 0 && addr.sa_family == AF_INET {
            var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let result = getnameinfo(
                current.pointee.ifa_addr,
                socklen_t(addr.sa_len),
                &hostname, socklen_t(hostname.count),
                nil, 0,
                NI_NUMERICHOST
            )
            if result == 0 {
                let ip = String(cString: hostname)
                if !ip.hasPrefix("127.") && !ip.hasPrefix("169.254.") {
                    foundIface = name
                    foundIP = ip
                    break
                }
            }
        }
        ptr = current.pointee.ifa_next
    }

    if foundIface.isEmpty {
        ptr = start
        while let current = ptr {
            let name = String(cString: current.pointee.ifa_name)
            if name.hasPrefix("en") {
                foundIface = name
                break
            }
            ptr = current.pointee.ifa_next
        }
    }

    return (foundIface, foundIP)
}

private func fetchVPN() -> SystemStats.VPN {
    var ifaddrsPtr: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&ifaddrsPtr) == 0, let start = ifaddrsPtr else {
        prevVPNBytes = (0, 0)
        prevVPNTime = .distantPast
        return SystemStats.VPN(isConnected: false, name: "", ip: "", proto: "", rxSpeed: 0, txSpeed: 0)
    }

    defer { freeifaddrs(ifaddrsPtr) }

    var ptr: UnsafeMutablePointer<ifaddrs>? = start
    var foundVPN = false
    var vpnName = ""
    var vpnIP = ""
    let proto: String

    while let current = ptr {
        let name = String(cString: current.pointee.ifa_name)
        let addr = current.pointee.ifa_addr.pointee

        if name.hasPrefix("utun") && name != "utun0" {
            if addr.sa_family == AF_INET {
                var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                let result = getnameinfo(
                    current.pointee.ifa_addr,
                    socklen_t(addr.sa_len),
                    &hostname, socklen_t(hostname.count),
                    nil, 0, NI_NUMERICHOST
                )
                if result == 0 {
                    foundVPN = true
                    vpnName = name
                    vpnIP = String(cString: hostname)
                    break
                }
            }
            // Still mark as found even for IPv6-only, grab first AF_INET
            if !foundVPN && (addr.sa_family == AF_INET || addr.sa_family == AF_INET6) {
                foundVPN = true
                vpnName = name
            }
        }
        if name == "ppp0" || name == "tap0" || name == "tun0" {
            if addr.sa_family == AF_INET {
                var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                let result = getnameinfo(
                    current.pointee.ifa_addr,
                    socklen_t(addr.sa_len),
                    &hostname, socklen_t(hostname.count),
                    nil, 0, NI_NUMERICHOST
                )
                if result == 0 {
                    foundVPN = true
                    vpnName = name
                    vpnIP = String(cString: hostname)
                    break
                }
            }
            if !foundVPN {
                foundVPN = true
                vpnName = name
            }
        }
        ptr = current.pointee.ifa_next
    }

    if vpnName.hasPrefix("utun") {
        // Common utun-based VPNs: Tailscale uses fd7a:* or 100.*, WireGuard uses random private range
        if vpnIP.hasPrefix("100.") || vpnIP.hasPrefix("fd") {
            proto = "Tailscale"
        } else {
            proto = "WireGuard"
        }
    } else if vpnName == "ppp0" {
        proto = "PPTP"
    } else if vpnName == "tap0" {
        proto = "OpenVPN"
    } else if vpnName == "tun0" {
        proto = "OpenVPN"
    } else {
        proto = "Tunnel"
    }

    // Compute VPN byte rate from tracker
    let currentBytes = sampleVPNBytes()
    let now = Date()
    var rxSpeed = 0.0
    var txSpeed = 0.0
    if foundVPN && prevVPNTime != .distantPast {
        let dt = now.timeIntervalSince(prevVPNTime)
        if dt > 0 {
            rxSpeed = Double(currentBytes.rx - prevVPNBytes.rx) / dt
            txSpeed = Double(currentBytes.tx - prevVPNBytes.tx) / dt
        }
    }
    prevVPNBytes = currentBytes
    prevVPNTime = now

    return SystemStats.VPN(isConnected: foundVPN, name: vpnName, ip: vpnIP, proto: proto, rxSpeed: rxSpeed, txSpeed: txSpeed)
}

private var prevVPNBytes: (rx: UInt64, tx: UInt64) = (0, 0)
private var prevVPNTime: Date = .distantPast

private func sampleVPNBytes() -> (rx: UInt64, tx: UInt64) {
    var ifaddr: UnsafeMutablePointer<ifaddrs>? = nil
    guard getifaddrs(&ifaddr) == 0 else { return (0, 0) }
    defer { freeifaddrs(ifaddr) }
    var rx: UInt64 = 0, tx: UInt64 = 0
    var ptr = ifaddr
    while let current = ptr {
        let addr = current.pointee
        if addr.ifa_addr.pointee.sa_family == AF_LINK {
            let name = String(cString: addr.ifa_name)
            if name.hasPrefix("utun") || name == "ppp0" || name == "tap0" || name == "tun0" {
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

private func formatBytes(_ bps: Double) -> String {
    if bps >= 1_000_000 { return String(format: "%.1fM", bps / 1_000_000) }
    if bps >= 1_000 { return String(format: "%.0fK", bps / 1_000) }
    return String(format: "%.0fB", bps)
}

private func fetchStorage() -> SystemStats.Storage {
    do {
        let attrs = try FileManager.default.attributesOfFileSystem(forPath: "/")
        let total = (attrs[.systemSize] as? NSNumber)?.doubleValue ?? 0
        let free  = (attrs[.systemFreeSize] as? NSNumber)?.doubleValue ?? 0
        let used  = total - free
        return SystemStats.Storage(
            usedGB: used / 1_073_741_824,
            totalGB: total / 1_073_741_824
        )
    } catch {
        return SystemStats.Storage(usedGB: 0, totalGB: 0)
    }
}
