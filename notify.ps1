# Chamado pelos hooks do Claude Code (UserPromptSubmit = começou / Stop = terminou / Notification = precisa de você).
# Anota o evento num arquivo que o Claudinho lê para avisar você.
param([string]$Tipo = 'stop')
if ($env:CLAUDINHO -eq '1') { exit 0 }   # conversas do próprio Claudinho não contam
try {
    [Console]::InputEncoding = [Text.Encoding]::UTF8
    $raw = [Console]::In.ReadToEnd()
    $j = $null; try { $j = $raw | ConvertFrom-Json } catch { }
    $cwd = if ($j -and $j.cwd) { [string]$j.cwd } else { '' }
    $pasta = if ($cwd) { Split-Path $cwd -Leaf } else { '' }
    $msg = if ($j -and $j.message) { [string]$j.message } else { '' }
    if ($Tipo -eq 'stop') {
        # começo da resposta final do Claude (para a ilha mostrar o que ele terminou)
        $last = if ($j -and $j.last_assistant_message) { [string]$j.last_assistant_message } else { '' }
        $tp = if ($j) { [string]$j.transcript_path } else { '' }
        if (-not $last -and $tp -and (Test-Path $tp)) {
            try {
                $fs = [IO.File]::Open($tp, 'Open', 'Read', 'ReadWrite')
                try { $take = [math]::Min($fs.Length, 400KB); [void]$fs.Seek(-$take, 'End'); $buf = New-Object byte[] $take; $n = $fs.Read($buf, 0, $take) } finally { $fs.Close() }
                $lines = [Text.Encoding]::UTF8.GetString($buf, 0, $n) -split "`n"
                for ($i = $lines.Count - 1; $i -ge 0 -and -not $last; $i--) {
                    if ($lines[$i] -notmatch '"assistant"') { continue }
                    try { $o = $lines[$i] | ConvertFrom-Json } catch { continue }
                    if ($o.type -ne 'assistant') { continue }
                    foreach ($c in @($o.message.content)) { if ($c.type -eq 'text' -and $c.text.Trim()) { $last = [string]$c.text } }
                }
            } catch { }
        }
        if ($last) {
            $last = ($last -replace '[\*_`#>]', '' -replace '\s+', ' ').Trim()
            if ($last.Length -gt 500) { $last = $last.Substring(0, 500) }
            $msg = $last
        }
    }
    $sid = if ($j -and $j.session_id) { [string]$j.session_id } else { '' }
    $line = [ordered]@{ t = (Get-Date).ToString('o'); tipo = $Tipo; pasta = $pasta; msg = $msg; sessao = $sid } | ConvertTo-Json -Compress
    [IO.File]::AppendAllText((Join-Path $PSScriptRoot 'events.jsonl'), $line + "`n", (New-Object Text.UTF8Encoding $false))
} catch { }
exit 0
