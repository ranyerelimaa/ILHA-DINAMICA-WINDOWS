# claude-watch.ps1 - vigia leve do Claude "normal" (chat do app e claude.ai no navegador).
# A cada 3 s olha a janela do Claude pela acessibilidade do Windows e avisa o Claudinho
# quando o Claude começa/termina de responder (mesmo arquivo de eventos dos hooks do Claude Code).
# Não lê nem guarda o conteúdo das conversas: só procura os sinais de "respondendo".
param([int]$ParentPid = 0)
$ErrorActionPreference = 'SilentlyContinue'
try { (Get-Process -Id $PID).PriorityClass = 'BelowNormal' } catch { }
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
$AE = [System.Windows.Automation.AutomationElement]; $Scope = [System.Windows.Automation.TreeScope]
$Events = Join-Path $PSScriptRoot 'events.jsonl'
$utf8 = New-Object Text.UTF8Encoding $false

# sinais de que o Claude está respondendo/trabalhando (português e inglês)
$busyNames = @('Interromper resposta', 'O Claude está respondendo', 'Parar resposta', 'Stop response', 'Claude is responding', 'Stop generating')
$busyRx = '(?i)(em execução|executando|running|generating)\s*$|\bEm execução\b'
$nameConds = foreach ($n in $busyNames) { New-Object System.Windows.Automation.PropertyCondition ($AE::NameProperty), $n }
$busyCond = New-Object System.Windows.Automation.OrCondition (, [System.Windows.Automation.Condition[]]$nameConds)
$statusCond = New-Object System.Windows.Automation.PropertyCondition ($AE::ControlTypeProperty), ([System.Windows.Automation.ControlType]::StatusBar)
$docCond = New-Object System.Windows.Automation.PropertyCondition ($AE::ControlTypeProperty), ([System.Windows.Automation.ControlType]::Document)
$btnCond = New-Object System.Windows.Automation.PropertyCondition ($AE::ControlTypeProperty), ([System.Windows.Automation.ControlType]::Button)

function Emit([string]$tipo, [string]$sessao, [string]$msg = '') {
    $line = [ordered]@{ t = (Get-Date).ToString('o'); tipo = $tipo; pasta = ''; msg = $msg; sessao = $sessao; fonte = 'vigia' } | ConvertTo-Json -Compress
    try { [IO.File]::AppendAllText($Events, $line + "`n", $utf8) } catch { }
}

function Test-Busy($win) {
    # pedir o documento "acorda" a acessibilidade do Chromium/Electron
    $null = $win.FindFirst($Scope::Descendants, $docCond)
    if ($win.FindFirst($Scope::Descendants, $busyCond)) { return $true }
    foreach ($s in $win.FindAll($Scope::Descendants, $statusCond)) { if ($s.Current.Name -match $busyRx) { return $true } }
    # conversas rodando em segundo plano aparecem na barra lateral como "NOME Em execução"
    foreach ($b in $win.FindAll($Scope::Descendants, $btnCond)) {
        $n = $b.Current.Name
        if ($n -and $n -notlike 'Mostrar ações*' -and ($n -cmatch '\sEm execução(\s|$)' -or $n -cmatch '\sRunning(\s|$)')) { return $true }
    }
    return $false
}

# ---- estado de segurança do sistema (para a ilha dinâmica), a cada 5 minutos ----
$SysPath = Join-Path $PSScriptRoot 'sistema.json'
function Write-SysStatus {
    $s = [ordered]@{ quando = (Get-Date).ToString('o') }
    $mp = Get-MpComputerStatus
    $outroAv = @(Get-CimInstance -Namespace root/SecurityCenter2 -ClassName AntivirusProduct | ForEach-Object { $_.displayName } | Where-Object { $_ -and $_ -notmatch 'Defender' })
    $s.antivirus = if ($mp) { [bool]$mp.AntivirusEnabled } else { $outroAv.Count -gt 0 }
    $s.tempo_real = if ($mp) { [bool]$mp.RealTimeProtectionEnabled -or $outroAv.Count -gt 0 } else { $outroAv.Count -gt 0 }
    $s.assinatura_dias = if ($mp -and [int]$mp.AntivirusSignatureAge -lt 10000) { [int]$mp.AntivirusSignatureAge } else { 0 }
    $s.firewall_off = @(Get-NetFirewallProfile | Where-Object { -not $_.Enabled }).Count -gt 0
    $det = @(Get-MpThreatDetection | Where-Object { $_.InitialDetectionTime -gt (Get-Date).AddDays(-7) })
    $s.ameacas_ativas = @($det | Where-Object { [int]$_.ThreatStatusID -notin @(2, 3, 4, 5, 6) }).Count
    $s.ameacas_24h = @($det | Where-Object { $_.InitialDetectionTime -gt (Get-Date).AddHours(-24) }).Count
    $s.ultima_ameaca = if ($det.Count) { ($det | Sort-Object InitialDetectionTime -Descending | Select-Object -First 1).InitialDetectionTime.ToString('o') } else { '' }
    $s.reinicio_pendente = (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') -or (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending')
    $s.disco_livre_gb = [math]::Round(((Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$($env:SystemDrive)'").FreeSpace / 1GB), 1)
    # qual atualização está esperando (preparada mas ainda não instalada)
    $s.atualizacao_pendente = ''
    if ($s.reinicio_pendente) {
        $ev = @(Get-WinEvent -FilterHashtable @{ LogName = 'Setup'; StartTime = (Get-Date).AddDays(-14) } -MaxEvents 80 -ErrorAction SilentlyContinue)
        $instaladas = @{}
        foreach ($e in $ev) { if ($e.Message -match 'Package (KB\d+) was successfully changed to the Installed state') { $instaladas[$Matches[1]] = $true } }
        foreach ($e in $ev) { if ($e.Message -match 'Package (KB\d+) was successfully changed to the Staged state' -and -not $instaladas[$Matches[1]]) { $s.atualizacao_pendente = $Matches[1]; break } }
    }
    try { [IO.File]::WriteAllText($SysPath, ($s | ConvertTo-Json), $utf8) } catch { }
}
Write-SysStatus
$loops = 0

# ---- notificações do Windows (para a ilha mostrar) ----
# Usa o "ouvinte de notificações" oficial do Windows. O texto vai para um arquivo temporário
# que o Claudinho esvazia logo depois de ler (nada fica guardado).
$NotifPath = Join-Path $PSScriptRoot 'notificacoes.jsonl'
$notifOk = $false; $seenNotif = New-Object 'System.Collections.Generic.HashSet[uint32]'
try {
    Add-Type -AssemblyName System.Runtime.WindowsRuntime
    [Windows.UI.Notifications.Management.UserNotificationListener, Windows.UI.Notifications, ContentType = WindowsRuntime] | Out-Null
    [Windows.UI.Notifications.UserNotification, Windows.UI.Notifications, ContentType = WindowsRuntime] | Out-Null
    $asTask = ([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object { $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' })[0]
    $listType = [System.Collections.Generic.IReadOnlyList[Windows.UI.Notifications.UserNotification]]
    $listener = [Windows.UI.Notifications.Management.UserNotificationListener]::Current
    if ([string]$listener.GetAccessStatus() -eq 'Allowed') { $notifOk = $true }
} catch { }
function Get-Notifs {
    $task = $asTask.MakeGenericMethod($listType).Invoke($null, @($listener.GetNotificationsAsync([Windows.UI.Notifications.NotificationKinds]::Toast)))
    if (-not $task.Wait(4000)) { return @() }
    return @($task.Result)
}
if ($notifOk) { foreach ($n in (Get-Notifs)) { [void]$seenNotif.Add($n.Id) } }   # as que já estavam lá não contam
function Check-Notifs {
    if (-not $notifOk) { return }
    foreach ($n in (Get-Notifs | Sort-Object { $_.CreationTime })) {
        if (-not $seenNotif.Add($n.Id)) { continue }
        $app = try { [string]$n.AppInfo.DisplayInfo.DisplayName } catch { '' }
        $b = $n.Notification.Visual.GetBinding([Windows.UI.Notifications.KnownNotificationBindings]::ToastGeneric)
        $t = if ($b) { @($b.GetTextElements() | ForEach-Object { [string]$_.Text } | Where-Object { $_ }) } else { @() }
        $titulo = if ($t.Count -gt 0) { $t[0] } else { 'Nova notificação' }
        $texto = if ($t.Count -gt 1) { ($t[1..($t.Count - 1)] -join ' ') } else { '' }
        if ($texto.Length -gt 500) { $texto = $texto.Substring(0, 500) }
        $line = [ordered]@{ t = $n.CreationTime.LocalDateTime.ToString('o'); app = $app; titulo = $titulo; texto = $texto } | ConvertTo-Json -Compress
        try { [IO.File]::AppendAllText($NotifPath, $line + "`n", $utf8) } catch { }
    }
}

# começo da última resposta do Claude na janela (o app mostra "O Claude respondeu: ..." nos botões de ações)
function Get-LastReply([string]$which) {
    try {
        foreach ($w in $AE::RootElement.FindAll($Scope::Children, [System.Windows.Automation.Condition]::TrueCondition)) {
            $pn = try { (Get-Process -Id $w.Current.ProcessId -ErrorAction Stop).ProcessName } catch { '' }
            $ok = if ($which -eq 'claude-app') { $pn -eq 'claude' } else { $pn -in @('chrome', 'msedge', 'firefox', 'brave') -and $w.Current.Name -match 'Claude' }
            if (-not $ok) { continue }
            $last = ''
            foreach ($b in $w.FindAll($Scope::Descendants, $btnCond)) {
                $n = $b.Current.Name
                if ($n -match '(?i)(O Claude respondeu|Claude responded):\s*(.+)$') { $last = $Matches[2] }
            }
            if ($last) { $last = ($last -replace '\s+', ' ').Trim(); if ($last.Length -gt 500) { $last = $last.Substring(0, 500) }; return $last }
        }
    } catch { }
    return ''
}

$state = @{ 'claude-app' = $false; 'claude-web' = $false }
$idleCount = @{ 'claude-app' = 0; 'claude-web' = 0 }
$cycle = 0
while ($true) {
    if ($ParentPid -and -not (Get-Process -Id $ParentPid -ErrorAction SilentlyContinue)) { break }   # Claudinho fechou: vigia também sai
    # notificações a cada 1 s; Claude a cada 3 s
    try { Check-Notifs } catch { }
    $cycle++; if ($cycle % 3 -ne 0) { Start-Sleep -Seconds 1; continue }
    $busy = @{ 'claude-app' = $false; 'claude-web' = $false }
    try {
        foreach ($w in $AE::RootElement.FindAll($Scope::Children, [System.Windows.Automation.Condition]::TrueCondition)) {
            $pn = try { (Get-Process -Id $w.Current.ProcessId -ErrorAction Stop).ProcessName } catch { '' }
            if ($pn -eq 'claude') { if (Test-Busy $w) { $busy['claude-app'] = $true } }
            elseif ($pn -in @('chrome', 'msedge', 'firefox', 'brave') -and $w.Current.Name -match 'Claude') { if (Test-Busy $w) { $busy['claude-web'] = $true } }
        }
    } catch { }
    foreach ($k in @($state.Keys)) {
        if ($busy[$k]) {
            $idleCount[$k] = 0
            if (-not $state[$k]) { $state[$k] = $true; Emit 'start' $k }
        } elseif ($state[$k]) {
            $idleCount[$k]++
            if ($idleCount[$k] -ge 2) { $state[$k] = $false; Emit 'stop-vigia' $k (Get-LastReply $k) }   # 2 leituras seguidas sem sinal (~6 s) = terminou
        }
    }
    $loops++; if ($loops % 100 -eq 0) { Write-SysStatus }   # ~5 min
    Start-Sleep -Seconds 1
}
