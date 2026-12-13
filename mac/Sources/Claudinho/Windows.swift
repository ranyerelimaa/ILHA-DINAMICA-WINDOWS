import AppKit
import SwiftUI
import Carbon.HIToolbox

// Janelas: a ilha (painel transparente no topo, por cima da barra de menus) e a caixinha de conversa.

final class IslandPanel: NSPanel {
    // painel "não ativador": pode receber cliques e virar chave sem tirar o foco do app em que você está
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

final class IslandHostingView<V: View>: NSHostingView<V> {
    var contextMenu: NSMenu?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        window?.makeKey()   // garante que o clique chega nos botões e gestos da ilha
        super.mouseDown(with: event)
    }
    override func rightMouseDown(with event: NSEvent) {
        if let m = contextMenu { NSMenu.popUpContextMenu(m, with: event, for: self) }
    }
}

final class IslandController {
    let brain: Brain
    let panel: IslandPanel
    let geo = IslandGeometry()
    private let host: IslandHostingView<IslandRoot>
    private var timer: Timer?
    private var lastOver = false
    static let maxW: CGFloat = 800
    /// altura do painel transparente (a ilha aberta nunca passa disso; se tiver muitos widgets, rola)
    static func panelHeight(_ screenH: CGFloat) -> CGFloat { min(screenH * 0.85, 900) }

    init(brain: Brain, menu: NSMenu, onDoubleClick: @escaping () -> Void) {
        self.brain = brain
        panel = IslandPanel(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 3)
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        host = IslandHostingView(rootView: IslandRoot(brain: brain, geo: geo, onDoubleClick: onDoubleClick))
        host.contextMenu = menu
        panel.contentView = host
        applySpaces()
        place()
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            self?.brain.notch = NotchGeometry.current(); self?.place()
        }
        timer = repeatEvery( 0.05) { [weak self] in self?.trackMouse() }
        // editando a ilha: um clique fora dela termina a edição (como nos widgets do Mac)
        NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self, self.brain.editing else { return }
            Log.write("Edição da ilha: clique fora, terminando")
            self.brain.stopEditing()
        }
        NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] e in
            if let self, self.brain.editing, e.window !== self.panel { Log.write("Edição da ilha: clique em outra janela, terminando"); self.brain.stopEditing() }
            else if let self, self.brain.editing { Log.write("Edição da ilha: clique na ilha em \(Int(e.locationInWindow.x)),\(Int(e.locationInWindow.y)) (ignora seta: \(self.panel.ignoresMouseEvents))") }
            return e
        }
    }

    /// Esconder em tela cheia: sem "fullScreenAuxiliary" o macOS não mostra a ilha nos apps em tela cheia.
    func applySpaces() {
        var b: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        if !brain.cfg.bool("nao_perturbe_tela_cheia") { b.insert(.fullScreenAuxiliary) }
        panel.collectionBehavior = b
    }

    func place() {
        guard let s = NotchGeometry.screen() else { return }
        let h = IslandController.panelHeight(s.frame.height)
        panel.setFrame(NSRect(x: s.frame.midX - IslandController.maxW / 2, y: s.frame.maxY - h, width: IslandController.maxW, height: h), display: true)
    }

    func setVisible(_ on: Bool) { if on { panel.orderFrontRegardless() } else { panel.orderOut(nil) } }

    /// a seta está em cima da ilha? (o resto do painel deixa os cliques passarem)
    private func trackMouse() {
        guard panel.isVisible else { return }
        let m = NSEvent.mouseLocation
        let f = panel.frame
        let sz = geo.size
        // ilha fechada: pelo menos a altura da barra de menus; e uns pontos acima do topo, porque a seta
        // "batida" no alto da tela fica exatamente na borda (y = topo), que um retângulo normal não conta
        let w = max(min(sz.width, f.width), 120)
        let h = min(max(sz.height, brain.notch.menuBar), f.height)
        var rect = NSRect(x: f.midX - w / 2 + brain.shake, y: f.maxY - h, width: w, height: h + 6)
        // ilha aberta: uma folga em volta, para ela não fechar quando a seta passa raspando na borda
        // a caminho de um botão do canto (como a engrenagem)
        if brain.mode != .compact { rect = rect.insetBy(dx: -22, dy: 0); rect.origin.y -= 22; rect.size.height += 22 }
        let over = rect.contains(m)
        if over != lastOver {
            lastOver = over
            if over { Diag.shared.hoverCount += 1; Diag.shared.lastHover = Date() }
            else if brain.mode == .expanded {
                Log.write("Seta saiu da ilha aberta em \(Int(m.x - f.minX)),\(Int(f.maxY - m.y)) (ilha \(Int(sz.width))x\(Int(sz.height)))")
            }
        }
        if panel.ignoresMouseEvents == over { panel.ignoresMouseEvents = !over }
        brain.setPointerOver(over)
    }
}

// ================= Caixinha de conversa =================

final class InputPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

final class InputModel: ObservableObject {
    @Published var text = ""
}

struct InputView: View {
    @ObservedObject var model: InputModel
    let submit: (String) -> Void
    let cancel: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Fale comigo! (Enter envia, Esc fecha)").font(.system(size: 11)).foregroundColor(Theme.muted)
            TextField("Pergunte algo, peça um lembrete, \"foco\", \"lembretes\"...", text: $model.text)
                .textFieldStyle(.plain).font(.system(size: 14)).foregroundColor(Theme.text)
                .focused($focused)
                .onSubmit { submit(model.text) }
                .onExitCommand { cancel() }
        }
        .padding(14)
        .frame(width: 460)
        .background(RoundedRectangle(cornerRadius: 18).fill(Theme.island))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.white.opacity(0.12)))
        .onAppear { focused = true }
    }
}

final class InputController: NSObject, NSWindowDelegate {
    let panel: InputPanel
    let model = InputModel()
    let brain: Brain
    private var draft = ""

    init(brain: Brain) {
        self.brain = brain
        panel = InputPanel(contentRect: NSRect(x: 0, y: 0, width: 460, height: 80), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        super.init()
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.delegate = self
        panel.contentView = NSHostingView(rootView: InputView(model: model, submit: { [weak self] t in self?.submit(t) }, cancel: { [weak self] in self?.close(keep: false) }))
    }

    func open(_ prefill: String = "") {
        model.text = prefill.isEmpty ? draft : prefill
        draft = ""
        guard let s = NotchGeometry.screen() else { return }
        let size = panel.contentView?.fittingSize ?? NSSize(width: 460, height: 80)
        let top = s.frame.maxY - max(brain.notch.height, brain.notch.menuBar) - 46
        panel.setFrame(NSRect(x: s.frame.midX - size.width / 2, y: top - size.height, width: size.width, height: size.height), display: true)
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    private func submit(_ t: String) {
        let s = t.trimmingCharacters(in: .whitespacesAndNewlines)
        close(keep: false)
        if !s.isEmpty { brain.handleInput(s) }
    }

    func close(keep: Bool) {
        if keep && !model.text.trimmingCharacters(in: .whitespaces).isEmpty {
            draft = model.text
            brain.say("Guardei o que você escreveu. É só me chamar de novo!", mood: "think", secs: 3)
        }
        model.text = ""
        panel.orderOut(nil)
    }

    // clicou fora: guarda o rascunho
    func windowDidResignKey(_ notification: Notification) { if panel.isVisible { close(keep: true) } }
}

// ================= Atalho global ⌃⌥C =================

final class Hotkey {
    private var ref: EventHotKeyRef?
    private static var action: (() -> Void)?

    init?(action: @escaping () -> Void) {
        Hotkey.action = action
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async { Hotkey.action?() }
            return OSStatus(noErr)
        }, 1, &spec, nil, nil)
        let id = EventHotKeyID(signature: OSType(0x434C4448), id: 1)   // "CLDH"
        let st = RegisterEventHotKey(UInt32(kVK_ANSI_C), UInt32(controlKey | optionKey), id, GetApplicationEventTarget(), 0, &ref)
        if st != OSStatus(noErr) { Log.write("Atalho ⌃⌥C já está em uso por outro programa"); return nil }
    }
}
