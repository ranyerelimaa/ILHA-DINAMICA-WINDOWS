import AppKit
import ServiceManagement
import SwiftUI

// Ajustes do Claudinho, no estilo do NotchNook: barra lateral com seções (Geral, Aparência, Comportamento,
// Widgets, Telas, Sobre) e uma galeria de widgets para adicionar, remover e reordenar.

extension Notification.Name { static let claudinhoAppearanceChanged = Notification.Name("claudinhoAppearanceChanged") }

enum SettingsPane: String, CaseIterable, Identifiable {
    case geral, aparencia, comportamento, widgets, telas, sobre
    var id: String { rawValue }
    var title: String {
        switch self {
        case .geral: return "Geral"
        case .aparencia: return "Aparência"
        case .comportamento: return "Comportamento"
        case .widgets: return "Widgets"
        case .telas: return "Telas"
        case .sobre: return "Sobre"
        }
    }
    var icon: String {
        switch self {
        case .geral: return "gearshape"
        case .aparencia: return "paintbrush"
        case .comportamento: return "cursorarrow.motionlines"
        case .widgets: return "square.grid.2x2"
        case .telas: return "display"
        case .sobre: return "info.circle"
        }
    }
}

final class SettingsModel: ObservableObject {
    let brain: Brain
    @Published var pane: SettingsPane? = .geral
    // formulário de novo widget
    @Published var newName = ""
    @Published var newType = "comando"
    @Published var newValue = ""
    @Published var newInterval = 60
    @Published var error = ""

    var cfg: Config { brain.cfg }
    init(brain: Brain) { self.brain = brain }

    func changed() {
        objectWillChange.send()
        brain.widgetsChanged()
        NotificationCenter.default.post(name: .claudinhoAppearanceChanged, object: nil)
    }

    func bool(_ k: String) -> Binding<Bool> {
        Binding(get: { self.cfg.bool(k) }, set: { self.cfg.set(k, $0); self.changed() })
    }
    func string(_ k: String, _ def: String) -> Binding<String> {
        Binding(get: { self.cfg.string(k, def) }, set: { self.cfg.set(k, $0); self.changed() })
    }
    func number(_ k: String) -> Binding<Double> {
        Binding(get: { Double(self.cfg.int(k)) }, set: { self.cfg.set(k, Int($0.rounded())); self.changed() })
    }
    func intValue(_ k: String) -> Binding<Int> {
        Binding(get: { self.cfg.int(k) }, set: { self.cfg.set(k, $0); self.changed() })
    }

    // ---- widgets ----
    var onIds: [String] { cfg.widgetIds }
    var customs: [CustomWidget] { cfg.customWidgets }

    func title(_ id: String) -> String {
        if let w = HoverWidget(rawValue: id) { return w.title }
        return customs.first { $0.id == id }?.nome ?? id
    }
    func icon(_ id: String) -> String {
        if let w = HoverWidget(rawValue: id) { return w.icon }
        switch customs.first(where: { $0.id == id })?.tipo {
        case "comando": return "terminal"
        case "link": return "link"
        case "app": return "app.badge"
        default: return "text.quote"
        }
    }
    func desc(_ id: String) -> String {
        if let w = HoverWidget(rawValue: id) { return w.desc }
        guard let c = customs.first(where: { $0.id == id }) else { return "" }
        return "\(tipoName(c.tipo)): \(c.valor)"
    }
    func tipoName(_ t: String) -> String { CustomWidget.tipos.first { $0.0 == t }?.1 ?? t }

    func add(_ id: String) { brain.addWidget(id); changed() }
    func remove(_ id: String) { brain.removeWidget(id); changed() }
    func move(_ from: IndexSet, _ to: Int) {
        var l = onIds; l.move(fromOffsets: from, toOffset: to); cfg.setWidgetIds(l); changed()
    }
    func moveStep(_ id: String, _ d: Int) { brain.moveWidget(id, d); changed() }
    func restoreDefaults() { cfg.setWidgetIds(HoverWidget.defaults.map { $0.rawValue }); changed() }

    func addCustom() {
        let n = newName.trimmingCharacters(in: .whitespaces), v = newValue.trimmingCharacters(in: .whitespaces)
        if n.isEmpty { error = "Dê um nome para o widget."; return }
        if v.isEmpty { error = "Preencha o campo \(valueLabel.lowercased())."; return }
        if customs.contains(where: { $0.nome == n }) { error = "Já existe um widget com esse nome."; return }
        error = ""
        let w = CustomWidget(nome: n, tipo: newType, valor: v, intervalo: max(5, newInterval))
        cfg.setCustomWidgets(customs + [w])
        brain.addWidget(w.id)
        newName = ""; newValue = ""
        changed()
    }
    func deleteCustom(_ id: String) {
        cfg.setWidgetIds(onIds.filter { $0 != id })
        cfg.setCustomWidgets(customs.filter { $0.id != id })
        changed()
    }

    var valueLabel: String {
        switch newType { case "comando": return "Comando"; case "link": return "Endereço"; case "app": return "Nome do app"; default: return "Texto" }
    }
    var placeholder: String {
        switch newType {
        case "comando": return "ex.: pmset -g batt | tail -1"
        case "link": return "ex.: github.com/ranyerelimaa"
        case "app": return "ex.: Notas, Safari"
        default: return "ex.: Foco no projeto X esta semana!"
        }
    }
}

// ================= Janela =================

struct SettingsView: View {
    @ObservedObject var m: SettingsModel

    var body: some View {
        NavigationSplitView {
            List(SettingsPane.allCases, selection: $m.pane) { p in
                Label(p.title, systemImage: p.icon).tag(p)
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 190, max: 230)
        } detail: {
            Group {
                switch m.pane ?? .geral {
                case .geral: GeneralPane(m: m)
                case .aparencia: AppearancePane(m: m)
                case .comportamento: BehaviorPane(m: m)
                case .widgets: WidgetsPane(m: m)
                case .telas: ScreensPane(m: m)
                case .sobre: AboutPane(m: m)
                }
            }
            .formStyle(.grouped)
            .navigationTitle((m.pane ?? .geral).title)
        }
        .frame(minWidth: 760, minHeight: 600)
    }
}

private func footnote(_ s: String) -> some View { Text(s).font(.caption).foregroundColor(.secondary) }

struct GeneralPane: View {
    @ObservedObject var m: SettingsModel
    @State private var login = SMAppService.mainApp.status == .enabled
    @State private var hookMsg = ""

    var body: some View {
        Form {
            Section("Início") {
                Toggle("Abrir junto com o Mac", isOn: Binding(get: { login }, set: { v in
                    do { if v { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } ; login = v }
                    catch { m.brain.say("Não consegui mudar isso: \(error.localizedDescription). Coloque o app na pasta Aplicativos e tente de novo.", mood: "surprise", secs: 8) }
                }))
                Toggle("Mostrar o ícone na barra de menus", isOn: m.bool("mostrar_icone_barra"))
                if !m.cfg.bool("mostrar_icone_barra") {
                    footnote("Para abrir o menu: passe a seta na ilha e clique na engrenagem, ou clique com o botão direito na ilha.")
                }
                Toggle("Mostrar o contador de uso na barra de menus", isOn: m.bool("contador_na_barra")).disabled(!m.cfg.bool("mostrar_icone_barra"))
            }
            Section {
                Toggle("Avisar quando o Claude terminar uma tarefa", isOn: m.bool("avisar_tarefas_claude"))
                Toggle("Mostrar \"Trabalhando\" também quando o app Claude estiver respondendo", isOn: m.bool("detectar_app_claude"))
                footnote("O app Claude não avisa quando está respondendo; o Claudinho percebe pelo uso de processador do app. Conversas no navegador e sessões na nuvem não chegam ao Mac.")
                HStack {
                    Button("Ligar avisos do Claude Code (hooks)") { hookMsg = Hook.install(); m.brain.say(hookMsg, kind: "ok", secs: 8) }
                    if !hookMsg.isEmpty { footnote(hookMsg).lineLimit(2) }
                }
                Picker("Modelo para conversas rápidas", selection: m.string("modelo", "haiku")) {
                    Text("Haiku (rápido)").tag("haiku")
                    Text("Sonnet").tag("sonnet")
                    Text("Opus").tag("opus")
                }
            } header: { Text("Claude") }
            Section("Bem-estar") {
                Toggle("Pausas saudáveis (água, alongar, vista)", isOn: m.bool("pausas_saudaveis"))
                Stepper("Foco do pomodoro: \(m.cfg.int("pomodoro_foco_min")) min", value: m.intValue("pomodoro_foco_min"), in: 5...120, step: 5)
                Stepper("Pausa do pomodoro: \(m.cfg.int("pomodoro_pausa_min")) min", value: m.intValue("pomodoro_pausa_min"), in: 1...60)
                TextField("Cidade do clima", text: m.string("cidade_clima", ""), prompt: Text("automática (pelo IP)"))
            }
            Section("Segurança") {
                Toggle("Checkup automático todo dia", isOn: m.bool("checkup_diario"))
                HStack {
                    Button("Fazer checkup agora") { m.brain.startCheckup(manual: true) }
                    Button("Ver último relatório") { m.brain.openReport() }
                }
            }
        }
    }
}

struct AppearancePane: View {
    @ObservedObject var m: SettingsModel

    var body: some View {
        Form {
            Section("Estilo da ilha") {
                Picker("Estilo", selection: m.string("ilha_estilo", "classico")) {
                    Text("Clássico (preto)").tag("classico")
                    Text("Vidro (translúcido)").tag("vidro")
                }.pickerStyle(.segmented)
                Picker("Organizar os widgets", selection: m.string("ilha_layout", "grade")) {
                    Text("Lado a lado").tag("grade")
                    Text("Em lista").tag("lista")
                }.pickerStyle(.segmented)
                VStack(alignment: .leading) {
                    Slider(value: m.number("ilha_largura"), in: 420...760, step: 20) {
                        Text("Largura da ilha aberta")
                    } minimumValueLabel: { Text("estreita").font(.caption) } maximumValueLabel: { Text("larga").font(.caption) }
                    footnote("\(m.cfg.int("ilha_largura")) pontos")
                }
                Button("Ver a ilha aberta por 8 segundos") { m.brain.pin(8) }
            }
            Section("Personagem") {
                Toggle("Mostrar o Claudinho (personagem)", isOn: m.bool("mostrar_personagem"))
                Picker("Skin", selection: Binding(get: { m.cfg.string("skin", "auto") }, set: { m.cfg.set("skin", $0); m.brain.updateSkin(); m.changed() })) {
                    Text("Automática (datas comemorativas)").tag("auto")
                    ForEach(Calendar2.skinNames, id: \.0) { s in Text(s.1).tag(s.0) }
                    Text("Sem skin").tag("nenhuma")
                }.disabled(!m.cfg.showCharacter)
            }
            Section {
                Picker("Lado esquerdo da ilha fechada", selection: m.string("ilha_compacta_esquerda", "personagem")) {
                    Text("Claudinho").tag("personagem")
                    Text("Automático (Claude, música, agenda)").tag("auto")
                    Text("Hora").tag("relogio")
                    Text("Bateria").tag("bateria")
                    Text("Clima").tag("clima")
                    Text("CPU").tag("cpu")
                    Text("Nada").tag("nada")
                }
                Toggle("Linha de texto embaixo do notch (status, dicas, notícias)", isOn: m.bool("ilha_texto_compacto"))
                Toggle("Notícias locais na rotação", isOn: Binding(get: { m.cfg.bool("ilha_noticias") }, set: { m.cfg.set("ilha_noticias", $0); m.brain.feeds.resetNews(); m.changed() }))
            } header: { Text("Ilha fechada") }
        }
    }
}

struct BehaviorPane: View {
    @ObservedObject var m: SettingsModel

    var body: some View {
        let click = m.cfg.bool("ilha_abrir_com_clique")
        Form {
            Section {
                Picker("Abrir a ilha", selection: m.bool("ilha_abrir_com_clique")) {
                    Text("Ao passar a seta").tag(false)
                    Text("Só ao clicar").tag(true)
                }.pickerStyle(.radioGroup)
                VStack(alignment: .leading) {
                    Slider(value: m.number("ilha_atraso_abrir_ms"), in: 0...1000, step: 50) { Text("Esperar antes de abrir") }
                    footnote(m.cfg.int("ilha_atraso_abrir_ms") == 0 ? "na hora" : String(format: "%.2f s com a seta parada em cima", Double(m.cfg.int("ilha_atraso_abrir_ms")) / 1000))
                }.disabled(click)
                VStack(alignment: .leading) {
                    Slider(value: m.number("ilha_tempo_fechar_ms"), in: 0...3000, step: 100) { Text("Continuar aberta depois que a seta sai") }
                    footnote(String(format: "%.1f s", Double(m.cfg.int("ilha_tempo_fechar_ms")) / 1000))
                }
            } header: { Text("Abrir e fechar") }
            Section("Avisos") {
                Toggle("Tocar som nos alertas", isOn: m.bool("ilha_som_alerta"))
                Toggle("Esconder a ilha em apps de tela cheia", isOn: m.bool("nao_perturbe_tela_cheia"))
                Button("Testar alerta") {
                    m.brain.say("Isto é um teste de alerta! É assim que eu te chamo quando o Claude precisa de você ou um lembrete vence.", mood: "surprise", kind: "warn", urgent: true, hint: "clique para fechar")
                }
            }
            Section("Atalhos") {
                LabeledContent("Conversar com o Claudinho", value: "⌃⌥C")
                LabeledContent("Conversar pela ilha", value: "dois cliques")
                LabeledContent("Editar widgets", value: "clique direito na ilha")
                LabeledContent("Guardar arquivos na bandeja", value: "arraste até a ilha")
            }
        }
    }
}

struct WidgetsPane: View {
    @ObservedObject var m: SettingsModel
    @ObservedObject var brain: Brain
    private let cols = [GridItem(.adaptive(minimum: 168, maximum: 260), spacing: 12, alignment: .top)]

    init(m: SettingsModel) { self.m = m; self.brain = m.brain }

    // sem Form: dentro de um Form a grade da galeria não ganhava altura e os cartões se sobrepunham
    var body: some View {
        let on = m.onIds
        let gallery = HoverWidget.allCases.map { $0.rawValue } + m.customs.map { $0.id }
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                box("Na ilha", "Use as setas para mudar a ordem e − para tirar.") {
                    if on.isEmpty {
                        footnote("Nenhum widget. Adicione da galeria abaixo.")
                    }
                    ForEach(Array(on.enumerated()), id: \.element) { i, id in
                        HStack(spacing: 10) {
                            Image(systemName: m.icon(id)).frame(width: 22).foregroundColor(.accentColor)
                            Text(m.title(id)).lineLimit(1)
                            Spacer()
                            Button { m.moveStep(id, -1) } label: { Image(systemName: "chevron.up") }.buttonStyle(.borderless).disabled(i == 0)
                            Button { m.moveStep(id, 1) } label: { Image(systemName: "chevron.down") }.buttonStyle(.borderless).disabled(i == on.count - 1)
                            Button { m.remove(id) } label: { Image(systemName: "minus.circle.fill").foregroundColor(.red) }
                                .buttonStyle(.borderless).help("Tirar da ilha")
                        }
                        .padding(.vertical, 3)
                        if i < on.count - 1 { Divider() }
                    }
                    HStack {
                        Button("Editar direto na ilha") { NSApp.keyWindow?.close(); m.brain.startEditing() }
                        Spacer()
                        Button("Restaurar padrão") { m.restoreDefaults() }
                    }.padding(.top, 4)
                }

                box("Galeria", "Clique em Adicionar para pôr o widget na ilha.") {
                    LazyVGrid(columns: cols, alignment: .leading, spacing: 12) {
                        ForEach(gallery, id: \.self) { id in
                            GalleryCard(m: m, id: id, on: on.contains(id), custom: id.hasPrefix("custom:"))
                        }
                    }
                }

                if on.contains(HoverWidget.atalhos.rawValue) {
                    box("Atalhos que aparecem na ilha", "Sem nenhum marcado, aparecem os 6 primeiros do app Atalhos.") {
                        if brain.shortcuts.isEmpty {
                            HStack {
                                footnote("Nenhum atalho encontrado ainda.")
                                Button("Procurar de novo") { brain.refreshMacApps(force: true) }
                            }
                        }
                        ForEach(brain.shortcuts, id: \.self) { name in
                            Toggle(name, isOn: Binding(get: { m.cfg.stringList("atalhos_widget").contains(name) }, set: { v in
                                var l = m.cfg.stringList("atalhos_widget").filter { $0 != name }
                                if v { l.append(name) }
                                m.cfg.set("atalhos_widget", l); m.changed()
                            }))
                        }
                    }
                }

                box("Widgets do próprio Mac", nil) {
                    Text("A Apple não deixa um app mostrar dentro dele os widgets de outros apps (os da Central de Notificações e da mesa). Por isso a ilha tem os equivalentes que leem os mesmos dados: Calendário, Lembretes, Clima, Bateria, Relógio mundial, Música, Atalhos e Notas.")
                        .font(.callout).fixedSize(horizontal: false, vertical: true)
                    Text("Para os outros widgets da Apple (Fotos, Ações, Casa...), clique com o botão direito na mesa e escolha Editar widgets.")
                        .font(.callout).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                }

                box("Criar um widget seu", "Comando: mostra as 3 primeiras linhas do que ele imprime (roda no zsh, só com a ilha aberta). Link e app viram um botão.") {
                    Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
                        GridRow { Text("Nome"); TextField("", text: $m.newName, prompt: Text("ex.: Docker")) }
                        GridRow {
                            Text("Tipo")
                            Picker("", selection: $m.newType) {
                                ForEach(CustomWidget.tipos, id: \.0) { t in Text(t.1).tag(t.0) }
                            }.labelsHidden().fixedSize()
                        }
                        GridRow { Text(m.valueLabel); TextField("", text: $m.newValue, prompt: Text(m.placeholder)) }
                        if m.newType == "comando" {
                            GridRow { Text("Atualizar"); Stepper("a cada \(m.newInterval) s", value: $m.newInterval, in: 5...3600, step: 5) }
                        }
                    }
                    HStack {
                        if !m.error.isEmpty { Text(m.error).foregroundColor(.red).font(.caption) }
                        Spacer()
                        Button("Criar widget") { m.addCustom() }.buttonStyle(.borderedProminent)
                    }
                }
            }
            .padding(20)
        }
    }

    @ViewBuilder func box<C: View>(_ title: String, _ note: String?, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            if let n = note { footnote(n) }
            VStack(alignment: .leading, spacing: 6) { content() }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.08)))
        }
    }
}

struct GalleryCard: View {
    @ObservedObject var m: SettingsModel
    let id: String
    let on: Bool
    let custom: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top) {
                Image(systemName: m.icon(id)).font(.title2).foregroundColor(.accentColor).frame(height: 26)
                Spacer()
                if custom {
                    Button { m.deleteCustom(id) } label: { Image(systemName: "trash") }.buttonStyle(.borderless).help("Apagar este widget")
                }
            }
            Text(m.title(id)).font(.headline).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            Text(m.desc(id)).font(.caption).foregroundColor(.secondary).lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if on {
                Button { m.remove(id) } label: { Label("Na ilha", systemImage: "checkmark") }.controlSize(.small).help("Clique para tirar")
            } else {
                Button { m.add(id) } label: { Label("Adicionar", systemImage: "plus") }.controlSize(.small).buttonStyle(.borderedProminent)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 150, maxHeight: 150, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(on ? 0.08 : 0.04)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(on ? Color.accentColor.opacity(0.6) : Color.primary.opacity(0.1)))
    }
}

struct ScreensPane: View {
    @ObservedObject var m: SettingsModel

    var body: some View {
        Form {
            Section {
                Toggle("Mostrar a ilha no topo da tela", isOn: m.bool("ilha_dinamica"))
                Picker("Mostrar em", selection: m.string("ilha_tela", "automatica")) {
                    Text("Tela com notch (automático)").tag("automatica")
                    Text("Tela principal (com a barra de menus)").tag("principal")
                }.pickerStyle(.radioGroup)
            } header: { Text("Onde fica a ilha") }
            Section("Telas conectadas") {
                ForEach(Array(NSScreen.screens.enumerated()), id: \.offset) { i, s in
                    LabeledContent {
                        Text(s.safeAreaInsets.top > 0 ? "com notch" : "sem notch").foregroundColor(.secondary)
                    } label: {
                        Label("\(s.localizedName)\(i == 0 ? " (principal)" : "")  ·  \(Int(s.frame.width))×\(Int(s.frame.height))", systemImage: s.safeAreaInsets.top > 0 ? "laptopcomputer" : "display")
                    }
                }
            }
        }
    }
}

struct AboutPane: View {
    @ObservedObject var m: SettingsModel
    @State private var diag = ""

    var body: some View {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
        Form {
            Section {
                HStack(spacing: 16) {
                    Image(nsImage: Mascot.image("happy", 0, skin: m.brain.skin)).resizable().interpolation(.none).frame(width: 64, height: 64)
                    VStack(alignment: .leading) {
                        Text("Claudinho").font(.title2.bold())
                        Text("Versão \(v) (\(Diag.buildStamp)) · ilha dinâmica para o Claude no Mac").foregroundColor(.secondary)
                    }
                }.padding(.vertical, 6)
            }
            Section {
                Text(diag).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack {
                    Button("Atualizar") { diag = Diag.shared.text(m.cfg, m.brain) }
                    Button("Atualizar o uso agora") {
                        m.brain.usageSvc.refresh(force: true)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { diag = Diag.shared.text(m.cfg, m.brain) }
                    }
                    Button("Copiar diagnóstico") {
                        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(Diag.shared.text(m.cfg, m.brain), forType: .string)
                    }
                    Button("Abrir o log") { NSWorkspace.shared.open(Paths.log) }
                }
            } header: { Text("Diagnóstico") } footer: {
                footnote("Se algo não funcionar, copie o diagnóstico e mande para quem está te ajudando. Não tem senha nem token aqui.")
            }
            Section("Arquivos") {
                HStack {
                    Button("Abrir config.json") { AppDelegate.openConfig() }
                    Button("Abrir pasta de dados") { NSWorkspace.shared.open(Paths.dataDir) }
                    Button("Recarregar configurações") { m.cfg.load(); m.brain.updateSkin(); m.changed() }
                }
            }
        }
        .onAppear { diag = Diag.shared.text(m.cfg, m.brain) }
    }
}

final class SettingsController {
    private var window: NSWindow?
    private var model: SettingsModel?
    let brain: Brain
    init(brain: Brain) { self.brain = brain }

    func show(_ pane: SettingsPane = .geral) {
        brain.collapse()
        if window == nil {
            let m = SettingsModel(brain: brain)
            model = m
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 640),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.title = "Ajustes do Claudinho"
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: SettingsView(m: m))
            w.center()
            window = w
        }
        model?.pane = pane
        model?.objectWillChange.send()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
