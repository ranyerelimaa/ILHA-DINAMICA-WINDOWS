import AppKit
import SwiftUI

// O "cérebro" do Claudinho: estado da ilha, avisos, lembretes, pomodoro, pausas, bom dia, eventos do Claude...

struct Flash: Identifiable, Equatable {
    let id = UUID()
    var app = "Claudinho"
    var title: String
    var sub = ""
    var kind = "info"          // info, ok, warn, alert, work
    var secs: Double = 6
    var sticky = false
    var urgent = false
    var action = ""
    var mood = "happy"
    var claudinho = true
    var at = Date()
    var shownAt: Date? = nil
    var hint = ""
    static func == (a: Flash, b: Flash) -> Bool { a.id == b.id }
}

enum IslandMode { case compact, expanded, notif }

final class Brain: ObservableObject {
    let cfg = Config()
    let state = AppState()
    let usageSvc = UsageService()
    let sys = SysInfo()
    lazy var feeds = Feeds(cfg: cfg)
    let agenda = SystemAgenda()
    private let events = EventsReader()

    // ---- o que a ilha mostra ----
    /// contador de 0,1 s; NÃO é @Published (redesenhar a ilha inteira 10x por segundo travava o Mac).
    /// Só as animações pequenas (o Claudinho, a bolinha piscando) observam o `ticker`.
    var tick = 0
    let ticker = Ticker()
    /// muda uma vez por segundo: atualiza relógios, contagens e o "Trabalhando..."
    @Published var clock = 0
    @Published var mode: IslandMode = .compact
    @Published var flash: Flash?
    @Published var unread: [Flash] = []
    @Published var five: Int?
    @Published var week: Int?
    @Published var fiveReset: Date?
    @Published var weekReset: Date?
    @Published var usageNote = ""
    @Published var cpu = 0
    @Published var ram = 0
    @Published var security = SecurityStatus()
    @Published var skin = ""
    @Published var hoverPhrase = ""
    @Published var shake: CGFloat = 0
    @Published var nowPlaying: NowPlaying?
    @Published var battery: SysInfo.Battery?
    @Published var heaviest: String?
    @Published var widgetsVersion = 0
    @Published var customOutputs: [String: String] = [:]
    @Published var editing = false
    @Published var tray: [URL] = []
    @Published var shortcuts: [String] = []
    @Published var notes: [String] = []
    @Published var notesError: String?
    @Published var runningShortcut: String?
    private var lastMacApps = Date.distantPast
    private var overSince: Date?
    private var clickOpened = false
    private var customNext: [String: Date] = [:]
    @Published var notch = NotchGeometry.current()

    var mood: String { moodFor(five) }
    var working: [String: Date] = [:] { didSet { objectWillChange.send() } }
    var job = false
    var pomo: (phase: String, until: Date) = ("off", .distantPast)
    var inputOpener: ((String) -> Void)?
    var onUsageChanged: (() -> Void)?

    private var flashQueue: [Flash] = []
    private var hover = false
    private var hoverUntil = Date.distantPast
    private var pinUntil = Date.distantPast
    private var suppressHover = false
    private var expShownAt: Date?
    private var prevFive: Int?
    private var lastStopAlert = Date.distantPast
    private var nextHealth: [String: Date] = [:]
    private var nextMorningCheck = Date().addingTimeInterval(12)
    private var startedAt = Date()
    private var lastSecLevel = "ok"
    private var checkupRunning = false
    var secSummaryHigh = 0
    private var alertStart = Date.distantPast
    private var lastKnock = Date.distantPast
    private var rotSlot = -1
    private var rotText: (String, Color)?

    init() {
        NotchGeometry.preference = cfg.string("ilha_tela", "automatica")
        notch = NotchGeometry.current()
        let n = Date()
        nextHealth = ["agua": n.addingTimeInterval(Double(cfg.int("agua_min")) * 60),
                      "alongar": n.addingTimeInterval(Double(cfg.int("alongar_min")) * 60),
                      "vista": n.addingTimeInterval(Double(cfg.int("vista_min")) * 60)]
        usageSvc.onUpdate = { [weak self] u, err in self?.showUsage(u, err) }
        if let u = usageSvc.current { showUsage(u, nil, initial: true) }
        updateSkin()
        loadTray()
    }

    func start() {
        if usageSvc.cacheIsFresh, let u = usageSvc.current { showUsage(u, nil, initial: true) } else { usageSvc.refresh() }
        repeatEvery( 0.1) { [weak self] in self?.step() }
        Music.listen { [weak self] np in
            guard let self else { return }
            // capa que chegou atrasada de uma faixa que já passou: ignora
            if let np, !np.artwork.isEmpty, self.nowPlaying?.title != np.title { return }
            if self.nowPlaying != np { self.nowPlaying = np }
        }
        repeatEvery( 120) { [weak self] in self?.usageSvc.refresh() }
        repeatEvery( 1) { [weak self] in self?.everySecond() }
        repeatEvery( 30) { [weak self] in self?.everyHalfMinute() }
        readSecurity()
        repeatEvery( 60) { [weak self] in self?.readSecurity() }
        _ = sys.cpu()
    }

    // ================= Relógios =================
    private func step() {
        tick &+= 1
        if needsAnimation { ticker.t = tick }
        // alerta urgente: a ilha treme e bate na tela (toc-toc-toc)
        if let f = flash, f.urgent {
            let every: Double = Date().timeIntervalSince(alertStart) < 30 ? 5 : 15
            if Date().timeIntervalSince(lastKnock) >= every { knock() }
            let e = Date().timeIntervalSince(lastKnock)
            shake = e < 0.8 ? CGFloat(Int.random(in: -4...4)) : 0
        } else if shake != 0 { shake = 0 }
        updateMode()
    }

    /// só anima quando tem algo animado na tela (o Claudinho ou um aviso piscando)
    private var needsAnimation: Bool {
        if flash != nil { return true }
        if cfg.showCharacter && (mode == .expanded || cfg.string("ilha_compacta_esquerda", "personagem") == "personagem") { return true }
        // ilha fechada automática: onda da música, pontinhos do "trabalhando", sininho do "esperando"
        if autoLeft && mode == .compact {
            if nowPlaying?.playing == true { return true }
            if ["trabalhando", "esperando"].contains(claudeState) { return true }
        }
        return false
    }

    private var lastMusicRead = Date.distantPast
    private(set) var musicError: String?
    // estado do Claude Code para a ilha fechada
    @Published var waitingSince: Date?
    @Published var lastStopAt: Date?
    /// ilha fechada com o Claude parado: qual informação está aparecendo (clima, data, compromisso...)
    @Published var idleSlide = 0
    var idleSlideFixed = false   // só nas fotos do CI
    /// o app Claude (chat, Cowork) está gerando uma resposta? (estimado pelo uso de CPU do app)
    @Published var appWorking = false
    var demoAppWorking = false   // só nas fotos do CI
    var demoMusic = false        // só nas fotos do CI
    private var appBusy = 0, appQuiet = 0, appWorkStart: Date?, appReading = false, lastAppRead = Date.distantPast

    /// "esperando" (pediu algo), "trabalhando", "pronto" (respondeu há pouco) ou "parado"
    var claudeState: String {
        if let w = waitingSince, Date().timeIntervalSince(w) < 1800 { return "esperando" }
        if !working.isEmpty || appWorking { return "trabalhando" }
        if let s = lastStopAt, Date().timeIntervalSince(s) < 300 { return "pronto" }
        return "parado"
    }

    /// compromisso que começa em até 15 min (ou começou há até 5)
    var upcomingEvent: AgendaItem? {
        let now = Date()
        return agenda.events.first { e in
            guard !e.allDay, let st = e.start else { return false }
            let d = st.timeIntervalSince(now)
            return d <= 15 * 60 && d >= -5 * 60
        }
    }

    /// a ilha fechada está no modo automático (Claude / música / compromisso)?
    var autoLeft: Bool {
        let c = cfg.string("ilha_compacta_esquerda", "personagem")
        return c == "auto" || (c == "personagem" && !cfg.showCharacter)
    }

    private var musicReading = false
    private var lastHoverUsage = Date.distantPast
    private var lastHoverLog = Date.distantPast
    private var hoverOpens = 0

    private func everySecond() {
        checkReminders(); checkPomodoro(); checkEvents(); runCustomWidgets()
        // redesenha só 1x por segundo com a ilha aberta (ou trabalhando); fechada, 1x por minuto basta
        let sec = Calendar.current.component(.second, from: Date())
        if mode != .compact || !working.isEmpty || sec == 0 { clock &+= 1 }
        // ilha fechada: alterna as atividades (ou as informações, com o Claude parado) a cada 6 s
        if !idleSlideFixed && autoLeft && mode == .compact
            && Int(Date().timeIntervalSince1970) % 6 == 0 { idleSlide &+= 1 }
        checkClaudeApp()
        let musicEvery: Double = mode == .expanded ? 2 : 5
        let wantMusic = (mode == .expanded && cfg.widgets.contains(.musica)) || autoLeft
        if wantMusic && !demoMusic && !musicReading && Date().timeIntervalSince(lastMusicRead) >= musicEvery {
            lastMusicRead = Date(); musicReading = true
            DispatchQueue.global(qos: .utility).async {
                let res = Music.read()
                DispatchQueue.main.async {
                    self.musicReading = false
                    switch res {
                    case .ok(let np):
                        if self.nowPlaying != np { self.nowPlaying = np }
                        if self.musicError != nil { self.musicError = nil; Log.write("Música: leitura voltou a funcionar") }
                    case .failed(let e):
                        // bloqueado (ex.: permissão de Automação): fica com o que os avisos do app mandaram
                        if self.musicError != e { self.musicError = e; Log.write("Música: não deu para perguntar ao app (\(e)). Usando os avisos do app.") }
                    }
                }
            }
        }
    }

    /// O app Claude (chat, projetos, Cowork) não avisa ninguém quando está respondendo.
    /// Estimativa: enquanto ele gera texto, os processos do app usam bastante CPU por vários segundos seguidos.
    private func checkClaudeApp() {
        if demoAppWorking { return }
        if !cfg.bool("detectar_app_claude") { if appWorking { appWorking = false }; return }
        guard !appReading, Date().timeIntervalSince(lastAppRead) >= 2 else { return }
        lastAppRead = Date(); appReading = true
        DispatchQueue.global(qos: .utility).async {
            let cpu = SysInfo.claudeAppCPU()
            DispatchQueue.main.async {
                self.appReading = false
                guard let cpu else { if self.appWorking { self.appWorking = false }; self.appBusy = 0; return }
                if cpu >= 18 { self.appBusy += 1; self.appQuiet = 0 } else { self.appQuiet += 1; self.appBusy = 0 }
                if !self.appWorking && self.appBusy >= 2 {
                    self.appWorking = true; self.appWorkStart = Date(); Log.write("App Claude respondendo (CPU \(Int(cpu))%)")
                } else if self.appWorking && self.appQuiet >= 3 {
                    self.appWorking = false
                    if let st = self.appWorkStart, Date().timeIntervalSince(st) >= 8 { self.lastStopAt = Date() }
                    Log.write("App Claude terminou")
                }
            }
        }
    }

    private func everyHalfMinute() {
        checkHealth(); checkMorning(); updateKeepAwake(); checkDailyCheckup()
        feeds.tick()
        let bat = sys.battery(); if bat != battery { battery = bat }
        let c = sys.cpu(), r = sys.ram()
        if c != cpu { cpu = c }; if r != ram { ram = r }
        DispatchQueue.global(qos: .utility).async {
            let h = SysInfo.heaviestProcess()
            DispatchQueue.main.async { self.heaviest = h }
        }
        refreshAgenda()
    }

    /// widgets seus do tipo "comando": roda enquanto a ilha está aberta (ou se ainda não tem resultado)
    private func runCustomWidgets() {
        let on = Set(cfg.widgetIds)
        for w in cfg.customWidgets where w.tipo == "comando" && on.contains(w.id) {
            guard mode == .expanded || customOutputs[w.id] == nil else { continue }
            if let n = customNext[w.id], Date() < n { continue }
            customNext[w.id] = Date().addingTimeInterval(Double(w.intervalo))
            let id = w.id
            Shell.runAsync("/bin/zsh", ["-lc", w.valor], timeout: 20) { code, out in
                let txt = out.split(separator: "\n").prefix(3).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                self.customOutputs[id] = txt.isEmpty ? (code == 0 ? "(sem saída)" : "(o comando falhou: código \(code))") : txt
            }
        }
    }

    /// depois de mudar os widgets: refaz tudo
    func widgetsChanged() {
        customNext = [:]; customOutputs = [:]
        refreshMacApps(force: true)
        refreshAgenda(); objectWillChange.send()
    }

    func refreshAgenda() {
        let w = cfg.widgets
        agenda.refresh(calendar: w.contains(.calendario) || autoLeft, reminders: w.contains(.lembretes))
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.widgetsVersion += 1 }
    }

    // ================= Modo da ilha (compacta, aberta, aviso) =================
    /// chamado pela janela a cada movimento: a seta está em cima da ilha?
    func setPointerOver(_ over: Bool) {
        if !over { suppressHover = false; overSince = nil; clickOpened = false } else if overSince == nil { overSince = Date() }
        let delay = Double(cfg.int("ilha_atraso_abrir_ms")) / 1000
        let clickMode = cfg.bool("ilha_abrir_com_clique")
        let wantOpen = over && (clickMode ? clickOpened : Date().timeIntervalSince(overSince ?? Date()) >= delay)
        // aviso aberto + seta por cima = encolhe e guarda como "não lida"
        if over, let f = flash, !f.sticky, let s = f.shownAt, Date().timeIntervalSince(s) > 0.7 {
            unread.append(f); if unread.count > 20 { unread.removeFirst() }
            flash = nil; suppressHover = true; hover = false; hoverUntil = .distantPast
            showNextFlash()
        }
        if wantOpen && !suppressHover {
            if !hover {
                if Date().timeIntervalSince(lastHoverLog) > 3 { lastHoverLog = Date(); hoverOpens += 1; Log.write("Ilha aberta pela seta (\(hoverOpens)ª vez)") }
                hover = true; hoverPhrase = Phrases.hover(name: myName(), weather: feeds.weather, mood: mood, skin: skin, working: !working.isEmpty); refreshAgenda()
                if Date().timeIntervalSince(lastSecRead) > 10 { readSecurity() }
                if Date().timeIntervalSince(lastHoverUsage) > 45 { lastHoverUsage = Date(); usageSvc.refresh() }
                refreshMacApps()
            }
        } else if hover && !over {
            hover = false; hoverUntil = Date().addingTimeInterval(Double(cfg.int("ilha_tempo_fechar_ms")) / 1000)
        }
        updateMode()
    }

    /// fecha o aviso aberto (botão × ou clique)
    func dismissFlash() {
        flash = nil; showNextFlash(); updateMode()
    }

    /// recolhe a ilha na hora (menu "Recolher a ilha")
    func collapse() {
        editing = false
        flash = nil; flashQueue.removeAll(); pinUntil = .distantPast; hoverUntil = .distantPast; hover = false; suppressHover = true
        updateMode()
    }

    func pin(_ secs: Double) { pinUntil = Date().addingTimeInterval(secs); updateMode() }

    private func updateMode() {
        let now = Date()
        if let f = flash, !f.sticky, let s = f.shownAt, now.timeIntervalSince(s) > f.secs { flash = nil; showNextFlash() }
        if flash == nil && !flashQueue.isEmpty { showNextFlash() }
        var m: IslandMode = .compact
        if flash != nil { m = .notif }
        else if editing || hover || now < hoverUntil || now < pinUntil { m = .expanded }
        // não lidas: viu a lista na ilha aberta por 1,5 s = lidas
        if m == .expanded && !unread.isEmpty { if expShownAt == nil { expShownAt = now } }
        else if let e = expShownAt {
            if now.timeIntervalSince(e) >= 1.5 { unread.removeAll() }
            expShownAt = nil
        }
        if m != mode { withAnimation(.spring(response: 0.38, dampingFraction: 0.78)) { mode = m } }
    }

    // ================= Avisos =================
    /// Mostra um aviso na ilha (ela cresce até caber o texto).
    func say(_ text: String, mood: String = "happy", kind: String = "info", secs: Double = 6, sticky: Bool = false,
             urgent: Bool = false, action: String = "", title: String? = nil, hint: String = "", front: Bool = false) {
        var f = Flash(title: title ?? text, sub: title == nil ? "" : text, kind: kind, sticky: sticky || urgent, urgent: urgent,
                      action: action, mood: mood, claudinho: true, hint: hint)
        let len = Double(f.title.count + f.sub.count)
        f.secs = max(secs, min(25, len / 14))
        enqueue(f, front: front || urgent)
    }

    func islandFlash(_ title: String, _ sub: String = "", kind: String = "info", secs: Double = 6, sticky: Bool = false, action: String = "", mood: String = "happy", app: String = "Claudinho") {
        var f = Flash(app: app, title: title, sub: sub.isEmpty && !action.isEmpty ? "Clique para abrir." : sub, kind: kind, sticky: sticky, action: action, mood: mood)
        f.secs = max(secs, min(20, Double(title.count + sub.count) / 14))
        enqueue(f, front: false)
    }

    private func enqueue(_ f: Flash, front: Bool) {
        if front { flashQueue.insert(f, at: 0) } else { flashQueue.append(f) }
        if flashQueue.count > 8 { flashQueue.removeLast() }
        if let cur = flash, front, !cur.urgent, !cur.sticky { flash = nil }
        if flash == nil { showNextFlash() }
    }

    private func showNextFlash() {
        guard flash == nil, !flashQueue.isEmpty else { return }
        var f = flashQueue.removeFirst()
        f.shownAt = Date()
        if f.urgent { alertStart = Date(); lastKnock = .distantPast }
        withAnimation(.spring(response: 0.38, dampingFraction: 0.78)) { flash = f; mode = .notif }
    }

    private func knock() {
        lastKnock = Date()
        guard cfg.bool("ilha_som_alerta") else { return }
        for i in 0..<3 {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 0.18) { NSSound(named: "Tink")?.play() }
        }
    }

    /// clique na ilha
    func clickIsland(option: Bool) {
        if editing { return }
        if let f = flash {
            flash = nil
            if option, f.action.hasPrefix("rem-done:") { snoozeReminder(String(f.action.dropFirst(9))) }
            else if f.action == "copy" { copyToClipboard(f.sub.isEmpty ? f.title : f.sub); say("Copiei esse texto!", secs: 2) }
            else if !f.action.isEmpty { runAction(f.action) }
            showNextFlash(); updateMode()
            return
        }
        if mode == .compact && cfg.bool("ilha_abrir_com_clique") { clickOpened = true; setPointerOver(true); return }
        runAction("open-claude")
    }

    // ================= Editar a ilha (como um "workspace") =================
    func startEditing() { Log.write("Edição da ilha: começou"); editing = true; updateMode(); Log.write("Edição da ilha: modo \(mode)") }
    func stopEditing() { Log.write("Edição da ilha: terminou"); editing = false; pinUntil = .distantPast; updateMode() }

    func removeWidget(_ id: String) { cfg.setWidgetIds(cfg.widgetIds.filter { $0 != id }); widgetsChanged() }
    func addWidget(_ id: String) { var l = cfg.widgetIds; if !l.contains(id) { l.append(id) }; cfg.setWidgetIds(l); widgetsChanged() }
    func moveWidget(_ id: String, _ d: Int) {
        var l = cfg.widgetIds
        guard let i = l.firstIndex(of: id), i + d >= 0, i + d < l.count else { return }
        l.swapAt(i, i + d); cfg.setWidgetIds(l); widgetsChanged()
    }
    /// solta um widget em cima de outro (arrastar dentro da ilha)
    func dropWidget(_ id: String, before target: String) {
        var l = cfg.widgetIds
        guard id != target, let from = l.firstIndex(of: id) else { return }
        l.remove(at: from)
        let to = l.firstIndex(of: target) ?? l.count
        l.insert(id, at: to); cfg.setWidgetIds(l); widgetsChanged()
    }

    // ================= Atalhos e Notas (widgets equivalentes aos do Mac) =================
    func refreshMacApps(force: Bool = false) {
        let w = cfg.widgets
        guard w.contains(.atalhos) || w.contains(.notas) else { return }
        if !force && Date().timeIntervalSince(lastMacApps) < 120 { return }
        lastMacApps = Date()
        let wantS = w.contains(.atalhos), wantN = w.contains(.notas)
        DispatchQueue.global(qos: .utility).async {
            let sc = wantS ? MacApps.shortcuts() : []
            let nt: (notes: [String], error: String?) = wantN ? MacApps.recentNotes() : (notes: [], error: nil)
            DispatchQueue.main.async {
                if sc != self.shortcuts { self.shortcuts = sc }
                if nt.notes != self.notes { self.notes = nt.notes }
                self.notesError = nt.error
            }
        }
    }

    /// atalhos que aparecem no widget: os escolhidos em "atalhos_widget" ou os 6 primeiros
    var shownShortcuts: [String] {
        let chosen = cfg.stringList("atalhos_widget")
        return chosen.isEmpty ? Array(shortcuts.prefix(6)) : chosen
    }

    func runShortcut(_ name: String) {
        runningShortcut = name
        MacApps.runShortcut(name) { ok in
            self.runningShortcut = nil
            if !ok { self.say("Não consegui rodar o atalho \"\(name)\".", mood: "surprise", secs: 5) }
        }
    }

    // ================= Bandeja de arquivos =================
    func loadTray() {
        tray = cfg.stringList("bandeja").map { URL(fileURLWithPath: $0) }.filter { FileManager.default.fileExists(atPath: $0.path) }
    }
    func addToTray(_ urls: [URL]) {
        for u in urls where !tray.contains(u) { tray.append(u) }
        if tray.count > 24 { tray.removeFirst(tray.count - 24) }
        cfg.set("bandeja", tray.map { $0.path })
        pin(3)
    }
    func removeFromTray(_ u: URL) { tray.removeAll { $0 == u }; cfg.set("bandeja", tray.map { $0.path }) }
    func clearTray() { tray = []; cfg.set("bandeja", [String]()) }

    /// arquivo solto na ilha: vai para a bandeja (se ela estiver ligada) ou o Claude resume
    func dropped(_ urls: [URL]) {
        if cfg.widgetIds.contains(HoverWidget.bandeja.rawValue) { addToTray(urls) }
        else if let u = urls.first { summarizeFile(u) }
    }

    func runAction(_ act: String) {
        switch act {
        case "open-claude": openClaude()
        case "report": openReport()
        case "usage": NSWorkspace.shared.open(URL(string: "https://claude.ai/settings/usage")!)
        case "security": NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security")!)
        case "update": NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Software-Update-Settings.extension")!)
        case "pomodoro-start": startPomodoro()
        default:
            if act.hasPrefix("rem-done:") { completeReminder(String(act.dropFirst(9))) }
        }
    }

    func openClaude() {
        if let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.anthropic.claudefordesktop") {
            NSWorkspace.shared.openApplication(at: u, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.open(URL(string: "https://claude.ai")!)
        }
    }

    // ================= Uso do plano =================
    private func showUsage(_ u: UsageInfo?, _ err: String?, initial: Bool = false) {
        if let u = u {
            five = u.five; week = u.week; fiveReset = u.fiveReset; weekReset = u.weekReset
            let mins = Int(Date().timeIntervalSince(u.savedAt) / 60)
            usageNote = err == nil ? "" : (err!.hasPrefix("Renovando") ? "renovando o login" : "dados de há \(mins) min")
        } else {
            five = nil; week = nil
            usageNote = err == "NOLOGIN" ? "Faça /login no Claude Code" : (err ?? "")
        }
        onUsageChanged?()
        // Claudinho comenta quando o uso muda de faixa
        guard let f = five else { return }
        let prev = prevFive; prevFive = f
        guard let p = prev, err == nil, !initial else { return }
        let r = formatReset(fiveReset)
        if p < 95 && f >= 95 { islandFlash("Tô exausto... limite de 5h em \(f)%", "Renova \(r).", kind: "alert", secs: 10, action: "usage", mood: "tired") }
        else if p < 85 && f >= 85 { islandFlash("Uaaah, tô ficando cansado: \(f)% do limite de 5h", "Renova \(r).", kind: "warn", secs: 8, action: "usage", mood: "yawn") }
        else if p < 70 && f >= 70 { islandFlash("Começando a dar sono... \(f)% do limite de 5h", "Renova \(r).", kind: "warn", secs: 6, action: "usage", mood: "yawn") }
        else if p < 50 && f >= 50 { islandFlash("Já usamos metade do limite de 5h", "Renova \(r).", secs: 6, action: "usage", mood: "think") }
        else if p >= 20 && f <= 5 { islandFlash("O limite de 5h renovou!", "Pode usar à vontade.", kind: "ok", secs: 6, mood: "dance") }
    }

    // ================= Segurança =================
    private var lastSecRead = Date.distantPast
    private func readSecurity() {
        lastSecRead = Date()
        DispatchQueue.global(qos: .utility).async {
            let s = SecurityStatus.read()
            DispatchQueue.main.async {
                if s.text != self.security.text { Log.write("Segurança: \(s.text) (firewall: \(s.firewallRaw))") }
                self.security = s
                if s.level == "alert" && self.lastSecLevel != "alert" && ProcessInfo.processInfo.environment["CLAUDINHO_DEMO"] == nil {
                    self.islandFlash("Alerta de segurança", s.text, kind: "alert", sticky: true, action: "security", mood: "surprise")
                }
                self.lastSecLevel = s.level
            }
        }
    }

    var securityShown: (String, String) {
        var s = security.summary
        if s.0 == "ok" && secSummaryHigh > 0 { s = ("alert", "\(secSummaryHigh) alerta(s) no checkup") }
        return s
    }

    // ================= Texto da ilha compacta =================
    func statusText() -> (String, Color) {
        if !working.isEmpty { return ("Trabalhando" + String(repeating: ".", count: 1 + clock % 3), Theme.acc) }
        if !unread.isEmpty { return (unread.count == 1 ? "1 aviso não lido" : "\(unread.count) avisos não lidos", Theme.info) }
        if pomo.phase == "focus" { return ("Foco · faltam \(Int(ceil(pomo.until.timeIntervalSinceNow / 60))) min", Theme.info) }
        if let nx = state.reminders.min(by: { $0.quando < $1.quando }), nx.quando > Date(), nx.quando.timeIntervalSinceNow < 3600 {
            let f = DateFormatter(); f.dateFormat = "HH:mm"
            return ("Lembrete \(f.string(from: nx.quando))", Theme.warn)
        }
        let sec = securityShown
        if sec.0 == "alert" { return (sec.1, Theme.bad) }
        if ["tired", "exhausted"].contains(mood) { return ("Claudinho cansado...", Theme.muted) }
        return idleRotation()
    }

    /// quando está tudo tranquilo, alterna a cada 3 minutos: clima, dica, notícia, uso do Mac, hora
    private func idleRotation() -> (String, Color) {
        let slot = Int(Date().timeIntervalSince(Calendar.current.startOfDay(for: Date())) / 180)
        if slot != rotSlot || rotText == nil {
            rotSlot = slot
            var kinds = ["clima", "dica", "noticia", "pc", "dica", "hora", "noticia", "pc"]
            if security.level == "warn" { kinds.insert("aviso", at: 0) }
            var k = kinds[slot % kinds.count]
            if k == "clima" && feeds.weather == nil { k = "hora" }
            if k == "noticia" && feeds.news.isEmpty { k = "dica" }
            switch k {
            case "aviso": rotText = (security.text, Theme.warn)
            case "clima": rotText = ("\(feeds.weather!.temp)°C · \(feeds.weather!.cond.lowercased())", Theme.info)
            case "hora":
                let f = DateFormatter(); f.locale = ptBR; f.dateFormat = "HH:mm · EEE, d 'de' MMM"
                rotText = (f.string(from: Date()), Theme.text)
            case "noticia": rotText = (feeds.nextNewsItem() ?? "", Color(white: 0.9))
            case "pc": rotText = (pcInfoText(), Theme.pc)
            default: rotText = ("Dica: " + Phrases.pick(Phrases.devTips), Theme.warn)
            }
        }
        return rotText!
    }

    private var pcIdx = 0
    private func pcInfoText() -> String {
        var opts = ["cpu", "pesado", "disco", "ligado"]
        if battery != nil { opts.append("bateria") }
        let k = opts[pcIdx % opts.count]; pcIdx += 1
        switch k {
        case "pesado": if let h = heaviest { return "Mais pesado agora: \(h)" }
        case "disco": if let d = security.diskFreeGB { return String(format: "Disco: %.0f GB livres", d) }
        case "ligado": return "Mac ligado há \(sys.uptimeText())"
        case "bateria": if let b = battery { return "Bateria \(b.percent)%" + (b.charging ? " · carregando" : "") }
        default: break
        }
        return "CPU \(cpu)% · memória \(ram)%"
    }

    // ================= Eventos do Claude (hooks) =================
    private func checkEvents() {
        let evs = events.readNew()
        var lastStop: [String: Any]?, lastNote: [String: Any]?
        for ev in evs {
            let sid = (ev["sessao"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "sem-id"
            switch ev["tipo"] as? String {
            case "start": working[sid] = Date(); waitingSince = nil
            case "stop": lastStop = ev; working[sid] = nil; usageSvc.refresh(soon: true); lastStopAt = Date(); waitingSince = nil
            case "notification": lastNote = ev; waitingSince = Date()
            default: break
            }
        }
        for (k, v) in working where Date().timeIntervalSince(v) > 7200 { working[k] = nil }   // tarefa sem fim
        guard cfg.bool("avisar_tarefas_claude") else { return }
        if let n = lastNote, !claudeIsFrontmost() {
            var m = (n["msg"] as? String) ?? ""; if m.isEmpty { m = "está esperando sua resposta." }
            let f = Flash(app: "Claude Code", title: "O Claude precisa de você", sub: m, kind: "warn", sticky: true, urgent: true,
                          action: "open-claude", mood: "surprise")
            enqueue(f, front: true)
        } else if let s = lastStop, Date().timeIntervalSince(lastStopAlert) > 10 {
            lastStopAlert = Date()
            var fonte = "Claude Code"
            if let p = s["pasta"] as? String, !p.isEmpty, !p.hasPrefix("scratch-") { fonte += " · \(p)" }
            var sub = (s["msg"] as? String) ?? ""; if sub.isEmpty { sub = "Clique para ver o resultado." }
            var f = Flash(app: fonte, title: Phrases.pick(Phrases.done), sub: sub, kind: "ok", action: "open-claude", mood: "dance")
            f.secs = min(25, max(7, Double(sub.count) / 12))
            enqueue(f, front: false)
        }
    }

    private func claudeIsFrontmost() -> Bool {
        let b = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
        return b == "com.anthropic.claudefordesktop"
    }

    private func updateKeepAwake() { sys.keepAwake(!working.isEmpty || job || checkupRunning) }

    // ================= Lembretes =================
    func addReminder(_ r: Reminder) {
        state.reminders.append(r); state.save()
        if r.persistente {
            let cal = Calendar.current
            let q = (r.inicio.timeIntervalSince(cal.startOfDay(for: r.inicio)) < 60 && r.inicio > cal.startOfDay(for: Date()).addingTimeInterval(86399))
                ? ("A partir " + ReminderParser.formatWhen(r.inicio)).replacingOccurrences(of: "A partir no dia", with: "A partir do dia") : "A partir de agora"
            say("Combinado! \(q), sempre que você ligar o Mac (e a cada 2 horas) eu te lembro: \(r.texto). Até você me dizer que já fez!", secs: 10)
        } else {
            say("Combinado! \(ReminderParser.formatWhen(r.quando)) eu te lembro: \(r.texto)", secs: 6)
        }
    }

    func showReminders() {
        let list = state.reminders.sorted { $0.quando < $1.quando }
        if list.isEmpty { say("Nenhum lembrete marcado. Me peça: 'me lembra em 20 min de ...'", mood: "think", secs: 6); return }
        let txt = list.prefix(8).map { $0.persistente ? "• \(ReminderParser.formatWhen($0.inicio)) (até você confirmar): \($0.texto)" : "• \(ReminderParser.formatWhen($0.quando)): \($0.texto)" }.joined(separator: "\n")
        say(txt, mood: "think", sticky: true, title: "Seus lembretes")
    }

    func clearReminders() { state.reminders.removeAll(); state.save(); say("Apaguei todos os lembretes.", secs: 4) }

    func completeReminder(_ id: String) {
        guard let i = state.reminders.firstIndex(where: { $0.id == id }) else { return }
        let r = state.reminders.remove(at: i); state.save()
        say("Boa! Marquei como feito: \(r.texto)", mood: "dance", kind: "ok", secs: 5)
    }

    func snoozeReminder(_ id: String) {
        guard let i = state.reminders.firstIndex(where: { $0.id == id }) else { return }
        state.reminders[i].quando = Date().addingTimeInterval(7200); state.save()
        say("Beleza, te lembro de novo daqui a 2 horas.", secs: 4)
    }

    func completeByText(_ t: String) -> Bool {
        let pers = state.reminders.filter { $0.persistente }
        if pers.isEmpty { return false }
        let words = t.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count > 3 && !rxTest("^(fiz|terminei|conclu|feito|pronto|essas|esses|minhas|meus)", $0) }
        var hit = pers.filter { r in words.contains { r.texto.lowercased().contains($0) } }
        if hit.isEmpty && pers.count == 1 { hit = pers }
        if hit.isEmpty { return false }
        let ids = Set(hit.map { $0.id })
        state.reminders.removeAll { ids.contains($0.id) }; state.save()
        say("Boa! Marquei como feito: \(hit.map { $0.texto }.joined(separator: "; ")). Não te lembro mais.", mood: "dance", kind: "ok", secs: 6)
        return true
    }

    private func checkReminders() {
        let now = Date()
        let due = state.reminders.filter { $0.quando <= now }
        if due.isEmpty { return }
        for r in due {
            if r.persistente {
                if let i = state.reminders.firstIndex(where: { $0.id == r.id }) { state.reminders[i].quando = now.addingTimeInterval(7200) }
                say(r.texto, mood: "surprise", kind: "warn", urgent: true, action: "rem-done:\(r.id)", title: "Lembrete", hint: "clique: já fiz! · ⌥ clique: depois")
                continue
            }
            state.reminders.removeAll { $0.id == r.id }
            let late = now.timeIntervalSince(r.quando) > 120
            say(r.texto, mood: "surprise", kind: "warn", urgent: true, title: late ? "Lembrete (era \(ReminderParser.formatWhen(r.quando)))" : "Lembrete", hint: "clique para fechar")
        }
        state.save()
    }

    // ================= Pomodoro =================
    func startPomodoro() {
        let m = cfg.int("pomodoro_foco_min")
        pomo = ("focus", Date().addingTimeInterval(Double(m) * 60))
        say("Modo foco: \(m) minutos! Vou ficar quietinho.", secs: 5)
    }
    func stopPomodoro() {
        if pomo.phase == "off" { return }
        pomo = ("off", .distantPast); say("Foco encerrado. Bom trabalho!", secs: 4)
    }
    private func checkPomodoro() {
        let now = Date()
        if pomo.phase == "focus" && now >= pomo.until {
            let b = cfg.int("pomodoro_pausa_min")
            pomo = ("break", now.addingTimeInterval(Double(b) * 60))
            say("Fim do foco! Pausa de \(b) min: levanta, estica e bebe água.", mood: "dance", kind: "ok", secs: 20)
        } else if pomo.phase == "break" && now >= pomo.until {
            pomo = ("ready", .distantFuture)
            say("A pausa acabou! Clique aqui para mais \(cfg.int("pomodoro_foco_min")) min de foco.", kind: "warn", urgent: true, action: "pomodoro-start", hint: "clique para começar")
        }
    }

    // ================= Pausas saudáveis =================
    private func checkHealth() {
        guard cfg.bool("pausas_saudaveis"), pomo.phase != "focus" else { return }
        let now = Date()
        if SysInfo.idleSeconds() > 300 {
            for (k, v) in nextHealth where v < now.addingTimeInterval(300) { nextHealth[k] = now.addingTimeInterval(300) }
            return
        }
        for k in ["agua", "alongar", "vista"] {
            guard let due = nextHealth[k], now >= due else { continue }
            nextHealth[k] = now.addingTimeInterval(Double(max(5, cfg.int("\(k)_min"))) * 60)
            switch k {
            case "agua": say("Hora de beber um copo de água!", secs: 12)
            case "alongar": say("Levanta um pouquinho! Alonga as costas, os ombros e o pescoço.", mood: "dance", secs: 15)
            default: say("Descansa a vista: olhe para algo bem longe por 20 segundos.", mood: "think", secs: 12)
            }
            for (o, v) in nextHealth where o != k && v < now.addingTimeInterval(300) { nextHealth[o] = now.addingTimeInterval(300) }
            break
        }
    }

    // ================= Bom dia =================
    func updateSkin() { let s = Calendar2.activeSkin(cfg); if s != skin { skin = s } }

    private func checkMorning() {
        guard Date() >= nextMorningCheck else { return }
        nextMorningCheck = Date().addingTimeInterval(60)
        updateSkin()
        let today = todayString()
        if state.lastMorning == today || Calendar.current.component(.hour, from: Date()) < 5 { return }
        state.lastMorning = today; state.save()
        let cp = cfg.string("cidade_clima").addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ""
        var r = URLRequest(url: URL(string: "https://wttr.in/\(cp)?format=%25C,+%25t&lang=pt&m")!, timeoutInterval: 10)
        r.setValue("curl/8.0", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: r) { d, _, _ in
            var w = d.flatMap { String(data: $0, encoding: .utf8) }?.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces) ?? ""
            if rxTest("(?i)unknown|sorry|error|<", w) || w.count > 80 { w = "" }
            DispatchQueue.main.async { self.sayMorning(w) }
        }.resume()
    }

    private func sayMorning(_ w: String) {
        let now = Date(); let h = Calendar.current.component(.hour, from: now)
        let greet = h < 12 ? "Bom dia" : (h < 18 ? "Boa tarde" : "Boa noite")
        let f = DateFormatter(); f.locale = ptBR; f.dateFormat = "EEEE, d 'de' MMMM"
        var msg = Calendar2.specialGreeting(now, greet) ?? "\(greet)! Hoje é \(f.string(from: now))."
        if !w.isEmpty { msg += " Lá fora: \(w)." }
        let todays = state.reminders.filter { Calendar.current.isDateInToday($0.quando) }.sorted { $0.quando < $1.quando }
        if let first = todays.first {
            let hf = DateFormatter(); hf.dateFormat = "HH:mm"
            msg += " Você tem \(todays.count) lembrete(s) hoje; o próximo é às \(hf.string(from: first.quando)): \(first.texto)."
        } else { msg += " Nenhum lembrete para hoje." }
        msg += " Bom trabalho!"
        say(msg, secs: 20)
        for n in Calendar2.birthdayNotices(cfg, now) { say(n.0, mood: n.1, kind: "ok", sticky: true) }
    }

    func myName() -> String? { Calendar2.birthdays(cfg).first { $0.relacao == "voce" }?.nome }

    // ================= Checkup =================
    private func checkDailyCheckup() {
        guard cfg.bool("checkup_diario"), state.lastCheckup != todayString(), Date().timeIntervalSince(startedAt) > 600, !job else { return }
        startCheckup(manual: false)
    }

    func startCheckup(manual: Bool) {
        if checkupRunning { say("Já estou cuidando disso, um instante!", secs: 3); return }
        checkupRunning = true
        state.lastCheckup = todayString(); state.save()
        if manual { say("Vou dar uma olhada no Mac. Pode continuar usando, faço isso devagarzinho.", mood: "think", secs: 5) }
        DispatchQueue.global(qos: .background).async {
            let r = Checkup.run()
            DispatchQueue.main.async {
                self.checkupRunning = false
                self.secSummaryHigh = r.high
                let first = r.issues.first?.title ?? ""
                if r.high > 0 {
                    self.say("Achei \(r.high) coisa(s) que precisam da sua atenção! \(first).", mood: "surprise", kind: "alert", urgent: true, action: "report", title: "Checkup do Mac", hint: "clique para ver o relatório")
                } else if r.medium > 0 {
                    self.say("Tudo seguro, mas tenho \(r.medium + r.info) aviso(s). \(first).", mood: "think", secs: 15, action: "report", title: "Checkup do Mac")
                } else if r.info > 0 {
                    self.say("Tudo seguro! Tenho \(r.info) dica(s) para o Mac ficar melhor. \(first).", secs: 12, action: "report", title: "Checkup do Mac")
                } else {
                    self.say("Tudo certo! Firewall, Gatekeeper e proteção do sistema em ordem.", kind: "ok", secs: 10, action: "report", title: "Checkup do Mac")
                }
            }
        }
    }

    func startCleanup() {
        say("Limpando arquivos temporários antigos (só os de mais de 2 dias)...", mood: "think", secs: 4)
        DispatchQueue.global(qos: .background).async {
            let (n, mb) = Checkup.cleanTemp()
            DispatchQueue.main.async { self.say("Pronto! Apaguei \(n) arquivos temporários e liberei \(mb) MB.", mood: "dance", kind: "ok", secs: 8) }
        }
    }

    func openReport() {
        if FileManager.default.fileExists(atPath: Paths.report.path) { NSWorkspace.shared.open(Paths.report) }
        else { say("Ainda não tenho relatório. Quer que eu faça um checkup agora? Está no meu menu.", mood: "think", secs: 6) }
    }

    // ================= Conversa =================
    func handleInput(_ t: String) {
        if rxTest("(?i)^\\s*(ajuste|ajustar|ajusta|configure|configura|mude|muda|altere|altera)\\s*[:\\-,]", t) {
            say("No Mac eu ainda não sei me ajustar sozinho. Abra o config.json pelo menu Configurações.", mood: "think", secs: 8); return
        }
        if rxTest("(?i)^\\s*(j[aá]\\s+)?(fiz|terminei|conclu[ií]|finalizei|feito|pronto)\\b", t) && completeByText(t) { return }
        if rxTest("(?i)^(parar|pare|encerrar|terminar)\\s+(o\\s+)?(foco|pomodoro)", t) { stopPomodoro(); return }
        if rxTest("(?i)^(foco|pomodoro|modo foco)\\b", t) { startPomodoro(); return }
        if rxTest("(?i)^(meus\\s+|ver\\s+)?lembretes\\??$", t) { showReminders(); return }
        if rxTest("(?i)(lembr|avis[ae]|lembrete|timer|alarme|desperta)", t) {
            if let r = ReminderParser.parse(t) { addReminder(r); return }
            if rxTest("(?i)^(claudinho\\W*)?(me\\s+)?(lembr|avis|lembrete|timer|alarme|desperta)", t) {
                say("Não entendi o horário. Tente: 'me lembra em 20 min de ...' ou 'me lembra às 15:30 de ...'.", mood: "think", secs: 8); return
            }
        }
        askClaude(t)
    }

    private func cleanAnswer(_ t: String) -> String {
        var s = t.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "__", with: "").replacingOccurrences(of: "`", with: "")
        s = rxReplace(s, "(?m)^\\s*#+\\s*", "")
        s = rxReplace(s, "(?m)^\\s*[\\*•]\\s+", "- ")
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func claudeJob(_ prompt: String, args: [String] = [], thinking: String, done: @escaping (String) -> Void) {
        if job { say("Calma, ainda estou pensando na outra coisa!", mood: "think", secs: 4); return }
        job = true
        say(thinking, mood: "think", secs: 2.5)
        var model = cfg.string("modelo", "haiku"); if model.isEmpty { model = "haiku" }
        Shell.claude(["-p", "--model", model] + args, input: prompt) { code, out in
            self.job = false
            let text = self.cleanAnswer(out)
            if code != 0 || text.isEmpty {
                Log.write("Claude falhou: exit=\(code) \(out.prefix(300))")
                let msg = rxTest("(?i)login|credit|auth", out) ? "O Claude pediu login de novo. Rode \"claude\" no Terminal e use /login."
                    : (code == 127 ? "Não achei o Claude Code neste Mac. Instale com: npm i -g @anthropic-ai/claude-code" : "Não consegui falar com o Claude agora. Tenta de novo daqui a pouco?")
                self.say(msg, mood: "surprise", kind: "alert", secs: 8); return
            }
            done(text)
        }
    }

    func askClaude(_ q: String) {
        let prompt = "Você é o Claudinho, um assistente pessoal pequeno e simpático que mora na tela do usuário. Responda em português do Brasil, de forma curta e direta (no máximo 5 frases), em texto simples, sem markdown, sem listas com símbolos e sem emojis.\n\nPergunta: \(q)"
        claudeJob(prompt, thinking: "Hmm, deixa eu pensar...") { a in
            self.say(a, sticky: true, action: "copy", title: "Claudinho", hint: "clique para copiar e fechar")
        }
    }

    static let clipInstr = [
        "resumir": "Resuma o texto abaixo em português do Brasil, em poucas frases. Responda só com o resumo, sem comentários e sem markdown.",
        "traduzir": "Traduza o texto abaixo. Se estiver em português, traduza para inglês; se estiver em outro idioma, traduza para português do Brasil. Responda só com a tradução.",
        "corrigir": "Corrija ortografia, gramática e pontuação do texto abaixo, mantendo o sentido, o idioma e o tom. Responda só com o texto corrigido.",
        "formal": "Reescreva o texto abaixo em tom formal e profissional, no mesmo idioma. Responda só com o texto reescrito.",
        "explicar": "Explique de forma simples, em português do Brasil, o que o texto abaixo quer dizer, em até 5 frases, sem markdown.",
    ]
    static let clipSay = ["resumir": "Resumindo...", "traduzir": "Traduzindo...", "corrigir": "Corrigindo...", "formal": "Deixando formal...", "explicar": "Lendo com atenção..."]

    func clipAction(_ kind: String) {
        guard var t = NSPasteboard.general.string(forType: .string), !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            say("Copie um texto primeiro (⌘C) e me chame de novo.", mood: "think", secs: 5); return
        }
        if t.count > 12000 { t = String(t.prefix(12000)) }
        claudeJob("\(Brain.clipInstr[kind]!)\n\n---\n\(t)", thinking: Brain.clipSay[kind]!) { a in
            if kind == "explicar" { self.say(a, mood: "think", sticky: true, action: "copy", title: "Explicando", hint: "clique para copiar e fechar") }
            else {
                self.copyToClipboard(a)
                self.say(a, mood: "love", kind: "ok", sticky: true, title: "Pronto! Já está na área de transferência (⌘V)", hint: "clique para fechar")
            }
        }
    }

    func summarizeFile(_ url: URL) {
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue { say("Isso é uma pasta! Me solta um arquivo.", mood: "think", secs: 4); return }
        let name = url.lastPathComponent
        let prompt = "Leia o arquivo \"\(url.path)\" e faça um resumo em português do Brasil, em até 6 frases, em texto simples (sem markdown e sem emojis). Comece direto pelo resumo."
        claudeJob(prompt, args: ["--allowedTools", "Read", "--add-dir", url.deletingLastPathComponent().path], thinking: "Deixa eu ler '\(name)'...") { a in
            self.say(a, sticky: true, action: "copy", title: "Resumo de '\(name)'", hint: "clique para copiar e fechar")
        }
    }

    func runRoutine(_ pedido: String, _ nome: String) {
        copyToClipboard(pedido); openClaude()
        say("Abri o Claude e copiei o pedido '\(nome)'. É só colar (⌘V) e enviar!", secs: 8)
    }

    func copyToClipboard(_ s: String) {
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(s, forType: .string)
    }
}

enum Theme {
    static let island = Color(red: 6 / 255, green: 6 / 255, blue: 8 / 255)
    static let text = Color(red: 245 / 255, green: 245 / 255, blue: 247 / 255)
    static let muted = Color(red: 150 / 255, green: 150 / 255, blue: 160 / 255)
    static let track = Color.white.opacity(0.22)
    static let chip = Color.white.opacity(0.13)
    static let ok = Color(red: 52 / 255, green: 199 / 255, blue: 89 / 255)
    static let warn = Color(red: 1, green: 204 / 255, blue: 0)
    static let hot = Color(red: 1, green: 149 / 255, blue: 0)
    static let bad = Color(red: 1, green: 69 / 255, blue: 58 / 255)
    static let acc = Color(red: 217 / 255, green: 119 / 255, blue: 87 / 255)
    static let info = Color(red: 100 / 255, green: 170 / 255, blue: 1)
    static let pc = Color(red: 120 / 255, green: 220 / 255, blue: 190 / 255)

    static func usage(_ p: Int?) -> Color {
        guard let p = p else { return muted }
        if p >= 95 { return bad }; if p >= 80 { return hot }; if p >= 50 { return warn }; return ok
    }
    static func kind(_ k: String) -> Color {
        switch k { case "ok": return ok; case "warn": return hot; case "alert": return bad; case "work": return acc; default: return info }
    }
    static func level(_ l: String) -> Color { l == "alert" ? bad : (l == "warn" ? warn : ok) }
}

/// Medidas do notch da tela (Macs sem notch: height = 0).
struct NotchGeometry: Equatable {
    var width: CGFloat = 0
    var height: CGFloat = 0
    var menuBar: CGFloat = 24
    var screenFrame: CGRect = .zero
    var hasNotch: Bool { height > 0 && width > 0 }

    /// "automatica" = a tela com notch (ou a principal); "principal" = a tela com a barra de menus
    static var preference = "automatica"
    static func screen() -> NSScreen? {
        if preference == "principal" { return NSScreen.screens.first }
        return NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main ?? NSScreen.screens.first
    }

    static func current() -> NotchGeometry {
        guard let s = screen() else { return NotchGeometry() }
        var g = NotchGeometry()
        g.screenFrame = s.frame
        g.menuBar = max(24, s.frame.maxY - s.visibleFrame.maxY)
        if let fake = ProcessInfo.processInfo.environment["CLAUDINHO_NOTCH"], let x = fake.firstIndex(of: "x"),
           let w = Double(fake[..<x]), let h = Double(fake[fake.index(after: x)...]) {
            g.width = w; g.height = h; return g   // simula um notch (testes)
        }
        if s.safeAreaInsets.top > 0, let l = s.auxiliaryTopLeftArea, let r = s.auxiliaryTopRightArea {
            g.height = s.safeAreaInsets.top
            g.width = s.frame.width - l.width - r.width
        }
        return g
    }
}

/// relógio das animações (só as views pequenas observam)
final class Ticker: ObservableObject { @Published var t = 0 }
