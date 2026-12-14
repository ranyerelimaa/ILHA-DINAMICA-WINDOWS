import AppKit

// Pastas, log, configuração (config.json) e estado (state.json).

enum Paths {
    static let home = FileManager.default.homeDirectoryForCurrentUser
    static let dataDir: URL = {
        let u = home.appendingPathComponent("Library/Application Support/Claudinho", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }()
    static func file(_ name: String) -> URL { dataDir.appendingPathComponent(name) }
    static let config = file("config.json")
    static let state = file("state.json")
    static let events = file("events.jsonl")
    static let cache = file("last-usage.json")
    static let log = file("log.txt")
    static let report = file("relatorio-checkup.html")
    static let checkupMemory = file("checkup-memoria.json")
    static let claudeSettings = home.appendingPathComponent(".claude/settings.json")
    static let claudeCredsFile = home.appendingPathComponent(".claude/.credentials.json")
}

enum Log {
    private static var last = ""
    static func write(_ msg: String) {
        if msg == last { return }
        last = msg
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let line = "\(f.string(from: Date()))  \(msg)\n"
        let url = Paths.log
        if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path), let size = attrs[.size] as? Int, size > 200_000 {
            try? FileManager.default.removeItem(at: url)
        }
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close()
        } else {
            try? line.data(using: .utf8)?.write(to: url)
        }
    }
}

func writeJSON(_ obj: Any, to url: URL) {
    if let d = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) {
        try? d.write(to: url, options: .atomic)
    }
}
func readJSON(_ url: URL) -> Any? {
    guard let d = try? Data(contentsOf: url) else { return nil }
    return try? JSONSerialization.jsonObject(with: d)
}

/// Widgets que podem aparecer na ilha quando você passa a seta por cima.
enum HoverWidget: String, CaseIterable {
    case uso, sistema, calendario, lembretes, musica, atalhos, notas, bandeja, bateria, clima, relogios, pomodoro, noticias, naoLidas = "nao_lidas"

    var title: String {
        switch self {
        case .uso: return "Uso do Claude (5h e semanal)"
        case .sistema: return "Segurança, CPU e memória"
        case .calendario: return "Calendário (próximos eventos)"
        case .lembretes: return "Lembretes (app Lembretes + Claudinho)"
        case .musica: return "Música tocando (Música/Spotify)"
        case .bateria: return "Bateria"
        case .clima: return "Clima"
        case .relogios: return "Relógio mundial"
        case .pomodoro: return "Foco (pomodoro)"
        case .noticias: return "Notícias locais"
        case .naoLidas: return "Avisos não lidos"
        case .bandeja: return "Bandeja de arquivos"
        case .atalhos: return "Atalhos (app Atalhos do Mac)"
        case .notas: return "Notas recentes (app Notas)"
        }
    }

    var shortTitle: String {
        switch self {
        case .uso: return "Uso do Claude"; case .sistema: return "Sistema"; case .calendario: return "Calendário"
        case .lembretes: return "Lembretes"; case .musica: return "Música"; case .bateria: return "Bateria"; case .clima: return "Clima"
        case .relogios: return "Relógios"; case .pomodoro: return "Foco"; case .noticias: return "Notícias"; case .naoLidas: return "Não lidos"
        case .bandeja: return "Bandeja"; case .atalhos: return "Atalhos"; case .notas: return "Notas"
        }
    }

    var icon: String {
        switch self {
        case .uso: return "gauge.with.dots.needle.50percent"; case .sistema: return "cpu"; case .calendario: return "calendar"
        case .lembretes: return "checklist"; case .musica: return "music.note"; case .bateria: return "battery.75"; case .clima: return "cloud.sun.fill"
        case .relogios: return "globe"; case .pomodoro: return "timer"; case .noticias: return "newspaper"; case .naoLidas: return "bell.badge"
        case .bandeja: return "tray.full"; case .atalhos: return "square.stack.3d.up.fill"; case .notas: return "note.text"
        }
    }

    var desc: String {
        switch self {
        case .uso: return "Limite de 5h e semanal, com a hora que renova."
        case .sistema: return "Proteção do Mac, CPU e memória."
        case .calendario: return "Próximos eventos de hoje e amanhã."
        case .lembretes: return "Seus lembretes e os do app Lembretes."
        case .musica: return "O que toca no Música ou Spotify, com controles."
        case .bateria: return "Carga e se está carregando."
        case .clima: return "Temperatura e tempo agora."
        case .relogios: return "Horário de outras cidades."
        case .pomodoro: return "Foco e pausa com um clique."
        case .noticias: return "Manchetes da sua cidade."
        case .naoLidas: return "Avisos que você deixou para depois."
        case .bandeja: return "Arraste arquivos para a ilha e pegue depois."
        case .atalhos: return "Rode seus atalhos do app Atalhos com um clique."
        case .notas: return "As últimas notas do app Notas."
        }
    }

    /// widgets que ocupam a largura toda na grade
    var wide: Bool { [.uso, .sistema, .naoLidas, .bandeja, .noticias, .lembretes, .atalhos].contains(self) }
    static let defaults: [HoverWidget] = [.uso, .sistema, .calendario, .lembretes, .musica, .naoLidas]
}

final class Config {
    private(set) var dict: [String: Any] = [:]

    static let defaults: [String: Any] = [
        "modelo": "haiku",
        "skin": "auto",
        "cidade_clima": "",
        "pausas_saudaveis": true,
        "agua_min": 60, "alongar_min": 90, "vista_min": 30,
        "nao_perturbe_tela_cheia": true,
        "avisar_tarefas_claude": true,
        "pomodoro_foco_min": 25, "pomodoro_pausa_min": 5,
        "aniversarios": [Any](),
        "checkup_diario": true,
        "ilha_dinamica": true,
        "ilha_noticias": true,
        "ilha_texto_compacto": true,
        "mostrar_personagem": true,
        "ilha_layout": "grade",
        "ilha_estilo": "classico",
        "ilha_largura": 540,
        "ilha_atraso_abrir_ms": 0,
        "ilha_tempo_fechar_ms": 700,
        "ilha_abrir_com_clique": false,
        "ilha_tela": "automatica",
        "ilha_som_alerta": true,
        "bandeja": [String](),
        "atalhos_widget": [String](),
        "ilha_compacta_esquerda": "personagem",
        "detectar_app_claude": true,
        "widgets_personalizados": [
            ["nome": "IP do Mac na rede", "tipo": "comando", "valor": "ipconfig getifaddr en0 || ipconfig getifaddr en1", "intervalo_seg": 300],
        ],
        "ilha_widgets": HoverWidget.defaults.map { $0.rawValue },
        "relogios": [["nome": "Lisboa", "fuso": "Europe/Lisbon"], ["nome": "Nova York", "fuso": "America/New_York"]],
        "contador_na_barra": true,
        "mostrar_icone_barra": true,
        "rotinas": [
            ["nome": "Revisar meu código", "pedido": "Revise o código que eu alterei hoje e aponte possíveis bugs"],
            ["nome": "Planejar meu dia", "pedido": "Me ajude a organizar as tarefas de hoje por prioridade"],
            ["nome": "Resumo dos e-mails de hoje", "pedido": "Resuma os e-mails importantes que recebi hoje"],
        ],
    ]

    init() { load() }

    func load() {
        var d = (readJSON(Paths.config) as? [String: Any]) ?? [:]
        if d.isEmpty && FileManager.default.fileExists(atPath: Paths.config.path) {
            Log.write("config.json inválido, usando o padrão")
        }
        var changed = d.isEmpty
        for (k, v) in Config.defaults where d[k] == nil { d[k] = v; changed = true }
        dict = d
        if changed { save() }
    }
    func save() { writeJSON(dict, to: Paths.config) }

    func bool(_ k: String) -> Bool { (dict[k] as? Bool) ?? (Config.defaults[k] as? Bool) ?? false }
    func int(_ k: String) -> Int {
        if let i = dict[k] as? Int { return i }
        if let s = dict[k] as? String, let i = Int(s) { return i }
        return (Config.defaults[k] as? Int) ?? 0
    }
    func string(_ k: String, _ def: String = "") -> String { (dict[k] as? String) ?? def }
    func dictList(_ k: String) -> [[String: Any]] { (dict[k] as? [[String: Any]]) ?? [] }
    func stringList(_ k: String) -> [String] { (dict[k] as? [String]) ?? [] }
    func set(_ k: String, _ v: Any) { dict[k] = v; save() }
    func toggle(_ k: String) { set(k, !bool(k)) }

    /// widgets prontos ligados (para saber o que atualizar)
    var widgets: [HoverWidget] { stringList("ilha_widgets").compactMap { HoverWidget(rawValue: $0) } }
    func setWidgets(_ w: [HoverWidget]) { set("ilha_widgets", w.map { $0.rawValue }) }

    /// todos os widgets ligados, na ordem: prontos ("uso", "calendario"...) e os seus ("custom:Nome")
    var widgetIds: [String] {
        let customs = Set(customWidgets.map { "custom:" + $0.nome })
        return stringList("ilha_widgets").filter { HoverWidget(rawValue: $0) != nil || customs.contains($0) }
    }
    func setWidgetIds(_ ids: [String]) { set("ilha_widgets", ids) }

    var showCharacter: Bool { bool("mostrar_personagem") }

    var customWidgets: [CustomWidget] {
        dictList("widgets_personalizados").compactMap { d in
            guard let n = d["nome"] as? String, !n.isEmpty else { return nil }
            return CustomWidget(nome: n, tipo: (d["tipo"] as? String) ?? "texto", valor: (d["valor"] as? String) ?? "",
                                intervalo: max(5, (d["intervalo_seg"] as? Int) ?? 60))
        }
    }
    func setCustomWidgets(_ list: [CustomWidget]) {
        set("widgets_personalizados", list.map { ["nome": $0.nome, "tipo": $0.tipo, "valor": $0.valor, "intervalo_seg": $0.intervalo] as [String: Any] })
    }
}

/// Widget criado por você: "comando" (mostra a saída de um comando do Terminal), "link" (abre um site),
/// "app" (abre um app pelo nome) ou "texto" (um recado fixo).
struct CustomWidget: Equatable {
    var nome: String
    var tipo: String
    var valor: String
    var intervalo: Int
    var id: String { "custom:" + nome }
    static let tipos: [(String, String)] = [("comando", "Comando do Terminal"), ("link", "Link (site)"), ("app", "Abrir um app"), ("texto", "Texto fixo")]
}

struct Reminder {
    var id: String
    var quando: Date
    var inicio: Date
    var texto: String
    var persistente: Bool
}

final class AppState {
    var reminders: [Reminder] = []
    var lastMorning = ""
    var lastCheckup = ""

    private static let iso: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]; return f }()

    init() { load() }

    func load() {
        guard let s = readJSON(Paths.state) as? [String: Any] else { return }
        lastMorning = (s["ultimo_bom_dia"] as? String) ?? ""
        lastCheckup = (s["ultimo_checkup"] as? String) ?? ""
        for r in (s["lembretes"] as? [[String: Any]]) ?? [] {
            guard let qs = r["quando"] as? String, var q = AppState.iso.date(from: qs) else { continue }
            let ini = (r["inicio"] as? String).flatMap { AppState.iso.date(from: $0) } ?? q
            let pers = (r["persistente"] as? Bool) ?? false
            if pers && ini <= Date() { q = Date().addingTimeInterval(20) }   // Mac ligou de novo: lembra logo
            reminders.append(Reminder(id: (r["id"] as? String) ?? shortId(), quando: q, inicio: ini,
                                      texto: (r["texto"] as? String) ?? "", persistente: pers))
        }
    }

    func save() {
        let list = reminders.sorted { $0.quando < $1.quando }.map { r -> [String: Any] in
            ["id": r.id, "quando": AppState.iso.string(from: r.quando), "inicio": AppState.iso.string(from: r.inicio),
             "texto": r.texto, "persistente": r.persistente]
        }
        writeJSON(["ultimo_bom_dia": lastMorning, "ultimo_checkup": lastCheckup, "lembretes": list], to: Paths.state)
    }
}

func shortId() -> String { String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8)).lowercased() }

func todayString() -> String { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; return f.string(from: Date()) }

let ptBR = Locale(identifier: "pt_BR")

/// O que o app viu por último (aparece em Ajustes > Sobre > Diagnóstico, para achar problemas)
final class Diag {
    static let shared = Diag()
    var hoverCount = 0
    var lastHover: Date?
    var usageOk: Date?
    var usageError = ""
    var usageErrorAt: Date?
    var tokenExpires: Date?
    var lastHTTP = 0
    var renewResult = ""
    var credsSource = ""

    static var buildStamp: String {
        let v = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return v
    }

    func text(_ cfg: Config, _ brain: Brain) -> String {
        let f = DateFormatter(); f.dateFormat = "dd/MM HH:mm:ss"
        func d(_ x: Date?) -> String { x.map { f.string(from: $0) } ?? "nunca" }
        var l: [String] = []
        l.append("Versão: \(Diag.buildStamp)  ·  macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
        let g = brain.notch
        l.append("Tela: \(Int(g.screenFrame.width))x\(Int(g.screenFrame.height))  ·  notch: \(g.hasNotch ? "\(Int(g.width))x\(Int(g.height))" : "não")  ·  barra: \(Int(g.menuBar))  ·  telas: \(NSScreen.screens.count)")
        l.append("Ilha: modo \(brain.mode)  ·  abrir: \(cfg.bool("ilha_abrir_com_clique") ? "só ao clicar" : "ao passar a seta")  ·  atraso \(cfg.int("ilha_atraso_abrir_ms")) ms  ·  editando: \(brain.editing ? "sim" : "não")")
        l.append("Seta em cima da ilha: \(hoverCount) vezes  ·  última: \(d(lastHover))  ·  seta agora: \(Int(NSEvent.mouseLocation.x)),\(Int(NSEvent.mouseLocation.y))")
        l.append("Widgets: \(cfg.widgetIds.joined(separator: ", "))")
        l.append("Música: \(brain.nowPlaying.map { "\($0.app) · \($0.title) · \($0.playing ? "tocando" : "pausada")" } ?? "nada")  ·  erro: \(brain.musicError ?? "nenhum")")
        l.append("Claude: \(brain.claudeState)  ·  app Claude respondendo: \(brain.appWorking ? "sim" : "não")  ·  serviço: \(brain.feeds.claudeStatus?.text ?? "--")")
        l.append("Uso: 5h \(brain.five.map { "\($0)%" } ?? "--")  ·  semana \(brain.week.map { "\($0)%" } ?? "--")  ·  último ok: \(d(usageOk))")
        l.append("Uso, último erro: \(usageError.isEmpty ? "nenhum" : usageError) (\(d(usageErrorAt)))  ·  HTTP \(lastHTTP)")
        l.append("Login: \(credsSource.isEmpty ? "não lido" : credsSource)  ·  vence: \(d(tokenExpires))  ·  renovação: \(renewResult.isEmpty ? "nenhuma" : renewResult)")
        l.append("Segurança: \(brain.security.text)  ·  firewall: \(brain.security.firewallRaw.isEmpty ? "sem resposta" : brain.security.firewallRaw)")
        let w = Watchdog.shared
        if !w.hangSummary.isEmpty { l.append("— Último congelamento —\n" + w.hangSummary) }
        if !w.crashSummary.isEmpty { l.append("— Última queda —\n" + w.crashSummary) }
        if let log = try? String(contentsOf: Paths.log, encoding: .utf8) {
            l.append("— Log (fim) —\n" + log.split(separator: "\n").suffix(25).joined(separator: "\n"))
        }
        return l.joined(separator: "\n")
    }
}
