import Foundation

// Uso do plano do Claude (limite de 5h e semanal), lido com o login do Claude Code.
// No Mac, o Claude Code guarda o login no Chaves (Keychain), item "Claude Code-credentials".

struct UsageInfo {
    var five: Int?
    var week: Int?
    var fiveReset: Date?
    var weekReset: Date?
    var savedAt: Date
}

final class UsageService {
    private(set) var current: UsageInfo?
    private(set) var error: String?
    private var renewing = false
    private var lastRenew = Date.distantPast
    private var fetching = false
    private var lastFetch = Date.distantPast
    private var blockedUntil = Date.distantPast   // depois de um 429, espera um pouco
    var onUpdate: ((UsageInfo?, String?) -> Void)?

    private static let url = URL(string: "https://api.anthropic.com/api/oauth/usage")!

    init() {
        if let c = readJSON(Paths.cache) as? [String: Any], let u = UsageService.parse(c["usage"]),
           let s = c["savedAt"] as? Double {
            current = UsageInfo(five: u.five, week: u.week, fiveReset: u.fiveReset, weekReset: u.weekReset, savedAt: Date(timeIntervalSince1970: s))
        }
    }

    var cacheIsFresh: Bool { (current.map { Date().timeIntervalSince($0.savedAt) < 240 }) ?? false }

    /// Lê o login (Chaves primeiro; depois ~/.claude/.credentials.json)
    private static func readCreds() -> [String: Any]? {
        // primeiro o item da sua conta do Mac (o que o Claude Code usa); depois qualquer um com esse nome
        for extra in [["-a", NSUserName()], []] {
            let r = Shell.run("/usr/bin/security", ["find-generic-password", "-s", "Claude Code-credentials"] + extra + ["-w"], timeout: 20)
            if r.0 == 0, let d = r.1.trimmingCharacters(in: .whitespacesAndNewlines).data(using: .utf8),
               let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let o = j["claudeAiOauth"] as? [String: Any] {
                DispatchQueue.main.async { Diag.shared.credsSource = extra.isEmpty ? "Chaves (item sem conta)" : "Chaves" }
                return o
            }
        }
        if let j = readJSON(Paths.claudeCredsFile) as? [String: Any], let o = j["claudeAiOauth"] as? [String: Any] {
            DispatchQueue.main.async { Diag.shared.credsSource = "~/.claude/.credentials.json" }
            return o
        }
        DispatchQueue.main.async { Diag.shared.credsSource = "não achei o login do Claude Code" }
        return nil
    }

    private static let isoFrac: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f }()
    private static let iso: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]; return f }()
    static func parseDate(_ v: Any?) -> Date? {
        guard let s = v as? String else { return nil }
        return isoFrac.date(from: s) ?? iso.date(from: s)
    }
    static func parse(_ any: Any?) -> UsageInfo? {
        guard let u = any as? [String: Any] else { return nil }
        let f = u["five_hour"] as? [String: Any], w = u["seven_day"] as? [String: Any]
        func pct(_ d: [String: Any]?) -> Int? { (d?["utilization"] as? NSNumber).map { Int(($0.doubleValue).rounded()) } }
        return UsageInfo(five: pct(f), week: pct(w), fiveReset: parseDate(f?["resets_at"]), weekReset: parseDate(w?["resets_at"]), savedAt: Date())
    }

    /// soon: o Claude acabou de responder; espera uns segundos para o servidor contar o uso novo
    func refresh(soon: Bool = false, force: Bool = false) {
        if soon { DispatchQueue.main.asyncAfter(deadline: .now() + 8) { self.refresh(force: true) }; return }
        if fetching { return }
        if Date() < blockedUntil { return }
        if !force && Date().timeIntervalSince(lastFetch) < 30 { return }
        fetching = true; lastFetch = Date()
        DispatchQueue.global(qos: .utility).async {
            let creds = UsageService.readCreds()
            DispatchQueue.main.async { self.fetch(creds) }
        }
    }

    private func fetch(_ creds: [String: Any]?) {
        guard let c = creds, let token = c["accessToken"] as? String else {
            fetching = false; fail("NOLOGIN"); return
        }
        // login vencido: pede para o Claude Code renovar, mas tenta assim mesmo (ele pode já ter renovado)
        let now = Date().timeIntervalSince1970 * 1000
        let exp = (c["expiresAt"] as? NSNumber)?.doubleValue
        Diag.shared.tokenExpires = exp.map { Date(timeIntervalSince1970: $0 / 1000) }
        if let exp = exp, exp < now + 60_000 { renew() }
        var req = URLRequest(url: UsageService.url, timeoutInterval: 20)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        URLSession.shared.dataTask(with: req) { data, resp, err in
            DispatchQueue.main.async {
                self.fetching = false
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                Diag.shared.lastHTTP = code
                if code == 401 { self.renew(); self.fail("Renovando o login..."); return }
                if code == 429 { self.blockedUntil = Date().addingTimeInterval(180); self.fail("Muitas consultas, já já tento de novo"); return }
                guard err == nil, code == 200, let data = data, let j = try? JSONSerialization.jsonObject(with: data),
                      let u = UsageService.parse(j) else {
                    self.fail(err?.localizedDescription ?? "HTTP \(code)"); return
                }
                writeJSON(["savedAt": Date().timeIntervalSince1970, "usage": j], to: Paths.cache)
                if u.five != self.current?.five || u.week != self.current?.week {
                    Log.write("Uso atualizado: 5h \(u.five.map(String.init) ?? "-")%, semana \(u.week.map(String.init) ?? "-")%")
                }
                self.current = u; self.error = nil
                Diag.shared.usageOk = Date()
                self.onUpdate?(u, nil)
            }
        }.resume()
    }

    private func fail(_ msg: String) {
        Log.write("Falha ao atualizar o uso: \(msg)")
        Diag.shared.usageError = msg; Diag.shared.usageErrorAt = Date()
        error = msg
        onUpdate?(msg == "NOLOGIN" ? nil : current, msg)
    }

    /// Renova o login pedindo ao próprio Claude Code (mensagem mínima no Haiku), sem travar a tela.
    private func renew() {
        if renewing || Date().timeIntervalSince(lastRenew) < 5 * 60 { return }
        renewing = true; lastRenew = Date()
        Log.write("Renovando login pelo Claude Code...")
        Shell.claude(["-p", "ok", "--model", "haiku"], input: "", timeout: 120) { code, out in
            self.renewing = false
            let tail = out.trimmingCharacters(in: .whitespacesAndNewlines).suffix(120)
            Diag.shared.renewResult = code == 0 ? "ok" : "falhou (código \(code)) \(tail)"
            Log.write("Renovação do login: \(Diag.shared.renewResult)")
            self.refresh(force: true)
        }
    }
}

func formatReset(_ d: Date?) -> String {
    guard let d = d else { return "em breve" }
    let s = d.timeIntervalSinceNow
    if s < 60 { return "em instantes" }
    let h = Int(s / 3600), m = Int(s.truncatingRemainder(dividingBy: 3600) / 60)
    if h >= 24 { return "em \(h / 24)d \(h % 24)h" }
    if h >= 1 { return String(format: "em %dh%02d", h, m) }
    return "em \(Int(s / 60)) min"
}

/// Humor pelo limite de 5h: quanto mais perto do limite, mais cansado.
func moodFor(_ five: Int?) -> String {
    guard let f = five else { return "unknown" }
    if f < 50 { return "happy" } else if f < 70 { return "focus" } else if f < 85 { return "sleepy" } else if f < 95 { return "tired" }
    return "exhausted"
}
