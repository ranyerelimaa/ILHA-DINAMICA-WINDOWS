import AppKit
import SwiftUI

// Janela "Personalizar a ilha": mostrar/ocultar o Claudinho, escolher e ordenar os widgets e criar os seus.

struct WidgetRow: Identifiable, Equatable {
    let id: String
    var title: String
    var on: Bool
    var custom: Bool
}

final class SettingsModel: ObservableObject {
    let brain: Brain
    @Published var showCharacter: Bool
    @Published var leftSide: String
    @Published var textUnderNotch: Bool
    @Published var rows: [WidgetRow] = []
    @Published var customs: [CustomWidget]
    // formulário de novo widget
    @Published var newName = ""
    @Published var newType = "comando"
    @Published var newValue = ""
    @Published var newInterval = 60
    @Published var error = ""

    var cfg: Config { brain.cfg }

    init(brain: Brain) {
        self.brain = brain
        showCharacter = brain.cfg.showCharacter
        leftSide = brain.cfg.string("ilha_compacta_esquerda", "personagem")
        textUnderNotch = brain.cfg.bool("ilha_texto_compacto")
        customs = brain.cfg.customWidgets
        rebuildRows()
    }

    /// ligados primeiro (na ordem da ilha), depois os desligados
    func rebuildRows() {
        let on = cfg.widgetIds
        var all: [(String, String, Bool)] = HoverWidget.allCases.map { ($0.rawValue, $0.title, false) }
        all += customs.map { c in (c.id, "\(c.nome)  ·  \(tipoName(c.tipo))", true) }
        var r: [WidgetRow] = []
        for id in on { if let a = all.first(where: { $0.0 == id }) { r.append(WidgetRow(id: a.0, title: a.1, on: true, custom: a.2)) } }
        for a in all where !on.contains(a.0) { r.append(WidgetRow(id: a.0, title: a.1, on: false, custom: a.2)) }
        rows = r
    }

    func tipoName(_ t: String) -> String { CustomWidget.tipos.first { $0.0 == t }?.1 ?? t }

    func save() {
        cfg.set("mostrar_personagem", showCharacter)
        cfg.set("ilha_compacta_esquerda", leftSide)
        cfg.set("ilha_texto_compacto", textUnderNotch)
        cfg.setCustomWidgets(customs)
        cfg.setWidgetIds(rows.filter { $0.on }.map { $0.id })
        brain.widgetsChanged()
        NotificationCenter.default.post(name: .claudinhoAppearanceChanged, object: nil)
    }

    func toggle(_ id: String) {
        guard let i = rows.firstIndex(where: { $0.id == id }) else { return }
        rows[i].on.toggle()
        // quem liga vai para o fim da lista dos ligados
        let r = rows.remove(at: i)
        let lastOn = rows.lastIndex(where: { $0.on }).map { $0 + 1 } ?? 0
        rows.insert(r, at: lastOn)
        save()
    }

    func move(_ from: IndexSet, _ to: Int) { rows.move(fromOffsets: from, toOffset: to); save() }

    func moveStep(_ id: String, _ d: Int) {
        guard let i = rows.firstIndex(where: { $0.id == id }) else { return }
        let j = i + d
        guard j >= 0, j < rows.count else { return }
        rows.swapAt(i, j); save()
    }

    func addCustom() {
        let n = newName.trimmingCharacters(in: .whitespaces), v = newValue.trimmingCharacters(in: .whitespaces)
        if n.isEmpty { error = "Dê um nome para o widget."; return }
        if v.isEmpty { error = "Preencha o \(newType == "comando" ? "comando" : (newType == "link" ? "endereço" : (newType == "app" ? "nome do app" : "texto")))."; return }
        if customs.contains(where: { $0.nome == n }) { error = "Já existe um widget com esse nome."; return }
        error = ""
        let w = CustomWidget(nome: n, tipo: newType, valor: v, intervalo: max(5, newInterval))
        customs.append(w)
        cfg.setCustomWidgets(customs)
        var ids = cfg.widgetIds; ids.append(w.id); cfg.setWidgetIds(ids)
        newName = ""; newValue = ""
        rebuildRows(); save()
    }

    func deleteCustom(_ id: String) {
        customs.removeAll { $0.id == id }
        rows.removeAll { $0.id == id }
        save()
    }

    func restoreDefaults() {
        cfg.setWidgetIds(HoverWidget.defaults.map { $0.rawValue })
        rebuildRows(); save()
    }
}

extension Notification.Name { static let claudinhoAppearanceChanged = Notification.Name("claudinhoAppearanceChanged") }

struct SettingsView: View {
    @ObservedObject var m: SettingsModel

    var placeholder: String {
        switch m.newType {
        case "comando": return "ex.: pmset -g batt | tail -1   ou   curl -s wttr.in/?format=3"
        case "link": return "ex.: github.com/ranyerelimaa"
        case "app": return "ex.: Notas, Safari, Visual Studio Code"
        default: return "ex.: Foco no projeto X esta semana!"
        }
    }

    var body: some View {
        Form {
            Section("Aparência") {
                Toggle("Mostrar o Claudinho (personagem)", isOn: $m.showCharacter).onChange(of: m.showCharacter) { _ in m.save() }
                Picker("Lado esquerdo da ilha fechada", selection: $m.leftSide) {
                    Text("Claudinho").tag("personagem")
                    Text("Hora").tag("relogio")
                    Text("Bateria").tag("bateria")
                    Text("Clima").tag("clima")
                    Text("CPU").tag("cpu")
                    Text("Nada").tag("nada")
                }.onChange(of: m.leftSide) { _ in m.save() }
                Toggle("Linha de texto embaixo do notch (status, dicas, notícias)", isOn: $m.textUnderNotch).onChange(of: m.textUnderNotch) { _ in m.save() }
            }

            Section {
                List {
                    ForEach(m.rows) { r in
                        HStack(spacing: 8) {
                            Image(systemName: "line.3.horizontal").foregroundColor(.secondary)
                            Toggle(isOn: Binding(get: { r.on }, set: { _ in m.toggle(r.id) })) { Text(r.title) }
                            Spacer()
                            Button { m.moveStep(r.id, -1) } label: { Image(systemName: "chevron.up") }.buttonStyle(.borderless)
                            Button { m.moveStep(r.id, 1) } label: { Image(systemName: "chevron.down") }.buttonStyle(.borderless)
                            if r.custom {
                                Button { m.deleteCustom(r.id) } label: { Image(systemName: "trash") }.buttonStyle(.borderless).help("Apagar este widget")
                            }
                        }
                    }
                    .onMove { m.move($0, $1) }
                }
                .frame(minHeight: 260)
                Button("Restaurar os widgets padrão") { m.restoreDefaults() }
            } header: {
                Text("Widgets ao passar a seta")
            } footer: {
                Text("Marque os que quer ver e arraste (ou use as setas) para mudar a ordem. A ilha atualiza na hora.")
                    .font(.caption).foregroundColor(.secondary)
            }

            Section {
                TextField("Nome", text: $m.newName)
                Picker("Tipo", selection: $m.newType) {
                    ForEach(CustomWidget.tipos, id: \.0) { t in Text(t.1).tag(t.0) }
                }
                TextField(m.newType == "comando" ? "Comando" : (m.newType == "link" ? "Endereço" : (m.newType == "app" ? "Nome do app" : "Texto")), text: $m.newValue, prompt: Text(placeholder))
                if m.newType == "comando" {
                    Stepper("Atualizar a cada \(m.newInterval) s", value: $m.newInterval, in: 5...3600, step: 5)
                }
                HStack {
                    if !m.error.isEmpty { Text(m.error).foregroundColor(.red).font(.caption) }
                    Spacer()
                    Button("Adicionar widget") { m.addCustom() }.keyboardShortcut(.defaultAction)
                }
            } header: {
                Text("Criar um widget seu")
            } footer: {
                Text("Comando: mostra as 3 primeiras linhas do que o comando imprime (roda no zsh, só enquanto a ilha está aberta). Link e app: um botão que abre. Também dá para editar tudo em widgets_personalizados no config.json.")
                    .font(.caption).foregroundColor(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 560, height: 720)
    }
}

final class SettingsController {
    private var window: NSWindow?
    let brain: Brain
    init(brain: Brain) { self.brain = brain }

    func show() {
        let model = SettingsModel(brain: brain)
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 720), styleMask: [.titled, .closable, .miniaturizable],
                             backing: .buffered, defer: false)
            w.title = "Personalizar a ilha"
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        window?.contentView = NSHostingView(rootView: SettingsView(m: model))
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
