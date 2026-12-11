# Claudinho - assistente pessoal em pixel art + contador de uso do Claude na bandeja.
# Passeia pela tela, conversa em balões de quadrinho, lembra de coisas, avisa quando
# o Claude termina uma tarefa, faz pomodoro, pausas saudáveis e ajuda com textos.
# Requer login feito uma vez no Claude Code CLI (cria ~/.claude/.credentials.json).
param([int]$Delay = 0)

$AppDir  = $PSScriptRoot
$LogPath = Join-Path $AppDir 'log.txt'
$script:lastLogMsg = ''
function Write-Log([string]$msg) {
    if ($msg -eq $script:lastLogMsg) { return }
    $script:lastLogMsg = $msg
    try {
        if ((Test-Path $LogPath) -and (Get-Item $LogPath).Length -gt 200KB) { Remove-Item $LogPath -Force }
        Add-Content -Path $LogPath -Value ("{0:yyyy-MM-dd HH:mm:ss}  {1}" -f (Get-Date), $msg) -Encoding UTF8
    } catch { }
}

if ($Delay -gt 0) { Start-Sleep -Seconds $Delay }   # no login / ao reiniciar depois de um ajuste

# Só uma cópia aberta por vez
$script:mutex = New-Object System.Threading.Mutex($false, 'Local\ClaudeUsageTray')
$gotLock = $false
try { $gotLock = $script:mutex.WaitOne(0) }
catch [System.Threading.AbandonedMutexException] { $gotLock = $true }
if (-not $gotLock) { exit }

trap { Write-Log "ERRO FATAL: $($_.Exception.Message) @ $($_.InvocationInfo.ScriptLineNumber)"; break }
Write-Log "Iniciado (delay=$Delay)"

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type -ReferencedAssemblies System.Windows.Forms, System.Drawing @"
using System; using System.Text; using System.Runtime.InteropServices; using System.Windows.Forms; using System.Drawing;
// Uso de CPU e memória do sistema (rápido, sem contadores de desempenho)
public static class SysInfo {
    [DllImport("kernel32.dll")] static extern bool GetSystemTimes(out long idle, out long kernel, out long user);
    [StructLayout(LayoutKind.Sequential)] public class MEMSTATUS { public uint dwLength = 64; public uint dwMemoryLoad; public ulong a, b, c, d, e, f, g; }
    [DllImport("kernel32.dll")] static extern bool GlobalMemoryStatusEx([In, Out] MEMSTATUS m);
    static long pi, pk, pu;
    public static int Cpu() { long i, k, u; if (!GetSystemTimes(out i, out k, out u)) return -1; long di = i - pi, dk = k - pk, du = u - pu; pi = i; pk = k; pu = u; long tot = dk + du; if (tot <= 0) return 0; return (int)Math.Round((tot - di) * 100.0 / tot); }
    public static int Ram() { var m = new MEMSTATUS(); m.dwLength = (uint)Marshal.SizeOf(typeof(MEMSTATUS)); return GlobalMemoryStatusEx(m) ? (int)m.dwMemoryLoad : -1; }
}
// Janela com transparência de verdade (cantos suaves), para a ilha dinâmica
public class IslandForm : Form {
    [DllImport("user32.dll")] static extern bool UpdateLayeredWindow(IntPtr h, IntPtr hdcDst, ref PT ptDst, ref SZ sz, IntPtr hdcSrc, ref PT ptSrc, int crKey, ref BLEND bl, int flags);
    [DllImport("user32.dll")] static extern IntPtr GetDC(IntPtr h);
    [DllImport("user32.dll")] static extern int ReleaseDC(IntPtr h, IntPtr dc);
    [DllImport("gdi32.dll")] static extern IntPtr CreateCompatibleDC(IntPtr dc);
    [DllImport("gdi32.dll")] static extern bool DeleteDC(IntPtr dc);
    [DllImport("gdi32.dll")] static extern IntPtr SelectObject(IntPtr dc, IntPtr o);
    [DllImport("gdi32.dll")] static extern bool DeleteObject(IntPtr o);
    [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr h, IntPtr a, int x, int y, int cx, int cy, uint f);
    [StructLayout(LayoutKind.Sequential)] struct PT { public int x, y; }
    [StructLayout(LayoutKind.Sequential)] struct SZ { public int cx, cy; }
    [StructLayout(LayoutKind.Sequential, Pack = 1)] struct BLEND { public byte op, flags, alpha, fmt; }
    public IslandForm() { FormBorderStyle = FormBorderStyle.None; ShowInTaskbar = false; StartPosition = FormStartPosition.Manual; TopMost = true; }
    protected override bool ShowWithoutActivation { get { return true; } }
    protected override CreateParams CreateParams { get { var cp = base.CreateParams; cp.ExStyle |= 0x80000 | 0x80 | 0x08000000 | 0x8; return cp; } }
    [DllImport("user32.dll")] static extern int GetWindowLong(IntPtr h, int i);
    [DllImport("user32.dll")] static extern int SetWindowLong(IntPtr h, int i, int v);
    // true = cliques atravessam a ilha e chegam na janela de baixo
    public void SetClickThrough(bool on) {
        int ex = GetWindowLong(Handle, -20);
        int nx = on ? (ex | 0x20) : (ex & ~0x20);
        if (nx != ex) SetWindowLong(Handle, -20, nx);
    }
    public void SetBits(Bitmap bmp, int x, int y) { SetBits(bmp, x, y, 255); }
    public void SetBits(Bitmap bmp, int x, int y, byte alpha) {
        IntPtr scr = GetDC(IntPtr.Zero); IntPtr mem = CreateCompatibleDC(scr);
        IntPtr hb = bmp.GetHbitmap(Color.FromArgb(0)); IntPtr old = SelectObject(mem, hb);
        PT dst = new PT { x = x, y = y }; SZ sz = new SZ { cx = bmp.Width, cy = bmp.Height }; PT src = new PT { x = 0, y = 0 };
        BLEND b = new BLEND { op = 0, flags = 0, alpha = alpha, fmt = 1 };
        UpdateLayeredWindow(Handle, scr, ref dst, ref sz, mem, ref src, 0, ref b, 2);
        SelectObject(mem, old); DeleteObject(hb); DeleteDC(mem); ReleaseDC(IntPtr.Zero, scr);
    }
    public void KeepOnTop() { SetWindowPos(Handle, (IntPtr)(-1), 0, 0, 0, 0, 0x13); }
}
public static class Native {
    [DllImport("user32.dll")] public static extern bool DestroyIcon(IntPtr h);
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] public static extern IntPtr GetShellWindow();
    [DllImport("user32.dll")] public static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetClassName(IntPtr h, StringBuilder sb, int max);
    [DllImport("user32.dll")] static extern bool GetLastInputInfo(ref LASTINPUTINFO i);
    [DllImport("kernel32.dll")] public static extern uint SetThreadExecutionState(uint flags);
    // true = impede suspender/hibernar por inatividade (a tela ainda pode apagar); false = libera
    public static bool KeepAwake(bool on) { return SetThreadExecutionState(on ? 0x80000001u : 0x80000000u) != 0; }
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindow(string c, string n);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindowEx(IntPtr p, IntPtr after, string c, string n);
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
    [StructLayout(LayoutKind.Sequential)] struct LASTINPUTINFO { public uint cbSize; public uint dwTime; }
    // área do relógio e dos ícones da barra de tarefas: { esquerda, topo, direita, base } ou null
    public static int[] TrayArea() {
        IntPtr t = FindWindow("Shell_TrayWnd", null); if (t == IntPtr.Zero) return null;
        IntPtr n = FindWindowEx(t, IntPtr.Zero, "TrayNotifyWnd", null);
        RECT r; if (!GetWindowRect(n != IntPtr.Zero ? n : t, out r)) return null;
        return new int[] { r.L, r.T, r.R, r.B };
    }
    public static uint IdleMs() { var i = new LASTINPUTINFO(); i.cbSize = 8; GetLastInputInfo(ref i); return (uint)Environment.TickCount - i.dwTime; }
    public static uint ForegroundPid() { uint p; GetWindowThreadProcessId(GetForegroundWindow(), out p); return p; }
    public static void ForceForeground(IntPtr h) { keybd_event(0x12, 0, 0, UIntPtr.Zero); keybd_event(0x12, 0, 2, UIntPtr.Zero); SetForegroundWindow(h); }
    public static bool IsFullscreenApp() {
        IntPtr h = GetForegroundWindow();
        if (h == IntPtr.Zero || h == GetShellWindow()) return false;
        uint pid; GetWindowThreadProcessId(h, out pid);
        if (pid == (uint)System.Diagnostics.Process.GetCurrentProcess().Id) return false;
        var sb = new StringBuilder(256); GetClassName(h, sb, 256); string c = sb.ToString();
        if (c == "Progman" || c == "WorkerW" || c == "Shell_TrayWnd" || c == "Shell_SecondaryTrayWnd") return false;
        RECT r; if (!GetWindowRect(h, out r)) return false;
        var s = Screen.FromHandle(h).Bounds;
        return r.L <= s.Left && r.T <= s.Top && r.R >= s.Right && r.B >= s.Bottom;
    }
}
// Janela transparente, sempre por cima, que nunca rouba o foco
public class OverlayForm : Form {
    [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr h, IntPtr a, int x, int y, int cx, int cy, uint f);
    public OverlayForm() { FormBorderStyle = FormBorderStyle.None; ShowInTaskbar = false; StartPosition = FormStartPosition.Manual; TopMost = true; DoubleBuffered = true; BackgroundImageLayout = ImageLayout.None; }
    protected override bool ShowWithoutActivation { get { return true; } }
    protected override CreateParams CreateParams { get { var cp = base.CreateParams; cp.ExStyle |= 0x80 | 0x08000000 | 0x8; return cp; } }
    public void Place(int x, int y, int w, int h) { SetWindowPos(Handle, (IntPtr)(-1), x, y, w, h, 0x10); }
    public void KeepOnTop() { SetWindowPos(Handle, (IntPtr)(-1), 0, 0, 0, 0, 0x13); }
}
// Caixinha de texto (essa recebe o teclado)
public class InputForm : Form {
    [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr h, IntPtr a, int x, int y, int cx, int cy, uint f);
    public InputForm() { FormBorderStyle = FormBorderStyle.None; ShowInTaskbar = false; StartPosition = FormStartPosition.Manual; TopMost = true; DoubleBuffered = true; BackgroundImageLayout = ImageLayout.None; KeyPreview = true; }
    protected override CreateParams CreateParams { get { var cp = base.CreateParams; cp.ExStyle |= 0x80 | 0x8; return cp; } }
    public void Place(int x, int y, int w, int h) { SetWindowPos(Handle, (IntPtr)(-1), x, y, w, h, 0x10); }
}
// Atalho de teclado global
public class HotkeyWindow : NativeWindow {
    [DllImport("user32.dll")] static extern bool RegisterHotKey(IntPtr h, int id, uint mods, uint vk);
    public event EventHandler Pressed;
    public bool Ok;
    public HotkeyWindow(uint mods, uint vk) { CreateHandle(new CreateParams()); Ok = RegisterHotKey(Handle, 1, mods, vk); }
    protected override void WndProc(ref Message m) { if (m.Msg == 0x0312 && Pressed != null) Pressed(this, EventArgs.Empty); base.WndProc(ref m); }
}
"@
[Native]::SetProcessDPIAware() | Out-Null
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$CredPath   = Join-Path $env:USERPROFILE '.claude\.credentials.json'
$ClaudeExe  = Join-Path $env:USERPROFILE '.local\bin\claude.exe'
$UsageUrl   = 'https://api.anthropic.com/api/oauth/usage'
$ClaudeApp  = 'shell:AppsFolder\Claude_pzs8sxrjxfjjc!Claude'
$RefreshMin = 5
$ConfigPath = Join-Path $AppDir 'config.json'
$StatePath  = Join-Path $AppDir 'state.json'
$EventsPath = Join-Path $AppDir 'events.jsonl'
$CachePath  = Join-Path $AppDir 'last-usage.json'
$TmpDir     = Join-Path $AppDir 'tmp'
if (-not (Test-Path $TmpDir)) { New-Item -ItemType Directory $TmpDir | Out-Null }
$PtBR = [Globalization.CultureInfo]::GetCultureInfo('pt-BR')

# ================= Configuração e estado =================
function Save-Json($path, $obj) { [IO.File]::WriteAllText($path, ($obj | ConvertTo-Json -Depth 10), (New-Object Text.UTF8Encoding $false)) }

$DefaultConfig = [ordered]@{
    modelo                  = 'haiku'
    modelo_ajustes          = 'sonnet'
    skin                    = 'auto'
    estilo                  = 'pixel'
    cidade_clima            = ''
    pausas_saudaveis        = $true
    agua_min                = 60
    alongar_min             = 90
    vista_min               = 30
    nao_perturbe_tela_cheia = $true
    avisar_tarefas_claude   = $true
    pomodoro_foco_min       = 25
    pomodoro_pausa_min      = 5
    aniversarios            = @()
    checkup_diario          = $true
    ilha_dinamica           = $true
    claudinho_na_ilha       = $false
    ilha_notificacoes       = $true
    ilha_noticias           = $true
    ilha_ignorar_apps       = @()
    rotinas = @(
        [ordered]@{ nome = 'Revisar meu código'; pedido = 'Revise o código que eu alterei hoje e aponte possíveis bugs' },
        [ordered]@{ nome = 'Planejar meu dia'; pedido = 'Me ajude a organizar as tarefas de hoje por prioridade' },
        [ordered]@{ nome = 'Resumo dos e-mails de hoje'; pedido = 'Resuma os e-mails importantes que recebi hoje' }
    )
}
function Load-Config {
    $cfg = $null
    if (Test-Path $ConfigPath) { try { $cfg = Get-Content $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json } catch { Write-Log "config.json inválido: $($_.Exception.Message)" } }
    if (-not $cfg) { Save-Json $ConfigPath $DefaultConfig; $cfg = Get-Content $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json }
    foreach ($k in $DefaultConfig.Keys) { if ($null -eq $cfg.$k) { $cfg | Add-Member -NotePropertyName $k -NotePropertyValue $DefaultConfig[$k] -Force } }
    return $cfg
}
function Save-Config { Save-Json $ConfigPath $script:cfg }
$script:cfg = Load-Config

$script:reminders = New-Object System.Collections.ArrayList
$script:lastMorning = ''
function Load-State {
    if (-not (Test-Path $StatePath)) { return }
    try {
        $s = Get-Content $StatePath -Raw -Encoding UTF8 | ConvertFrom-Json
        $script:lastMorning = [string]$s.ultimo_bom_dia
        $script:lastCheckup = [string]$s.ultimo_checkup
        foreach ($r in @($s.lembretes)) {
            if (-not $r) { continue }
            $q = if ($r.quando -is [DateTime]) { $r.quando } else { [DateTime]::Parse([string]$r.quando) }
            $ini = if ($r.inicio) { if ($r.inicio -is [DateTime]) { $r.inicio } else { [DateTime]::Parse([string]$r.inicio) } } else { $q }
            $pers = [bool]$r.persistente
            if ($pers -and $ini -le (Get-Date)) { $q = (Get-Date).AddSeconds(20) }   # PC ligou de novo: lembra logo
            $rid = if ($r.id) { [string]$r.id } else { [guid]::NewGuid().ToString('N').Substring(0, 8) }
            [void]$script:reminders.Add([pscustomobject]@{ id = $rid; quando = $q; inicio = $ini; texto = [string]$r.texto; persistente = $pers })
        }
    } catch { Write-Log "state.json inválido: $($_.Exception.Message)" }
}
function Save-State {
    $list = @($script:reminders | Sort-Object quando | ForEach-Object { [ordered]@{ id = $_.id; quando = $_.quando.ToString('o'); inicio = $_.inicio.ToString('o'); texto = $_.texto; persistente = [bool]$_.persistente } })
    Save-Json $StatePath ([ordered]@{ ultimo_bom_dia = $script:lastMorning; ultimo_checkup = $script:lastCheckup; lembretes = $list })
}
$script:lastCheckup = ''
Load-State

# ================= Estado geral =================
$script:bubbleQueue   = New-Object System.Collections.ArrayList
$script:bubbleVisible = $false
$script:bubbleItem    = $null
$script:bubblePage    = 0
$script:bubbleUntil   = [DateTime]::MinValue
$script:pendingItem   = $null
$script:inputOpen     = $false
$script:inputText     = ''
$script:caretOn       = $true
$script:job           = $null
$script:renewProc     = $null
$script:lastRenew     = [DateTime]::MinValue
$script:dnd           = $false
$script:userHidden    = $false
$script:tempShown     = $false
$script:mood          = 'unknown'
$script:prevFive      = $null
$script:pomo          = @{ phase = 'off'; until = [DateTime]::MinValue }
$script:weatherTask   = $null
$script:nextMorningCheck = (Get-Date).AddSeconds(12)
$script:lastHover     = [DateTime]::MinValue
$now0 = Get-Date
$script:nextHealth = @{ agua = $now0.AddMinutes([int]$script:cfg.agua_min); alongar = $now0.AddMinutes([int]$script:cfg.alongar_min); vista = $now0.AddMinutes([int]$script:cfg.vista_min) }

# ================= Uso do plano (bandeja) =================
function Get-Creds {
    if (-not (Test-Path $CredPath)) { return $null }
    try { return (Get-Content $CredPath -Raw | ConvertFrom-Json) } catch { return $null }
}

# Renova o login pedindo ao próprio Claude Code (mensagem mínima no Haiku), sem travar a tela.
function Update-Token($creds) {
    if ($script:renewProc -and -not $script:renewProc.HasExited) { throw 'Renovando o login...' }
    if (([DateTime]::Now - $script:lastRenew).TotalMinutes -lt 30) { throw 'Aguardando para renovar o login' }
    $script:lastRenew = [DateTime]::Now
    if (-not (Test-Path $ClaudeExe)) { throw 'Claude Code não encontrado' }
    Write-Log 'Renovando login pelo Claude Code...'
    $psi = New-Object Diagnostics.ProcessStartInfo
    $psi.FileName = "$env:WINDIR\System32\cmd.exe"
    $psi.Arguments = "/d /s /c `"`"$ClaudeExe`" -p ok --model haiku < nul > nul 2>&1`""
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.WorkingDirectory = $AppDir
    $psi.EnvironmentVariables['CLAUDINHO'] = '1'
    $script:renewProc = [Diagnostics.Process]::Start($psi)
    throw 'Renovando o login...'
}
function Check-Renew {
    if (-not $script:renewProc -or -not $script:renewProc.HasExited) { return }
    $script:renewProc = $null
    $o = (Get-Creds).claudeAiOauth
    if ($o) { Write-Log ("Login renovado, expira: {0}" -f [DateTimeOffset]::FromUnixTimeMilliseconds([int64]$o.expiresAt).ToLocalTime()) }
    Refresh-Tray
}

function Get-Usage {
    $creds = Get-Creds
    if (-not $creds -or -not $creds.claudeAiOauth) { throw 'NOLOGIN' }
    $now = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
    if ($creds.claudeAiOauth.expiresAt -and $creds.claudeAiOauth.expiresAt -lt ($now + 60000)) { Update-Token $creds }
    $headers = @{ Authorization = "Bearer $($creds.claudeAiOauth.accessToken)"; 'anthropic-beta' = 'oauth-2025-04-20' }
    try {
        return Invoke-RestMethod -Uri $UsageUrl -Headers $headers -TimeoutSec 20
    } catch {
        if ($_.Exception.Response -and [int]$_.Exception.Response.StatusCode -eq 401) { Update-Token $creds }
        throw
    }
}

function New-TextIcon([string]$text, [System.Drawing.Color]$bg) {
    $bmp = New-Object System.Drawing.Bitmap 32, 32
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'; $g.TextRenderingHint = 'AntiAliasGridFit'
    $g.Clear([System.Drawing.Color]::Transparent)
    $brush = New-Object System.Drawing.SolidBrush $bg
    $g.FillEllipse($brush, 0, 0, 31, 31)
    $size = if ($text.Length -ge 3) { 12 } else { 16 }
    $font = New-Object System.Drawing.Font 'Segoe UI', $size, ([System.Drawing.FontStyle]::Bold), ([System.Drawing.GraphicsUnit]::Pixel)
    $sf = New-Object System.Drawing.StringFormat; $sf.Alignment = 'Center'; $sf.LineAlignment = 'Center'
    $g.DrawString($text, $font, [System.Drawing.Brushes]::White, (New-Object System.Drawing.RectangleF 0, 1, 32, 32), $sf)
    $g.Dispose(); $font.Dispose(); $brush.Dispose()
    $h = $bmp.GetHicon()
    $icon = [System.Drawing.Icon]::FromHandle($h).Clone()
    [Native]::DestroyIcon($h) | Out-Null
    $bmp.Dispose()
    return $icon
}

function Format-Reset($iso) {
    if (-not $iso) { return '' }
    $span = ([DateTimeOffset]::Parse($iso) - [DateTimeOffset]::Now)
    if ($span.TotalMinutes -lt 0) { return '' }
    if ($span.TotalHours -ge 24) { return " ({0}d{1}h)" -f [int][math]::Floor($span.TotalDays), $span.Hours }
    return " ({0}h{1:00})" -f [int][math]::Floor($span.TotalHours), $span.Minutes
}
function Format-ResetLong($iso) {
    if (-not $iso) { return 'em breve' }
    $span = ([DateTimeOffset]::Parse($iso) - [DateTimeOffset]::Now)
    if ($span.TotalMinutes -lt 1) { return 'em instantes' }
    if ($span.TotalHours -ge 24) { return "em {0}d {1}h" -f [int][math]::Floor($span.TotalDays), $span.Hours }
    if ($span.TotalHours -ge 1) { return "em {0}h{1:00}" -f [int][math]::Floor($span.TotalHours), $span.Minutes }
    return "em $([int]$span.TotalMinutes) min"
}

# Humor pelo limite de 5h (o semanal não conta): quanto mais perto do limite, mais cansado
function Get-Mood($five) {
    if ($five -lt 50) { 'happy' } elseif ($five -lt 70) { 'focus' } elseif ($five -lt 85) { 'sleepy' } elseif ($five -lt 95) { 'tired' } else { 'exhausted' }
}

$tray = New-Object System.Windows.Forms.NotifyIcon
$tray.Visible = $true
$script:lastIcon = $null
function Set-TrayIcon($text, $color, $tip) {
    $new = New-TextIcon $text $color
    $tray.Icon = $new
    if ($script:lastIcon) { $script:lastIcon.Dispose() }
    $script:lastIcon = $new
    if ($tip.Length -gt 63) { $tip = $tip.Substring(0, 63) }   # limite do Windows para a dica
    $tray.Text = $tip
    if ($text -eq '?') { $script:mood = 'unknown' }
}

function Show-Usage($u, [string]$note) {
    $five = [math]::Round([double]$u.five_hour.utilization)
    $week = [math]::Round([double]$u.seven_day.utilization)
    $color = if ($five -ge 90) { [System.Drawing.Color]::FromArgb(200, 40, 40) }
             elseif ($five -ge 70) { [System.Drawing.Color]::FromArgb(214, 120, 0) }
             else { [System.Drawing.Color]::FromArgb(193, 95, 60) }
    $tip = "Claude 5h: $five%$(Format-Reset $u.five_hour.resets_at)`nSemana: $week%$(Format-Reset $u.seven_day.resets_at)$note"
    Set-TrayIcon "$five" $color $tip
    $script:mood = Get-Mood $five
    $script:u5 = $five; $script:uW = $week; $script:u5Reset = $u.five_hour.resets_at; $script:uWReset = $u.seven_day.resets_at; $script:islDirty = $true
    # Claudinho comenta quando o uso muda de faixa
    $prev = $script:prevFive; $script:prevFive = $five
    if ($null -ne $prev -and -not $note) {
        $r = Format-ResetLong $u.five_hour.resets_at
        if ($prev -lt 95 -and $five -ge 95)     { Say "Tô exausto... $five% do limite de 5h. Renova $r." 'tired' 'alert' -secs 12; Island-Flash "Limite de 5h em $five%" "Renova $r" 'alert' 10 -action 'usage' -mood 'tired' }
        elseif ($prev -lt 85 -and $five -ge 85) { Say "Uaaah, tô ficando cansado: $five% do limite de 5h. Renova $r." 'yawn' 'alert' -secs 10; Island-Flash "Limite de 5h em $five%" "Renova $r" 'warn' 8 -action 'usage' -mood 'yawn' }
        elseif ($prev -lt 70 -and $five -ge 70) { Say "Começando a dar sono... $five% do limite de 5h. Renova $r." 'yawn' -secs 8; Island-Flash "Limite de 5h em $five%" "Renova $r" 'warn' 6 -action 'usage' -mood 'yawn' }
        elseif ($prev -lt 50 -and $five -ge 50) { Say "Já usamos metade do limite de 5h ($five%). Renova $r." 'think' -secs 8; Island-Flash "Metade do limite de 5h usada" "Renova $r" 'info' 6 -action 'usage' -mood 'think' }
        elseif ($prev -ge 20 -and $five -le 5)  { Say 'O limite de 5h renovou! Pode usar à vontade.' 'dance' 'success' -secs 8; Island-Flash 'Limite de 5h renovado' 'Pode usar à vontade' 'ok' 6 -mood 'dance' }
    }
}

function Get-Cache {
    if (-not (Test-Path $CachePath)) { return $null }
    try { return (Get-Content $CachePath -Raw | ConvertFrom-Json) } catch { return $null }
}

function Refresh-Tray {
    try {
        $u = Get-Usage
        @{ savedAt = [DateTimeOffset]::Now.ToString('o'); usage = $u } | ConvertTo-Json -Depth 10 | Set-Content $CachePath -Encoding UTF8
        Show-Usage $u ''
    } catch {
        $err = $_.Exception.Message
        Write-Log "Falha ao atualizar: $err"
        $cache = Get-Cache
        if ($err -ne 'NOLOGIN' -and $cache) {
            $mins = [int]([DateTimeOffset]::Now - [DateTimeOffset]::Parse($cache.savedAt)).TotalMinutes
            Show-Usage $cache.usage "`n(há $mins min)"
        } else {
            $msg = if ($err -eq 'NOLOGIN') { 'Faça /login no Claude Code' } elseif ($err -match '429') { 'Muitas consultas, já já tento de novo' } else { "Erro: $err" }
            Set-TrayIcon '?' ([System.Drawing.Color]::Gray) "Claude - $msg"
        }
    }
}

function Set-AlwaysVisible {
    try {
        Get-ChildItem 'HKCU:\Control Panel\NotifyIconSettings' -ErrorAction Stop | ForEach-Object {
            $v = Get-ItemProperty $_.PSPath
            if ($v.ExecutablePath -like '*\WindowsPowerShell\v1.0\powershell.exe' -and $v.IsPromoted -ne 1) {
                Set-ItemProperty -Path $_.PSPath -Name IsPromoted -Value 1 -Type DWord
            }
        }
    } catch { }
}

# ================= Desenho do Claudinho (grade 16x16) =================
$ColBody  = [System.Drawing.Color]::FromArgb(217, 119, 87)
$ColDark  = [System.Drawing.Color]::FromArgb(30, 30, 30)
$ColSweat = [System.Drawing.Color]::FromArgb(110, 198, 255)
$ColZ     = [System.Drawing.Color]::FromArgb(235, 235, 235)
$ColHeart = [System.Drawing.Color]::FromArgb(255, 80, 110)
$ColBang  = [System.Drawing.Color]::FromArgb(255, 210, 60)
$ColBodyDark = [System.Drawing.Color]::FromArgb(170, 85, 60)
$ColWood     = [System.Drawing.Color]::FromArgb(160, 110, 65)
$ColWoodDark = [System.Drawing.Color]::FromArgb(115, 75, 45)
$ColScreen   = [System.Drawing.Color]::FromArgb(35, 55, 95)
$ColCode1    = [System.Drawing.Color]::FromArgb(110, 220, 130)
$ColCode2    = [System.Drawing.Color]::FromArgb(240, 180, 90)
$ColKeys     = [System.Drawing.Color]::FromArgb(185, 185, 195)
$ColRed     = [System.Drawing.Color]::FromArgb(210, 40, 45)
$ColRedDark = [System.Drawing.Color]::FromArgb(150, 25, 35)
$ColSnow    = [System.Drawing.Color]::FromArgb(248, 248, 248)
$ColGold    = [System.Drawing.Color]::FromArgb(250, 200, 40)
$ColGreen   = [System.Drawing.Color]::FromArgb(20, 150, 70)
$ColBlue    = [System.Drawing.Color]::FromArgb(40, 80, 200)
$ColPink    = [System.Drawing.Color]::FromArgb(250, 150, 180)
$ColStraw   = [System.Drawing.Color]::FromArgb(225, 185, 95)
$ColStrawDark = [System.Drawing.Color]::FromArgb(180, 135, 60)
$ColPatch   = [System.Drawing.Color]::FromArgb(70, 110, 190)
$ColPole    = [System.Drawing.Color]::FromArgb(120, 90, 60)
$ColWitch   = [System.Drawing.Color]::FromArgb(70, 35, 95)
$ColOrange  = [System.Drawing.Color]::FromArgb(245, 130, 30)
$ColConf1   = [System.Drawing.Color]::FromArgb(240, 60, 120)
$ColConf2   = [System.Drawing.Color]::FromArgb(60, 170, 240)
$ColConf3   = [System.Drawing.Color]::FromArgb(255, 215, 50)
$ColConf4   = [System.Drawing.Color]::FromArgb(120, 220, 90)
$script:skin = ''
$KeyColor = [System.Drawing.Color]::FromArgb(255, 0, 255)   # vira transparente
$script:brushes = @{}
function Get-Brush($c) {
    $k = $c.ToArgb()
    if (-not $script:brushes.ContainsKey($k)) { $script:brushes[$k] = New-Object System.Drawing.SolidBrush $c }
    return $script:brushes[$k]
}

function Build-Mascot([string]$mood, [int]$f) {
    $px = New-Object System.Collections.ArrayList
    $add = { param($x, $y, $w, $h, $c) for ($i = 0; $i -lt $w; $i++) { for ($j = 0; $j -lt $h; $j++) { [void]$px.Add(@(($x + $i), ($y + $j), $c)) } } }
    $dx = 0; $dy = 0
    switch ($mood) {
        'happy'     { $dy = @(0, -1, -2, -1)[$f % 4] }
        'focus'     { $dx = @(0, 1, 0, -1)[$f % 4] }
        'worried'   { $dx = @(-1, 1, -1, 1)[$f % 4] }
        'tired'     { $dy = 1 }
        'love'      { $dy = @(0, -2, -3, -2, 0, -1, -2, -1)[$f % 8] }
        'surprise'  { $dy = @(0, -2, -1, 0, 0, 0, 0, 0)[$f % 8] }
        'dance'     { $dx = @(-1, 0, 1, 0)[$f % 4]; $dy = @(0, -1)[$f % 2] }
        'walk'      { $dy = @(0, -1)[$f % 2] }
        'walksweat' { $dy = @(0, -1)[$f % 2] }
        'walktired' { $dy = @(1, 2)[$f % 2] }
        'sit'       { $dy = 2 }
        'sitsleepy' { $dy = 2 + @(0, 0, 0, 1, 1, 1, 0, 0)[$f % 8] }   # cabeça pesando
        'desk'      { $dx = -3; $dy = @(0, 0, 0, 0, 0, 0, -1, 0)[$f % 8] }   # sentado à mesa, à esquerda do computador
        'yawn'      { $dy = @(0, 0, -1, -1, -1, 0, 0, 0)[$f % 8] }    # espreguiça
    }
    $isSit = ($mood -eq 'sit' -or $mood -eq 'sitsleepy' -or $mood -eq 'desk')
    # corpo
    $bodyH = if ($mood -eq 'tired') { 7 } else { 8 }
    & $add (3 + $dx) (4 + $dy + (8 - $bodyH)) 10 $bodyH $ColBody
    # pernas
    if (-not $isSit) {
        foreach ($lx in 4, 6, 9, 11) {
            $h = 2; $legY = 12 + $dy
            if ($mood -eq 'focus' -or $mood -like 'walk*') { if ((($lx -eq 4 -or $lx -eq 9) -and $f % 2 -eq 0) -or (($lx -eq 6 -or $lx -eq 11) -and $f % 2 -eq 1)) { $h = 1 } }
            if ($mood -eq 'tired') { $h = 1; $legY = 13 }
            if ($legY + $h -gt 16) { $h = 16 - $legY }
            & $add ($lx + $dx) $legY 1 $h $ColBody
        }
    }
    # braços
    if ($mood -like 'walk*') {
        if ($f % 2 -eq 0) { & $add 1 (6 + $dy) 2 2 $ColBody; & $add 13 (8 + $dy) 2 2 $ColBody }
        else { & $add 1 (8 + $dy) 2 2 $ColBody; & $add 13 (6 + $dy) 2 2 $ColBody }
    } elseif ($mood -eq 'desk') {
        # (as mãozinhas digitando são desenhadas junto com a mesa, por cima)
    } elseif ($mood -eq 'knock') {
        & $add 1 (7 + $dy) 2 2 $ColBody
        if ($f % 2 -eq 0) { & $add 13 (3 + $dy) 1 4 $ColBody; & $add 13 (2 + $dy) 2 2 $ColBody }   # braço puxado para trás
    } elseif ($isSit) {
        & $add 1 (9 + $dy) 2 2 $ColBody; & $add 13 (9 + $dy) 2 2 $ColBody
    } elseif ($mood -eq 'yawn') {
        if ($f % 8 -ge 2 -and $f % 8 -le 4) { & $add 2 (2 + $dy) 1 4 $ColBody; & $add 13 (2 + $dy) 1 4 $ColBody }   # braços pra cima
        else { & $add 1 (8 + $dy) 2 2 $ColBody; & $add 13 (8 + $dy) 2 2 $ColBody }
    } elseif ($mood -eq 'think') {
        & $add 1 (7 + $dy) 2 2 $ColBody; & $add 11 (10 + $dy) 2 2 $ColBody
    } elseif ($mood -eq 'love' -or $mood -eq 'surprise') {
        & $add (2 + $dx) (2 + $dy) 1 4 $ColBody; & $add (13 + $dx) (2 + $dy) 1 4 $ColBody
    } elseif ($mood -eq 'dance') {
        if ($f % 2 -eq 0) { & $add (2 + $dx) (2 + $dy) 1 4 $ColBody; & $add (13 + $dx) (8 + $dy) 2 2 $ColBody }
        else { & $add (1 + $dx) (8 + $dy) 2 2 $ColBody; & $add (13 + $dx) (2 + $dy) 1 4 $ColBody }
    } elseif ($mood -eq 'happy') {
        if ($f % 2 -eq 0) { & $add 2 (2 + $dy) 1 4 $ColBody; & $add 13 (8 + $dy) 2 2 $ColBody }
        else { & $add 1 (8 + $dy) 2 2 $ColBody; & $add 13 (2 + $dy) 1 4 $ColBody }
    } elseif ($mood -eq 'tired') {
        & $add (1 + $dx) (10 + $dy) 2 2 $ColBody; & $add (13 + $dx) (10 + $dy) 2 2 $ColBody
    } else {
        & $add (1 + $dx) (7 + $dy) 2 2 $ColBody; & $add (13 + $dx) (7 + $dy) 2 2 $ColBody
    }
    # rosto
    switch ($mood) {
        'happy' {
            if ($f % 8 -eq 7) { & $add (5 + $dx) (7 + $dy) 2 1 $ColDark; & $add (9 + $dx) (7 + $dy) 2 1 $ColDark }
            else { & $add (5 + $dx) (6 + $dy) 1 2 $ColDark; & $add (10 + $dx) (6 + $dy) 1 2 $ColDark }
            & $add (6 + $dx) (9 + $dy) 4 1 $ColDark; & $add (5 + $dx) (8 + $dy) 1 1 $ColDark; & $add (10 + $dx) (8 + $dy) 1 1 $ColDark
        }
        'focus' {
            $look = if ($dx -ge 0) { 1 } else { 0 }
            & $add (5 + $dx + $look) (6 + $dy) 1 2 $ColDark; & $add (9 + $dx + $look) (6 + $dy) 1 2 $ColDark
            & $add (7 + $dx) (9 + $dy) 2 1 $ColDark
        }
        'worried' {
            & $add (5 + $dx) (6 + $dy) 2 2 $ColDark; & $add (9 + $dx) (6 + $dy) 2 2 $ColDark
            & $add (7 + $dx) (9 + $dy) 2 2 $ColDark
            & $add 14 (1 + ($f % 3)) 1 2 $ColSweat
        }
        'tired' {
            & $add 4 (8 + $dy) 3 1 $ColDark; & $add 9 (8 + $dy) 3 1 $ColDark
            $zy = 2 - ($f % 3)
            & $add 11 $zy 4 1 $ColZ; & $add 13 ($zy + 1) 1 1 $ColZ; & $add 12 ($zy + 2) 1 1 $ColZ; & $add 11 ($zy + 3) 4 1 $ColZ
        }
        'love' {
            & $add (4 + $dx) (7 + $dy) 1 1 $ColDark; & $add (5 + $dx) (6 + $dy) 1 1 $ColDark; & $add (6 + $dx) (7 + $dy) 1 1 $ColDark
            & $add (9 + $dx) (7 + $dy) 1 1 $ColDark; & $add (10 + $dx) (6 + $dy) 1 1 $ColDark; & $add (11 + $dx) (7 + $dy) 1 1 $ColDark
            & $add (6 + $dx) (9 + $dy) 4 1 $ColDark
            $hy = 2 - ($f % 3)
            & $add 12 $hy 1 1 $ColHeart; & $add 14 $hy 1 1 $ColHeart; & $add 12 ($hy + 1) 3 1 $ColHeart; & $add 13 ($hy + 2) 1 1 $ColHeart
        }
        'surprise' {
            & $add (5 + $dx) (6 + $dy) 2 2 $ColDark; & $add (9 + $dx) (6 + $dy) 2 2 $ColDark
            & $add (7 + $dx) (9 + $dy) 2 2 $ColDark
            & $add 15 0 1 3 $ColBang; & $add 15 4 1 1 $ColBang
        }
        'dance' {
            & $add (5 + $dx) (6 + $dy) 1 2 $ColDark; & $add (10 + $dx) (6 + $dy) 1 2 $ColDark
            & $add (6 + $dx) (9 + $dy) 4 1 $ColDark; & $add (5 + $dx) (8 + $dy) 1 1 $ColDark; & $add (10 + $dx) (8 + $dy) 1 1 $ColDark
            $nx = @(0, 12, 0, 1)[$f % 4]; $ny = 1 - ($f % 2)
            & $add ($nx + 1) $ny 1 3 $ColZ; & $add $nx ($ny + 2) 1 1 $ColZ; & $add ($nx + 2) $ny 1 1 $ColZ
        }
        'walk' {
            if ($f % 8 -eq 5) { & $add 6 (7 + $dy) 2 1 $ColDark; & $add 10 (7 + $dy) 2 1 $ColDark }
            else { & $add 7 (6 + $dy) 1 2 $ColDark; & $add 11 (6 + $dy) 1 2 $ColDark }
            & $add 8 (9 + $dy) 3 1 $ColDark
        }
        'walksweat' {
            & $add 6 (6 + $dy) 2 2 $ColDark; & $add 10 (6 + $dy) 2 2 $ColDark
            & $add 8 (9 + $dy) 2 2 $ColDark
            & $add 1 (1 + ($f % 3)) 1 2 $ColSweat; & $add 0 (3 + ($f % 2)) 1 1 $ColSweat
        }
        'walktired' {
            & $add 5 (8 + $dy) 3 1 $ColDark; & $add 10 (8 + $dy) 2 1 $ColDark
            & $add 8 (10 + $dy) 2 1 $ColDark
        }
        'sit' {
            if ($f % 8 -eq 7) { & $add 5 (7 + $dy) 2 1 $ColDark; & $add 9 (7 + $dy) 2 1 $ColDark }
            else { & $add 5 (6 + $dy) 1 2 $ColDark; & $add 10 (6 + $dy) 1 2 $ColDark }
            & $add 7 (9 + $dy) 2 1 $ColDark
        }
        'desk' {
            # olhando para o monitor, concentrado (pisca de vez em quando)
            if ($f % 8 -eq 4) { & $add (4 + $dx) (7 + $dy) 2 1 $ColDark; & $add (9 + $dx) (7 + $dy) 2 1 $ColDark }
            else { & $add (6 + $dx) (6 + $dy) 1 2 $ColDark; & $add (11 + $dx) (6 + $dy) 1 2 $ColDark }
            # mesa
            & $add 0 11 16 1 $ColWood; & $add 0 12 16 1 $ColWoodDark
            & $add 1 13 1 3 $ColWoodDark; & $add 14 13 1 3 $ColWoodDark
            # monitor com código passando
            & $add 10 3 6 6 $ColDark
            & $add 11 4 4 4 $ColScreen
            $cols = @($ColCode1, $ColCode2, $ColSnow, $ColCode1)
            for ($r = 0; $r -lt 4; $r++) { $w = 1 + (($f + $r * 3) % 4); if ($w -gt 4) { $w = 4 }; & $add 11 (4 + $r) $w 1 $cols[($f + $r) % 4] }
            & $add 12 9 2 1 $ColDark; & $add 11 10 4 1 $ColDark          # pezinho do monitor
            # teclado e mãozinhas digitando
            & $add 5 10 5 1 $ColKeys
            if ($f % 2 -eq 0) { & $add 5 9 2 1 $ColBody; & $add 8 10 2 1 $ColBody } else { & $add 5 10 2 1 $ColBody; & $add 8 9 2 1 $ColBody }
            # canequinha de café
            & $add 0 9 2 2 $ColSnow; & $add 2 9 1 1 $ColSnow
        }
        'knock' {
            # batendo na tela: cara determinada; no golpe, o punho vem para frente com faíscas
            & $add 5 (6 + $dy) 2 1 $ColDark; & $add 6 (7 + $dy) 1 1 $ColDark; & $add 9 (6 + $dy) 2 1 $ColDark; & $add 9 (7 + $dy) 1 1 $ColDark
            & $add 6 (9 + $dy) 3 1 $ColDark
            if ($f % 2 -eq 1) {
                # punho redondinho, bem pertinho da tela
                & $add 11 (6 + $dy) 3 1 $ColDark; & $add 11 (11 + $dy) 3 1 $ColDark
                & $add 10 (7 + $dy) 1 4 $ColDark; & $add 14 (7 + $dy) 1 4 $ColDark
                & $add 11 (7 + $dy) 3 4 $ColBody
                & $add 11 (8 + $dy) 1 1 $ColBodyDark; & $add 13 (8 + $dy) 1 1 $ColBodyDark; & $add 12 (9 + $dy) 1 1 $ColBodyDark   # dedos
                & $add 15 (4 + $dy) 1 1 $ColBang; & $add 15 (12 + $dy) 1 1 $ColBang; & $add 9 (4 + $dy) 1 1 $ColBang   # faíscas
                & $add 15 (7 + $dy) 1 3 $ColZ                         # risquinhos do impacto
            }
        }
        'sitsleepy' {
            # olhos pesados, quase fechando
            if ($f % 8 -ge 3 -and $f % 8 -le 5) { & $add 4 (7 + $dy) 3 1 $ColDark; & $add 9 (7 + $dy) 3 1 $ColDark }
            else { & $add 5 (7 + $dy) 2 1 $ColDark; & $add 9 (7 + $dy) 2 1 $ColDark; & $add 5 (6 + $dy) 2 1 $ColBody }
            & $add 7 (9 + $dy) 2 1 $ColDark
        }
        'yawn' {
            # bocejo: olhos espremidos e bocão aberto
            & $add 4 (7 + $dy) 3 1 $ColDark; & $add 9 (7 + $dy) 3 1 $ColDark
            $ph = $f % 8
            if ($ph -ge 1 -and $ph -le 5) {
                $mh = if ($ph -ge 2 -and $ph -le 4) { 3 } else { 2 }
                & $add 7 (9 + $dy) 2 $mh $ColDark
                if ($ph -eq 3) { & $add 13 (5 + $dy) 1 1 $ColSweat }   # lagriminha de sono
            } else { & $add 7 (10 + $dy) 2 1 $ColDark }
        }
        'think' {
            & $add 6 (5 + $dy) 1 2 $ColDark; & $add 11 (5 + $dy) 1 2 $ColDark
            & $add 7 (9 + $dy) 3 1 $ColDark
            for ($k = 0; $k -le ($f % 4) -and $k -lt 3; $k++) { & $add (9 + $k * 2) 1 1 1 $ColZ }
        }
        default {
            $look = @(0, 1, 0, -1)[$f % 4]
            & $add (5 + $look) (6 + $dy) 1 2 $ColDark; & $add (10 + $look) (6 + $dy) 1 2 $ColDark
        }
    }
    # ---- skins de datas comemorativas (desenhadas por cima, acompanham pulos e direção) ----
    $top = 4 + $dy + (8 - $bodyH); $x0 = $dx
    $confetti = {
        param($f)
        $cs = @($ColConf1, $ColConf2, $ColConf3, $ColConf4)
        & $add 1 (($f + 0) % 6) 1 1 $cs[0]; & $add 14 (($f + 3) % 6) 1 1 $cs[1]
        & $add 0 (($f + 1) % 6 + 2) 1 1 $cs[2]; & $add 15 (($f + 4) % 6 + 1) 1 1 $cs[3]
    }
    switch ($script:skin) {
        'natal' {
            # gorro de Papai Noel
            & $add (3 + $x0) $top 10 1 $ColSnow
            & $add (4 + $x0) ($top - 1) 8 1 $ColRed;  & $add (4 + $x0) ($top - 1) 2 1 $ColRedDark
            & $add (5 + $x0) ($top - 2) 6 1 $ColRed;  & $add (5 + $x0) ($top - 2) 1 1 $ColRedDark
            & $add (7 + $x0) ($top - 3) 4 1 $ColRed
            & $add (10 + $x0) ($top - 4) 2 1 $ColRed
            & $add (12 + $x0) ($top - 5) 2 2 $ColSnow
        }
        'ano-novo' {
            # chapéu de festa listrado + confete
            & $add (5 + $x0) ($top - 1) 6 1 $ColConf2
            & $add (6 + $x0) ($top - 2) 4 1 $ColConf3
            & $add (6 + $x0) ($top - 3) 4 1 $ColConf2
            & $add (7 + $x0) ($top - 4) 2 1 $ColConf3
            & $add (7 + $x0) ($top - 5) 2 1 $ColGold
            & $confetti $f
        }
        'carnaval' {
            # cocar de plumas com faixa de paetês + confete
            & $add (3 + $x0) $top 10 1 $ColGold
            for ($k = 4; $k -le 12; $k += 2) { & $add ($k + $x0) $top 1 1 $ColConf1 }
            & $add (4 + $x0) ($top - 4) 1 4 $ColGreen;  & $add (4 + $x0) ($top - 5) 1 1 $ColGold
            & $add (7 + $x0) ($top - 5) 2 5 $ColConf1;  & $add (7 + $x0) ($top - 6) 2 1 $ColGold
            & $add (11 + $x0) ($top - 4) 1 4 $ColConf2; & $add (11 + $x0) ($top - 5) 1 1 $ColGold
            & $confetti $f
        }
        'pascoa' {
            # orelhas de coelho (a direita dobra de vez em quando)
            & $add (4 + $x0) ($top - 5) 2 5 $ColSnow; & $add (5 + $x0) ($top - 4) 1 3 $ColPink
            if ($f % 4 -eq 2) { & $add (10 + $x0) ($top - 3) 2 3 $ColSnow; & $add (12 + $x0) ($top - 4) 2 2 $ColSnow; & $add (10 + $x0) ($top - 2) 1 1 $ColPink }
            else { & $add (10 + $x0) ($top - 5) 2 5 $ColSnow; & $add (10 + $x0) ($top - 4) 1 3 $ColPink }
        }
        'junina' {
            # chapéu de palha com remendo
            & $add (1 + $x0) $top 14 1 $ColStraw
            for ($k = 2; $k -le 13; $k += 3) { & $add ($k + $x0) $top 1 1 $ColStrawDark }
            & $add (4 + $x0) ($top - 1) 8 1 $ColRed
            & $add (4 + $x0) ($top - 3) 8 2 $ColStraw
            & $add (5 + $x0) ($top - 2) 1 1 $ColStrawDark; & $add (8 + $x0) ($top - 3) 1 1 $ColStrawDark
            & $add (9 + $x0) ($top - 3) 2 2 $ColPatch
        }
        'independencia' {
            # faixa verde e amarela + bandeirinha do Brasil
            & $add (3 + $x0) $top 10 1 $ColGreen
            for ($k = 4; $k -le 12; $k += 2) { & $add ($k + $x0) $top 1 1 $ColGold }
            & $add (11 + $x0) ($top - 4) 1 4 $ColPole
            $wave = if ($f % 2 -eq 0) { 0 } else { 1 }
            & $add (12 + $x0) ($top - 4 + $wave) 4 3 $ColGreen
            & $add (12 + $x0) ($top - 3 + $wave) 1 1 $ColGold; & $add (15 + $x0) ($top - 3 + $wave) 1 1 $ColGold
            & $add (13 + $x0) ($top - 3 + $wave) 2 1 $ColBlue
        }
        'criancas' {
            # boné de hélice (a hélice gira)
            & $add (5 + $x0) ($top - 1) 3 1 $ColConf1; & $add (8 + $x0) ($top - 1) 3 1 $ColBlue
            & $add (6 + $x0) ($top - 2) 2 1 $ColGold;  & $add (8 + $x0) ($top - 2) 2 1 $ColGreen
            & $add (11 + $x0) ($top - 1) 2 1 $ColConf1   # aba
            & $add (7 + $x0) ($top - 3) 2 1 $ColDark
            if ($f % 2 -eq 0) { & $add (4 + $x0) ($top - 4) 4 1 $ColConf1; & $add (8 + $x0) ($top - 4) 4 1 $ColBlue }
            else { & $add (7 + $x0) ($top - 4) 2 1 $ColGold }
        }
        'aniversario' {
            # chapéu de aniversário de bolinhas + confete
            & $add (5 + $x0) ($top - 1) 6 1 $ColConf1
            & $add (6 + $x0) ($top - 2) 4 1 $ColConf1
            & $add (6 + $x0) ($top - 3) 4 1 $ColConf1
            & $add (7 + $x0) ($top - 4) 2 1 $ColConf1
            & $add (6 + $x0) ($top - 1) 1 1 $ColSnow; & $add (9 + $x0) ($top - 1) 1 1 $ColSnow
            & $add (8 + $x0) ($top - 2) 1 1 $ColSnow; & $add (7 + $x0) ($top - 3) 1 1 $ColSnow
            & $add (6 + $x0) ($top - 6) 4 2 $ColGold                   # pompom
            & $add (3 + $x0) $top 1 1 $ColDark; & $add (12 + $x0) $top 1 1 $ColDark   # elástico
            & $confetti $f
        }
        'halloween' {
            # chapéu de bruxa
            & $add (1 + $x0) $top 14 1 $ColWitch
            & $add (5 + $x0) ($top - 1) 6 1 $ColOrange; & $add (7 + $x0) ($top - 1) 2 1 $ColGold
            & $add (5 + $x0) ($top - 2) 6 1 $ColWitch
            & $add (6 + $x0) ($top - 3) 4 1 $ColWitch
            & $add (7 + $x0) ($top - 4) 3 1 $ColWitch
            & $add (9 + $x0) ($top - 5) 2 1 $ColWitch
            & $add (11 + $x0) ($top - 6) 1 1 $ColWitch
        }
    }
    return $px
}

# Datas comemorativas: devolve a skin do dia (ou a escolhida no menu)
function Get-Easter([int]$y) {
    # algoritmo de Meeus/Jones/Butcher (calendário gregoriano)
    $a = $y % 19; $b = [math]::Floor($y / 100); $c = $y % 100; $d = [math]::Floor($b / 4); $e = $b % 4
    $f = [math]::Floor(($b + 8) / 25); $g = [math]::Floor(($b - $f + 1) / 3); $h = (19 * $a + $b - $d - $g + 15) % 30
    $i = [math]::Floor($c / 4); $k = $c % 4; $l = (32 + 2 * $e + 2 * $i - $h - $k) % 7; $m = [math]::Floor(($a + 11 * $h + 22 * $l) / 451)
    $month = [math]::Floor(($h + $l - 7 * $m + 114) / 31); $day = (($h + $l - 7 * $m + 114) % 31) + 1
    return (Get-Date -Year $y -Month $month -Day $day).Date
}
$SkinNames = [ordered]@{
    'natal' = 'Natal (1 a 26/dez)'; 'ano-novo' = 'Ano Novo (27/dez a 2/jan)'; 'carnaval' = 'Carnaval'; 'pascoa' = 'Páscoa'
    'junina' = 'Festa Junina (junho)'; 'independencia' = 'Independência (1 a 7/set)'; 'criancas' = 'Dia das Crianças (10 a 12/out)'; 'halloween' = 'Dia das Bruxas e do Saci (25 a 31/out)'
    'aniversario' = 'Aniversário (nos aniversários cadastrados)'
}

# ---- aniversários (cadastrados no config.json) ----
function Get-BirthdayList {
    $out = @()
    foreach ($b in @($script:cfg.aniversarios)) {
        if (-not $b -or -not $b.data) { continue }
        try { $dt = [DateTime]::ParseExact([string]$b.data, 'yyyy-MM-dd', $null) } catch { continue }
        $out += [pscustomobject]@{ nome = [string]$b.nome; nasc = $dt; relacao = [string]$b.relacao }
    }
    return $out
}
function Get-NextBirthday($b, [DateTime]$from) {
    $y = $from.Year
    $n = Get-Date -Year $y -Month $b.nasc.Month -Day ([math]::Min($b.nasc.Day, [DateTime]::DaysInMonth($y, $b.nasc.Month))) -Hour 0 -Minute 0 -Second 0
    if ($n.Date -lt $from.Date) { $y++; $n = Get-Date -Year $y -Month $b.nasc.Month -Day ([math]::Min($b.nasc.Day, [DateTime]::DaysInMonth($y, $b.nasc.Month))) -Hour 0 -Minute 0 -Second 0 }
    return $n.Date
}
function Get-BirthdaysOn([DateTime]$d) { @(Get-BirthdayList | Where-Object { (Get-NextBirthday $_ $d) -eq $d.Date }) }
function Get-BirthdayNotices([DateTime]$d) {
    $notes = @()
    foreach ($b in (Get-BirthdayList)) {
        $next = Get-NextBirthday $b $d
        $days = ($next - $d.Date).Days
        $age = $next.Year - $b.nasc.Year
        $rel = switch ($b.relacao) { 'esposa' { ', sua esposa' } 'esposo' { ', seu esposo' } 'filha' { ', sua filha' } 'filho' { ', seu filho' } 'mae' { ', sua mãe' } 'pai' { ', seu pai' } default { '' } }
        $art = if ($b.relacao -in @('esposo', 'filho', 'pai')) { 'do' } else { 'da' }
        $ele = if ($b.relacao -in @('esposo', 'filho', 'pai')) { 'Ele' } else { 'Ela' }
        if ($b.relacao -eq 'voce') {
            if ($days -eq 0) { $notes += @{ t = "Parabéns, $($b.nome)! Hoje você faz $age anos! Feliz aniversário! Que seu dia seja incrível, cheio de alegria e bolo!"; mood = 'dance'; style = 'success' } }
        } elseif ($days -eq 0) {
            $notes += @{ t = "Hoje é aniversário $art $($b.nome)$rel! $ele faz $age anos. Já deu os parabéns?"; mood = 'love'; style = 'success' }
        } elseif ($days -eq 1) {
            $notes += @{ t = "Amanhã é aniversário $art $($b.nome)$rel! $ele vai fazer $age anos."; mood = 'surprise'; style = 'alert' }
        } elseif ($days -eq 7) {
            $notes += @{ t = "Falta uma semana para o aniversário $art $($b.nome)$rel ($($next.ToString('dd/MM'))). Já pensou no presente?"; mood = 'think'; style = 'normal' }
        }
    }
    return $notes
}
function Get-CalendarSkin([DateTime]$dt) {
    $d = $dt.Date; $mo = $d.Month; $dd = $d.Day
    if (($mo -eq 12 -and $dd -ge 27) -or ($mo -eq 1 -and $dd -le 2)) { return 'ano-novo' }
    if ($mo -eq 12) { return 'natal' }
    $easter = Get-Easter $d.Year
    if ($d -ge $easter.AddDays(-51) -and $d -le $easter.AddDays(-46)) { return 'carnaval' }   # sexta até quarta de cinzas
    if ($d -ge $easter.AddDays(-3) -and $d -le $easter.AddDays(1)) { return 'pascoa' }
    if ($mo -eq 6) { return 'junina' }
    if ($mo -eq 9 -and $dd -le 7) { return 'independencia' }
    if ($mo -eq 10 -and $dd -ge 10 -and $dd -le 12) { return 'criancas' }
    if ($mo -eq 10 -and $dd -ge 25) { return 'halloween' }
    return ''
}
function Get-ActiveSkin {
    $sel = [string]$script:cfg.skin
    if ($sel -and $sel -ne 'auto') { if ($sel -eq 'nenhuma') { return '' } else { return $sel } }
    if (@(Get-BirthdaysOn (Get-Date)).Count -gt 0) { return 'aniversario' }   # aniversário vence as outras datas
    return Get-CalendarSkin (Get-Date)
}
$SkinPhrases = @{
    'natal'         = @('Ho ho ho!', 'Já montou a árvore?', 'Feliz Natal!', 'Cadê meu panetone?')
    'ano-novo'      = @('Feliz Ano Novo!', 'Bora pular as sete ondas?', 'Já fez a lista de metas?', 'Que venha um ano incrível!')
    'carnaval'      = @('Ê, Carnaval!', 'Cadê o bloco?', 'Olha a serpentina!', 'Bora pro frevo!')
    'pascoa'        = @('Feliz Páscoa!', 'Cadê os ovos de chocolate?', 'Pulei igual coelho!')
    'junina'        = @('Arraiá!', 'Olha a cobra! É mentira!', 'Viva São João!', 'Anarriê!', 'Cadê a pamonha?')
    'independencia' = @('Viva o Brasil!', 'Independência ou morte!', 'Verde e amarelo!')
    'criancas'      = @('Feliz Dia das Crianças!', 'Bora brincar?', 'Pega-pega! Tá com você!')
    'halloween'     = @('Buuu!', 'Gostosuras ou travessuras?', 'Hoje também é Dia do Saci!')
    'aniversario'   = @('Parabéns pra você!', 'Cadê o bolo?', 'Hoje tem festa!', 'Feliz aniversário!', 'Nessa data querida!')
}
function Get-SpecialGreeting([DateTime]$d, [string]$greet) {
    $e = Get-Easter $d.Year
    switch ($d.ToString('MM-dd')) {
        '12-24' { return "$greet! Hoje é véspera de Natal! Ho ho ho!" }
        '12-25' { return 'Feliz Natal! Ho ho ho! Que seu dia seja cheio de alegria.' }
        '12-31' { return "$greet! Hoje é Réveillon! Último dia do ano, bora fechar com chave de ouro." }
        '01-01' { return "Feliz $($d.Year)! Que seja um ano incrível!" }
        '06-24' { return "$greet! Viva São João! Hoje é dia de forró, fogueira e pamonha!" }
        '09-07' { return "$greet! Hoje é 7 de Setembro, Dia da Independência! Viva o Brasil!" }
        '10-12' { return "$greet! Feliz Dia das Crianças! Bora brincar um pouquinho hoje?" }
        '10-31' { return "$greet! Hoje é Dia das Bruxas e também Dia do Saci! Buuu!" }
    }
    if ($d.Date -eq $e) { return "Feliz Páscoa! $greet!" }
    if ($d.Date -eq $e.AddDays(-47)) { return "$greet! Hoje é terça de Carnaval! Ê, folia!" }
    return $null
}
function Update-Skin {
    $s = Get-ActiveSkin
    if ($s -ne $script:skin) { $script:skin = $s; $script:petCache = @{}; $script:lastKey = '' }
}

# ================= Janela do Claudinho =================
$dpi = [System.Drawing.Graphics]::FromHwnd([IntPtr]::Zero).DpiX
$IslandOnly = [bool]$script:cfg.claudinho_na_ilha -and [bool]$script:cfg.ilha_dinamica   # Claudinho mora só na ilha (sem passear pela tela)
$AsciiStyle = ([string]$script:cfg.estilo -eq 'ascii')
$PetScale = if ($AsciiStyle) { [math]::Max(10, [int][math]::Round(10 * $dpi / 96)) } else { [math]::Max(2, [int][math]::Round(3 * $dpi / 96)) }   # pixel: 48px | ascii: 160px
$PetSize  = 16 * $PetScale

# ---- estilo ASCII: cada "pixel" vira 2 caracteres coloridos sobre um fundinho escuro ----
$AsciiFont  = New-Object System.Drawing.Font('Consolas', [single]($PetScale * 0.95), [System.Drawing.FontStyle]::Bold, [System.Drawing.GraphicsUnit]::Pixel)
$AsciiMid   = 'Qo0B8$&%Q0'.ToCharArray()
$ColAsciiBg = [System.Drawing.Color]::FromArgb(14, 14, 20)
function Render-AsciiFrame([string]$mood, [int]$f, [int]$dir) {
    $grid = @{}
    $off = if ($script:skin) { 2 } else { 0 }
    foreach ($p in (Build-Mascot $mood ($f % 8))) {
        $x = $p[0]; if ($dir -lt 0) { $x = 15 - $x }; $y = $p[1] + $off
        if ($x -ge 0 -and $x -lt 16 -and $y -ge 0 -and $y -lt 16) { $grid["$x,$y"] = $p[2] }
    }
    $cw = $PetScale / 2.0
    $bmp = New-Object System.Drawing.Bitmap $PetSize, $PetSize
    $g = [System.Drawing.Graphics]::FromImage($bmp); $g.Clear($KeyColor)
    $g.TextRenderingHint = 'SingleBitPerPixelGridFit'   # letras nítidas: sem borrão rosa nas bordas
    $bg = Get-Brush $ColAsciiBg
    foreach ($k in $grid.Keys) { $xy = $k -split ','; $g.FillRectangle($bg, [int]$xy[0] * $PetScale, [int]$xy[1] * $PetScale, $PetScale, $PetScale) }
    foreach ($k in $grid.Keys) {
        $xy = $k -split ','; $px = [int]$xy[0]; $py = [int]$xy[1]; $col = $grid[$k]
        $nL = -not $grid.ContainsKey("$($px - 1),$py"); $nR = -not $grid.ContainsKey("$($px + 1),$py")
        $nU = -not $grid.ContainsKey("$px,$($py - 1)"); $nD = -not $grid.ContainsKey("$px,$($py + 1)")
        for ($s = 0; $s -lt 2; $s++) {
            $eL = $nL -and $s -eq 0; $eR = $nR -and $s -eq 1
            $h = [math]::Abs(($px * 73856093) -bxor ($py * 19349663) -bxor ($f * 83492791) -bxor ($s * 2654435))
            $glyph = if ($nU -and $eL) { '/' } elseif ($nU -and $eR) { '\' } elseif ($nD -and $eL) { '\' } elseif ($nD -and $eR) { '/' }
                     elseif ($eL -or $eR) { '|' } elseif ($nU) { '_' } elseif ($nD) { '-' }
                     else { $lum = ($col.R + $col.G + $col.B) / 3; if ($lum -gt 215) { 'B' } else { [string]$AsciiMid[$h % $AsciiMid.Length] } }
            # olhos/boca (cores escuras) viram caracteres claros; o resto tem leve variação de brilho
            if ($col.R -lt 70 -and $col.G -lt 70 -and $col.B -lt 70) { $cc = [System.Drawing.Color]::FromArgb(235, 235, 240) }
            else {
                $kk = @(0.85, 1.0, 1.12, 0.95)[$h % 4]
                $cc = [System.Drawing.Color]::FromArgb([math]::Min(255, [int]($col.R * $kk)), [math]::Min(255, [int]($col.G * $kk)), [math]::Min(255, [int]($col.B * $kk)))
            }
            $g.DrawString($glyph, $AsciiFont, (Get-Brush $cc), [single]($px * $PetScale + $s * $cw - 1), [single]($py * $PetScale - 1))
        }
    }
    $g.Dispose()
    return $bmp
}
$U        = [math]::Max(1, [int][math]::Round(1 * $dpi / 96))   # "pixel" dos balões (1 = texto pequeno)

$script:petCache = @{}
function Get-PetFrame([string]$mood, [int]$f, [int]$dir) {
    $key = "$mood-$($f % 8)-$dir"
    if ($script:petCache.ContainsKey($key)) { return $script:petCache[$key] }
    if ($AsciiStyle) { $a = Render-AsciiFrame $mood $f $dir; $script:petCache[$key] = $a; return $a }
    $bmp = New-Object System.Drawing.Bitmap $PetSize, $PetSize
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.Clear($KeyColor)
    $off = if ($script:skin) { 2 } else { 0 }   # com chapéu, desce 2 "pixels" para caber
    foreach ($p in (Build-Mascot $mood ($f % 8))) {
        $x = $p[0]; if ($dir -lt 0) { $x = 15 - $x }
        $y = $p[1] + $off
        if ($x -ge 0 -and $x -lt 16 -and $y -ge 0 -and $y -lt 16) { $g.FillRectangle((Get-Brush $p[2]), $x * $PetScale, $y * $PetScale, $PetScale, $PetScale) }
    }
    $g.Dispose()
    $script:petCache[$key] = $bmp
    return $bmp
}

function New-Overlay {
    $f = New-Object OverlayForm
    $f.BackColor = $KeyColor; $f.TransparencyKey = $KeyColor
    return $f
}
$pet = New-Overlay
$pet.Text = 'Claudinho'
$pet.Cursor = [System.Windows.Forms.Cursors]::Hand
$pet.AllowDrop = $true
$bubble = New-Overlay
$bubble.Text = 'Claudinho diz'
$bubble.Cursor = [System.Windows.Forms.Cursors]::Hand
$inputForm = New-Object InputForm
$inputForm.BackColor = $KeyColor; $inputForm.TransparencyKey = $KeyColor
$inputForm.Text = 'Fale com o Claudinho'

$wa0 = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
$script:px = [double]($wa0.Right - $PetSize - 120); $script:py = [double]($wa0.Bottom - $PetSize)
$script:petState = 'idle'; $script:petAction = 'look'; $script:petUntil = (Get-Date).AddSeconds(2)
$script:tx = $script:px; $script:ty = $script:py; $script:dir = -1
$script:pf = 0; $script:tickCount = 0; $script:lastKey = ''
$script:reaction = $null; $script:reactionUntil = [DateTime]::MinValue
$script:arriveDo = $null; $script:urgent = $false
$script:vx = 0.0; $script:vy = 0.0
$script:mdown = $false; $script:dragMoved = $false

function Move-Pet { $pet.Place([int]$script:px, [int]$script:py, $PetSize, $PetSize) }
function Set-Idle([string]$action, [double]$secs) { $script:petState = 'idle'; $script:petAction = $action; $script:petUntil = (Get-Date).AddSeconds($secs) }
function Set-Reaction([string]$mood, [double]$secs) { $script:reaction = $mood; $script:reactionUntil = (Get-Date).AddSeconds($secs) }
function Get-WalkMood {
    switch ($script:mood) {
        'sleepy'    { if ($script:pf % 8 -lt 4) { 'walk' } else { 'walktired' } }   # alterna, já meio cansado
        'tired'     { 'walktired' }
        'exhausted' { 'walktired' }
        default     { 'walk' }
    }
}
function Get-WalkSpeed { switch ($script:mood) { 'happy' { 2.0 } 'focus' { 1.5 } 'sleepy' { 1.0 } 'tired' { 0.65 } 'exhausted' { 0.4 } default { 1.2 } } }
function Get-WalkAnim  { switch ($script:mood) { 'sleepy' { 7 } 'tired' { 10 } 'exhausted' { 13 } default { 5 } } }

function Choose-Action {
    $opts = switch ($script:mood) {
        'happy'     { @('happy', 'dance', 'love', 'look', 'think', 'sit', 'happy') }
        'focus'     { @('look', 'think', 'sit', 'happy', 'think') }
        'sleepy'    { @('yawn', 'sit', 'look', 'think', 'yawn', 'sitsleepy') }
        'tired'     { @('yawn', 'sitsleepy', 'tired', 'yawn', 'sitsleepy', 'tired') }
        'exhausted' { @('tired', 'tired', 'yawn', 'tired', 'sitsleepy') }
        default     { @('look', 'think', 'sit') }
    }
    $a = Get-Random -InputObject $opts
    if ($script:skin -and $SkinPhrases[$script:skin] -and $script:mood -in @('happy', 'focus', 'unknown') -and (Get-Random -Maximum 100) -lt 6 -and $script:bubbleQueue.Count -eq 0) {
        Say (Pick-Phrase $SkinPhrases[$script:skin]) 'love' -secs 3
    }
    # cansado = descansa mais tempo entre as caminhadas
    $secs = switch ($script:mood) {
        'sleepy'    { Get-Random -Minimum 4 -Maximum 9 }
        'tired'     { Get-Random -Minimum 6 -Maximum 13 }
        'exhausted' { Get-Random -Minimum 10 -Maximum 22 }
        default     { Get-Random -Minimum 2.5 -Maximum 6.5 }
    }
    if ($a -eq 'tired') { $secs += 4 }
    Set-Idle $a $secs
}

function Clamp-ToScreen([double]$x, [double]$y) {
    $scr = [System.Windows.Forms.Screen]::FromPoint((New-Object System.Drawing.Point ([int]$x), ([int]$y)))
    $wa = $scr.WorkingArea
    $x = [math]::Max($wa.Left, [math]::Min($x, $wa.Right - $PetSize))
    $y = [math]::Max($wa.Top, [math]::Min($y, $wa.Bottom - $PetSize))
    return @($x, $y)
}

function Walk-To([double]$x, [double]$y, [string]$arrive = $null, [bool]$urgent = $false) {
    if ($IslandOnly) {   # morando na ilha: não anda; só faz o que faria ao chegar
        $script:petState = 'idle'; $script:arriveDo = $null; $script:urgent = $false
        if ($arrive -eq 'input') { Open-Input }
        return
    }
    $c = Clamp-ToScreen $x $y
    $script:tx = [double]$c[0]; $script:ty = [double]$c[1]
    $script:petState = 'walk'; $script:arriveDo = $arrive; $script:urgent = $urgent
}

function Choose-Target {
    # cansado: só dá uns passinhos por perto, em vez de viajar
    if ($script:mood -in @('tired', 'exhausted')) {
        $reach = if ($script:mood -eq 'exhausted') { 120 } else { 250 }
        Walk-To ($script:px + (Get-Random -Minimum (-$reach) -Maximum $reach)) ($script:py + (Get-Random -Minimum -40 -Maximum 40))
        return
    }
    # de vez em quando vem visitar o mouse
    if ($script:mood -ne 'sleepy' -and (Get-Random -Maximum 100) -lt 12) {
        $c = [System.Windows.Forms.Cursor]::Position
        $side = if ((Get-Random -Maximum 2) -eq 0) { -$PetSize - 12 } else { 12 }
        Walk-To ($c.X + $side) ($c.Y - $PetSize / 2) 'hello'
        return
    }
    # viagem de peregrino: destinos longe, às vezes em outro monitor
    $screens = [System.Windows.Forms.Screen]::AllScreens
    for ($try = 0; $try -lt 10; $try++) {
        $wa = (Get-Random -InputObject $screens).WorkingArea
        $x = Get-Random -Minimum $wa.Left -Maximum ([math]::Max($wa.Left + 1, $wa.Right - $PetSize))
        $y = if ((Get-Random -Maximum 100) -lt 55) { $wa.Bottom - $PetSize } else { Get-Random -Minimum $wa.Top -Maximum ([math]::Max($wa.Top + 1, $wa.Bottom - $PetSize)) }
        if ([math]::Sqrt([math]::Pow($x - $script:px, 2) + [math]::Pow($y - $script:py, 2)) -gt 350) { break }
    }
    Walk-To $x $y
}

function Get-HoldMood {
    if ($script:atDesk) { $script:dir = 1; return 'desk' }   # trabalhando à mesa: fica ali até o Claude terminar
    if ($script:bubbleVisible -and $script:bubbleItem) { return $script:bubbleItem.mood }
    if ($script:inputOpen) { return 'look' }
    if ($script:job) { return 'think' }
    if ($script:checkupProc -and $script:checkupManual) { return 'look' }   # inspecionando o PC
    if ($script:pomo.phase -eq 'focus') { return 'sit' }
    return $null
}

function Arrive {
    $script:urgent = $false
    if ($script:pendingItem) { $it = $script:pendingItem; $script:pendingItem = $null; Show-Bubble $it; return }
    if ($script:arriveDo) {
        $a = $script:arriveDo; $script:arriveDo = $null
        switch ($a) {
            'input' { Set-Idle 'look' 3; Open-Input }
            'hello' { Set-Idle 'happy' 3 }
            'here'  { Set-Idle 'happy' 3; Say 'Oi! Tô aqui.' 'happy' -secs 3 }
            'sit'   { Set-Idle 'sit' 5 }
            'desk'  { $script:atDesk = $true; $script:dir = 1; Set-Idle 'desk' 5 }
            default { Choose-Action }
        }
        return
    }
    Choose-Action
}

function Step-Fall {
    $script:vy += 1.1; $script:px += $script:vx; $script:py += $script:vy; $script:vx *= 0.99
    $vs = [System.Windows.Forms.SystemInformation]::VirtualScreen
    if ($script:px -lt $vs.Left) { $script:px = $vs.Left; $script:vx = -$script:vx * 0.5 }
    if ($script:px -gt $vs.Right - $PetSize) { $script:px = $vs.Right - $PetSize; $script:vx = -$script:vx * 0.5 }
    $wa = [System.Windows.Forms.Screen]::FromPoint((New-Object System.Drawing.Point ([int]($script:px + $PetSize / 2)), ([int]($script:py + $PetSize / 2)))).WorkingArea
    if ($script:py -lt $wa.Top) { $script:py = $wa.Top; $script:vy = 0 }
    $floor = $wa.Bottom - $PetSize
    if ($script:py -ge $floor) {
        $script:py = $floor
        if ($script:vy -gt 7) { $script:vy = -$script:vy * 0.35; $script:vx *= 0.7 }
        else {
            $script:vy = 0; $script:vx = 0
            Set-Idle 'look' 2; Set-Reaction 'surprise' 1.2
            if ((Get-Random -Maximum 100) -lt 45) { Say (Pick-Phrase @('Ai! Essa doeu.', 'Uau, que voo!', 'De novo! De novo!', 'Tô tonto...', 'Pousei!', 'Que tombo!', 'Me larga não, hein!', 'Voei igual passarinho!')) 'surprise' -secs 3 }
        }
    }
    Move-Pet
}

function Step-Pet {
    $now = Get-Date; $mood = 'look'; $animEvery = 6; $forceFrame = $null
    switch ($script:petState) {
        'follow' {
            Step-Follow
            $kp = Get-KnockPhase
            if ($null -ne $kp) {
                # toc-toc: punho na tela e a "tela" treme junto
                $mood = 'knock'; $forceFrame = $kp
                if ($kp -eq 1) { $pet.Place([int]$script:px + (Get-Random -Minimum -3 -Maximum 4), [int]$script:py + (Get-Random -Minimum -2 -Maximum 3), $PetSize, $PetSize) }
                else { Move-Pet }
            }
            elseif ($script:chasing) { $mood = 'walk'; $animEvery = 3 }   # correndo, perninhas a mil
            else {
                # alcançou: alterna entre a expressão do aviso e um pulinho de "ei, olha aqui!"
                $mood = if (($now.Second % 3) -eq 0) { 'surprise' } elseif ($script:bubbleItem) { $script:bubbleItem.mood } else { 'surprise' }
                if ($mood -in @('sit', 'sitsleepy', 'tired', 'look', 'think')) { $mood = 'happy' }
                $animEvery = 4
            }
        }
        'drag' { $mood = 'surprise'; $animEvery = 4 }
        'fall' { Step-Fall; $mood = 'surprise'; $animEvery = 4 }
        'walk' {
            $dx = $script:tx - $script:px; $dy = $script:ty - $script:py
            $dist = [math]::Sqrt($dx * $dx + $dy * $dy)
            $sp = if ($script:urgent) { 6.0 } else { Get-WalkSpeed }
            $mood = if ($script:urgent) { 'walk' } else { Get-WalkMood }
            $animEvery = if ($script:urgent) { 3 } else { Get-WalkAnim }
            if ($dist -le $sp) { $script:px = $script:tx; $script:py = $script:ty; Move-Pet; Arrive }
            else {
                $script:px += $dx / $dist * $sp; $script:py += $dy / $dist * $sp
                if ([math]::Abs($dx) -gt 1) { $script:dir = if ($dx -gt 0) { 1 } else { -1 } }
                Move-Pet
            }
        }
        default {
            $hold = Get-HoldMood
            if ($hold) { $mood = $hold }
            else { if ($now -gt $script:petUntil) { Choose-Target }; $mood = $script:petAction }
            $animEvery = switch ($mood) { 'tired' { 18 } 'yawn' { 11 } 'sit' { 9 } 'think' { 12 } 'worried' { 4 } 'desk' { 5 } default { 6 } }
            if ($mood -eq 'sit' -and $script:mood -in @('tired', 'exhausted')) { $animEvery = 14 }
        }
    }
    if ($script:reaction -and $now -lt $script:reactionUntil -and $script:petState -ne 'drag') { $mood = $script:reaction; $animEvery = 4 }
    if ($script:tickCount % $animEvery -eq 0) { $script:pf = ($script:pf + 1) % 8 }
    $fr = if ($null -ne $forceFrame) { $forceFrame } else { $script:pf }
    $key = "$mood-$fr-$($script:dir)"
    if ($key -ne $script:lastKey) { $pet.BackgroundImage = Get-PetFrame $mood $fr $script:dir; $script:lastKey = $key }
    if ($script:tickCount % 150 -eq 0) { $pet.KeepOnTop(); if ($script:bubbleVisible) { $bubble.KeepOnTop() } }
}

# ================= Balões de quadrinho em pixel art =================
$BubbleFont = New-Object System.Drawing.Font('Tahoma', 11, [System.Drawing.FontStyle]::Regular, [System.Drawing.GraphicsUnit]::Pixel)
$LineH = 13; $PadX = 6; $PadY = 4; $MaxTextW = 200; $TailH = 3; $MaxLines = 7
$script:measureG = [System.Drawing.Graphics]::FromImage((New-Object System.Drawing.Bitmap 1, 1))
$script:measureG.TextRenderingHint = 'SingleBitPerPixelGridFit'
$SF = [System.Drawing.StringFormat]::GenericTypographic.Clone()
$SF.FormatFlags = $SF.FormatFlags -bor [System.Drawing.StringFormatFlags]::MeasureTrailingSpaces
$ColText = [System.Drawing.Color]::FromArgb(25, 25, 25)
$ColHint = [System.Drawing.Color]::FromArgb(125, 125, 125)
$Styles = @{
    normal  = @{ fill = [System.Drawing.Color]::FromArgb(255, 255, 255); border = [System.Drawing.Color]::FromArgb(30, 30, 30) }
    alert   = @{ fill = [System.Drawing.Color]::FromArgb(255, 243, 205); border = [System.Drawing.Color]::FromArgb(170, 70, 40) }
    success = @{ fill = [System.Drawing.Color]::FromArgb(225, 248, 225); border = [System.Drawing.Color]::FromArgb(40, 110, 60) }
}

function TW([string]$s) { if (-not $s) { return 0 }; return [int][math]::Ceiling($script:measureG.MeasureString($s, $BubbleFont, 2000, $SF).Width) }

function Wrap-Text([string]$text) {
    $out = New-Object System.Collections.ArrayList
    foreach ($para in (($text -replace "`r", '') -split "`n")) {
        $line = ''
        foreach ($w in ($para -split ' ')) {
            if ($w -eq '') { continue }
            $cand = if ($line) { "$line $w" } else { $w }
            if ((TW $cand) -le $MaxTextW) { $line = $cand; continue }
            if ($line) { [void]$out.Add($line); $line = '' }
            while ((TW $w) -gt $MaxTextW -and $w.Length -gt 2) {
                $k = $w.Length - 1
                while ($k -gt 1 -and (TW $w.Substring(0, $k)) -gt $MaxTextW) { $k-- }
                [void]$out.Add($w.Substring(0, $k)); $w = $w.Substring($k)
            }
            $line = $w
        }
        [void]$out.Add($line)
    }
    while ($out.Count -gt 1 -and $out[$out.Count - 1] -eq '') { $out.RemoveAt($out.Count - 1) }
    return , $out
}

function Get-BubbleSize($lines, [int]$minW = 40) {
    $w = $minW
    foreach ($l in $lines) { $t = TW $l.t; if ($t -gt $w) { $w = $t } }
    return @{ W = $w + 2 * $PadX + 2; Hb = $lines.Count * $LineH + 2 * $PadY + 2 }
}

function Render-Bubble($lines, [string]$style, [int]$tailX, [bool]$tailUp, [int]$minW = 40) {
    $sz = Get-BubbleSize $lines $minW; $W = $sz.W; $Hb = $sz.Hb; $H = $Hb + $TailH
    $st = $Styles[$style]; if (-not $st) { $st = $Styles['normal'] }
    $fb = Get-Brush $st.fill; $bb = Get-Brush $st.border
    $b1 = New-Object System.Drawing.Bitmap $W, $H
    $g = [System.Drawing.Graphics]::FromImage($b1); $g.Clear($KeyColor)
    $y0 = if ($tailUp) { $TailH } else { 0 }
    # corpo com cantinhos arredondados em pixel
    $g.FillRectangle($bb, 1, $y0, $W - 2, $Hb); $g.FillRectangle($bb, 0, $y0 + 1, $W, $Hb - 2)
    $g.FillRectangle($fb, 2, $y0 + 1, $W - 4, $Hb - 2); $g.FillRectangle($fb, 1, $y0 + 2, $W - 2, $Hb - 4)
    # rabinho apontando para o Claudinho
    $tx = [math]::Min([math]::Max($tailX, 5), $W - 6)
    for ($k = 0; $k -le $TailH; $k++) {
        $y = if ($tailUp) { $y0 - $k } else { $y0 + $Hb - 1 + $k }
        if ($k -eq 0) { $g.FillRectangle($fb, $tx - 2, $y, 5, 1); continue }
        $e = 3 - $k
        $g.FillRectangle($bb, $tx - $e, $y, 1, 1); $g.FillRectangle($bb, $tx + $e, $y, 1, 1)
        if ($e -ge 1) { $g.FillRectangle($fb, $tx - $e + 1, $y, 2 * $e - 1, 1) }
    }
    # texto sem suavização (fica pixelado ao ampliar)
    $g.TextRenderingHint = 'SingleBitPerPixelGridFit'
    for ($i = 0; $i -lt $lines.Count; $i++) {
        $g.DrawString([string]$lines[$i].t, $BubbleFont, (Get-Brush $lines[$i].c), [single](1 + $PadX), [single]($y0 + $PadY + $i * $LineH), $SF)
    }
    $g.Dispose()
    $b2 = New-Object System.Drawing.Bitmap ($W * $U), ($H * $U)
    $g2 = [System.Drawing.Graphics]::FromImage($b2)
    $g2.InterpolationMode = 'NearestNeighbor'; $g2.PixelOffsetMode = 'Half'
    $g2.DrawImage($b1, (New-Object System.Drawing.Rectangle 0, 0, ($W * $U), ($H * $U)))
    $g2.Dispose(); $b1.Dispose()
    return $b2
}

function Get-BubblePlacement([int]$W, [int]$H, [bool]$below = $false) {
    $pw = $W * $U; $ph = $H * $U
    $cx = $script:px + $PetSize / 2
    $wa = [System.Windows.Forms.Screen]::FromPoint((New-Object System.Drawing.Point ([int]$cx), ([int]($script:py + $PetSize / 2)))).WorkingArea
    $left = [int]($cx - $pw / 2)
    $left = [math]::Max($wa.Left + 2, [math]::Min($left, $wa.Right - $pw - 2))
    if ($below -and ($script:py + $PetSize + $ph) -lt $wa.Bottom) {
        $top = [int]($script:py + $PetSize - $PetScale); $up = $true
        return @{ L = $left; T = $top; Up = $up; TailX = [int][math]::Round(($cx - $left) / $U) }
    }
    $top = [int]($script:py + 3 * $PetScale - $ph); $up = $false
    if ($top -lt $wa.Top) { $top = [int]($script:py + $PetSize - $PetScale); $up = $true }
    return @{ L = $left; T = $top; Up = $up; TailX = [int][math]::Round(($cx - $left) / $U) }
}

function Set-OverlayImage($form, $bmp, [int]$x, [int]$y) {
    $old = $form.BackgroundImage
    $form.BackgroundImage = $bmp
    if ($old) { $old.Dispose() }
    $form.Place($x, $y, $bmp.Width, $bmp.Height)
}

function Say([string]$text, [string]$mood = 'happy', [string]$style = 'normal', [double]$secs = 0, [switch]$sticky, [string]$onClick = '', [switch]$summon, [string]$hint = 'clique para abrir', [switch]$front, [switch]$urgent, [string]$remId = '') {
    if ($secs -le 0) { $secs = [math]::Max(5, [math]::Min(20, $text.Length / 12)) }
    if ($urgent) { $sticky = $true }   # urgente: só sai quando você clicar
    $it = @{ text = $text; lines = (Wrap-Text $text); mood = $mood; style = $style; secs = $secs; sticky = [bool]$sticky; onClick = $onClick; summon = [bool]$summon; hint = $hint; urgent = [bool]$urgent; remId = $remId }
    if ($front) { $script:bubbleQueue.Insert(0, $it) } else { [void]$script:bubbleQueue.Add($it) }
}

function Show-BubblePage {
    $it = $script:bubbleItem
    $all = $it.lines
    $pages = [math]::Max(1, [math]::Ceiling($all.Count / $MaxLines))
    $start = $script:bubblePage * $MaxLines
    $lines = New-Object System.Collections.ArrayList
    for ($i = $start; $i -lt [math]::Min($all.Count, $start + $MaxLines); $i++) { [void]$lines.Add(@{ t = $all[$i]; c = $ColText }) }
    $hint = if ($script:bubblePage -lt $pages - 1) { "clique: continuar ($($script:bubblePage + 1)/$pages)" } elseif ($it.onClick) { $it.hint } elseif ($it.sticky) { 'clique para fechar' } else { $null }
    if ($hint) { [void]$lines.Add(@{ t = $hint; c = $ColHint }) }
    if ($it.urgent) { [void]$lines.Insert(0, @{ t = '!! ATENÇÃO !!'; c = $Styles['alert'].border }) }
    $sz = Get-BubbleSize $lines
    $script:bubbleW1 = $sz.W; $script:bubbleH1 = $sz.Hb + $TailH
    $pl = Get-BubblePlacement $sz.W ($sz.Hb + $TailH) $script:followBelow
    $script:bubbleUp = $pl.Up; $script:bubbleTailX = $pl.TailX
    $bmp = Render-Bubble $lines $it.style $pl.TailX $pl.Up
    Set-OverlayImage $bubble $bmp $pl.L $pl.T
}

# move o balão junto com o Claudinho (só redesenha se o rabinho precisar mudar)
function Reposition-Bubble {
    if (-not $script:bubbleVisible -or -not $bubble.BackgroundImage) { return }
    $pl = Get-BubblePlacement $script:bubbleW1 $script:bubbleH1 $script:followBelow
    if ($pl.Up -ne $script:bubbleUp -or $pl.TailX -ne $script:bubbleTailX) { Show-BubblePage }
    else { $bubble.Place($pl.L, $pl.T, $bubble.BackgroundImage.Width, $bubble.BackgroundImage.Height) }
}

# ---- som de "toc-toc" (gerado aqui mesmo, sem arquivo externo) ----
$KnockHits = @(0.05, 0.25, 0.45)   # segundos em que cada batida acontece no som (toc-toc-toc)
function New-KnockWav {
    # toc-toc-toc grave: três batidas encorpadas, como numa porta de vidro (tons limpos, sem ruído)
    $rate = 44100; $len = [int]($rate * 0.9)
    $samples = New-Object double[] $len
    $partials = @(@(330, 1.0, 0.03), @(660, 0.45, 0.018), @(990, 0.2, 0.01))   # freq, volume, duração
    foreach ($hit in $KnockHits) {
        $start = [int]($hit * $rate)
        for ($i = 0; $i -lt [int]($rate * 0.18) -and ($start + $i) -lt $len; $i++) {
            $t = $i / $rate; $att = [math]::Min(1, $t / 0.002)   # ataque suave de 2 ms: sem estalo
            $v = 0.0
            foreach ($p in $partials) { $v += $p[1] * [math]::Sin(2 * [math]::PI * $p[0] * $t) * [math]::Exp(-$t / $p[2]) }
            $samples[$start + $i] += $att * $v
        }
    }
    $peak = 0.0; foreach ($s in $samples) { if ([math]::Abs($s) -gt $peak) { $peak = [math]::Abs($s) } }
    if ($peak -gt 0) { for ($i = 0; $i -lt $len; $i++) { $samples[$i] = $samples[$i] / $peak * 0.9 } }
    $ms = New-Object System.IO.MemoryStream; $w = New-Object System.IO.BinaryWriter $ms
    $data = $len * 2
    $w.Write([Text.Encoding]::ASCII.GetBytes('RIFF')); $w.Write([int](36 + $data)); $w.Write([Text.Encoding]::ASCII.GetBytes('WAVEfmt '))
    $w.Write([int]16); $w.Write([int16]1); $w.Write([int16]1); $w.Write([int]$rate); $w.Write([int]($rate * 2)); $w.Write([int16]2); $w.Write([int16]16)
    $w.Write([Text.Encoding]::ASCII.GetBytes('data')); $w.Write([int]$data)
    foreach ($s in $samples) { $v = [math]::Max(-1, [math]::Min(1, $s)); $w.Write([int16]($v * 30000)) }
    $w.Flush(); $ms.Position = 0
    return $ms
}
$script:knockPlayer = $null
try { $script:knockPlayer = New-Object System.Media.SoundPlayer (New-KnockWav); $script:knockPlayer.Load() } catch { Write-Log "Som da batida indisponível: $($_.Exception.Message)" }
$script:knockStart = [DateTime]::MinValue; $script:lastKnock = [DateTime]::MinValue; $script:alertStart = [DateTime]::MinValue
function Start-Knock {
    $script:knockStart = Get-Date; $script:lastKnock = $script:knockStart
    if ($script:knockPlayer) { try { $script:knockPlayer.Play() } catch { } }
}
# fase da batida: $null = não está batendo; 0 = braço para trás; 1 = punho na tela
function Get-KnockPhase {
    $e = ((Get-Date) - $script:knockStart).TotalSeconds
    if ($e -gt 0.85) { return $null }
    foreach ($h in $KnockHits) { if ($e -ge $h -and $e -lt ($h + 0.13)) { return 1 } }
    return 0
}

$script:following = $false; $script:followBelow = $false; $script:lastBeep = [DateTime]::MinValue
function Show-Bubble($it) {
    $script:bubbleItem = $it; $script:bubblePage = 0; $script:bubbleVisible = $true
    $script:petState = 'idle'; $script:arriveDo = $null
    $script:bubbleUntil = (Get-Date).AddSeconds($it.secs)
    if ($it.urgent -and $IslandOnly) {
        # Claudinho na ilha: o balão fica embaixo dela e a ilha bate na tela (toc-toc-toc) até você ver
        $script:islUrgent = $true; $script:alertStart = Get-Date; $script:lastKnock = [DateTime]::MinValue
        if (-not $script:islFlash) { $tt = [string]$it.text; if ($tt.Length -gt 44) { $tt = $tt.Substring(0, 43) + '…' }; Island-Flash $tt 'clique em mim ou no balão' 'warn' -sticky -action $it.onClick -mood $it.mood }
    } elseif ($it.urgent) {
        # modo chamar atenção: gruda no mouse até você clicar no balão
        $script:following = $true; $script:petState = 'follow'; $script:followBelow = $true
        $script:alertStart = Get-Date; $script:lastKnock = [DateTime]::MinValue   # bate assim que alcançar a seta
        $script:parked = $false; $script:atDesk = $false   # larga a mesa para te chamar (volta depois, se o Claude ainda estiver trabalhando)
    }
    if (-not $bubble.Visible) { $bubble.Show() }
    Show-BubblePage
}

function Hide-Bubble {
    if ($script:islUrgent) { $script:islUrgent = $false; if ($script:islFlash -and $script:islFlash.sticky) { $script:islFlash = $null } }
    $script:bubbleVisible = $false; $script:bubbleItem = $null
    $bubble.Hide()
    if ($script:following) { $script:following = $false; $script:followBelow = $false; $script:parked = $false; $script:petState = 'idle'; Set-Reaction 'love' 1.2 }
    $script:petUntil = (Get-Date).AddSeconds(1.5)
}

$script:parked = $false
function Step-Follow {
    $c = [System.Windows.Forms.Cursor]::Position
    # chegou perto da seta: fica parado ali (fácil de clicar) e só volta a correr se a seta for para longe
    if ($script:parked) {
        $fx = $c.X - ($script:px + $PetSize / 2); $fy = $c.Y - ($script:py + $PetSize / 2)
        if ([math]::Sqrt($fx * $fx + $fy * $fy) -lt 260) {
            $script:chasing = $false
            if ([math]::Abs($fx) -gt 4) { $script:dir = if ($fx -gt 0) { 1 } else { -1 } }   # só vira o rostinho para a seta
            if ($null -eq (Get-KnockPhase)) {
                $every = if (((Get-Date) - $script:alertStart).TotalSeconds -lt 30) { 5 } else { 15 }
                if (((Get-Date) - $script:lastKnock).TotalSeconds -ge $every) { Start-Knock }
            }
            return
        }
        $script:parked = $false
    }
    $wa = [System.Windows.Forms.Screen]::FromPoint($c).WorkingArea
    $bh = [int]($script:bubbleH1 * $U)
    # fica ao lado-baixo da seta, com o balão embaixo (assim não tampa onde você clica)
    $tx = $c.X + 18; $ty = $c.Y + 22; $below = $true
    if ($ty + $PetSize + $bh + 8 -gt $wa.Bottom) { $ty = $c.Y - $PetSize - 14; $below = $false }   # perto do rodapé: vai para cima da seta
    if ($tx + $PetSize -gt $wa.Right) { $tx = $c.X - $PetSize - 18 }
    $tx = [math]::Max($wa.Left, [math]::Min($tx, $wa.Right - $PetSize)); $ty = [math]::Max($wa.Top, [math]::Min($ty, $wa.Bottom - $PetSize))
    $script:followBelow = $below
    # corre atrás da seta (velocidade limitada), em vez de grudar nela
    $dx = $tx - $script:px; $dy = $ty - $script:py
    $dist = [math]::Sqrt($dx * $dx + $dy * $dy)
    $script:chasing = $dist -gt 30
    if ($dist -gt 1) {
        $sp = [math]::Min($dist, $(if ($dist -gt 400) { 9.0 } else { 6.0 }))   # longe: dá uma acelerada
        $script:px += $dx / $dist * $sp; $script:py += $dy / $dist * $sp
        $cx = [System.Windows.Forms.Cursor]::Position.X - ($script:px + $PetSize / 2)
        if ([math]::Abs($cx) -gt 4) { $script:dir = if ($cx -gt 0) { 1 } else { -1 } }   # olha para a seta
        Move-Pet; Reposition-Bubble
    }
    if ($dist -le 6) { $script:parked = $true; $script:chasing = $false }   # chegou: estaciona
}

function Pump-Bubbles {
    # um alerta urgente passa na frente de um balão comum
    if ($script:bubbleVisible -and $script:bubbleItem -and -not $script:bubbleItem.urgent -and -not $script:inputOpen) {
        $u = @($script:bubbleQueue | Where-Object { $_.urgent })[0]
        if ($u) { $cur = $script:bubbleItem; [void]$script:bubbleQueue.Remove($u); $script:bubbleQueue.Insert(0, $cur); $script:bubbleQueue.Insert(0, $u); Hide-Bubble }
    }
    if ($script:bubbleVisible -or $script:inputOpen -or $script:pendingItem) { return }
    if ($script:arriveDo -and -not (@($script:bubbleQueue | Where-Object { $_.urgent }).Count)) { return }
    if ($script:petState -eq 'drag' -or $script:petState -eq 'fall') { return }
    if ($script:bubbleQueue.Count -eq 0) {
        if ($script:tempShown) { $pet.Hide(); $script:tempShown = $false }
        return
    }
    if ($IslandOnly) { $it = $script:bubbleQueue[0]; $script:bubbleQueue.RemoveAt(0); $script:arriveDo = $null; Show-Bubble $it; return }   # sem passeio: fala direto de baixo da ilha
    if (-not $pet.Visible) { $pet.Show(); Move-Pet; $script:tempShown = $true }
    # urgentes primeiro
    $it = @($script:bubbleQueue | Where-Object { $_.urgent })[0]
    if ($it) { [void]$script:bubbleQueue.Remove($it) } else { $it = $script:bubbleQueue[0]; $script:bubbleQueue.RemoveAt(0) }
    if ($it.urgent) { $script:arriveDo = $null; Show-Bubble $it; return }
    if ($it.summon) {
        # vem correndo até o meio da tela para avisar
        $wa = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
        $cx = $wa.Left + $wa.Width / 2 - $PetSize / 2; $cy = $wa.Top + $wa.Height / 2
        if ([math]::Abs($cx - $script:px) + [math]::Abs($cy - $script:py) -gt 40) {
            $script:pendingItem = $it; Walk-To $cx $cy $null $true; return
        }
    }
    Show-Bubble $it
}

function Run-Action([string]$act) {
    switch ($act) {
        'open-claude'    { Open-Claude }
        'pomodoro-start' { Start-Pomodoro }
        'report'         { Open-Report }
        default          { if ($act -like 'rem-done:*') { Complete-Reminder ($act.Substring(9)) } }
    }
}

$bubble.add_MouseUp({
    param($s, $e)
    $it = $script:bubbleItem; if (-not $it) { return }
    if ($e.Button -eq 'Right' -and $it.remId) { $rid = $it.remId; Hide-Bubble; Snooze-Reminder $rid; return }   # lembrete: "depois"
    if ($e.Button -eq 'Right') {
        try { [System.Windows.Forms.Clipboard]::SetText([string]$it.text) } catch { }
        Hide-Bubble; Say 'Copiei esse texto!' 'happy' -secs 2 -front; return
    }
    $pages = [math]::Ceiling($it.lines.Count / $MaxLines)
    if ($script:bubblePage -lt $pages - 1) {
        $script:bubblePage++; $script:bubbleUntil = (Get-Date).AddSeconds([math]::Max(10, $it.secs)); Show-BubblePage; return
    }
    $act = $it.onClick
    Hide-Bubble
    if ($act) { Run-Action $act }
})

# ================= Caixinha de conversa =================
function Render-Input {
    $cursor = if ($script:caretOn) { '_' } else { ' ' }
    $wrapped = Wrap-Text ($script:inputText + $cursor)
    if ($wrapped.Count -gt 6) { $wrapped = $wrapped.GetRange($wrapped.Count - 6, 6) }
    $lines = New-Object System.Collections.ArrayList
    [void]$lines.Add(@{ t = 'Fale comigo! (Enter envia, Esc fecha)'; c = $ColHint })
    foreach ($w in $wrapped) { [void]$lines.Add(@{ t = $w; c = $ColText }) }
    $sz = Get-BubbleSize $lines $MaxTextW
    $pl = Get-BubblePlacement $sz.W ($sz.Hb + $TailH)
    $bmp = Render-Bubble $lines 'normal' $pl.TailX $pl.Up $MaxTextW
    Set-OverlayImage $inputForm $bmp $pl.L $pl.T
}

function Open-Input([string]$prefill = '') {
    if ($script:inputOpen) { return }
    if ($script:bubbleVisible) { Hide-Bubble }
    if (-not $IslandOnly -and -not $pet.Visible) { $pet.Show(); Move-Pet; $script:tempShown = $true }
    if (-not $prefill -and $script:inputDraft) { $prefill = $script:inputDraft }   # devolve o rascunho
    $script:inputDraft = ''
    $script:inputText = $prefill; $script:inputOpen = $true; $script:caretOn = $true
    Set-Idle 'look' 2
    $inputForm.Show()
    Render-Input
    [Native]::ForceForeground($inputForm.Handle)
    $inputForm.Activate()
}
function Close-Input { $script:inputOpen = $false; $inputForm.Hide() }

$inputForm.add_KeyDown({
    param($s, $e)
    if ($e.KeyCode -eq 'Escape') { Close-Input; $e.SuppressKeyPress = $true }
    elseif ($e.KeyCode -eq 'Return') { $t = $script:inputText.Trim(); Close-Input; $e.SuppressKeyPress = $true; if ($t) { Handle-Input $t } }
    elseif ($e.KeyCode -eq 'Back') {
        if ($script:inputText.Length -gt 0) { $script:inputText = $script:inputText.Substring(0, $script:inputText.Length - 1); $script:caretOn = $true; Render-Input }
        $e.SuppressKeyPress = $true
    }
    elseif ($e.Control -and $e.KeyCode -eq 'V') {
        $c = ''; try { $c = [System.Windows.Forms.Clipboard]::GetText() -replace '\s+', ' ' } catch { }
        $script:inputText = $script:inputText + $c
        if ($script:inputText.Length -gt 600) { $script:inputText = $script:inputText.Substring(0, 600) }
        Render-Input; $e.SuppressKeyPress = $true
    }
})
$inputForm.add_KeyPress({
    param($s, $e)
    if ([int]$e.KeyChar -ge 32 -and $script:inputText.Length -lt 600) { $script:inputText += $e.KeyChar; $script:caretOn = $true; Render-Input }
    $e.Handled = $true
})
$inputForm.add_Deactivate({
    if ($script:inputOpen) {
        # clicou fora: guarda o que já tinha digitado para a próxima vez
        if ($script:inputText.Trim()) { $script:inputDraft = $script:inputText; Say 'Guardei o que você escreveu. É só me chamar de novo!' 'look' -secs 3 }
        Close-Input
    }
})
$script:inputDraft = ''

function Handle-Input([string]$t) {
    $m = [regex]::Match($t, '(?i)^\s*(ajuste|ajustar|ajusta|configure|configura|mude|muda|altere|altera)\s*[:\-,]\s*(.+)$')
    if ($m.Success) { Start-SelfEdit $m.Groups[2].Value.Trim(); return }
    if ($t -match '(?i)^\s*desfa(z|ça|ca)\s+(o\s+)?(último\s+|ultimo\s+)?ajuste') { Undo-LastEdit; return }
    if ($t -match '(?i)^\s*(j[aá]\s+)?(fiz|terminei|conclu[ií]|finalizei|feito|pronto)\b' -and (Complete-ByText $t)) { return }
    if ($t -match '(?i)^(parar|pare|encerrar|terminar)\s+(o\s+)?(foco|pomodoro)') { Stop-Pomodoro; return }
    if ($t -match '(?i)^(foco|pomodoro|modo foco)\b') { Start-Pomodoro; return }
    if ($t -match '(?i)^(meus\s+|ver\s+)?lembretes\??$') { Show-Reminders; return }
    if ($t -match '(?i)^(vem|vem c[aá]|aqui)\W*$') { Come-Here; return }
    if ($t -match '(?i)(lembr|avis[ae]|lembrete|timer|alarme|desperta)') {
        $r = Try-ParseReminder $t
        if ($r) { Add-Reminder $r; return }
        if ($t -match '(?i)^(claudinho\W*)?(me\s+)?(lembr|avis|lembrete|timer|alarme|desperta)') {
            Say "Não entendi o horário. Tente: 'me lembra em 20 min de ...' ou 'me lembra às 15:30 de ...'." 'think' -secs 8; return
        }
    }
    Ask-Claude $t
}

# ================= Conversas com o Claude (Claude Code no modo -p) =================
function Start-ClaudeJob([string]$kind, [string]$prompt, [string]$extraArgs = '', $data = $null, [int]$timeoutSec = 180, [string]$model = '') {
    if ($script:job) { Say 'Calma, ainda estou pensando na outra coisa!' 'think' -secs 4; return $false }
    if (-not (Test-Path $ClaudeExe)) { Say 'Não achei o Claude Code neste computador.' 'surprise' -secs 6; return $false }
    $id = [guid]::NewGuid().ToString('N').Substring(0, 8)
    $in = Join-Path $TmpDir "$id.in.txt"; $out = Join-Path $TmpDir "$id.out.txt"; $err = Join-Path $TmpDir "$id.err.txt"
    [IO.File]::WriteAllText($in, $prompt, (New-Object Text.UTF8Encoding $false))
    if (-not $model) { $model = [string]$script:cfg.modelo }; if (-not $model) { $model = 'haiku' }
    $psi = New-Object Diagnostics.ProcessStartInfo
    $psi.FileName = "$env:WINDIR\System32\cmd.exe"
    $psi.Arguments = "/d /s /c `"`"$ClaudeExe`" -p --model $model $extraArgs < `"$in`" > `"$out`" 2> `"$err`"`""
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.WorkingDirectory = $AppDir
    $psi.EnvironmentVariables['CLAUDINHO'] = '1'   # o aviso de "tarefa terminada" ignora estas conversas
    try { $p = [Diagnostics.Process]::Start($psi) } catch { Write-Log "Falha ao chamar o Claude: $($_.Exception.Message)"; Say 'Não consegui chamar o Claude.' 'surprise' -secs 5; return $false }
    $script:job = @{ p = $p; kind = $kind; data = $data; in = $in; out = $out; err = $err; started = Get-Date; timeout = $timeoutSec }
    return $true
}

function Clean-Answer([string]$t) {
    $t = $t -replace '\*\*', '' -replace '__', '' -replace '`', ''
    $t = $t -replace '(?m)^\s*#+\s*', '' -replace '(?m)^\s*[\*•]\s+', '- '
    return $t.Trim()
}

function Check-Job {
    $j = $script:job; if (-not $j) { return }
    $done = $j.p.HasExited
    if (-not $done -and ((Get-Date) - $j.started).TotalSeconds -lt $j.timeout) { return }
    if (-not $done) { try { $j.p.Kill() } catch { } }
    $text = ''; $err = ''
    try { if (Test-Path $j.out) { $text = [IO.File]::ReadAllText($j.out, [Text.Encoding]::UTF8).Trim() } } catch { }
    try { if (Test-Path $j.err) { $err = [IO.File]::ReadAllText($j.err).Trim() } } catch { }
    foreach ($f in @($j.in, $j.out, $j.err)) { Remove-Item $f -ErrorAction SilentlyContinue }
    $code = if ($done) { $j.p.ExitCode } else { -1 }
    $ok = $done -and $text -and $code -eq 0
    if (-not $ok) { Write-Log "Claude falhou ($($j.kind)): exit=$code $err $text" }
    $script:job = $null
    Finish-Job $j (Clean-Answer $text) $ok
}

function Finish-Job($j, [string]$text, [bool]$ok) {
    if ($j.kind -eq 'edit' -and -not $ok) { Finish-Edit $text $false; return }
    if (-not $ok) {
        $msg = if ($text -match '(?i)login|credit|auth') { 'O Claude pediu login de novo. Rode "claude" no terminal e use /login.' } else { 'Não consegui falar com o Claude agora. Tenta de novo daqui a pouco?' }
        Say $msg 'surprise' 'alert' -secs 8; return
    }
    switch ($j.kind) {
        'edit' { Finish-Edit $text $true }
        'ask'  { Say $text 'happy' -sticky }
        'file' { Say "Resumo de '$($j.data)':`n$text" 'happy' -sticky }
        'clip' {
            if ($j.data -eq 'explicar') { Say $text 'think' -sticky }
            else {
                try { [System.Windows.Forms.Clipboard]::SetText($text) } catch { }
                Say "Pronto! Já está na área de transferência (Ctrl+V):`n$text" 'love' 'success' -sticky
            }
        }
    }
}

function Ask-Claude([string]$q) {
    $prompt = "Você é o Claudinho, um assistente pessoal pequeno e simpático que mora na tela do usuário. Responda em português do Brasil, de forma curta e direta (no máximo 5 frases), em texto simples, sem markdown, sem listas com símbolos e sem emojis.`n`nPergunta: $q"
    if (Start-ClaudeJob 'ask' $prompt) { Say 'Hmm, deixa eu pensar...' 'think' -secs 2.5 }
}

$ClipInstr = @{
    resumir  = 'Resuma o texto abaixo em português do Brasil, em poucas frases. Responda só com o resumo, sem comentários e sem markdown.'
    traduzir = 'Traduza o texto abaixo. Se estiver em português, traduza para inglês; se estiver em outro idioma, traduza para português do Brasil. Responda só com a tradução.'
    corrigir = 'Corrija ortografia, gramática e pontuação do texto abaixo, mantendo o sentido, o idioma e o tom. Responda só com o texto corrigido.'
    formal   = 'Reescreva o texto abaixo em tom formal e profissional, no mesmo idioma. Responda só com o texto reescrito.'
    explicar = 'Explique de forma simples, em português do Brasil, o que o texto abaixo quer dizer, em até 5 frases, sem markdown.'
}
$ClipSay = @{ resumir = 'Resumindo...'; traduzir = 'Traduzindo...'; corrigir = 'Corrigindo...'; formal = 'Deixando formal...'; explicar = 'Lendo com atenção...' }
function Clip-Action([string]$kind) {
    $t = ''; try { $t = [System.Windows.Forms.Clipboard]::GetText() } catch { }
    if (-not $t -or -not $t.Trim()) { Say 'Copie um texto primeiro (Ctrl+C) e me chame de novo.' 'think' -secs 5; return }
    if ($t.Length -gt 12000) { $t = $t.Substring(0, 12000) }
    if (Start-ClaudeJob 'clip' ("$($ClipInstr[$kind])`n`n---`n$t") '' $kind) { Say $ClipSay[$kind] 'think' -secs 2.5 }
}

function Summarize-File([string]$path) {
    if (Test-Path $path -PathType Container) { Say 'Isso é uma pasta! Me solta um arquivo.' 'think' -secs 4; return }
    $name = Split-Path $path -Leaf; $dir = Split-Path $path -Parent
    $prompt = "Leia o arquivo `"$path`" e faça um resumo em português do Brasil, em até 6 frases, em texto simples (sem markdown e sem emojis). Comece direto pelo resumo."
    if (Start-ClaudeJob 'file' $prompt "--allowedTools Read --add-dir `"$dir`"" $name) { Say "Deixa eu ler '$name'..." 'think' -secs 3 }
}

# ================= Modo de ajuste: o Claudinho muda a si mesmo =================
$BackupDir   = Join-Path $AppDir 'backups'
$PendingMsg  = Join-Path $TmpDir 'mensagem-ao-iniciar.txt'
$EditFiles   = @('ClaudeUsageTray.ps1', 'checkup.ps1', 'notify.ps1', 'config.json')

function Backup-Files {
    $dest = Join-Path $BackupDir (Get-Date -Format 'yyyyMMdd-HHmmss')
    New-Item -ItemType Directory -Force $dest | Out-Null
    foreach ($f in $EditFiles) { $src = Join-Path $AppDir $f; if (Test-Path $src) { Copy-Item $src $dest -Force } }
    # guarda só os 10 mais recentes
    Get-ChildItem $BackupDir -Directory | Sort-Object Name -Descending | Select-Object -Skip 10 | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
    return $dest
}
function Restore-Backup([string]$dir) {
    foreach ($f in $EditFiles) { $src = Join-Path $dir $f; if (Test-Path $src) { Copy-Item $src (Join-Path $AppDir $f) -Force } }
}
function Test-MyFiles {
    $problems = @()
    foreach ($f in $EditFiles | Where-Object { $_ -like '*.ps1' }) {
        $p = Join-Path $AppDir $f; if (-not (Test-Path $p)) { $problems += "$f sumiu"; continue }
        $errs = $null; $null = [System.Management.Automation.Language.Parser]::ParseFile($p, [ref]$null, [ref]$errs)
        if ($errs.Count -gt 0) { $problems += "$f linha $($errs[0].Extent.StartLineNumber): $($errs[0].Message)" }
        $bytes = [IO.File]::ReadAllBytes($p)
        if ($bytes.Length -lt 3 -or $bytes[0] -ne 0xEF -or $bytes[1] -ne 0xBB -or $bytes[2] -ne 0xBF) {
            # sem BOM o PowerShell 5 estraga os acentos: corrige na hora
            [IO.File]::WriteAllText($p, [IO.File]::ReadAllText($p, [Text.Encoding]::UTF8), (New-Object Text.UTF8Encoding $true))
        }
    }
    try { $null = Get-Content (Join-Path $AppDir 'config.json') -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop } catch { $problems += 'config.json ficou inválido' }
    return $problems
}
function Restart-Claudinho([string]$msg = '') {
    if ($msg) { [IO.File]::WriteAllText($PendingMsg, $msg, (New-Object Text.UTF8Encoding $false)) }
    $pse = "$env:WINDIR\System32\WindowsPowerShell\v1.0\powershell.exe"
    Start-Process "$env:WINDIR\System32\conhost.exe" "--headless `"$pse`" -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$PSCommandPath`" -Delay 3"
    Write-Log 'Reiniciando para aplicar ajuste'
    Quit-Claudinho
}

function Start-SelfEdit([string]$req) {
    $script:editBackup = Backup-Files
    $prompt = @"
Você está ajustando o Claudinho, um assistente pessoal de desktop feito em Windows PowerShell 5.1 (WinForms), que mora na pasta atual.
Arquivos:
- ClaudeUsageTray.ps1: programa principal (mascote em pixel art, balões de fala, lembretes, menu, skins de datas, pomodoro, pausas, avisos).
- checkup.ps1: checkup diário de segurança e saúde do PC.
- notify.ps1: recebe os hooks do Claude Code (tarefa terminada).
- config.json: configurações do usuário (intervalos, modelo, rotinas, aniversários, skin, cidade do clima etc.).

Pedido do usuário: $req

Regras:
- Altere somente os 4 arquivos acima. Não mexa em backups, tmp, last-usage.json, state.json, log.txt nem em credenciais.
- Se o pedido for só um valor que já existe no config.json, mude apenas o config.json.
- O código tem que continuar compatível com Windows PowerShell 5.1. Os .ps1 são UTF-8 com BOM.
- Faça a menor mudança que atende o pedido; não reescreva arquivos inteiros.
- Se o pedido não for possível, for perigoso ou não estiver claro, não altere nada e explique.

Ao terminar, responda em português do Brasil, em 1 a 3 frases curtas, sem markdown, dizendo o que mudou (ou por que não mudou).
"@
    $model = [string]$script:cfg.modelo_ajustes; if (-not $model) { $model = 'sonnet' }
    if (Start-ClaudeJob 'edit' $prompt '--allowedTools Read Edit Write Glob Grep' $req 900 $model) {
        Say "Entendi! Vou me ajustar: $req. Isso pode levar uns minutinhos." 'think' -secs 6
    }
}

function Finish-Edit([string]$text, [bool]$ok) {
    $bk = $script:editBackup
    $changed = $false
    foreach ($f in $EditFiles) {
        $a = Join-Path $AppDir $f; $b = Join-Path $bk $f
        if ((Test-Path $a) -and (Test-Path $b) -and ((Get-FileHash $a).Hash -ne (Get-FileHash $b).Hash)) { $changed = $true }
    }
    if (-not $ok) {
        if ($changed) { Restore-Backup $bk }
        Say 'Não consegui terminar o ajuste, então deixei tudo como estava.' 'surprise' 'alert' -secs 8; return
    }
    if (-not $changed) { Say $text 'think' -sticky; return }   # nada mudou (explicação do porquê)
    $problems = @(Test-MyFiles)
    if ($problems.Count -gt 0) {
        Restore-Backup $bk
        Write-Log "Ajuste desfeito por erro: $($problems -join ' | ')"
        Say 'Tentei me ajustar, mas o código ficou com erro. Desfiz tudo para não quebrar nada. Tenta pedir de outro jeito?' 'surprise' 'alert' -sticky
        return
    }
    Write-Log "Ajuste aplicado: $($script:editBackup)"
    Restart-Claudinho "Ajuste feito! $text (Se não gostar: menu > Desfazer último ajuste.)"
}

function Undo-LastEdit {
    $last = Get-ChildItem $BackupDir -Directory -ErrorAction SilentlyContinue | Sort-Object Name -Descending | Select-Object -First 1
    if (-not $last) { Say 'Não tenho nenhum ajuste para desfazer.' 'think' -secs 4; return }
    Restore-Backup $last.FullName
    Remove-Item $last.FullName -Recurse -Force -ErrorAction SilentlyContinue
    Restart-Claudinho 'Desfiz o último ajuste. Voltei a ser como antes!'
}

# ================= Lembretes =================
$MesesPt = @{ janeiro = 1; fevereiro = 2; 'março' = 3; marco = 3; abril = 4; maio = 5; junho = 6; julho = 7; agosto = 8; setembro = 9; outubro = 10; novembro = 11; dezembro = 12 }
$RepeatRx = '(?i)at[eé]\s+(que\s+)?eu\s+(diga|dizer|falar|fale|confirmar|confirme|marcar|avisar|responder)|novamente|de novo|sempre que|todo dia|todos os dias|at[eé]\s+eu'

function Try-ParseReminder([string]$t) {
    $s = $t.Trim()
    $persist = $s -match $RepeatRx
    # ---- data: "dia 26", "dia 26 de dezembro", "26/11", "amanhã" ----
    $date = $null; $dm = $null
    $dm = [regex]::Match($s, '(?i)\bdia\s+(\d{1,2})(?:\s*(?:/|de)\s*(\d{1,2}|[a-zç]+))?')
    if (-not $dm.Success) { $dm = [regex]::Match($s, '\b(\d{1,2})/(\d{1,2})(?:/\d{2,4})?\b') }
    if ($dm.Success) {
        $d = [int]$dm.Groups[1].Value; $mo = $null
        if ($dm.Groups[2].Success) { $g = $dm.Groups[2].Value.ToLower(); $mo = if ($g -match '^\d+$') { [int]$g } else { $MesesPt[$g] } }
        $today = (Get-Date).Date
        try {
            if ($mo) { $date = Get-Date -Year $today.Year -Month $mo -Day $d -Hour 0 -Minute 0 -Second 0 -Millisecond 0; if ($date.Date -lt $today) { $date = $date.AddYears(1) } }
            else { $date = Get-Date -Year $today.Year -Month $today.Month -Day $d -Hour 0 -Minute 0 -Second 0 -Millisecond 0; if ($date.Date -lt $today) { $date = $date.AddMonths(1) } }
            $date = $date.Date
        } catch { $date = $null }
    } elseif ($s -match '(?i)\bamanh[aã]\b') { $date = (Get-Date).Date.AddDays(1) }
    $when = $null; $m = $null
    $m = [regex]::Match($s, '(?i)\b(?:em|daqui\s+a|daqui|dentro\s+de|por)\s+(\d+)\s*(segundos?|seg|s|minutos?|mins?|m|horas?|hrs?|h)\b')
    if ($m.Success) {
        $n = [int]$m.Groups[1].Value; $u = $m.Groups[2].Value.ToLower()
        $when = if ($u -match '^s') { (Get-Date).AddSeconds($n) } elseif ($u -match '^h') { (Get-Date).AddHours($n) } else { (Get-Date).AddMinutes($n) }
    } else {
        $m = [regex]::Match($s, '(?i)(?:\bàs|\bas|\bpras|\bpara\s+as|\ba)\s+(\d{1,2})(?:[:h](\d{2}))?\s*(?:h|horas?)?\b')
        if ($m.Success) {
            $h = [int]$m.Groups[1].Value; $mi = if ($m.Groups[2].Success) { [int]$m.Groups[2].Value } else { 0 }
            if ($h -le 23 -and $mi -le 59) {
                $base = if ($date) { $date } else { (Get-Date).Date }
                $when = $base.AddHours($h).AddMinutes($mi)
                if ($when -le (Get-Date) -and -not $date) { $when = $when.AddDays(1) }
            }
        }
        if (-not $when -and -not $date) {
            # "timer 10 min", "alarme 1 hora"
            $m = [regex]::Match($s, '(?i)\b(\d+)\s*(segundos?|seg|minutos?|mins?|horas?|hrs?)\b')
            if ($m.Success) {
                $n = [int]$m.Groups[1].Value; $u = $m.Groups[2].Value.ToLower()
                $when = if ($u -match '^s') { (Get-Date).AddSeconds($n) } elseif ($u -match '^h') { (Get-Date).AddHours($n) } else { (Get-Date).AddMinutes($n) }
            }
        }
    }
    if (-not $when -and $date) { $when = if ($date -le (Get-Date).Date) { (Get-Date).AddSeconds(5) } else { $date } }   # só a data: avisa assim que você estiver no PC nesse dia
    if (-not $when) { return $null }
    # texto do lembrete: tira data, hora e o jeito de pedir
    $msg = $s
    if ($m -and $m.Success) { $msg = $msg.Remove($m.Index, $m.Length).Insert($m.Index, ' ') }
    if ($dm -and $dm.Success) { $msg = $msg.Replace($dm.Value, ' ') }
    $msg = $msg -replace '(?i)\bamanh[aã]\b', ''
    $cut = [regex]::Match($msg, '(?i)[,.;]\s*(e\s+)?(me\s+)?(lembr|avis|caso|se eu|at[eé])')
    if ($cut.Success -and $cut.Index -gt 3) { $msg = $msg.Substring(0, $cut.Index) }   # "provas dia 26, me lembre..." -> "provas"
    $msg = $msg -replace $RepeatRx, ''
    $msg = $msg -replace '(?i)^\s*(claudinho\W*)?(por favor\s*)?(me\s+)?(lembre-?me|lembre|lembra|lembrar|lembrete|avise-?me|avisa|avisar|timer|alarme|desperta)\b\s*', ''
    $msg = $msg -replace '(?i)^\s*(me\s+)?(de|que|para|pra|do|da|no|na)\s+', ''
    $msg = ($msg -replace '\s+', ' ').Trim(' ', ',', '.', '!', ':', '-')
    if ($msg.Length -gt 0) { $msg = $msg.Substring(0, 1).ToUpper() + $msg.Substring(1) }
    if (-not $msg) { $msg = 'Deu a hora!' }
    $inicio = if ($date) { $date } else { $when }
    return [pscustomobject]@{ id = [guid]::NewGuid().ToString('N').Substring(0, 8); quando = $when; inicio = $inicio; texto = $msg; persistente = [bool]$persist }
}

function Format-When([DateTime]$d) {
    $hoje = (Get-Date).Date
    $hora = if ($d.TimeOfDay.TotalMinutes -lt 1) { '' } else { " às $($d.ToString('HH:mm'))" }
    if ($d.Date -eq $hoje) { if ($hora) { return $hora.Trim() } else { return 'hoje' } }
    if ($d.Date -eq $hoje.AddDays(1)) { return "amanhã$hora" }
    return "no dia $($d.ToString('dd/MM'))$hora"
}
function Add-Reminder($r) {
    [void]$script:reminders.Add($r); Save-State
    if ($r.persistente) {
        $q = if ($r.inicio.TimeOfDay.TotalMinutes -lt 1 -and $r.inicio.Date -gt (Get-Date).Date) { "A partir $(Format-When $r.inicio)" -replace 'A partir no dia', 'A partir do dia' } else { 'A partir de agora' }
        Say "Combinado! $q, sempre que você ligar o PC (e a cada 2 horas) eu te lembro: $($r.texto). Até você me dizer que já fez!" 'happy' -secs 10
    } else {
        Say "Combinado! $(Format-When $r.quando) eu te lembro: $($r.texto)" 'happy' -secs 6
    }
}
function Show-Reminders {
    $list = @($script:reminders | Sort-Object quando)
    if ($list.Count -eq 0) { Say "Nenhum lembrete marcado. Me peça: 'me lembra em 20 min de ...'" 'look' -secs 6; return }
    $txt = "Seus lembretes:`n" + (($list | Select-Object -First 8 | ForEach-Object { if ($_.persistente) { "- $(Format-When $_.inicio) (até você confirmar): $($_.texto)" } else { "- $(Format-When $_.quando): $($_.texto)" } }) -join "`n")
    Say $txt 'think' -sticky
}
function Clear-Reminders { $script:reminders.Clear(); Save-State; Say 'Apaguei todos os lembretes.' 'happy' -secs 4 }
function Complete-Reminder([string]$id) {
    $r = @($script:reminders | Where-Object { $_.id -eq $id })[0]
    if ($r) { [void]$script:reminders.Remove($r); Save-State; Say "Boa! Marquei como feito: $($r.texto)" 'dance' 'success' -secs 5 }
}
function Snooze-Reminder([string]$id) {
    $r = @($script:reminders | Where-Object { $_.id -eq $id })[0]
    if ($r) { $r.quando = (Get-Date).AddHours(2); Save-State; Say 'Beleza, te lembro de novo daqui a 2 horas.' 'happy' -secs 4 }
}
function Complete-ByText([string]$t) {
    # "já fiz as provas" -> acha o lembrete persistente que combina
    $pers = @($script:reminders | Where-Object { $_.persistente })
    if ($pers.Count -eq 0) { return $false }
    $words = @(($t.ToLower() -split '\W+') | Where-Object { $_.Length -gt 3 -and $_ -notmatch '^(fiz|terminei|conclu|feito|pronto|essas|esses|minhas|meus)' })
    $hit = @($pers | Where-Object { $txt = $_.texto.ToLower(); @($words | Where-Object { $txt.Contains($_) }).Count -gt 0 })
    if ($hit.Count -eq 0 -and $pers.Count -eq 1) { $hit = $pers }
    if ($hit.Count -eq 0) { return $false }
    foreach ($r in $hit) { [void]$script:reminders.Remove($r) }
    Save-State
    Say "Boa! Marquei como feito: $(($hit | ForEach-Object { $_.texto }) -join '; '). Não te lembro mais." 'dance' 'success' -secs 6
    return $true
}
function Check-Reminders {
    $now = Get-Date
    $due = @($script:reminders | Where-Object { $_.quando -le $now })
    if ($due.Count -eq 0) { return }
    foreach ($r in $due) {
        if ($r.persistente) {
            # fica na lista e volta a avisar a cada 2 horas (e sempre que o PC ligar) até você confirmar
            $r.quando = $now.AddHours(2)
            Island-Flash 'Lembrete' $r.texto 'warn' 12 -mood 'surprise'
            Say "Lembrete: $($r.texto)" 'surprise' 'alert' -urgent -onClick "rem-done:$($r.id)" -hint 'clique: já fiz! | botão direito: depois' -remId $r.id
            continue
        }
        [void]$script:reminders.Remove($r)
        Island-Flash 'Lembrete' $r.texto 'warn' 12 -mood 'surprise'
        $pre = if (($now - $r.quando).TotalMinutes -gt 2) { "Lembrete (era $(Format-When $r.quando)): " } else { 'Lembrete: ' }
        Say ($pre + $r.texto) 'surprise' 'alert' -urgent -hint 'clique em mim ou no balão'
    }
    Save-State
}

# ================= Pomodoro =================
function Start-Pomodoro {
    $m = [int]$script:cfg.pomodoro_foco_min
    $script:pomo = @{ phase = 'focus'; until = (Get-Date).AddMinutes($m) }
    $wa = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
    Say "Modo foco: $m minutos! Vou ficar quietinho ali no canto." 'happy' -secs 5 -front
    Walk-To ($wa.Right - $PetSize - 40) ($wa.Bottom - $PetSize) 'sit'
}
function Stop-Pomodoro {
    if ($script:pomo.phase -eq 'off') { return }
    $script:pomo = @{ phase = 'off'; until = [DateTime]::MinValue }
    Say 'Foco encerrado. Bom trabalho!' 'happy' -secs 4
}
function Check-Pomodoro {
    $p = $script:pomo; $now = Get-Date
    if ($p.phase -eq 'focus' -and $now -ge $p.until) {
        $b = [int]$script:cfg.pomodoro_pausa_min
        $script:pomo = @{ phase = 'break'; until = $now.AddMinutes($b) }
        Say "Fim do foco! Pausa de $b min: levanta, estica e bebe água." 'dance' 'success' -secs 20 -summon
    } elseif ($p.phase -eq 'break' -and $now -ge $p.until) {
        $script:pomo = @{ phase = 'ready'; until = [DateTime]::MaxValue }
        Say "A pausa acabou! Clique aqui para mais $([int]$script:cfg.pomodoro_foco_min) min de foco." 'happy' 'alert' -urgent -onClick 'pomodoro-start' -hint 'clique para começar'
    }
}

# ================= Pausas saudáveis =================
function Check-Health {
    if (-not $script:cfg.pausas_saudaveis -or $script:pomo.phase -eq 'focus') { return }
    $now = Get-Date
    if ([Native]::IdleMs() -gt 300000) {
        # você não está no computador: adia os lembretes
        foreach ($k in @($script:nextHealth.Keys)) { if ($script:nextHealth[$k] -lt $now.AddMinutes(5)) { $script:nextHealth[$k] = $now.AddMinutes(5) } }
        return
    }
    foreach ($k in @('agua', 'alongar', 'vista')) {
        if ($now -lt $script:nextHealth[$k]) { continue }
        $script:nextHealth[$k] = $now.AddMinutes([math]::Max(5, [int]$script:cfg."$($k)_min"))
        if ($k -eq 'agua')    { Say 'Hora de beber um copo de água!' 'happy' -secs 12 }
        if ($k -eq 'alongar') { Say 'Levanta um pouquinho! Alonga as costas, os ombros e o pescoço.' 'dance' -secs 15 }
        if ($k -eq 'vista')   { Say 'Descansa a vista: olhe para algo bem longe por 20 segundos.' 'look' -secs 12 }
        foreach ($o in @($script:nextHealth.Keys)) { if ($o -ne $k -and $script:nextHealth[$o] -lt $now.AddMinutes(5)) { $script:nextHealth[$o] = $now.AddMinutes(5) } }
        break
    }
}

# ================= Bom dia =================
function Check-Morning {
    if ((Get-Date) -lt $script:nextMorningCheck) { return }
    $script:nextMorningCheck = (Get-Date).AddMinutes(1)
    Update-Skin
    $today = (Get-Date).ToString('yyyy-MM-dd')
    if ($script:lastMorning -eq $today -or $script:weatherTask -or (Get-Date).Hour -lt 5) { return }
    $script:lastMorning = $today; Save-State
    try {
        $wc = New-Object Net.WebClient
        $wc.Encoding = [Text.Encoding]::UTF8
        $wc.Headers.Add('User-Agent', 'curl/8.0')
        $url = 'https://wttr.in/' + [uri]::EscapeDataString([string]$script:cfg.cidade_clima) + '?format=%C,+%t&lang=pt&m'
        $script:weatherTask = $wc.DownloadStringTaskAsync($url); $script:weatherStart = Get-Date
    } catch { $script:weatherTask = $null; Say-Morning '' }
}
function Check-Weather {
    $t = $script:weatherTask; if (-not $t) { return }
    $w = ''
    if ($t.IsCompleted) { if ($t.Status -eq 'RanToCompletion') { $w = ([string]$t.Result -replace '\s+', ' ').Trim() } }
    elseif (((Get-Date) - $script:weatherStart).TotalSeconds -lt 10) { return }
    $script:weatherTask = $null
    if ($w -match '(?i)unknown|sorry|error|<' -or $w.Length -gt 80) { $w = '' }
    Say-Morning $w
}
function Say-Morning([string]$w) {
    $now = Get-Date
    $greet = if ($now.Hour -lt 12) { 'Bom dia' } elseif ($now.Hour -lt 18) { 'Boa tarde' } else { 'Boa noite' }
    $msg = "$greet! Hoje é $($now.ToString("dddd, d 'de' MMMM", $PtBR))."
    $special = Get-SpecialGreeting $now $greet
    if ($special) { $msg = $special }
    if ($w) { $msg += " Lá fora: $w." }
    $todays = @($script:reminders | Where-Object { $_.quando.Date -eq $now.Date } | Sort-Object quando)
    if ($todays.Count -gt 0) { $msg += " Você tem $($todays.Count) lembrete(s) hoje; o próximo é às $($todays[0].quando.ToString('HH:mm')): $($todays[0].texto)." }
    else { $msg += ' Nenhum lembrete para hoje.' }
    $msg += ' Bom trabalho!'
    Say $msg 'happy' -secs 25
    # aniversários: hoje, amanhã e daqui a uma semana
    foreach ($n in (Get-BirthdayNotices $now)) { Say $n.t $n.mood $n.style -sticky -summon }
}

# ================= Avisos de tarefas do Claude (via hooks do Claude Code) =================
$script:evPos = 0
if (Test-Path $EventsPath) {
    if ((Get-Item $EventsPath).Length -gt 1MB) { Remove-Item $EventsPath -Force } else { $script:evPos = (Get-Item $EventsPath).Length }
}
function Is-ClaudeForeground {
    try { return ((Get-Process -Id ([Native]::ForegroundPid()) -ErrorAction Stop).ProcessName -eq 'claude') } catch { return $false }
}
function Get-FriendlyFolder([string]$p) { if (-not $p -or $p -like 'scratch-*') { return '' } ; return " em '$p'" }
function Check-Events {
    if (-not (Test-Path $EventsPath)) { return }
    $len = (Get-Item $EventsPath).Length
    if ($len -lt $script:evPos) { $script:evPos = 0 }
    if ($len -eq $script:evPos) { return }
    $txt = ''
    $fs = [IO.File]::Open($EventsPath, 'Open', 'Read', 'ReadWrite')
    try {
        [void]$fs.Seek($script:evPos, 'Begin')
        $buf = New-Object byte[] ($len - $script:evPos)
        $n = $fs.Read($buf, 0, $buf.Length); $script:evPos += $n
        $txt = [Text.Encoding]::UTF8.GetString($buf, 0, $n)
    } finally { $fs.Close() }
    $lastStop = $null; $lastNote = $null
    foreach ($line in ($txt -split "`n")) {
        if (-not $line.Trim()) { continue }
        try { $ev = $line | ConvertFrom-Json } catch { continue }
        $sid = if ($ev.sessao) { [string]$ev.sessao } else { 'sem-id' }
        if ($ev.tipo -eq 'start') { $script:working[$sid] = Get-Date }                       # Claude começou a trabalhar
        elseif ($ev.tipo -eq 'stop') { $lastStop = $ev; $script:working.Remove($sid); $script:deskDismissed.Remove($sid) }
        elseif ($ev.tipo -eq 'stop-vigia') {
            # o chat normal do Claude (app ou navegador) terminou de responder
            $script:working.Remove($sid); $script:deskDismissed.Remove($sid)
            if (-not $lastStop) { $lastStop = $ev }
        }
        elseif ($ev.tipo -eq 'notification') { $lastNote = $ev }
    }
    if (-not $script:cfg.avisar_tarefas_claude) { return }   # a mesa continua funcionando; só os balões ficam desligados
    $fg = Is-ClaudeForeground
    if ($lastNote -and -not $fg) {   # "precisa de você": se você já está olhando o Claude, não precisa chamar
        $m = [string]$lastNote.msg; if (-not $m) { $m = 'está esperando sua resposta.' }
        Say "O Claude precisa de você$(Get-FriendlyFolder $lastNote.pasta): $m" 'surprise' 'alert' -urgent -onClick 'open-claude' -hint 'clique para abrir o Claude'
        Island-Flash 'O Claude precisa de você' $m 'warn' -sticky -action 'open-claude' -mood 'surprise'
    } elseif ($lastStop -and ((Get-Date) - $script:lastStopAlert).TotalSeconds -gt 10) {
        # terminou (Claude Code ou Claude normal): a ilha SEMPRE cresce com a mensagem do Claudinho
        # (o gancho e o vigia podem ver o mesmo fim: só um aviso por vez)
        $script:lastStopAlert = Get-Date
        Set-Reaction 'dance' 1.5
        Island-Done $lastStop
    }
}

function Island-Done($ev) {
    $fonte = if ($ev.tipo -eq 'stop-vigia') { if ($ev.sessao -eq 'claude-web') { 'Claude (navegador)' } else { 'Claude' } } else { 'Claude Code' }
    $pasta = [string]$ev.pasta
    if ($pasta -and $pasta -notlike 'scratch-*' -and $fonte -eq 'Claude Code') { $fonte = "Claude Code · $pasta" }
    $title = Pick-Phrase @('Pronto, chefe! O Claude terminou.', 'Terminei! Tá prontinho.', 'Feito! O Claude acabou aqui.', 'Tarefa concluída!', 'Prontinho! Pode conferir.')
    $sub = [string]$ev.msg; if (-not $sub) { $sub = 'Clique para ver o resultado.' }
    $script:islFlash = @{ notif = $true; claudinho = $true; app = $fonte; title = $title; sub = $sub; kind = 'ok'; until = (Get-Date).AddSeconds([math]::Min(25, [math]::Max(7, $sub.Length / 12))); sticky = $false; action = 'open-claude'; mood = 'dance'; at = (Get-Date).ToString('o') }
}

# ================= Checkup diário de segurança e saúde (sem tokens) =================
$CheckupScript = Join-Path $AppDir 'checkup.ps1'
$ReportPath    = Join-Path $AppDir 'relatorio-checkup.html'
$script:checkupProc = $null; $script:checkupOut = $null; $script:checkupManual = $false
$script:startedAt = Get-Date

function Start-CheckupProc([string]$extra, [bool]$manual) {
    if ($script:checkupProc -and -not $script:checkupProc.HasExited) { Say 'Já estou cuidando disso, um instante!' 'look' -secs 3; return $false }
    if (-not (Test-Path $CheckupScript)) { Write-Log 'checkup.ps1 não encontrado'; return $false }
    $script:checkupOut = Join-Path $TmpDir ("checkup-" + [guid]::NewGuid().ToString('N').Substring(0, 6) + '.json')
    $psi = New-Object Diagnostics.ProcessStartInfo
    $psi.FileName = "$env:WINDIR\System32\WindowsPowerShell\v1.0\powershell.exe"
    $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$CheckupScript`" -Out `"$($script:checkupOut)`" $extra"
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.WorkingDirectory = $AppDir
    try { $script:checkupProc = [Diagnostics.Process]::Start($psi) } catch { Write-Log "Checkup não iniciou: $($_.Exception.Message)"; return $false }
    $script:checkupManual = $manual
    return $true
}
function Start-Checkup([bool]$manual = $false) {
    if (Start-CheckupProc '' $manual) {
        $script:lastCheckup = (Get-Date).ToString('yyyy-MM-dd'); Save-State
        if ($manual) { Say 'Vou dar uma olhada no PC. Pode continuar usando, faço isso devagarzinho.' 'look' -secs 5 }
    }
}
function Start-Cleanup {
    if (Start-CheckupProc '-Limpar' $true) { Say 'Limpando arquivos temporários antigos (só os de mais de 2 dias)...' 'look' -secs 4 }
}
function Check-Checkup {
    $p = $script:checkupProc
    if (-not $p -or -not $p.HasExited) { return }
    $script:checkupProc = $null
    $r = $null
    try { $r = [IO.File]::ReadAllText($script:checkupOut, [Text.Encoding]::UTF8) | ConvertFrom-Json } catch { }
    Remove-Item $script:checkupOut -ErrorAction SilentlyContinue
    if (-not $r) { Write-Log 'Checkup terminou sem resultado'; if ($script:checkupManual) { Say 'Não consegui terminar o checkup agora.' 'surprise' -secs 5 }; return }
    if ($r.tipo -eq 'limpeza') {
        Say "Pronto! Apaguei $($r.arquivos) arquivos temporários e liberei $($r.mb) MB." 'dance' 'success' -secs 8; return
    }
    Write-Log "Checkup: $($r.altos) atenção, $($r.medios) cuidado, $($r.infos) dica(s)"
    $first = @($r.problemas)[0]
    $script:secSummary = @{ altos = [int]$r.altos; medios = [int]$r.medios; quando = Get-Date }; $script:islDirty = $true
    if ($r.altos -gt 0) { Island-Flash 'Checkup: precisa de atenção' ([string]$first.titulo) 'alert' -sticky -action 'report' -mood 'surprise' }
    if ($r.altos -gt 0) {
        Say "Checkup do PC: achei $($r.altos) coisa(s) que precisam da sua atenção! $($first.titulo)." 'surprise' 'alert' -urgent -onClick 'report' -hint 'clique para ver o relatório'
    } elseif ($r.medios -gt 0) {
        Say "Checkup do PC: tudo seguro, mas tenho $($r.medios + $r.infos) aviso(s). $($first.titulo)." 'think' -secs 15 -onClick 'report' -hint 'clique para ver o relatório'
    } elseif ($r.infos -gt 0) {
        Say "Checkup do PC: tudo seguro! Tenho $($r.infos) dica(s) para o PC ficar melhor. $($first.titulo)." 'happy' -secs 12 -onClick 'report' -hint 'clique para ver o relatório'
    } else {
        Say 'Checkup do PC: tudo certo! Antivírus ativo, firewall ligado e nenhum arquivo suspeito.' 'happy' 'success' -secs 10 -onClick 'report' -hint 'clique para ver o relatório'
    }
}
function Check-DailyCheckup {
    if (-not $script:cfg.checkup_diario) { return }
    if ($script:lastCheckup -eq (Get-Date).ToString('yyyy-MM-dd')) { return }
    if (((Get-Date) - $script:startedAt).TotalMinutes -lt 10) { return }   # deixa o PC terminar de ligar
    if ($script:dnd -or $script:job) { return }
    Start-Checkup $false
}
function Open-Report {
    if (Test-Path $ReportPath) { Start-Process $ReportPath } else { Say 'Ainda não tenho relatório. Quer que eu faça um checkup agora? Está no meu menu.' 'think' -secs 6 }
}

# ================= Mesa de trabalho: enquanto o Claude trabalha numa tarefa =================
$script:lastStopAlert = [DateTime]::MinValue
$script:working = @{}          # sessões do Claude trabalhando agora (id -> quando começou)

# vigia do chat normal do Claude (app e navegador): processo separado, leve, que fecha junto com o Claudinho
$script:watchProc = $null
function Start-ClaudeWatch {
    $ws = Join-Path $AppDir 'claude-watch.ps1'
    if (-not (Test-Path $ws)) { return }
    if ($script:watchProc -and -not $script:watchProc.HasExited) { return }
    $psi = New-Object Diagnostics.ProcessStartInfo
    $psi.FileName = "$env:WINDIR\System32\WindowsPowerShell\v1.0\powershell.exe"
    $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$ws`" -ParentPid $PID"
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.WorkingDirectory = $AppDir
    try { $script:watchProc = [Diagnostics.Process]::Start($psi) } catch { Write-Log "Vigia do Claude não iniciou: $($_.Exception.Message)" }
}
$script:deskDismissed = @{}    # sessões em que você mandou o Claudinho sair da mesa (2 cliques)
$script:atDesk = $false
function Test-DeskWanted {
    foreach ($k in @($script:working.Keys)) {
        if (((Get-Date) - $script:working[$k]).TotalMinutes -gt 120) { $script:working.Remove($k); $script:deskDismissed.Remove($k) }   # segurança: tarefa sem fim
    }
    foreach ($k in $script:working.Keys) { if (-not $script:deskDismissed.ContainsKey($k)) { return $true } }
    return $false
}
function Get-DeskSpot {
    $wa = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
    $t = $null; try { $t = [Native]::TrayArea() } catch { }
    if ($t -and ($t[2] - $t[0]) -gt 20) {
        $x = [int](($t[0] + $t[2]) / 2 - $PetSize / 2)              # centralizado sobre os ícones + relógio
        $y = [int]($t[1] - $PetSize)                                  # pés da mesa na borda de cima da barra
        if ($t[1] -lt $wa.Top + 10) { $y = [int]$t[3] }               # barra de tarefas no topo da tela
        return @([math]::Max($wa.Left, [math]::Min($x, $wa.Right - $PetSize)), $y)
    }
    return @(($wa.Right - $PetSize - 100), ($wa.Bottom - $PetSize))   # se não achar a barra, canto inferior direito
}
$script:awake = $false
function Update-KeepAwake {
    # PC acordado enquanto o Claude (Code ou chat) ou o próprio Claudinho estiver trabalhando
    $busy = ($script:working.Count -gt 0) -or [bool]$script:job -or ($script:checkupProc -and -not $script:checkupProc.HasExited)
    if ($busy -ne $script:awake) {
        $ok = [Native]::KeepAwake($busy); $script:awake = $busy
        Write-Log $(if ($busy) { "Impedindo suspensão: há trabalho em andamento (ok=$ok)" } else { 'Tudo concluído: suspensão liberada' })
    } elseif ($busy -and $script:tickCount % 1800 -eq 0) { [void][Native]::KeepAwake($true) }   # reforça de vez em quando
}
function Check-Desk {
    Update-KeepAwake
    $want = Test-DeskWanted
    if ($IslandOnly) { $script:atDesk = $want; return }   # na ilha, a "mesinha" aparece no mini-Claudinho
    if ($want -and -not $script:atDesk) {
        if ($script:petState -in @('drag', 'fall', 'follow') -or $script:arriveDo -eq 'desk' -or $script:pendingItem) { return }
        if (-not $pet.Visible) { return }
        # vai até em cima do relógio e dos ícones da barra de tarefas e monta a mesinha ali
        $spot = Get-DeskSpot
        Walk-To $spot[0] $spot[1] 'desk' $true
    } elseif (-not $want -and $script:atDesk) {
        $script:atDesk = $false; Set-Idle 'happy' 2; Set-Reaction 'dance' 1.5   # levanta comemorando
    }
}
function Leave-Desk {
    foreach ($k in @($script:working.Keys)) { $script:deskDismissed[$k] = $true }
    $script:atDesk = $false; Set-Idle 'happy' 2
    Say (Pick-Phrase @('Ok! Vou dar uma volta enquanto o Claude trabalha.', 'Beleza, deixo o Claude trabalhando sozinho!', 'Fui passear! Te aviso quando ele terminar.')) 'happy' -secs 4
}

# se você foi ao Claude por conta própria, o aviso de autorização já cumpriu o papel
function Check-Follow {
    if ($script:following -and $script:bubbleItem -and $script:bubbleItem.onClick -eq 'open-claude' -and (Is-ClaudeForeground)) { Hide-Bubble }
}

# ---- frases sem repetir: lembra das últimas e escolhe entre as que não saíram ----
$script:recentPhrases = New-Object System.Collections.ArrayList
function Pick-Phrase($pool) {
    $pool = @($pool | Select-Object -Unique)
    if ($pool.Count -eq 0) { return '' }
    # evita as últimas (tamanho da lista - 3) frases: só repete depois de passar por quase todas
    $win = [math]::Max(1, [math]::Min($pool.Count - 3, $script:recentPhrases.Count))
    $recent = if ($win -gt 0 -and $script:recentPhrases.Count -gt 0) { $script:recentPhrases.GetRange($script:recentPhrases.Count - $win, $win) } else { @() }
    $fresh = @($pool | Where-Object { $recent -notcontains $_ })
    if ($fresh.Count -eq 0) { $fresh = $pool }
    $p = Get-Random -InputObject $fresh
    [void]$script:recentPhrases.Add($p)
    while ($script:recentPhrases.Count -gt 60) { $script:recentPhrases.RemoveAt(0) }
    return $p
}

# ================= Ilha dinâmica (no topo da tela, estilo Mac) =================
$IslS = ($dpi / 96) * 1.25   # tudo na ilha 25% maior (texto mais fácil de ler)
function IS([double]$v) { return [single]([math]::Round($v * $IslS)) }
$IslFontTitle = New-Object System.Drawing.Font('Segoe UI Semibold', (IS 13), [System.Drawing.FontStyle]::Regular, [System.Drawing.GraphicsUnit]::Pixel)
$IslFont      = New-Object System.Drawing.Font('Segoe UI', (IS 11.5), [System.Drawing.FontStyle]::Regular, [System.Drawing.GraphicsUnit]::Pixel)
$IslFontSmall = New-Object System.Drawing.Font('Segoe UI', (IS 10.5), [System.Drawing.FontStyle]::Regular, [System.Drawing.GraphicsUnit]::Pixel)
$IslFontBold  = New-Object System.Drawing.Font('Segoe UI Semibold', (IS 11.5), [System.Drawing.FontStyle]::Regular, [System.Drawing.GraphicsUnit]::Pixel)
$IslFontRing  = New-Object System.Drawing.Font('Segoe UI Semibold', (IS 12), [System.Drawing.FontStyle]::Regular, [System.Drawing.GraphicsUnit]::Pixel)
$ColIsl      = [System.Drawing.Color]::FromArgb(250, 6, 6, 8)
$ColIslText  = [System.Drawing.Color]::FromArgb(245, 245, 247)
$ColIslMuted = [System.Drawing.Color]::FromArgb(150, 150, 160)
$ColIslTrack = [System.Drawing.Color]::FromArgb(55, 255, 255, 255)
$ColIslChip  = [System.Drawing.Color]::FromArgb(32, 255, 255, 255)
$ColIslOk    = [System.Drawing.Color]::FromArgb(52, 199, 89)
$ColIslWarn  = [System.Drawing.Color]::FromArgb(255, 204, 0)
$ColIslHot   = [System.Drawing.Color]::FromArgb(255, 149, 0)
$ColIslBad   = [System.Drawing.Color]::FromArgb(255, 69, 58)
$ColIslAcc   = [System.Drawing.Color]::FromArgb(217, 119, 87)
$ColIslInfo  = [System.Drawing.Color]::FromArgb(100, 170, 255)
$IslSizes = @{ compact = @((IS 252), (IS 34)); expanded = @((IS 466), (IS 156)); flash = @((IS 446), (IS 60)); notif = @((IS 476), (IS 96)) }   # (+16 das curvinhas do topo)

$island = New-Object IslandForm
$island.Text = 'Ilha do Claudinho'
$script:islW = [double]$IslSizes.compact[0]; $script:islH = [double]$IslSizes.compact[1]
$script:islHover = $false; $script:islHoverUntil = [DateTime]::MinValue; $script:islPinUntil = [DateTime]::MinValue
$script:islFlash = $null; $script:islShown = $false; $script:islTick = 0
$script:cpu = 0; $script:ram = 0; $script:sysStatus = $null; $script:secSummary = $null; $script:lastSecLevel = 'ok'; $script:lastThreat = ''
$script:u5 = $null; $script:uW = $null; $script:u5Reset = $null; $script:uWReset = $null

function CA($c, [double]$a) { return [System.Drawing.Color]::FromArgb([int]([math]::Max(0, [math]::Min(1, $a)) * $c.A), $c.R, $c.G, $c.B) }
function New-RoundPath([single]$x, [single]$y, [single]$w, [single]$h, [single]$r) {
    $p = New-Object System.Drawing.Drawing2D.GraphicsPath; $d = [math]::Min($r * 2, [math]::Min($w, $h))
    $p.AddArc($x, $y, $d, $d, 180, 90); $p.AddArc($x + $w - $d, $y, $d, $d, 270, 90)
    $p.AddArc($x + $w - $d, $y + $h - $d, $d, $d, 0, 90); $p.AddArc($x, $y + $h - $d, $d, $d, 90, 90); $p.CloseFigure()
    return $p
}
# formato de "notch": topo reto colado na borda da tela, cantinhos de cima curvados para fora e base bem arredondada
function New-NotchPath([single]$w, [single]$h, [single]$r) {
    $f = IS 8                                   # curvinha que "escorre" da borda da tela, como no Mac
    $r = [math]::Min($r, ($h - 1) / 2); $d = $r * 2
    $p = New-Object System.Drawing.Drawing2D.GraphicsPath
    $p.AddArc([single](-$f), [single]0, [single]($f * 2), [single]($f * 2), 270, 90)   # flare esquerdo (côncavo)
    $p.AddLine([single]$f, [single]0, [single]$f, [single]($h - 1 - $r))
    $p.AddArc([single]$f, [single]($h - 1 - $d), $d, $d, 180, -90)
    $p.AddLine([single]($f + $r), [single]($h - 1), [single]($w - 1 - $f - $r), [single]($h - 1))
    $p.AddArc([single]($w - 1 - $f - $d), [single]($h - 1 - $d), $d, $d, 90, -90)
    $p.AddLine([single]($w - 1 - $f), [single]($h - 1 - $r), [single]($w - 1 - $f), [single]$f)
    $p.AddArc([single]($w - 1 - $f), [single]0, [single]($f * 2), [single]($f * 2), 180, 90)   # flare direito
    $p.CloseFigure()
    return $p
}
function Get-UsageColor($p) { if ($null -eq $p) { $ColIslMuted } elseif ($p -ge 95) { $ColIslBad } elseif ($p -ge 80) { $ColIslHot } elseif ($p -ge 50) { $ColIslWarn } else { $ColIslOk } }

# mini-Claudinho para a ilha (fundo transparente, com o chapéu da data)
$script:islIcons = @{}
function Get-IslandIcon([string]$mood, [int]$f, [int]$size) {
    $key = "$mood-$($f % 8)-$size-$($script:skin)"
    if ($script:islIcons.ContainsKey($key)) { return $script:islIcons[$key] }
    $bmp = New-Object System.Drawing.Bitmap $size, $size
    $g = [System.Drawing.Graphics]::FromImage($bmp); $g.Clear([System.Drawing.Color]::Transparent)
    $s = $size / 16.0; $off = if ($script:skin) { 2 } else { 0 }
    foreach ($p in (Build-Mascot $mood ($f % 8))) {
        $y = $p[1] + $off
        if ($p[0] -ge 0 -and $p[0] -lt 16 -and $y -ge 0 -and $y -lt 16) { $g.FillRectangle((Get-Brush $p[2]), [single]($p[0] * $s), [single]($y * $s), [single][math]::Ceiling($s), [single][math]::Ceiling($s)) }
    }
    $g.Dispose(); $script:islIcons[$key] = $bmp; return $bmp
}

function Read-SysStatus {
    $p = Join-Path $AppDir 'sistema.json'
    if (-not (Test-Path $p)) { return }
    try { $script:sysStatus = Get-Content $p -Raw -Encoding UTF8 | ConvertFrom-Json } catch { return }
    $sec = Get-SecurityStatus
    if ($sec.level -eq 'alert' -and $script:lastSecLevel -ne 'alert') { Island-Flash 'Alerta de segurança' $sec.text 'alert' -sticky -action 'security' -mood 'surprise' }
    $script:lastSecLevel = $sec.level
    # atualização do Windows esperando: avisa uma vez (por abertura do Claudinho) explicando o que fazer
    if ($script:sysStatus.reinicio_pendente -and -not $script:updFlashed) {
        $script:updFlashed = $true
        $kb = [string]$script:sysStatus.atualizacao_pendente; $qual = if ($kb) { "A atualização $kb" } else { 'Uma atualização' }
        Island-Flash 'Atualização do Windows esperando' "$qual já foi baixada, mas só termina de instalar com 'Atualizar e reiniciar' (menu Iniciar > Energia). Clique para abrir o Windows Update." 'warn' 14 -action 'windows-update' -mood 'think'
    }
    $ua = [string]$script:sysStatus.ultima_ameaca
    if ($ua -and $script:lastThreat -and $ua -ne $script:lastThreat) { Island-Flash 'O antivírus bloqueou uma ameaça' 'Clique para ver no Segurança do Windows' 'warn' 10 -action 'security' -mood 'surprise' }
    $script:lastThreat = $ua
}
function Get-SecurityStatus {
    $s = $script:sysStatus; $lvl = 'ok'; $txt = 'Protegido'
    if ($s) {
        if (-not $s.antivirus -or -not $s.tempo_real) { $lvl = 'alert'; $txt = 'Antivírus desligado' }
        elseif ($s.firewall_off) { $lvl = 'alert'; $txt = 'Firewall desligado' }
        elseif ([int]$s.ameacas_ativas -gt 0) { $lvl = 'alert'; $txt = "$($s.ameacas_ativas) ameaça(s) ativa(s)" }
        elseif ([int]$s.assinatura_dias -gt 3) { $lvl = 'warn'; $txt = 'Antivírus desatualizado' }
        elseif ([int]$s.ameacas_24h -gt 0) { $lvl = 'warn'; $txt = "$($s.ameacas_24h) ameaça(s) bloqueada(s) hoje" }
        elseif ([double]$s.disco_livre_gb -lt 10) { $lvl = 'warn'; $txt = "Disco quase cheio ($($s.disco_livre_gb) GB)" }
        elseif ($s.reinicio_pendente) { $lvl = 'warn'; $txt = if ($s.atualizacao_pendente) { "Atualização $($s.atualizacao_pendente) esperando" } else { 'Atualização do Windows esperando' } }
    }
    if ($lvl -eq 'ok' -and $script:secSummary -and [int]$script:secSummary.altos -gt 0) { $lvl = 'alert'; $txt = "$($script:secSummary.altos) alerta(s) no checkup" }
    return @{ level = $lvl; text = $txt }
}

# aviso ao vivo: a ilha cresce sozinha com a mensagem
function Island-Flash([string]$title, [string]$sub = '', [string]$kind = 'info', [double]$secs = 6, [switch]$sticky, [string]$action = '', [string]$mood = 'happy') {
    # todos os avisos usam o formato que cresce até caber o texto, com o Claudinho no canto
    if (-not $sub -and $action) { $sub = 'Clique para abrir.' }
    $secs = [math]::Max($secs, [math]::Min(20, ($title.Length + $sub.Length) / 14))
    $script:islFlash = @{ notif = $true; claudinho = $true; app = 'Claudinho'; title = $title; sub = $sub; kind = $kind; until = (Get-Date).AddSeconds($secs); sticky = [bool]$sticky; action = $action; mood = $mood; at = (Get-Date).ToString('o') }
}
function Get-KindColor([string]$k) { switch ($k) { 'ok' { $ColIslOk } 'warn' { $ColIslHot } 'alert' { $ColIslBad } 'work' { $ColIslAcc } default { $ColIslInfo } } }

# ---- notificações do Windows (lidas pelo vigia) ----
$NotifPath = Join-Path $AppDir 'notificacoes.jsonl'
$script:notifQueue = New-Object System.Collections.ArrayList
function Check-Notifications {
    if (-not $script:cfg.ilha_notificacoes -or -not (Test-Path $NotifPath)) { return }
    $txt = ''
    try {
        $fs = [IO.File]::Open($NotifPath, 'Open', 'ReadWrite', 'ReadWrite')
        try { $buf = New-Object byte[] $fs.Length; $n = $fs.Read($buf, 0, $buf.Length); $txt = [Text.Encoding]::UTF8.GetString($buf, 0, $n); $fs.SetLength(0) } finally { $fs.Close() }   # lê e esvazia
    } catch { return }
    $ignore = @($script:cfg.ilha_ignorar_apps)
    foreach ($line in ($txt -split "`n")) {
        if (-not $line.Trim()) { continue }
        try { $nt = $line | ConvertFrom-Json } catch { continue }
        if ($ignore -contains [string]$nt.app) { continue }
        [void]$script:notifQueue.Add($nt)
        while ($script:notifQueue.Count -gt 6) { $script:notifQueue.RemoveAt(0) }   # não acumula demais
    }
}
function Next-Notification {
    # mostra a próxima notificação quando a ilha não estiver ocupada com outro aviso
    if ($script:notifQueue.Count -eq 0 -or $script:islFlash) { return }
    $nt = $script:notifQueue[0]; $script:notifQueue.RemoveAt(0)
    $app = [string]$nt.app; $tit = [string]$nt.titulo; $body = [string]$nt.texto
    $kind = 'info'
    if ($app -match '(?i)seguran|defender|security' -or ($tit + ' ' + $body) -match '(?i)amea|v[ií]rus|threat|malware|bloquead') { $kind = 'alert' }
    elseif (($app + ' ' + $tit) -match '(?i)\bbateria\b|\bbattery\b') { $kind = 'warn' }
    $secs = [math]::Min(25, [math]::Max(6, ($tit.Length + $body.Length) / 12))   # mais texto = fica mais tempo para dar para ler
    $script:islFlash = @{ notif = $true; app = $app; title = $tit; sub = $body; kind = $kind; until = (Get-Date).AddSeconds($secs); sticky = $false; action = 'notif-center'; mood = 'surprise'; at = [string]$nt.t }
}

# tamanho da ilha para cada estado; nos avisos, a altura cresce até caber o texto inteiro
$script:islMeasure = [System.Drawing.Graphics]::FromImage((New-Object System.Drawing.Bitmap 1, 1))
$script:islMeasure.TextRenderingHint = 'AntiAliasGridFit'
function Get-NotifLayout($fl) {
    if ($fl.layout) { return $fl.layout }
    $W = [int]$IslSizes.notif[0]
    $tw = $W - (IS 16) - (IS 64) - (IS 18)                       # largura do texto (sem as curvinhas, o ícone e a margem)
    $th = [math]::Ceiling($script:islMeasure.MeasureString([string]$fl.title, $IslFontTitle, [int]$tw).Height)
    $bh = if ($fl.sub) { [math]::Ceiling($script:islMeasure.MeasureString([string]$fl.sub, $IslFont, [int]$tw).Height) } else { 0 }
    $H = (IS 10) + (IS 17) + $th + (IS 4) + $bh + (IS 16)
    $maxH = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea.Height * 0.7
    $H = [int][math]::Max($IslSizes.notif[1], [math]::Min($H, $maxH))
    $fl.layout = @{ W = $W; H = $H; tw = $tw; th = $th; bh = $bh }
    return $fl.layout
}
function Get-CompactWidth {
    # largura da ilha compacta: o bastante para o status + a porcentagem, sem nada se sobrepor
    $st = Get-IslandStatusText
    $t = ([string]$st[0]) -replace '\.+$', '...'          # mede com os 3 pontinhos para não ficar "pulando"
    $textW = $script:islMeasure.MeasureString($t, $IslFontBold).Width
    $pt = if ($null -ne $script:u5) { "$($script:u5)%" } else { '--' }
    $right = $script:islMeasure.MeasureString($pt, $IslFontBold).Width + (IS 4) + (IS 20) + (IS 10) + (IS 16)   # % + anel + margem + bolinha
    if ($script:unread.Count -gt 0) { $right += (IS 26) }   # bolinha das não lidas
    $w = (IS 16) + (IS 38) + $textW + (IS 14) + $right
    $maxW = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds.Width * 0.6
    return [int][math]::Max($IslSizes.compact[0], [math]::Min($w, $maxW))
}
function Get-IslTarget([string]$mode) {
    if ($mode -eq 'notif' -and $script:islFlash) { $l = Get-NotifLayout $script:islFlash; return @($l.W, $l.H) }
    if ($mode -eq 'compact') { return @((Get-CompactWidth), $IslSizes.compact[1]) }
    if ($mode -eq 'expanded' -and $script:unread.Count -gt 0) {
        $n = [math]::Min(5, $script:unread.Count)
        return @($IslSizes.expanded[0], [int]($IslSizes.expanded[1] + (IS 26) + $n * (IS 21)))   # cabe a lista de não lidas
    }
    return @($IslSizes[$mode][0], $IslSizes[$mode][1])
}

function Get-IslandMode {
    $now = Get-Date
    if ($script:islFlash -and ($script:islFlash.sticky -or $now -lt $script:islFlash.until)) { if ($script:islFlash.notif) { return 'notif' } else { return 'flash' } }
    if ($script:islFlash) { $script:islFlash = $null }
    if ($script:islHover -or $now -lt $script:islHoverUntil -or $now -lt $script:islPinUntil) { return 'expanded' }
    return 'compact'
}

function Format-Short($iso) { $t = Format-ResetLong $iso; return $t }

function Draw-Ring($g, [single]$x, [single]$y, [single]$d, [single]$w, $pct, $col, [double]$a) {
    $pen = New-Object System.Drawing.Pen ((CA $ColIslTrack $a)), $w; $g.DrawEllipse($pen, $x, $y, $d, $d); $pen.Dispose()
    if ($null -ne $pct) {
        $pen = New-Object System.Drawing.Pen ((CA $col $a)), $w; $pen.StartCap = 'Round'; $pen.EndCap = 'Round'
        $g.DrawArc($pen, $x, $y, $d, $d, -90, [single]([math]::Max(2, [math]::Min(100, $pct)) * 3.6)); $pen.Dispose()
    }
}
function Draw-Text($g, [string]$t, $font, $col, [single]$x, [single]$y, [double]$a) { $g.DrawString($t, $font, (Get-Brush (CA $col $a)), $x, $y) }
function Measure-W($g, [string]$t, $font) { return [single]$g.MeasureString($t, $font).Width }

# ---- quando está tudo tranquilo, a ilha alterna: clima, dica de dev, hora, dica de dev ----
$DevTips = @(
    # Git
    'git switch -c nome: cria a branch e já entra nela', 'git stash: guarda as mudanças sem commitar', 'git log --oneline --graph: histórico resumido',
    'git commit --amend: corrige o último commit', 'git restore arquivo: descarta mudanças locais', 'git diff --staged: veja o que vai no commit',
    'git pull --rebase evita commits de merge à toa', 'Commits pequenos, com mensagem clara, salvam vidas',
    # JavaScript / TypeScript
    'Use === em vez de == no JavaScript', 'const por padrão; let só quando precisar mudar', 'user?.endereco?.rua evita erro com nulo',
    'a ?? b: usa b só se a for null ou undefined', 'async/await: trate os erros com try/catch', 'Promise.all roda requisições em paralelo',
    'map devolve um array novo; forEach não devolve nada', 'TypeScript: fuja do any, prefira tipos de verdade', 'structuredClone(obj) copia o objeto inteiro',
    'console.table(lista) mostra arrays como tabela',
    # React
    'React: toda lista precisa de uma key única', 'React: nunca mude o state direto, use o setter', 'useEffect sem array de dependências roda todo render',
    'useMemo e useCallback só quando houver custo real', 'Componentes pequenos são mais fáceis de testar',
    # Backend / APIs
    'Nunca suba o arquivo .env para o Git', 'Valide os dados de entrada no backend, sempre', 'HTTP 201 = criado; 204 = deu certo, sem conteúdo',
    'HTTP 401 = não logado; 403 = logado, mas sem permissão', 'Senhas e chaves vão em variáveis de ambiente', 'Logs com contexto encontram bugs mais rápido',
    'Paginação na API evita respostas gigantes',
    # SQL / Supabase
    'Sempre use WHERE em UPDATE e DELETE', 'Antes de um DELETE, rode o SELECT com o mesmo WHERE', 'Índices aceleram as colunas usadas em filtros',
    'Queries parametrizadas evitam SQL injection', 'SELECT * em produção pode sair caro', 'Supabase: ative o RLS em toda tabela pública',
    'Supabase: a service_role key nunca vai pro front-end',
    # CSS / Front
    'display: grid + gap resolve muito layout', 'Use rem nas fontes: respeita o zoom do usuário', 'Mobile first: comece pela tela pequena',
    'Flexbox: justify-content alinha no eixo principal', 'Imagens com width/height evitam a página pular',
    # VS Code / DevTools
    'VS Code: Ctrl+P abre arquivo pelo nome', 'VS Code: Ctrl+Shift+P abre a paleta de comandos', 'VS Code: F2 renomeia em todo o projeto',
    'VS Code: Alt+seta move a linha para cima/baixo', 'VS Code: Ctrl+D seleciona a próxima ocorrência', 'F12 > Network: veja as requisições da página',
    # hábitos
    'Leia a mensagem de erro inteira antes de pesquisar', 'Antes de pedir ajuda, anote o que já tentou', 'Revise o próprio PR antes de pedir revisão',
    'Testes automatizados dão coragem para refatorar', 'Nomes claros valem mais que comentários', 'Travou no bug? Uma pausa de 5 min ajuda'
)
# ---- notícias locais (Google Notícias da sua cidade, a cada 30 min, sem travar a tela) ----
$script:news = @(); $script:newsIdx = 0; $script:newsTask = $null; $script:locTask = $null; $script:newsNext = Get-Date; $script:newsCity = ''
function New-Web { $w = New-Object Net.WebClient; $w.Encoding = [Text.Encoding]::UTF8; $w.Headers.Add('User-Agent', 'Mozilla/5.0'); return $w }
function Update-NewsCache {
    if (-not $script:cfg.ilha_noticias) { return }
    if (-not $script:newsCity) {
        if ($script:cfg.cidade_clima) { $script:newsCity = (([string]$script:cfg.cidade_clima) -split ',')[0].Trim() }
        elseif ($script:locTask) {
            if (-not $script:locTask.IsCompleted) { return }
            if ($script:locTask.Status -eq 'RanToCompletion') { $script:newsCity = (([string]$script:locTask.Result) -split ',')[0].Trim() }
            $script:locTask = $null
            if (-not $script:newsCity) { $script:newsCity = 'Brasil' }
            return
        } else { try { $script:locTask = (New-Web).DownloadStringTaskAsync('https://wttr.in/?format=%l') } catch { $script:newsCity = 'Brasil' }; return }
    }
    if ($script:newsTask) {
        if (-not $script:newsTask.IsCompleted -and ((Get-Date) - $script:newsStart).TotalSeconds -lt 25) { return }
        if ($script:newsTask.Status -eq 'RanToCompletion') {
            try {
                [xml]$x = $script:newsTask.Result
                $list = @($x.rss.channel.item | Select-Object -First 30 | ForEach-Object {
                    $t = ([string]$_.title) -replace '\s+-\s+([^-]+)$', ' · $1'                     # "Título - Fonte" -> "Título · Fonte"
                    if ($t.Length -gt 95) { $t = $t.Substring(0, 92); $t = $t.Substring(0, [math]::Max(40, $t.LastIndexOf(' '))) + '…' }
                    $t } | Select-Object -Unique)
                if ($list.Count) { $script:news = $list; $script:newsIdx = 0 }
            } catch { }
        }
        $script:newsTask = $null; return
    }
    if ((Get-Date) -lt $script:newsNext) { return }
    $script:newsNext = (Get-Date).AddMinutes(30)
    $q = if ($script:newsCity -eq 'Brasil') { 'Brasil when:1d' } else { "`"$($script:newsCity)`" when:1d" }
    try { $script:newsTask = (New-Web).DownloadStringTaskAsync('https://news.google.com/rss/search?q=' + [uri]::EscapeDataString($q) + '&hl=pt-BR&gl=BR&ceid=BR:pt-419'); $script:newsStart = Get-Date } catch { }
}

# ---- uso do PC (CPU, memória, programa mais pesado, disco, tempo ligado, bateria) ----
$script:bootTime = try { (Get-CimInstance Win32_OperatingSystem).LastBootUpTime } catch { $null }
$script:pcIdx = 0
$ColIslPc = [System.Drawing.Color]::FromArgb(120, 220, 190)
function Get-PcInfoText {
    $opts = @('cpu', 'pesado', 'disco', 'ligado')
    $ps = [System.Windows.Forms.SystemInformation]::PowerStatus
    if ([string]$ps.BatteryChargeStatus -notmatch 'NoSystemBattery') { $opts += 'bateria' }
    $k = $opts[$script:pcIdx % $opts.Count]; $script:pcIdx++
    switch ($k) {
        'cpu' { return "CPU $($script:cpu)% · memória $($script:ram)%" }
        'pesado' {
            $top = Get-Process -ErrorAction SilentlyContinue | Group-Object ProcessName | ForEach-Object { [pscustomobject]@{ n = $_.Name; ws = ($_.Group | Measure-Object WorkingSet64 -Sum).Sum } } | Sort-Object ws -Descending | Select-Object -First 1
            if ($top) { return "Mais pesado agora: $($top.n) ($(([double]$top.ws / 1GB).ToString('0.0', $PtBR)) GB)" }
            return "CPU $($script:cpu)% · memória $($script:ram)%"
        }
        'disco' { if ($script:sysStatus -and $script:sysStatus.disco_livre_gb) { return "Disco $($env:SystemDrive) $([math]::Round([double]$script:sysStatus.disco_livre_gb)) GB livres" } else { return "Memória em uso: $($script:ram)%" } }
        'ligado' {
            if (-not $script:bootTime) { return "CPU $($script:cpu)% · memória $($script:ram)%" }
            $up = (Get-Date) - $script:bootTime
            $t = if ($up.TotalDays -ge 1) { "$([int][math]::Floor($up.TotalDays)) dia(s) e $($up.Hours)h" } else { "$([int][math]::Floor($up.TotalHours))h$('{0:00}' -f $up.Minutes)" }
            return "PC ligado há $t"
        }
        'bateria' {
            $pct = [int]($ps.BatteryLifePercent * 100); $plug = if ([string]$ps.PowerLineStatus -eq 'Online') { ' · carregando' } else { '' }
            return "Bateria $pct%$plug"
        }
    }
}

$script:rotSlot = -1; $script:rotText = $null
function Get-IdleRotation {
    $slot = [int][math]::Floor(((Get-Date) - [DateTime]::Today).TotalSeconds / 180)   # troca a cada 3 minutos
    if ($slot -ne $script:rotSlot -or -not $script:rotText) {
        $script:rotSlot = $slot
        $sec = Get-SecurityStatus
        $kinds = @('clima', 'dica', 'noticia', 'pc', 'dica', 'hora', 'noticia', 'pc')
        if ($sec.level -eq 'warn') { $kinds = @('aviso') + $kinds }
        $k = $kinds[$slot % $kinds.Count]
        if ($k -eq 'clima' -and -not $script:wx) { $k = 'hora' }
        if ($k -eq 'noticia' -and $script:news.Count -eq 0) { $k = 'dica' }
        $script:rotText = switch ($k) {
            'aviso'   { @($sec.text, $ColIslWarn) }
            'clima'   { @("$($script:wx.temp)°C · $(([string]$script:wx.cond).ToLower())", $ColIslInfo) }
            'hora'    { @((Get-Date).ToString("HH:mm · ddd, d 'de' MMM", $PtBR), $ColIslText) }
            'noticia' { $n = $script:news[$script:newsIdx % $script:news.Count]; $script:newsIdx++; @($n, [System.Drawing.Color]::FromArgb(225, 225, 232)) }
            'pc'      { @((Get-PcInfoText), $ColIslPc) }
            default   { @("Dica: $(Pick-Phrase $DevTips)", $ColIslWarn) }
        }
    }
    return $script:rotText
}

function Get-IslandStatusText {
    $n = $script:working.Count
    if ($n -gt 0) { $dots = '.' * (1 + ([int][math]::Floor($script:islTick / 12) % 3)); return @("Trabalhando$dots", $ColIslAcc) }
    $un = $script:unread.Count
    if ($un -gt 0) { return @($(if ($un -eq 1) { '1 notificação não lida' } else { "$un notificações não lidas" }), $ColIslInfo) }
    if ($script:pomo.phase -eq 'focus') { return @("Foco · faltam $([int][math]::Ceiling(($script:pomo.until - (Get-Date)).TotalMinutes)) min", $ColIslInfo) }
    $nx = $script:reminders | Sort-Object quando | Select-Object -First 1
    if ($nx -and ($nx.quando - (Get-Date)).TotalMinutes -lt 60 -and $nx.quando -gt (Get-Date)) { return @("Lembrete $($nx.quando.ToString('HH:mm'))", $ColIslWarn) }
    $sec = Get-SecurityStatus
    if ($sec.level -eq 'alert') { return @($sec.text, $ColIslBad) }   # vermelho: fica fixo até resolver (amarelo entra na rotação)
    if ($script:mood -in @('tired', 'exhausted')) { return @('Claudinho cansado...', $ColIslMuted) }
    return (Get-IdleRotation)   # clima, dicas de dev e hora, alternando
}

function Render-Island([string]$mode) {
    $W = [int][math]::Round($script:islW); $H = [int][math]::Round($script:islH)
    $bmp = New-Object System.Drawing.Bitmap $W, $H
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'; $g.TextRenderingHint = 'AntiAliasGridFit'; $g.InterpolationMode = 'NearestNeighbor'; $g.PixelOffsetMode = 'Half'
    $g.Clear([System.Drawing.Color]::Transparent)
    $path = New-NotchPath $W $H ([math]::Min(($H - 1) / 2, (IS 26)))
    $g.FillPath((Get-Brush $ColIsl), $path); $path.Dispose()
    # o conteúdo fica dentro do corpo (sem as curvinhas do topo)
    $g.TranslateTransform((IS 8), 0); $W = $W - [int](IS 16)
    # o conteúdo só aparece quando o tamanho chegou perto do alvo (efeito de "crescer e depois mostrar")
    $tgt = Get-IslTarget $mode; $tw = $tgt[0] - [int](IS 16); $th = $tgt[1]
    $a = 1 - [math]::Min(1, ([math]::Abs($tw - $W) + [math]::Abs($th - $H)) / (IS 40))
    if ($a -le 0.02) { $g.Dispose(); return $bmp }
    $tick = $script:islTick
    $icoMood = if ($script:working.Count -gt 0) { 'desk' } elseif ($script:mood -in @('tired', 'exhausted')) { 'yawn' } else { 'happy' }
    switch ($mode) {
        'compact' {
            $g.DrawImage((Get-IslandIcon $icoMood ([int]($tick / 8)) ([int](IS 22))), (IS 10), [single](($H - (IS 22)) / 2))
            $st = Get-IslandStatusText
            Draw-Text $g $st[0] $IslFontBold $st[1] (IS 38) ([single](($H - (IS 16)) / 2)) $a
            $rd = IS 20; $rx = $W - (IS 10) - $rd; $ry = ($H - $rd) / 2
            Draw-Ring $g $rx $ry $rd (IS 3) $script:u5 (Get-UsageColor $script:u5) $a
            $pt = if ($null -ne $script:u5) { "$($script:u5)%" } else { '--' }
            $pw = Measure-W $g $pt $IslFontBold
            Draw-Text $g $pt $IslFontBold (Get-UsageColor $script:u5) ($rx - $pw - (IS 4)) ([single](($H - (IS 16)) / 2)) $a
            $sec = Get-SecurityStatus; $dc = switch ($sec.level) { 'alert' { $ColIslBad } 'warn' { $ColIslWarn } default { $ColIslOk } }
            $g.FillEllipse((Get-Brush (CA $dc $a)), ($rx - $pw - (IS 14)), [single](($H - (IS 6)) / 2), (IS 6), (IS 6))
            # bolinha azul com o número de notificações não lidas
            if ($script:unread.Count -gt 0) {
                $bd = IS 18; $bx = $rx - $pw - (IS 22) - $bd; $by = ($H - $bd) / 2
                $g.FillEllipse((Get-Brush (CA $ColIslInfo $a)), $bx, $by, $bd, $bd)
                $nt = if ($script:unread.Count -gt 9) { '9+' } else { [string]$script:unread.Count }
                $nw = Measure-W $g $nt $IslFontSmall; Draw-Text $g $nt $IslFontSmall ([System.Drawing.Color]::White) ($bx + ($bd - $nw) / 2) ($by + ($bd - (IS 14)) / 2) $a
            }
        }
        'expanded' {
            $g.DrawImage((Get-IslandIcon $icoMood ([int]($tick / 8)) ([int](IS 36))), (IS 16), (IS 14))
            Draw-Text $g 'Claudinho' $IslFontTitle $ColIslText (IS 60) (IS 13) $a
            $st = Get-IslandStatusText
            Draw-Text $g $st[0] $IslFontSmall $st[1] (IS 60) (IS 32) $a
            # anel grande do limite de 5h
            $rd = IS 44; $rx = $W - (IS 16) - $rd; $ry = IS 12
            Draw-Ring $g $rx $ry $rd (IS 5) $script:u5 (Get-UsageColor $script:u5) $a
            $pt = if ($null -ne $script:u5) { "$($script:u5)%" } else { '--' }
            $pw = Measure-W $g $pt $IslFontRing; Draw-Text $g $pt $IslFontRing $ColIslText ($rx + ($rd - $pw) / 2) ($ry + $rd / 2 - (IS 9)) $a
            # barras: 5h e semana
            $bx = IS 16; $bw = $W - (IS 32); $rows = @(@('Limite de 5h', $script:u5, $script:u5Reset), @('Semanal', $script:uW, $script:uWReset))
            for ($k = 0; $k -lt 2; $k++) {
                $by = (IS 62) + $k * (IS 26); $r = $rows[$k]
                Draw-Text $g $r[0] $IslFontSmall $ColIslMuted $bx $by $a
                $rt = if ($null -ne $r[1]) { "$($r[1])%  ·  renova $(Format-Short $r[2])" } else { 'sem dados' }
                $rw = Measure-W $g $rt $IslFontSmall; Draw-Text $g $rt $IslFontSmall $ColIslText ($bx + $bw - $rw) $by $a
                $trk = New-RoundPath $bx ($by + (IS 15)) $bw (IS 5) (IS 3); $g.FillPath((Get-Brush (CA $ColIslTrack $a)), $trk); $trk.Dispose()
                if ($null -ne $r[1] -and $r[1] -gt 0) { $fw = [math]::Max((IS 5), $bw * [math]::Min(100, $r[1]) / 100); $fil = New-RoundPath $bx ($by + (IS 15)) $fw (IS 5) (IS 3); $g.FillPath((Get-Brush (CA (Get-UsageColor $r[1]) $a)), $fil); $fil.Dispose() }
            }
            # fichas: segurança, CPU, memória, lembrete
            $sec = Get-SecurityStatus; $sc = switch ($sec.level) { 'alert' { $ColIslBad } 'warn' { $ColIslWarn } default { $ColIslOk } }
            $chips = @(@($sec.text, $sc), @("CPU $($script:cpu)%", $(if ($script:cpu -ge 85) { $ColIslHot } else { $ColIslInfo })), @("Memória $($script:ram)%", $(if ($script:ram -ge 90) { $ColIslHot } else { $ColIslInfo })))
            $nx = $script:reminders | Sort-Object quando | Select-Object -First 1
            if ($nx) { $chips += , @("$(Format-When $nx.quando): $($nx.texto)", $ColIslWarn) }
            $cx = IS 16; $cy = IS 120
            foreach ($c in $chips) {
                $t = [string]$c[0]; if ($t.Length -gt 34) { $t = $t.Substring(0, 33) + '…' }
                $tw2 = (Measure-W $g $t $IslFontSmall) + (IS 22)
                if ($cx + $tw2 -gt $W - (IS 12)) { break }
                $chp = New-RoundPath $cx $cy $tw2 (IS 22) (IS 11); $g.FillPath((Get-Brush (CA $ColIslChip $a)), $chp); $chp.Dispose()
                $g.FillEllipse((Get-Brush (CA $c[1] $a)), ($cx + (IS 8)), ($cy + (IS 8)), (IS 6), (IS 6))
                Draw-Text $g $t $IslFontSmall $ColIslText ($cx + (IS 17)) ($cy + (IS 3)) $a
                $cx += $tw2 + (IS 6)
            }
            # notificações que você encolheu sem ler
            if ($script:unread.Count -gt 0) {
                $ly = IS 152
                $hdr = if ($script:unread.Count -eq 1) { 'Não lida' } else { "Não lidas ($($script:unread.Count))" }
                Draw-Text $g $hdr $IslFontBold $ColIslInfo (IS 16) $ly $a
                $ly += IS 22
                $sfn = New-Object System.Drawing.StringFormat; $sfn.Trimming = 'EllipsisCharacter'; $sfn.FormatFlags = 'NoWrap'
                $items = @($script:unread | Select-Object -Last 5); [array]::Reverse($items)
                foreach ($u in $items) {
                    $g.FillEllipse((Get-Brush (CA $ColIslInfo $a)), (IS 18), ($ly + (IS 6)), (IS 6), (IS 6))
                    $hora = try { ([DateTime]$u.at).ToString('HH:mm') } catch { '' }
                    $line = "$hora  $($u.app): $($u.title)" + $(if ($u.sub) { " — $($u.sub)" } else { '' })
                    $g.DrawString($line, $IslFontSmall, (Get-Brush (CA $ColIslText $a)), (New-Object System.Drawing.RectangleF (IS 30), $ly, ($W - (IS 46)), (IS 19)), $sfn)
                    $ly += IS 21
                }
                $sfn.Dispose()
            }
        }
        'notif' {
            # notificação do Windows: inicial do app, nome do app, título e até 2 linhas do texto
            $fl = $script:islFlash; $kc = Get-KindColor $fl.kind
            $d = IS 36; $cy = [math]::Min(($H - $d) / 2, (IS 14))   # ilha alta: o ícone fica no alto, ao lado do título
            $lay = Get-NotifLayout $fl
            $hue = @($ColIslAcc, $ColIslInfo, $ColIslOk, [System.Drawing.Color]::FromArgb(175, 120, 255), $ColIslHot)[[math]::Abs(([string]$fl.app).GetHashCode()) % 5]
            if ($fl.kind -eq 'alert') { $hue = $ColIslBad }
            if ($fl.claudinho) {
                # mensagem do próprio Claudinho: ele aparece dançando no lugar da bolinha
                $g.DrawImage((Get-IslandIcon $fl.mood ([int]($tick / 5)) ([int]$d)), (IS 16), $cy)
            } else {
                $g.FillEllipse((Get-Brush (CA $hue $a)), (IS 16), $cy, $d, $d)
                $ini = if ($fl.app) { ([string]$fl.app).Substring(0, 1).ToUpper() } else { '!' }
                $iw = Measure-W $g $ini $IslFontRing; Draw-Text $g $ini $IslFontRing ([System.Drawing.Color]::White) ((IS 16) + ($d - $iw) / 2) ($cy + $d / 2 - (IS 9)) $a
            }
            $tx = IS 64; $tw2 = $W - $tx - (IS 18)
            $hora = try { ([DateTime]$fl.at).ToString('HH:mm') } catch { 'agora' }
            Draw-Text $g ([string]$fl.app) $IslFontSmall $ColIslMuted $tx (IS 10) $a
            $hw = Measure-W $g $hora $IslFontSmall; Draw-Text $g $hora $IslFontSmall $ColIslMuted ($tx + $tw2 - $hw - (IS 12)) (IS 10) $a   # (espaço para a bolinha)
            # título e texto inteiros, quebrando linha (a ilha já cresceu para caber tudo)
            $ty = (IS 10) + (IS 17)
            $g.DrawString([string]$fl.title, $IslFontTitle, (Get-Brush (CA $ColIslText $a)), (New-Object System.Drawing.RectangleF $tx, $ty, $lay.tw, ($lay.th + 2)))
            if ($fl.sub) {
                $g.DrawString([string]$fl.sub, $IslFont, (Get-Brush (CA ([System.Drawing.Color]::FromArgb(205, 205, 212)) $a)), (New-Object System.Drawing.RectangleF $tx, ($ty + $lay.th + (IS 4)), $lay.tw, ($H - $ty - $lay.th - (IS 8))))
            }
            if ($fl.kind -ne 'info') { $pulse = 0.55 + 0.45 * [math]::Abs([math]::Sin($tick / 6.0)); $g.FillEllipse((Get-Brush (CA $kc ($a * $pulse))), ($W - (IS 20)), (IS 12), (IS 8), (IS 8)) }
        }
        'flash' {
            $fl = $script:islFlash; $kc = Get-KindColor $fl.kind
            $g.DrawImage((Get-IslandIcon $fl.mood ([int]($tick / 6)) ([int](IS 32))), (IS 14), [single](($H - (IS 32)) / 2))
            Draw-Text $g $fl.title $IslFontTitle $ColIslText (IS 56) (IS 11) $a
            $sub = if ($fl.sub) { $fl.sub } elseif ($fl.action) { 'clique para abrir' } else { '' }
            if ($sub.Length -gt 58) { $sub = $sub.Substring(0, 57) + '…' }
            Draw-Text $g $sub $IslFontSmall $ColIslMuted (IS 56) (IS 31) $a
            # bolinha pulsando na cor do aviso
            $pulse = 0.55 + 0.45 * [math]::Abs([math]::Sin($tick / 6.0)); $d = IS 12
            $g.FillEllipse((Get-Brush (CA $kc ($a * $pulse))), ($W - (IS 26)), [single](($H - $d) / 2), $d, $d)
        }
    }
    $g.Dispose()
    return $bmp
}

$script:islRect = $null; $script:islAlpha = 255.0; $script:islBmp = $null; $script:islUrgent = $false
$script:unread = New-Object System.Collections.ArrayList; $script:islSuppressHover = $false; $script:expShownAt = $null

# com o Claudinho morando na ilha: balões e caixinha aparecem logo abaixo dela
function Update-IslandAnchor {
    $scr = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $script:px = [double]($scr.Left + $scr.Width / 2 - $PetSize / 2)
    $script:py = [double]($scr.Top + $IslSizes.compact[1] + (IS 6) - $PetSize + $PetScale)
}

function Step-Island {
    $script:islTick++
    $hide = (-not $script:cfg.ilha_dinamica) -or $script:dnd
    if ($hide) { if ($script:islShown) { $island.Hide(); $script:islShown = $false }; return }
    if (-not $script:islShown) { $island.Show(); $script:islShown = $true; $script:islDirty = $true }
    if ($script:islTick % 60 -eq 0) { $script:cpu = [SysInfo]::Cpu(); $script:ram = [SysInfo]::Ram() }
    if ($script:islTick % 900 -eq 1) { Read-SysStatus }   # ~30 s
    if ($IslandOnly) { Update-IslandAnchor }
    if ($script:islTick % 30 -eq 0) { Check-Notifications; Update-NewsCache }
    if ($script:islTick % 10 -eq 0) { Next-Notification }

    # a seta está em cima da ilha? (a ilha compacta não recebe o mouse, então olhamos a posição)
    $c = [System.Windows.Forms.Cursor]::Position
    $over = $script:islRect -and $script:islRect.Contains($c)
    if (-not $over) { $script:islSuppressHover = $false }

    # aviso grande aberto + seta por cima = encolhe e guarda como "não lida"
    if ($script:islFlash -and -not $script:islFlash.shownAt) { $script:islFlash.shownAt = Get-Date }
    if ($over -and $script:islFlash -and -not $script:islFlash.sticky -and ((Get-Date) - $script:islFlash.shownAt).TotalMilliseconds -gt 700) {
        $fl = $script:islFlash
        [void]$script:unread.Add(@{ app = [string]$fl.app; title = [string]$fl.title; sub = [string]$fl.sub; at = [string]$fl.at })
        while ($script:unread.Count -gt 20) { $script:unread.RemoveAt(0) }
        $script:islFlash = $null; $script:islSuppressHover = $true; $script:islHover = $false; $script:islHoverUntil = [DateTime]::MinValue; $script:islDirty = $true
    }
    # passar o mouse = a ilha cresce com os detalhes (como antes) e fica aberta enquanto o mouse estiver nela
    # (logo depois de encolher um aviso, ela espera a seta sair antes de abrir de novo)
    if ($over -and -not $script:islSuppressHover) { $script:islHover = $true }
    elseif ($script:islHover -and -not $over) { $script:islHover = $false; $script:islHoverUntil = (Get-Date).AddMilliseconds(400) }
    $mode = Get-IslandMode

    # não lidas: viu a lista na ilha aberta por 1,5 s = marcadas como lidas
    if ($mode -eq 'expanded' -and $script:unread.Count -gt 0) { if (-not $script:expShownAt) { $script:expShownAt = Get-Date } }
    elseif ($script:expShownAt) {
        if (((Get-Date) - $script:expShownAt).TotalSeconds -ge 1.5) { $script:unread.Clear(); $script:islDirty = $true }
        $script:expShownAt = $null
    }

    # compacta: um clique rápido ainda atravessa para o botão de baixo; aberta, ela recebe os cliques normalmente
    $island.SetClickThrough($mode -eq 'compact')
    $targetA = 255
    $fading = [math]::Abs($targetA - $script:islAlpha) -gt 2
    if ($fading) { $script:islAlpha += ($targetA - $script:islAlpha) * 0.35 } else { $script:islAlpha = $targetA }

    $tgt = Get-IslTarget $mode; $tw = $tgt[0]; $th = $tgt[1]
    $moving = ([math]::Abs($tw - $script:islW) + [math]::Abs($th - $script:islH)) -gt 0.6
    if ($moving) {
        $script:islW += ($tw - $script:islW) * 0.28; $script:islH += ($th - $script:islH) * 0.28
        if (([math]::Abs($tw - $script:islW) + [math]::Abs($th - $script:islH)) -lt 0.6) { $script:islW = $tw; $script:islH = $th }
    }

    # alerta urgente com o Claudinho na ilha: toc-toc-toc e a ilha treme
    $shake = 0
    if ($script:islUrgent) {
        $kp = Get-KnockPhase
        if ($null -eq $kp) {
            $every = if (((Get-Date) - $script:alertStart).TotalSeconds -lt 30) { 5 } else { 15 }
            if (((Get-Date) - $script:lastKnock).TotalSeconds -ge $every) { Start-Knock }
        } elseif ($kp -eq 1) { $shake = Get-Random -Minimum -4 -Maximum 5 }
    }

    $every = if ($mode -eq 'flash' -or $mode -eq 'notif') { 2 } elseif ($script:working.Count -gt 0) { 4 } else { 15 }
    $rerender = $moving -or ($script:islTick % $every -eq 0) -or $script:islDirty -or (-not $script:islBmp)
    if ($rerender -or $fading -or $shake -ne 0 -or $script:islUrgent) {
        if ($rerender) { $script:islDirty = $false; if ($script:islBmp) { $script:islBmp.Dispose() }; $script:islBmp = Render-Island $mode }
        $b = $script:islBmp
        $scr = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
        $x = [int]($scr.Left + ($scr.Width - $b.Width) / 2) + $shake; $y = [int]$scr.Top   # colada na borda de cima, como o notch do Mac
        $island.SetBits($b, $x, $y, [byte][math]::Round($script:islAlpha))
        $script:islRect = New-Object System.Drawing.Rectangle ($x - $shake), $y, $b.Width, $b.Height
    }
    if ($script:islTick % 150 -eq 0) { $island.KeepOnTop() }
}

function Run-IslandAction([string]$act) {
    switch ($act) {
        'open-claude' { Open-Claude }
        'report'      { Open-Report }
        'security'    { Start-Process 'windowsdefender:' }
        'usage'       { Start-Process 'https://claude.ai/settings/usage' }
        'notif-center' { try { Start-Process 'ms-actioncenter:' } catch { } }
        'windows-update' { try { Start-Process 'ms-settings:windowsupdate' } catch { } }
    }
}
$islClickTimer = New-Object System.Windows.Forms.Timer
$islClickTimer.Interval = [System.Windows.Forms.SystemInformation]::DoubleClickTime
$script:islClicks = 0
$islClickTimer.add_Tick({
    $islClickTimer.Stop(); $n = $script:islClicks; $script:islClicks = 0
    if ($n -ge 2) { $script:islHover = $false; $script:islPinUntil = [DateTime]::MinValue; Open-Input }   # 2 cliques: falar com o Claudinho
    else { Run-IslandAction 'open-claude' }
})
$island.add_MouseUp({
    param($s, $e)
    if ($e.Button -eq 'Right') { $menu.Show([System.Windows.Forms.Cursor]::Position); return }
    $mode = Get-IslandMode
    if ($mode -eq 'flash' -or $mode -eq 'notif') {
        $act = $script:islFlash.action; $script:islFlash = $null
        if ($script:islUrgent -and $script:bubbleItem) { $a2 = $script:bubbleItem.onClick; Hide-Bubble; if (-not $act) { $act = $a2 } }   # vi o aviso
        if ($act) { if ($act -in @('open-claude', 'report', 'security', 'usage', 'notif-center', 'windows-update')) { Run-IslandAction $act } else { Run-Action $act } }
        return
    }
    $script:islClicks++; if (-not $islClickTimer.Enabled) { $islClickTimer.Start() }
})

# ================= Não perturbe (tela cheia) =================
function Check-DND {
    $full = $false
    if ($script:cfg.nao_perturbe_tela_cheia) { try { $full = [Native]::IsFullscreenApp() } catch { } }
    if ($full -and -not $script:dnd) {
        $script:dnd = $true
        if ($pet.Visible) { $pet.Hide() }
        if ($script:bubbleVisible) { $bubble.Hide() }
    } elseif (-not $full -and $script:dnd) {
        $script:dnd = $false
        if (-not $IslandOnly -and (-not $script:userHidden -or $script:tempShown)) { $pet.Show(); Move-Pet }
        if ($script:bubbleVisible) { $bubble.Show(); Show-BubblePage }
    }
}

# ================= Interações com o Claudinho =================
function Open-Claude {
    Set-Reaction 'love' 1.5
    try { Start-Process $ClaudeApp } catch { Write-Log "Não abriu o Claude: $($_.Exception.Message)" }
}
function Come-Here {
    $c = [System.Windows.Forms.Cursor]::Position
    Walk-To ($c.X - $PetSize - 12) ($c.Y - $PetSize / 2) 'here' $true
}
function Come-And-Ask {
    if ($IslandOnly) { Open-Input; return }
    if ($script:userHidden) { $pet.Show(); $script:tempShown = $true }
    $c = [System.Windows.Forms.Cursor]::Position
    $x = $c.X - $PetSize - 12; $y = $c.Y - $PetSize / 2
    if ([math]::Abs($x - $script:px) + [math]::Abs($y - $script:py) -gt 500) {
        # longe demais: aparece num pulo
        $p = Clamp-ToScreen $x $y; $script:px = $p[0]; $script:py = $p[1]; Move-Pet
        Set-Reaction 'surprise' 0.6; Open-Input
    } else { Walk-To $x $y 'input' $true }
}

$clickTimer = New-Object System.Windows.Forms.Timer
$clickTimer.Interval = [System.Windows.Forms.SystemInformation]::DoubleClickTime
$script:clicks = 0
$clickTimer.add_Tick({
    $clickTimer.Stop(); $n = $script:clicks; $script:clicks = 0
    if ($n -ge 2) { if ($script:atDesk) { Leave-Desk } else { Open-Input } }   # na mesa: 2 cliques = volta a passear
    else { Open-Claude }
})

$pet.add_MouseDown({
    param($s, $e)
    if ($e.Button -ne 'Left') { return }
    $c = [System.Windows.Forms.Cursor]::Position
    $script:mdown = $true; $script:dragMoved = $false; $script:mdX = $c.X; $script:mdY = $c.Y
    $script:dragOffX = $c.X - $script:px; $script:dragOffY = $c.Y - $script:py
    $script:lastMx = $c.X; $script:lastMy = $c.Y; $script:vx = 0.0; $script:vy = 0.0
})
$pet.add_MouseMove({
    if (-not $script:mdown) { return }
    $c = [System.Windows.Forms.Cursor]::Position
    if (-not $script:dragMoved) {
        if ([math]::Abs($c.X - $script:mdX) + [math]::Abs($c.Y - $script:mdY) -le 5) { return }
        $script:dragMoved = $true; $script:petState = 'drag'; $script:arriveDo = $null; $script:urgent = $false; $script:atDesk = $false
        if ($script:pendingItem) { $script:bubbleQueue.Insert(0, $script:pendingItem); $script:pendingItem = $null }
        if ($script:bubbleVisible) {
            if ($script:bubbleItem.urgent) { $script:bubbleQueue.Insert(0, $script:bubbleItem) }   # urgente não se perde ao arrastar
            Hide-Bubble
        }
    }
    $script:vx = 0.5 * $script:vx + 0.5 * ($c.X - $script:lastMx); $script:vy = 0.5 * $script:vy + 0.5 * ($c.Y - $script:lastMy)
    $script:lastMx = $c.X; $script:lastMy = $c.Y
    $script:px = $c.X - $script:dragOffX; $script:py = $c.Y - $script:dragOffY; Move-Pet
})
$pet.add_MouseUp({
    param($s, $e)
    if ($e.Button -ne 'Left') { return }
    $was = $script:dragMoved; $script:mdown = $false; $script:dragMoved = $false
    if ($was) {
        $script:vx = [math]::Max(-35, [math]::Min(35, $script:vx * 1.5)); $script:vy = [math]::Max(-35, [math]::Min(35, $script:vy * 1.5))
        $script:petState = 'fall'
    } elseif ($script:following -and $script:bubbleItem) {
        # durante um alerta, clicar no Claudinho = "vi o aviso"
        $act = $script:bubbleItem.onClick; Hide-Bubble; if ($act) { Run-Action $act }
    } else {
        $script:clicks++
        if (-not $clickTimer.Enabled) { $clickTimer.Start() }
    }
})
# ---- frases aleatórias ao passar o mouse ----
$script:wx = $null; $script:wxTask = $null; $script:wxNext = Get-Date
function Update-WeatherCache {
    # clima local a cada 90 min, sem travar a tela
    if ($script:wxTask) {
        $t = $script:wxTask
        if (-not $t.IsCompleted -and ((Get-Date) - $script:wxStart).TotalSeconds -lt 15) { return }
        $script:wxTask = $null
        if ($t.Status -eq 'RanToCompletion') {
            $parts = ([string]$t.Result).Trim() -split '\|'
            $tm = [regex]::Match([string]$parts[1], '-?\d+')
            if ($parts.Count -ge 2 -and $tm.Success -and $parts[0] -notmatch '(?i)unknown|sorry|<') { $script:wx = @{ cond = $parts[0].Trim(); temp = [int]$tm.Value } }
        }
        return
    }
    if ((Get-Date) -lt $script:wxNext) { return }
    $script:wxNext = (Get-Date).AddMinutes(90)
    try {
        $wc = New-Object Net.WebClient; $wc.Encoding = [Text.Encoding]::UTF8; $wc.Headers.Add('User-Agent', 'curl/8.0')
        $script:wxTask = $wc.DownloadStringTaskAsync('https://wttr.in/' + [uri]::EscapeDataString([string]$script:cfg.cidade_clima) + '?format=%C|%t&lang=pt&m')
        $script:wxStart = Get-Date
    } catch { }
}
function Get-MyName {
    $me = @(Get-BirthdayList | Where-Object { $_.relacao -eq 'voce' }) | Select-Object -First 1
    if ($me) { return $me.nome } else { return $null }
}
function Get-HoverPhrase {
    $h = (Get-Date).Hour; $name = Get-MyName
    $pool = @('E aí, capitão!', 'Fala, mestre!', 'Vamos trabalhar!', 'Bora fazer acontecer!', 'Opa, chefe!', 'Diga aí, patrão!', 'Tamo junto!',
              'Tô de olho no PC pra você.', 'Precisando de algo? Dois cliques em mim!', 'Café já foi hoje?', 'Hoje o dia rende!', 'Partiu produzir?',
              'Me chama no Ctrl+Alt+C!', 'Bora que bora!', 'Firme e forte por aqui!')
    if ($name) { $pool += @("Fala, $name!", "E aí, $name, beleza?", "Opa, $name! Tudo certo?") }
    if ($h -ge 5 -and $h -lt 12) { $pool += @('Bom dia, capitão!', 'Bora começar o dia com tudo!') }
    if ($h -ge 11 -and $h -lt 14) { $pool += @('Já almoçou?', 'Barriga roncando aí?') }
    if ($h -ge 14 -and $h -lt 18) { $pool += @('Boa tarde, mestre!', 'Aquele sono pós-almoço, né?') }
    if ($h -ge 18 -and $h -lt 22) { $pool += @('Boa noite, chefe!', 'Ainda trabalhando? Respeito!') }
    if ($h -ge 22 -or $h -lt 5) { $pool += @('Tá tarde, hein? Bora descansar?', 'Coruja da madrugada!') }
    if ($script:wx) {
        $t = $script:wx.temp; $c = $script:wx.cond.ToLower()
        if ($t -ge 32) { $pool += @("Hoje tá calor demais! $($t)°C lá fora.", 'Que calor! Bebe água, hein?', "$($t)°C... tô derretendo aqui!") }
        elseif ($t -ge 28) { $pool += @("Calorzinho hoje, $($t)°C!", 'Dia quente, hein? Hidrata aí!') }
        elseif ($t -le 18) { $pool += @("Tá friozinho, $($t)°C! Pega um casaco.", 'Friozinho bom pra um café!') }
        if ($c -match 'chuv|garoa|trovoada') { $pool += @('Tá chovendo aí fora, hein?', 'Dia de chuva, dia de foco!') }
        elseif ($c -match 'nublad|encobert') { $pool += @('Céu nublado hoje.', 'Tempo fechado lá fora.') }
        elseif ($c -match 'sol|limpo|ensolarado') { $pool += @('Dia de sol lá fora!', 'Que sol bonito hoje!') }
    }
    if ($script:mood -in @('sleepy', 'tired', 'exhausted')) { $pool += @('Uaaah... tô com sono.', 'Tô cansadinho...', 'Bora dar uma pausa?') }
    if ($script:atDesk) { return (Pick-Phrase @('Tô trabalhando com o Claude aqui!', 'Tô segurando o PC acordado até o Claude terminar.', 'Shhh... o Claude está pensando.', 'Já já fica pronto!', 'Digitando a mil por hora!', 'Dois cliques em mim e eu vou passear.', 'Café e código, combinação perfeita.')) }
    if ($script:skin -and $SkinPhrases[$script:skin]) { $pool += $SkinPhrases[$script:skin] }
    return (Pick-Phrase $pool)
}
$pet.add_MouseHover({
    if ($script:mdown -or $script:bubbleVisible -or $script:bubbleQueue.Count -gt 0 -or $script:inputOpen) { return }
    if (((Get-Date) - $script:lastHover).TotalSeconds -lt 8) { return }
    $script:lastHover = Get-Date
    $parts = @(Get-HoverPhrase)
    if ($script:pomo.phase -eq 'focus') { $parts += "Foco: faltam $([int][math]::Ceiling(($script:pomo.until - (Get-Date)).TotalMinutes)) min." }
    $nx = $script:reminders | Sort-Object quando | Select-Object -First 1
    if ($nx -and ($nx.quando - (Get-Date)).TotalHours -lt 3) { $parts += "Lembrete $(Format-When $nx.quando): $($nx.texto)" }
    $mood = if ($script:mood -in @('tired', 'exhausted')) { 'yawn' } else { Get-Random -InputObject @('happy', 'love', 'dance') }
    Say ($parts -join "`n") $mood -secs 4
})
$pet.add_DragEnter({
    param($s, $e)
    if ($e.Data.GetDataPresent([System.Windows.Forms.DataFormats]::FileDrop)) { $e.Effect = 'Copy'; Set-Idle 'surprise' 4 }
})
$pet.add_DragDrop({
    param($s, $e)
    $files = $e.Data.GetData([System.Windows.Forms.DataFormats]::FileDrop)
    if ($files -and $files.Count -gt 0) { Summarize-File ([string]$files[0]) }
})

function Show-Pet { $script:userHidden = $false; $script:tempShown = $false; if (-not $script:dnd -and -not $IslandOnly) { $pet.Show(); Move-Pet } }
function Hide-Pet { $script:userHidden = $true; $pet.Hide(); if ($script:bubbleVisible) { Hide-Bubble } }

# ================= Menu (clique direito no Claudinho ou no contador) =================
$menu = New-Object System.Windows.Forms.ContextMenuStrip
function Add-MenuItem($parent, [string]$text, [scriptblock]$onClick) {
    $it = New-Object System.Windows.Forms.ToolStripMenuItem $text
    if ($onClick) { $it.add_Click($onClick) }
    if ($parent -is [System.Windows.Forms.ContextMenuStrip]) { [void]$parent.Items.Add($it) } else { [void]$parent.DropDownItems.Add($it) }
    return $it
}
function Add-Sep($parent) { if ($parent -is [System.Windows.Forms.ContextMenuStrip]) { [void]$parent.Items.Add('-') } else { [void]$parent.DropDownItems.Add('-') } }

[void](Add-MenuItem $menu 'Falar com o Claudinho...    (Ctrl+Alt+C)' { Come-And-Ask })
[void](Add-MenuItem $menu 'Vem cá!' { Come-Here })
[void](Add-MenuItem $menu 'Abrir o Claude' { Open-Claude })
[void](Add-MenuItem $menu 'Testar alerta (exemplo)' { Say 'Isto é um teste de alerta! É assim que eu te chamo quando o Claude precisa de você ou um lembrete vence.' 'surprise' 'alert' -urgent -hint 'clique em mim ou no balão' })
Add-Sep $menu
$miClip = Add-MenuItem $menu 'Texto copiado' $null
[void](Add-MenuItem $miClip 'Resumir' { Clip-Action 'resumir' })
[void](Add-MenuItem $miClip 'Traduzir (PT <-> EN)' { Clip-Action 'traduzir' })
[void](Add-MenuItem $miClip 'Corrigir' { Clip-Action 'corrigir' })
[void](Add-MenuItem $miClip 'Deixar formal' { Clip-Action 'formal' })
[void](Add-MenuItem $miClip 'Explicar' { Clip-Action 'explicar' })
$miRot = Add-MenuItem $menu 'Rotinas' $null
function Build-Routines {
    $miRot.DropDownItems.Clear()
    foreach ($r in @($script:cfg.rotinas)) {
        if (-not $r) { continue }
        $it = Add-MenuItem $miRot ([string]$r.nome) $null
        $it.Tag = [string]$r.pedido
        $it.add_Click({ param($s) Run-Routine ([string]$s.Tag) ([string]$s.Text) })
    }
    Add-Sep $miRot
    [void](Add-MenuItem $miRot 'Editar rotinas...' { Start-Process notepad.exe $ConfigPath })
}
function Run-Routine([string]$pedido, [string]$nome) {
    try { [System.Windows.Forms.Clipboard]::SetText($pedido) } catch { }
    Open-Claude
    Say "Abri o Claude e copiei o pedido '$nome'. É só colar (Ctrl+V) e enviar!" 'happy' -secs 8
}
Build-Routines
$miRem = Add-MenuItem $menu 'Lembretes' $null
[void](Add-MenuItem $miRem 'Novo lembrete...' { Open-Input 'me lembra em 10 min de ' })
[void](Add-MenuItem $miRem 'Ver lembretes' { Show-Reminders })
[void](Add-MenuItem $miRem 'Apagar todos' { Clear-Reminders })
$miPomo = Add-MenuItem $menu 'Iniciar foco' { if ($script:pomo.phase -eq 'off' -or $script:pomo.phase -eq 'ready') { Start-Pomodoro } else { Stop-Pomodoro } }
Add-Sep $menu
$miHealth = Add-MenuItem $menu 'Pausas saudáveis (água, alongar, vista)' { $script:cfg.pausas_saudaveis = -not $script:cfg.pausas_saudaveis; Save-Config }
$miTasks  = Add-MenuItem $menu 'Avisar quando o Claude terminar' { $script:cfg.avisar_tarefas_claude = -not $script:cfg.avisar_tarefas_claude; Save-Config }
$miDnd    = Add-MenuItem $menu 'Esconder em tela cheia' { $script:cfg.nao_perturbe_tela_cheia = -not $script:cfg.nao_perturbe_tela_cheia; Save-Config }
$miIsland = Add-MenuItem $menu 'Ilha dinâmica no topo da tela' { $script:cfg.ilha_dinamica = -not $script:cfg.ilha_dinamica; Save-Config; if ($IslandOnly -and -not $script:cfg.ilha_dinamica) { Restart-Claudinho 'Ilha desligada: voltei a passear pela tela!' } }
$miNotif  = Add-MenuItem $menu 'Notificações do Windows na ilha' { $script:cfg.ilha_notificacoes = -not $script:cfg.ilha_notificacoes; Save-Config }
$miNews   = Add-MenuItem $menu 'Notícias locais na ilha' { $script:cfg.ilha_noticias = -not $script:cfg.ilha_noticias; Save-Config; if (-not $script:cfg.ilha_noticias) { $script:news = @() } else { $script:newsNext = Get-Date } }
$miWalk   = Add-MenuItem $menu 'Claudinho passeando pela tela' {
    $script:cfg.claudinho_na_ilha = -not $script:cfg.claudinho_na_ilha; Save-Config
    Restart-Claudinho $(if ($script:cfg.claudinho_na_ilha) { 'Agora eu moro na ilha, lá em cima!' } else { 'Voltei a passear pela tela!' })
}
$miSec = Add-MenuItem $menu 'Segurança e manutenção' $null
[void](Add-MenuItem $miSec 'Fazer checkup agora' { Start-Checkup $true })
[void](Add-MenuItem $miSec 'Ver último relatório' { Open-Report })
[void](Add-MenuItem $miSec 'Limpar arquivos temporários' { Start-Cleanup })
[void](Add-MenuItem $miSec 'Abrir Segurança do Windows' { Start-Process 'windowsdefender:' })
Add-Sep $miSec
$miDaily = Add-MenuItem $miSec 'Checkup automático todo dia' { $script:cfg.checkup_diario = -not $script:cfg.checkup_diario; Save-Config }
$miSkin = Add-MenuItem $menu 'Skin' $null
function Set-Skin([string]$s) {
    $script:cfg.skin = $s; Save-Config; Update-Skin
    $msg = if ($s -eq 'nenhuma') { 'Voltei ao normal!' } elseif ($s -eq 'auto') { 'Agora eu troco de roupa sozinho nas datas comemorativas!' } else { Get-Random -InputObject $SkinPhrases[$s] }
    Say $msg 'love' -secs 4
}
$script:skinItems = @{}
$script:skinItems['auto'] = Add-MenuItem $miSkin 'Automática (datas comemorativas)' { Set-Skin 'auto' }
Add-Sep $miSkin
foreach ($k in $SkinNames.Keys) {
    $it = Add-MenuItem $miSkin $SkinNames[$k] $null
    $it.Tag = $k
    $it.add_Click({ param($s) Set-Skin ([string]$s.Tag) })
    $script:skinItems[$k] = $it
}
Add-Sep $miSkin
$script:skinItems['nenhuma'] = Add-MenuItem $miSkin 'Sem skin' { Set-Skin 'nenhuma' }
Add-Sep $miSkin
function Set-Style([string]$st) {
    if ([string]$script:cfg.estilo -eq $st) { return }
    $script:cfg.estilo = $st; Save-Config
    $msg = if ($st -eq 'ascii') { 'Agora eu sou feito de letrinhas! Estilo ASCII ativado.' } else { 'De volta ao pixel art!' }
    Restart-Claudinho $msg   # o tamanho muda, então ele reinicia rapidinho
}
$miStylePixel = Add-MenuItem $miSkin 'Estilo pixel (pequeno, 48 px)' { Set-Style 'pixel' }
$miStyleAscii = Add-MenuItem $miSkin 'Estilo ASCII (letrinhas, 160 px)' { Set-Style 'ascii' }
$miCfg = Add-MenuItem $menu 'Configurações' $null
[void](Add-MenuItem $miCfg 'Ajustar o Claudinho (pedir uma mudança)...' { Open-Input 'ajuste: ' })
[void](Add-MenuItem $miCfg 'Desfazer último ajuste' { Undo-LastEdit })
Add-Sep $miCfg
[void](Add-MenuItem $miCfg 'Abrir arquivo de configurações' { Start-Process notepad.exe $ConfigPath })
[void](Add-MenuItem $miCfg 'Recarregar configurações' { $script:cfg = Load-Config; Build-Routines; Say 'Configurações recarregadas!' 'happy' -secs 3 })
Add-Sep $menu
[void](Add-MenuItem $menu 'Atualizar uso agora' { Refresh-Tray })
[void](Add-MenuItem $menu 'Abrir página de uso' { Start-Process 'https://claude.ai/settings/usage' })
$miPet = Add-MenuItem $menu 'Esconder Claudinho' { if ($script:userHidden) { Show-Pet } else { Hide-Pet } }
function Quit-Claudinho {
    try { [void][Native]::KeepAwake($false) } catch { }
    try { $island.Hide(); $island.Close() } catch { }
    try { if ($script:watchProc -and -not $script:watchProc.HasExited) { $script:watchProc.Kill() } } catch { }
    $petTimer.Stop(); $timer.Stop(); $tray.Visible = $false; $tray.Dispose()
    $pet.Close(); $bubble.Close(); $inputForm.Close()
    [System.Windows.Forms.Application]::Exit()
}
[void](Add-MenuItem $menu 'Sair' { Quit-Claudinho })
$menu.add_Opening({
    $miHealth.Checked = [bool]$script:cfg.pausas_saudaveis
    $miTasks.Checked = [bool]$script:cfg.avisar_tarefas_claude
    $miDnd.Checked = [bool]$script:cfg.nao_perturbe_tela_cheia
    $miDaily.Checked = [bool]$script:cfg.checkup_diario
    $miIsland.Checked = [bool]$script:cfg.ilha_dinamica
    $miWalk.Checked = -not $IslandOnly
    $miNotif.Checked = [bool]$script:cfg.ilha_notificacoes
    $miNews.Checked = [bool]$script:cfg.ilha_noticias
    $sk = [string]$script:cfg.skin; if (-not $sk) { $sk = 'auto' }
    foreach ($k in @($script:skinItems.Keys)) { $script:skinItems[$k].Checked = ($k -eq $sk) }
    $miStyleAscii.Checked = $AsciiStyle; $miStylePixel.Checked = -not $AsciiStyle
    $miPet.Text = if ($script:userHidden) { 'Mostrar Claudinho' } else { 'Esconder Claudinho' }
    $miPomo.Text = switch ($script:pomo.phase) {
        'focus' { "Parar foco (faltam $([int][math]::Ceiling(($script:pomo.until - (Get-Date)).TotalMinutes)) min)" }
        'break' { 'Parar foco (em pausa)' }
        default { "Iniciar foco ($([int]$script:cfg.pomodoro_foco_min) min)" }
    }
})
$tray.ContextMenuStrip = $menu
$pet.ContextMenuStrip = $menu
$tray.add_MouseClick({ if ($_.Button -eq 'Left') { $script:islPinUntil = (Get-Date).AddSeconds(8); Refresh-Tray } })   # clique no contador: abre a ilha por 8 s

# ================= Atalho Ctrl+Alt+C =================
$hotkey = New-Object HotkeyWindow ([uint32](0x2 -bor 0x1 -bor 0x4000)), ([uint32]0x43)
if ($hotkey.Ok) { $hotkey.add_Pressed({ Come-And-Ask }) } else { Write-Log 'Atalho Ctrl+Alt+C já está em uso por outro programa' }

# ================= Relógio principal =================
$petTimer = New-Object System.Windows.Forms.Timer
$petTimer.Interval = 33
$petTimer.add_Tick({
    try {
        $script:tickCount++
        $tc = $script:tickCount
        if ($tc % 30 -eq 0) { Check-DND; Check-Reminders; Check-Pomodoro; Check-Events; Check-Health; Check-Morning; Check-Renew; Check-Checkup; Check-Follow; Check-Desk }
        if ($tc % 1800 -eq 0) { Check-DailyCheckup; Start-ClaudeWatch }   # (re)liga o vigia se ele tiver caído
        if ($tc % 10 -eq 0) { Check-Job; Check-Weather; Update-WeatherCache }
        if ($script:inputOpen -and $tc % 15 -eq 0) { $script:caretOn = -not $script:caretOn; Render-Input }
        try { Step-Island } catch { Write-Log "Ilha: $($_.Exception.Message) @ $($_.InvocationInfo.ScriptLineNumber)" }
        if ($script:dnd) { return }
        Pump-Bubbles
        if ($script:bubbleVisible -and -not $script:bubbleItem.sticky -and (Get-Date) -gt $script:bubbleUntil) { Hide-Bubble }
        if ($pet.Visible) { Step-Pet }
    } catch { Write-Log "Erro no relógio: $($_.Exception.Message) @ $($_.InvocationInfo.ScriptLineNumber)" }
})

$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = $RefreshMin * 60 * 1000
$timer.add_Tick({ Refresh-Tray; Set-AlwaysVisible })
$timer.Start()

$script:promoteTries = 0
$promoteTimer = New-Object System.Windows.Forms.Timer
$promoteTimer.Interval = 3000
$promoteTimer.add_Tick({ Set-AlwaysVisible; $script:promoteTries++; if ($script:promoteTries -ge 10) { $promoteTimer.Stop() } })
$promoteTimer.Start()

# Ao abrir: usa o valor guardado se for recente (evita excesso de consultas ao reiniciar)
$startCache = Get-Cache
if ($startCache -and ([DateTimeOffset]::Now - [DateTimeOffset]::Parse($startCache.savedAt)).TotalMinutes -lt 4) { Show-Usage $startCache.usage '' } else { Refresh-Tray }
Set-AlwaysVisible

# recado deixado antes de reiniciar (ex.: resultado de um ajuste)
if (Test-Path $PendingMsg) {
    $pm = [IO.File]::ReadAllText($PendingMsg, [Text.Encoding]::UTF8).Trim(); Remove-Item $PendingMsg -Force
    if ($pm) { Say $pm 'dance' 'success' -sticky -front }
}

Update-Skin
$pet.BackgroundImage = Get-PetFrame 'look' 0 -1
if ($IslandOnly) { Update-IslandAnchor } else { $pet.Show(); Move-Pet }
$petTimer.Start()
Start-ClaudeWatch

[System.Windows.Forms.Application]::add_ThreadException({ Write-Log "Erro na interface: $($_.Exception.Message)" })
try {
    [System.Windows.Forms.Application]::Run()
} catch {
    Write-Log "Encerrado por erro: $($_.Exception.Message)"
} finally {
    $tray.Visible = $false
    try { $script:mutex.ReleaseMutex() } catch { }
    Write-Log 'Encerrado'
}
