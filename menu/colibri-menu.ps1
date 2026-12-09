# Colibri Control - bang dieu khien cho colibri (chay qua Colibri.bat)
# Dung: Colibri.bat                 -> menu tuong tac
#       Colibri.bat -Action status  -> in trang thai roi thoat
#       Colibri.bat -Action dash    -> in bang so do mot lan roi thoat
#       Colibri.bat -Action start | stop | restart
#       Colibri.bat -Action threads -Value 12   -> dat so luong CPU (default: de colibri tu chon)
param([string]$Action = '', [string]$Value = '')

$ErrorActionPreference = 'Continue'

# ---------- tim thu muc colibri ----------
# Colibri.bat dat ngay trong thu muc colibri (canh thu muc c), hoac chi toi no bang bien
# moi truong COLIBRI_HOME, hoac de colibri trong thu muc con 'colibri' canh Colibri.bat.
$Here = Split-Path -Parent $PSScriptRoot
$Root = $null
foreach ($d in @($env:COLIBRI_HOME, $Here, (Join-Path $Here 'colibri'))) {
    if ($d -and (Test-Path -LiteralPath (Join-Path $d 'c\coli'))) { $Root = (Resolve-Path -LiteralPath $d).Path; break }
}
if (-not $Root) {
    Write-Host "Khong tim thay colibri (thu muc co c\coli)." -ForegroundColor Red
    Write-Host "Cach 1: chep Colibri.bat, colibri-agent.cmd va thu muc menu vao thu muc colibri (canh START-HERE.bat)."
    Write-Host "Cach 2: dat bien moi truong COLIBRI_HOME tro toi thu muc colibri."
    Write-Host "Chua co colibri: git clone https://github.com/JustVugg/colibri"
    exit 1
}
$Coli = Join-Path $Root 'c\coli'

# Du lieu: neu da co thu muc .colibri-data trong colibri (che do di dong) thi dung no, khong thi
# dung dung cho colibri tu luu (COLI_SETUP_HOME hoac %LOCALAPPDATA%\colibri), de thay cai dat
# da lam bang START-HERE.bat. Du lieu rieng cua menu nam trong $DataRoot.
$Portable = Join-Path $Root '.colibri-data'
if (Test-Path -LiteralPath $Portable) {
    $env:LOCALAPPDATA = $Portable
    $StateDir = if ($env:COLI_SETUP_HOME) { $env:COLI_SETUP_HOME } else { Join-Path $Portable 'colibri' }
    $DataRoot = $Portable
} else {
    $base = if ($env:LOCALAPPDATA) { $env:LOCALAPPDATA } else { Join-Path $env:USERPROFILE 'AppData\Local' }
    $StateDir = if ($env:COLI_SETUP_HOME) { $env:COLI_SETUP_HOME } else { Join-Path $base 'colibri' }
    $DataRoot = Join-Path $StateDir 'control'
}
$LogFile   = Join-Path $StateDir 'logs\serve.log'
$SetupFile = Join-Path $StateDir 'setup.json'
New-Item -ItemType Directory -Force $DataRoot | Out-Null
$env:PYTHONUTF8       = '1'
$env:PYTHONIOENCODING = 'utf-8'
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
$OutputEncoding = [Console]::OutputEncoding

# Bat mau ANSI cho cua so console cu
if (-not $env:WT_SESSION) {
    try {
        Add-Type -Namespace ColiNative -Name Con -MemberDefinition @'
[DllImport("kernel32.dll")] public static extern IntPtr GetStdHandle(int h);
[DllImport("kernel32.dll")] public static extern bool GetConsoleMode(IntPtr h, out uint m);
[DllImport("kernel32.dll")] public static extern bool SetConsoleMode(IntPtr h, uint m);
'@ -ErrorAction Stop
        $h = [ColiNative.Con]::GetStdHandle(-11); $m = [uint32]0
        if ([ColiNative.Con]::GetConsoleMode($h, [ref]$m)) { [void][ColiNative.Con]::SetConsoleMode($h, $m -bor 4) }
    } catch {}
}

# ---------- mau sac & ky tu ----------
$E = [char]27
$C = @{
    R    = "$E[0m";  B = "$E[1m"
    Acc  = "$E[38;2;215;119;87m"     # cam kieu Claude
    Dim  = "$E[38;2;135;135;135m"
    Txt  = "$E[38;2;225;225;225m"
    Ok   = "$E[38;2;78;186;101m"
    Bad  = "$E[38;2;235;100;110m"
    Warn = "$E[38;2;230;180;80m"
    Info = "$E[38;2;120;165;240m"
    Sel  = "$E[38;2;177;185;249m"
}
# Windows Terminal / VS Code ve duoc moi ky tu; console cu (font Consolas) thi khong: dung bo
# ky tu co trong font do. Ep bang bien CCTL_GLYPHS=fancy hoac ascii.
$Fancy = if ($env:CCTL_GLYPHS) { $env:CCTL_GLYPHS -eq 'fancy' } else { [bool]($env:WT_SESSION -or $env:TERM_PROGRAM) }
$G = if ($Fancy) {
    @{ Star = '✻'; Ok = '✓'; Bad = '✗'; Sel = '❯'; Sub = '⎿'; On = '●'; Half = '◐'; Off = '○'; TL = '╭'; TR = '╮'; BL = '╰'; BR = '╯' }
} else {
    @{ Star = '*'; Ok = '√'; Bad = 'x'; Sel = '►'; Sub = '└'; On = '●'; Half = '○'; Off = '○'; TL = '┌'; TR = '┐'; BL = '└'; BR = '┘' }
}
$Spin = if ($Fancy) { @('·','✢','✳','✶','✻','✽','✻','✶','✳','✢') } else { @('|','/','-','\') }
$W = 72

function VisLen([string]$s) { ($s -replace "\x1b\[[0-9;?]*[A-Za-z]", '').Length }
function Fit([string]$s, [int]$n) { if ($s.Length -le $n) { $s } else { $s.Substring(0, [math]::Max(0, $n - 1)) + '…' } }
function PadR([string]$s, [int]$n) { $p = $n - (VisLen $s); if ($p -gt 0) { $s + (' ' * $p) } else { $s } }
function Bar([double]$frac, [int]$n, [string]$col) {
    if ([double]::IsNaN($frac)) { $frac = 0 }
    $f = [int][math]::Round([math]::Max([double]0, [math]::Min([double]1, [double]$frac)) * $n)
    "$col" + ('█' * $f) + $C.Dim + ('░' * ($n - $f)) + $C.R
}
function Gb([double]$bytes) { '{0:N1} GB' -f ($bytes / 1GB) }
function Dur([TimeSpan]$t) { '{0:00}:{1:00}:{2:00}' -f [int][math]::Floor($t.TotalHours), $t.Minutes, $t.Seconds }

function Draw([string[]]$lines) {
    $sb = New-Object Text.StringBuilder
    [void]$sb.Append("$E[H")
    foreach ($l in $lines) { [void]$sb.Append($l).Append("$E[K`n") }
    [void]$sb.Append("$E[J")
    [Console]::Write($sb.ToString())
}
function CursorOn  { [Console]::Write("$E[?25h") }
function CursorOff { [Console]::Write("$E[?25l") }

# ---------- Python & coli ----------
$script:PyExe = $null; $script:PyArgs = @()
$probe = 'import sys; sys.exit(0 if sys.version_info >= (3, 10) else 1)'
if (Get-Command py -ErrorAction SilentlyContinue) {
    & py -3 -c $probe 2>$null; if ($LASTEXITCODE -eq 0) { $script:PyExe = 'py'; $script:PyArgs = @('-3') }
}
if (-not $script:PyExe -and (Get-Command python -ErrorAction SilentlyContinue)) {
    & python -c $probe 2>$null; if ($LASTEXITCODE -eq 0) { $script:PyExe = 'python' }
}
if (-not $script:PyExe) {
    foreach ($v in 314, 313, 312, 311, 310) {
        $p = Join-Path $env:USERPROFILE "AppData\Local\Programs\Python\Python$v\python.exe"
        if (Test-Path $p) { $script:PyExe = $p; break }
    }
}
if (-not $script:PyExe) {
    Write-Host "Khong tim thay Python 3.10+. Cai Python tu https://www.python.org/downloads/ roi chay lai." -ForegroundColor Red
    exit 1
}

function Invoke-Coli { & $script:PyExe @script:PyArgs $Coli @args }

# ---------- doc trang thai ----------
function Get-Setup {
    if (Test-Path $SetupFile) { try { return (Get-Content $SetupFile -Raw -Encoding UTF8 | ConvertFrom-Json) } catch {} }
    return $null
}

# API key nam trong setup.json (env.COLI_API_KEY); nap vao moi truong cho cac lenh coli
function Sync-ApiKey {
    $s = Get-Setup
    if ($s -and $s.env -and $s.env.COLI_API_KEY) { $env:COLI_API_KEY = $s.env.COLI_API_KEY }
    else { Remove-Item Env:COLI_API_KEY -ErrorAction SilentlyContinue }
}
function Auth-Headers { if ($env:COLI_API_KEY) { @{ Authorization = "Bearer $env:COLI_API_KEY" } } else { @{} } }
Sync-ApiKey

function Get-State {
    $st = [ordered]@{ State = 'stopped'; Pid = $null; Tps = $null; Last = $null; Urls = $null; ModelDir = $null; Backend = $null }
    $raw = (Invoke-Coli status --json 2>$null) -join "`n"
    $s = $null
    try { $s = $raw | ConvertFrom-Json } catch {}
    if ($s -and $s.server) {
        $sv = $s.server
        $st.Pid = $sv.pid; $st.Tps = $sv.tokens_per_second; $st.Last = $sv.last_turn; $st.Urls = $sv.urls
        $st.ModelDir = $sv.model_dir; $st.Backend = $sv.backend
        $alive = $false
        if ($sv.pid) { $alive = [bool](Get-Process -Id $sv.pid -ErrorAction SilentlyContinue) }
        if ($alive) { $st.State = if ($sv.state) { [string]$sv.state } else { 'ready' } }
    }
    if (-not $st.Urls -and $s -and $s.setup) { $st.Urls = $s.setup.urls }
    return $st
}

function Get-Urls($st) {
    $u = $st.Urls
    $web = if ($u -and $u.browser) { $u.browser } else { 'http://127.0.0.1:8790/' }
    $api = if ($u -and $u.openai_base_url) { $u.openai_base_url } else { 'http://127.0.0.1:8000/v1' }
    return @{ Web = $web; Api = $api }
}

function StatusLine($st) {
    $urls = Get-Urls $st
    switch ($st.State) {
        'ready' {
            $t = if ($st.Tps) { " $($C.Dim)·$($C.R) $($st.Tps) tok/s" } else { '' }
            return "$($C.Ok)$($G.On)$($C.R) $($C.B)Đang chạy$($C.R) $($C.Dim)· PID $($st.Pid)$($C.R)$t $($C.Dim)·$($C.R) $($C.Info)$($urls.Web)$($C.R)"
        }
        'loading' { return "$($C.Warn)$($G.Half)$($C.R) $($C.B)Đang nạp model$($C.R) $($C.Dim)· PID $($st.Pid)$($C.R)" }
        'stopped' { return "$($C.Dim)$($G.Off)$($C.R) $($C.B)Đã tắt$($C.R) $($C.Dim)· chọn 1 để bật$($C.R)" }
        default   { return "$($C.Warn)$($G.Half)$($C.R) $($C.B)$($st.State)$($C.R) $($C.Dim)· PID $($st.Pid)$($C.R)" }
    }
}

function Header {
    $setup = Get-Setup
    $model = '(chưa cài)'; $engine = ''; $ver = ''
    if ($setup) {
        if ($setup.model_dir) { $model = Split-Path -Leaf $setup.model_dir }
        $envs = $setup.env
        $dev = if ($envs -and $envs.COLI_VULKAN -eq '0') { 'CPU (GPU tắt)' } else { (@($setup.backend, $setup.gpu) | Where-Object { $_ }) -join ' · ' }
        $thr = if ($envs -and $envs.OMP_NUM_THREADS) { "$($envs.OMP_NUM_THREADS) luồng" } else { 'luồng tự chọn' }
        $ramTxt = if ($envs -and $envs.RAM_GB) { "RAM $($envs.RAM_GB) GB" } else { 'RAM tự động' }
        $engine = (@($setup.family, $dev, $thr, $ramTxt) | Where-Object { $_ }) -join ' · '
        if ($setup.engine_source) { $ver = ($setup.engine_source -replace '^release\s*', '') }
    }
    $inner = $W - 2
    $top = "$($C.Acc)$($G.TL)$('─' * $inner)$($G.TR)$($C.R)"
    $bot = "$($C.Acc)$($G.BL)$('─' * $inner)$($G.BR)$($C.R)"
    function L([string]$s) { "$($C.Acc)│$($C.R) $(PadR $s ($inner - 2)) $($C.Acc)│$($C.R)" }
    $title = "$($C.Acc)$($G.Star)$($C.R) $($C.B)Colibri Control$($C.R)"
    $titleLine = (PadR $title ($inner - 2 - $ver.Length)) + "$($C.Dim)$ver$($C.R)"
    @(
        $top
        (L $titleLine)
        (L '')
        (L "  $($C.Dim)Model  $($C.R)  $(Fit $model ($inner - 14))")
        (L "  $($C.Dim)Engine $($C.R)  $(Fit $engine ($inner - 14))")
        (L "  $($C.Dim)Thư mục$($C.R)  $(Fit $Root ($inner - 14))")
        $bot
    )
}

# ---------- cac chuc nang ----------
function Say([string]$kind, [string]$msg) {
    $icon = switch ($kind) { 'ok' { "$($C.Ok)$($G.Ok)$($C.R)" } 'bad' { "$($C.Bad)$($G.Bad)$($C.R)" } 'warn' { "$($C.Warn)!$($C.R)" } default { "$($C.Dim)·$($C.R)" } }
    Write-Host "    $($C.Dim)$($G.Sub)$($C.R)  $icon $msg"
}
function ActionTitle([string]$t) { Write-Host ""; Write-Host "  $($C.Acc)$($G.On)$($C.R) $($C.B)$t$($C.R)" }

function Wait-Ready($sw) {
    if (-not $sw) { $sw = [Diagnostics.Stopwatch]::StartNew() }
    $i = 0
    CursorOff
    while ($sw.Elapsed.TotalSeconds -lt 900) {
        $st = Get-State
        if ($st.State -eq 'ready') {
            [Console]::Write("`r$E[K")
            $urls = Get-Urls $st
            Say ok "Sẵn sàng sau $([int]$sw.Elapsed.TotalSeconds)s · chat: $($C.Info)$($urls.Web)$($C.R)"
            return $true
        }
        if ($st.State -eq 'stopped' -and $sw.Elapsed.TotalSeconds -gt 10) {
            [Console]::Write("`r$E[K")
            Say bad "Server dừng trong lúc nạp. Mấy dòng log cuối:"
            if (Test-Path $LogFile) { Get-Content $LogFile -Tail 8 -Encoding UTF8 | ForEach-Object { Write-Host "       $($C.Dim)$_$($C.R)" } }
            return $false
        }
        for ($k = 0; $k -lt 5; $k++) {
            $g = $Spin[$i % $Spin.Count]; $i++
            [Console]::Write("`r    $($C.Acc)$g$($C.R) $($C.Acc)Đang nạp model…$($C.R) $($C.Dim)($([int]$sw.Elapsed.TotalSeconds)s · esc để thôi chờ, server vẫn tiếp tục nạp)$($C.R)$E[K")
            if (-not [Console]::IsInputRedirected -and [Console]::KeyAvailable) {
                $key = [Console]::ReadKey($true)
                if ($key.Key -eq 'Escape') { [Console]::Write("`r$E[K"); Say warn 'Thôi chờ. Server vẫn đang nạp ở nền.'; return $false }
            }
            Start-Sleep -Milliseconds 120
        }
    }
    [Console]::Write("`r$E[K"); Say warn 'Quá 15 phút vẫn chưa xong, xem log để biết thêm.'
    return $false
}

function Do-Start {
    ActionTitle 'Bật colibri'
    if (-not (Test-Path -LiteralPath $SetupFile)) {
        Say warn "Máy này chưa cài colibri. Chạy $($C.B)START-HERE.bat$($C.R) trong $Root một lần (nó tự tải engine và model), rồi mở lại Colibri.bat."
        return
    }
    $st = Get-State
    if ($st.State -eq 'ready') { Say ok "Colibri đang chạy rồi · $($C.Info)$((Get-Urls $st).Web)$($C.R)"; return }
    if ($st.State -ne 'stopped') { Say info 'Server đang nạp, chờ nó xong…'; [void](Wait-Ready); return }
    $sw = [Diagnostics.Stopwatch]::StartNew()
    [Console]::Write("    $($C.Acc)$($G.Star)$($C.R) $($C.Acc)Đang khởi động và nạp model…$($C.R) $($C.Dim)(có thể mất vài chục giây)$($C.R)")
    $out = (Invoke-Coli start --json --no-browser 2>$null) -join "`n"
    [Console]::Write("`r$E[K")
    $j = $null; try { $j = $out | ConvertFrom-Json } catch {}
    if (-not $j -and (Test-Path $LogFile) -and ((Get-Content $LogFile -Tail 3 -Encoding UTF8) -join ' ') -match 'RAM budget cannot hold') {
        # Che do tu dong de danh qua it RAM: thu lai voi ngan sach dat tay
        $freeGb = (Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory / 1MB
        $ram = [int][math]::Floor([math]::Min(16, $freeGb - 2))
        if ($ram -ge 9) {
            Say warn "Chế độ tự động để dành quá ít RAM, thử lại với ngân sách $ram GB…"
            $orig = [IO.File]::ReadAllText($SetupFile)
            try {
                $cfg = $orig | ConvertFrom-Json
                $cfg.args = @($cfg.args | Where-Object { $_ }) + @('--ram', "$ram")
                [IO.File]::WriteAllText($SetupFile, ($cfg | ConvertTo-Json -Depth 20), (New-Object Text.UTF8Encoding $false))
                [Console]::Write("    $($C.Acc)$($G.Star)$($C.R) $($C.Acc)Đang nạp model…$($C.R)")
                $out = (Invoke-Coli start --json --no-browser 2>$null) -join "`n"
                [Console]::Write("`r$E[K")
                try { $j = $out | ConvertFrom-Json } catch {}
            } finally {
                [IO.File]::WriteAllText($SetupFile, $orig, (New-Object Text.UTF8Encoding $false))
            }
        }
    }
    if (-not $j) {
        Say bad 'Không khởi động được. Mấy dòng log cuối:'
        $tail = @()
        if (Test-Path $LogFile) { $tail = Get-Content $LogFile -Tail 40 -Encoding UTF8 }
        $tail = @($tail | Where-Object { $_ -and $_ -notmatch '^\[(ui|api)\]' }) | Select-Object -Last 6
        foreach ($t in $tail) {
            $col = if ($t -match '(?i)invalid|error|fail|cannot') { $C.Bad } else { $C.Dim }
            Write-Host "       $col$t$($C.R)"
        }
        $last = ($tail | Select-Object -Last 1)
        if ($last -match '(?i)RAM budget|memory') {
            $os = Get-CimInstance Win32_OperatingSystem
            Say warn ("Thiếu RAM trống (hiện còn {0:N1} GB). Đóng bớt chương trình (LM Studio, llama-server, trình duyệt nhiều tab…) rồi bật lại." -f ($os.FreePhysicalMemory / 1MB))
        }
        return
    }
    Say info "Đã khởi động server (PID $($j.pid)), backend $($j.backend)"
    [void](Wait-Ready $sw)
}

function Do-Stop {
    ActionTitle 'Tắt colibri'
    $st = Get-State
    if ($st.State -eq 'stopped') { Say info 'Colibri đang tắt sẵn.'; return }
    $eng = Get-EngineProc $st.Pid
    $out = Invoke-Coli stop 2>&1
    # cho engine cu thoat han de RAM duoc tra lai
    for ($k = 0; $k -lt 40; $k++) {
        $alive = ($st.Pid -and (Get-Process -Id $st.Pid -ErrorAction SilentlyContinue)) -or ($eng -and (Get-Process -Id $eng.Id -ErrorAction SilentlyContinue))
        if (-not $alive) { break }
        Start-Sleep -Milliseconds 250
    }
    Start-Sleep -Milliseconds 800
    $st = Get-State
    if ($st.State -eq 'stopped') { Say ok 'Đã tắt, RAM đã được giải phóng.' }
    else {
        Say bad 'Chưa tắt được:'
        $out | Select-Object -Last 6 | ForEach-Object { Write-Host "       $($C.Dim)$_$($C.R)" }
    }
}

function Do-Web {
    ActionTitle 'Mở chat trên trình duyệt'
    $st = Get-State
    if ($st.State -eq 'stopped') {
        Say warn 'Colibri đang tắt, bật lên trước…'
        Do-Start
        $st = Get-State
        if ($st.State -ne 'ready') { return }
    }
    $u = (Get-Urls $st).Web
    Start-Process $u
    Say ok "Đã mở $($C.Info)$u$($C.R)"
}

function Do-Tui {
    $st = Get-State
    if ($st.State -ne 'ready') {
        ActionTitle 'Chat trong terminal'
        if ($st.State -eq 'stopped') { Say warn 'Colibri đang tắt, bật lên trước…'; Do-Start }
        else { [void](Wait-Ready) }
        $st = Get-State
        if ($st.State -ne 'ready') { return $true }
    }
    CursorOn; Clear-Host
    Write-Host "$($C.Dim)Chat trong terminal · thoát giao diện chat để quay lại menu (thường là Ctrl+C hoặc /exit)$($C.R)"
    Invoke-Coli tui
    return $false
}

# --- bang so do ---
$script:CpuPrev = $null
function Get-EngineProc($serverPid) {
    if (-not $serverPid) { return $null }
    $kids = Get-CimInstance Win32_Process -Filter "ParentProcessId=$serverPid" -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -notmatch '^(python|py|conhost|cmd)' }
    if ($kids) { return Get-Process -Id ($kids | Select-Object -First 1).ProcessId -ErrorAction SilentlyContinue }
    return $null
}

# Doc trang thai nhanh (~vai chuc ms): file PID + /health + /profile, khong khoi dong Python
$script:EngCache = @{ Server = $null; Id = $null }
function Get-EngineProcCached($serverPid) {
    if (-not $serverPid) { return $null }
    if ($script:EngCache.Server -eq $serverPid -and $script:EngCache.Id) {
        $p = Get-Process -Id $script:EngCache.Id -ErrorAction SilentlyContinue
        if ($p) { return $p }
    }
    $p = Get-EngineProc $serverPid
    $script:EngCache = @{ Server = $serverPid; Id = $(if ($p) { $p.Id } else { $null }) }
    return $p
}

function Get-FastState {
    $setup = Get-Setup
    $port = if ($setup -and $setup.port) { [int]$setup.port } else { 8000 }
    $st = [ordered]@{ State = 'stopped'; Pid = $null; Tps = $null; Last = $null; Urls = $null; ModelDir = $null; Health = $null; Turns = 0 }
    if ($setup) { $st.Urls = $setup.urls; $st.ModelDir = $setup.model_dir }
    $pf = Join-Path ([IO.Path]::GetTempPath()) "coli-serve-$port.pid"
    $srvPid = $null
    if (Test-Path $pf) { try { $srvPid = [int](([IO.File]::ReadAllText($pf).Trim() -split '\s+')[0]) } catch {} }
    if (-not $srvPid -or -not (Get-Process -Id $srvPid -ErrorAction SilentlyContinue)) { return $st }
    $st.Pid = $srvPid; $st.State = 'loading'
    $base = "http://127.0.0.1:$port"
    $hdr = Auth-Headers
    try { $st.Health = Invoke-RestMethod -Uri "$base/health" -Headers $hdr -TimeoutSec 1 } catch {}
    if ($st.Health -and $st.Health.status -eq 'ok') {
        $st.State = 'ready'
        try {
            $prof = Invoke-RestMethod -Uri "$base/profile" -Headers $hdr -TimeoutSec 1
            $turns = @($prof.turns)
            $st.Turns = $turns.Count
            if ($turns.Count -gt 0) {
                $lt = $turns[-1]; $st.Last = $lt
                if ($lt.wall_s -gt 0 -and $lt.completion_tokens) { $st.Tps = [math]::Round($lt.completion_tokens / $lt.wall_s, 2) }
            }
        } catch {}
    }
    return $st
}

# RAM may: goi API Windows truc tiep (nhanh hon CIM ~200 ms)
try {
    Add-Type -Namespace ColiNative -Name Mem -ErrorAction Stop -MemberDefinition @'
[StructLayout(LayoutKind.Sequential)] public struct MEMSTAT { public uint len; public uint load; public ulong total; public ulong avail; public ulong tp; public ulong ap; public ulong tv; public ulong av; public ulong ae; }
[DllImport("kernel32.dll")] public static extern bool GlobalMemoryStatusEx(ref MEMSTAT m);
public static ulong[] Get() { MEMSTAT m = new MEMSTAT(); m.len = (uint)System.Runtime.InteropServices.Marshal.SizeOf(typeof(MEMSTAT)); GlobalMemoryStatusEx(ref m); return new ulong[] { m.total, m.avail }; }
'@
} catch {}
function Get-SysRam {
    try { $m = [ColiNative.Mem]::Get(); return @([double]$m[0], [double]$m[1]) } catch {}
    $os = Get-CimInstance Win32_OperatingSystem
    return @(([double]$os.TotalVisibleMemorySize * 1KB), ([double]$os.FreePhysicalMemory * 1KB))
}

function Build-Dashboard {
    $st = Get-FastState
    $urls = Get-Urls $st
    $L = New-Object Collections.Generic.List[string]
    $now = Get-Date -Format 'HH:mm:ss.f'
    $L.Add((PadR " $($C.Acc)$($G.Star)$($C.R) $($C.B)Bảng số đo$($C.R)" ($W - 20)) + "$($C.Dim)cập nhật $now$($C.R)")
    $L.Add("$($C.Acc)$('─' * $W)$($C.R)")

    $L.Add(" $($C.B)MÁY CHỦ$($C.R)")
    $L.Add("   $(PadR "$($C.Dim)Trạng thái$($C.R)" 14) $(StatusLine $st)")
    $srv = $null
    if ($st.Pid) { $srv = Get-Process -Id $st.Pid -ErrorAction SilentlyContinue }
    if ($srv) {
        $up = (Get-Date) - $srv.StartTime
        $L.Add("   $(PadR "$($C.Dim)Thời gian chạy$($C.R)" 14) $(Dur $up)")
    }
    $L.Add("   $(PadR "$($C.Dim)Chat web$($C.R)" 14) $($C.Info)$($urls.Web)$($C.R)")
    $L.Add("   $(PadR "$($C.Dim)API OpenAI$($C.R)" 14) $($C.Info)$($urls.Api)$($C.R)")
    $L.Add('')

    $L.Add(" $($C.B)TÀI NGUYÊN$($C.R)")
    $ram = Get-SysRam
    $totB = $ram[0]; $freeB = $ram[1]; $usedB = $totB - $freeB
    $eng = Get-EngineProcCached $st.Pid
    if ($eng) {
        $ws = [double]$eng.WorkingSet64
        $L.Add("   $(PadR "$($C.Dim)RAM engine$($C.R)" 14) $(PadR (Gb $ws) 10) $(Bar ($ws / $totB) 26 $C.Acc) $($C.Dim)$([int](100 * $ws / $totB))% RAM máy$($C.R)")
        $cores = [Environment]::ProcessorCount
        $nowT = Get-Date; $cpuT = $eng.TotalProcessorTime.TotalSeconds
        $pct = $null
        if ($script:CpuPrev -and $script:CpuPrev.Id -eq $eng.Id) {
            $dt = ($nowT - $script:CpuPrev.T).TotalSeconds
            if ($dt -gt 0) { $pct = 100 * ($cpuT - $script:CpuPrev.Cpu) / ($dt * $cores) }
        }
        $script:CpuPrev = @{ Id = $eng.Id; T = $nowT; Cpu = $cpuT }
        $pctTxt = if ($null -ne $pct) { '{0:N0}%' -f $pct } else { '…' }
        $pctF = if ($null -ne $pct) { $pct / 100 } else { 0 }
        $L.Add("   $(PadR "$($C.Dim)CPU engine$($C.R)" 14) $(PadR $pctTxt 10) $(Bar $pctF 26 $C.Info) $($C.Dim)$cores luồng$($C.R)")
    } else {
        $L.Add("   $(PadR "$($C.Dim)Engine$($C.R)" 14) $($C.Dim)không chạy$($C.R)")
    }
    $ramCol = if ($freeB / $totB -lt 0.15) { $C.Bad } elseif ($freeB / $totB -lt 0.3) { $C.Warn } else { $C.Ok }
    $L.Add("   $(PadR "$($C.Dim)RAM máy$($C.R)" 14) $(PadR ('{0:N1}/{1:N0} GB' -f ($usedB / 1GB), ($totB / 1GB)) 10) $(Bar ($usedB / $totB) 26 $ramCol) $($C.Dim)còn trống $(Gb $freeB)$($C.R)")
    $md = $st.ModelDir
    if ($script:GgufFor -ne $md) {
        $script:GgufFor = $md; $script:Gguf = $null
        if ($md -and (Test-Path (Join-Path $md 'gguf.json'))) { try { $script:Gguf = Get-Content (Join-Path $md 'gguf.json') -Raw -Encoding UTF8 | ConvertFrom-Json } catch {} }
    }
    $gguf = $script:Gguf
    $diskPath = if ($gguf -and $gguf.gguf) { $gguf.gguf } elseif ($md) { $md } else { $Root }
    try {
        $drv = New-Object IO.DriveInfo ($diskPath.Substring(0, 1))
        $sizeTxt = if ($gguf -and $gguf.size) { " $($C.Dim)· model $(Gb $gguf.size)$($C.R)" } else { '' }
        $L.Add("   $(PadR "$($C.Dim)Ổ đĩa model$($C.R)" 14) $(Gb $drv.AvailableFreeSpace) trống trên $($drv.Name.Substring(0, 2))$sizeTxt")
    } catch {}
    $L.Add('')

    $L.Add(" $($C.B)LẦN TRẢ LỜI GẦN NHẤT$($C.R)")
    $lt = $st.Last
    if ($lt -and $lt.wall_s) {
        $wall = [double]$lt.wall_s
        $tps = if ($st.Tps) { $st.Tps } elseif ($wall -gt 0) { [math]::Round($lt.completion_tokens / $wall, 2) } else { 0 }
        $L.Add("   $(PadR "$($C.Dim)Tốc độ$($C.R)" 14) $($C.B)$tps tok/s$($C.R)")
        $L.Add("   $(PadR "$($C.Dim)Token$($C.R)" 14) $($lt.prompt_tokens) vào $($C.Dim)·$($C.R) $($lt.completion_tokens) ra $($C.Dim)·$($C.R) $('{0:N1}' -f $wall) s")
        $parts = @(
            @('Đọc expert từ đĩa', $lt.expert_disk_s, $C.Warn),
            @('Tính expert',       $lt.expert_matmul_s, $C.Acc),
            @('Attention',         $lt.attention_s, $C.Info),
            @('LM head',           $lt.lm_head_s, $C.Sel)
        )
        $first = $true
        foreach ($p in $parts) {
            if ($null -eq $p[1]) { continue }
            $v = [double]$p[1]
            $lab = if ($first) { "$($C.Dim)Thời gian$($C.R)" } else { '' }
            $first = $false
            $L.Add("   $(PadR $lab 14) $(PadR $p[0] 18) $(PadR ('{0,5:N1}s' -f $v) 7) $(Bar ($v / $wall) 20 $p[2]) $($C.Dim)$([int](100 * $v / $wall))%$($C.R)")
        }
    } else {
        $L.Add("   $($C.Dim)Chưa có câu trả lời nào kể từ lần bật này.$($C.R)")
    }
    $L.Add('')

    $L.Add(" $($C.B)HÀNG ĐỢI$($C.R)")
    $health = $st.Health
    if ($health -and $health.scheduler) {
        $h = $health.scheduler
        $L.Add("   Đang xử lý $($C.B)$($h.active)$($C.R) $($C.Dim)·$($C.R) chờ $($C.B)$($h.queued)$($C.R) $($C.Dim)·$($C.R) xong $($C.Ok)$($h.completed)$($C.R) $($C.Dim)·$($C.R) lỗi $(if ($h.failed) { $C.Bad } else { '' })$($h.failed)$($C.R) $($C.Dim)·$($C.R) ngữ cảnh $('{0:N0}' -f $health.context_tokens) token")
    } else {
        $L.Add("   $($C.Dim)Không có (server không chạy)$($C.R)")
    }
    $L.Add("$($C.Acc)$('─' * $W)$($C.R)")
    return $L.ToArray()
}

function Live([scriptblock]$builder, [string]$footer, [int]$everyMs) {
    CursorOff; Clear-Host
    while ($true) {
        # nhip co dinh: tinh tu luc bat dau dung khung, khong cong don thoi gian dung
        $until = (Get-Date).AddMilliseconds($everyMs)
        $lines = @(& $builder) + @('', "  $($C.Dim)$footer$($C.R)")
        Draw $lines
        do {
            if ([Console]::KeyAvailable) { [void][Console]::ReadKey($true); return }
            Start-Sleep -Milliseconds 40
        } while ((Get-Date) -lt $until)
    }
}

function Build-Logs {
    $n = [math]::Max(8, [Console]::WindowHeight - 6)
    $L = New-Object Collections.Generic.List[string]
    $L.Add((PadR " $($C.Acc)$($G.Star)$($C.R) $($C.B)Log server$($C.R)" ($W - 18)) + "$($C.Dim)cập nhật $(Get-Date -Format 'HH:mm:ss')$($C.R)")
    $L.Add("$($C.Acc)$('─' * $W)$($C.R)")
    if (-not (Test-Path $LogFile)) { $L.Add("  $($C.Dim)Chưa có log.$($C.R)"); return $L.ToArray() }
    $max = [Console]::WindowWidth - 3
    foreach ($line in (Get-Content $LogFile -Tail $n -Encoding UTF8)) {
        $t = Fit $line $max
        $col = if ($t -match '(?i)error|fail|traceback|exception') { $C.Bad }
               elseif ($t -match '(?i)warn') { $C.Warn }
               elseif ($t -match '^\[api\]') { $C.Dim }
               elseif ($t -match 'tok/s|turn') { $C.Info }
               else { $C.Txt }
        $L.Add(" $col$t$($C.R)")
    }
    return $L.ToArray()
}

function Do-Doctor {
    ActionTitle 'Kiểm tra máy (coli doctor)'
    Write-Host ''
    $setup = Get-Setup
    if ($setup -and $setup.model_dir) { Invoke-Coli doctor --model $setup.model_dir } else { Invoke-Coli doctor }
}

# ---------- che do khong tuong tac ----------
switch ($Action) {
    'status'  { Write-Host (StatusLine (Get-State)); exit 0 }
    'dash'    { (Build-Dashboard) | ForEach-Object { Write-Host $_ }; exit 0 }
    'dashbench' {
        [void](Build-Dashboard)   # lan dau: nap cache
        $ms = @(1..10 | ForEach-Object { (Measure-Command { [void](Build-Dashboard) }).TotalMilliseconds })
        $cpu0 = (Get-Process -Id $PID).TotalProcessorTime.TotalMilliseconds
        $sw = [Diagnostics.Stopwatch]::StartNew(); 1..10 | ForEach-Object { [void](Build-Dashboard) }
        $cpu = (Get-Process -Id $PID).TotalProcessorTime.TotalMilliseconds - $cpu0
        Write-Host ("moi lan dung bang: tb {0:N0} ms, max {1:N0} ms; CPU {2:N0} ms/lan" -f ($ms | Measure-Object -Average).Average, ($ms | Measure-Object -Maximum).Maximum, ($cpu / 10))
        exit 0
    }
    'start'   { Do-Start; exit 0 }
    'stop'    { Do-Stop; exit 0 }
    'restart' { Do-Stop; Do-Start; exit 0 }
}

# ---------- tat colibri khi dong cua so ----------
# Bam X (hoac Windows dang xuat/tat may) -> ghi file yeu cau dung giong `coli stop`,
# server tu tat gon trong ~0.5 s. Chi khi "Armed" (chon "Thoat, de chay nen" se tat).
$setupNow = Get-Setup
$script:Port = if ($setupNow -and $setupNow.port) { [int]$setupNow.port } else { 8000 }
try {
    Add-Type -ErrorAction Stop -TypeDefinition @'
using System;
using System.IO;
using System.Diagnostics;
using System.Threading;
using System.Runtime.InteropServices;
namespace ColiNative {
    public static class CloseGuard {
        public delegate bool HandlerRoutine(uint ctrlType);
        [DllImport("kernel32.dll")] static extern bool SetConsoleCtrlHandler(HandlerRoutine h, bool add);
        static HandlerRoutine handler;
        public static volatile bool Armed = false;
        public static string PidFile, StopFile, Marker;
        public static void Install(string pidFile, string stopFile, string marker) {
            PidFile = pidFile; StopFile = stopFile; Marker = marker;
            if (handler == null) { handler = new HandlerRoutine(OnCtrl); SetConsoleCtrlHandler(handler, true); }
        }
        // 2 = dong cua so, 5 = dang xuat, 6 = tat may. Ctrl+C (0) do menu tu xu ly.
        static bool OnCtrl(uint t) {
            if (t == 2 || t == 5 || t == 6) StopServer();
            return false;
        }
        public static bool Simulate(uint t) { return OnCtrl(t); }
        public static void StopServer() {
            if (!Armed) return;
            try {
                int pid = 0;
                if (File.Exists(PidFile)) {
                    string[] parts = File.ReadAllText(PidFile).Trim().Split((char[])null, StringSplitOptions.RemoveEmptyEntries);
                    if (parts.Length > 0) int.TryParse(parts[0], out pid);
                }
                bool alive = false;
                if (pid > 0) { try { alive = !Process.GetProcessById(pid).HasExited; } catch { alive = false; } }
                if (!alive) return;
                File.WriteAllText(StopFile, Process.GetCurrentProcess().Id + "\n");
                // cho server nhan yeu cau (file bien mat); Windows chi cho vai giay
                for (int i = 0; i < 30 && File.Exists(StopFile); i++) Thread.Sleep(100);
                if (File.Exists(StopFile)) { try { File.Delete(StopFile); } catch { } }
                else if (Marker != null) { try { File.WriteAllText(Marker, DateTime.Now.ToString("o")); } catch { } }
            } catch { }
        }
    }
}
'@
} catch {}
$tmp = [IO.Path]::GetTempPath()
$script:GuardMarker = Join-Path $StateDir 'logs\closed-by-window.txt'
try { [ColiNative.CloseGuard]::Install((Join-Path $tmp "coli-serve-$($script:Port).pid"), (Join-Path $tmp "coli-serve-$($script:Port).stop"), $script:GuardMarker) } catch {}
function Set-Guard([bool]$on) { try { [ColiNative.CloseGuard]::Armed = $on } catch {} }

if ($Action -eq 'closetest') {
    # Thu co che dong cua so ma khong can dong that
    Set-Guard $true
    [void][ColiNative.CloseGuard]::Simulate(2)
    Start-Sleep -Seconds 3
    Write-Host (StatusLine (Get-FastState))
    exit 0
}

# ---------- menu chinh ----------
$Items = @(
    @{ K = 'start';   N = '1'; T = 'Bật colibri';              D = 'khởi động server và giao diện chat' },
    @{ K = 'stop';    N = '2'; T = 'Tắt colibri';              D = 'dừng server, giải phóng RAM' },
    @{ K = 'restart'; N = '3'; T = 'Khởi động lại';            D = 'tắt rồi bật lại' },
    @{ K = 'web';     N = '4'; T = 'Mở chat trên trình duyệt'; D = 'mở trang chat của colibri' },
    @{ K = 'tui';     N = '5'; T = 'Chat trong terminal';      D = 'giao diện chat ngay trong cửa sổ này' },
    @{ K = 'dash';    N = '6'; T = 'Bảng số đo';               D = 'RAM, CPU, tốc độ, hàng đợi · tự cập nhật' },
    @{ K = 'logs';    N = '7'; T = 'Xem log';                  D = 'nhật ký server · tự cập nhật' },
    @{ K = 'doctor';  N = '8'; T = 'Kiểm tra máy';             D = 'coli doctor: chẩn đoán cấu hình' },
    @{ K = 'conn';    N = 'k'; T = 'Kết nối & API key';        D = 'địa chỉ API, key, agent (Codex, Antigravity)' },
    @{ K = 'threads'; N = 't'; T = 'Số luồng CPU';             D = 'chọn số nhân colibri dùng để tính' },
    @{ K = 'models';  N = 'm'; T = 'Chọn model';               D = 'model GGUF đã tải (LM Studio, colibri-models…)' },
    @{ K = 'ram';     N = 'g'; T = 'RAM cho colibri';          D = 'tự động theo RAM trống, hoặc cố định số GB' },
    @{ K = 'quit';    N = '9'; T = 'Thoát';                    D = 'hỏi có tắt colibri không' },
    @{ K = 'bg';      N = '0'; T = 'Thoát, để chạy nền';       D = 'đóng menu, colibri vẫn chạy cho trình duyệt/API' }
)

function Render-Menu([int]$sel, $st) {
    $lines = New-Object Collections.Generic.List[string]
    foreach ($h in (Header)) { $lines.Add($h) }
    $lines.Add('')
    $lines.Add("  $(StatusLine $st)")
    $lines.Add('')
    for ($i = 0; $i -lt $Items.Count; $i++) {
        $it = $Items[$i]
        if ($i -eq $sel) {
            $lines.Add("  $($C.Sel)$($G.Sel) $($it.N)  $(PadR $it.T 26)$($C.R)$($C.Dim)$($it.D)$($C.R)")
        } else {
            $lines.Add("    $($C.Dim)$($it.N)$($C.R)  $($C.Txt)$(PadR $it.T 26)$($C.R)$($C.Dim)$($it.D)$($C.R)")
        }
    }
    $lines.Add('')
    $lines.Add("  $($C.Dim)↑↓ chọn · enter chạy · 0-9, k, t, m, g phím tắt · r làm mới · esc thoát$($C.R)")
    $lines.Add("  $($C.Dim)đóng cửa sổ (X) cũng tắt colibri$($C.R)")
    Draw $lines.ToArray()
}

# Chon mot trong vai lua chon kieu Claude Code; tra ve chi so, -1 neu Esc
function Choose([string]$question, [string[]]$options) {
    Write-Host "    $($C.Dim)$($G.Sub)$($C.R)  $question"
    $top = [Console]::CursorTop
    $sel = 0
    while ($true) {
        [Console]::SetCursorPosition(0, $top)
        for ($i = 0; $i -lt $options.Count; $i++) {
            if ($i -eq $sel) { [Console]::Write("       $($C.Sel)$($G.Sel) $($i + 1). $($options[$i])$($C.R)$E[K`n") }
            else { [Console]::Write("         $($C.Dim)$($i + 1).$($C.R) $($options[$i])$E[K`n") }
        }
        [Console]::Write("       $($C.Dim)↑↓ chọn · enter xác nhận · esc quay lại$($C.R)$E[K`n")
        $k = [Console]::ReadKey($true)
        switch ($k.Key) {
            'UpArrow'   { $sel = ($sel - 1 + $options.Count) % $options.Count }
            'DownArrow' { $sel = ($sel + 1) % $options.Count }
            'Enter'     { return $sel }
            'Escape'    { return -1 }
            default {
                if ($k.KeyChar -match '^[1-9]$' -and [int]"$($k.KeyChar)" -le $options.Count) { return [int]"$($k.KeyChar)" - 1 }
                if ($k.KeyChar -eq [char]3) { return -1 }
            }
        }
    }
}

# Tra ve 'stop' | 'bg' | 'back'
function Ask-Quit {
    $st = Get-FastState
    if ($st.State -eq 'stopped') { return 'stop' }
    Clear-Host
    foreach ($h in (Header)) { Write-Host $h }
    ActionTitle 'Thoát'
    $ramTxt = ''
    $eng = Get-EngineProcCached $st.Pid
    if ($eng) { $ramTxt = " (đang giữ $(Gb $eng.WorkingSet64) RAM)" }
    $c = Choose "Colibri đang chạy$ramTxt. Tắt luôn?" @('Có, tắt colibri rồi thoát', 'Không, để chạy nền', 'Quay lại menu')
    switch ($c) { 0 { 'stop' } 1 { 'bg' } default { 'back' } }
}

# ---------- ket noi & API key ----------
$AgentCmd   = Join-Path $Here 'colibri-agent.cmd'   # canh Colibri.bat, co the ngoai thu muc colibri
$AgentSess  = Join-Path $DataRoot 'agent-sessions'
$CodexCfg   = Join-Path $env:USERPROFILE '.codex\config.toml'
$AntiCfg    = Join-Path $env:USERPROFILE '.gemini\antigravity\mcp_config.json'

function Mask([string]$k) { if (-not $k) { return '(chưa đặt)' }; if ($k.Length -le 14) { return $k }; $k.Substring(0, 9) + '…' + $k.Substring($k.Length - 4) }

function New-ApiKey {
    $bytes = New-Object byte[] 24
    [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
    $key = 'coli-' + ([Convert]::ToBase64String($bytes).TrimEnd('=').Replace('+', '-').Replace('/', '_'))
    $raw = [IO.File]::ReadAllText($SetupFile)
    if ($raw -match '"COLI_API_KEY"\s*:\s*"[^"]*"') { $raw = $raw -replace '"COLI_API_KEY"\s*:\s*"[^"]*"', "`"COLI_API_KEY`": `"$key`"" }
    else { $raw = $raw -replace '("env"\s*:\s*\{)', ('$1' + "`n    `"COLI_API_KEY`": `"$key`",") }
    [IO.File]::WriteAllText($SetupFile, $raw, (New-Object Text.UTF8Encoding $false))
    Sync-ApiKey
    return $key
}

function Build-Conn {
    $st = Get-FastState
    $urls = Get-Urls $st
    $setup = Get-Setup
    $port = if ($setup -and $setup.port) { $setup.port } else { 8000 }
    $model = '—'
    if ($st.State -eq 'ready') { try { $model = (Invoke-RestMethod "http://127.0.0.1:$port/v1/models" -Headers (Auth-Headers) -TimeoutSec 2).data[0].id } catch {} }
    $codexOk = (Test-Path $CodexCfg) -and (Select-String -Path $CodexCfg -SimpleMatch '[mcp_servers.colibri]' -Quiet)
    $antiOk  = (Test-Path $AntiCfg) -and ((Get-Content $AntiCfg -Raw) -match '"colibri"')
    $nSess = @(Get-ChildItem $AgentSess -Filter *.json -ErrorAction SilentlyContinue).Count
    $yes = "$($C.Ok)$($G.Ok) đã nối$($C.R)"; $no = "$($C.Dim)chưa nối$($C.R)"
    @(
        ''
        "   $($C.B)API$($C.R)"
        "   $(PadR "$($C.Dim)OpenAI$($C.R)" 14) $($C.Info)$($urls.Api)$($C.R)"
        "   $(PadR "$($C.Dim)Anthropic$($C.R)" 14) $($C.Info)http://127.0.0.1:$port$($C.R)"
        "   $(PadR "$($C.Dim)Model$($C.R)" 14) $model"
        "   $(PadR "$($C.Dim)API key$($C.R)" 14) $(Mask $env:COLI_API_KEY) $($C.Dim)(header Authorization: Bearer … hoặc x-api-key)$($C.R)"
        ''
        "   $($C.B)AGENT$($C.R)"
        "   $(PadR "$($C.Dim)Codex$($C.R)" 14) $(if ($codexOk) { $yes } else { $no }) $($C.Dim)MCP · ~\.codex\config.toml$($C.R)"
        "   $(PadR "$($C.Dim)Antigravity$($C.R)" 14) $(if ($antiOk) { $yes } else { $no }) $($C.Dim)MCP · ~\.gemini\antigravity\mcp_config.json$($C.R)"
        "   $(PadR "$($C.Dim)Dòng lệnh$($C.R)" 14) $AgentCmd ask `"câu hỏi`" --session tên"
        "   $(PadR "$($C.Dim)Lịch sử agent$($C.R)" 14) $nSess phiên · $AgentSess"
        ''
    )
}

function Do-Conn {
    ActionTitle 'Kết nối & API key'
    Build-Conn | ForEach-Object { Write-Host $_ }
    $c = Choose 'Làm gì tiếp?' @('Sao chép API key', 'Hiện đầy đủ API key', 'Tạo API key mới', 'Mở thư mục lịch sử agent', 'Quay lại menu')
    switch ($c) {
        0 {
            if ($env:COLI_API_KEY) { Set-Clipboard -Value $env:COLI_API_KEY; Say ok 'Đã chép API key vào clipboard.' } else { Say warn 'Chưa có API key.' }
        }
        1 { Say info "API key: $($C.B)$env:COLI_API_KEY$($C.R)" }
        2 {
            $ok = Choose 'Tạo key mới? Key cũ hết hiệu lực ngay; app nào đang dùng key cũ phải đổi theo (Codex/Antigravity tự đọc key mới).' @('Có, tạo key mới', 'Không')
            if ($ok -ne 0) { Say info 'Giữ nguyên key cũ.'; break }
            [void](New-ApiKey)
            Say ok "Đã tạo key mới: $(Mask $env:COLI_API_KEY)"
            if ((Get-FastState).State -ne 'stopped') { Say info 'Khởi động lại colibri để áp dụng key mới…'; Do-Stop; Do-Start }
        }
        3 {
            New-Item -ItemType Directory -Force $AgentSess | Out-Null
            Start-Process explorer.exe $AgentSess; Say ok "Đã mở $AgentSess"
        }
        default { return $false }
    }
    return $true
}

# ---------- chon model ----------
$ModelsHome = Join-Path $env:USERPROFILE 'colibri-models'
$KeepEnv = @('COLI_API_KEY', 'OMP_NUM_THREADS', 'COLI_VULKAN', 'COLI_VK_TIER_GB', 'RAM_GB')   # tuy chinh giu lai khi doi model

$FoldersFile = Join-Path $DataRoot 'model-folders.json'   # cac thu muc ban tu them

# Thu muc mac dinh, luon duoc tim: noi LM Studio luu model va colibri-models
function Get-DefaultFolders {
    $dirs = New-Object Collections.Generic.List[string]
    try {
        $lm = Get-Content (Join-Path $env:USERPROFILE '.lmstudio\settings.json') -Raw -ErrorAction Stop | ConvertFrom-Json
        if ($lm.downloadsFolder) { $dirs.Add([string]$lm.downloadsFolder) }
    } catch {}
    foreach ($d in @((Join-Path $env:USERPROFILE '.lmstudio\models'), (Join-Path $env:USERPROFILE '.cache\lm-studio\models'), $ModelsHome)) {
        if (-not ($dirs | Where-Object { $_ -ieq $d })) { $dirs.Add($d) }
    }
    @($dirs | Where-Object { Test-Path $_ })
}

function Get-SavedFolders {
    if (-not (Test-Path $FoldersFile)) { return @() }
    try { return @((Get-Content $FoldersFile -Raw -Encoding UTF8 | ConvertFrom-Json) | ForEach-Object { [string]$_ } | Where-Object { $_ }) } catch { return @() }
}
function Save-Folders([string[]]$dirs) {
    [IO.File]::WriteAllText($FoldersFile, (ConvertTo-Json -InputObject @($dirs)), (New-Object Text.UTF8Encoding $false))
}
function Add-SavedFolder([string]$d) {
    $d = $d.TrimEnd('\')
    $all = @(Get-SavedFolders)
    if (-not ($all | Where-Object { $_.TrimEnd('\') -ieq $d })) { Save-Folders (@($all) + $d) }
}
function Remove-SavedFolder([string]$d) {
    Save-Folders @(Get-SavedFolders | Where-Object { $_.TrimEnd('\') -ine $d.TrimEnd('\') })
}

function Get-ModelSources {
    $dirs = New-Object Collections.Generic.List[string]
    foreach ($d in @(Get-DefaultFolders) + @(Get-SavedFolders)) {
        if ((Test-Path $d) -and -not ($dirs | Where-Object { $_.TrimEnd('\') -ieq $d.TrimEnd('\') })) { $dirs.Add($d) }
    }
    @($dirs)
}

# Hop thoai chon thu muc cua Windows; neu khong mo duoc thi cho go duong dan
function Pick-Folder {
    try {
        Add-Type -AssemblyName System.Windows.Forms -ErrorAction Stop
        $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
        $dlg.Description = 'Chọn thư mục chứa model GGUF (tìm cả trong thư mục con)'
        $dlg.ShowNewFolderButton = $false
        $owner = New-Object System.Windows.Forms.Form -Property @{ TopMost = $true }
        Say info 'Đã mở hộp chọn thư mục (nếu không thấy, xem trên thanh tác vụ)…'
        $r = $dlg.ShowDialog($owner)
        $owner.Dispose()
        if ($r -eq [System.Windows.Forms.DialogResult]::OK) { return $dlg.SelectedPath }
        return $null
    } catch {
        CursorOn
        $p = (Read-Host '       Đường dẫn thư mục chứa model').Trim().Trim('"')
        CursorOff
        if ($p) { return $p } else { return $null }
    }
}

function Get-ImportedMap {
    # duong dan GGUF (chu thuong) -> thu muc model colibri tro toi no
    $map = @{}
    if (Test-Path $ModelsHome) {
        foreach ($d in Get-ChildItem $ModelsHome -Directory -ErrorAction SilentlyContinue) {
            $gj = Join-Path $d.FullName 'gguf.json'
            if (Test-Path $gj) {
                try { $j = Get-Content $gj -Raw -Encoding UTF8 | ConvertFrom-Json; if ($j.gguf) { $map[([string]$j.gguf).ToLower()] = @{ Dir = $d.FullName; Json = $j } } } catch {}
            }
        }
    }
    $map
}

function Get-ModelList([string[]]$Folders = $null) {
    $imported = Get-ImportedMap
    $setup = Get-Setup
    $cur = if ($setup) { [string]$setup.model_dir } else { '' }
    $seen = @{}
    $list = New-Object Collections.Generic.List[object]
    $srcs = if ($Folders) { $Folders } else { Get-ModelSources }
    foreach ($src in $srcs) {
        foreach ($f in Get-ChildItem $src -Recurse -File -Filter *.gguf -ErrorAction SilentlyContinue) {
            $n = $f.Name
            if ($n -match '^(mmproj|mtp|dspark)-' -or $n -eq 'model.colibri.gguf') { continue }
            $size = [double]$f.Length
            if ($n -match '-(\d{5})-of-(\d{5})\.gguf$') {
                if ($Matches[1] -ne '00001') { continue }
                $pattern = $n -replace '-00001-of-', '-*-of-'
                $size = [double](Get-ChildItem $f.DirectoryName -Filter $pattern | Measure-Object Length -Sum).Sum
            }
            $key = $f.FullName.ToLower()
            if ($seen[$key]) { continue }
            $seen[$key] = $true
            $imp = $imported[$key]
            $hasMtp = @(Get-ChildItem $f.DirectoryName -Filter 'mtp-*.gguf' -ErrorAction SilentlyContinue).Count -gt 0
            $hasImg = @(Get-ChildItem $f.DirectoryName -Filter 'mmproj-*.gguf' -ErrorAction SilentlyContinue).Count -gt 0
            $list.Add([pscustomobject]@{
                Name      = ($f.BaseName -replace '-00001-of-\d{5}$', '')
                Path      = $f.FullName
                Size      = $size
                Dir       = $(if ($imp) { $imp.Dir } else { $null })
                MtpLinked = $(if ($imp) { [bool]$imp.Json.mtp } else { $false })
                HasMtp    = $hasMtp
                HasImg    = $hasImg
                Current   = [bool]($imp -and $cur -and ($imp.Dir.TrimEnd('\') -ieq $cur.TrimEnd('\')))
            })
        }
    }
    # thu tu co dinh theo ten (so thu tu khong doi khi doi model); nhan "dang dung" danh dau model hien tai
    @($list | Sort-Object Name)
}

function Model-Label($m) {
    $tags = @()
    if ($m.Current) { $tags += "$($C.Ok)đang dùng$($C.R)" }
    elseif ($m.Dir) { $tags += 'đã nhập' }
    else { $tags += "$($C.Dim)chưa nhập$($C.R)" }
    if ($m.MtpLinked) { $tags += 'MTP' }
    elseif ($m.HasMtp) { $tags += "$($C.Warn)có MTP chưa dùng$($C.R)" }
    if ($m.HasImg) { $tags += 'đọc ảnh' }
    "$(PadR (Fit $m.Name 44) 45) $(PadR (Gb $m.Size) 8) $($tags -join ' · ')"
}

function Merge-KeepEnv([hashtable]$keep) {
    if ($keep.Count -eq 0) { return }
    $tmp = Join-Path $DataRoot 'keep-env.json'
    [IO.File]::WriteAllText($tmp, ($keep | ConvertTo-Json -Compress), (New-Object Text.UTF8Encoding $false))
    $code = "import json,sys; p,k=sys.argv[1],sys.argv[2]; keep=json.load(open(k,encoding='utf-8')); " +
            "d=json.load(open(p,encoding='utf-8')); d.setdefault('env',{}).update(keep); " +
            "open(p,'w',encoding='utf-8').write(json.dumps(d,indent=2,ensure_ascii=False))"
    & $script:PyExe @script:PyArgs -c $code $SetupFile $tmp
    Remove-Item $tmp -ErrorAction SilentlyContinue
}

function Show-Tail($lines, [int]$n = 6) {
    # Dong stderr rong bi PowerShell 5.1 boc thanh ErrorRecord va in ra "System.Management.Automation.RemoteException": bo di
    @($lines | ForEach-Object { "$_" } |
        Where-Object { $_ -and $_ -ne 'System.Management.Automation.RemoteException' -and $_ -notmatch '^\s*(\(\\|\)·>|/ \\|─)' }) |
        Select-Object -Last $n | ForEach-Object { Write-Host "       $($C.Dim)$_$($C.R)" }
}

# coli setup chi bao "cannot reach the GitHub releases" ma khong noi ly do: tu goi lai API GitHub bang chinh Python do de giai thich
$GitHubProbe = @'
import urllib.request as u, urllib.error as e
r = u.Request('https://api.github.com/repos/JustVugg/colibri/releases/latest', headers={'User-Agent': 'colibri-setup', 'Accept': 'application/vnd.github+json'})
try:
    u.urlopen(r, timeout=20).read(); print('OK')
except e.HTTPError as x:
    print('HTTP', x.code, x.headers.get('X-RateLimit-Remaining') or '-', x.headers.get('X-RateLimit-Reset') or '-')
except Exception as x:
    print('ERR', getattr(x, 'reason', None) or x)
'@
function Explain-NetFail($lines) {
    $text = @($lines | ForEach-Object { "$_" }) -join "`n"
    if ($text -notmatch 'cannot reach the GitHub releases|cannot download |cannot read SHA256SUMS') { return }
    Say info 'Đang kiểm tra kết nối tới GitHub…'
    $r = "$(@(& $script:PyExe @script:PyArgs -c $GitHubProbe 2>$null) | Select-Object -Last 1)".Trim()
    if ($r -eq 'OK') {
        Say warn 'Giờ thì kết nối GitHub được rồi: có thể mạng chập chờn lúc nãy. Thử chọn lại model.'
    } elseif ($r -match '^HTTP (403|429) (\S+) (\S+)') {
        $when = ''
        if ($Matches[3] -match '^\d+$') { $when = ' (thử lại sau ' + [DateTimeOffset]::FromUnixTimeSeconds([long]$Matches[3]).ToLocalTime().ToString('HH:mm') + ')' }
        Say warn "GitHub đang tạm chặn vì mạng của bạn gọi API quá nhiều lần (giới hạn 60 lần/giờ cho mỗi địa chỉ IP)$when. Đợi rồi thử lại, hoặc đổi mạng."
    } elseif ($r -match '^HTTP (\d+)') {
        Say warn "GitHub trả lỗi HTTP $($Matches[1]). Thử lại sau ít phút."
    } elseif ($r -match 'CERTIFICATE|SSL') {
        Say warn 'Kết nối HTTPS tới GitHub bị chặn hoặc bị kiểm tra bởi phần mềm diệt virus/proxy/mạng công ty (lỗi chứng chỉ). Tắt tính năng quét HTTPS hoặc thử mạng khác.'
        Write-Host "       $($C.Dim)$r$($C.R)"
    } else {
        Say warn 'Không kết nối được api.github.com: kiểm tra Internet, VPN, tường lửa hoặc proxy, rồi thử lại.'
        if ($r) { Write-Host "       $($C.Dim)$r$($C.R)" }
    }
}

# Dung mot model: nhap (neu can) roi doi cau hinh, giu API key/so luong/GPU; tra ve $true neu thanh cong
function Use-Model($m) {
    $setup = Get-Setup
    $curDir = if ($setup) { [string]$setup.model_dir } else { '' }
    $wasRunning = (Get-FastState).State -ne 'stopped'
    $dir = $m.Dir
    $needImport = (-not $dir) -or ($m.HasMtp -and -not $m.MtpLinked)
    if (-not $dir) {
        $slug = ($m.Name.ToLower() -replace '[^a-z0-9._-]+', '-').Trim('-')
        $dir = Join-Path $ModelsHome $slug
    }
    $isCurrent = $curDir -and ($dir.TrimEnd('\') -ieq $curDir.TrimEnd('\'))
    if ($isCurrent -and -not $needImport) { Say info 'Đang dùng model này rồi.'; return $true }

    $totalRam = (Get-SysRam)[0]
    if ($m.Size -gt 0.85 * $totalRam) {
        Say warn "Model $(Gb $m.Size) lớn hơn RAM máy ($(Gb $totalRam)): phần không vừa sẽ đọc từ ổ đĩa, chậm hơn nhiều."
        if (-not $script:NonInteractive -and (Choose 'Vẫn dùng?' @('Có, dùng model này', 'Không')) -ne 0) { return $false }
    }
    if ($wasRunning) { Do-Stop }

    if ($needImport) {
        Say info $(if ($m.Dir) { 'Có đầu MTP mới cạnh model: nhập lại để dùng nó…' } else { "Đang nhập model vào $dir (chỉ tạo liên kết, không chép file)…" })
        $out = @(Invoke-Coli import --out $dir $m.Path 2>&1)
        if ($LASTEXITCODE -ne 0 -or -not (Test-Path (Join-Path $dir 'gguf.json'))) {
            Say bad 'Không nhập được model (có thể colibri chưa hỗ trợ kiến trúc này):'
            Show-Tail $out 8
            if ($wasRunning) { Do-Start }
            return $false
        }
        $out | ForEach-Object { "$_" } | Where-Object { $_ -match 'MTP head:|vision tower:|model directory ready' } |
            ForEach-Object { Say ok ($_.Trim() -replace '\s+\(.*$', '') }
    }

    if (-not $isCurrent) {
        $keep = @{}
        if ($setup -and $setup.env) { foreach ($k in $KeepEnv) { $v = $setup.env.$k; if ($v) { $keep[$k] = [string]$v } } }
        $backup = "$SetupFile.truoc-khi-doi-model"
        Copy-Item $SetupFile $backup -Force -ErrorAction SilentlyContinue
        Say info 'Đang cấu hình colibri cho model mới (có thể tải engine nếu là họ model khác)…'
        $out = @(Invoke-Coli setup --yes --model-dir $dir --no-start --no-browser 2>&1)
        $after = Get-Setup
        if ($LASTEXITCODE -ne 0 -or -not $after -or $after.status -ne 'ready' -or ([string]$after.model_dir).TrimEnd('\') -ine $dir.TrimEnd('\')) {
            Say bad 'Cấu hình thất bại, giữ model cũ:'
            Show-Tail $out 8
            Explain-NetFail $out
            if (Test-Path $backup) { Copy-Item $backup $SetupFile -Force }
            if ($wasRunning) { Do-Start }
            return $false
        }
        Merge-KeepEnv $keep
        Sync-ApiKey
        Say ok "Đã chuyển sang $($C.B)$($m.Name)$($C.R) $($C.Dim)(engine $($after.family), giữ API key, số luồng, cài đặt GPU)$($C.R)"
    }
    if ($wasRunning) { Do-Start } else { Say info 'colibri đang tắt; chọn 1 để bật với model mới.' }
    return $true
}

# Hien danh sach model trong cac thu muc da cho va dung model duoc chon
function Pick-ModelFrom([string[]]$folders) {
    $list = @(Get-ModelList $folders)
    if ($list.Count -eq 0) { Say warn 'Không thấy model GGUF nào ở đó (đã tìm cả thư mục con).'; return $true }
    $labels = New-Object Collections.Generic.List[string]
    foreach ($m in $list) { $labels.Add((Model-Label $m)) }
    $labels.Add('Quay lại')
    $c = Choose 'Chọn model để dùng:' $labels.ToArray()
    if ($c -lt 0 -or $c -eq $list.Count) { return $false }
    [void](Use-Model $list[$c])
    return $true
}

function Do-Models {
    ActionTitle 'Chọn model'
    $defs = @(Get-DefaultFolders); $mine = @(Get-SavedFolders)
    Say info ("Thư mục đã lưu: " + $(if ($defs.Count + $mine.Count) { (@($defs) + @($mine)) -join ' · ' } else { '(chưa có)' }))
    $opts = @('Chọn model trong các thư mục đã lưu', 'Chọn thư mục mới…')
    if ($mine.Count) { $opts += 'Bỏ một thư mục đã thêm' }
    $opts += 'Quay lại menu'
    $c = Choose 'Bạn muốn:' $opts
    if ($c -lt 0 -or $opts[$c] -eq 'Quay lại menu') { return $false }

    switch ($opts[$c]) {
        'Chọn model trong các thư mục đã lưu' { return (Pick-ModelFrom (Get-ModelSources)) }
        'Chọn thư mục mới…' {
            $f = Pick-Folder
            if (-not $f) { Say info 'Không chọn thư mục nào.'; return $true }
            if (-not (Test-Path $f -PathType Container)) { Say bad "Không thấy thư mục: $f"; return $true }
            $f = (Resolve-Path $f).Path
            $n = @(Get-ModelList @($f)).Count
            if ($n -eq 0) {
                Say warn "Không thấy model GGUF nào trong $f (đã tìm cả thư mục con)."
                if ((Choose 'Vẫn lưu thư mục này để dùng sau?' @('Có, lưu lại', 'Không')) -eq 0) { Add-SavedFolder $f; Say ok 'Đã lưu.' }
                return $true
            }
            Add-SavedFolder $f
            Say ok "Đã lưu thư mục $f ($n model). Lần sau nó có trong 'các thư mục đã lưu'."
            return (Pick-ModelFrom @($f))
        }
        'Bỏ một thư mục đã thêm' {
            $labels = @($mine) + @('Quay lại')
            $r = Choose 'Bỏ thư mục nào khỏi danh sách? (không xóa file)' $labels
            if ($r -lt 0 -or $r -ge $mine.Count) { return $false }
            Remove-SavedFolder $mine[$r]
            Say ok "Đã bỏ $($mine[$r]) khỏi danh sách. File model vẫn còn nguyên."
            return $true
        }
    }
    return $false
}

# ---------- RAM cho colibri ----------
# Sua mot bien trong setup.json env bang Python (giu dung JSON); gia tri rong = xoa bien
function Set-SetupEnv([string]$key, [string]$val) {
    $code = "import json,sys; p,k,v=sys.argv[1],sys.argv[2],sys.argv[3]; d=json.load(open(p,encoding='utf-8')); e=d.setdefault('env',{}); " +
            "e.pop(k,None) if v=='__none__' else e.__setitem__(k,v); " +
            "open(p,'w',encoding='utf-8').write(json.dumps(d,indent=2,ensure_ascii=False))"
    # PowerShell 5.1 bo tham so rong khi goi chuong trinh ngoai, nen dung '__none__' de xoa bien
    & $script:PyExe @script:PyArgs -c $code $SetupFile $key $(if ($val) { $val } else { '__none__' })
}
function Get-RamSetting { $s = Get-Setup; if ($s -and $s.env -and $s.env.RAM_GB) { [string]$s.env.RAM_GB } else { $null } }

# colibri se dung bao nhieu bo dem voi muc RAM nay (coli plan; '' = tu dong theo RAM trong bay gio)
function Get-RamPlan([string]$gb) {
    $setup = Get-Setup
    if (-not $setup -or -not $setup.model_dir) { return $null }
    $old = $env:RAM_GB
    try {
        if ($gb) { $env:RAM_GB = $gb } else { Remove-Item Env:RAM_GB -ErrorAction SilentlyContinue }
        $j = ((Invoke-Coli plan --model $setup.model_dir --json 2>$null) -join "`n") | ConvertFrom-Json
        $r = $j.tiers.ram
        return @{ Budget = [double]$r.budget_bytes; Cap = [int]$r.cache_slots_per_layer; Hit = [double]$j.projected_hit_rate
                  Base = [double]$r.dense_bytes + [double]$r.runtime_bytes }
    } catch { return $null }
    finally { if ($old) { $env:RAM_GB = $old } else { Remove-Item Env:RAM_GB -ErrorAction SilentlyContinue } }
}

# Bo dem cua lan bat hien tai, doc tu log
function Get-LiveCacheCap {
    if (-not (Test-Path $LogFile)) { return $null }
    $lines = Get-Content $LogFile -Tail 3000 -Encoding UTF8
    $start = -1
    for ($i = $lines.Count - 1; $i -ge 0; $i--) { if ($lines[$i] -like '--- start*') { $start = $i; break } }
    if ($start -lt 0) { return $null }
    for ($i = $start; $i -lt $lines.Count; $i++) { if ($lines[$i] -match 'cache=(\d+)/layer') { return [int]$Matches[1] } }
    return $null
}

function Get-RamChoices {
    $tot = (Get-SysRam)[0] / 1GB
    $lo = 10; $hi = [int][math]::Floor($tot - 6)
    if ($hi -le $lo) { return @($lo) }
    $vals = New-Object 'System.Collections.Generic.SortedSet[int]'
    for ($i = 0; $i -lt 6; $i++) { [void]$vals.Add([int][math]::Round($lo + ($hi - $lo) * $i / 5)) }
    @($vals)
}

function Ram-Line($gb, $plan, $freeGb) {
    if (-not $plan) { return "$gb GB" }
    $t = "$(PadR "$gb GB" 6) → đệm $(PadR "$($plan.Cap)" 3) expert/lớp · trúng ~$([int](100 * $plan.Hit))%"
    if ($gb -and [double]$gb -gt $freeGb) { $t += " $($C.Warn)(hơn RAM đang trống)$($C.R)" }
    $t
}

function Do-Ram {
    ActionTitle 'RAM cho colibri'
    $ram = Get-SysRam; $totGb = $ram[0] / 1GB; $freeGb = $ram[1] / 1GB
    $cur = Get-RamSetting
    $live = Get-LiveCacheCap
    Say info ("Máy: {0:N1} GB RAM, đang trống {1:N1} GB" -f $totGb, $freeGb)
    Say info ("Đang đặt: " + $(if ($cur) { "$($C.B)cố định $cur GB$($C.R)" } else { "$($C.B)tự động$($C.R) (theo RAM trống lúc bật)" }) +
              $(if ($live) { " · lần bật hiện tại: đệm $live expert/lớp" }))
    Say info "$($C.Dim)Tự động: lúc bật mà máy thiếu RAM thì đệm nhỏ và chậm. Cố định: luôn được chừng đó, nhưng giữ chặt RAM khi đã lấp đầy.$($C.R)"
    [Console]::Write("    $($C.Acc)$($G.Star)$($C.R) $($C.Dim)Đang tính bộ đệm cho từng mức…$($C.R)")
    $autoPlan = Get-RamPlan ''
    $vals = @(Get-RamChoices)
    $plans = @{}; foreach ($v in $vals) { $plans[$v] = Get-RamPlan "$v" }
    [Console]::Write("`r$E[K")

    $labels = New-Object Collections.Generic.List[string]; $keys = New-Object Collections.Generic.List[string]
    $a = "Tự động" + $(if ($autoPlan) { " (bật lúc này: $([math]::Round($autoPlan.Budget / 1e9, 1)) GB → đệm $($autoPlan.Cap) expert/lớp · trúng ~$([int](100 * $autoPlan.Hit))%)" })
    if (-not $cur) { $a += "  $($C.Ok)← đang dùng$($C.R)" }
    $labels.Add($a); $keys.Add('')
    foreach ($v in $vals) {
        $l = Ram-Line $v $plans[$v] $freeGb
        if ($cur -and [double]$cur -eq $v) { $l += "  $($C.Ok)← đang dùng$($C.R)" }
        $labels.Add($l); $keys.Add("$v")
    }
    if ($cur -and -not ($vals -contains [int][double]$cur)) { $labels.Add("$cur GB  $($C.Ok)← đang dùng$($C.R)"); $keys.Add($cur) }
    $labels.Add('Nhập số GB khác…'); $keys.Add('custom')
    $labels.Add('Quay lại menu'); $keys.Add('back')
    $c = Choose 'Chọn mức RAM colibri được dùng (gồm phần lõi model + bộ đệm expert):' $labels.ToArray()
    if ($c -lt 0 -or $keys[$c] -eq 'back') { return $false }
    $pick = $keys[$c]
    if ($pick -eq 'custom') {
        CursorOn; $in = (Read-Host '       Số GB (ví dụ 14)').Trim(); CursorOff
        if ($in -notmatch '^\d+(\.\d+)?$' -or [double]$in -lt 9 -or [double]$in -gt [math]::Floor($totGb)) {
            Say bad ("Cần một số từ 9 đến {0} (dưới ~9 GB colibri không đủ chỗ cho phần lõi)." -f [math]::Floor($totGb)); return $true
        }
        $pick = $in
    }
    if ("$pick" -eq "$cur" -or (-not $pick -and -not $cur)) { Say info 'Không đổi gì.'; return $true }
    Set-SetupEnv 'RAM_GB' $pick
    Say ok ("Đã đặt: " + $(if ($pick) { "cố định $pick GB" } else { 'tự động' }))
    if ((Get-FastState).State -ne 'stopped') {
        $r = Choose 'colibri cần khởi động lại để áp dụng. Làm ngay?' @('Khởi động lại ngay', 'Để lần bật sau')
        if ($r -eq 0) { Do-Stop; Do-Start; $nl = Get-LiveCacheCap; if ($nl) { Say ok "Bộ đệm lần bật này: $nl expert/lớp" } }
        else { Say info 'Sẽ áp dụng ở lần bật sau.' }
    }
    return $true
}

# ---------- so luong CPU ----------
function Get-CpuInfo {
    $procs = @(Get-CimInstance Win32_Processor)
    $info = @{
        Name     = ($procs[0].Name).Trim()
        Physical = [int](($procs | Measure-Object NumberOfCores -Sum).Sum)
        Logical  = [Environment]::ProcessorCount
        PCores   = 0
    }
    # so nhan hieu nang (P) cua CPU lai, theo dung cach colibri tinh
    try {
        $cdir = Join-Path $Root 'c'
        $out = & $script:PyExe @script:PyArgs -c "import sys; sys.path.insert(0, sys.argv[1]); import resource_plan as rp; print(rp.performance_core_count() or 0)" $cdir 2>$null
        $info.PCores = [int]("$out".Trim())
    } catch {}
    return $info
}
function Default-Threads($ci) { if ($ci.PCores -gt 0) { $ci.PCores } else { $ci.Physical } }
function Describe-Cpu($ci) {
    $s = "$($ci.Physical) nhân, $($ci.Logical) luồng"
    if ($ci.PCores -gt 0 -and $ci.PCores -lt $ci.Physical) { $s += " · $($ci.PCores) nhân hiệu năng (P) + $($ci.Physical - $ci.PCores) nhân tiết kiệm (E)" }
    $s
}
function Get-ThreadSetting { $s = Get-Setup; if ($s -and $s.env -and $s.env.OMP_NUM_THREADS) { [int]$s.env.OMP_NUM_THREADS } else { $null } }
function Set-ThreadSetting([string]$v) {
    # sua setup.json bang Python de giu dung dinh dang JSON; 'default' = xoa bien
    $code = "import json,sys; p,v=sys.argv[1],sys.argv[2]; d=json.load(open(p,encoding='utf-8')); e=d.setdefault('env',{}); " +
            "e.pop('OMP_NUM_THREADS',None) if v=='default' else e.__setitem__('OMP_NUM_THREADS',v); " +
            "open(p,'w',encoding='utf-8').write(json.dumps(d,indent=2,ensure_ascii=False))"
    & $script:PyExe @script:PyArgs -c $code $SetupFile $v
}
# Cac muc goi y: rai deu tu it den toi da, luon co so nhan P va so luong toi da (toi da 7 muc)
function Get-ThreadChoices($ci) {
    $L = $ci.Logical
    $set = New-Object 'System.Collections.Generic.SortedSet[int]'
    $step = [int][math]::Max(1, [math]::Ceiling($L / 7))
    for ($v = $step; $v -lt $L; $v += $step) { [void]$set.Add($v) }
    [void]$set.Add($L)
    if ($ci.PCores -gt 0) { [void]$set.Add($ci.PCores) }
    if ($L -gt 4) { [void]$set.Add($L - 2) }
    $arr = @($set)
    while ($arr.Count -gt 7) {
        # bo bot muc nho nhat khong phai so nhan P
        $drop = $arr | Where-Object { $_ -ne $ci.PCores -and $_ -ne $L -and $_ -ne ($L - 2) } | Select-Object -First 1
        $arr = @($arr | Where-Object { $_ -ne $drop })
    }
    return $arr
}

function Do-Threads {
    ActionTitle 'Số luồng CPU'
    $ci = Get-CpuInfo
    $cur = Get-ThreadSetting
    $def = Default-Threads $ci
    Say info "$($ci.Name): $(Describe-Cpu $ci)"
    Say info ("Đang dùng: " + $(if ($cur) { "$($C.B)$cur luồng$($C.R) (đặt tay)" } else { "$($C.B)mặc định$($C.R), colibri tự chọn $def luồng" }))
    Say info "$($C.Dim)Nhiều luồng hơn: đọc prompt nhanh hơn rõ; tốc độ sinh chữ thay đổi ít. Nên chừa 1-2 nhân cho Windows.$($C.R)"
    $vals = Get-ThreadChoices $ci
    $labels = New-Object Collections.Generic.List[string]
    $keys = New-Object Collections.Generic.List[string]
    $labels.Add("Mặc định: colibri tự chọn ($def luồng$(if ($ci.PCores -gt 0) { ', chỉ nhân P' }))" + $(if (-not $cur) { "  $($C.Ok)← đang dùng$($C.R)" }))
    $keys.Add('default')
    foreach ($v in $vals) {
        $notes = @()
        if ($ci.PCores -gt 0 -and $v -eq $ci.PCores) { $notes += 'bằng số nhân P' }
        if ($v -eq $ci.Logical) { $notes += 'tất cả, không chừa nhân cho máy' }
        elseif ($v -eq $ci.Logical - 2) { $notes += 'chừa 2 nhân cho Windows' }
        $t = "$v luồng" + $(if ($notes) { " $($C.Dim)($($notes -join ', '))$($C.R)" }) + $(if ($cur -eq $v) { "  $($C.Ok)← đang dùng$($C.R)" })
        $labels.Add($t); $keys.Add("$v")
    }
    $labels.Add('Quay lại menu'); $keys.Add('back')
    $c = Choose 'Chọn số luồng:' $labels.ToArray()
    if ($c -lt 0 -or $keys[$c] -eq 'back') { return $false }
    $pick = $keys[$c]
    if (($pick -eq 'default' -and -not $cur) -or ($pick -ne 'default' -and $cur -eq [int]$pick)) { Say info 'Không đổi gì.'; return $true }
    Set-ThreadSetting $pick
    Say ok ("Đã đặt: " + $(if ($pick -eq 'default') { "mặc định ($def luồng)" } else { "$pick luồng" }))
    if ((Get-FastState).State -ne 'stopped') {
        $r = Choose 'colibri cần khởi động lại để áp dụng. Làm ngay?' @('Khởi động lại ngay', 'Để lần bật sau')
        if ($r -eq 0) { Do-Stop; Do-Start }
        else { Say info 'Sẽ áp dụng ở lần bật sau.' }
    }
    return $true
}

function Pause-Back {
    Write-Host ''
    Write-Host "  $($C.Dim)nhấn phím bất kỳ để quay lại menu$($C.R)"
    CursorOff
    [void][Console]::ReadKey($true)
}

if ($Action -eq 'conn') { Build-Conn | ForEach-Object { Write-Host $_ }; exit 0 }
if ($Action -eq 'ram') {
    $ram = Get-SysRam
    if (-not $Value) {
        $cur = Get-RamSetting
        Write-Host ("May: {0:N1} GB, trong {1:N1} GB. Dang dat: {2}. Lan bat hien tai: dem {3} expert/lop" -f ($ram[0] / 1GB), ($ram[1] / 1GB), $(if ($cur) { "co dinh $cur GB" } else { 'tu dong' }), (Get-LiveCacheCap))
        $p = Get-RamPlan ''; if ($p) { Write-Host ("  tu dong (bay gio): {0:N1} GB -> dem {1}/lop, trung ~{2}%" -f ($p.Budget / 1e9), $p.Cap, [int](100 * $p.Hit)) }
        foreach ($v in Get-RamChoices) { $p = Get-RamPlan "$v"; if ($p) { Write-Host ("  {0,2} GB -> dem {1}/lop, trung ~{2}%" -f $v, $p.Cap, [int](100 * $p.Hit)) } }
        exit 0
    }
    if ($Value -eq 'auto') { Set-SetupEnv 'RAM_GB' ''; Write-Host 'Da dat RAM: tu dong. Khoi dong lai colibri de ap dung.'; exit 0 }
    if ($Value -notmatch '^\d+(\.\d+)?$' -or [double]$Value -lt 9 -or [double]$Value -gt [math]::Floor($ram[0] / 1GB)) { Write-Host "Gia tri phai la 'auto' hoac so GB tu 9 den $([math]::Floor($ram[0] / 1GB))."; exit 1 }
    Set-SetupEnv 'RAM_GB' $Value; Write-Host "Da dat RAM: co dinh $Value GB. Khoi dong lai colibri de ap dung."; exit 0
}
if ($Action -eq 'folders') {
    Write-Host 'Mac dinh (luon tim):'; Get-DefaultFolders | ForEach-Object { Write-Host "  $_" }
    Write-Host 'Ban tu them:'; $mine = @(Get-SavedFolders); if ($mine.Count) { $mine | ForEach-Object { Write-Host "  $_" } } else { Write-Host '  (chua co)' }
    exit 0
}
if ($Action -eq 'add-folder') {
    if (-not $Value -or -not (Test-Path $Value -PathType Container)) { Write-Host "Khong thay thu muc: $Value"; exit 1 }
    $f = (Resolve-Path $Value).Path
    Add-SavedFolder $f
    Write-Host "Da luu $f ($(@(Get-ModelList @($f)).Count) model GGUF)."; exit 0
}
if ($Action -eq 'remove-folder') {
    $mine = @(Get-SavedFolders)
    if (-not ($mine | Where-Object { $_.TrimEnd('\') -ieq $Value.TrimEnd('\') })) { Write-Host "Thu muc nay khong nam trong danh sach tu them: $Value"; exit 1 }
    Remove-SavedFolder $Value; Write-Host "Da bo $Value khoi danh sach (khong xoa file)."; exit 0
}
if ($Action -eq 'models') {
    $i = 0
    foreach ($m in (Get-ModelList)) { $i++; Write-Host ("{0,2}. {1}" -f $i, (Model-Label $m)); Write-Host "    $($C.Dim)$($m.Path)$($C.R)" }
    exit 0
}
if ($Action -eq 'use-model') {
    # -Value: so thu tu trong -Action models, hoac duong dan file .gguf
    $list = @(Get-ModelList)
    $m = $null
    if ($Value -match '^\d+$' -and [int]$Value -ge 1 -and [int]$Value -le $list.Count) { $m = $list[[int]$Value - 1] }
    else { $m = $list | Where-Object { $_.Path -ieq $Value } | Select-Object -First 1 }
    if (-not $m) { Write-Host 'Khong thay model. Xem danh sach: Colibri.bat -Action models'; exit 1 }
    $script:NonInteractive = $true
    if (Use-Model $m) { exit 0 } else { exit 1 }
}
if ($Action -eq 'threads') {
    $ci = Get-CpuInfo
    if (-not $Value) {
        $cur = Get-ThreadSetting
        Write-Host "$($ci.Name): $(Describe-Cpu $ci)"
        Write-Host ("Dang dung: " + $(if ($cur) { "$cur luong" } else { "mac dinh ($(Default-Threads $ci) luong)" }))
        Write-Host ("Lua chon: default, " + ((Get-ThreadChoices $ci) -join ', '))
        exit 0
    }
    if ($Value -ne 'default' -and -not ($Value -match '^\d+$' -and [int]$Value -ge 1 -and [int]$Value -le $ci.Logical)) {
        Write-Host "Gia tri phai la 'default' hoac so tu 1 den $($ci.Logical)."; exit 1
    }
    Set-ThreadSetting $Value
    Write-Host ("Da dat so luong: " + $(if ($Value -eq 'default') { "mac dinh ($(Default-Threads $ci))" } else { $Value }) + ". Khoi dong lai colibri de ap dung.")
    exit 0
}

$Host.UI.RawUI.WindowTitle = 'Colibri Control'
Set-Guard $true
try { [Console]::TreatControlCAsInput = $true } catch {}
$sel = 0
$st = Get-State
$exitMode = 'stop'
Clear-Host
try {
    while ($true) {
        CursorOff
        Render-Menu $sel $st
        $k = [Console]::ReadKey($true)
        $run = $null
        switch ($k.Key) {
            'UpArrow'   { $sel = ($sel - 1 + $Items.Count) % $Items.Count }
            'DownArrow' { $sel = ($sel + 1) % $Items.Count }
            'Home'      { $sel = 0 }
            'End'       { $sel = $Items.Count - 1 }
            'Enter'     { $run = $Items[$sel].K }
            'Escape'    { $run = 'quit' }
            default {
                $ch = [string]$k.KeyChar
                $hit = -1
                for ($i = 0; $i -lt $Items.Count; $i++) { if ($Items[$i].N -eq $ch) { $hit = $i } }
                if ($hit -ge 0) { $sel = $hit; $run = $Items[$hit].K }
                elseif ($ch -eq 'r' -or $ch -eq 'R') { $st = Get-State }
                elseif ($ch -eq 'q' -or $ch -eq 'Q' -or $k.KeyChar -eq [char]3) { $run = 'quit' }
            }
        }
        if (-not $run) { continue }
        if ($run -eq 'bg') { $exitMode = 'bg'; break }
        if ($run -eq 'quit') {
            $ans = Ask-Quit
            if ($ans -eq 'back') { Clear-Host; continue }
            $exitMode = $ans
            break
        }

        Clear-Host
        foreach ($h in (Header)) { Write-Host $h }
        $pause = $true
        switch ($run) {
            'start'   { Do-Start }
            'stop'    { Do-Stop }
            'restart' { Do-Stop; Do-Start }
            'web'     { Do-Web }
            'tui'     {
                try { [Console]::TreatControlCAsInput = $false } catch {}
                $pause = Do-Tui
                try { [Console]::TreatControlCAsInput = $true } catch {}
            }
            'dash'    { $script:CpuPrev = $null; Live { Build-Dashboard } 'nhấn phím bất kỳ để quay lại · tự cập nhật mỗi 0.5 giây' 500; $pause = $false }
            'logs'    { Live { Build-Logs } 'nhấn phím bất kỳ để quay lại · tự cập nhật mỗi giây' 1000; $pause = $false }
            'doctor'  { Do-Doctor }
            'conn'    { $pause = Do-Conn }
            'threads' { $pause = Do-Threads }
            'models'  { $pause = Do-Models }
            'ram'     { $pause = Do-Ram }
        }
        if ($pause) { Pause-Back }
        Clear-Host
        $st = Get-State
    }
} finally {
    try { [Console]::TreatControlCAsInput = $false } catch {}
    CursorOn
    if ($exitMode -eq 'bg') {
        Set-Guard $false
        Write-Host ''
        Write-Host "  $($C.Dim)Tạm biệt. Colibri vẫn chạy nền · mở lại Colibri.bat và chọn 2 để tắt.$($C.R)"
    } else {
        if ((Get-FastState).State -ne 'stopped') { Do-Stop }
        Set-Guard $false
        Write-Host ''
        Write-Host "  $($C.Dim)Tạm biệt.$($C.R)"
    }
}
