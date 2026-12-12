# Claude Dynamic Island + Claudinho

Assistente pessoal para Windows 11, feito em **Windows PowerShell 5.1 + WinForms** (sem instalar nada).
Mostra o uso do plano do Claude, avisa quando o Claude termina uma tarefa, exibe notificações do Windows
e cuida da segurança do PC, tudo numa **ilha dinâmica** no topo da tela (estilo Mac) com o mascote **Claudinho** em pixel art.

> **Tem Mac?** Existe uma versão nativa para macOS (Swift, barra de menus + ilha no notch) na pasta [`mac/`](mac/LEIA-ME.md).

---

## Arquivos

| Arquivo | O que faz |
|---|---|
| `ClaudeUsageTray.ps1` | Programa principal: ilha dinâmica, Claudinho, balões, lembretes, menu, skins, contador na bandeja. |
| `claude-watch.ps1` | Vigia em segundo plano (prioridade baixa): detecta o Claude respondendo no app/navegador (acessibilidade do Windows), lê notificações do Windows e grava o estado de segurança a cada 5 min. |
| `notify.ps1` | Recebe os hooks do Claude Code (`UserPromptSubmit`, `Stop`, `Notification`) e grava em `events.jsonl`. No `Stop`, pega o começo da resposta final do Claude. |
| `checkup.ps1` | Checkup diário de segurança e saúde (Defender, firewall, arquivos suspeitos, inicialização, disco). Gera `relatorio-checkup.html`. Com `-Limpar`, apaga temporários com mais de 2 dias. |
| `config.exemplo.json` | Configuração de exemplo (renomeie para `config.json`). |
| `mascote.ico` | Ícone do Claudinho para os atalhos. |

Arquivos criados em tempo de uso (não versionar): `config.json`, `state.json`, `log.txt`, `events.jsonl`,
`sistema.json`, `notificacoes.jsonl`, `last-usage.json`, `checkup-memoria.json`, `relatorio-checkup.html`, `backups\`, `tmp\`.

**Importante:** os `.ps1` precisam ser salvos em **UTF-8 com BOM**, senão o PowerShell 5.1 estraga os acentos.

---

## Como funciona (arquitetura)

```
Claude Code ──hooks──> notify.ps1 ──┐
                                    ├──> events.jsonl ──┐
Claude app/navegador ─UIA─> claude-watch.ps1 ──┘        │
Notificações do Windows ─UserNotificationListener─> claude-watch.ps1 ─> notificacoes.jsonl ─┤
Segurança (Defender/firewall/updates) ─> claude-watch.ps1 ─> sistema.json ──────────────────┤
Uso do plano ─ api.anthropic.com/api/oauth/usage (token do Claude Code) ────────────────────┤
                                                                                            v
                                                     ClaudeUsageTray.ps1 (relógio de 33 ms)
                                                     ├─ Ilha dinâmica (janela em camadas, UpdateLayeredWindow)
                                                     ├─ Claudinho (pixel art 16x16 ou ASCII) e balões
                                                     └─ Contador de uso na bandeja
```

- **Uso do plano:** lê o token em `~/.claude/.credentials.json`. Quando expira, pede ao próprio Claude Code para renovar
  (`claude -p ok --model haiku`), sem travar a tela.
- **Tarefas do Claude:** Claude Code pelos hooks; Claude "normal" pelo vigia, que procura "Interromper resposta",
  "O Claude está respondendo" e "Em execução" na janela, e lê "O Claude respondeu: ..." quando termina.
- **Conversas do Claudinho com o Claude** rodam com a variável `CLAUDINHO=1`, que o `notify.ps1` ignora.
- **Janelas transparentes:** balões/Claudinho usam cor-chave (magenta); a ilha usa transparência real por pixel.
- **DPI:** o processo chama `SetProcessDPIAware`.

---

## Instalação

1. Copie os arquivos para `C:\Users\<você>\ClaudeUsageTray\` (não use `AppData`: o app do Claude, por ser MSIX, virtualiza essa pasta).
2. Renomeie `config.exemplo.json` para `config.json` e ajuste.
3. Faça login uma vez no Claude Code: `claude` e depois `/login` (cria `~/.claude/.credentials.json`).
4. **Atalhos** (Área de Trabalho, Menu Iniciar e Inicializar) apontando para:
   `conhost.exe --headless "C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "C:\Users\<você>\ClaudeUsageTray\ClaudeUsageTray.ps1" -Delay 20`
   (`-Delay 20` só no atalho da inicialização).
5. **Tarefa agendada** "Claudinho": no logon (+40 s) e repetindo a cada 10 min (se já estiver aberto, a nova cópia sai na hora — há um mutex).
6. **Hooks do Claude Code** em `~/.claude/settings.json`:
   ```json
   "hooks": {
     "UserPromptSubmit": [{ "hooks": [{ "type": "command", "timeout": 15, "command": "\"C:/Windows/System32/WindowsPowerShell/v1.0/powershell.exe\" -NoProfile -ExecutionPolicy Bypass -File \"C:/Users/<você>/ClaudeUsageTray/notify.ps1\" start" }] }],
     "Stop":             [{ "hooks": [{ "type": "command", "timeout": 15, "command": "\"C:/Windows/System32/WindowsPowerShell/v1.0/powershell.exe\" -NoProfile -ExecutionPolicy Bypass -File \"C:/Users/<você>/ClaudeUsageTray/notify.ps1\" stop" }] }],
     "Notification":     [{ "hooks": [{ "type": "command", "timeout": 15, "command": "\"C:/Windows/System32/WindowsPowerShell/v1.0/powershell.exe\" -NoProfile -ExecutionPolicy Bypass -File \"C:/Users/<você>/ClaudeUsageTray/notify.ps1\" notification" }] }]
   }
   ```

---

## Recursos

**Ilha dinâmica (topo da tela, colada na borda, formato de notch)**
- Compacta: mini-Claudinho, status, bolinha de segurança e anel com o % do limite de 5h. Alarga para caber o texto.
- Quando ociosa, alterna a cada 3 minutos: clima (wttr.in) → dica de dev fullstack → notícia local (Google Notícias da sua cidade) → uso do PC (CPU/memória, programa mais pesado, disco livre, tempo ligado, bateria) → hora (avisos amarelos entram na rotação).
- Passar o mouse expande: barras do limite de 5h e semanal (com renovação), segurança, CPU, memória, lembrete e lista de **não lidas**.
- Avisos ao vivo (cresce até caber o texto todo): Claude terminou (com o começo da resposta), Claude precisa de você,
  notificações do Windows (app, título, texto), segurança, uso do plano, lembretes.
- Seta sobre um aviso aberto = encolhe e guarda como não lida (bolinha azul com contagem).
- Compacta deixa cliques rápidos passarem para a janela de baixo. 1 clique (expandida) abre o Claude; 2 cliques abrem a conversa.

**Claudinho**
- Mora na ilha (padrão) ou passeia pela tela (menu "Claudinho passeando pela tela").
- Estilos: pixel (48 px) ou ASCII (160 px). Skins por data: Natal, Ano Novo, Carnaval, Páscoa, Festa Junina, Independência,
  Dia das Crianças, Dia das Bruxas/Saci e Aniversário (datas em `aniversarios`).
- Fica cansado conforme o limite de 5h (bocejo, sono, exausto). Mesa de trabalho enquanto o Claude trabalha.
- Alertas urgentes: corre até a seta e bate na tela (toc-toc-toc gerado em código); morando na ilha, a ilha treme.

**Assistente**
- Conversa (Ctrl+Alt+C ou 2 cliques): perguntas ao Claude (Haiku), lembretes em linguagem natural
  ("me lembra em 20 min de…", "dia 26…", "até eu dizer que fiz"), pomodoro, pausas saudáveis, bom dia com clima.
- Texto copiado: resumir, traduzir, corrigir, deixar formal, explicar. Rotinas (pedidos prontos para o Claude).
- **Modo de ajuste:** `ajuste: <pedido>` faz o Claude Code (Sonnet) editar os próprios arquivos, com backup, checagem de sintaxe e "Desfazer último ajuste".

**Sistema**
- Checkup diário (sem tokens) + monitor de segurança a cada 5 min. Impede suspender/hibernar enquanto o Claude trabalha.
- Esconde tudo em tela cheia.

---

## Configuração (`config.json`)

| Chave | Padrão | Para quê |
|---|---|---|
| `modelo` / `modelo_ajustes` | `haiku` / `sonnet` | Modelo das perguntas / dos ajustes |
| `skin` / `estilo` | `auto` / `pixel` | Skin por data ou fixa; `pixel` ou `ascii` |
| `ilha_dinamica` / `claudinho_na_ilha` | `true` / `true` | Liga a ilha; Claudinho só na ilha |
| `ilha_notificacoes` / `ilha_ignorar_apps` | `true` / `[]` | Notificações do Windows na ilha; apps silenciados |
| `ilha_noticias` | `true` | Manchetes locais do dia na rotação da ilha |
| `cidade_clima` | `""` | Cidade do clima e das notícias (vazio = detectada pela internet) |
| `pausas_saudaveis`, `agua_min`, `alongar_min`, `vista_min` | `true`, 60, 90, 30 | Lembretes de saúde |
| `pomodoro_foco_min` / `pomodoro_pausa_min` | 25 / 5 | Pomodoro |
| `avisar_tarefas_claude` | `true` | Avisos de "terminou" / "precisa de você" |
| `nao_perturbe_tela_cheia` | `true` | Esconde em tela cheia |
| `checkup_diario` | `true` | Checkup automático |
| `aniversarios` | `[]` | `{ "nome", "data": "AAAA-MM-DD", "relacao": "voce|esposa|filha|filho|mae|pai|esposo" }` |
| `rotinas` | (3 exemplos) | `{ "nome", "pedido" }` |

---

## Privacidade

- Tudo roda localmente. Usa a internet só para: uso do plano (Anthropic), clima (wttr.in, pelo IP), notícias (Google Notícias, pelo nome da cidade) e perguntas ao Claude.
- O texto das notificações passa por `notificacoes.jsonl`, que é esvaziado logo após a leitura.
- `events.jsonl` guarda até 500 caracteres do começo das respostas finais do Claude (para a ilha).
- O vigia não guarda conversas: só procura os sinais de "respondendo" e o começo da última resposta.
