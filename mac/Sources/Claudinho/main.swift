import AppKit

// Ponto de entrada. "--hook <tipo>" = chamado pelos hooks do Claude Code (sem abrir janela nenhuma).
let args = CommandLine.arguments
if let i = args.firstIndex(of: "--hook") {
    exit(Hook.run(i + 1 < args.count ? args[i + 1] : "stop"))
}
if let i = args.firstIndex(of: "--gerar-icone"), i + 1 < args.count {
    // ícone do app: o Claudinho em pixel art, 1024x1024, fundo arredondado escuro
    let side = 1024
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .none
    NSColor.clear.set(); NSRect(x: 0, y: 0, width: side, height: side).fill()
    NSColor(srgbRed: 0.08, green: 0.08, blue: 0.1, alpha: 1).set()
    NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185).fill()
    let cell = 44
    let ox = (side - 16 * cell) / 2, oy = (side - 16 * cell) / 2
    for p in Mascot.build("happy", 0, skin: "") where p.x >= 0 && p.x < 16 && p.y >= 0 && p.y < 16 {
        p.c.ns.set()
        NSRect(x: ox + p.x * cell, y: oy + (15 - p.y) * cell, width: cell, height: cell).fill()
    }
    NSGraphicsContext.restoreGraphicsState()
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: args[i + 1]))
    exit(0)
}
if args.contains("--autoteste") {
    // checagens rápidas sem abrir janela (usadas no GitHub Actions)
    var falhas = 0
    let f = DateFormatter(); f.dateFormat = "dd/MM HH:mm"
    for frase in ["me lembra em 20 min de tirar o bolo", "me lembra às 15:30 de ligar pro banco", "dia 26 de dezembro provas, me lembre até eu dizer que fiz",
                  "timer 10 minutos", "amanhã às 9h reunião", "me lembra de nada"] {
        if let r = ReminderParser.parse(frase) {
            print("lembrete: '\(frase)' -> \(f.string(from: r.quando)) | \(r.texto) | persistente=\(r.persistente)")
        } else { print("lembrete: '\(frase)' -> (sem horário)") }
    }
    for mood in ["happy", "focus", "worried", "tired", "love", "surprise", "dance", "walk", "sit", "sitsleepy", "desk", "yawn", "think", "knock", "look"] {
        for skin in ["", "natal", "ano-novo", "carnaval", "pascoa", "junina", "independencia", "criancas", "aniversario", "halloween"] {
            for fr in 0..<8 where Mascot.build(mood, fr, skin: skin).isEmpty { print("ERRO: mascote vazio \(mood) \(skin)"); falhas += 1 }
        }
    }
    print("páscoa 2027: \(Calendar2.easter(2027)) | skin hoje: '\(Calendar2.calendarSkin(Date()))'")
    print("reset: \(formatReset(Date().addingTimeInterval(3 * 3600 + 120)))")
    exit(falhas == 0 ? 0 : 1)
}
if let i = args.firstIndex(of: "--seta-no-topo") {
    // teste do GitHub Actions: põe a seta no meio do topo da tela, em cima da ilha (como uma pessoa faria)
    let b = CGDisplayBounds(CGMainDisplayID())
    let y = i + 1 < args.count ? Double(args[i + 1]) ?? 3 : 3
    let dx = i + 2 < args.count ? Double(args[i + 2]) ?? 0 : 0
    let p = CGPoint(x: b.midX + dx, y: b.minY + y)
    CGWarpMouseCursorPosition(p)
    CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
    exit(0)
}
if let i = args.firstIndex(of: "--icone-barra"), i + 1 < args.count {
    // prévia do ícone da barra sem o personagem (usada no CI): 3 tamanhos de uso, ampliado 6x, fundo claro e escuro
    let pcts: [Int?] = [nil, 35, 80, 95]
    let scale: CGFloat = 6, cell: CGFloat = 18 * scale + 24
    let out = NSImage(size: NSSize(width: cell * CGFloat(pcts.count), height: cell * 2), flipped: false) { _ in
        for (row, dark) in [true, false].enumerated() {
            (dark ? NSColor(white: 0.12, alpha: 1) : NSColor(white: 0.94, alpha: 1)).setFill()
            NSRect(x: 0, y: CGFloat(row) * cell, width: cell * CGFloat(pcts.count), height: cell).fill()
            for (k, p) in pcts.enumerated() {
                let ic = AppDelegate.sparkIcon(five: p)
                ic.draw(in: NSRect(x: CGFloat(k) * cell + 12, y: CGFloat(row) * cell + 12, width: 18 * scale, height: 18 * scale))
            }
        }
        return true
    }
    if let tiff = out.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: args[i + 1]))
    }
    exit(0)
}
if args.contains("--instalar-hooks") {
    print(Hook.install())
    exit(0)
}

// só uma cópia aberta por vez
if let id = Bundle.main.bundleIdentifier,
   NSRunningApplication.runningApplications(withBundleIdentifier: id).contains(where: { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }) {
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)   // sem ícone no Dock: mora na barra de menus e na ilha
app.run()
