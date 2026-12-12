import Foundation

// Frases do Claudinho e dicas de dev (atalhos já no jeito do Mac).

enum Phrases {
    static let devTips = [
        // Git
        "git switch -c nome: cria a branch e já entra nela", "git stash: guarda as mudanças sem commitar", "git log --oneline --graph: histórico resumido",
        "git commit --amend: corrige o último commit", "git restore arquivo: descarta mudanças locais", "git diff --staged: veja o que vai no commit",
        "git pull --rebase evita commits de merge à toa", "Commits pequenos, com mensagem clara, salvam vidas",
        // JavaScript / TypeScript
        "Use === em vez de == no JavaScript", "const por padrão; let só quando precisar mudar", "user?.endereco?.rua evita erro com nulo",
        "a ?? b: usa b só se a for null ou undefined", "async/await: trate os erros com try/catch", "Promise.all roda requisições em paralelo",
        "map devolve um array novo; forEach não devolve nada", "TypeScript: fuja do any, prefira tipos de verdade", "structuredClone(obj) copia o objeto inteiro",
        "console.table(lista) mostra arrays como tabela",
        // React
        "React: toda lista precisa de uma key única", "React: nunca mude o state direto, use o setter", "useEffect sem array de dependências roda todo render",
        "useMemo e useCallback só quando houver custo real", "Componentes pequenos são mais fáceis de testar",
        // Backend / APIs
        "Nunca suba o arquivo .env para o Git", "Valide os dados de entrada no backend, sempre", "HTTP 201 = criado; 204 = deu certo, sem conteúdo",
        "HTTP 401 = não logado; 403 = logado, mas sem permissão", "Senhas e chaves vão em variáveis de ambiente", "Logs com contexto encontram bugs mais rápido",
        "Paginação na API evita respostas gigantes",
        // SQL / Supabase
        "Sempre use WHERE em UPDATE e DELETE", "Antes de um DELETE, rode o SELECT com o mesmo WHERE", "Índices aceleram as colunas usadas em filtros",
        "Queries parametrizadas evitam SQL injection", "SELECT * em produção pode sair caro", "Supabase: ative o RLS em toda tabela pública",
        "Supabase: a service_role key nunca vai pro front-end",
        // CSS / Front
        "display: grid + gap resolve muito layout", "Use rem nas fontes: respeita o zoom do usuário", "Mobile first: comece pela tela pequena",
        "Flexbox: justify-content alinha no eixo principal", "Imagens com width/height evitam a página pular",
        // VS Code / Mac
        "VS Code: ⌘P abre arquivo pelo nome", "VS Code: ⇧⌘P abre a paleta de comandos", "VS Code: F2 renomeia em todo o projeto",
        "VS Code: ⌥↑/⌥↓ move a linha para cima/baixo", "VS Code: ⌘D seleciona a próxima ocorrência", "⌥⌘I > Rede: veja as requisições da página",
        "Mac: ⌘Espaço abre o Spotlight", "Mac: ⇧⌘5 grava ou captura a tela", "Terminal: ⌃R busca comandos antigos",
        "Mac: ⌘` alterna entre janelas do mesmo app",
        // hábitos
        "Leia a mensagem de erro inteira antes de pesquisar", "Antes de pedir ajuda, anote o que já tentou", "Revise o próprio PR antes de pedir revisão",
        "Testes automatizados dão coragem para refatorar", "Nomes claros valem mais que comentários", "Travou no bug? Uma pausa de 5 min ajuda",
    ]

    static let done = ["Pronto, chefe! O Claude terminou.", "Terminei! Tá prontinho.", "Feito! O Claude acabou aqui.", "Tarefa concluída!", "Prontinho! Pode conferir."]

    private static var recent: [String] = []
    /// escolhe sem repetir as últimas
    static func pick(_ pool0: [String]) -> String {
        var seen = Set<String>(); let pool = pool0.filter { seen.insert($0).inserted }
        guard !pool.isEmpty else { return "" }
        let win = max(1, min(pool.count - 3, recent.count))
        let last = recent.suffix(win)
        var fresh = pool.filter { !last.contains($0) }
        if fresh.isEmpty { fresh = pool }
        let p = fresh.randomElement()!
        recent.append(p); if recent.count > 60 { recent.removeFirst() }
        return p
    }

    static func hover(name: String?, weather: Weather?, mood: String, skin: String, working: Bool) -> String {
        let h = Calendar.current.component(.hour, from: Date())
        if working {
            return pick(["Tô trabalhando com o Claude aqui!", "Tô segurando o Mac acordado até o Claude terminar.", "Shhh... o Claude está pensando.",
                         "Já já fica pronto!", "Digitando a mil por hora!", "Café e código, combinação perfeita."])
        }
        var pool = ["E aí, capitão!", "Fala, mestre!", "Vamos trabalhar!", "Bora fazer acontecer!", "Opa, chefe!", "Diga aí, patrão!", "Tamo junto!",
                    "Tô de olho no Mac pra você.", "Precisando de algo? Dois cliques em mim!", "Café já foi hoje?", "Hoje o dia rende!", "Partiu produzir?",
                    "Me chama no ⌃⌥C!", "Bora que bora!", "Firme e forte por aqui!"]
        if let n = name, !n.isEmpty { pool += ["Fala, \(n)!", "E aí, \(n), beleza?", "Opa, \(n)! Tudo certo?"] }
        if h >= 5 && h < 12 { pool += ["Bom dia, capitão!", "Bora começar o dia com tudo!"] }
        if h >= 11 && h < 14 { pool += ["Já almoçou?", "Barriga roncando aí?"] }
        if h >= 14 && h < 18 { pool += ["Boa tarde, mestre!", "Aquele sono pós-almoço, né?"] }
        if h >= 18 && h < 22 { pool += ["Boa noite, chefe!", "Ainda trabalhando? Respeito!"] }
        if h >= 22 || h < 5 { pool += ["Tá tarde, hein? Bora descansar?", "Coruja da madrugada!"] }
        if let w = weather {
            let t = w.temp, c = w.cond.lowercased()
            if t >= 32 { pool += ["Hoje tá calor demais! \(t)°C lá fora.", "Que calor! Bebe água, hein?", "\(t)°C... tô derretendo aqui!"] }
            else if t >= 28 { pool += ["Calorzinho hoje, \(t)°C!", "Dia quente, hein? Hidrata aí!"] }
            else if t <= 18 { pool += ["Tá friozinho, \(t)°C! Pega um casaco.", "Friozinho bom pra um café!"] }
            if rxTest("chuv|garoa|trovoada", c) { pool += ["Tá chovendo aí fora, hein?", "Dia de chuva, dia de foco!"] }
            else if rxTest("nublad|encobert", c) { pool += ["Céu nublado hoje.", "Tempo fechado lá fora."] }
            else if rxTest("sol|limpo|ensolarado", c) { pool += ["Dia de sol lá fora!", "Que sol bonito hoje!"] }
        }
        if ["sleepy", "tired", "exhausted"].contains(mood) { pool += ["Uaaah... tô com sono.", "Tô cansadinho...", "Bora dar uma pausa?"] }
        if let sp = Calendar2.skinPhrases[skin] { pool += sp }
        return pick(pool)
    }
}
