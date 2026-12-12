import Foundation

// Lembretes em linguagem natural: "me lembra em 20 min de...", "dia 26 de dezembro...", "às 15:30...", "até eu dizer que fiz".

func rxMatch(_ pattern: String, _ s: String) -> NSTextCheckingResult? {
    guard let re = try? NSRegularExpression(pattern: pattern) else { return nil }
    return re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s))
}
func rxTest(_ pattern: String, _ s: String) -> Bool { rxMatch(pattern, s) != nil }
func rxGroup(_ m: NSTextCheckingResult, _ i: Int, _ s: String) -> String? {
    guard i < m.numberOfRanges, let r = Range(m.range(at: i), in: s) else { return nil }
    return String(s[r])
}
func rxReplace(_ s: String, _ pattern: String, _ with: String) -> String {
    s.replacingOccurrences(of: pattern, with: with, options: .regularExpression)
}

enum ReminderParser {
    static let meses: [String: Int] = ["janeiro": 1, "fevereiro": 2, "março": 3, "marco": 3, "abril": 4, "maio": 5, "junho": 6,
                                       "julho": 7, "agosto": 8, "setembro": 9, "outubro": 10, "novembro": 11, "dezembro": 12]
    static let repeatRx = "(?i)at[eé]\\s+(que\\s+)?eu\\s+(diga|dizer|falar|fale|confirmar|confirme|marcar|avisar|responder)|novamente|de novo|sempre que|todo dia|todos os dias|at[eé]\\s+eu"

    static func parse(_ t: String) -> Reminder? {
        let s = t.trimmingCharacters(in: .whitespacesAndNewlines)
        let cal = Calendar.current
        let now = Date()
        let today = cal.startOfDay(for: now)
        let persist = rxTest(repeatRx, s)
        // ---- data: "dia 26", "dia 26 de dezembro", "26/11", "amanhã" ----
        var date: Date? = nil
        var dm = rxMatch("(?i)\\bdia\\s+(\\d{1,2})(?:\\s*(?:/|de)\\s*(\\d{1,2}|[a-zç]+))?", s)
        if dm == nil { dm = rxMatch("\\b(\\d{1,2})/(\\d{1,2})(?:/\\d{2,4})?\\b", s) }
        if let m = dm, let dS = rxGroup(m, 1, s), let d = Int(dS) {
            var mo: Int? = nil
            if let g = rxGroup(m, 2, s)?.lowercased() { mo = Int(g) ?? meses[g] }
            let y = cal.component(.year, from: today), curMo = cal.component(.month, from: today)
            if let mo = mo {
                if var c = cal.date(from: DateComponents(year: y, month: mo, day: d)), cal.component(.day, from: c) == d {
                    if c < today { c = cal.date(byAdding: .year, value: 1, to: c)! }
                    date = c
                }
            } else if var c = cal.date(from: DateComponents(year: y, month: curMo, day: d)), cal.component(.day, from: c) == d {
                if c < today { c = cal.date(byAdding: .month, value: 1, to: c)! }
                date = c
            }
        } else if rxTest("(?i)\\bamanh[aã]\\b", s) {
            date = cal.date(byAdding: .day, value: 1, to: today)
        }
        var when: Date? = nil
        var m: NSTextCheckingResult? = rxMatch("(?i)\\b(?:em|daqui\\s+a|daqui|dentro\\s+de|por)\\s+(\\d+)\\s*(segundos?|seg|s|minutos?|mins?|m|horas?|hrs?|h)\\b", s)
        func addUnit(_ n: Int, _ u: String) -> Date {
            if u.hasPrefix("s") { return now.addingTimeInterval(Double(n)) }
            if u.hasPrefix("h") { return now.addingTimeInterval(Double(n) * 3600) }
            return now.addingTimeInterval(Double(n) * 60)
        }
        if let mm = m, let n = rxGroup(mm, 1, s).flatMap({ Int($0) }), let u = rxGroup(mm, 2, s)?.lowercased() {
            when = addUnit(n, u)
        } else {
            m = rxMatch("(?i)(?:\\bàs|\\bas|\\bpras|\\bpara\\s+as|\\ba)\\s+(\\d{1,2})(?:[:h](\\d{2}))?\\s*(?:h|horas?)?\\b", s)
            if let mm = m, let h = rxGroup(mm, 1, s).flatMap({ Int($0) }) {
                let mi = rxGroup(mm, 2, s).flatMap { Int($0) } ?? 0
                if h <= 23 && mi <= 59 {
                    let base = date ?? today
                    var w = base.addingTimeInterval(Double(h * 3600 + mi * 60))
                    if w <= now && date == nil { w = cal.date(byAdding: .day, value: 1, to: w)! }
                    when = w
                }
            }
            if when == nil && date == nil {
                m = rxMatch("(?i)\\b(\\d+)\\s*(segundos?|seg|minutos?|mins?|horas?|hrs?)\\b", s)
                if let mm = m, let n = rxGroup(mm, 1, s).flatMap({ Int($0) }), let u = rxGroup(mm, 2, s)?.lowercased() {
                    when = addUnit(n, u)
                }
            }
        }
        if when == nil, let d = date { when = d <= today ? now.addingTimeInterval(5) : d }
        guard let quando = when else { return nil }
        // texto do lembrete: tira data, hora e o jeito de pedir
        var msg = s as NSString
        if let mm = m, mm.range.location != NSNotFound { msg = msg.replacingCharacters(in: mm.range, with: " ") as NSString }
        if let d = dm, let r = Range(d.range, in: s) { msg = msg.replacingOccurrences(of: String(s[r]), with: " ") as NSString }
        var out = msg as String
        out = rxReplace(out, "(?i)\\bamanh[aã]\\b", "")
        if let cut = rxMatch("(?i)[,.;]\\s*(e\\s+)?(me\\s+)?(lembr|avis|caso|se eu|at[eé])", out), cut.range.location > 3 {
            out = (out as NSString).substring(to: cut.range.location)
        }
        out = rxReplace(out, repeatRx, "")
        out = rxReplace(out, "(?i)^\\s*(claudinho\\W*)?(por favor\\s*)?(me\\s+)?(lembre-?me|lembre|lembra|lembrar|lembrete|avise-?me|avisa|avisar|timer|alarme|desperta)\\b\\s*", "")
        out = rxReplace(out, "(?i)^\\s*(me\\s+)?(de|que|para|pra|do|da|no|na)\\s+", "")
        out = rxReplace(out, "\\s+", " ").trimmingCharacters(in: CharacterSet(charactersIn: " ,.!:-"))
        if !out.isEmpty { out = out.prefix(1).uppercased() + out.dropFirst() }
        if out.isEmpty { out = "Deu a hora!" }
        return Reminder(id: shortId(), quando: quando, inicio: date ?? quando, texto: out, persistente: persist)
    }

    static func formatWhen(_ d: Date) -> String {
        let cal = Calendar.current
        let f = DateFormatter(); f.locale = ptBR
        let secs = d.timeIntervalSince(cal.startOfDay(for: d))
        f.dateFormat = "HH:mm"
        let hora = secs < 60 ? "" : " às \(f.string(from: d))"
        if cal.isDateInToday(d) { return hora.isEmpty ? "hoje" : hora.trimmingCharacters(in: .whitespaces) }
        if cal.isDateInTomorrow(d) { return "amanhã\(hora)" }
        f.dateFormat = "dd/MM"
        return "no dia \(f.string(from: d))\(hora)"
    }
}
