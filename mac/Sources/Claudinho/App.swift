import AppKit
import ServiceManagement

// App de barra de menus: contador de uso + menu do Claudinho (o mesmo menu do clique direito na ilha).

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let brain = Brain()
    var statusItem: NSStatusItem!
    let menu = NSMenu()
    var island: IslandController!
    var input: InputController!
    var hotkey: Hotkey?
    lazy var settings = SettingsController(brain: brain)

    func applicationDidFinishLaunching(_ n: Notification) {
        Log.write("Iniciado (versão \(Diag.buildStamp))")
        // lado esquerdo automático (Claude, música, compromisso) para quem esconde o personagem
        if !UserDefaults.standard.bool(forKey: "esquerdaAuto") {
            UserDefaults.standard.set(true, forKey: "esquerdaAuto")
            if !brain.cfg.showCharacter && ["relogio", "nada", "bateria"].contains(brain.cfg.string("ilha_compacta_esquerda", "personagem")) {
                brain.cfg.set("ilha_compacta_esquerda", "auto")
            }
        }
        // a hora no notch saiu do padrão (pedido do usuário): quem tinha "relogio" passa para "nada" uma vez
        if !UserDefaults.standard.bool(forKey: "semHoraNoNotch") {
            UserDefaults.standard.set(true, forKey: "semHoraNoNotch")
            if brain.cfg.string("ilha_compacta_esquerda", "personagem") == "relogio" { brain.cfg.set("ilha_compacta_esquerda", "nada") }
        }
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.imagePosition = .imageLeading
        menu.delegate = self
        statusItem.menu = menu
        input = InputController(brain: brain)
        island = IslandController(brain: brain, menu: menu) { [weak self] in self?.openInput() }
        island.setVisible(brain.cfg.bool("ilha_dinamica"))
        brain.onUsageChanged = { [weak self] in self?.updateStatusItem() }
        brain.inputOpener = { [weak self] p in self?.openInput(p) }
        hotkey = Hotkey { [weak self] in self?.openInput() }
        NotificationCenter.default.addObserver(forName: .claudinhoAppearanceChanged, object: nil, queue: .main) { [weak self] _ in self?.appearanceChanged() }
        NotificationCenter.default.addObserver(forName: .claudinhoShowMenu, object: nil, queue: .main) { [weak self] _ in
            guard let self = self else { return }
            self.buildMenu()
            self.menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        }
        NotificationCenter.default.addObserver(forName: .claudinhoOpenSettings, object: nil, queue: .main) { [weak self] _ in
            self?.brain.collapse()   // a ilha aberta não pode ficar por cima da janela de Ajustes
            self?.settings.show(.widgets)
        }
        updateStatusItem()
        brain.start()
        Watchdog.shared.start()
        if Watchdog.shared.checkLastCrash() != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                self?.brain.say("Da última vez o app fechou sozinho. Já guardei o motivo: menu > Diagnóstico > Copiar diagnóstico, e me mande.",
                                mood: "surprise", kind: "warn", secs: 12, title: "Eu caí da última vez")
            }
        }
        Hook.repairIfMoved()
        repeatEvery( 60) { [weak self] in self?.updateStatusItem() }
        // demonstração (usada no CI para tirar fotos da ilha)
        if let demo = ProcessInfo.processInfo.environment["CLAUDINHO_DEMO"] {
            UserDefaults.standard.set(true, forKey: "boasVindas")
            if let w = ProcessInfo.processInfo.environment["CLAUDINHO_WIDGETS"] {
                brain.cfg.setWidgetIds(w.split(separator: ",").map(String.init))
            } else {
                brain.cfg.setWidgetIds(HoverWidget.allCases.map { $0.rawValue } + brain.cfg.customWidgets.map { $0.id })
            }
            if ProcessInfo.processInfo.environment["CLAUDINHO_SEM_PERSONAGEM"] != nil {
                brain.cfg.set("mostrar_personagem", false); brain.cfg.set("ilha_compacta_esquerda", "auto")
            }
            if let e = ProcessInfo.processInfo.environment["CLAUDINHO_ESTILO"] {
                brain.cfg.set("ilha_estilo", e); brain.cfg.set("ilha_layout", "lista")
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                guard let b = self?.brain else { return }
                let env = ProcessInfo.processInfo.environment
                if let c = env["CLAUDINHO_CLIMA"] {
                    let p = c.split(separator: "|")
                    b.feeds.weather = Weather(cond: p.count > 1 ? String(p[1]) : "Ensolarado", temp: Int(p[0]) ?? 28)
                }
                if env["CLAUDINHO_TESTE_TRAVA"] != nil {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { Log.write("Teste: travando a thread principal por 8 s"); Thread.sleep(forTimeInterval: 8) }
                }
                if env["CLAUDINHO_MUSICA"] != nil {
                    b.demoMusic = true; b.nowPlaying = NowPlaying(app: "Spotify", title: "Demonstração", artist: "Claudinho", playing: true)
                }
                if env["CLAUDINHO_APP_TRABALHANDO"] != nil { b.demoAppWorking = true; b.appWorking = true }
                if let sl = env["CLAUDINHO_SLIDE"], let n = Int(sl) { b.idleSlideFixed = true; b.idleSlide = n }
                switch demo {
                case "expanded": b.pin(9999)
                case "editing": b.startEditing()
                case "settings": self?.settings.show(.widgets)
                case "settings-comportamento": self?.settings.show(.comportamento)
                case "notif": b.say("Corrigi o bug do login e rodei os testes: 42 passaram. Também deixei um comentário explicando a mudança no arquivo auth.ts.",
                                    mood: "dance", kind: "ok", sticky: true, title: "Pronto, chefe! O Claude terminou.")
                default: break
                }
            }
        }
        if !UserDefaults.standard.bool(forKey: "boasVindas") {
            UserDefaults.standard.set(true, forKey: "boasVindas")
            brain.say("Oi! Eu sou o Claudinho e agora moro no seu Mac. Passe a seta em cima de mim para ver os detalhes, dois cliques para conversar, ou ⌃⌥C. No menu da barra, ligue os avisos do Claude Code.",
                      mood: "dance", kind: "ok", secs: 20, title: "Olá!", hint: "passe a seta ou clique para fechar")
        }
    }

    func openInput(_ prefill: String = "") { input.open(prefill) }

    /// algo mudou nos Ajustes: tela, tamanho, tela cheia, ícone da barra
    func appearanceChanged() {
        let cfg = brain.cfg
        NotchGeometry.preference = cfg.string("ilha_tela", "automatica")
        let g = NotchGeometry.current()
        if g != brain.notch { brain.notch = g }
        island.place()
        island.applySpaces()
        island.setVisible(cfg.bool("ilha_dinamica"))
        updateStatusItem()
    }

    func updateStatusItem() {
        // ícone na barra pode ser escondido; a engrenagem da ilha (e o clique direito nela) abrem o menu.
        // Se a ilha também estiver desligada, o ícone volta (senão não teria como abrir nada).
        statusItem.isVisible = brain.cfg.bool("mostrar_icone_barra") || !brain.cfg.bool("ilha_dinamica")
        guard let b = statusItem.button else { return }
        if brain.cfg.showCharacter {
            let img = Mascot.image(moodFor(brain.five) == "exhausted" || moodFor(brain.five) == "tired" ? "yawn" : "happy", 0, skin: brain.skin)
            img.size = NSSize(width: 18, height: 18)
            b.image = img
        } else {
            // sem o personagem: uma estrelinha cor de terracota dentro de um anel que enche com o uso de 5h
            b.image = Self.sparkIcon(five: brain.five)
        }
        let t = brain.five.map { " \($0)%" } ?? " ?"
        var attrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)]
        if let f = brain.five, f >= 70 { attrs[.foregroundColor] = f >= 90 ? NSColor.systemRed : NSColor.systemOrange }
        b.attributedTitle = brain.cfg.bool("contador_na_barra") ? NSAttributedString(string: t, attributes: attrs) : NSAttributedString(string: "")
        var tip = brain.five.map { "Claude 5h: \($0)% (renova \(formatReset(brain.fiveReset)))" } ?? "Claude: \(brain.usageNote)"
        if let w = brain.week { tip += "\nSemana: \(w)% (renova \(formatReset(brain.weekReset)))" }
        if !brain.usageNote.isEmpty && brain.five != nil { tip += "\n\(brain.usageNote)" }
        b.toolTip = tip
    }

    // ================= Menu =================
    func menuNeedsUpdate(_ menu: NSMenu) { buildMenu() }

    private func item(_ title: String, _ menu: NSMenu, checked: Bool = false, key: String = "", _ act: @escaping () -> Void) {
        let it = ClosureMenuItem(title: title, action: act, key: key)
        it.state = checked ? .on : .off
        menu.addItem(it)
    }
    private func sub(_ title: String, _ menu: NSMenu) -> NSMenu {
        let it = NSMenuItem(title: title, action: nil, keyEquivalent: ""); let m = NSMenu(); it.submenu = m; menu.addItem(it); return m
    }

    func buildMenu() {
        menu.removeAllItems()
        let b = brain, cfg = brain.cfg
        let head = NSMenuItem(title: b.five.map { "Claude 5h: \($0)% · semana: \(b.week.map { "\($0)%" } ?? "--")" } ?? "Claude: \(b.usageNote.isEmpty ? "carregando..." : b.usageNote)", action: nil, keyEquivalent: "")
        head.isEnabled = false; menu.addItem(head)
        if !b.usageNote.isEmpty && b.five != nil {
            let n = NSMenuItem(title: "   " + b.usageNote, action: nil, keyEquivalent: ""); n.isEnabled = false; menu.addItem(n)
        }
        menu.addItem(.separator())
        item("Falar com o Claudinho...   (⌃⌥C)", menu) { [weak self] in self?.openInput() }
        item("Abrir o Claude", menu) { b.openClaude() }
        item("Testar alerta (exemplo)", menu) {
            b.say("Isto é um teste de alerta! É assim que eu te chamo quando o Claude precisa de você ou um lembrete vence.", mood: "surprise", kind: "warn", urgent: true, hint: "clique para fechar")
        }
        menu.addItem(.separator())
        let clip = sub("Texto copiado", menu)
        for (k, t) in [("resumir", "Resumir"), ("traduzir", "Traduzir (PT ↔ EN)"), ("corrigir", "Corrigir"), ("formal", "Deixar formal"), ("explicar", "Explicar")] {
            item(t, clip) { b.clipAction(k) }
        }
        let rot = sub("Rotinas", menu)
        for r in cfg.dictList("rotinas") {
            let nome = (r["nome"] as? String) ?? "", pedido = (r["pedido"] as? String) ?? ""
            if !nome.isEmpty { item(nome, rot) { b.runRoutine(pedido, nome) } }
        }
        rot.addItem(.separator())
        item("Editar rotinas...", rot) { Self.openConfig() }
        let rem = sub("Lembretes", menu)
        item("Novo lembrete...", rem) { [weak self] in self?.openInput("me lembra em 10 min de ") }
        item("Ver lembretes", rem) { b.showReminders() }
        item("Apagar todos", rem) { b.clearReminders() }
        let focusOn = b.pomo.phase == "focus" || b.pomo.phase == "break"
        let pomoTitle = b.pomo.phase == "focus" ? "Parar foco (faltam \(Int(ceil(b.pomo.until.timeIntervalSinceNow / 60))) min)" : (b.pomo.phase == "break" ? "Parar foco (em pausa)" : "Iniciar foco (\(cfg.int("pomodoro_foco_min")) min)")
        item(pomoTitle, menu) { if focusOn { b.stopPomodoro() } else { b.startPomodoro() } }
        menu.addItem(.separator())

        // ---- ilha: personagem e widgets ----
        item("Ajustes do notchbad...", menu, key: ",") { [weak self] in self?.settings.show() }
        if b.editing { item("Terminar a edição dos widgets", menu) { b.stopEditing() } }
        else { item("Editar widgets na ilha", menu) { b.startEditing() } }
        item("Galeria de widgets...", menu) { [weak self] in self?.settings.show(.widgets) }
        item("Mostrar o Claudinho", menu, checked: cfg.showCharacter) { [weak self] in
            cfg.toggle("mostrar_personagem"); b.objectWillChange.send(); self?.updateStatusItem()
        }
        let isl = sub("Ilha dinâmica", menu)
        item("Mostrar a ilha no topo da tela", isl, checked: cfg.bool("ilha_dinamica")) { [weak self] in
            cfg.toggle("ilha_dinamica"); self?.island.setVisible(cfg.bool("ilha_dinamica")); self?.updateStatusItem()
        }
        item("Texto embaixo do notch (status, dicas, notícias)", isl, checked: cfg.bool("ilha_texto_compacto")) { cfg.toggle("ilha_texto_compacto"); b.objectWillChange.send() }
        item("Notícias locais na rotação", isl, checked: cfg.bool("ilha_noticias")) { cfg.toggle("ilha_noticias"); b.feeds.resetNews() }
        item("Esconder em apps de tela cheia", isl, checked: cfg.bool("nao_perturbe_tela_cheia")) { [weak self] in cfg.toggle("nao_perturbe_tela_cheia"); self?.island.applySpaces() }
        isl.addItem(.separator())
        let hdr = NSMenuItem(title: "Ao passar a seta, mostrar:", action: nil, keyEquivalent: ""); hdr.isEnabled = false; isl.addItem(hdr)
        let on = cfg.widgetIds
        let all = HoverWidget.allCases.map { ($0.rawValue, $0.title) } + cfg.customWidgets.map { ($0.id, $0.nome) }
        for (id, title) in all {
            item("   " + title, isl, checked: on.contains(id)) {
                var list = cfg.widgetIds
                if let i = list.firstIndex(of: id) { list.remove(at: i) } else { list.append(id) }
                cfg.setWidgetIds(list); b.widgetsChanged()
            }
        }
        item("Restaurar widgets padrão", isl) { cfg.setWidgets(HoverWidget.defaults); b.widgetsChanged() }
        item("Ver a ilha aberta por 8 segundos", isl) { b.pin(8) }
        item("Recolher a ilha agora", isl) { b.collapse() }

        menu.addItem(.separator())
        item("Pausas saudáveis (água, alongar, vista)", menu, checked: cfg.bool("pausas_saudaveis")) { cfg.toggle("pausas_saudaveis") }
        item("Avisar quando o Claude terminar", menu, checked: cfg.bool("avisar_tarefas_claude")) { cfg.toggle("avisar_tarefas_claude") }
        item("Ligar avisos do Claude Code (hooks)", menu) { b.say(Hook.install(), kind: "ok", secs: 8) }
        let sec = sub("Segurança e manutenção", menu)
        item("Fazer checkup agora", sec) { b.startCheckup(manual: true) }
        item("Ver último relatório", sec) { b.openReport() }
        item("Limpar arquivos temporários", sec) { b.startCleanup() }
        item("Abrir Privacidade e Segurança", sec) { b.runAction("security") }
        sec.addItem(.separator())
        item("Checkup automático todo dia", sec, checked: cfg.bool("checkup_diario")) { cfg.toggle("checkup_diario") }
        let skin = sub("Skin", menu)
        let sel = cfg.string("skin", "auto")
        item("Automática (datas comemorativas)", skin, checked: sel == "auto" || sel.isEmpty) { [weak self] in self?.setSkin("auto") }
        skin.addItem(.separator())
        for (k, name) in Calendar2.skinNames { item(name, skin, checked: sel == k) { [weak self] in self?.setSkin(k) } }
        skin.addItem(.separator())
        item("Sem skin", skin, checked: sel == "nenhuma") { [weak self] in self?.setSkin("nenhuma") }
        let conf = sub("Configurações", menu)
        item("Abrir arquivo de configurações", conf) { Self.openConfig() }
        item("Recarregar configurações", conf) { [weak self] in cfg.load(); b.updateSkin(); self?.island.applySpaces(); b.say("Configurações recarregadas!", secs: 3) }
        item("Mostrar contador na barra de menus", conf, checked: cfg.bool("contador_na_barra")) { [weak self] in cfg.toggle("contador_na_barra"); self?.updateStatusItem() }
        item("Mostrar o ícone na barra de menus", conf, checked: cfg.bool("mostrar_icone_barra")) { [weak self] in
            cfg.toggle("mostrar_icone_barra"); self?.updateStatusItem()
            if !cfg.bool("mostrar_icone_barra") { b.say("Escondi o ícone. Para abrir o menu, passe a seta na ilha e clique na engrenagem (ou clique com o botão direito na ilha).", secs: 8) }
        }
        let login = SMAppService.mainApp.status == .enabled
        item("Abrir junto com o Mac", conf, checked: login) {
            do { if login { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() } }
            catch { b.say("Não consegui mudar isso: \(error.localizedDescription). Coloque o app na pasta Aplicativos e tente de novo.", mood: "surprise", secs: 8) }
        }
        item("Abrir pasta de dados", conf) { NSWorkspace.shared.open(Paths.dataDir) }
        menu.addItem(.separator())
        item("Atualizar uso agora", menu) { b.usageSvc.refresh(force: true) }
        item("Abrir página de uso", menu) { b.runAction("usage") }
        item("Diagnóstico (versão \(Diag.buildStamp))...", menu) { [weak self] in self?.settings.show(.sobre) }
        item("Sair", menu, key: "q") { NSApp.terminate(nil) }
    }

    private func setSkin(_ s: String) {
        brain.cfg.set("skin", s); brain.updateSkin(); updateStatusItem()
        let msg = s == "nenhuma" ? "Voltei ao normal!" : (s == "auto" ? "Agora eu troco de roupa sozinho nas datas comemorativas!" : (Calendar2.skinPhrases[s]?.randomElement() ?? "Gostou?"))
        brain.say(msg, mood: "love", secs: 4)
    }

    /// ícone da barra sem o personagem: estrela de 8 pontas + anel do limite de 5h (desenhado, fica nítido em qualquer tela)
    static func sparkIcon(five: Int?) -> NSImage {
        let img = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { r in
            let c = NSPoint(x: r.midX, y: r.midY)
            let pct = CGFloat(min(100, max(0, five ?? 0))) / 100
            let accent: NSColor = (five ?? 0) >= 90 ? .systemRed : ((five ?? 0) >= 70 ? .systemOrange
                                  : NSColor(srgbRed: 0.85, green: 0.47, blue: 0.34, alpha: 1))
            // anel: trilho clarinho + arco do uso
            let track = NSBezierPath(); track.appendArc(withCenter: c, radius: 7.6, startAngle: 0, endAngle: 360)
            track.lineWidth = 1.5; NSColor.labelColor.withAlphaComponent(0.28).setStroke(); track.stroke()
            if pct > 0 {
                let arc = NSBezierPath()
                arc.appendArc(withCenter: c, radius: 7.6, startAngle: 90, endAngle: 90 - 360 * pct, clockwise: true)
                arc.lineWidth = 1.7; arc.lineCapStyle = .round; accent.setStroke(); arc.stroke()
            }
            // estrela: 8 raios arredondados, alternando longos e curtos
            for i in 0..<8 {
                let a = CGFloat(i) * .pi / 4 + .pi / 2
                let len: CGFloat = i % 2 == 0 ? 4.6 : 3.2
                let ray = NSBezierPath()
                ray.move(to: NSPoint(x: c.x + cos(a) * 0.8, y: c.y + sin(a) * 0.8))
                ray.line(to: NSPoint(x: c.x + cos(a) * len, y: c.y + sin(a) * len))
                ray.lineWidth = i % 2 == 0 ? 1.7 : 1.4; ray.lineCapStyle = .round
                accent.setStroke(); ray.stroke()
            }
            return true
        }
        img.isTemplate = false
        img.accessibilityDescription = "notchbad"
        return img
    }

    static func openConfig() {
        NSWorkspace.shared.open([Paths.config], withApplicationAt: URL(fileURLWithPath: "/System/Applications/TextEdit.app"), configuration: NSWorkspace.OpenConfiguration())
    }

    func applicationWillTerminate(_ n: Notification) { brain.sys.keepAwake(false); Log.write("Encerrado") }
}

final class ClosureMenuItem: NSMenuItem {
    private let closure: () -> Void
    init(title: String, action: @escaping () -> Void, key: String = "") {
        closure = action
        super.init(title: title, action: #selector(run), keyEquivalent: key)
        target = self
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func run() { closure() }
}
