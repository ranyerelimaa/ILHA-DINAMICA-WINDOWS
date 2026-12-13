import AppKit

/// Descobre por que o app caiu ou congelou, sem precisar de Terminal:
/// - ao abrir, lê o relatório de queda que o macOS guardou (DiagnosticReports) e resume o motivo;
/// - enquanto roda, se a thread principal ficar parada mais de 4 s, grava um `sample` do próprio app.
final class Watchdog {
    static let shared = Watchdog()
    private(set) var crashSummary = ""
    private(set) var hangSummary = ""
    private var lastPing = Date()
    private var sampling = false
    private var reportedHangAt: Date?

    // ---------- queda ----------
    /// devolve o resumo da queda mais recente que ainda não foi mostrada
    func checkLastCrash() -> String? {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/DiagnosticReports")
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey]) else { return nil }
        let mine = files.filter { let n = $0.lastPathComponent; return (n.hasPrefix("Claudinho") || n.hasPrefix("notchbad")) && (n.hasSuffix(".ips") || n.hasSuffix(".crash") || n.hasSuffix(".hang")) }
        func date(_ u: URL) -> Date { (try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast }
        guard let last = mine.max(by: { date($0) < date($1) }) else { return nil }
        let when = date(last)
        let seen = UserDefaults.standard.object(forKey: "ultimaQuedaVista") as? Date ?? .distantPast
        crashSummary = summarize(last, when)
        guard when > seen else { return nil }
        UserDefaults.standard.set(when, forKey: "ultimaQuedaVista")
        Log.write("Queda anterior encontrada: \(crashSummary.prefix(300))")
        return crashSummary
    }

    private func summarize(_ url: URL, _ when: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "dd/MM HH:mm"
        var out = "\(url.lastPathComponent) (\(f.string(from: when)))"
        guard let raw = try? String(contentsOf: url, encoding: .utf8) else { return out }
        // .ips = 1ª linha JSON (cabeçalho) + resto JSON (o relatório)
        guard let nl = raw.firstIndex(of: "\n"), let body = String(raw[raw.index(after: nl)...]).data(using: .utf8),
              let j = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] else {
            return out + "\n" + raw.split(separator: "\n").prefix(40).joined(separator: "\n")
        }
        if let ex = j["exception"] as? [String: Any] { out += "\nErro: \(ex["type"] ?? "") \(ex["signal"] ?? "") \(ex["subtype"] ?? "")" }
        if let t = j["termination"] as? [String: Any], let ind = t["indicator"] { out += "\nMotivo: \(ind)" }
        if let asi = j["asi"] as? [String: Any] { out += "\nMensagem: \(asi.values.map { "\($0)" }.joined(separator: " ").prefix(400))" }
        let imgs = (j["usedImages"] as? [[String: Any]]) ?? []
        let threads = (j["threads"] as? [[String: Any]]) ?? []
        let ft = (j["faultingThread"] as? Int) ?? 0
        if ft < threads.count, let frames = threads[ft]["frames"] as? [[String: Any]] {
            out += "\nPilha:"
            for fr in frames.prefix(25) {
                let ii = (fr["imageIndex"] as? Int) ?? -1
                let img = ii >= 0 && ii < imgs.count ? ((imgs[ii]["name"] as? String) ?? "?") : "?"
                var line = "  \(img)  \(fr["symbol"] as? String ?? "?")"
                if let src = fr["sourceFile"] as? String { line += "  \(src):\(fr["sourceLine"] ?? "")" }
                out += "\n" + line
            }
        }
        return out
    }

    // ---------- congelamento ----------
    func start() {
        let t = Thread { [weak self] in
            while true {
                Thread.sleep(forTimeInterval: 1)
                guard let self else { return }
                DispatchQueue.main.async { self.lastPing = Date() }
                let stuck = Date().timeIntervalSince(self.lastPing)
                if stuck > 4 && !self.sampling && (self.reportedHangAt.map { Date().timeIntervalSince($0) > 120 } ?? true) {
                    self.sampling = true; self.reportedHangAt = Date()
                    self.captureHang(seconds: Int(stuck))
                    self.sampling = false
                }
            }
        }
        t.name = "notchbad-watchdog"
        t.start()
    }

    private func captureHang(seconds: Int) {
        let f = DateFormatter(); f.dateFormat = "yyyyMMdd-HHmmss"
        let file = Paths.dataDir.appendingPathComponent("trava-\(f.string(from: Date())).txt")
        let pid = ProcessInfo.processInfo.processIdentifier
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/sample")
        p.arguments = ["\(pid)", "3", "-file", file.path]
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try? p.run(); p.waitUntilExit()
        var s = "Congelou (\(seconds)+ s sem responder). Registro: \(file.path)"
        if let txt = try? String(contentsOf: file, encoding: .utf8) {
            let lines = txt.split(separator: "\n", omittingEmptySubsequences: false)
            if let i = lines.firstIndex(where: { $0.contains("com.apple.main-thread") }) {
                let top = lines[i..<min(lines.count, i + 70)].map { l in
                    l.replacingOccurrences(of: #"\s*\[0x[0-9a-f]+\]"#, with: "", options: .regularExpression)
                     .replacingOccurrences(of: #"\(in [^)]*\)"#, with: "", options: .regularExpression)
                }
                s += "\n" + top.joined(separator: "\n")
            }
        }
        hangSummary = s
        Log.write("A thread principal congelou por \(seconds)+ s; registro em \(file.lastPathComponent)")
    }
}
