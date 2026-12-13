import Foundation

// Hooks do Claude Code: o próprio app, chamado com "--hook start|stop|notification",
// anota o evento em events.jsonl (o mesmo papel do notify.ps1 no Windows).

enum Hook {
    static func run(_ tipo: String) -> Int32 {
        if ProcessInfo.processInfo.environment["CLAUDINHO"] == "1" { return 0 }   // conversas do próprio Claudinho não contam
        let raw = FileHandle.standardInput.readDataToEndOfFile()
        let j = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any] ?? [:]
        let cwd = (j["cwd"] as? String) ?? ""
        let pasta = cwd.isEmpty ? "" : (cwd as NSString).lastPathComponent
        var msg = (j["message"] as? String) ?? ""
        if tipo == "stop" {
            var last = (j["last_assistant_message"] as? String) ?? ""
            if last.isEmpty, let tp = j["transcript_path"] as? String { last = lastReply(tp) }
            if !last.isEmpty {
                last = last.replacingOccurrences(of: "[\\*_`#>]", with: "", options: .regularExpression)
                    .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                    .trimmingCharacters(in: .whitespaces)
                msg = String(last.prefix(500))
            }
        }
        let iso = ISO8601DateFormatter()
        let ev: [String: Any] = ["t": iso.string(from: Date()), "tipo": tipo, "pasta": pasta, "msg": msg, "sessao": (j["session_id"] as? String) ?? ""]
        guard let d = try? JSONSerialization.data(withJSONObject: ev), var line = String(data: d, encoding: .utf8) else { return 0 }
        line += "\n"
        let url = Paths.events
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close()
        } else {
            try? line.data(using: .utf8)?.write(to: url)
        }
        return 0
    }

    /// começo da resposta final do Claude, lida do fim da transcrição
    private static func lastReply(_ path: String) -> String {
        guard let h = FileHandle(forReadingAtPath: path) else { return "" }
        defer { try? h.close() }
        let size = h.seekToEndOfFile()
        let take = min(size, 400_000)
        h.seek(toFileOffset: size - take)
        let data = h.readData(ofLength: Int(take))
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else { return "" }
        for line in text.split(separator: "\n").reversed() where line.contains("\"assistant\"") {
            guard let o = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
                  (o["type"] as? String) == "assistant",
                  let m = o["message"] as? [String: Any], let content = m["content"] as? [[String: Any]] else { continue }
            var found = ""
            for c in content where (c["type"] as? String) == "text" {
                if let t = c["text"] as? String, !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { found = t }
            }
            if !found.isEmpty { return found }
        }
        return ""
    }

    /// Coloca os hooks no ~/.claude/settings.json (com backup). Devolve uma mensagem para o usuário.
    /// o app mudou de lugar/nome (ex.: Claudinho.app → notchbad.app): se os ganchos apontam para um app que não existe mais, refaz
    static func repairIfMoved() {
        guard let exe = Bundle.main.executablePath, exe.hasPrefix("/Applications/"),
              let settings = readJSON(Paths.claudeSettings) as? [String: Any],
              let hooks = settings["hooks"] as? [String: Any] else { return }
        var stale = false
        for (_, v) in hooks {
            for entry in (v as? [[String: Any]]) ?? [] {
                for h in (entry["hooks"] as? [[String: Any]]) ?? [] {
                    let c = (h["command"] as? String) ?? ""
                    guard c.contains(" --hook "), c.contains("Claudinho.app") || c.contains("notchbad.app"), !c.contains(exe) else { continue }
                    stale = true
                }
            }
        }
        if stale { _ = install(); Log.write("Ganchos do Claude Code atualizados para o novo caminho do app") }
    }

    static func install() -> String {
        guard let exe = Bundle.main.executablePath else { return "Não achei o caminho do app." }
        let url = Paths.claudeSettings
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var settings: [String: Any] = [:]
        if FileManager.default.fileExists(atPath: url.path) {
            guard let s = readJSON(url) as? [String: Any] else { return "O ~/.claude/settings.json está com erro de formato; não mexi nele." }
            settings = s
            let bak = url.deletingLastPathComponent().appendingPathComponent("settings.backup-claudinho.json")
            try? FileManager.default.removeItem(at: bak)
            try? FileManager.default.copyItem(at: url, to: bak)
        }
        var hooks = (settings["hooks"] as? [String: Any]) ?? [:]
        var added = 0
        for (event, tipo) in [("UserPromptSubmit", "start"), ("Stop", "stop"), ("Notification", "notification")] {
            var list = (hooks[event] as? [[String: Any]]) ?? []
            // tira versões antigas do Claudinho (caminho do app pode ter mudado)
            list = list.filter { entry in
                let hs = (entry["hooks"] as? [[String: Any]]) ?? []
                return !hs.contains { c in let s = (c["command"] as? String) ?? ""; return s.contains("Claudinho.app") || s.contains("notchbad.app") }
            }
            let cmd = "\"\(exe)\" --hook \(tipo)"
            list.append(["hooks": [["type": "command", "timeout": 15, "command": cmd]]])
            hooks[event] = list
            added += 1
        }
        settings["hooks"] = hooks
        writeJSON(settings, to: url)
        return "Pronto! Liguei os avisos do Claude Code (\(added) ganchos). Vale para as próximas conversas do Claude Code."
    }
}

/// Lê só o que foi acrescentado no events.jsonl desde a última vez.
final class EventsReader {
    private var pos: UInt64 = 0

    init() {
        let p = Paths.events.path
        if let a = try? FileManager.default.attributesOfItem(atPath: p), let size = a[.size] as? UInt64 {
            if size > 1_000_000 { try? FileManager.default.removeItem(atPath: p) } else { pos = size }
        }
    }

    func readNew() -> [[String: Any]] {
        guard let h = FileHandle(forReadingAtPath: Paths.events.path) else { return [] }
        defer { try? h.close() }
        let len = h.seekToEndOfFile()
        if len < pos { pos = 0 }
        if len == pos { return [] }
        h.seek(toFileOffset: pos)
        let d = h.readData(ofLength: Int(len - pos))
        pos += UInt64(d.count)
        guard let txt = String(data: d, encoding: .utf8) else { return [] }
        return txt.split(separator: "\n").compactMap { (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: Any] }
    }
}
