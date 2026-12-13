import Foundation

// Rodar comandos do sistema sem travar a tela.

/// Relógio que continua rodando mesmo com um menu aberto (modo .common).
@discardableResult
func repeatEvery(_ secs: TimeInterval, _ block: @escaping () -> Void) -> Timer {
    let t = Timer(timeInterval: secs, repeats: true) { _ in block() }
    RunLoop.main.add(t, forMode: .common)
    return t
}

enum Shell {
    /// Roda e espera (use fora da thread principal). Devolve (código de saída, saída padrão).
    @discardableResult
    static func run(_ exe: String, _ args: [String], input: String? = nil, env: [String: String] = [:], timeout: TimeInterval = 60) -> (Int32, String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        var e = ProcessInfo.processInfo.environment
        for (k, v) in env { e[k] = v }
        p.environment = e
        p.currentDirectoryURL = Paths.dataDir
        let out = Pipe(), errP = Pipe(), inP = Pipe()
        p.standardOutput = out; p.standardError = errP; p.standardInput = inP
        final class Box { var data = Data() }
        let box = Box()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async {
            box.data = out.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        DispatchQueue.global().async { _ = errP.fileHandleForReading.readDataToEndOfFile() }
        do { try p.run() } catch { return (-1, "") }
        if let input = input, let d = input.data(using: .utf8) { inP.fileHandleForWriting.write(d) }
        try? inP.fileHandleForWriting.close()
        let deadline = Date().addingTimeInterval(timeout)
        while p.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.1) }
        if p.isRunning { p.terminate(); return (-1, "") }
        _ = group.wait(timeout: .now() + 2)
        return (p.terminationStatus, String(data: box.data, encoding: .utf8) ?? "")
    }

    static func runAsync(_ exe: String, _ args: [String], input: String? = nil, env: [String: String] = [:], timeout: TimeInterval = 60,
                      done: @escaping (Int32, String) -> Void) {
        DispatchQueue.global(qos: .utility).async {
            let r = run(exe, args, input: input, env: env, timeout: timeout)
            DispatchQueue.main.async { done(r.0, r.1) }
        }
    }

    /// Roda o Claude Code (`claude`) pelo shell de login, para achar o PATH do usuário (node, homebrew...).
    /// O texto vai pela entrada padrão. CLAUDINHO=1 faz os avisos de "terminou" ignorarem estas conversas.
    static func claude(_ args: [String], input: String, timeout: TimeInterval = 180, done: @escaping (Int32, String) -> Void) {
        // procura o claude nos lugares comuns (instalador oficial, Homebrew, npm, nvm, volta, bun);
        // se não achar, pergunta ao zsh interativo (que lê o .zshrc, onde o nvm costuma ficar)
        let script = """
        setopt NULL_GLOB
        for c in "$HOME/.local/bin/claude" "$HOME/.claude/local/claude" /opt/homebrew/bin/claude /usr/local/bin/claude \
                 "$HOME/.npm-global/bin/claude" "$HOME/.volta/bin/claude" "$HOME/.bun/bin/claude" $HOME/.nvm/versions/node/*/bin/claude; do
          [ -x "$c" ] && exec "$c" "$@"
        done
        c=$(zsh -ic 'command -v claude' </dev/null 2>/dev/null | tail -1)
        [ -n "$c" ] && [ -x "$c" ] && exec "$c" "$@"
        exec claude "$@"
        """
        runAsync("/bin/zsh", ["-lc", script, "claude"] + args, input: input, env: ["CLAUDINHO": "1"], timeout: timeout, done: done)
    }
}
