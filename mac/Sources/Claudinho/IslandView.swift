import SwiftUI
import UniformTypeIdentifiers

// Desenho da ilha dinâmica em SwiftUI: compacta (em volta do notch), aberta (widgets) e avisos.

/// Formato de notch: topo reto colado na borda da tela, cantinhos de cima curvados para fora e base arredondada.
struct NotchShape: Shape {
    var flare: CGFloat = 8
    var radius: CGFloat
    var animatableData: CGFloat { get { radius } set { radius = newValue } }

    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height, f = flare
        let r = min(radius, (h - 1) / 2, (w - 2 * f) / 2)
        var p = Path()
        p.move(to: CGPoint(x: 0, y: 0))
        p.addQuadCurve(to: CGPoint(x: f, y: f), control: CGPoint(x: f, y: 0))
        p.addLine(to: CGPoint(x: f, y: h - r))
        p.addQuadCurve(to: CGPoint(x: f + r, y: h), control: CGPoint(x: f, y: h))
        p.addLine(to: CGPoint(x: w - f - r, y: h))
        p.addQuadCurve(to: CGPoint(x: w - f, y: h - r), control: CGPoint(x: w - f, y: h))
        p.addLine(to: CGPoint(x: w - f, y: f))
        p.addQuadCurve(to: CGPoint(x: w, y: 0), control: CGPoint(x: w - f, y: 0))
        p.closeSubpath()
        return p
    }
}

struct PixelMascot: View {
    let mood: String
    let frame: Int
    let skin: String
    let size: CGFloat
    var body: some View {
        Image(nsImage: Mascot.image(mood, frame, skin: skin))
            .interpolation(.none).resizable().frame(width: size, height: size)
    }
}

struct Ring: View {
    let pct: Int?
    let color: Color
    let size: CGFloat
    let line: CGFloat
    var body: some View {
        ZStack {
            Circle().stroke(Theme.track, lineWidth: line)
            if let p = pct {
                Circle().trim(from: 0, to: CGFloat(max(2, min(100, p))) / 100)
                    .stroke(color, style: StrokeStyle(lineWidth: line, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
        }.frame(width: size, height: size)
    }
}

/// redesenha só o que está dentro (as animações), não a ilha inteira
struct Ticking<Content: View>: View {
    @ObservedObject var ticker: Ticker
    let content: (Int) -> Content
    init(ticker: Ticker, @ViewBuilder _ content: @escaping (Int) -> Content) { self.ticker = ticker; self.content = content }
    var body: some View { content(ticker.t) }
}

/// liga um modificador só quando a condição vale
extension View {
    @ViewBuilder func `if`<V: View>(_ cond: Bool, _ f: (Self) -> V) -> some View { if cond { f(self) } else { self } }
}

struct IslandContentSizeKey: PreferenceKey {
    static var defaultValue: CGSize = .zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) { let n = nextValue(); value = CGSize(width: max(value.width, n.width), height: max(value.height, n.height)) }
}

struct IslandSizeKey: PreferenceKey {
    static var defaultValue: CGSize = .zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) { value = nextValue() }
}

/// guarda o tamanho atual da ilha (para a janela saber onde a seta está)
final class IslandGeometry { var size = CGSize(width: 260, height: 32) }

struct IslandRoot: View {
    @ObservedObject var brain: Brain
    let geo: IslandGeometry
    let onDoubleClick: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            IslandBody(brain: brain)
                .background(GeometryReader { g in Color.clear.preference(key: IslandSizeKey.self, value: g.size) })
                .onPreferenceChange(IslandSizeKey.self) { geo.size = $0 }
                .offset(x: brain.shake)
                .contentShape(Rectangle())
                // clique na ilha só fechada ou com aviso: aberta, os cliques vão para os botões dos widgets
                .gesture(TapGesture(count: 2).onEnded { onDoubleClick() }
                    .exclusively(before: TapGesture().onEnded { brain.clickIsland(option: NSEvent.modifierFlags.contains(.option)) }),
                         including: brain.mode == .expanded ? .subviews : .all)
                .onDrop(of: [UTType.fileURL], isTargeted: nil) { providers in
                    let fileProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
                    guard !fileProviders.isEmpty else { return false }
                    let group = DispatchGroup()
                    final class Box { var urls: [URL] = [] }
                    let box = Box()
                    for p in fileProviders {
                        group.enter()
                        _ = p.loadObject(ofClass: URL.self) { url, _ in
                            DispatchQueue.main.async { if let url = url { box.urls.append(url) }; group.leave() }
                        }
                    }
                    group.notify(queue: .main) { if !box.urls.isEmpty { brain.dropped(box.urls) } }
                    return true
                }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

struct IslandBody: View {
    @ObservedObject var brain: Brain

    var notch: NotchGeometry { brain.notch }
    var topPad: CGFloat { notch.hasNotch ? notch.height + 4 : 10 }
    var icoMood: String { !brain.working.isEmpty ? "desk" : (["tired", "exhausted"].contains(brain.mood) ? "yawn" : "happy") }

    /// tamanho da "pílula" preta: segue o conteúdo com uma mola, como a Dynamic Island da Apple
    @State private var size: CGSize = .zero
    static let grow = Animation.spring(response: 0.5, dampingFraction: 0.74)    // abre com um leve quique
    static let shrink = Animation.spring(response: 0.38, dampingFraction: 0.9)  // fecha mais seco

    var body: some View {
        ZStack(alignment: .top) {
            islandBackground
                .frame(width: size.width, height: size.height)
            content
                .padding(.horizontal, 8)   // espaço das curvinhas do topo
                .fixedSize()
                .background(GeometryReader { g in Color.clear.preference(key: IslandContentSizeKey.self, value: g.size) })
        }
        // o conteúdo é revelado pela forma enquanto ela cresce (e escondido enquanto encolhe)
        .frame(width: size.width, height: size.height, alignment: .top)
        .clipShape(NotchShape(radius: radius))
        .onPreferenceChange(IslandContentSizeKey.self) { new in
            guard abs(new.width - size.width) > 0.5 || abs(new.height - size.height) > 0.5 else { return }
            if size == .zero { size = new; return }
            let growing = new.width * new.height > size.width * size.height
            withAnimation(growing ? Self.grow : Self.shrink) { size = new }
        }
        .animation(Self.grow, value: brain.mode)
    }

    static let reveal = AnyTransition.asymmetric(
        insertion: .opacity.combined(with: .scale(scale: 0.86, anchor: .top)).animation(.spring(response: 0.42, dampingFraction: 0.8).delay(0.08)),
        removal: .opacity.combined(with: .scale(scale: 0.9, anchor: .top)).animation(.easeIn(duration: 0.12)))

    var radius: CGFloat { brain.mode == .compact ? (notch.hasNotch ? 12 : 16) : 26 }

    /// estilo "clássico" (preto, some no notch) ou "vidro" (translúcido)
    @ViewBuilder var islandBackground: some View {
        let shape = NotchShape(radius: radius)
        if brain.cfg.string("ilha_estilo", "classico") == "vidro" && brain.mode != .compact {
            ZStack {
                shape.fill(.ultraThinMaterial)
                shape.fill(Color.black.opacity(0.45))
            }.environment(\.colorScheme, .dark)
        } else {
            shape.fill(Theme.island)
        }
    }

    @ViewBuilder var content: some View {
        switch brain.mode {
        // o conteúdo novo aparece um pouco depois da forma começar a crescer, saindo do notch
        case .compact: compact.transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.2).delay(0.12)),
                                                      removal: .opacity.animation(.easeIn(duration: 0.08))))
        case .expanded: expanded.transition(Self.reveal)
        case .notif: notif.transition(Self.reveal)
        }
    }

    // ---------- compacta ----------
    var pctText: some View {
        Text(brain.five.map { "\($0)%" } ?? "--").font(.system(size: 12, weight: .semibold)).foregroundColor(Theme.usage(brain.five))
    }

    @ViewBuilder var compact: some View {
        let st = brain.statusText()
        let showText = brain.cfg.bool("ilha_texto_compacto") || !notch.hasNotch
        if notch.hasNotch {
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    HStack(spacing: 6) {
                        leftWing(20)
                        if !brain.unread.isEmpty { unreadBadge }
                        Spacer(minLength: 0)
                    }.frame(width: 74)
                    Color.clear.frame(width: notch.width, height: 1)
                    HStack(spacing: 5) {
                        Spacer(minLength: 0)
                        Circle().fill(Theme.level(brain.securityShown.0)).frame(width: 6, height: 6)
                        pctText
                        Ring(pct: brain.five, color: Theme.usage(brain.five), size: 16, line: 2.5)
                    }.frame(width: 74)
                }
                .padding(.horizontal, 6)
                .frame(height: notch.height)
                if showText {
                    Text(st.0).font(.system(size: 12, weight: .semibold)).foregroundColor(st.1)
                        .lineLimit(1).truncationMode(.tail).frame(maxWidth: 560).fixedSize()
                        .padding(.horizontal, 14).padding(.bottom, 7).padding(.top, 1)
                }
            }
        } else {
            HStack(spacing: 8) {
                leftWing(22)
                Text(st.0).font(.system(size: 12, weight: .semibold)).foregroundColor(st.1).lineLimit(1).fixedSize()
                Spacer(minLength: 14)
                if !brain.unread.isEmpty { unreadBadge }
                Circle().fill(Theme.level(brain.securityShown.0)).frame(width: 6, height: 6)
                pctText
                Ring(pct: brain.five, color: Theme.usage(brain.five), size: 18, line: 3)
            }
            .padding(.horizontal, 12)
            .frame(minWidth: 250, maxWidth: 620, minHeight: max(30, notch.menuBar + 4))
        }
    }

    /// o que fica à esquerda na ilha compacta: o Claudinho ou, sem ele, um mini widget
    var leftChoice: String {
        let c = brain.cfg.string("ilha_compacta_esquerda", "personagem")
        if c == "personagem" { return brain.cfg.showCharacter ? "personagem" : "auto" }
        return c
    }

    @ViewBuilder func leftWing(_ size: CGFloat) -> some View {
        let small = Font.system(size: 12, weight: .semibold).monospacedDigit()
        switch leftChoice {
        case "personagem": Ticking(ticker: brain.ticker) { t in PixelMascot(mood: icoMood, frame: t / 3, skin: brain.skin, size: size) }
        case "auto": AutoWing(brain: brain, size: size)
        case "relogio":
            Text(Self.hhmm.string(from: Date())).font(small).foregroundColor(Theme.text)
        case "bateria":
            if let b = brain.battery {
                HStack(spacing: 3) {
                    Image(systemName: b.charging ? "battery.100.bolt" : (b.percent < 25 ? "battery.25" : "battery.75")).font(.system(size: 12))
                    Text("\(b.percent)%").font(small)
                }.foregroundColor(b.percent < 20 ? Theme.bad : Theme.text)
            } else { Text(Self.hhmm.string(from: Date())).font(small).foregroundColor(Theme.text) }
        case "clima":
            Text(brain.feeds.weather.map { "\($0.temp)°" } ?? "--°").font(small).foregroundColor(Theme.info)
        case "cpu":
            Text("CPU \(brain.cpu)%").font(small).foregroundColor(brain.cpu >= 85 ? Theme.hot : Theme.pc)
        default:
            if !brain.working.isEmpty { Circle().fill(Theme.acc).frame(width: 7, height: 7) } else { EmptyView() }
        }
    }

    static let hhmm: DateFormatter = { let f = DateFormatter(); f.dateFormat = "HH:mm"; return f }()
    static let longDate: DateFormatter = { let f = DateFormatter(); f.locale = ptBR; f.dateFormat = "EEEE, d 'de' MMMM"; return f }()

    var unreadBadge: some View {
        Text(brain.unread.count > 9 ? "9+" : "\(brain.unread.count)").font(.system(size: 10, weight: .bold)).foregroundColor(.white)
            .frame(width: 17, height: 17).background(Circle().fill(Theme.info))
    }

    // ---------- aberta (passar a seta) ----------
    var expandedWidth: CGFloat { max(CGFloat(min(760, max(400, brain.cfg.int("ilha_largura")))), notch.width + 160) }

    /// altura máxima da área de widgets (o resto da tela fica livre)
    var maxAreaHeight: CGFloat {
        let screenH = notch.screenFrame.height > 0 ? notch.screenFrame.height : 800
        return max(200, IslandController.panelHeight(screenH) - topPad - 90 - (brain.editing ? 50 : 0))
    }

    var expanded: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                if brain.cfg.showCharacter {
                    Ticking(ticker: brain.ticker) { t in PixelMascot(mood: icoMood, frame: t / 3, skin: brain.skin, size: 38) }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Claudinho").font(.system(size: 14, weight: .semibold)).foregroundColor(Theme.text)
                        let st = brain.statusText()
                        Text(brain.working.isEmpty && !brain.hoverPhrase.isEmpty ? brain.hoverPhrase : st.0)
                            .font(.system(size: 11.5)).foregroundColor(brain.working.isEmpty ? Theme.muted : st.1).lineLimit(1)
                    }
                } else {
                    // sem o personagem: hora e data no lugar dele
                    VStack(alignment: .leading, spacing: 1) {
                        Text(Self.hhmm.string(from: Date())).font(.system(size: 26, weight: .semibold).monospacedDigit()).foregroundColor(Theme.text)
                        let st = brain.statusText()
                        Text(brain.working.isEmpty ? Self.longDate.string(from: Date()) : st.0)
                            .font(.system(size: 11.5)).foregroundColor(brain.working.isEmpty ? Theme.muted : st.1).lineLimit(1)
                    }
                }
                Spacer()
                // engrenagem: abre o menu do Claudinho (útil com o ícone da barra escondido)
                Button { NotificationCenter.default.post(name: .claudinhoShowMenu, object: nil) } label: {
                    Image(systemName: "gearshape.fill").font(.system(size: 15)).foregroundColor(Theme.muted)
                        .frame(width: 28, height: 28).background(Circle().fill(Color.white.opacity(0.08)))
                }.buttonStyle(.plain).help("Menu e ajustes do Claudinho")
                ZStack {
                    Ring(pct: brain.five, color: Theme.usage(brain.five), size: 44, line: 5)
                    Text(brain.five.map { "\($0)%" } ?? "--").font(.system(size: 12, weight: .semibold)).foregroundColor(Theme.text)
                }
            }
            if brain.editing { EditBar(brain: brain) }
            // a ilha fica do tamanho dos widgets; só rola se não couber na tela
            AdaptiveWidgetArea(brain: brain, width: expandedWidth - 32, maxHeight: maxAreaHeight)
        }
        .padding(.top, topPad).padding(.horizontal, 16).padding(.bottom, 16)
        .frame(width: expandedWidth, alignment: .leading)
    }

    // ---------- aviso ----------
    var notif: some View {
        let fl = brain.flash ?? Flash(title: "")
        let hf = Self.hhmm
        return HStack(alignment: .top, spacing: 12) {
            if fl.claudinho && brain.cfg.showCharacter {
                Ticking(ticker: brain.ticker) { t in PixelMascot(mood: fl.mood, frame: t / 2, skin: brain.skin, size: 38) }
            } else if fl.claudinho {
                Image(systemName: fl.kind == "ok" ? "checkmark" : (fl.kind == "alert" ? "exclamationmark.triangle.fill" : (fl.kind == "warn" ? "bell.fill" : "sparkles")))
                    .font(.system(size: 16, weight: .semibold)).foregroundColor(.white)
                    .frame(width: 38, height: 38).background(Circle().fill(Theme.kind(fl.kind)))
            } else {
                Text(String(fl.app.prefix(1)).uppercased()).font(.system(size: 15, weight: .semibold)).foregroundColor(.white)
                    .frame(width: 38, height: 38).background(Circle().fill(fl.kind == "alert" ? Theme.bad : Theme.acc))
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(fl.app).font(.system(size: 11)).foregroundColor(Theme.muted)
                    Spacer()
                    Text(hf.string(from: fl.at)).font(.system(size: 11)).foregroundColor(Theme.muted)
                    if fl.kind != "info" {
                        Ticking(ticker: brain.ticker) { t in
                            Circle().fill(Theme.kind(fl.kind)).frame(width: 8, height: 8)
                                .opacity(0.55 + 0.45 * abs(sin(Double(t) / 3)))
                        }
                    }
                    Button { brain.dismissFlash() } label: {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 14)).foregroundColor(Theme.muted)
                    }.buttonStyle(.plain).help("Fechar")
                }
                Text(fl.title).font(.system(size: 14, weight: .semibold)).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                if !fl.sub.isEmpty {
                    Text(fl.sub).font(.system(size: 12.5)).foregroundColor(Color(white: 0.82))
                        .lineLimit(24).fixedSize(horizontal: false, vertical: true)
                }
                if !fl.hint.isEmpty {
                    Text(fl.hint).font(.system(size: 10.5)).foregroundColor(Theme.muted).padding(.top, 2)
                }
            }
        }
        .padding(.top, topPad).padding(.horizontal, 16).padding(.bottom, 14)
        .frame(width: expandedWidth, alignment: .leading)
    }
}

// ================= Widgets da ilha aberta =================

struct WidgetView: View {
    @ObservedObject var brain: Brain
    let widget: HoverWidget

    func header(_ t: String) -> some View {
        Text(t.uppercased()).font(.system(size: 9.5, weight: .semibold)).tracking(0.6).foregroundColor(Theme.muted)
    }
    func line(_ dot: Color, _ a: String, _ b: String) -> some View {
        HStack(spacing: 7) {
            Circle().fill(dot).frame(width: 6, height: 6)
            if !a.isEmpty { Text(a).font(.system(size: 11.5, weight: .semibold)).foregroundColor(Theme.text) }
            Text(b).font(.system(size: 11.5)).foregroundColor(Color(white: 0.85)).lineLimit(1).truncationMode(.tail)
        }
    }
    func bar(_ label: String, _ pct: Int?, _ right: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label).font(.system(size: 11)).foregroundColor(Theme.muted)
                Spacer()
                Text(right).font(.system(size: 11)).foregroundColor(Theme.text)
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.track)
                    if let p = pct, p > 0 { Capsule().fill(Theme.usage(p)).frame(width: max(5, g.size.width * CGFloat(min(100, p)) / 100)) }
                }
            }.frame(height: 5)
        }
    }
    func chip(_ t: String, _ c: Color) -> some View {
        HStack(spacing: 6) {
            Circle().fill(c).frame(width: 6, height: 6)
            Text(t.count > 34 ? String(t.prefix(33)) + "…" : t).font(.system(size: 11)).foregroundColor(Theme.text).lineLimit(1)
        }.padding(.horizontal, 9).padding(.vertical, 4).background(Capsule().fill(Theme.chip))
    }
    func iconButton(_ name: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { Image(systemName: name).font(.system(size: 12, weight: .semibold)).foregroundColor(Theme.text).frame(width: 22, height: 18) }
            .buttonStyle(.plain)
    }

    var body: some View {
        let _ = brain.widgetsVersion
        switch widget {
        case .uso:
            VStack(spacing: 8) {
                bar("Limite de 5h", brain.five, brain.five.map { "\($0)%  ·  renova \(formatReset(brain.fiveReset))" } ?? (brain.usageNote.isEmpty ? "sem dados" : brain.usageNote))
                bar("Semanal", brain.week, brain.week.map { "\($0)%  ·  renova \(formatReset(brain.weekReset))" } ?? "sem dados")
            }
        case .sistema:
            HStack(spacing: 6) {
                let s = brain.securityShown
                chip(s.1, Theme.level(s.0))
                chip("CPU \(brain.cpu)%", brain.cpu >= 85 ? Theme.hot : Theme.info)
                chip("Memória \(brain.ram)%", brain.ram >= 90 ? Theme.hot : Theme.info)
            }
        case .calendario:
            VStack(alignment: .leading, spacing: 5) {
                header("Calendário")
                if brain.agenda.calendarDenied { Text("Libere em Ajustes do Sistema > Privacidade > Calendários").font(.system(size: 11)).foregroundColor(Theme.muted) }
                else if brain.agenda.events.isEmpty { Text("Nada na agenda hoje e amanhã").font(.system(size: 11.5)).foregroundColor(Theme.muted) }
                ForEach(Array(brain.agenda.events.prefix(3).enumerated()), id: \.offset) { _, e in line(Color(nsColor: e.color), e.time, e.title) }
            }
        case .lembretes:
            VStack(alignment: .leading, spacing: 5) {
                header("Lembretes")
                let mine = brain.state.reminders.sorted { $0.quando < $1.quando }.prefix(2)
                ForEach(Array(mine.enumerated()), id: \.offset) { _, r in line(Theme.warn, ReminderParser.formatWhen(r.persistente ? r.inicio : r.quando), r.texto) }
                ForEach(Array(brain.agenda.reminders.prefix(3).enumerated()), id: \.offset) { _, r in line(Color(nsColor: r.color), r.time, r.title) }
                if mine.isEmpty && brain.agenda.reminders.isEmpty {
                    Text(brain.agenda.remindersDenied ? "Libere em Ajustes do Sistema > Privacidade > Lembretes" : "Nenhum lembrete pendente")
                        .font(.system(size: 11.5)).foregroundColor(Theme.muted)
                }
            }
        case .musica:
            HStack(spacing: 8) {
                Image(systemName: "music.note").foregroundColor(Theme.acc)
                if let np = brain.nowPlaying {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(np.title).font(.system(size: 12, weight: .semibold)).foregroundColor(Theme.text).lineLimit(1)
                        Text("\(np.artist) · \(np.app)").font(.system(size: 11)).foregroundColor(Theme.muted).lineLimit(1)
                    }
                    Spacer()
                    iconButton("backward.fill") { Music.command("previous track", app: np.app) }
                    iconButton(np.playing ? "pause.fill" : "play.fill") { Music.command("playpause", app: np.app) }
                    iconButton("forward.fill") { Music.command("next track", app: np.app) }
                } else {
                    Text("Nada tocando no Música ou no Spotify").font(.system(size: 11.5)).foregroundColor(Theme.muted)
                    Spacer()
                }
            }
        case .bateria:
            if let b = brain.battery {
                bar("Bateria" + (b.charging ? " · carregando" : (b.plugged ? " · na tomada" : "")), b.percent, "\(b.percent)%")
            }
        case .clima:
            HStack(spacing: 8) {
                Image(systemName: "cloud.sun.fill").foregroundColor(Theme.info)
                if let w = brain.feeds.weather {
                    Text("\(w.temp)°C").font(.system(size: 13, weight: .semibold)).foregroundColor(Theme.text)
                    Text(w.cond).font(.system(size: 11.5)).foregroundColor(Theme.muted).lineLimit(1)
                } else { Text("Buscando o clima...").font(.system(size: 11.5)).foregroundColor(Theme.muted) }
                Spacer()
            }
        case .relogios:
            HStack(spacing: 14) {
                ForEach(Array(brain.cfg.dictList("relogios").prefix(4).enumerated()), id: \.offset) { _, c in
                    let tz = TimeZone(identifier: (c["fuso"] as? String) ?? "") ?? .current
                    let f: DateFormatter = { let f = DateFormatter(); f.timeZone = tz; f.dateFormat = "HH:mm"; return f }()
                    VStack(alignment: .leading, spacing: 1) {
                        Text((c["nome"] as? String) ?? tz.identifier).font(.system(size: 10.5)).foregroundColor(Theme.muted)
                        Text(f.string(from: Date())).font(.system(size: 14, weight: .semibold)).foregroundColor(Theme.text)
                    }
                }
                Spacer()
            }
        case .pomodoro:
            HStack {
                Image(systemName: "timer").foregroundColor(Theme.info)
                switch brain.pomo.phase {
                case "focus": Text("Foco · faltam \(Int(ceil(brain.pomo.until.timeIntervalSinceNow / 60))) min").font(.system(size: 12)).foregroundColor(Theme.text)
                case "break": Text("Pausa · faltam \(Int(ceil(brain.pomo.until.timeIntervalSinceNow / 60))) min").font(.system(size: 12)).foregroundColor(Theme.text)
                default: Text("Foco de \(brain.cfg.int("pomodoro_foco_min")) min").font(.system(size: 12)).foregroundColor(Theme.muted)
                }
                Spacer()
                Button(brain.pomo.phase == "focus" || brain.pomo.phase == "break" ? "Parar" : "Começar") {
                    if brain.pomo.phase == "focus" || brain.pomo.phase == "break" { brain.stopPomodoro() } else { brain.startPomodoro() }
                }.buttonStyle(.plain).font(.system(size: 11.5, weight: .semibold)).foregroundColor(Theme.acc)
            }
        case .noticias:
            VStack(alignment: .leading, spacing: 4) {
                header("Notícias")
                if brain.feeds.news.isEmpty { Text("Carregando notícias...").font(.system(size: 11.5)).foregroundColor(Theme.muted) }
                ForEach(Array(brain.feeds.news.prefix(2).enumerated()), id: \.offset) { _, n in line(Theme.muted, "", n) }
            }
        case .bandeja:
            TrayView(brain: brain)
        case .atalhos:
            VStack(alignment: .leading, spacing: 6) {
                header("Atalhos")
                if brain.shownShortcuts.isEmpty {
                    Text("Nenhum atalho no app Atalhos ainda").font(.system(size: 11.5)).foregroundColor(Theme.muted)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 6)], alignment: .leading, spacing: 6) {
                        ForEach(brain.shownShortcuts, id: \.self) { name in
                            Button { brain.runShortcut(name) } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: brain.runningShortcut == name ? "hourglass" : "play.fill").font(.system(size: 9))
                                    Text(name).font(.system(size: 11)).lineLimit(1).truncationMode(.tail)
                                }
                                .foregroundColor(Theme.text)
                                .padding(.horizontal, 9).padding(.vertical, 5)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(RoundedRectangle(cornerRadius: 8).fill(Theme.chip))
                            }.buttonStyle(.plain).help("Rodar o atalho \"\(name)\"")
                        }
                    }
                }
            }
        case .notas:
            VStack(alignment: .leading, spacing: 5) {
                header("Notas")
                if let e = brain.notesError { Text(e).font(.system(size: 11)).foregroundColor(Theme.muted) }
                else if brain.notes.isEmpty { Text("Carregando notas...").font(.system(size: 11.5)).foregroundColor(Theme.muted) }
                ForEach(Array(brain.notes.enumerated()), id: \.offset) { _, n in line(Theme.warn, "", n) }
            }
            .contentShape(Rectangle())
            .onTapGesture { NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Notes.app")) }
        case .naoLidas:
            if !brain.unread.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text(brain.unread.count == 1 ? "Não lido" : "Não lidos (\(brain.unread.count))").font(.system(size: 11.5, weight: .semibold)).foregroundColor(Theme.info)
                    let hf = IslandBody.hhmm
                    ForEach(Array(brain.unread.suffix(5).reversed().enumerated()), id: \.offset) { _, u in
                        line(Theme.info, hf.string(from: u.at), "\(u.app): \(u.title)" + (u.sub.isEmpty ? "" : " — \(u.sub)"))
                    }
                }
            }
        }
    }
}

// ================= Widgets criados por você =================

struct CustomWidgetView: View {
    @ObservedObject var brain: Brain
    let widget: CustomWidget

    var icon: String {
        switch widget.tipo { case "comando": return "terminal"; case "link": return "link"; case "app": return "app.badge"; default: return "text.quote" }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon).font(.system(size: 12)).foregroundColor(Theme.acc).frame(width: 16)
            VStack(alignment: .leading, spacing: 2) {
                Text(widget.nome.uppercased()).font(.system(size: 9.5, weight: .semibold)).tracking(0.6).foregroundColor(Theme.muted)
                switch widget.tipo {
                case "comando":
                    Text(brain.customOutputs[widget.id] ?? "rodando...").font(.system(size: 11.5).monospaced())
                        .foregroundColor(Theme.text).lineLimit(3).textSelection(.enabled)
                case "link", "app":
                    Button(action: open) {
                        Text(widget.tipo == "link" ? "Abrir \(widget.valor)" : "Abrir \(widget.valor)")
                            .font(.system(size: 11.5, weight: .semibold)).foregroundColor(Theme.info).lineLimit(1)
                    }.buttonStyle(.plain)
                default:
                    Text(widget.valor).font(.system(size: 11.5)).foregroundColor(Theme.text).lineLimit(4)
                }
            }
            Spacer(minLength: 0)
        }
    }

    func open() {
        if widget.tipo == "link" {
            var v = widget.valor.trimmingCharacters(in: .whitespaces)
            if !v.contains("://") { v = "https://" + v }
            if let u = URL(string: v) { NSWorkspace.shared.open(u) }
        } else {
            Shell.runAsync("/usr/bin/open", ["-a", widget.valor]) { code, _ in
                if code != 0 { brain.say("Não achei o app '\(widget.valor)'. Use o nome igual ao da pasta Aplicativos.", mood: "think", secs: 6) }
            }
        }
    }
}


// ================= Área dos widgets: lista ou grade, com modo de edição =================

struct WidgetArea: View {
    @ObservedObject var brain: Brain
    let width: CGFloat

    var ids: [String] {
        let all = brain.cfg.widgetIds
        // "não lidos" vazio some (a não ser editando)
        return brain.editing || !brain.unread.isEmpty ? all : all.filter { $0 != HoverWidget.naoLidas.rawValue }
    }
    var grid: Bool { brain.cfg.string("ilha_layout", "grade") == "grade" }

    func isWide(_ id: String) -> Bool { HoverWidget(rawValue: id)?.wide ?? false }

    /// linhas da grade: widgets "largos" sozinhos, os outros dois a dois
    var rows: [[String]] {
        guard grid else { return ids.map { [$0] } }
        var out: [[String]] = []; var pending: String?
        for id in ids {
            if isWide(id) {
                if let p = pending { out.append([p]); pending = nil }
                out.append([id])
            } else if let p = pending { out.append([p, id]); pending = nil }
            else { pending = id }
        }
        if let p = pending { out.append([p]) }
        return out
    }

    @ViewBuilder func cell(_ id: String) -> some View {
        Group {
            if let w = HoverWidget(rawValue: id) { WidgetView(brain: brain, widget: w) }
            else if let c = brain.cfg.customWidgets.first(where: { $0.id == id }) { CustomWidgetView(brain: brain, widget: c) }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .padding(grid ? 10 : 0)
        .padding(.top, brain.editing ? 20 : 0)   // espaço para os botões de edição não cobrirem o conteúdo
        .padding(.horizontal, brain.editing && !grid ? 6 : 0)
        .background(grid ? RoundedRectangle(cornerRadius: 14).fill(Color.white.opacity(0.06)) : nil)
        .overlay(alignment: .topTrailing) { if brain.editing { editControls(id) } }
        .overlay(brain.editing ? RoundedRectangle(cornerRadius: 14).stroke(Theme.acc.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [4, 3])) : nil)
        .if(brain.editing) { $0.onDrag { NSItemProvider(object: id as NSString) } }
        .onDrop(of: [UTType.plainText], isTargeted: nil) { providers in
            guard brain.editing, let p = providers.first else { return false }
            _ = p.loadObject(ofClass: NSString.self) { obj, _ in
                if let s = obj as? String { DispatchQueue.main.async { brain.dropWidget(s, before: id) } }
            }
            return true
        }
    }

    func editControls(_ id: String) -> some View {
        HStack(spacing: 2) {
            Button { brain.moveWidget(id, -1) } label: { Image(systemName: "chevron.left.circle.fill") }
            Button { brain.moveWidget(id, 1) } label: { Image(systemName: "chevron.right.circle.fill") }
            Button { brain.removeWidget(id) } label: { Image(systemName: "minus.circle.fill").foregroundColor(Theme.bad) }
        }
        .buttonStyle(.plain).font(.system(size: 15)).foregroundColor(Theme.muted)
        .padding(3).background(Capsule().fill(Color.black.opacity(0.6))).padding(4)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: grid ? 8 : 12) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(alignment: .top, spacing: 8) { ForEach(row, id: \.self) { cell($0) } }
            }
        }
        .frame(width: width, alignment: .leading)
    }
}

/// Lado esquerdo automático da ilha fechada, por prioridade:
/// compromisso começando (até 15 min) > música tocando (capa + onda) > estado do Claude Code.
struct AutoWing: View {
    @ObservedObject var brain: Brain
    let size: CGFloat
    private let small = Font.system(size: 11, weight: .semibold).monospacedDigit()

    /// o que está acontecendo agora; com mais de uma coisa, a ilha alterna entre elas
    var activities: [String] {
        var o: [String] = []
        if brain.upcomingEvent?.start != nil { o.append("evento") }
        if brain.nowPlaying?.playing == true { o.append("musica") }
        if ["esperando", "trabalhando", "pronto"].contains(brain.claudeState) { o.append("claude") }
        return o
    }

    @ViewBuilder var body: some View {
        let acts = activities
        if acts.isEmpty {
            claude
        } else {
            let a = acts[brain.idleSlide % acts.count]
            ZStack(alignment: .leading) {
                activity(a).id(a)
                    .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity),
                                            removal: .move(edge: .top).combined(with: .opacity)))
            }
            .frame(height: size).clipped()
            .animation(.spring(response: 0.45, dampingFraction: 0.85), value: a)
        }
    }

    @ViewBuilder func activity(_ a: String) -> some View {
        switch a {
        case "evento":
            if let e = brain.upcomingEvent, let st = e.start {
                let mins = Int(ceil(st.timeIntervalSinceNow / 60))
                HStack(spacing: 4) {
                    Image(systemName: "calendar").font(.system(size: 11, weight: .semibold)).foregroundColor(Color(nsColor: e.color))
                    Text(mins <= 0 ? "agora" : "\(mins) min").font(small).foregroundColor(Theme.text).lineLimit(1)
                }
                .help("\(e.title) às \(e.time)")
            }
        case "musica":
            if let np = brain.nowPlaying {
                HStack(spacing: 5) {
                    artwork(np).frame(width: size - 2, height: size - 2).clipShape(RoundedRectangle(cornerRadius: 4))
                    Ticking(ticker: brain.ticker) { t in Equalizer(t: t) }.frame(width: 16, height: 12)
                }
                .help("\(np.title) · \(np.artist)")
            }
        default:
            claude
        }
    }

    @ViewBuilder func artwork(_ np: NowPlaying) -> some View {
        if let u = URL(string: np.artwork), !np.artwork.isEmpty {
            AsyncImage(url: u) { img in img.resizable().scaledToFill() } placeholder: { appIcon(np) }
        } else { appIcon(np) }
    }
    func appIcon(_ np: NowPlaying) -> some View {
        let path = np.app == "Spotify" ? "/Applications/Spotify.app" : "/System/Applications/Music.app"
        return Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable()
    }

    @ViewBuilder var claude: some View {
        switch brain.claudeState {
        case "esperando":
            Ticking(ticker: brain.ticker) { t in
                Image(systemName: "bell.fill").font(.system(size: 12, weight: .semibold)).foregroundColor(Theme.warn)
                    .rotationEffect(.degrees(sin(Double(t) / 1.5) * 14))
            }.help("O Claude está esperando você")
        case "trabalhando":
            Ticking(ticker: brain.ticker) { t in
                Text("Trabalhando").font(.system(size: 11, weight: .semibold)).foregroundColor(Theme.acc)
                    .lineLimit(1).minimumScaleFactor(0.75)
                    .opacity(0.6 + 0.4 * abs(sin(Double(t) / 6)))
            }.help("O Claude está trabalhando")
        case "pronto":
            Image(systemName: "checkmark.circle.fill").font(.system(size: 13, weight: .semibold)).foregroundColor(Theme.ok)
                .help("O Claude terminou")
        default:
            idle
        }
    }

    // ---------- Claude parado: alterna clima, data, próximo compromisso e uso ----------
    struct IdleItem { let id: String; let icon: String; let iconColor: Color; let text: String; let help: String }

    var idleItems: [IdleItem] {
        var out: [IdleItem] = []
        if let w = brain.feeds.weather {
            let (ic, col) = Self.weatherSymbol(w.cond)
            out.append(IdleItem(id: "clima", icon: ic, iconColor: col, text: "\(w.temp)°", help: "\(w.temp)°C · \(w.cond)"))
        }
        // serviço do Claude com problema: só aparece quando há algo errado
        let st = brain.feeds.claudeStatus
        switch st?.indicator ?? "none" {
        case "minor":
            out.append(IdleItem(id: "claude", icon: "exclamationmark.triangle.fill", iconColor: Theme.warn, text: "Instável", help: "Claude: \(st?.text ?? "")"))
        case "major", "critical":
            out.append(IdleItem(id: "claude", icon: "xmark.octagon.fill", iconColor: Theme.bad, text: "Fora do ar", help: "Claude: \(st?.text ?? "")"))
        default: break
        }
        return out
    }

    @ViewBuilder var idle: some View {
        let items = idleItems
        if items.isEmpty {
            // ainda sem o clima: só um sinalzinho discreto
            Image(systemName: "sparkle").font(.system(size: 12, weight: .semibold)).foregroundColor(Theme.acc.opacity(0.75)).help("Claude parado")
        } else {
        let it = items[brain.idleSlide % items.count]
        ZStack(alignment: .leading) {
            HStack(spacing: 4) {
                Image(systemName: it.icon).symbolRenderingMode(it.id == "clima" ? .multicolor : .monochrome).font(.system(size: 11, weight: .semibold)).foregroundColor(it.iconColor)
                Text(it.text).font(small).foregroundColor(Theme.text).lineLimit(1).minimumScaleFactor(0.75)
            }
            .id(it.id)
            .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity),
                                    removal: .move(edge: .top).combined(with: .opacity)))
        }
        .frame(height: size).clipped()
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: it.id)
        .help(it.help)
        }
    }

    /// ícone do SF Symbols para a condição do tempo (wttr.in em português)
    static func weatherSymbol(_ cond: String) -> (String, Color) {
        let c = cond.lowercased()
        let h = Calendar.current.component(.hour, from: Date())
        let night = h < 6 || h >= 18
        if c.contains("trovo") || c.contains("tempest") { return ("cloud.bolt.rain.fill", Theme.info) }
        if c.contains("neve") { return ("cloud.snow.fill", Theme.text) }
        if c.contains("garoa") || c.contains("chuvisco") { return ("cloud.drizzle.fill", Theme.info) }
        if c.contains("chuva") || c.contains("aguaceiro") { return ("cloud.rain.fill", Theme.info) }
        if c.contains("nevoeiro") || c.contains("neblina") || c.contains("névoa") || c.contains("bruma") { return ("cloud.fog.fill", Theme.muted) }
        if c.contains("parcial") || c.contains("poucas") { return (night ? "cloud.moon.fill" : "cloud.sun.fill", Theme.warn) }
        if c.contains("nublado") || c.contains("encoberto") || c.contains("nuvens") { return ("cloud.fill", Theme.muted) }
        return (night ? "moon.stars.fill" : "sun.max.fill", Theme.warn)
    }
}

/// barrinhas de "onda" de música
struct Equalizer: View {
    let t: Int
    var body: some View {
        HStack(alignment: .center, spacing: 2) {
            ForEach(0..<4) { i in
                let h = 0.3 + 0.7 * abs(sin(Double(t) / 2.2 + Double(i) * 1.3))
                Capsule().fill(Theme.ok).frame(width: 2.5, height: max(3, 12 * h))
            }
        }
    }
}

/// Área dos widgets com altura adaptativa: mede o conteúdo e usa só essa altura
/// (antes um frame com maxHeight esticava a ilha até o limite e deixava um vazio enorme).
struct AdaptiveWidgetArea: View {
    @ObservedObject var brain: Brain
    let width: CGFloat
    let maxHeight: CGFloat
    @State private var contentHeight: CGFloat = 0

    var body: some View {
        let overflow = contentHeight > maxHeight
        ScrollView(.vertical, showsIndicators: overflow) {
            WidgetArea(brain: brain, width: width)
                .background(GeometryReader { g in Color.clear.preference(key: WidgetAreaHeightKey.self, value: g.size.height) })
        }
        .onPreferenceChange(WidgetAreaHeightKey.self) { h in if abs(h - contentHeight) > 0.5 { contentHeight = h } }
        .frame(width: width, height: max(1, min(contentHeight, maxHeight)))
        .scrollDisabled(!overflow)
    }
}

struct WidgetAreaHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// barra do modo de edição (fica no topo, sempre visível)
struct EditBar: View {
    @ObservedObject var brain: Brain

    var available: [(String, String, String)] {
        HoverWidget.allCases.filter { !brain.cfg.widgetIds.contains($0.rawValue) }.map { ($0.rawValue, $0.shortTitle, $0.icon) }
            + brain.cfg.customWidgets.filter { !brain.cfg.widgetIds.contains($0.id) }.map { ($0.id, $0.nome, "puzzlepiece.extension") }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Menu {
                    ForEach(available, id: \.0) { a in
                        Button { brain.addWidget(a.0) } label: { Label(a.1, systemImage: a.2) }
                    }
                    if available.isEmpty { Text("Todos os widgets já estão na ilha") }
                } label: {
                    Label("Adicionar widget", systemImage: "plus.circle.fill")
                }
                .menuStyle(.borderlessButton).fixedSize()
                Button("Mais opções...") { NotificationCenter.default.post(name: .claudinhoOpenSettings, object: nil) }
                    .buttonStyle(.plain).foregroundColor(Theme.info)
                Spacer()
                Button { brain.stopEditing() } label: {
                    Text("Concluído").font(.system(size: 12, weight: .semibold)).foregroundColor(.black)
                        .padding(.horizontal, 12).padding(.vertical, 5).background(Capsule().fill(Theme.text))
                }.buttonStyle(.plain)
            }
            .font(.system(size: 12, weight: .semibold))
            Text("Use ‹ › para mudar de lugar (ou arraste um widget sobre outro) e − para tirar.").font(.system(size: 10.5)).foregroundColor(Theme.muted)
        }
    }
}

extension Notification.Name { static let claudinhoShowMenu = Notification.Name("claudinhoShowMenu") }
extension Notification.Name { static let claudinhoOpenSettings = Notification.Name("claudinhoOpenSettings") }

// ================= Bandeja de arquivos =================

struct TrayView: View {
    @ObservedObject var brain: Brain

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("BANDEJA").font(.system(size: 9.5, weight: .semibold)).tracking(0.6).foregroundColor(Theme.muted)
                Spacer()
                if !brain.tray.isEmpty {
                    Button("Limpar") { brain.clearTray() }.buttonStyle(.plain).font(.system(size: 10.5)).foregroundColor(Theme.muted)
                }
            }
            if brain.tray.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.down.doc").foregroundColor(Theme.muted)
                    Text("Arraste arquivos até a ilha para guardar aqui").font(.system(size: 11.5)).foregroundColor(Theme.muted)
                }
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(RoundedRectangle(cornerRadius: 10).stroke(Theme.muted.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(brain.tray, id: \.self) { u in
                            VStack(spacing: 3) {
                                Image(nsImage: NSWorkspace.shared.icon(forFile: u.path)).resizable().frame(width: 36, height: 36)
                                Text(u.lastPathComponent).font(.system(size: 9.5)).foregroundColor(Theme.text).lineLimit(1).frame(width: 64)
                            }
                            .onTapGesture(count: 2) { NSWorkspace.shared.open(u) }
                            .onDrag { NSItemProvider(object: u as NSURL) }
                            .contextMenu {
                                Button("Abrir") { NSWorkspace.shared.open(u) }
                                Button("Mostrar no Finder") { NSWorkspace.shared.activateFileViewerSelecting([u]) }
                                Button("Resumir com o Claude") { brain.summarizeFile(u) }
                                Button("Tirar da bandeja") { brain.removeFromTray(u) }
                            }
                            .help(u.path)
                        }
                    }
                }
                Text("Dois cliques abrem · arraste para fora para usar · botão direito para mais").font(.system(size: 10)).foregroundColor(Theme.muted)
            }
        }
    }
}
