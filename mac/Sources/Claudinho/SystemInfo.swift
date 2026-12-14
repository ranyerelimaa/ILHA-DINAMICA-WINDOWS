import Foundation
import IOKit.ps
import IOKit.pwr_mgt
import CoreGraphics

// CPU, memória, bateria, disco, tempo ligado, segurança do Mac e "manter acordado".

final class SysInfo {
    private var prevTicks: [UInt32] = []

    /// CPU de todo o sistema, em % (desde a última chamada)
    func cpu() -> Int {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.stride / MemoryLayout<integer_t>.stride)
        let r = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count) }
        }
        guard r == KERN_SUCCESS else { return 0 }
        let t = [info.cpu_ticks.0, info.cpu_ticks.1, info.cpu_ticks.2, info.cpu_ticks.3]   // user, system, idle, nice
        defer { prevTicks = t }
        guard prevTicks.count == 4 else { return 0 }
        let d = (0..<4).map { Double(t[$0] &- prevTicks[$0]) }
        let total = d.reduce(0, +)
        if total <= 0 { return 0 }
        return Int(((total - d[2]) / total * 100).rounded())
    }

    /// Memória em uso (app + com fio + comprimida), em %
    func ram() -> Int {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let r = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) }
        }
        guard r == KERN_SUCCESS else { return 0 }
        let page = Double(vm_kernel_page_size)
        let used = (Double(stats.active_count) + Double(stats.wire_count) + Double(stats.compressor_page_count)) * page
        let total = Double(ProcessInfo.processInfo.physicalMemory)
        return total > 0 ? min(100, Int((used / total * 100).rounded())) : 0
    }

    struct Battery: Equatable { let percent: Int; let charging: Bool; let plugged: Bool }
    func battery() -> Battery? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for ps in list {
            guard let d = IOPSGetPowerSourceDescription(blob, ps)?.takeUnretainedValue() as? [String: Any],
                  (d[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType else { continue }
            let cur = (d[kIOPSCurrentCapacityKey] as? Int) ?? 0, mx = max(1, (d[kIOPSMaxCapacityKey] as? Int) ?? 100)
            return Battery(percent: cur * 100 / mx, charging: (d[kIOPSIsChargingKey] as? Bool) ?? false,
                           plugged: (d[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue)
        }
        return nil
    }

    func diskFreeGB() -> Double? {
        let u = URL(fileURLWithPath: "/")
        if let v = try? u.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]), let b = v.volumeAvailableCapacityForImportantUsage {
            return Double(b) / 1_000_000_000
        }
        return nil
    }

    func uptimeText() -> String {
        let s = ProcessInfo.processInfo.systemUptime
        let d = Int(s / 86400), h = Int(s.truncatingRemainder(dividingBy: 86400) / 3600), m = Int(s.truncatingRemainder(dividingBy: 3600) / 60)
        return d >= 1 ? "\(d) dia(s) e \(h)h" : String(format: "%dh%02d", h, m)
    }

    /// segundos desde a última tecla/mouse
    static func idleSeconds() -> Double {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
    }

    /// CPU somada dos processos do app Claude (o app de chat/Cowork). nil = o app não está aberto.
    static func claudeAppCPU() -> Double? {
        let r = Shell.run("/bin/ps", ["-Axo", "%cpu=,comm="], timeout: 5)
        var total = 0.0, found = false
        for line in r.1.split(separator: "\n") {
            guard line.contains("/Claude.app/") else { continue }
            found = true
            let t = line.trimmingCharacters(in: .whitespaces)
            if let sp = t.firstIndex(of: " "), let v = Double(t[..<sp].replacingOccurrences(of: ",", with: ".")) { total += v }
        }
        return found ? total : nil
    }

    /// programa que mais usa memória agora (roda fora da thread principal)
    static func heaviestProcess() -> String? {
        let r = Shell.run("/bin/ps", ["-Aco", "rss=,comm=", "-m"], timeout: 5)
        guard let first = r.1.split(separator: "\n").first else { return nil }
        let parts = first.trimmingCharacters(in: .whitespaces).split(separator: " ", maxSplits: 1)
        guard parts.count == 2, let kb = Double(parts[0]) else { return nil }
        return String(format: "%@ (%.1f GB)", String(parts[1]), kb / 1_048_576).replacingOccurrences(of: ".", with: ",")
    }

    // ---- manter o Mac acordado enquanto o Claude trabalha ----
    private var assertion: IOPMAssertionID = 0
    private(set) var awake = false
    func keepAwake(_ on: Bool) {
        if on == awake { return }
        if on {
            let ok = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
                                                 IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                 "notchbad: o Claude está trabalhando" as CFString, &assertion)
            awake = ok == kIOReturnSuccess
            Log.write("Impedindo suspensão: há trabalho em andamento")
        } else {
            IOPMAssertionRelease(assertion); awake = false
            Log.write("Tudo concluído: suspensão liberada")
        }
    }
}

/// Estado de segurança do Mac (lido a cada minuto e ao abrir a ilha, fora da thread principal).
struct SecurityStatus {
    var firewall: Bool?
    var firewallRaw = ""
    var fileVault: Bool?
    var gatekeeper: Bool?
    var sip: Bool?
    var diskFreeGB: Double?

    var level: String { summary.0 }
    var text: String { summary.1 }

    var summary: (String, String) {
        if gatekeeper == false { return ("alert", "Gatekeeper desligado") }
        if sip == false { return ("alert", "Proteção do sistema (SIP) desligada") }
        if let d = diskFreeGB, d < 10 { return ("warn", String(format: "Disco quase cheio (%.0f GB)", d)) }
        if fileVault == false { return ("warn", "FileVault desligado") }
        if firewall == false { return ("warn", "Firewall desligado") }
        return ("ok", "Protegido")
    }

    static func read() -> SecurityStatus {
        var s = SecurityStatus()
        // "Firewall is enabled. (State = 1)" / "Firewall is disabled. (State = 0)" / "...blocking all... (State = 2)"
        let fw = Shell.run("/usr/libexec/ApplicationFirewall/socketfilterfw", ["--getglobalstate"], timeout: 10).1
        s.firewallRaw = fw.trimmingCharacters(in: .whitespacesAndNewlines)
        let low = fw.lowercased()
        if let r = low.range(of: #"state\s*=\s*(\d)"#, options: .regularExpression), let d = low[r].last?.wholeNumberValue {
            s.firewall = d >= 1
        } else if low.contains("disabled") { s.firewall = false }
        else if low.contains("enabled") || low.contains("blocking") { s.firewall = true }
        let fv = Shell.run("/usr/bin/fdesetup", ["status"], timeout: 10).1
        if !fv.isEmpty { s.fileVault = fv.contains("On") }
        let gk = Shell.run("/usr/sbin/spctl", ["--status"], timeout: 10).1
        if !gk.isEmpty { s.gatekeeper = gk.contains("enabled") }
        let sip = Shell.run("/usr/bin/csrutil", ["status"], timeout: 10).1
        if !sip.isEmpty { s.sip = sip.contains("enabled") }
        s.diskFreeGB = SysInfo().diskFreeGB()
        return s
    }
}
