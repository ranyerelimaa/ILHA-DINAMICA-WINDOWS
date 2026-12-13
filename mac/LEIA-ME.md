# notchbad (ex-Claudinho) para Mac

O app se chama **notchbad**. O personagem em pixel art continua sendo o Claudinho.

Versão nativa para macOS (13 Ventura ou mais novo), feita em **Swift + SwiftUI**.
É um app de **barra de menus** (sem ícone no Dock) com a **ilha dinâmica** em volta do notch do MacBook
e o Claudinho em pixel art. Em Macs sem notch (ou em monitor externo), a ilha fica no centro da barra de menus.

A versão Windows continua na raiz do repositório, sem mudanças.

---

## Instalar

### Opção 1: baixar pronto (sem instalar nada)
1. No GitHub, abra **Actions > notchbad para Mac**, clique na execução mais recente e baixe o artefato **notchbad-mac**.
2. Descompacte e arraste o `notchbad.app` para **Aplicativos**.
3. Como o app não é assinado pela Apple, na primeira vez: clique com o botão direito no app > **Abrir** > **Abrir**.
   (Se aparecer "está danificado", rode no Terminal: `xattr -dr com.apple.quarantine /Applications/notchbad.app`.)

### Opção 2: compilar no seu Mac
```bash
xcode-select --install          # uma vez só, se ainda não tiver
cd mac
./build.sh --instalar           # compila, copia para /Applications e abre
```

### Depois de abrir
1. Faça login uma vez no Claude Code (`claude` e depois `/login`). O notchbad lê o login guardado no **Chaves** (Keychain).
   Na primeira leitura o macOS pergunta se o `security` pode acessar o item "Claude Code-credentials": clique em **Sempre permitir**.
2. No menu da barra (o Claudinho com a porcentagem), clique em **Ligar avisos do Claude Code (hooks)**.
   Isso grava os hooks em `~/.claude/settings.json` (com backup em `settings.backup-claudinho.json`).
3. Em **Configurações > Abrir junto com o Mac**, deixe o notchbad abrir sozinho no login.

---

## O que tem

**Ilha dinâmica**
- Compacta: o Claudinho à esquerda do notch, bolinha de segurança, % e anel do limite de 5h à direita.
  Embaixo do notch, uma linha de status que alterna a cada 3 min: clima, dica de dev, notícia local, uso do Mac, hora
  (dá para desligar em **Ilha dinâmica > Texto embaixo do notch**).
- Avisos ao vivo: Claude terminou (com o começo da resposta), Claude precisa de você (a ilha treme e faz toc-toc),
  lembretes, uso do plano, segurança, checkup. Passar a seta sobre um aviso guarda como **não lido**.
- 1 clique abre o Claude; 2 cliques (ou **⌃⌥C**) abrem a conversa com o Claudinho. Botão direito abre o menu.
- Arraste um arquivo para a ilha para o Claude resumir.
- Some sozinha nos apps em tela cheia (opcional).

**Ajustes do notchbad** (menu **Ajustes do notchbad...**, ⌘, com o menu aberto), no estilo do NotchNook: uma janela
com barra lateral.
- **Geral**: abrir com o Mac, contador na barra, avisos do Claude Code, modelo, pausas, pomodoro, cidade do clima, checkup.
- **Aparência**: estilo *Clássico* (preto) ou *Vidro* (translúcido), widgets *lado a lado* ou *em lista*, largura da ilha,
  mostrar ou esconder o Claudinho, skin e o que aparece na ilha fechada (hora, bateria, clima, CPU ou nada).
- **Comportamento**: abrir ao passar a seta ou só ao clicar, quanto esperar antes de abrir, quanto tempo fica aberta
  depois que a seta sai, som nos alertas, esconder em tela cheia.
- **Widgets**: a lista do que está na ilha (arraste para reordenar, − para tirar), a **galeria** com todos os widgets
  (botão **Adicionar**) e o formulário **Criar um widget seu**:
  - *Comando do Terminal*: mostra as 3 primeiras linhas do que ele imprime (ex.: `pmset -g batt | tail -1`);
  - *Link*: botão que abre um site; *Abrir um app*: botão que abre um app pelo nome (ex.: `Notas`); *Texto fixo*.
- **Telas**: mostrar a ilha na tela com notch ou na tela principal.

**Editar direto na ilha** (clique direito na ilha > **Editar widgets na ilha**): a ilha fica aberta com os widgets
tremendo; arraste um sobre o outro para trocar de lugar, use ‹ › para mover, − para tirar e **Adicionar widget** para
pôr outro. **Concluído** fecha. **Mais opções...** abre a galeria.

**Bandeja**: com o widget *Bandeja* ligado, arraste arquivos até a ilha para guardá-los ali. Dois cliques abrem,
arrastar para fora leva o arquivo, e o clique direito tem *Mostrar no Finder*, *Resumir com o Claude* e *Tirar da bandeja*.
Sem a bandeja, soltar um arquivo na ilha pede ao Claude um resumo.

Se a ilha ficar aberta, use o **×** do aviso ou **Ilha dinâmica > Recolher a ilha agora**.

Widgets prontos:

| Widget | O que mostra |
|---|---|
| Uso do Claude | Barras do limite de 5h e semanal, com a hora que renova |
| Segurança, CPU e memória | Estado de proteção do Mac e uso do sistema |
| Calendário | Próximos eventos de hoje e amanhã (app Calendário, todas as contas) |
| Lembretes | Lembretes do Claudinho + pendentes do app Lembretes |
| Música tocando | Música ou Spotify, com voltar / tocar-pausar / avançar |
| Bateria | Carga e se está carregando |
| Clima | Temperatura e tempo (wttr.in) |
| Relógio mundial | Cidades da chave `relogios` do config |
| Foco (pomodoro) | Tempo restante e botão de começar/parar |
| Notícias locais | Duas manchetes do Google Notícias da sua cidade |
| Bandeja | Arquivos que você arrastou para a ilha |
| Atalhos | Botões para rodar atalhos do app Atalhos (escolha quais em Ajustes > Widgets; chave `atalhos_widget`) |
| Notas | As 3 notas mais recentes do app Notas (clique para abrir o Notas) |
| Avisos não lidos | Os avisos que você encolheu |

> Sobre os widgets do próprio macOS: a Apple não deixa um app mostrar dentro dele os widgets de outros apps
> (os da Central de Notificações / mesa). Por isso a ilha tem widgets próprios que leem os mesmos dados do sistema
> (Calendário, Lembretes, Música, bateria). Na primeira vez, o macOS pede permissão para Calendário, Lembretes e
> para controlar o Música/Spotify.

**Assistente** (igual ao Windows): perguntas ao Claude (Haiku), lembretes em linguagem natural
("me lembra em 20 min de…", "dia 26…", "até eu dizer que fiz"), pomodoro ("foco"), pausas saudáveis, bom dia com clima,
aniversários, skins por data, texto copiado (resumir, traduzir, corrigir, formal, explicar) e rotinas.

**Sistema**: checkup diário sem tokens (Gatekeeper, SIP, FileVault, firewall, atualizações do macOS, itens novos que
iniciam com o Mac, instaladores baixados na semana, disco, tempo ligado), relatório em HTML, limpeza de temporários
e o Mac não dorme enquanto o Claude trabalha.

---

## Configuração

Fica em `~/Library/Application Support/Claudinho/config.json` (menu **Configurações > Abrir arquivo de configurações**).
Usa as mesmas chaves do Windows, mais estas:

| Chave | Padrão | Para quê |
|---|---|---|
| `ilha_widgets` | `["uso","sistema","calendario","lembretes","musica","nao_lidas"]` | Widgets ao passar a seta, na ordem. Também: `bateria`, `clima`, `relogios`, `pomodoro`, `noticias`, `bandeja` |
| `relogios` | Lisboa e Nova York | `{ "nome": "Tóquio", "fuso": "Asia/Tokyo" }` |
| `ilha_texto_compacto` | `true` | Linha de status embaixo do notch |
| `contador_na_barra` | `true` | Porcentagem ao lado do Claudinho na barra de menus |
| `mostrar_personagem` | `true` | `false` esconde o Claudinho da ilha e da barra de menus |
| `ilha_estilo` | `"classico"` | `classico` (preto) ou `vidro` (translúcido) |
| `ilha_layout` | `"grade"` | `grade` (lado a lado) ou `lista` |
| `ilha_largura` | `540` | Largura da ilha aberta (420 a 760) |
| `ilha_abrir_com_clique` | `false` | `true` = só abre ao clicar |
| `ilha_atraso_abrir_ms` / `ilha_tempo_fechar_ms` | `0` / `400` | Espera antes de abrir / tempo aberta depois que a seta sai |
| `ilha_tela` | `"automatica"` | `automatica` (tela com notch) ou `principal` |
| `mostrar_icone_barra` | `true` | `false` esconde o ícone da barra de menus; o menu abre pela engrenagem da ilha aberta ou pelo clique direito na ilha |
| `ilha_som_alerta` | `true` | Som nos alertas |
| `ilha_compacta_esquerda` | `"personagem"` | Lado esquerdo da ilha fechada: `personagem`, `relogio`, `bateria`, `clima`, `cpu` ou `nada` |
| `widgets_personalizados` | 1 exemplo | `{ "nome": "Docker", "tipo": "comando", "valor": "docker ps -q \| wc -l", "intervalo_seg": 60 }` (tipos: `comando`, `link`, `app`, `texto`). Para aparecer, o id `custom:Nome` precisa estar em `ilha_widgets` (a janela faz isso sozinha) |

Os arquivos de uso (`state.json`, `events.jsonl`, `log.txt`, `relatorio-checkup.html`...) ficam na mesma pasta.

## Diferenças em relação ao Windows

- Não espelha as notificações de outros apps (o macOS não permite ler a Central de Notificações).
- Ainda não detecta o Claude "normal" (app/navegador) respondendo; os avisos de "terminou" vêm do Claude Code.
- O Claudinho mora só na ilha (não passeia pela tela) e não tem o estilo ASCII nem o "modo de ajuste".

## Estrutura

```
mac/
├── Package.swift            pacote Swift (macOS 13+)
├── Info.plist               app de barra de menus + textos das permissões
├── build.sh                 compila e monta o notchbad.app
└── Sources/Claudinho/
    ├── main.swift           entrada; "--hook" faz o papel do notify.ps1
    ├── App.swift            barra de menus e menu
    ├── Brain.swift          estado, avisos, lembretes, pomodoro, pausas, bom dia, eventos do Claude
    ├── IslandView.swift     desenho da ilha e dos widgets (SwiftUI)
    ├── Windows.swift        janela da ilha, caixinha de conversa, atalho ⌃⌥C
    ├── Mascot.swift         Claudinho 16x16, skins e datas comemorativas
    ├── Usage.swift          uso do plano (Chaves + API)
    ├── Hooks.swift          hooks do Claude Code
    ├── Feeds.swift          clima, notícias, Calendário, Lembretes, música
    ├── SystemInfo.swift     CPU, memória, bateria, segurança, manter acordado
    ├── Checkup.swift        checkup diário e relatório
    └── ...
```
