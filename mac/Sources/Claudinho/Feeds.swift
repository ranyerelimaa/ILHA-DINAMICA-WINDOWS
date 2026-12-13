import AppKit
import EventKit

// Dados de fora: clima (wttr.in), notícias locais (Google Notícias), Calendário e Lembretes do Mac, música tocando.

struct Weather { let cond: String; let temp: Int }

final class Feeds: NSObject, XMLParserDelegate {
    var weather: Weather?
    /// status do serviço do Claude (status.claude.com): "none" = tudo ok, "minor", "major", "critical"
    var claudeStatus: (indicator: String, text: String)?
    private var nextStatus = Date()
    var news: [String] = []
    var newsIdx = 0
    private var city = ""
    private var nextWeather = Date()
    private var nextNews = Date()
    var cfg: Config

    init(cfg: Config) { self.cfg = cfg }

    private func get(_ url: String, ua: String = "curl/8.0", done: @escaping (String?) -> Void) {
        guard let u = URL(string: url) else { done(nil); return }
        var r = URLRequest(url: u, timeoutInterval: 20)
        r.setValue(ua, forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: r) { d, resp, _ in
            let ok = ((resp as? HTTPURLResponse)?.statusCode ?? 0) == 200
            let s = ok ? d.flatMap { String(data: $0, encoding: .utf8) } : nil
            DispatchQueue.main.async { done(s) }
        }.resume()
    }

    private var cityParam: String { cfg.string("cidade_clima").addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "" }

    /// clima local a cada 90 min
    func tick() {
        let now = Date()
        if now >= nextWeather {
            nextWeather = now.addingTimeInterval(90 * 60)
            get("https://wttr.in/\(cityParam)?format=%25C%7C%25t&lang=pt&m") { s in
                guard let s = s?.trimmingCharacters(in: .whitespacesAndNewlines), !s.lowercased().contains("unknown"), !s.contains("<") else { return }
                let parts = s.split(separator: "|")
                if parts.count >= 2, let r = parts[1].range(of: "-?\\d+", options: .regularExpression), let t = Int(parts[1][r]) {
                    self.weather = Weather(cond: String(parts[0]).trimmingCharacters(in: .whitespaces), temp: t)
                }
            }
        }
        if now >= nextStatus {
            nextStatus = now.addingTimeInterval(5 * 60)
            get("https://status.claude.com/api/v2/status.json") { s in
                guard let d = s?.data(using: .utf8),
                      let j = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
                      let st = j["status"] as? [String: Any], let ind = st["indicator"] as? String else { return }
                self.claudeStatus = (ind, st["description"] as? String ?? "")
            }
        }
        if cfg.bool("ilha_noticias") && now >= nextNews {
            nextNews = now.addingTimeInterval(30 * 60)
            if city.isEmpty {
                let c = cfg.string("cidade_clima")
                if !c.isEmpty { city = String(c.split(separator: ",").first ?? "").trimmingCharacters(in: .whitespaces) }
                else {
                    get("https://wttr.in/?format=%25l") { s in
                        let c = (s ?? "").split(separator: ",").first.map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
                        self.city = (c.isEmpty || c.contains("<")) ? "Brasil" : c
                        self.nextNews = Date()
                    }
                    return
                }
            }
            let q = city == "Brasil" ? "Brasil when:1d" : "\"\(city)\" when:1d"
            let qe = q.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
            get("https://news.google.com/rss/search?q=\(qe)&hl=pt-BR&gl=BR&ceid=BR:pt-419", ua: "Mozilla/5.0") { s in
                guard let s = s, let d = s.data(using: .utf8) else { return }
                let p = XMLParser(data: d); p.delegate = self
                self.titles = []; self.inItem = false
                p.parse()
                var seen = Set<String>(); var list: [String] = []
                for t0 in self.titles.prefix(30) {
                    var t = t0.replacingOccurrences(of: "\\s+-\\s+([^-]+)$", with: " · $1", options: .regularExpression)
                    if t.count > 95 {
                        t = String(t.prefix(92))
                        if let sp = t.lastIndex(of: " "), t.distance(from: t.startIndex, to: sp) > 40 { t = String(t[..<sp]) }
                        t += "…"
                    }
                    if seen.insert(t).inserted { list.append(t) }
                }
                if !list.isEmpty { self.news = list; self.newsIdx = 0 }
            }
        }
    }

    func resetNews() { news = []; nextNews = Date() }

    func nextNewsItem() -> String? {
        guard !news.isEmpty else { return nil }
        let n = news[newsIdx % news.count]; newsIdx += 1; return n
    }

    // ---- leitor de RSS ----
    private var titles: [String] = []
    private var inItem = false, inTitle = false, buf = ""
    func parser(_ parser: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
        if e == "item" { inItem = true }
        if inItem && e == "title" { inTitle = true; buf = "" }
    }
    func parser(_ parser: XMLParser, foundCharacters s: String) { if inTitle { buf += s } }
    func parser(_ parser: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName: String?) {
        if e == "title" && inTitle { inTitle = false; titles.append(buf.trimmingCharacters(in: .whitespacesAndNewlines)) }
        if e == "item" { inItem = false }
    }
}

// ================= Calendário e Lembretes do Mac (EventKit) =================

struct AgendaItem { let time: String; let title: String; let color: NSColor; var start: Date? = nil; var allDay = false }

final class SystemAgenda {
    private let store = EKEventStore()
    private(set) var events: [AgendaItem] = []
    private(set) var reminders: [AgendaItem] = []
    private var asked: Set<String> = []
    private(set) var calendarDenied = false
    private(set) var remindersDenied = false

    private func ensureAccess(_ type: EKEntityType, _ done: @escaping (Bool) -> Void) {
        let st = EKEventStore.authorizationStatus(for: type)
        if #available(macOS 14.0, *) {
            if st == .fullAccess { done(true); return }
        } else if st == .authorized { done(true); return }
        if st == .denied || st == .restricted { done(false); return }
        let key = type == .event ? "e" : "r"
        if asked.contains(key) { done(false); return }
        asked.insert(key)
        let cb: (Bool, Error?) -> Void = { ok, _ in DispatchQueue.main.async { done(ok) } }
        if #available(macOS 14.0, *) {
            if type == .event { store.requestFullAccessToEvents(completion: cb) } else { store.requestFullAccessToReminders(completion: cb) }
        } else {
            store.requestAccess(to: type, completion: cb)
        }
    }

    func refresh(calendar: Bool, reminders wantRem: Bool) {
        if calendar {
            ensureAccess(.event) { ok in
                self.calendarDenied = !ok
                guard ok else { return }
                // a busca no Calendário pode demorar: roda fora da thread da tela
                DispatchQueue.global(qos: .utility).async {
                let now = Date(), end = Calendar.current.date(byAdding: .day, value: 2, to: Calendar.current.startOfDay(for: now))!
                let pred = self.store.predicateForEvents(withStart: now.addingTimeInterval(-30 * 60), end: end, calendars: nil)
                let f = DateFormatter(); f.locale = ptBR
                let evs: [AgendaItem] = self.store.events(matching: pred)
                    .filter { $0.endDate > now }
                    .sorted { $0.startDate < $1.startDate }
                    .prefix(4)
                    .map { e in
                        let today = Calendar.current.isDateInToday(e.startDate)
                        f.dateFormat = e.isAllDay ? (today ? "'hoje'" : "'amanhã'") : (today ? "HH:mm" : "'amanhã' HH:mm")
                        let t = e.startDate <= now && !e.isAllDay ? "agora" : f.string(from: e.startDate)
                        return AgendaItem(time: t, title: e.title ?? "(sem título)", color: e.calendar.color ?? .systemBlue, start: e.startDate, allDay: e.isAllDay)
                    }
                DispatchQueue.main.async { self.events = evs }
                }
            }
        }
        if wantRem {
            ensureAccess(.reminder) { ok in
                self.remindersDenied = !ok
                guard ok else { return }
                let pred = self.store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
                self.store.fetchReminders(matching: pred) { list in
                    let f = DateFormatter(); f.locale = ptBR; f.dateFormat = "dd/MM HH:mm"
                    let items = (list ?? [])
                        .sorted { ($0.dueDateComponents?.date ?? .distantFuture) < ($1.dueDateComponents?.date ?? .distantFuture) }
                        .prefix(4)
                        .map { r -> AgendaItem in
                            let d = r.dueDateComponents.flatMap { Calendar.current.date(from: $0) }
                            return AgendaItem(time: d.map { f.string(from: $0) } ?? "", title: r.title ?? "", color: r.calendar.color ?? .systemOrange)
                        }
                    DispatchQueue.main.async { self.reminders = Array(items) }
                }
            }
        }
    }
}

// ================= Música tocando (app Música ou Spotify, via AppleScript) =================

struct NowPlaying: Equatable { let app: String; let title: String; let artist: String; let playing: Bool; var artwork: String = "" }

enum Music {
    enum Result { case ok(NowPlaying?), failed(String) }

    /// Só pergunta para apps que já estão abertos (não abre nenhum app sozinho).
    /// Se o macOS bloquear (permissão de Automação), devolve .failed e quem chamou mantém o que veio pelos avisos.
    static func read() -> Result {
        let running = NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier }
        var err: String?
        for (bundle, name) in [("com.spotify.client", "Spotify"), ("com.apple.Music", "Music")] where running.contains(bundle) {
            // capa: o Spotify dá o endereço da imagem; o Música não (usa o ícone do app)
            let awLine = name == "Spotify" ? "try\nset aw to artwork url of current track\nend try" : ""
            let script = """
            tell application "\(name)"
              if player state is stopped then return ""
              set st to "0"
              if player state is playing then set st to "1"
              set aw to ""
              \(awLine)
              return st & "|" & (name of current track) & "|" & (artist of current track) & "|" & aw
            end tell
            """
            let r = Shell.run("/usr/bin/osascript", ["-e", script], timeout: 5)
            let parts = r.1.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "|")
            if r.0 == 0, parts.count >= 3, !parts[1].isEmpty {
                return .ok(NowPlaying(app: name == "Music" ? "Música" : name, title: parts[1], artist: parts[2], playing: parts[0] == "1",
                                      artwork: parts.count >= 4 ? parts[3] : ""))
            }
            if r.0 != 0 { err = "\(name): " + r.1.trimmingCharacters(in: .whitespacesAndNewlines).suffix(120) }
        }
        if let err { return .failed(err) }
        return .ok(nil)
    }

    /// O Spotify e o Música avisam o sistema a cada play/pausa/troca de faixa (não precisa de permissão nenhuma).
    static func listen(_ got: @escaping (NowPlaying?) -> Void) {
        let dnc = DistributedNotificationCenter.default()
        for (note, app) in [("com.spotify.client.PlaybackStateChanged", "Spotify"), ("com.apple.Music.playerInfo", "Música")] {
            dnc.addObserver(forName: Notification.Name(note), object: nil, queue: .main) { n in
                let i = n.userInfo ?? [:]
                let state = i["Player State"] as? String ?? ""
                let title = i["Name"] as? String ?? ""
                if state == "Stopped" || title.isEmpty { got(nil); return }
                let np = NowPlaying(app: app, title: title, artist: i["Artist"] as? String ?? "", playing: state == "Playing", artwork: "")
                got(np)
                // capa do Spotify: o endereço vem do oEmbed público da faixa
                if app == "Spotify", let id = i["Track ID"] as? String, id.hasPrefix("spotify:track:"),
                   let u = URL(string: "https://open.spotify.com/oembed?url=" + id) {
                    URLSession.shared.dataTask(with: u) { d, _, _ in
                        guard let d, let j = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
                              let t = j["thumbnail_url"] as? String else { return }
                        DispatchQueue.main.async {
                            got(NowPlaying(app: app, title: np.title, artist: np.artist, playing: np.playing, artwork: t))
                        }
                    }.resume()
                }
            }
        }
    }

    static func command(_ cmd: String, app: String) {
        let name = app == "Música" ? "Music" : app
        Shell.runAsync("/usr/bin/osascript", ["-e", "tell application \"\(name)\" to \(cmd)"], timeout: 5) { _, _ in }
    }
}

/// Equivalentes aos widgets padrão do Mac que dão para ler de fora: Atalhos e Notas.
/// (O macOS não deixa um app mostrar dentro dele os widgets de outros apps.)
enum MacApps {
    /// nomes dos atalhos do app Atalhos (comando `shortcuts`, vem com o macOS 12+)
    static func shortcuts() -> [String] {
        let r = Shell.run("/usr/bin/shortcuts", ["list"], timeout: 10)
        guard r.0 == 0 else { return [] }
        return r.1.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    static func runShortcut(_ name: String, done: @escaping (Bool) -> Void) {
        Shell.runAsync("/usr/bin/shortcuts", ["run", name], timeout: 120) { code, _ in done(code == 0) }
    }

    /// as 3 notas mais recentes do app Notas (o macOS pede permissão na primeira vez)
    static func recentNotes() -> (notes: [String], error: String?) {
        let script = """
        tell application "Notes"
          set r to {}
          set c to count of notes
          if c > 3 then set c to 3
          repeat with i from 1 to c
            set end of r to name of note i
          end repeat
          set AppleScript's text item delimiters to linefeed
          return r as text
        end tell
        """
        let r = Shell.run("/usr/bin/osascript", ["-e", script], timeout: 15)
        if r.0 != 0 { return ([], "Libere em Ajustes do Sistema > Privacidade > Automação > Claudinho > Notas") }
        return (r.1.split(separator: "\n").map(String.init).filter { !$0.isEmpty }, nil)
    }
}
