# checkup.ps1 - verificação diária de segurança e saúde do PC feita pelo Claudinho.
# Roda em segundo plano, com prioridade baixa, e NÃO usa o Claude (zero tokens).
# Nunca apaga nem move arquivos suspeitos: só avisa. A limpeza de temporários só roda com -Limpar.
param([string]$Out, [switch]$Limpar)
$ErrorActionPreference = 'SilentlyContinue'
try { (Get-Process -Id $PID).PriorityClass = 'BelowNormal' } catch { }
$AppDir = $PSScriptRoot
$utf8 = New-Object Text.UTF8Encoding $false

# ---------- modo limpeza de temporários (só quando você pede) ----------
if ($Limpar) {
    $limite = (Get-Date).AddDays(-2); $bytes = 0; $n = 0
    Get-ChildItem $env:TEMP -Recurse -Force -File -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -lt $limite } | ForEach-Object {
        $len = $_.Length
        try { Remove-Item $_.FullName -Force -ErrorAction Stop; $bytes += $len; $n++ } catch { }
    }
    Get-ChildItem $env:TEMP -Recurse -Force -Directory -ErrorAction SilentlyContinue | Sort-Object { $_.FullName.Length } -Descending | ForEach-Object {
        if (-not (Get-ChildItem $_.FullName -Force -ErrorAction SilentlyContinue)) { Remove-Item $_.FullName -Force -ErrorAction SilentlyContinue }
    }
    [IO.File]::WriteAllText($Out, ([ordered]@{ tipo = 'limpeza'; arquivos = $n; mb = [math]::Round($bytes / 1MB) } | ConvertTo-Json), $utf8)
    exit 0
}

$issues = New-Object System.Collections.ArrayList
$oks = New-Object System.Collections.ArrayList
function Add-Issue([string]$nivel, [string]$titulo, [string]$detalhe, [string]$dica = '') { [void]$issues.Add([ordered]@{ nivel = $nivel; titulo = $titulo; detalhe = $detalhe; dica = $dica }) }
function Add-Ok([string]$t) { [void]$oks.Add($t) }

# memória do que já foi avisado (para não repetir todo dia)
$memPath = Join-Path $AppDir 'checkup-memoria.json'
$mem = $null; if (Test-Path $memPath) { $mem = Get-Content $memPath -Raw -Encoding UTF8 | ConvertFrom-Json }
$primeiraVez = -not $mem
$vistos = @{}; if ($mem -and $mem.arquivos) { foreach ($a in $mem.arquivos) { $vistos[[string]$a] = $true } }
$autoAntigo = @{}; if ($mem -and $mem.inicializacao) { foreach ($a in $mem.inicializacao) { $autoAntigo[[string]$a] = $true } }
$detAntigas = @{}; if ($mem -and $mem.deteccoes) { foreach ($a in $mem.deteccoes) { $detAntigas[[string]$a] = $true } }

# ================= 1. Antivírus =================
$mp = Get-MpComputerStatus
$outroAv = @(Get-CimInstance -Namespace root/SecurityCenter2 -ClassName AntivirusProduct | ForEach-Object { $_.displayName } | Where-Object { $_ -and $_ -notmatch 'Windows Defender|Microsoft Defender' })
if ($mp) {
    if (-not $mp.AntivirusEnabled -or -not $mp.RealTimeProtectionEnabled) {
        if ($outroAv.Count -gt 0) { Add-Ok "Antivírus ativo: $($outroAv -join ', ')" }
        else { Add-Issue 'alto' 'Proteção em tempo real desligada' 'O antivírus do Windows não está vigiando o PC agora.' 'Abra Segurança do Windows > Proteção contra vírus e ameaças e ligue a proteção em tempo real.' }
    } else { Add-Ok 'Antivírus do Windows ativo, com proteção em tempo real' }
    $sig = [int]$mp.AntivirusSignatureAge
    if ($sig -gt 3 -and $sig -lt 10000) { Add-Issue 'medio' 'Antivírus desatualizado' "As definições de vírus têm $sig dias." 'Abra Segurança do Windows > Atualizações de proteção > Verificar atualizações.' }
    else { Add-Ok 'Definições de vírus atualizadas' }
    $qs = [long]$mp.QuickScanAge
    if ($qs -gt 7 -and $qs -lt 10000) { Add-Issue 'medio' 'Faz tempo sem verificação de vírus' "A última verificação rápida foi há $qs dias." 'Abra Segurança do Windows e clique em Verificação rápida.' }
    elseif ($qs -lt 10000) { Add-Ok "Verificação rápida de vírus feita há $qs dia(s)" }
} elseif ($outroAv.Count -gt 0) { Add-Ok "Antivírus ativo: $($outroAv -join ', ')" }
else { Add-Issue 'alto' 'Não encontrei antivírus funcionando' 'Não consegui confirmar que existe um antivírus ativo.' 'Abra Segurança do Windows e confira a proteção contra vírus.' }

# ameaças detectadas nos últimos 14 dias
$detIds = @()
foreach ($t in @(Get-MpThreatDetection | Where-Object { $_.InitialDetectionTime -gt (Get-Date).AddDays(-14) })) {
    $id = "$($t.ThreatID)-$($t.InitialDetectionTime.ToString('yyyyMMddHHmmss'))"; $detIds += $id
    $th = Get-MpThreat -ThreatID $t.ThreatID
    $nome = if ($th -and $th.ThreatName) { $th.ThreatName } else { "ameaça $($t.ThreatID)" }
    $onde = (@($t.Resources) | Select-Object -First 2 | ForEach-Object { ($_ -replace '^\w+:_', '') }) -join ' | '
    $quando = $t.InitialDetectionTime.ToString('dd/MM HH:mm')
    $st = [int]$t.ThreatStatusID
    if ($st -in @(2, 3, 4, 6)) {
        $acao = switch ($st) { 2 { 'limpa' } 3 { 'em quarentena' } 4 { 'removida' } 6 { 'bloqueada' } }
        if (-not $detAntigas[$id]) { Add-Issue 'info' "O antivírus pegou e resolveu: $nome" "Em $quando, $acao. Arquivo: $onde" 'Nada a fazer, o Windows já cuidou. Se não reconhece esse arquivo, evite baixar de novo da mesma fonte.' }
    } elseif ($st -eq 5) {
        Add-Issue 'medio' "Ameaça liberada manualmente: $nome" "Em $quando alguém permitiu esse item. Arquivo: $onde" 'Se não foi você, abra Segurança do Windows > Histórico de proteção e remova a permissão.'
    } else {
        Add-Issue 'alto' "Ameaça ainda ativa: $nome" "Detectada em $quando e não foi removida. Arquivo: $onde" 'Abra Segurança do Windows > Histórico de proteção e escolha Remover ou Quarentena.'
    }
}

# ================= 2. Firewall =================
$fwOff = @(Get-NetFirewallProfile | Where-Object { -not $_.Enabled } | ForEach-Object { $_.Name })
if ($fwOff.Count -gt 0) { Add-Issue 'alto' 'Firewall desligado' "Perfis sem firewall: $($fwOff -join ', ')." 'Abra Segurança do Windows > Firewall e proteção de rede e ligue o firewall.' }
else { Add-Ok 'Firewall ligado' }

# ================= 3. Arquivos suspeitos =================
$execExt = '\.(exe|scr|com|pif|msi|dll|cpl)$'
$scriptExt = '\.(bat|cmd|vbs|vbe|js|jse|wsf|wsh|hta|ps1|jar|lnk)$'
$duplaExt = '\.(pdf|docx?|xlsx?|pptx?|jpe?g|png|gif|txt|mp3|mp4|zip|rar)\s*\.(exe|scr|com|pif|bat|cmd|vbs|js|hta|ps1|lnk)$'
$pastas = @(
    @{ p = Join-Path $env:USERPROFILE 'Downloads'; dias = 14; prof = 2 },
    @{ p = [Environment]::GetFolderPath('Desktop'); dias = 14; prof = 1 },
    @{ p = [Environment]::GetFolderPath('Startup'); dias = 3650; prof = 0 },
    @{ p = [Environment]::GetFolderPath('CommonStartup'); dias = 3650; prof = 0 },
    @{ p = $env:APPDATA; dias = 7; prof = 0 },
    @{ p = $env:TEMP; dias = 3; prof = 0 }
)
$arquivosAtuais = @(); $examinados = 0
foreach ($pa in $pastas) {
    if (-not $pa.p -or -not (Test-Path $pa.p)) { continue }
    $limite = (Get-Date).AddDays(-$pa.dias)
    $files = Get-ChildItem $pa.p -File -Force -Recurse -Depth $pa.prof -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -gt $limite -and ($_.Name -match $execExt -or $_.Name -match $scriptExt) } | Select-Object -First 300
    foreach ($f in $files) {
        $examinados++
        $chave = "$($f.FullName)|$($f.LastWriteTime.Ticks)"; $arquivosAtuais += $chave
        if ($vistos[$chave]) { continue }
        $inStartup = $pa.p -match 'Startup'
        $baixado = [bool](Get-Content -LiteralPath $f.FullName -Stream Zone.Identifier -ErrorAction SilentlyContinue)
        $local = $f.FullName -replace [regex]::Escape($env:USERPROFILE), '~'
        if ($f.Name -match $duplaExt) {
            Add-Issue 'alto' "Arquivo com extensão disfarçada: $($f.Name)" "Parece um documento, mas é um programa. Local: $local" 'Não abra. Exclua o arquivo ou envie para verificação no Segurança do Windows (botão direito > Verificar com o Microsoft Defender).'
            continue
        }
        if ($f.Name -match $execExt) {
            if ($f.Extension -eq '.dll' -and -not $inStartup) { continue }
            $sig = Get-AuthenticodeSignature -LiteralPath $f.FullName
            if ($sig.Status -eq 'Valid') { continue }
            if ($sig.Status -eq 'HashMismatch') { Add-Issue 'alto' "Programa adulterado: $($f.Name)" "A assinatura digital não confere (o arquivo foi modificado). Local: $local" 'Não execute. Clique com o botão direito > Verificar com o Microsoft Defender, e exclua se não for confiável.'; continue }
            if ($inStartup) { Add-Issue 'alto' "Programa sem assinatura abrindo com o Windows: $($f.Name)" "Local: $local" 'Se você não instalou isso, remova da pasta de inicialização e verifique com o Microsoft Defender.' }
            elseif ($pa.p -eq $env:APPDATA -or $pa.p -eq $env:TEMP) { Add-Issue 'medio' "Programa sem assinatura em pasta do sistema: $($f.Name)" "Programas soltos aqui às vezes são instaladores, mas também podem ser vírus. Local: $local" 'Se não reconhece, clique com o botão direito > Verificar com o Microsoft Defender.' }
            elseif ($baixado) { Add-Issue 'medio' "Programa baixado sem assinatura digital: $($f.Name)" "Veio da internet e não tem assinatura de quem fez. Local: $local" 'Só execute se confia no site de onde baixou. Na dúvida, botão direito > Verificar com o Microsoft Defender.' }
        } else {
            if ($inStartup) {
                if ($f.Extension -eq '.lnk') { continue }   # atalhos na inicialização são comuns; a lista de inicialização abaixo cobre
                Add-Issue 'alto' "Script abrindo com o Windows: $($f.Name)" "Local: $local" 'Se você não colocou isso aí, remova e verifique com o Microsoft Defender.'
            } elseif ($baixado -and $f.Extension -ne '.lnk') {
                Add-Issue 'medio' "Script baixado da internet: $($f.Name)" "Arquivos $($f.Extension) podem executar comandos no PC. Local: $local" 'Não abra se não souber o que é. Na dúvida, exclua.'
            }
        }
    }
}
if (-not ($issues | Where-Object { $_.titulo -match 'disfarçada|adulterado|sem assinatura|Script' })) { Add-Ok "Nenhum arquivo suspeito novo ($examinados programas e scripts analisados)" }

# ================= 4. Programas que abrem com o Windows =================
$auto = @()
foreach ($k in 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run', 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Run', 'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run', 'HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce', 'HKLM:\Software\Microsoft\Windows\CurrentVersion\RunOnce') {
    $props = Get-ItemProperty $k
    if (-not $props) { continue }
    foreach ($pp in $props.PSObject.Properties) { if ($pp.Name -notlike 'PS*') { $auto += "registro|$($pp.Name)|$($pp.Value)" } }
}
foreach ($sp in [Environment]::GetFolderPath('Startup'), [Environment]::GetFolderPath('CommonStartup')) { Get-ChildItem $sp -File -Force | ForEach-Object { $auto += "pasta|$($_.Name)|$($_.FullName)" } }
Get-ScheduledTask | Where-Object { $_.TaskPath -notlike '\Microsoft\*' -and $_.State -ne 'Disabled' } | ForEach-Object { $a = @($_.Actions)[0]; $auto += "tarefa|$($_.TaskPath)$($_.TaskName)|$($a.Execute) $($a.Arguments)" }
if (-not $primeiraVez) {
    foreach ($a in $auto) {
        if ($autoAntigo[$a]) { continue }
        $parts = $a -split '\|', 3
        $tipo = switch ($parts[0]) { 'registro' { 'na inicialização do Windows' } 'pasta' { 'na pasta de inicialização' } 'tarefa' { 'como tarefa agendada' } }
        Add-Issue 'medio' "Novo programa $($tipo): $($parts[1])" "Comando: $($parts[2])" 'Se foi você que instalou algo recentemente, tudo bem. Se não reconhece, desative em Gerenciador de Tarefas > Aplicativos de inicialização.'
    }
}
# conta só o que está LIGADO (o Gerenciador de Tarefas guarda os desligados em StartupApproved)
$desligados = @{}
foreach ($k in 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run', 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run', 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run32', 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\StartupFolder', 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\StartupFolder') {
    $p = Get-ItemProperty $k
    if ($p) { foreach ($pp in $p.PSObject.Properties) { if ($pp.Name -notlike 'PS*' -and $pp.Value -is [byte[]] -and ($pp.Value[0] % 2) -eq 1) { $desligados[$pp.Name] = $true } } }
}
$nStartup = @($auto | Where-Object { ($_ -like 'registro|*' -or $_ -like 'pasta|*') -and -not $desligados[($_ -split '\|', 3)[1]] -and ($_ -split '\|', 3)[1] -ne 'desktop.ini' }).Count
if ($nStartup -gt 15) { Add-Issue 'info' "Muitos programas abrindo com o Windows ($nStartup)" 'Isso deixa o computador mais lento para ligar.' 'Desative os que não usa em Gerenciador de Tarefas > Aplicativos de inicialização.' }

# ================= 5. Saúde e desempenho =================
foreach ($dk in @(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3')) {
    if (-not $dk.Size) { continue }
    $pct = [math]::Round($dk.FreeSpace / $dk.Size * 100); $gb = [math]::Round($dk.FreeSpace / 1GB, 1)
    if ($pct -lt 5 -or $gb -lt 5) { Add-Issue 'alto' "Disco $($dk.DeviceID) quase cheio" "Só $gb GB livres ($pct%)." 'Limpe arquivos temporários (menu do Claudinho) e esvazie a lixeira.' }
    elseif ($pct -lt 12) { Add-Issue 'medio' "Disco $($dk.DeviceID) ficando cheio" "$gb GB livres ($pct%)." 'Limpe arquivos temporários e apague downloads antigos.' }
    else { Add-Ok "Disco $($dk.DeviceID) com espaço ($gb GB livres)" }
}
$tempMb = [math]::Round((Get-ChildItem $env:TEMP -Recurse -Force -File -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum / 1MB)
if ($tempMb -gt 1500) { Add-Issue 'info' "Arquivos temporários ocupando $([math]::Round($tempMb / 1024, 1)) GB" 'São sobras de instalações e programas.' 'Use o menu do Claudinho > Segurança e manutenção > Limpar arquivos temporários.' }
try {
    $rb = (New-Object -ComObject Shell.Application).Namespace(10)
    $rbBytes = ($rb.Items() | ForEach-Object { $_.Size } | Measure-Object -Sum).Sum
    if ($rbBytes -gt 2GB) { Add-Issue 'info' "Lixeira com $([math]::Round($rbBytes / 1GB, 1)) GB" 'Arquivos apagados ainda ocupam espaço.' 'Se não precisa de nada lá, esvazie a lixeira.' }
} catch { }
$os = Get-CimInstance Win32_OperatingSystem
$up = (Get-Date) - $os.LastBootUpTime
if ($up.TotalDays -gt 7) { Add-Issue 'info' "PC ligado há $([int]$up.TotalDays) dias sem reiniciar" 'Reiniciar de vez em quando libera memória e conclui atualizações.' 'Reinicie quando puder.' }
if ((Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') -or (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending')) {
    Add-Issue 'medio' 'Atualização do Windows esperando reinício' 'Há atualizações de segurança instaladas que só valem depois de reiniciar.' 'Reinicie o PC quando puder.'
}
$memUso = [math]::Round((1 - $os.FreePhysicalMemory / $os.TotalVisibleMemorySize) * 100)
if ($memUso -gt 90) {
    $top = Get-Process | Sort-Object WorkingSet64 -Descending | Select-Object -First 3 | ForEach-Object { "$($_.ProcessName) ($([math]::Round($_.WorkingSet64 / 1GB, 1)) GB)" }
    Add-Issue 'info' "Memória quase cheia ($memUso%)" "Quem mais usa: $($top -join ', ')." 'Feche programas e abas do navegador que não estiver usando.'
} else { Add-Ok "Memória com folga ($memUso% em uso)" }

# ================= salvar memória, resultado e relatório =================
[IO.File]::WriteAllText($memPath, ([ordered]@{ arquivos = @($arquivosAtuais); inicializacao = @($auto); deteccoes = @($detIds) } | ConvertTo-Json -Depth 5), $utf8)

$ordem = @{ alto = 0; medio = 1; info = 2 }
$lista = @($issues | Sort-Object { $ordem[$_.nivel] })
$res = [ordered]@{
    tipo = 'checkup'; quando = (Get-Date).ToString('o'); primeira_vez = $primeiraVez
    altos = @($lista | Where-Object { $_.nivel -eq 'alto' }).Count; medios = @($lista | Where-Object { $_.nivel -eq 'medio' }).Count; infos = @($lista | Where-Object { $_.nivel -eq 'info' }).Count
    problemas = $lista; ok = @($oks)
}

function H([string]$s) { [System.Net.WebUtility]::HtmlEncode($s) }
$cards = foreach ($i in $lista) {
    $tag = switch ($i.nivel) { 'alto' { 'Atenção' } 'medio' { 'Cuidado' } default { 'Dica' } }
    "<div class='card $($i.nivel)'><span class='tag'>$tag</span><h3>$(H $i.titulo)</h3><p>$(H $i.detalhe)</p><p class='dica'>$(H $i.dica)</p></div>"
}
$okHtml = ($oks | ForEach-Object { "<li>$(H $_)</li>" }) -join ''
$resumo = if ($lista.Count -eq 0) { 'Tudo certo! Nada para resolver hoje.' } else { "$($res.altos) atenção, $($res.medios) cuidado, $($res.infos) dica(s)" }
$html = @"
<!doctype html><html lang="pt-BR"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>Checkup do Claudinho</title>
<style>
:root{--bg:#f6f4f0;--fg:#1e1e1e;--muted:#6b6b6b;--card:#fff;--line:#1e1e1e;--alto:#c0392b;--medio:#d9822b;--info:#2f6fb3;--ok:#2e7d4f}
@media (prefers-color-scheme:dark){:root{--bg:#1c1d21;--fg:#eee;--muted:#a4a4a4;--card:#26282d;--line:#000}}
body{background:var(--bg);color:var(--fg);font:15px/1.5 Tahoma,Verdana,sans-serif;margin:0;padding:24px 16px}
main{max-width:760px;margin:0 auto}
h1{font-size:22px;margin:0 0 4px} .sub{color:var(--muted);margin:0 0 20px}
.card{background:var(--card);border:2px solid var(--line);box-shadow:4px 4px 0 var(--line);padding:12px 16px;margin:0 0 16px}
.card h3{margin:6px 0 4px;font-size:16px;word-break:break-word} .card p{margin:4px 0;word-break:break-word} .dica{color:var(--muted)}
.tag{display:inline-block;font-size:12px;font-weight:bold;color:#fff;padding:1px 8px}
.alto .tag{background:var(--alto)} .medio .tag{background:var(--medio)} .info .tag{background:var(--info)}
.ok{border-color:var(--ok)} .ok li{margin:2px 0}
</style></head><body><main>
<h1>Checkup do Claudinho</h1>
<p class="sub">$(H ((Get-Date).ToString("dddd, dd/MM/yyyy 'às' HH:mm", [Globalization.CultureInfo]::GetCultureInfo('pt-BR')))) · $(H $resumo)</p>
$($cards -join "`n")
<div class="card ok"><h3>Está tudo certo com:</h3><ul>$okHtml</ul></div>
<p class="sub">Análise feita localmente com as ferramentas do Windows, sem usar tokens do Claude. O Claudinho nunca apaga arquivos sozinho.</p>
</main></body></html>
"@
[IO.File]::WriteAllText((Join-Path $AppDir 'relatorio-checkup.html'), $html, $utf8)
[IO.File]::WriteAllText($Out, ($res | ConvertTo-Json -Depth 6), $utf8)
