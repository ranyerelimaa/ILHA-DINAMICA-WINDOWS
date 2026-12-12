import Foundation

// Checkup diário de segurança e saúde do Mac (sem usar o Claude, zero tokens).
// Nunca apaga nem move nada suspeito: só avisa. A limpeza de temporários só roda quando você pede.

enum Checkup {
    struct Issue { let level: String; let title: String; let detail: String; let tip: String }
    struct Result { var issues: [Issue] = []; var oks: [String] = []
        var high: Int { issues.filter { $0.level == "alto" }.count }
        var medium: Int { issues.filter { $0.level == "medio" }.count }
        var info: Int { issues.filter { $0.level == "info" }.count }
    }

    static func run() -> Result {
        var r = Result()
        func issue(_ l: String, _ t: String, _ d: String, _ tip: String = "") { r.issues.append(Issue(level: l, title: t, detail: d, tip: tip)) }
        let mem = (readJSON(Paths.checkupMemory) as? [String: Any]) ?? [:]
        let firstTime = mem.isEmpty

        // 1. Proteções do macOS
        let s = SecurityStatus.read()
        if s.gatekeeper == false { issue("alto", "Gatekeeper desligado", "O Mac está aceitando apps de qualquer origem sem verificar.", "No Terminal: sudo spctl --master-enable") } else if s.gatekeeper == true { r.oks.append("Gatekeeper ativo (só abre apps verificados)") }
        if s.sip == false { issue("alto", "Proteção da Integridade do Sistema (SIP) desligada", "Partes protegidas do sistema podem ser alteradas.", "Religue pelo modo de recuperação: csrutil enable") } else if s.sip == true { r.oks.append("Proteção da Integridade do Sistema ligada") }
        if s.fileVault == false { issue("medio", "FileVault desligado", "Se o Mac for perdido ou roubado, os arquivos podem ser lidos.", "Ajustes do Sistema > Privacidade e Segurança > FileVault") } else if s.fileVault == true { r.oks.append("Disco criptografado com FileVault") }
        if s.firewall == false { issue("medio", "Firewall desligado", "Conexões de entrada não estão sendo filtradas.", "Ajustes do Sistema > Rede > Firewall") } else if s.firewall == true { r.oks.append("Firewall ligado") }

        // 2. Atualizações do macOS
        let upd = Shell.run("/usr/sbin/softwareupdate", ["-l"], timeout: 120).1
        let labels = upd.split(separator: "\n").filter { $0.contains("* Label:") }.map { $0.replacingOccurrences(of: "* Label:", with: "").trimmingCharacters(in: .whitespaces) }
        if !labels.isEmpty {
            let sec = labels.contains { rxTest("(?i)security|seguran|Background Security|XProtect|Rapid", $0) }
            issue(sec ? "alto" : "medio", "\(labels.count) atualização(ões) do macOS esperando", labels.prefix(4).joined(separator: ", "), "Ajustes do Sistema > Geral > Atualização de Software")
        } else if upd.contains("No new software") || upd.lowercased().contains("no new") { r.oks.append("macOS em dia") }

        // 3. Itens que iniciam sozinhos (LaunchAgents / LaunchDaemons)
        let home = Paths.home.path
        let dirs = ["\(home)/Library/LaunchAgents", "/Library/LaunchAgents", "/Library/LaunchDaemons"]
        var autos: [String] = []
        for d in dirs { for f in (try? FileManager.default.contentsOfDirectory(atPath: d)) ?? [] where f.hasSuffix(".plist") { autos.append("\(d)/\(f)") } }
        let oldAutos = Set((mem["inicializacao"] as? [String]) ?? [])
        let newAutos = autos.filter { !oldAutos.contains($0) }
        if !firstTime && !newAutos.isEmpty {
            issue("medio", "\(newAutos.count) item(ns) novo(s) iniciando com o Mac", newAutos.prefix(5).map { ($0 as NSString).lastPathComponent }.joined(separator: ", "),
                  "Se não reconhecer, veja em Ajustes do Sistema > Geral > Itens de Início")
        } else { r.oks.append("Nenhum item novo iniciando com o Mac") }

        // 4. Arquivos executáveis baixados nos últimos 7 dias
        let dl = "\(home)/Downloads"
        let exts = ["command", "sh", "pkg", "mpkg", "app", "scpt", "jar", "terminal", "tool"]
        let seen = Set((mem["arquivos"] as? [String]) ?? [])
        var newFiles: [String] = []
        var allSeen = Array(seen)
        let week = Date().addingTimeInterval(-7 * 86400)
        for f in (try? FileManager.default.contentsOfDirectory(atPath: dl)) ?? [] {
            let ext = (f as NSString).pathExtension.lowercased()
            guard exts.contains(ext) else { continue }
            let p = "\(dl)/\(f)"
            let mod = (try? FileManager.default.attributesOfItem(atPath: p)[.modificationDate] as? Date) ?? .distantPast
            if mod > week && !seen.contains(p) { newFiles.append(f) }
            allSeen.append(p)
        }
        if !newFiles.isEmpty {
            issue("info", "\(newFiles.count) instalador(es) ou script(s) baixado(s) esta semana", newFiles.prefix(5).joined(separator: ", "),
                  "Só abra se você sabe de onde veio. Na dúvida, apague.")
        }

        // 5. Disco e tempo ligado
        if let d = s.diskFreeGB {
            if d < 10 { issue("medio", String(format: "Disco quase cheio (%.0f GB livres)", d), "Com pouco espaço o Mac fica lento e não instala atualizações.", "Ajustes do Sistema > Geral > Armazenamento") }
            else { r.oks.append(String(format: "Disco com %.0f GB livres", d)) }
        }
        let up = ProcessInfo.processInfo.systemUptime / 86400
        if up > 14 { issue("info", "Mac ligado há \(Int(up)) dias", "Reiniciar de vez em quando aplica atualizações e libera memória.", "Menu Apple > Reiniciar") }

        writeJSON(["inicializacao": autos, "arquivos": Array(Array(Set(allSeen)).suffix(500)), "quando": todayString()], to: Paths.checkupMemory)
        writeReport(r)
        Log.write("Checkup: \(r.high) atenção, \(r.medium) cuidado, \(r.info) dica(s)")
        return r
    }

    private static func esc(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }

    private static func writeReport(_ r: Result) {
        let f = DateFormatter(); f.locale = ptBR; f.dateFormat = "d 'de' MMMM 'de' yyyy, HH:mm"
        let order = ["alto": 0, "medio": 1, "info": 2]
        let rows = r.issues.sorted { (order[$0.level] ?? 3) < (order[$1.level] ?? 3) }.map { i -> String in
            let (cls, tag) = i.level == "alto" ? ("alto", "Atenção") : (i.level == "medio" ? ("medio", "Cuidado") : ("info", "Dica"))
            return "<div class='card \(cls)'><span class='tag'>\(tag)</span><h3>\(esc(i.title))</h3><p>\(esc(i.detail))</p>" + (i.tip.isEmpty ? "" : "<p class='tip'>\(esc(i.tip))</p>") + "</div>"
        }.joined()
        let oks = r.oks.map { "<li>\(esc($0))</li>" }.joined()
        let html = """
        <!DOCTYPE html><html lang="pt-BR"><head><meta charset="utf-8"><title>Checkup do Mac</title>
        <style>body{font-family:-apple-system,system-ui,sans-serif;background:#111;color:#eee;max-width:760px;margin:40px auto;padding:0 20px}
        h1{font-weight:600}.sub{color:#999}.card{background:#1c1c1e;border-radius:14px;padding:14px 18px;margin:12px 0;border-left:5px solid #64aaff}
        .card.alto{border-color:#ff453a}.card.medio{border-color:#ff9500}.card h3{margin:6px 0}.card p{margin:4px 0;color:#ccc}.tip{color:#9fd8ff!important}
        .tag{font-size:12px;text-transform:uppercase;letter-spacing:.05em;color:#aaa}ul{color:#8fdc9f}</style></head><body>
        <h1>Checkup do Mac</h1><p class="sub">Feito pelo Claudinho em \(f.string(from: Date())). Nada foi apagado ou movido.</p>
        \(rows.isEmpty ? "<p>Nenhum problema encontrado.</p>" : rows)
        <h2>Tudo certo</h2><ul>\(oks)</ul></body></html>
        """
        try? html.data(using: .utf8)?.write(to: Paths.report)
    }

    /// apaga arquivos temporários com mais de 2 dias (só na pasta temporária do usuário)
    static func cleanTemp() -> (Int, Int) {
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
        let limit = Date().addingTimeInterval(-2 * 86400)
        var n = 0, bytes = 0
        let keys: [URLResourceKey] = [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey]
        guard let en = FileManager.default.enumerator(at: tmp, includingPropertiesForKeys: keys, options: [.skipsPackageDescendants]) else { return (0, 0) }
        for case let u as URL in en {
            guard let v = try? u.resourceValues(forKeys: Set(keys)), v.isRegularFile == true,
                  let m = v.contentModificationDate, m < limit else { continue }
            let size = v.fileSize ?? 0
            if (try? FileManager.default.removeItem(at: u)) != nil { n += 1; bytes += size }
        }
        return (n, bytes / 1_048_576)
    }
}
