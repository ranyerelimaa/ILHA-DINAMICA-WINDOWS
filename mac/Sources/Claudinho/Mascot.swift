import AppKit

// Desenho do Claudinho numa grade 16x16 (mesmo desenho da versão Windows).

struct RGB: Hashable {
    let r: UInt8, g: UInt8, b: UInt8
    init(_ r: UInt8, _ g: UInt8, _ b: UInt8) { self.r = r; self.g = g; self.b = b }
    var ns: NSColor { NSColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1) }
}

enum Pal {
    static let body = RGB(217, 119, 87), dark = RGB(30, 30, 30), sweat = RGB(110, 198, 255), z = RGB(235, 235, 235)
    static let heart = RGB(255, 80, 110), bang = RGB(255, 210, 60), bodyDark = RGB(170, 85, 60)
    static let wood = RGB(160, 110, 65), woodDark = RGB(115, 75, 45), screen = RGB(35, 55, 95)
    static let code1 = RGB(110, 220, 130), code2 = RGB(240, 180, 90), keys = RGB(185, 185, 195)
    static let red = RGB(210, 40, 45), redDark = RGB(150, 25, 35), snow = RGB(248, 248, 248), gold = RGB(250, 200, 40)
    static let green = RGB(20, 150, 70), blue = RGB(40, 80, 200), pink = RGB(250, 150, 180)
    static let straw = RGB(225, 185, 95), strawDark = RGB(180, 135, 60), patch = RGB(70, 110, 190), pole = RGB(120, 90, 60)
    static let witch = RGB(70, 35, 95), orange = RGB(245, 130, 30)
    static let conf1 = RGB(240, 60, 120), conf2 = RGB(60, 170, 240), conf3 = RGB(255, 215, 50), conf4 = RGB(120, 220, 90)
}

struct Px { let x: Int, y: Int, c: RGB }

enum Mascot {
    static func build(_ mood: String, _ f: Int, skin: String) -> [Px] {
        var px: [Px] = []
        func add(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ c: RGB) {
            guard w > 0, h > 0 else { return }
            for i in 0..<w { for j in 0..<h { px.append(Px(x: x + i, y: y + j, c: c)) } }
        }
        func pick(_ a: [Int]) -> Int { a[((f % a.count) + a.count) % a.count] }
        var dx = 0, dy = 0
        switch mood {
        case "happy": dy = pick([0, -1, -2, -1])
        case "focus": dx = pick([0, 1, 0, -1])
        case "worried": dx = pick([-1, 1, -1, 1])
        case "tired": dy = 1
        case "love": dy = pick([0, -2, -3, -2, 0, -1, -2, -1])
        case "surprise": dy = pick([0, -2, -1, 0, 0, 0, 0, 0])
        case "dance": dx = pick([-1, 0, 1, 0]); dy = pick([0, -1])
        case "walk", "walksweat": dy = pick([0, -1])
        case "walktired": dy = pick([1, 2])
        case "sit": dy = 2
        case "sitsleepy": dy = 2 + pick([0, 0, 0, 1, 1, 1, 0, 0])
        case "desk": dx = -3; dy = pick([0, 0, 0, 0, 0, 0, -1, 0])
        case "yawn": dy = pick([0, 0, -1, -1, -1, 0, 0, 0])
        default: break
        }
        let isSit = mood == "sit" || mood == "sitsleepy" || mood == "desk"
        let isWalk = mood.hasPrefix("walk")
        // corpo
        let bodyH = mood == "tired" ? 7 : 8
        add(3 + dx, 4 + dy + (8 - bodyH), 10, bodyH, Pal.body)
        // pernas
        if !isSit {
            for lx in [4, 6, 9, 11] {
                var h = 2; var legY = 12 + dy
                if mood == "focus" || isWalk {
                    if ((lx == 4 || lx == 9) && f % 2 == 0) || ((lx == 6 || lx == 11) && f % 2 == 1) { h = 1 }
                }
                if mood == "tired" { h = 1; legY = 13 }
                if legY + h > 16 { h = 16 - legY }
                add(lx + dx, legY, 1, h, Pal.body)
            }
        }
        // braços
        if isWalk {
            if f % 2 == 0 { add(1, 6 + dy, 2, 2, Pal.body); add(13, 8 + dy, 2, 2, Pal.body) }
            else { add(1, 8 + dy, 2, 2, Pal.body); add(13, 6 + dy, 2, 2, Pal.body) }
        } else if mood == "desk" {
            // mãozinhas desenhadas junto com a mesa
        } else if mood == "knock" {
            add(1, 7 + dy, 2, 2, Pal.body)
            if f % 2 == 0 { add(13, 3 + dy, 1, 4, Pal.body); add(13, 2 + dy, 2, 2, Pal.body) }
        } else if isSit {
            add(1, 9 + dy, 2, 2, Pal.body); add(13, 9 + dy, 2, 2, Pal.body)
        } else if mood == "yawn" {
            if f % 8 >= 2 && f % 8 <= 4 { add(2, 2 + dy, 1, 4, Pal.body); add(13, 2 + dy, 1, 4, Pal.body) }
            else { add(1, 8 + dy, 2, 2, Pal.body); add(13, 8 + dy, 2, 2, Pal.body) }
        } else if mood == "think" {
            add(1, 7 + dy, 2, 2, Pal.body); add(11, 10 + dy, 2, 2, Pal.body)
        } else if mood == "love" || mood == "surprise" {
            add(2 + dx, 2 + dy, 1, 4, Pal.body); add(13 + dx, 2 + dy, 1, 4, Pal.body)
        } else if mood == "dance" {
            if f % 2 == 0 { add(2 + dx, 2 + dy, 1, 4, Pal.body); add(13 + dx, 8 + dy, 2, 2, Pal.body) }
            else { add(1 + dx, 8 + dy, 2, 2, Pal.body); add(13 + dx, 2 + dy, 1, 4, Pal.body) }
        } else if mood == "happy" {
            if f % 2 == 0 { add(2, 2 + dy, 1, 4, Pal.body); add(13, 8 + dy, 2, 2, Pal.body) }
            else { add(1, 8 + dy, 2, 2, Pal.body); add(13, 2 + dy, 1, 4, Pal.body) }
        } else if mood == "tired" {
            add(1 + dx, 10 + dy, 2, 2, Pal.body); add(13 + dx, 10 + dy, 2, 2, Pal.body)
        } else {
            add(1 + dx, 7 + dy, 2, 2, Pal.body); add(13 + dx, 7 + dy, 2, 2, Pal.body)
        }
        // rosto
        switch mood {
        case "happy":
            if f % 8 == 7 { add(5 + dx, 7 + dy, 2, 1, Pal.dark); add(9 + dx, 7 + dy, 2, 1, Pal.dark) }
            else { add(5 + dx, 6 + dy, 1, 2, Pal.dark); add(10 + dx, 6 + dy, 1, 2, Pal.dark) }
            add(6 + dx, 9 + dy, 4, 1, Pal.dark); add(5 + dx, 8 + dy, 1, 1, Pal.dark); add(10 + dx, 8 + dy, 1, 1, Pal.dark)
        case "focus":
            let look = dx >= 0 ? 1 : 0
            add(5 + dx + look, 6 + dy, 1, 2, Pal.dark); add(9 + dx + look, 6 + dy, 1, 2, Pal.dark)
            add(7 + dx, 9 + dy, 2, 1, Pal.dark)
        case "worried":
            add(5 + dx, 6 + dy, 2, 2, Pal.dark); add(9 + dx, 6 + dy, 2, 2, Pal.dark)
            add(7 + dx, 9 + dy, 2, 2, Pal.dark)
            add(14, 1 + (f % 3), 1, 2, Pal.sweat)
        case "tired":
            add(4, 8 + dy, 3, 1, Pal.dark); add(9, 8 + dy, 3, 1, Pal.dark)
            let zy = 2 - (f % 3)
            add(11, zy, 4, 1, Pal.z); add(13, zy + 1, 1, 1, Pal.z); add(12, zy + 2, 1, 1, Pal.z); add(11, zy + 3, 4, 1, Pal.z)
        case "love":
            add(4 + dx, 7 + dy, 1, 1, Pal.dark); add(5 + dx, 6 + dy, 1, 1, Pal.dark); add(6 + dx, 7 + dy, 1, 1, Pal.dark)
            add(9 + dx, 7 + dy, 1, 1, Pal.dark); add(10 + dx, 6 + dy, 1, 1, Pal.dark); add(11 + dx, 7 + dy, 1, 1, Pal.dark)
            add(6 + dx, 9 + dy, 4, 1, Pal.dark)
            let hy = 2 - (f % 3)
            add(12, hy, 1, 1, Pal.heart); add(14, hy, 1, 1, Pal.heart); add(12, hy + 1, 3, 1, Pal.heart); add(13, hy + 2, 1, 1, Pal.heart)
        case "surprise":
            add(5 + dx, 6 + dy, 2, 2, Pal.dark); add(9 + dx, 6 + dy, 2, 2, Pal.dark)
            add(7 + dx, 9 + dy, 2, 2, Pal.dark)
            add(15, 0, 1, 3, Pal.bang); add(15, 4, 1, 1, Pal.bang)
        case "dance":
            add(5 + dx, 6 + dy, 1, 2, Pal.dark); add(10 + dx, 6 + dy, 1, 2, Pal.dark)
            add(6 + dx, 9 + dy, 4, 1, Pal.dark); add(5 + dx, 8 + dy, 1, 1, Pal.dark); add(10 + dx, 8 + dy, 1, 1, Pal.dark)
            let nx = pick([0, 12, 0, 1]); let ny = 1 - (f % 2)
            add(nx + 1, ny, 1, 3, Pal.z); add(nx, ny + 2, 1, 1, Pal.z); add(nx + 2, ny, 1, 1, Pal.z)
        case "walk":
            if f % 8 == 5 { add(6, 7 + dy, 2, 1, Pal.dark); add(10, 7 + dy, 2, 1, Pal.dark) }
            else { add(7, 6 + dy, 1, 2, Pal.dark); add(11, 6 + dy, 1, 2, Pal.dark) }
            add(8, 9 + dy, 3, 1, Pal.dark)
        case "walksweat":
            add(6, 6 + dy, 2, 2, Pal.dark); add(10, 6 + dy, 2, 2, Pal.dark)
            add(8, 9 + dy, 2, 2, Pal.dark)
            add(1, 1 + (f % 3), 1, 2, Pal.sweat); add(0, 3 + (f % 2), 1, 1, Pal.sweat)
        case "walktired":
            add(5, 8 + dy, 3, 1, Pal.dark); add(10, 8 + dy, 2, 1, Pal.dark)
            add(8, 10 + dy, 2, 1, Pal.dark)
        case "sit":
            if f % 8 == 7 { add(5, 7 + dy, 2, 1, Pal.dark); add(9, 7 + dy, 2, 1, Pal.dark) }
            else { add(5, 6 + dy, 1, 2, Pal.dark); add(10, 6 + dy, 1, 2, Pal.dark) }
            add(7, 9 + dy, 2, 1, Pal.dark)
        case "desk":
            if f % 8 == 4 { add(4 + dx, 7 + dy, 2, 1, Pal.dark); add(9 + dx, 7 + dy, 2, 1, Pal.dark) }
            else { add(6 + dx, 6 + dy, 1, 2, Pal.dark); add(11 + dx, 6 + dy, 1, 2, Pal.dark) }
            // mesa
            add(0, 11, 16, 1, Pal.wood); add(0, 12, 16, 1, Pal.woodDark)
            add(1, 13, 1, 3, Pal.woodDark); add(14, 13, 1, 3, Pal.woodDark)
            // monitor com código passando
            add(10, 3, 6, 6, Pal.dark)
            add(11, 4, 4, 4, Pal.screen)
            let cols = [Pal.code1, Pal.code2, Pal.snow, Pal.code1]
            for r in 0..<4 { var w = 1 + ((f + r * 3) % 4); if w > 4 { w = 4 }; add(11, 4 + r, w, 1, cols[(f + r) % 4]) }
            add(12, 9, 2, 1, Pal.dark); add(11, 10, 4, 1, Pal.dark)
            // teclado e mãozinhas digitando
            add(5, 10, 5, 1, Pal.keys)
            if f % 2 == 0 { add(5, 9, 2, 1, Pal.body); add(8, 10, 2, 1, Pal.body) } else { add(5, 10, 2, 1, Pal.body); add(8, 9, 2, 1, Pal.body) }
            // canequinha de café
            add(0, 9, 2, 2, Pal.snow); add(2, 9, 1, 1, Pal.snow)
        case "knock":
            add(5, 6 + dy, 2, 1, Pal.dark); add(6, 7 + dy, 1, 1, Pal.dark); add(9, 6 + dy, 2, 1, Pal.dark); add(9, 7 + dy, 1, 1, Pal.dark)
            add(6, 9 + dy, 3, 1, Pal.dark)
            if f % 2 == 1 {
                add(11, 6 + dy, 3, 1, Pal.dark); add(11, 11 + dy, 3, 1, Pal.dark)
                add(10, 7 + dy, 1, 4, Pal.dark); add(14, 7 + dy, 1, 4, Pal.dark)
                add(11, 7 + dy, 3, 4, Pal.body)
                add(11, 8 + dy, 1, 1, Pal.bodyDark); add(13, 8 + dy, 1, 1, Pal.bodyDark); add(12, 9 + dy, 1, 1, Pal.bodyDark)
                add(15, 4 + dy, 1, 1, Pal.bang); add(15, 12 + dy, 1, 1, Pal.bang); add(9, 4 + dy, 1, 1, Pal.bang)
                add(15, 7 + dy, 1, 3, Pal.z)
            }
        case "sitsleepy":
            if f % 8 >= 3 && f % 8 <= 5 { add(4, 7 + dy, 3, 1, Pal.dark); add(9, 7 + dy, 3, 1, Pal.dark) }
            else { add(5, 7 + dy, 2, 1, Pal.dark); add(9, 7 + dy, 2, 1, Pal.dark); add(5, 6 + dy, 2, 1, Pal.body) }
            add(7, 9 + dy, 2, 1, Pal.dark)
        case "yawn":
            add(4, 7 + dy, 3, 1, Pal.dark); add(9, 7 + dy, 3, 1, Pal.dark)
            let ph = f % 8
            if ph >= 1 && ph <= 5 {
                let mh = (ph >= 2 && ph <= 4) ? 3 : 2
                add(7, 9 + dy, 2, mh, Pal.dark)
                if ph == 3 { add(13, 5 + dy, 1, 1, Pal.sweat) }
            } else { add(7, 10 + dy, 2, 1, Pal.dark) }
        case "think":
            add(6, 5 + dy, 1, 2, Pal.dark); add(11, 5 + dy, 1, 2, Pal.dark)
            add(7, 9 + dy, 3, 1, Pal.dark)
            var k = 0
            while k <= (f % 4) && k < 3 { add(9 + k * 2, 1, 1, 1, Pal.z); k += 1 }
        default:
            let look = pick([0, 1, 0, -1])
            add(5 + look, 6 + dy, 1, 2, Pal.dark); add(10 + look, 6 + dy, 1, 2, Pal.dark)
        }
        // ---- skins de datas comemorativas ----
        let top = 4 + dy + (8 - bodyH); let x0 = dx
        func confetti() {
            let cs = [Pal.conf1, Pal.conf2, Pal.conf3, Pal.conf4]
            add(1, (f + 0) % 6, 1, 1, cs[0]); add(14, (f + 3) % 6, 1, 1, cs[1])
            add(0, (f + 1) % 6 + 2, 1, 1, cs[2]); add(15, (f + 4) % 6 + 1, 1, 1, cs[3])
        }
        switch skin {
        case "natal":
            add(3 + x0, top, 10, 1, Pal.snow)
            add(4 + x0, top - 1, 8, 1, Pal.red); add(4 + x0, top - 1, 2, 1, Pal.redDark)
            add(5 + x0, top - 2, 6, 1, Pal.red); add(5 + x0, top - 2, 1, 1, Pal.redDark)
            add(7 + x0, top - 3, 4, 1, Pal.red)
            add(10 + x0, top - 4, 2, 1, Pal.red)
            add(12 + x0, top - 5, 2, 2, Pal.snow)
        case "ano-novo":
            add(5 + x0, top - 1, 6, 1, Pal.conf2)
            add(6 + x0, top - 2, 4, 1, Pal.conf3)
            add(6 + x0, top - 3, 4, 1, Pal.conf2)
            add(7 + x0, top - 4, 2, 1, Pal.conf3)
            add(7 + x0, top - 5, 2, 1, Pal.gold)
            confetti()
        case "carnaval":
            add(3 + x0, top, 10, 1, Pal.gold)
            for k in stride(from: 4, through: 12, by: 2) { add(k + x0, top, 1, 1, Pal.conf1) }
            add(4 + x0, top - 4, 1, 4, Pal.green); add(4 + x0, top - 5, 1, 1, Pal.gold)
            add(7 + x0, top - 5, 2, 5, Pal.conf1); add(7 + x0, top - 6, 2, 1, Pal.gold)
            add(11 + x0, top - 4, 1, 4, Pal.conf2); add(11 + x0, top - 5, 1, 1, Pal.gold)
            confetti()
        case "pascoa":
            add(4 + x0, top - 5, 2, 5, Pal.snow); add(5 + x0, top - 4, 1, 3, Pal.pink)
            if f % 4 == 2 { add(10 + x0, top - 3, 2, 3, Pal.snow); add(12 + x0, top - 4, 2, 2, Pal.snow); add(10 + x0, top - 2, 1, 1, Pal.pink) }
            else { add(10 + x0, top - 5, 2, 5, Pal.snow); add(10 + x0, top - 4, 1, 3, Pal.pink) }
        case "junina":
            add(1 + x0, top, 14, 1, Pal.straw)
            for k in stride(from: 2, through: 13, by: 3) { add(k + x0, top, 1, 1, Pal.strawDark) }
            add(4 + x0, top - 1, 8, 1, Pal.red)
            add(4 + x0, top - 3, 8, 2, Pal.straw)
            add(5 + x0, top - 2, 1, 1, Pal.strawDark); add(8 + x0, top - 3, 1, 1, Pal.strawDark)
            add(9 + x0, top - 3, 2, 2, Pal.patch)
        case "independencia":
            add(3 + x0, top, 10, 1, Pal.green)
            for k in stride(from: 4, through: 12, by: 2) { add(k + x0, top, 1, 1, Pal.gold) }
            add(11 + x0, top - 4, 1, 4, Pal.pole)
            let wave = f % 2 == 0 ? 0 : 1
            add(12 + x0, top - 4 + wave, 4, 3, Pal.green)
            add(12 + x0, top - 3 + wave, 1, 1, Pal.gold); add(15 + x0, top - 3 + wave, 1, 1, Pal.gold)
            add(13 + x0, top - 3 + wave, 2, 1, Pal.blue)
        case "criancas":
            add(5 + x0, top - 1, 3, 1, Pal.conf1); add(8 + x0, top - 1, 3, 1, Pal.blue)
            add(6 + x0, top - 2, 2, 1, Pal.gold); add(8 + x0, top - 2, 2, 1, Pal.green)
            add(11 + x0, top - 1, 2, 1, Pal.conf1)
            add(7 + x0, top - 3, 2, 1, Pal.dark)
            if f % 2 == 0 { add(4 + x0, top - 4, 4, 1, Pal.conf1); add(8 + x0, top - 4, 4, 1, Pal.blue) }
            else { add(7 + x0, top - 4, 2, 1, Pal.gold) }
        case "aniversario":
            add(5 + x0, top - 1, 6, 1, Pal.conf1)
            add(6 + x0, top - 2, 4, 1, Pal.conf1)
            add(6 + x0, top - 3, 4, 1, Pal.conf1)
            add(7 + x0, top - 4, 2, 1, Pal.conf1)
            add(6 + x0, top - 1, 1, 1, Pal.snow); add(9 + x0, top - 1, 1, 1, Pal.snow)
            add(8 + x0, top - 2, 1, 1, Pal.snow); add(7 + x0, top - 3, 1, 1, Pal.snow)
            add(6 + x0, top - 6, 4, 2, Pal.gold)
            add(3 + x0, top, 1, 1, Pal.dark); add(12 + x0, top, 1, 1, Pal.dark)
            confetti()
        case "halloween":
            add(1 + x0, top, 14, 1, Pal.witch)
            add(5 + x0, top - 1, 6, 1, Pal.orange); add(7 + x0, top - 1, 2, 1, Pal.gold)
            add(5 + x0, top - 2, 6, 1, Pal.witch)
            add(6 + x0, top - 3, 4, 1, Pal.witch)
            add(7 + x0, top - 4, 3, 1, Pal.witch)
            add(9 + x0, top - 5, 2, 1, Pal.witch)
            add(11 + x0, top - 6, 1, 1, Pal.witch)
        default: break
        }
        return px
    }

    private static var cache: [String: NSImage] = [:]

    /// Imagem 16x16 do Claudinho (use com interpolação desligada para ficar nítido).
    static func image(_ mood: String, _ f: Int, skin: String) -> NSImage {
        let fr = ((f % 8) + 8) % 8
        let key = "\(mood)-\(fr)-\(skin)"
        if let img = cache[key] { return img }
        let scale = 4
        let side = 16 * scale
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                   bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.clear.set()
        NSRect(x: 0, y: 0, width: side, height: side).fill()
        let off = skin.isEmpty ? 0 : 2   // com chapéu, desce 2 pixels para o chapéu caber
        for p in build(mood, fr, skin: skin) {
            let y = p.y + off
            guard p.x >= 0, p.x < 16, y >= 0, y < 16 else { continue }
            p.c.ns.set()
            NSRect(x: p.x * scale, y: (15 - y) * scale, width: scale, height: scale).fill()
        }
        NSGraphicsContext.restoreGraphicsState()
        let img = NSImage(size: NSSize(width: 16, height: 16))
        img.addRepresentation(rep)
        if cache.count > 400 { cache.removeAll() }
        cache[key] = img
        return img
    }
}

// ================= Datas comemorativas e aniversários =================

enum Calendar2 {
    static let cal: Calendar = {
        var c = Calendar(identifier: .gregorian); c.locale = Locale(identifier: "pt_BR"); c.timeZone = .current; return c
    }()

    static func date(_ y: Int, _ m: Int, _ d: Int) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d)) ?? Date()
    }

    /// Páscoa (algoritmo de Meeus/Jones/Butcher)
    static func easter(_ y: Int) -> Date {
        let a = y % 19, b = y / 100, c = y % 100, d = b / 4, e = b % 4
        let f = (b + 8) / 25, g = (b - f + 1) / 3, h = (19 * a + b - d - g + 15) % 30
        let i = c / 4, k = c % 4, l = (32 + 2 * e + 2 * i - h - k) % 7, m = (a + 11 * h + 22 * l) / 451
        let month = (h + l - 7 * m + 114) / 31, day = ((h + l - 7 * m + 114) % 31) + 1
        return date(y, month, day)
    }

    static func addDays(_ d: Date, _ n: Int) -> Date { cal.date(byAdding: .day, value: n, to: d) ?? d }

    static func calendarSkin(_ dt: Date) -> String {
        let d = cal.startOfDay(for: dt)
        let mo = cal.component(.month, from: d), dd = cal.component(.day, from: d), y = cal.component(.year, from: d)
        if (mo == 12 && dd >= 27) || (mo == 1 && dd <= 2) { return "ano-novo" }
        if mo == 12 { return "natal" }
        let e = easter(y)
        if d >= addDays(e, -51) && d <= addDays(e, -46) { return "carnaval" }
        if d >= addDays(e, -3) && d <= addDays(e, 1) { return "pascoa" }
        if mo == 6 { return "junina" }
        if mo == 9 && dd <= 7 { return "independencia" }
        if mo == 10 && dd >= 10 && dd <= 12 { return "criancas" }
        if mo == 10 && dd >= 25 { return "halloween" }
        return ""
    }

    static let skinNames: [(String, String)] = [
        ("natal", "Natal (1 a 26/dez)"), ("ano-novo", "Ano Novo (27/dez a 2/jan)"), ("carnaval", "Carnaval"), ("pascoa", "Páscoa"),
        ("junina", "Festa Junina (junho)"), ("independencia", "Independência (1 a 7/set)"), ("criancas", "Dia das Crianças (10 a 12/out)"),
        ("halloween", "Dia das Bruxas e do Saci (25 a 31/out)"), ("aniversario", "Aniversário (nos aniversários cadastrados)"),
    ]

    static let skinPhrases: [String: [String]] = [
        "natal": ["Ho ho ho!", "Já montou a árvore?", "Feliz Natal!", "Cadê meu panetone?"],
        "ano-novo": ["Feliz Ano Novo!", "Bora pular as sete ondas?", "Já fez a lista de metas?", "Que venha um ano incrível!"],
        "carnaval": ["Ê, Carnaval!", "Cadê o bloco?", "Olha a serpentina!", "Bora pro frevo!"],
        "pascoa": ["Feliz Páscoa!", "Cadê os ovos de chocolate?", "Pulei igual coelho!"],
        "junina": ["Arraiá!", "Olha a cobra! É mentira!", "Viva São João!", "Anarriê!", "Cadê a pamonha?"],
        "independencia": ["Viva o Brasil!", "Independência ou morte!", "Verde e amarelo!"],
        "criancas": ["Feliz Dia das Crianças!", "Bora brincar?", "Pega-pega! Tá com você!"],
        "halloween": ["Buuu!", "Gostosuras ou travessuras?", "Hoje também é Dia do Saci!"],
        "aniversario": ["Parabéns pra você!", "Cadê o bolo?", "Hoje tem festa!", "Feliz aniversário!", "Nessa data querida!"],
    ]

    static func specialGreeting(_ d: Date, _ greet: String) -> String? {
        let f = DateFormatter(); f.dateFormat = "MM-dd"
        let y = cal.component(.year, from: d)
        switch f.string(from: d) {
        case "12-24": return "\(greet)! Hoje é véspera de Natal! Ho ho ho!"
        case "12-25": return "Feliz Natal! Ho ho ho! Que seu dia seja cheio de alegria."
        case "12-31": return "\(greet)! Hoje é Réveillon! Último dia do ano, bora fechar com chave de ouro."
        case "01-01": return "Feliz \(y)! Que seja um ano incrível!"
        case "06-24": return "\(greet)! Viva São João! Hoje é dia de forró, fogueira e pamonha!"
        case "09-07": return "\(greet)! Hoje é 7 de Setembro, Dia da Independência! Viva o Brasil!"
        case "10-12": return "\(greet)! Feliz Dia das Crianças! Bora brincar um pouquinho hoje?"
        case "10-31": return "\(greet)! Hoje é Dia das Bruxas e também Dia do Saci! Buuu!"
        default: break
        }
        let e = easter(y); let day = cal.startOfDay(for: d)
        if day == e { return "Feliz Páscoa! \(greet)!" }
        if day == addDays(e, -47) { return "\(greet)! Hoje é terça de Carnaval! Ê, folia!" }
        return nil
    }
}

struct Birthday { let nome: String; let nasc: Date; let relacao: String }

extension Calendar2 {
    static func birthdays(_ cfg: Config) -> [Birthday] {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX")
        return cfg.dictList("aniversarios").compactMap { b in
            guard let s = b["data"] as? String, let d = f.date(from: s) else { return nil }
            return Birthday(nome: (b["nome"] as? String) ?? "", nasc: d, relacao: (b["relacao"] as? String) ?? "")
        }
    }

    static func nextBirthday(_ b: Birthday, from: Date) -> Date {
        let m = cal.component(.month, from: b.nasc), dd = cal.component(.day, from: b.nasc)
        var y = cal.component(.year, from: from)
        func make(_ y: Int) -> Date {
            let days = cal.range(of: .day, in: .month, for: date(y, m, 1))?.count ?? 28
            return date(y, m, min(dd, days))
        }
        var n = make(y)
        if n < cal.startOfDay(for: from) { y += 1; n = make(y) }
        return n
    }

    static func birthdayNotices(_ cfg: Config, _ d: Date) -> [(String, String)] {
        var notes: [(String, String)] = []
        let today = cal.startOfDay(for: d)
        for b in birthdays(cfg) {
            let next = nextBirthday(b, from: d)
            let days = cal.dateComponents([.day], from: today, to: next).day ?? -1
            let age = cal.component(.year, from: next) - cal.component(.year, from: b.nasc)
            let rel: String
            switch b.relacao {
            case "esposa": rel = ", sua esposa"
            case "esposo": rel = ", seu esposo"
            case "filha": rel = ", sua filha"
            case "filho": rel = ", seu filho"
            case "mae": rel = ", sua mãe"
            case "pai": rel = ", seu pai"
            default: rel = ""
            }
            let masc = ["esposo", "filho", "pai"].contains(b.relacao)
            let art = masc ? "do" : "da", ele = masc ? "Ele" : "Ela"
            if b.relacao == "voce" {
                if days == 0 { notes.append(("Parabéns, \(b.nome)! Hoje você faz \(age) anos! Feliz aniversário! Que seu dia seja incrível, cheio de alegria e bolo!", "dance")) }
            } else if days == 0 {
                notes.append(("Hoje é aniversário \(art) \(b.nome)\(rel)! \(ele) faz \(age) anos. Já deu os parabéns?", "love"))
            } else if days == 1 {
                notes.append(("Amanhã é aniversário \(art) \(b.nome)\(rel)! \(ele) vai fazer \(age) anos.", "surprise"))
            } else if days == 7 {
                let f = DateFormatter(); f.dateFormat = "dd/MM"
                notes.append(("Falta uma semana para o aniversário \(art) \(b.nome)\(rel) (\(f.string(from: next))). Já pensou no presente?", "think"))
            }
        }
        return notes
    }

    static func activeSkin(_ cfg: Config) -> String {
        let sel = cfg.string("skin", "auto")
        if !sel.isEmpty && sel != "auto" { return sel == "nenhuma" ? "" : sel }
        let today = cal.startOfDay(for: Date())
        if birthdays(cfg).contains(where: { nextBirthday($0, from: today) == today }) { return "aniversario" }
        return calendarSkin(Date())
    }
}
