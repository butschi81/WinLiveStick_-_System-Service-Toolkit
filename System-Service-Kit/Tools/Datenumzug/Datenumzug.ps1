# Datenumzug alter PC -> neuer PC (portabel, keine Installation)
# Einsatz: Kunde hat einen neuen PC/Laptop. Die Festplatte des alten (defekten) PCs wird per USB-Adapter am NEUEN PC
# angeschlossen. Der Kunde (bzw. sein neues Konto) ist am neuen PC angemeldet; das Tool kopiert die Daten des alten
# Benutzerprofils direkt in die eigentlichen Ordner des angemeldeten Kontos und legt eine Liste der auf dem alten PC
# installierten Programme auf den Desktop.
#
# Regeln (gleich wie WinLiveStick 2.25 / System-Service-Kit 1.14):
#  - Desktop, Dokumente, Bilder, Musik, Videos, Downloads -> in die entsprechenden Ordner des neuen Kontos
#    (auch wenn sie am alten PC verschoben waren; verschachtelte Ordner wie Downloads\Music nur einmal)
#  - selbst angelegte Ordner und lose Dateien im alten Benutzerverzeichnis -> gleicher Name im neuen Benutzerverzeichnis
#    (nie: versteckte/System-Einträge, Namen mit "." am Anfang wie.cache/.codex, Junctions, Windows-Ordner)
#  - Cloud-Ordner (OneDrive, Dropbox, iCloud, Google Drive …): Hinweis "beim Dienst anmelden"; nur lokal vorhandene
#    Dateien werden übernommen (in den Cloud-Ordner des neuen PCs, falls schon eingerichtet, sonst auf den Desktop
#    "Cloud-Daten vom alten PC"). Reine Online-Dateien liegen beim Dienst.
#  - optional Browser-/Mailprofile (Chrome, Edge, Firefox, Brave, Vivaldi, Opera, Thunderbird)
#  - Outlook: nur PST-Dateien -> Dokumente\Outlook-Dateien (OST = Zwischenspeicher, kommt nach der Anmeldung neu)
#  - nichts wird gelöscht; vorhandene Dateien gleichen Namens werden nur ersetzt, wenn sie sich unterscheiden
# Protokolle: <Toolordner>\Protokolle\<neuer PC>_<Datum>\
#
# Aufbau (v1.1): Ohne -Mode startet die Oberfläche (Fenster mit Ablauf-Menü). Größenermittlung und Kopieren laufen in
# einem unsichtbaren zweiten PowerShell-Prozess desselben Skripts (-Mode Plan | Copy, Auftrag als JSON in -DataFile),
# damit das Fenster bedienbar bleibt. Rückmeldung über status.txt und das Protokoll im Protokollordner.
param([string]$TargetProfile, [string]$TargetSid, [switch]$Test, [string]$Mode = '', [string]$DataFile, [string]$LogRoot)
# -Test: ohne Adminrechte (nur zum Ausprobieren mit Testdaten)
# -TargetProfile/-TargetSid: Zielkonto (Standard: das startende Konto); -LogRoot: Ordner für die Protokolle (System-Service-Kit: Kundenordner)

$ErrorActionPreference = 'Stop'
$script:ToolVersion = '1.2'
$script:ToolName = "Datenumzug v$($script:ToolVersion)"

# ---- Adminrechte (Zugriff auf das fremde Profil, Registry der alten Platte). Ziel = das Konto, das das Tool startet.
$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$script:IsAdmin = ([Security.Principal.WindowsPrincipal]$identity).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $Mode -and -not $script:IsAdmin -and -not $Test) {
    # Zielkonto bleibt das Konto, das das Tool startet (bzw. das vom System-Service-Kit übergebene) – auch wenn die UAC mit einem anderen Admin bestätigt wird.
    $passProfile = if ($TargetProfile) { $TargetProfile.TrimEnd('\') } else { $env:USERPROFILE.TrimEnd('\') }
    $passSid = if ($TargetSid) { $TargetSid } else { $identity.User.Value }
    $argList = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{0}" -TargetProfile "{1}" -TargetSid {2}' -f $PSCommandPath, $passProfile, $passSid
    if ($LogRoot) { $argList += ' -LogRoot "{0}"' -f $LogRoot.TrimEnd('\') }
    try { Start-Process -FilePath 'powershell.exe' -Verb RunAs -WindowStyle Hidden -ArgumentList $argList }
    catch {
        Add-Type -AssemblyName System.Windows.Forms
        [void][Windows.Forms.MessageBox]::Show('Ohne Adminrechte kann das alte Benutzerprofil nicht gelesen werden. Bitte das Tool erneut starten und die Rückfrage mit "Ja" bestätigen.', 'Datenumzug', 'OK', 'Warning')
    }
    return
}
if (-not $TargetProfile) { $TargetProfile = $env:USERPROFILE.TrimEnd('\'); $TargetSid = $identity.User.Value }
$TargetProfile = $TargetProfile.TrimEnd('\')

# ---------------------------------------------------------------------------
# Hilfsfunktionen
# ---------------------------------------------------------------------------
$script:LogDir = $null; $script:Log = $null; $script:StatusFile = $null
function Initialize-Log { param([string]$Dir)
    if (-not $Dir) { $base = if ($LogRoot) { $LogRoot } else { Join-Path $PSScriptRoot 'Protokolle' }; $Dir = Join-Path $base ('{0}_{1:yyyy-MM-dd_HHmmss}' -f $env:COMPUTERNAME, (Get-Date)) }
    New-Item -ItemType Directory -Path $Dir -Force | Out-Null
    $script:LogDir = $Dir; $script:Log = Join-Path $Dir 'Datenumzug.log'; $script:StatusFile = Join-Path $Dir 'status.txt'
}
function Write-Log { param([string]$Text, [string]$Color = 'Gray', [switch]$NoHost)
    # Color/NoHost nur noch aus Kompatibilität (v1.0 schrieb zusätzlich in die Konsole).
    if (-not $script:Log) { return }
    for ($i = 0; $i -lt 3; $i++) {
        try { Add-Content -LiteralPath $script:Log -Value ('[{0:HH:mm:ss}] {1}' -f (Get-Date), $Text) -Encoding UTF8; return } catch { Start-Sleep -Milliseconds 60 }
    }
}
function Write-Status {
    # Zustand für die Oberfläche: Index|Anzahl|erledigte Bytes|Bytes des aktuellen Bereichs|Gesamtbytes|Text
    param([string]$Text, [int]$Index = 0, [int]$Count = 0, [int64]$Done = 0, [int64]$ItemBytes = 0, [int64]$Total = 0)
    if (-not $script:StatusFile) { return }
    $line = '{0}|{1}|{2}|{3}|{4}|{5}' -f $Index, $Count, $Done, $ItemBytes, $Total, $Text
    for ($i = 0; $i -lt 3; $i++) { try { [IO.File]::WriteAllText($script:StatusFile, $line, (New-Object Text.UTF8Encoding($false))); return } catch { Start-Sleep -Milliseconds 50 } }
}
function Format-Size { param([int64]$Bytes) if ($Bytes -ge 1GB) { '{0:N1} GB' -f ($Bytes / 1GB) } else { '{0:N0} MB' -f ($Bytes / 1MB) } }
function Write-JsonFile { param([string]$Path, $Object)
    [IO.File]::WriteAllText($Path, ($Object | ConvertTo-Json -Depth 6), (New-Object Text.UTF8Encoding($false)))
}
function Read-JsonFile { param([string]$Path) return (Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json) }

$script:Reg = Join-Path $env:WINDIR 'System32\reg.exe'
function Mount-Hive { param([string]$Root, [string]$File, [string]$Prefix)
    $ErrorActionPreference = 'Continue'
    if (-not (Test-Path -LiteralPath $File -PathType Leaf)) { return $null }
    $name = '{0}_{1}' -f $Prefix, [guid]::NewGuid().ToString('N').Substring(0, 8)
    $null = & $script:Reg load "$Root\$name" $File 2>&1
    if ($LASTEXITCODE -ne 0) { return $null }
    return $name
}
function Dismount-Hive { param([string]$Root, [string]$Name)
    $ErrorActionPreference = 'Continue'
    for ($i = 0; $i -lt 6; $i++) {
        [gc]::Collect(); [gc]::WaitForPendingFinalizers()
        $null = & $script:Reg unload "$Root\$Name" 2>&1
        if ($LASTEXITCODE -eq 0) { return }
        Start-Sleep -Milliseconds 500
    }
    Write-Log "WARNUNG: Registry $Root\$Name konnte nicht entladen werden (wird beim Neustart frei)."
}

# Benutzerordner: Anzeigename, Registry-Wert (User Shell Folders), Standardordner
$script:ShellFolderMap = @(
    [pscustomobject]@{ Name='Desktop';   Value='Desktop';     Default='Desktop' },
    [pscustomobject]@{ Name='Dokumente'; Value='Personal';    Default='Documents' },
    [pscustomobject]@{ Name='Bilder';    Value='My Pictures'; Default='Pictures' },
    [pscustomobject]@{ Name='Musik';     Value='My Music';    Default='Music' },
    [pscustomobject]@{ Name='Videos';    Value='My Video';    Default='Videos' },
    [pscustomobject]@{ Name='Downloads'; Value='{374DE290-123F-4565-9164-39C4925E467B}'; Default='Downloads' }
)
$script:CloudFolderPatterns = @(
    @('OneDrive*','OneDrive'), @('Dropbox*','Dropbox'), @('Google Drive*','Google Drive'), @('GoogleDrive*','Google Drive'), @('My Drive','Google Drive'),
    @('iCloudDrive','iCloud'), @('iCloud Drive','iCloud'), @('iCloudPhotos','iCloud'), @('iCloud Photos','iCloud'), @('MEGA','MEGA'), @('MEGAsync*','MEGA'),
    @('Nextcloud*','Nextcloud'), @('ownCloud*','ownCloud'), @('pCloud*','pCloud'), @('Box','Box'), @('Box Sync','Box'), @('HiDrive*','HiDrive'),
    @('MagentaCLOUD*','MagentaCLOUD'), @('Tresorit*','Tresorit'), @('Creative Cloud Files*','Adobe Creative Cloud'), @('SynologyDrive*','Synology Drive'),
    @('Proton Drive*','Proton Drive'), @('Seafile*','Seafile'), @('Sync','Sync.com'), @('WEB.DE*','WEB.DE Online-Speicher'), @('GMX*','GMX Cloud')
)
$script:ProfileSystemFolders = @('AppData','Application Data','Anwendungsdaten','Contacts','Kontakte','Cookies','Desktop','Documents','Eigene Dateien','My Documents',
    'Downloads','Favorites','Favoriten','Links','Local Settings','Lokale Einstellungen','Music','Pictures','Videos','NetHood','Netzwerkumgebung','PrintHood',
    'Druckumgebung','Recent','Zuletzt verwendet','Saved Games','Gespeicherte Spiele','Searches','Suchvorgänge','SendTo','Start Menu','Startmenü','Templates',
    'Vorlagen','3D Objects','3D-Objekte','IntelGraphicsProfiles','MicrosoftEdgeBackups','Tracing','ansel')
$script:BrowserMap = @(
    [pscustomobject]@{ Name='Google Chrome';   Sub='AppData\Local\Google\Chrome\User Data';                 Process='chrome' },
    [pscustomobject]@{ Name='Microsoft Edge';  Sub='AppData\Local\Microsoft\Edge\User Data';                Process='msedge' },
    [pscustomobject]@{ Name='Brave';           Sub='AppData\Local\BraveSoftware\Brave-Browser\User Data';   Process='brave' },
    [pscustomobject]@{ Name='Vivaldi';         Sub='AppData\Local\Vivaldi\User Data';                       Process='vivaldi' },
    [pscustomobject]@{ Name='Opera';           Sub='AppData\Roaming\Opera Software\Opera Stable';           Process='opera' },
    [pscustomobject]@{ Name='Opera GX';        Sub='AppData\Roaming\Opera Software\Opera GX Stable';        Process='opera' },
    [pscustomobject]@{ Name='Mozilla Firefox'; Sub='AppData\Roaming\Mozilla\Firefox';                       Process='firefox' },
    [pscustomobject]@{ Name='Thunderbird';     Sub='AppData\Roaming\Thunderbird';                           Process='thunderbird' }
)
$script:BrowserCacheDirs = @('Cache','Code Cache','GPUCache','Service Worker','GrShaderCache','ShaderCache','DawnCache','DawnGraphiteCache','DawnWebGPUCache','cache2','startupCache','Crash Reports','Crashpad')

function Test-PathInside { param([string]$Path, [string]$Parent)
    $p = $Path.TrimEnd('\'); $q = $Parent.TrimEnd('\')
    return ($p -ieq $q -or $p.StartsWith($q + '\', [StringComparison]::OrdinalIgnoreCase))
}
function Get-CloudService { param([string]$Name) foreach ($p in $script:CloudFolderPatterns) { if ($Name -like $p[0]) { return $p[1] } }; return $null }

$script:PlanHints = New-Object 'System.Collections.Generic.List[object]'
function Add-PlanHint { param([string]$Level, [string]$Text)
    # Level: warn (orange) | info (grau)
    $script:PlanHints.Add([pscustomobject]@{ Level = $Level; Text = $Text }); Write-Log $Text
}

function Resolve-OldPath {
    # Registry-Pfad des alten Windows auf die angeschlossene Platte umrechnen (C:\ bzw. %SystemDrive% = alte Platte).
    param([string]$Raw, [string]$OldProfile, [string]$OldRoot)
    if ([string]::IsNullOrWhiteSpace($Raw)) { return $null }
    $p = $Raw.Trim().Trim('"')
    $p = [regex]::Replace($p, '%USERPROFILE%', $OldProfile.Replace('$','$$'), 'IgnoreCase')
    $p = [regex]::Replace($p, '%SystemDrive%', $OldRoot.TrimEnd('\').Replace('$','$$'), 'IgnoreCase')
    if ($p -match '^(?i)C:(\\.*)?$') { $p = $OldRoot.TrimEnd('\') + $Matches[1] }
    return $p.TrimEnd('\')
}

function Get-OldShellFolders { param([string]$OldProfile, [string]$OldRoot)
    $result = @{}
    $hive = Mount-Hive -Root 'HKU' -File (Join-Path $OldProfile 'NTUSER.DAT') -Prefix 'DU_ALT'
    if (-not $hive) { Add-PlanHint 'info' 'Registry des alten Profils nicht ladbar – es werden die Standardordner verwendet.'; return $result }
    try {
        $key = [Microsoft.Win32.Registry]::Users.OpenSubKey("$hive\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders")
        if ($key) {
            try { foreach ($item in $script:ShellFolderMap) { $raw = [string]$key.GetValue($item.Value, $null, 'DoNotExpandEnvironmentNames'); if ($raw) { $result[$item.Name] = Resolve-OldPath -Raw $raw -OldProfile $OldProfile -OldRoot $OldRoot } } }
            finally { $key.Close() }
        }
    } finally { Dismount-Hive -Root 'HKU' -Name $hive }
    return $result
}

function Get-TargetShellFolders { param([string]$Profile, [string]$Sid)
    $result = @{}
    foreach ($item in $script:ShellFolderMap) { $result[$item.Name] = Join-Path $Profile $item.Default }
    $key = $null
    try { $key = [Microsoft.Win32.Registry]::Users.OpenSubKey("$Sid\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders") } catch {}
    if ($key) {
        try {
            foreach ($item in $script:ShellFolderMap) {
                $raw = [string]$key.GetValue($item.Value, $null, 'DoNotExpandEnvironmentNames')
                if ($raw) { $p = [regex]::Replace($raw.Trim('"'), '%USERPROFILE%', $Profile.Replace('$','$$'), 'IgnoreCase'); $result[$item.Name] = [Environment]::ExpandEnvironmentVariables($p).TrimEnd('\') }
            }
        } finally { $key.Close() }
    }
    return $result
}

# ---- Kopieren: Robocopy, danach Ersatzkopie für Cloud-Platzhalter (auf fremder Platte nicht über den Cloud-Dienst lesbar)
if (-not ('DatenumzugFile' -as [type])) {
Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.IO;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;
public static class DatenumzugFile
{
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern SafeFileHandle CreateFile(string lpFileName, uint dwDesiredAccess, uint dwShareMode, IntPtr lpSecurityAttributes, uint dwCreationDisposition, uint dwFlagsAndAttributes, IntPtr hTemplateFile);
    // Öffnet die Datei selbst statt ihres Reparse-Ziels (OPEN_REPARSE_POINT | BACKUP_SEMANTICS): lokal vorhandene Cloud-Dateien
    // einer fremden Platte sind so lesbar, obwohl der Cloud-Dienst dort nicht zuständig ist.
    public static FileStream OpenReparsePoint(string path)
    {
        string p = path.StartsWith(@"\\?\") ? path : @"\\?\" + path;
        SafeFileHandle h = CreateFile(p, 0x80000000, 7, IntPtr.Zero, 3, 0x00200000 | 0x02000000, IntPtr.Zero);
        if (h.IsInvalid) { throw new Win32Exception(Marshal.GetLastWin32Error()); }
        return new FileStream(h, FileAccess.Read, 1 << 20);
    }
}
'@
}

$script:Failures = New-Object 'System.Collections.Generic.List[object]'
$script:Recovered = 0; $script:OnlineSkipped = 0; $script:OnlineMissing = 0

function Copy-OneFileDirect { param([string]$Path, [string]$Dest)
    # Ersatzkopie einer einzelnen Datei (Cloud-Platzhalter). Rückgabe: 'ok' | 'online' | Fehlertext
    try {
        $attr = [int][IO.File]::GetAttributes($Path)
        if ($attr -band (0x1000 -bor 0x40000 -bor 0x400000)) { return 'online' }
        $dir = Split-Path -Parent $Dest
        if (-not (Test-Path -LiteralPath $dir -PathType Container)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        if (Test-Path -LiteralPath $Dest -PathType Leaf) { [IO.File]::SetAttributes($Dest, [IO.FileAttributes]::Normal) }
        $length = ([IO.FileInfo]::new($Path)).Length
        $in = [DatenumzugFile]::OpenReparsePoint($Path)
        try { $out = [IO.File]::Create($Dest); try { $in.CopyTo($out, 1MB) } finally { $out.Dispose() } } finally { $in.Dispose() }
        if (([IO.FileInfo]::new($Dest)).Length -ne $length) { Remove-Item -LiteralPath $Dest -Force -ErrorAction SilentlyContinue; return 'Größe abweichend' }
        [IO.File]::SetLastWriteTimeUtc($Dest, [IO.File]::GetLastWriteTimeUtc($Path))
        return 'ok'
    } catch { return $_.Exception.Message }
}

function Invoke-Copy {
    param([string]$Source, [string]$Target, [string]$Label, [string[]]$ExcludeDirs = @(), [string[]]$FileMasks = @('*'), [switch]$KeepNewer, [switch]$Cloud)
    if (-not (Test-Path -LiteralPath $Source -PathType Container)) { return }
    Write-Log ("Kopiere {0}: {1} -> {2}" -f $Label, $Source, $Target)
    $rcArgs = @($Source, $Target) + $FileMasks + @('/E','/COPY:DAT','/DCOPY:T','/R:1','/W:1','/XJ','/MT:8','/NP','/NFL','/NDL','/NJH')
    if ($script:IsAdmin) { $rcArgs += '/B' }   # Sicherungsmodus: liest auch Dateien mit fremden Rechten
    if ($KeepNewer) { $rcArgs += '/XO' }
    if ($Cloud) { $rcArgs += '/XA:O' }   # reine Online-Dateien (Offline) gar nicht erst versuchen
    $rcArgs += @('/XF','desktop.ini','thumbs.db','NTUSER.DAT*','ntuser.ini','UsrClass.dat*','/XD','$RECYCLE.BIN','System Volume Information')
    if ($Cloud) { $rcArgs += '.*' }
    $rcArgs += @($ExcludeDirs | Where-Object { $_ })
    $failed = @{}
    $ErrorActionPreference = 'Continue'
    & robocopy.exe @rcArgs 2>&1 | ForEach-Object {
        $line = [string]$_
        try { Add-Content -LiteralPath $script:Log -Value $line -Encoding UTF8 } catch {}
        $m = [regex]::Match($line, '\s(\d+) \(0x[0-9A-Fa-f]{8}\)\s+.*?([A-Za-z]:\\.+?)\s*$')
        if ($m.Success) { $failed[$m.Groups[2].Value] = $m.Groups[1].Value }
    }
    $code = $LASTEXITCODE
    $ErrorActionPreference = 'Stop'
    # Fehlgeschlagene Einzeldateien: Cloud-Platzhalter direkt kopieren, reine Online-Dateien bewerten, Rest als Fehler.
    foreach ($path in @($failed.Keys)) {
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { $script:Failures.Add([pscustomobject]@{ Path = $path; Reason = "Robocopy-Fehler $($failed[$path])" }); continue }
        $rel = $path.Substring($Source.TrimEnd('\').Length).TrimStart('\')
        $result = Copy-OneFileDirect -Path $path -Dest (Join-Path $Target $rel)
        if ($result -eq 'ok') { $script:Recovered++ }
        elseif ($result -eq 'online') { if ($Cloud) { $script:OnlineSkipped++ } else { $script:OnlineMissing++; $script:Failures.Add([pscustomobject]@{ Path = $path; Reason = 'nur online beim Cloud-Dienst (keine lokale Kopie)' }) } }
        else { $script:Failures.Add([pscustomobject]@{ Path = $path; Reason = "Robocopy-Fehler $($failed[$path]); Ersatzkopie: $result" }) }
    }
    if ($code -ge 8 -and -not $failed.Count) { $script:Failures.Add([pscustomobject]@{ Path = $Source; Reason = "Robocopy-Code $code" }) }
    Write-Log ("  Robocopy-Code {0}{1}" -f $code, $(if ($failed.Count) { ", $($failed.Count) Datei(en) nachbearbeitet" }))
}

function Get-ProfileExtraItems { param([string]$ProfilePath, [string[]]$SkipPaths = @())
    $folders = @(); $files = @(); $ignored = @()
    foreach ($entry in @(Get-ChildItem -LiteralPath $ProfilePath -Force -ErrorAction SilentlyContinue)) {
        $hiddenOrSystem = [bool]($entry.Attributes -band ([IO.FileAttributes]::Hidden -bor [IO.FileAttributes]::System))
        if ($entry.PSIsContainer) {
            if ($entry.Name -in $script:ProfileSystemFolders -or (Get-CloudService $entry.Name)) { continue }
            if (@($SkipPaths | Where-Object { $_ -and $_.TrimEnd('\') -ieq $entry.FullName.TrimEnd('\') }).Count) { continue }
            if ($entry.Name -like '.*' -or $hiddenOrSystem -or ($entry.Attributes -band [IO.FileAttributes]::ReparsePoint)) { $ignored += $entry.Name; continue }
            $folders += $entry
        } else {
            if ($entry.Name -like 'ntuser*' -or $entry.Name -like 'UsrClass*' -or $entry.Name -in 'desktop.ini','thumbs.db') { continue }
            if ($entry.Name -like '.*' -or $hiddenOrSystem) { $ignored += $entry.Name; continue }
            $files += $entry
        }
    }
    return [pscustomobject]@{ Folders = $folders; Files = $files; Ignored = $ignored }
}

function Get-FolderSize { param([string]$Path, [string[]]$Exclude = @(), [string[]]$ExcludeNames = @())
    # Exclude = volle Pfade (verschachtelte Benutzerordner), ExcludeNames = Ordnernamen an beliebiger Stelle (Browser-Caches)
    $bytes = [int64]0; $count = 0; $base = $Path.TrimEnd('\')
    foreach ($f in @(Get-ChildItem -LiteralPath $Path -Recurse -File -Force -ErrorAction SilentlyContinue)) {
        if ($Exclude.Count -and @($Exclude | Where-Object { $_ -and (Test-PathInside -Path $f.FullName -Parent $_) }).Count) { continue }
        if ($ExcludeNames.Count) {
            $rel = '\' + $f.DirectoryName.Substring([Math]::Min($base.Length, $f.DirectoryName.Length)).TrimStart('\') + '\'
            if (@($ExcludeNames | Where-Object { $rel -like ('*\' + $_ + '\*') }).Count) { continue }
        }
        if ($f.Name -like 'NTUSER.DAT*' -or $f.Name -in 'desktop.ini','thumbs.db') { continue }
        $bytes += $f.Length; $count++
    }
    return [pscustomobject]@{ Bytes = $bytes; Count = $count }
}

# ---- Liste der installierten Programme (gleiche Funktion in WinLiveStick und System-Service-Kit)
function Get-InstalledProgramsText {
    # Klassische Desktop-Programme aus den Uninstall-Schlüsseln (64/32 Bit + nur für den Benutzer installiert) als Text.
    # WindowsRoot leer = laufendes Windows, sonst Offline-Windows (z. B. E:\) – Hives werden kurz geladen (Adminrechte nötig).
    param([string]$WindowsRoot, [string]$ProfilePath, [string]$UserSid, [string]$ToolName)
    $ErrorActionPreference = 'Continue'
    $regExe = Join-Path $env:WINDIR 'System32\reg.exe'
    $mount = { param($root, $file, $prefix)
        if (-not (Test-Path -LiteralPath $file -PathType Leaf -ErrorAction SilentlyContinue)) { return $null }
        $n = '{0}_{1}' -f $prefix, [guid]::NewGuid().ToString('N').Substring(0, 8)
        $null = & $regExe load "$root\$n" $file 2>&1
        if ($LASTEXITCODE -ne 0) { return $null }; return $n }
    $loaded = @(); $entries = @(); $os = ''; $computer = ''
    try {
        $machine = [Microsoft.Win32.Registry]::LocalMachine
        if ($WindowsRoot) {
            $sw = & $mount 'HKLM' (Join-Path $WindowsRoot 'Windows\System32\config\SOFTWARE') 'PL_SW'
            if (-not $sw) { return $null }
            $loaded += ,@('HKLM', $sw); $swPath = $sw
            $sy = & $mount 'HKLM' (Join-Path $WindowsRoot 'Windows\System32\config\SYSTEM') 'PL_SY'
            if ($sy) {
                $loaded += ,@('HKLM', $sy)
                $sel = $machine.OpenSubKey("$sy\Select"); $cs = 1; if ($sel) { try { $cs = [int]$sel.GetValue('Current', 1) } finally { $sel.Close() } }
                $cn = $machine.OpenSubKey(('{0}\ControlSet{1:000}\Control\ComputerName\ComputerName' -f $sy, $cs)); if ($cn) { try { $computer = [string]$cn.GetValue('ComputerName') } finally { $cn.Close() } }
            }
        } else { $swPath = 'SOFTWARE'; $computer = $env:COMPUTERNAME }
        $userPath = $null; $usersKey = $null
        if ($UserSid) { try { $usersKey = [Microsoft.Win32.Registry]::Users.OpenSubKey($UserSid) } catch {} }
        if ($usersKey) { $usersKey.Close(); $userPath = "$UserSid\Software\Microsoft\Windows\CurrentVersion\Uninstall" }
        elseif ($ProfilePath) { $u = & $mount 'HKU' (Join-Path $ProfilePath 'NTUSER.DAT') 'PL_U'; if ($u) { $loaded += ,@('HKU', $u); $userPath = "$u\Software\Microsoft\Windows\CurrentVersion\Uninstall" } }
        $sources = @(@($machine, "$swPath\Microsoft\Windows\CurrentVersion\Uninstall", ''), @($machine, "$swPath\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall", ''))
        if ($userPath) { $sources += ,@([Microsoft.Win32.Registry]::Users, $userPath, ' (nur für diesen Benutzer)') }
        foreach ($src in $sources) {
            $key = $src[0].OpenSubKey($src[1]); if (-not $key) { continue }
            try {
                foreach ($name in $key.GetSubKeyNames()) {
                    $k = $key.OpenSubKey($name); if (-not $k) { continue }
                    try {
                        $dn = ([string]$k.GetValue('DisplayName')).Trim()
                        if (-not $dn -or [string]$k.GetValue('SystemComponent') -eq '1' -or $k.GetValue('ParentKeyName')) { continue }
                        if ([string]$k.GetValue('ReleaseType') -match 'Update|Hotfix' -or $dn -match '^(Security Update|Update for|Hotfix for|Sicherheitsupdate)') { continue }
                        $dm = [regex]::Match([string]$k.GetValue('InstallDate'), '^(\d{4})(0[1-9]|1[0-2])(0[1-9]|[12]\d|3[01])$')
                        $date = if ($dm.Success) { '{0}.{1}.{2}' -f $dm.Groups[3].Value, $dm.Groups[2].Value, $dm.Groups[1].Value } else { '' }
                        $entries += [pscustomobject]@{ Name = $dn + $src[2]; Version = ([string]$k.GetValue('DisplayVersion')).Trim(); Publisher = ([string]$k.GetValue('Publisher')).Trim(); Date = $date }
                    } finally { $k.Close() }
                }
            } finally { $key.Close() }
        }
        $nt = $machine.OpenSubKey("$swPath\Microsoft\Windows NT\CurrentVersion")
        if ($nt) {
            try {
                $os = [string]$nt.GetValue('ProductName'); $build = [string]$nt.GetValue('CurrentBuild')
                if ([int]("0$build") -ge 22000) { $os = $os -replace 'Windows 10', 'Windows 11' }
                $os = ('{0} {1} (Build {2})' -f $os, [string]$nt.GetValue('DisplayVersion'), $build).Replace('  ', ' ')
            } finally { $nt.Close() }
        }
    } finally {
        foreach ($h in $loaded) {
            for ($i = 0; $i -lt 6; $i++) { [gc]::Collect(); [gc]::WaitForPendingFinalizers(); $null = & $regExe unload "$($h[0])\$($h[1])" 2>&1; if ($LASTEXITCODE -eq 0) { break }; Start-Sleep -Milliseconds 500 }
        }
    }
    $entries = @($entries | Sort-Object Name, Version -Unique)
    $runtimePattern = 'Visual C\+\+|\.NET (Framework|Runtime|Desktop Runtime)|Redistributable|\bRuntime\b|WebView2|Edge Update|Update Health|Windows SDK|Treiber|Driver|Chipset|Realtek|Intel\(R\)|Intel®|NVIDIA (Grafiktreiber|Graphics Driver|PhysX|HD Audio|FrameView|USBC)|AMD (Chipset|Software)|Vulkan|DirectX|Bonjour|Apple Mobile Device Support|Apple Software Update|Teams Machine-Wide|GameInput|PC Health Check|PC-Integritätsprüfung|Windows-Treiberpaket|Windows Driver Package'
    $programs = @($entries | Where-Object { $_.Name -notmatch $runtimePattern })
    $runtime = @($entries | Where-Object { $_.Name -match $runtimePattern })
    $cut = { param($t, $n) if ($t.Length -gt $n) { $t.Substring(0, $n - 1) + '…' } else { $t } }
    $format = { param($e) '{0,-58} {1,-20} {2,-30} {3}' -f (& $cut $e.Name 58), (& $cut $e.Version 20), (& $cut $e.Publisher 30), $e.Date }
    $lines = New-Object 'System.Collections.Generic.List[string]'
    $lines.Add(('Installierte Programme – alter PC {0}' -f $(if ($computer) { $computer } else { '(Name unbekannt)' })))
    if ($os) { $lines.Add("Windows: $os") }
    if ($ProfilePath) { $lines.Add(('Benutzerkonto: {0}' -f (Split-Path -Leaf $ProfilePath))) }
    $lines.Add(('Erstellt am {0:dd.MM.yyyy HH:mm} mit {1}' -f (Get-Date), $ToolName))
    $lines.Add('Hinweis: Diese Programme müssen auf dem neuen PC bei Bedarf neu installiert werden. Lizenzschlüssel und Zugangsdaten beim Kunden erfragen.')
    $lines.Add('')
    $lines.Add(('PROGRAMME ({0})' -f $programs.Count))
    $lines.Add(('{0,-58} {1,-20} {2,-30} {3}' -f 'Name', 'Version', 'Hersteller', 'installiert'))
    $lines.Add(('-' * 122))
    foreach ($e in $programs) { $lines.Add((& $format $e)) }
    $lines.Add('')
    $lines.Add(('LAUFZEITBIBLIOTHEKEN, TREIBER UND HILFSPROGRAMME ({0}) – werden meist automatisch bzw. mit den Programmen installiert' -f $runtime.Count))
    $lines.Add(('-' * 122))
    foreach ($e in $runtime) { $lines.Add((& $format $e)) }
    return ($lines -join "`r`n")
}

# ---------------------------------------------------------------------------
# Ablauf: Plan erstellen (Worker "Plan") und Daten kopieren (Worker "Copy")
# ---------------------------------------------------------------------------
function Get-OldDiskCandidates {
    # Laufwerke mit Ordner "Users" außer dem Windows-Laufwerk dieses PCs.
    $systemRoot = [IO.Path]::GetPathRoot($env:WINDIR).TrimEnd('\')
    $result = @()
    foreach ($d in @(Get-PSDrive -PSProvider FileSystem -ErrorAction SilentlyContinue)) {
        if (-not $d.Root -or $d.Root.TrimEnd('\') -ieq $systemRoot) { continue }
        if (-not (Test-Path -LiteralPath (Join-Path $d.Root 'Users') -PathType Container -ErrorAction SilentlyContinue)) { continue }
        $label = ''; $size = [int64]0; $free = [int64]0
        try { $info = [IO.DriveInfo]::new($d.Root); $label = $info.VolumeLabel; $size = $info.TotalSize; $free = $info.AvailableFreeSpace } catch {}
        $hasWin = Test-Path -LiteralPath (Join-Path $d.Root 'Windows\System32\config\SOFTWARE') -ErrorAction SilentlyContinue
        $result += [pscustomobject]@{ Root = $d.Root.TrimEnd('\') + '\'; Label = $label; Size = $size; Free = $free; HasWindows = [bool]$hasWin }
    }
    return $result
}

function Get-OldProfiles { param([string]$OldRoot)
    $excluded = @('Public','Default','Default User','All Users','defaultuser0','Öffentlich')
    $result = @()
    foreach ($p in @(Get-ChildItem -LiteralPath (Join-Path $OldRoot 'Users') -Directory -Force -ErrorAction SilentlyContinue)) {
        if ($p.Name -in $excluded -or ($p.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $p.Name -like 'defaultuser*') { continue }
        $nt = Join-Path $p.FullName 'NTUSER.DAT'
        $last = $null; if (Test-Path -LiteralPath $nt) { try { $last = (Get-Item -LiteralPath $nt -Force).LastWriteTime } catch {} }
        $result += [pscustomobject]@{ Name = $p.Name; Path = $p.FullName.TrimEnd('\'); LastUsed = $last }
    }
    return @($result | Sort-Object @{ Expression = { if ($_.LastUsed) { $_.LastUsed } else { [datetime]::MinValue } }; Descending = $true })
}

function New-TransferPlan { param([string]$OldRoot, [string]$OldProfile, [string]$TargetProfile, [string]$TargetSid)
    $script:PlanHints.Clear()
    Write-Log "Plan: $OldProfile -> $TargetProfile"
    Write-Status -Text 'Benutzerordner des alten PCs werden gelesen …'
    $targetFolders = Get-TargetShellFolders -Profile $TargetProfile -Sid $TargetSid
    $oldFolders = Get-OldShellFolders -OldProfile $OldProfile -OldRoot $OldRoot
    $cloudFolders = @(Get-ChildItem -LiteralPath $OldProfile -Directory -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -notlike '.*' -and (Get-CloudService $_.Name) } | ForEach-Object { [pscustomobject]@{ Name = $_.Name; Path = $_.FullName.TrimEnd('\'); Service = Get-CloudService $_.Name } })
    $plan = New-Object 'System.Collections.Generic.List[object]'
    $newItem = { param($Kind, $Label, $Source, $Target, $Exclude, $Cloud, $KeepNewer, $Masks)
        [pscustomobject]@{ Kind = $Kind; Label = $Label; Source = $Source; Target = $Target; Exclude = [string[]]@($Exclude | Where-Object { $_ }); Cloud = [bool]$Cloud; KeepNewer = [bool]$KeepNewer; Masks = [string[]]@($Masks); Bytes = [int64]0; Count = 0 } }
    $sources = @{}   # Name -> Liste der Quellordner (Standardordner + ggf. verschobener Ordner)
    foreach ($item in $script:ShellFolderMap) {
        $list = @(); $default = Join-Path $OldProfile $item.Default
        if (Test-Path -LiteralPath $default -PathType Container) { $list += $default.TrimEnd('\') }
        $redir = $oldFolders[$item.Name]
        if ($redir -and $redir -ine $default.TrimEnd('\') -and $redir -ine $OldProfile) {
            if (Test-Path -LiteralPath $redir -PathType Container) { $list += $redir; Add-PlanHint 'info' "Am alten PC verschoben: $($item.Name) -> $redir (wird mit übernommen)" }
            else { Add-PlanHint 'warn' "HINWEIS: $($item.Name) lag am alten PC unter $redir – auf dieser Platte nicht gefunden (anderes Laufwerk?). Bitte von Hand prüfen." }
        }
        $sources[$item.Name] = $list
    }
    $allSources = @($sources.Values | ForEach-Object { $_ })
    foreach ($item in $script:ShellFolderMap) {
        foreach ($src in $sources[$item.Name]) {
            # Andere Benutzerordner, die IN diesem Ordner liegen (Downloads\Music), und Cloud-Ordner nur einmal kopieren.
            $exclude = @($allSources | Where-Object { $_ -ine $src -and (Test-PathInside -Path $_ -Parent $src) }) + @($cloudFolders | Where-Object { $_.Path -ine $src -and (Test-PathInside -Path $_.Path -Parent $src) } | ForEach-Object { $_.Path })
            $inCloud = @($cloudFolders | Where-Object { Test-PathInside -Path $src -Parent $_.Path }) | Select-Object -First 1
            $plan.Add((& $newItem 'folder' $item.Name $src $targetFolders[$item.Name] $exclude ([bool]$inCloud) $false @('*')))
        }
    }
    $cloudTargetBase = Join-Path $targetFolders['Desktop'] 'Cloud-Daten vom alten PC'
    foreach ($c in $cloudFolders) {
        $inner = @($allSources | Where-Object { Test-PathInside -Path $_ -Parent $c.Path })
        $newCloud = Join-Path $TargetProfile $c.Name
        $target = if (Test-Path -LiteralPath $newCloud -PathType Container) { $newCloud } else { Join-Path $cloudTargetBase $c.Name }
        $plan.Add((& $newItem 'cloud' "Cloud $($c.Service) (nur lokale Dateien)" $c.Path $target $inner $true $true @('*')))
    }
    $extra = Get-ProfileExtraItems -ProfilePath $OldProfile -SkipPaths (@($allSources) + @($cloudFolders | ForEach-Object { $_.Path }))
    foreach ($dir in $extra.Folders) { $plan.Add((& $newItem 'extra' "eigener Ordner $($dir.Name)" $dir.FullName (Join-Path $TargetProfile $dir.Name) @() $false $false @('*'))) }
    $outlookSrc = Join-Path $OldProfile 'AppData\Local\Microsoft\Outlook'
    $pst = @(Get-ChildItem -LiteralPath $outlookSrc -Filter '*.pst' -Recurse -File -Force -ErrorAction SilentlyContinue)
    $pstTarget = Join-Path $targetFolders['Dokumente'] 'Outlook-Dateien'
    if ($pst.Count) { $plan.Add((& $newItem 'pst' 'Outlook-Datendateien (PST)' $outlookSrc $pstTarget @() $false $false @('*.pst'))) }
    $browsers = @($script:BrowserMap | Where-Object { Test-Path -LiteralPath (Join-Path $OldProfile $_.Sub) -PathType Container })
    foreach ($b in $browsers) { $plan.Add((& $newItem 'browser' "Profil $($b.Name)" (Join-Path $OldProfile $b.Sub) (Join-Path $TargetProfile $b.Sub) $script:BrowserCacheDirs $false $false @('*'))) }

    # Größen (Cloud-Ordner nicht: dort zählen nur lokal vorhandene Dateien)
    $items = $plan.ToArray()
    for ($i = 0; $i -lt $items.Count; $i++) {
        $p = $items[$i]
        if ($p.Kind -eq 'cloud') { continue }
        Write-Status -Text ('Größe wird ermittelt: {0}' -f $p.Label) -Index ($i + 1) -Count $items.Count
        $size = if ($p.Kind -eq 'browser') { Get-FolderSize -Path $p.Source -ExcludeNames $script:BrowserCacheDirs }
                elseif ($p.Kind -eq 'pst') { [pscustomobject]@{ Bytes = [int64](($pst | Measure-Object Length -Sum).Sum); Count = $pst.Count } }
                else { Get-FolderSize -Path $p.Source -Exclude $p.Exclude }
        $p.Bytes = [int64]$size.Bytes; $p.Count = [int]$size.Count
    }
    $looseBytes = [int64](($extra.Files | Measure-Object Length -Sum).Sum)
    foreach ($c in $cloudFolders) { Add-PlanHint 'warn' ("Cloud-Speicher {0} ({1}): auf diesem PC beim Dienst anmelden – dort liegen auch die Dateien, die am alten PC nur online waren." -f $c.Service, $c.Path) }
    foreach ($name in 'Desktop','Dokumente','Bilder') { $t = $targetFolders[$name]; if (@($script:CloudFolderPatterns | Where-Object { $t -like ('*\' + $_[0] + '\*') }).Count) { Add-PlanHint 'warn' ("{0} liegt auf diesem PC in der Cloud ({1}) – die Daten werden dorthin hochgeladen." -f $name, $t) } }
    if ($extra.Ignored.Count) { Add-PlanHint 'info' ("Nicht übernommen (versteckt, System oder beginnt mit '.'): {0}" -f ($extra.Ignored -join ', ')) }
    $freeRoot = [IO.Path]::GetPathRoot($TargetProfile); $freeBytes = [int64]0
    try { $freeBytes = [int64]([IO.DriveInfo]::new($freeRoot)).AvailableFreeSpace } catch {}
    foreach ($p in $items) { Write-Log ("  {0,-38} {1,10}  {2}" -f $p.Label, $(if ($p.Cloud) { '(lokal)' } else { Format-Size $p.Bytes }), $p.Target) }
    return [pscustomobject]@{
        OldRoot = $OldRoot; OldProfile = $OldProfile; TargetProfile = $TargetProfile; TargetSid = $TargetSid
        Items = $items; LooseFiles = [string[]]@($extra.Files | ForEach-Object { $_.FullName }); LooseBytes = $looseBytes
        Hints = $script:PlanHints.ToArray(); CloudServices = [string[]]@($cloudFolders | ForEach-Object { $_.Service })
        PstCount = $pst.Count; PstTarget = $pstTarget; OutlookSrc = $outlookSrc
        Browsers = @($browsers | ForEach-Object { [pscustomobject]@{ Name = $_.Name; Process = $_.Process } })
        DesktopTarget = $targetFolders['Desktop']; FreeRoot = $freeRoot; FreeBytes = $freeBytes
        WithProfiles = $false; LogDir = $script:LogDir; ResultFile = (Join-Path $script:LogDir 'ergebnis.json')
    }
}

function Invoke-Transfer { param($Plan)
    $start = Get-Date
    $items = @($Plan.Items | Where-Object { $_ -and ($_.Kind -ne 'browser' -or $Plan.WithProfiles) })
    $total = [int64]$Plan.LooseBytes; foreach ($p in $items) { $total += [int64]$p.Bytes }
    $count = $items.Count + 1
    Write-Log "=== $($script:ToolName): Datenumzug gestartet ==="
    Write-Log ("Von {0} nach {1}; Browser-/Mailprofile: {2}" -f $Plan.OldProfile, $Plan.TargetProfile, $(if ($Plan.WithProfiles) { 'ja' } else { 'nein' }))
    $done = [int64]0
    for ($i = 0; $i -lt $items.Count; $i++) {
        $p = $items[$i]
        Write-Status -Text $p.Label -Index ($i + 1) -Count $count -Done $done -ItemBytes ([int64]$p.Bytes) -Total $total
        Invoke-Copy -Source $p.Source -Target $p.Target -Label $p.Label -ExcludeDirs @($p.Exclude) -FileMasks @($p.Masks) -KeepNewer:([bool]$p.KeepNewer) -Cloud:([bool]$p.Cloud)
        $done += [int64]$p.Bytes
    }
    Write-Status -Text 'Lose Dateien und Programmliste' -Index $count -Count $count -Done $done -ItemBytes ([int64]$Plan.LooseBytes) -Total $total
    foreach ($path in @($Plan.LooseFiles)) {
        if (-not $path) { continue }
        $dest = Join-Path $Plan.TargetProfile (Split-Path -Leaf $path)
        try { Copy-Item -LiteralPath $path -Destination $dest -Force -ErrorAction Stop }
        catch { $r = Copy-OneFileDirect -Path $path -Dest $dest; if ($r -eq 'ok') { $script:Recovered++ } else { $script:Failures.Add([pscustomobject]@{ Path = $path; Reason = $r }) } }
    }
    $notes = New-Object 'System.Collections.Generic.List[object]'
    $note = { param($level, $text) $notes.Add([pscustomobject]@{ Level = $level; Text = $text }); Write-Log $text }
    $ost = @(Get-ChildItem -LiteralPath $Plan.OutlookSrc -Filter '*.ost' -Recurse -File -Force -ErrorAction SilentlyContinue)
    if ($ost.Count) { Write-Log ("Outlook: {0} OST-Datei(en) nicht übernommen (Zwischenspeicher – das Postfach wird nach der Anmeldung in Outlook neu geladen)." -f $ost.Count) }

    Write-Log 'Erstelle Liste der installierten Programme …'
    $listFile = Join-Path $Plan.DesktopTarget 'Installierte Programme (alter PC).txt'
    $text = $null
    if (Test-Path -LiteralPath (Join-Path $Plan.OldRoot 'Windows\System32\config\SOFTWARE') -ErrorAction SilentlyContinue) { $text = Get-InstalledProgramsText -WindowsRoot $Plan.OldRoot -ProfilePath $Plan.OldProfile -ToolName $script:ToolName }
    if ($text) {
        if (-not (Test-Path -LiteralPath $Plan.DesktopTarget)) { New-Item -ItemType Directory -Path $Plan.DesktopTarget -Force | Out-Null }
        [IO.File]::WriteAllText($listFile, $text, (New-Object Text.UTF8Encoding($true)))
        Copy-Item -LiteralPath $listFile -Destination $script:LogDir -Force
        Write-Log "Programmliste: $listFile"
    } else { $listFile = $null; & $note 'warn' 'Programmliste nicht möglich (keine Windows-Installation bzw. Registry nicht ladbar).' }

    Write-Log '=== Ergebnis ==='
    $duration = (Get-Date) - $start
    Write-Log ("Dauer: {0:hh\:mm\:ss}" -f $duration)
    if ($script:Recovered) { & $note 'info' ("{0} Cloud-Datei(en) direkt kopiert (lokal vorhanden)." -f $script:Recovered) }
    if ($script:OnlineSkipped) { & $note 'info' ("{0} Datei(en) in Cloud-Ordnern waren nur online – sie kommen nach der Anmeldung beim Cloud-Dienst." -f $script:OnlineSkipped) }
    $failFile = $null
    if ($script:Failures.Count) {
        $failFile = Join-Path $script:LogDir 'Fehlerliste.txt'
        [IO.File]::WriteAllLines($failFile, [string[]]@($script:Failures | ForEach-Object { '{0} | {1}' -f $_.Path, $_.Reason }), (New-Object Text.UTF8Encoding($true)))
        Write-Log ("ACHTUNG: {0} Datei(en) nicht übernommen – Liste: {1}" -f $script:Failures.Count, $failFile)
    } else { Write-Log 'Alle Dateien wurden übernommen.' }
    foreach ($s in @($Plan.CloudServices | Select-Object -Unique)) { if ($s) { & $note 'warn' ("Nicht vergessen: beim Cloud-Dienst {0} anmelden." -f $s) } }
    if ([int]$Plan.PstCount) { & $note 'warn' ("Outlook: PST-Dateien liegen in {0} – in Outlook über Datei > Kontoeinstellungen > Datendateien einbinden." -f $Plan.PstTarget) }
    if ($Plan.WithProfiles -and @($Plan.Browsers).Count) { & $note 'warn' 'Browser: gespeicherte Passwörter (außer Firefox) über die Browser-Synchronisierung bzw. das Konto des Kunden übernehmen.' }
    Write-Log "Protokoll: $($script:Log)"
    return [pscustomobject]@{ Error = $null; Duration = ('{0:hh\:mm\:ss}' -f $duration); Recovered = $script:Recovered; OnlineSkipped = $script:OnlineSkipped
        FailureCount = $script:Failures.Count; FailFile = $failFile; ListFile = $listFile; Notes = $notes.ToArray() }
}

# ---- Worker-Prozesse (unsichtbar, vom Fenster gestartet)
if ($Mode -eq 'Plan') {
    $job = Read-JsonFile $DataFile
    Initialize-Log $job.LogDir
    try {
        $plan = New-TransferPlan -OldRoot $job.OldRoot -OldProfile $job.OldProfile -TargetProfile $job.TargetProfile -TargetSid $job.TargetSid
        Write-JsonFile -Path $job.OutFile -Object $plan
        exit 0
    } catch {
        Write-Log ("FEHLER (Plan): {0}" -f $_.Exception.Message)
        [IO.File]::WriteAllText($job.OutFile + '.err', $_.Exception.Message, (New-Object Text.UTF8Encoding($false)))
        exit 1
    }
}
if ($Mode -eq 'Copy') {
    $plan = Read-JsonFile $DataFile
    Initialize-Log $plan.LogDir
    try { $result = Invoke-Transfer -Plan $plan }
    catch {
        Write-Log ("FEHLER: {0}" -f $_.Exception.Message)
        $result = [pscustomobject]@{ Error = $_.Exception.Message; Duration = ''; Recovered = $script:Recovered; OnlineSkipped = $script:OnlineSkipped; FailureCount = $script:Failures.Count; FailFile = $null; ListFile = $null; Notes = @() }
    }
    Write-JsonFile -Path $plan.ResultFile -Object $result
    exit 0
}

# ===========================================================================
# Oberfläche (heller Stil wie System-Service-Kit 1.17: Karten, Pillen-Knöpfe, Ablauf-Menü links)
# ===========================================================================
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
if (-not ('DatenumzugUi.Native' -as [type])) {
    try { Add-Type -Namespace DatenumzugUi -Name Native -MemberDefinition '[System.Runtime.InteropServices.DllImport("user32.dll")] public static extern bool SetProcessDPIAware();' } catch {}
}
try { [void][DatenumzugUi.Native]::SetProcessDPIAware() } catch {}
[Windows.Forms.Application]::EnableVisualStyles()

# Grundmaß 1040 x 680 (Pixel bei 100 %); skaliert nach Bildschirm-DPI, aber nie größer als der Arbeitsbereich.
$probe = [Drawing.Graphics]::FromHwnd([IntPtr]::Zero); $dpiScale = $probe.DpiX / 96; $probe.Dispose()
$work = [Windows.Forms.Screen]::PrimaryScreen.WorkingArea
$script:Scale = [Math]::Min($dpiScale, [Math]::Min(($work.Width - 30) / 1060, ($work.Height - 30) / 735))
$script:FontScale = $script:Scale / $dpiScale
function Get-Px { param([double]$Value) [int][Math]::Round($Value * $script:Scale) }
function Get-Pf { param([double]$Value) [float]($Value * $script:Scale) }
$script:FontCache = @{}
function Get-UiFont { param([string]$Name = 'Segoe UI', [double]$Size = 10, [string]$Style = 'Regular')
    $key = "$Name|$Size|$Style"
    if (-not $script:FontCache.ContainsKey($key)) { $script:FontCache[$key] = [Drawing.Font]::new($Name, [float]($Size * $script:FontScale), [Drawing.FontStyle]$Style) }
    return $script:FontCache[$key]
}
function Get-UiColor { param([string]$Hex, [int]$Alpha = 255) $c = [Drawing.ColorTranslator]::FromHtml($Hex); if ($Alpha -lt 255) { [Drawing.Color]::FromArgb($Alpha, $c) } else { $c } }
$script:Col = @{
    Text = Get-UiColor '#12324F'; Muted = Get-UiColor '#5B7089'; Blue = Get-UiColor '#1F74DA'; Green = Get-UiColor '#1A8F4C'
    Red = Get-UiColor '#C8372D'; Orange = Get-UiColor '#B86A00'; Line = Get-UiColor '#D6E1EE'; Soft = Get-UiColor '#F4F8FC'
    Hover = Get-UiColor '#EAF3FE'; Sel = Get-UiColor '#E1EEFF'; White = [Drawing.Color]::White
}

# ---- Zeichenhilfen
function New-RoundedPath {
    # Abgerundetes Rechteck (Radius = halbe Höhe ergibt eine Pille).
    param([Drawing.RectangleF]$Rect, [float]$Radius)
    $path = [Drawing.Drawing2D.GraphicsPath]::new()
    $diameter = [float][Math]::Min($Radius * 2, [Math]::Min($Rect.Width, $Rect.Height))
    if ($diameter -lt 1) { $path.AddRectangle($Rect); return $path }
    $path.AddArc($Rect.X, $Rect.Y, $diameter, $diameter, 180, 90)
    $path.AddArc($Rect.Right - $diameter, $Rect.Y, $diameter, $diameter, 270, 90)
    $path.AddArc($Rect.Right - $diameter, $Rect.Bottom - $diameter, $diameter, $diameter, 0, 90)
    $path.AddArc($Rect.X, $Rect.Bottom - $diameter, $diameter, $diameter, 90, 90)
    $path.CloseFigure()
    return $path
}
function Write-UiText {
    param([Drawing.Graphics]$Graphics, [string]$Text, [Drawing.Font]$Font, [Drawing.Color]$Color, [float]$X, [float]$Y, [float]$Width, [float]$Height, [string]$Align = 'Near', [string]$VAlign = 'Center', [switch]$Wrap)
    $format = [Drawing.StringFormat]::new(); $format.Alignment = [Drawing.StringAlignment]$Align; $format.LineAlignment = [Drawing.StringAlignment]$VAlign
    $format.Trimming = [Drawing.StringTrimming]::EllipsisCharacter; if (-not $Wrap) { $format.FormatFlags = [Drawing.StringFormatFlags]::NoWrap }
    $Graphics.TextRenderingHint = [Drawing.Text.TextRenderingHint]::AntiAlias
    $brush = [Drawing.SolidBrush]::new($Color)
    try { $Graphics.DrawString($Text, $Font, $brush, [Drawing.RectangleF]::new($X, $Y, $Width, $Height), $format) } finally { $brush.Dispose(); $format.Dispose() }
}
function Set-ControlDoubleBuffered { param([Windows.Forms.Control]$Control)
    try { [Windows.Forms.Control].GetProperty('DoubleBuffered', [Reflection.BindingFlags]'NonPublic,Instance').SetValue($Control, $true, $null) } catch {}
}
function Invoke-PillPaint {
    # Gewölbte Glanzleiste (Knöpfe): glass (auf dem blauen Kopf), blue, green, grey.
    param([Drawing.Graphics]$Graphics, [int]$Width, [int]$Height, [string]$Style, [bool]$Hover)
    $Graphics.SmoothingMode = [Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $rect = [Drawing.RectangleF]::new(1, 1, [float]($Width - 3), [float]($Height - 3))
    if ($rect.Width -lt 4 -or $rect.Height -lt 4) { return }
    $path = New-RoundedPath -Rect $rect -Radius ($rect.Height / 2)
    $brushRect = [Drawing.RectangleF]::new($rect.X, $rect.Y - 1, $rect.Width, $rect.Height + 2)
    if ($Style -eq 'glass') {
        $top = if ($Hover) { 105 } else { 66 }; $bottom = if ($Hover) { 45 } else { 23 }
        $brush = [Drawing.Drawing2D.LinearGradientBrush]::new($brushRect, [Drawing.Color]::FromArgb($top, 255, 255, 255), [Drawing.Color]::FromArgb($bottom, 255, 255, 255), [float]90)
    } else {
        $hex = switch ($Style) { 'green' { @('#7EF0A8','#2FC46E','#1FA85A','#27B965') } 'grey' { @('#F3F7FC','#D6E0EC','#C8D4E3','#D2DCE8') } 'off' { @('#F1F4F8','#E3E9F0','#DCE3EB','#E2E8EF') } default { @('#6CC4FF','#2F8FF0','#1F74DA','#2A86EE') } }
        $colors = [Drawing.Color[]]@($hex | ForEach-Object {
            $c = [Drawing.ColorTranslator]::FromHtml($_)
            if ($Hover) { [Drawing.Color]::FromArgb(255, [int]($c.R + (255 - $c.R) * 0.18), [int]($c.G + (255 - $c.G) * 0.18), [int]($c.B + (255 - $c.B) * 0.18)) } else { $c }
        })
        $brush = [Drawing.Drawing2D.LinearGradientBrush]::new($brushRect, $colors[0], $colors[3], [float]90)
        $blend = [Drawing.Drawing2D.ColorBlend]::new(4); $blend.Colors = $colors; $blend.Positions = [single[]]@(0, 0.48, 0.52, 1); $brush.InterpolationColors = $blend
    }
    $borderColor = if ($Style -in 'grey','off') { [Drawing.Color]::FromArgb(150, 160, 178, 200) } else { [Drawing.Color]::FromArgb(120, 255, 255, 255) }
    $border = [Drawing.Pen]::new($borderColor, [float]1)
    $shine = [Drawing.Pen]::new([Drawing.Color]::FromArgb(175, 255, 255, 255), [float]1)
    try {
        $Graphics.FillPath($brush, $path)
        $Graphics.DrawPath($border, $path)
        $Graphics.DrawLine($shine, [float]($rect.X + $rect.Height / 2), [float]($rect.Y + 1.5), [float]($rect.Right - $rect.Height / 2), [float]($rect.Y + 1.5))
    } finally { $brush.Dispose(); $border.Dispose(); $shine.Dispose(); $path.Dispose() }
}
function Invoke-PillButtonPaint {
    param([Windows.Forms.Control]$Control, [Drawing.Graphics]$Graphics)
    $state = $script:PillButtonState[$Control.Name]
    $w = $Control.ClientSize.Width; $h = $Control.ClientSize.Height
    $enabled = $Control.Enabled
    $style = if ($enabled) { $state.Style } else { 'off' }
    Invoke-PillPaint -Graphics $Graphics -Width $w -Height $h -Style $style -Hover ($state.Hover -and $enabled)
    $font = $Control.Font
    $Graphics.TextRenderingHint = [Drawing.Text.TextRenderingHint]::AntiAlias
    $textWidth = $Graphics.MeasureString($state.Text, $font, [Drawing.PointF]::new(0, 0), [Drawing.StringFormat]::GenericTypographic).Width
    $ink = if (-not $enabled) { Get-UiColor '#8A9BB0' } elseif ($style -eq 'grey') { $script:Col.Text } else { [Drawing.Color]::White }
    $icon = [float]($h * 0.40); $gap = [float]($h * 0.22)
    $total = [float]($textWidth + $(if ($state.Icon) { $icon + $gap } else { 0 }))
    $x = [float][Math]::Max($h * 0.4, ($w - $total) / 2)
    if ($state.Icon) {
        $iy = [float](($h - $icon) / 2)
        $pen = [Drawing.Pen]::new($ink, [float][Math]::Max(1.5, $h * 0.05)); $pen.StartCap = 'Round'; $pen.EndCap = 'Round'; $pen.LineJoin = 'Round'
        $fill = [Drawing.SolidBrush]::new($ink)
        try {
            $px = { param([double]$a) [float]($x + $icon * $a) }; $py = { param([double]$a) [float]($iy + $icon * $a) }
            switch ($state.Icon) {
                'play' { $Graphics.FillPolygon($fill, [Drawing.PointF[]]@([Drawing.PointF]::new((& $px 0.15), (& $py 0.02)), [Drawing.PointF]::new((& $px 0.95), (& $py 0.5)), [Drawing.PointF]::new((& $px 0.15), (& $py 0.98)))) }
                'next' { $Graphics.DrawLines($pen, [Drawing.PointF[]]@([Drawing.PointF]::new((& $px 0.3), (& $py 0.1)), [Drawing.PointF]::new((& $px 0.75), (& $py 0.5)), [Drawing.PointF]::new((& $px 0.3), (& $py 0.9)))) }
                'back' { $Graphics.DrawLines($pen, [Drawing.PointF[]]@([Drawing.PointF]::new((& $px 0.7), (& $py 0.1)), [Drawing.PointF]::new((& $px 0.25), (& $py 0.5)), [Drawing.PointF]::new((& $px 0.7), (& $py 0.9)))) }
                'check' { $Graphics.DrawLines($pen, [Drawing.PointF[]]@([Drawing.PointF]::new((& $px 0.08), (& $py 0.52)), [Drawing.PointF]::new((& $px 0.38), (& $py 0.82)), [Drawing.PointF]::new((& $px 0.95), (& $py 0.15)))) }
                'refresh' {
                    $Graphics.DrawArc($pen, (& $px 0.08), (& $py 0.08), [float]($icon * 0.84), [float]($icon * 0.84), [float]200, [float]290)
                    $Graphics.DrawLines($pen, [Drawing.PointF[]]@([Drawing.PointF]::new((& $px 0.02), (& $py 0.12)), [Drawing.PointF]::new((& $px 0.1), (& $py 0.42)), [Drawing.PointF]::new((& $px 0.4), (& $py 0.34))))
                }
                'folder' {
                    $p = [Drawing.Drawing2D.GraphicsPath]::new()
                    $p.AddLines([Drawing.PointF[]]@([Drawing.PointF]::new((& $px 0), (& $py 0.12)), [Drawing.PointF]::new((& $px 0.38), (& $py 0.12)), [Drawing.PointF]::new((& $px 0.48), (& $py 0.26)), [Drawing.PointF]::new((& $px 1), (& $py 0.26)), [Drawing.PointF]::new((& $px 1), (& $py 0.9)), [Drawing.PointF]::new((& $px 0), (& $py 0.9))))
                    $p.CloseFigure(); $Graphics.DrawPath($pen, $p); $p.Dispose()
                }
                'doc' {
                    $Graphics.DrawRectangle($pen, (& $px 0.14), (& $py 0), [float]($icon * 0.72), [float]$icon)
                    foreach ($line in 0.3, 0.52, 0.74) { $Graphics.DrawLine($pen, (& $px 0.3), (& $py $line), (& $px 0.7), (& $py $line)) }
                }
            }
        } finally { $pen.Dispose(); $fill.Dispose() }
        $x += $icon + $gap
    }
    Write-UiText -Graphics $Graphics -Text $state.Text -Font $font -Color $ink -X $x -Y 0 -Width ([float]($w - $x)) -Height ([float]$h)
}
$script:PillButtonState = @{}
function New-PillButton {
    param([Windows.Forms.Control]$Parent, [string]$Name, [string]$Text, [string]$Style, [string]$Icon, [double]$X, [double]$Y, [double]$Width, [double]$Height = 44, [double]$FontSize = 11)
    $button = [Windows.Forms.Label]::new(); $button.Name = $Name; $button.Text = ''; $button.Location = [Drawing.Point]::new((Get-Px $X), (Get-Px $Y)); $button.Size = [Drawing.Size]::new((Get-Px $Width), (Get-Px $Height))
    $button.BackColor = if ($Parent -is [Windows.Forms.Form]) { [Drawing.Color]::Transparent } else { $Parent.BackColor }
    $button.Cursor = [Windows.Forms.Cursors]::Hand; $button.Font = Get-UiFont 'Segoe UI Semibold' $FontSize
    $script:PillButtonState[$Name] = @{ Style = $Style; Icon = $Icon; Text = $Text; Hover = $false }
    Set-ControlDoubleBuffered $button
    $button.Add_Paint({ param($ctl, $ev) Invoke-PillButtonPaint -Control $ctl -Graphics $ev.Graphics })
    $button.Add_MouseEnter({ $script:PillButtonState[$this.Name].Hover = $true; $this.Invalidate() })
    $button.Add_MouseLeave({ $script:PillButtonState[$this.Name].Hover = $false; $this.Invalidate() })
    $button.Add_EnabledChanged({ $this.Invalidate() })
    $Parent.Controls.Add($button)
    return $button
}
function Set-PillButton { param([Windows.Forms.Control]$Button, [string]$Text, [string]$Style, [string]$Icon, [object]$Enabled)
    $state = $script:PillButtonState[$Button.Name]
    if ($PSBoundParameters.ContainsKey('Text')) { $state.Text = $Text }
    if ($PSBoundParameters.ContainsKey('Style')) { $state.Style = $Style }
    if ($PSBoundParameters.ContainsKey('Icon')) { $state.Icon = $Icon }
    if ($null -ne $Enabled) { $Button.Enabled = [bool]$Enabled; $Button.Cursor = if ($Button.Enabled) { [Windows.Forms.Cursors]::Hand } else { [Windows.Forms.Cursors]::Default } }
    $Button.Invalidate()
}
function New-UiLabel {
    param([Windows.Forms.Control]$Parent, [double]$X, [double]$Y, [double]$Width, [double]$Height, [string]$Text = '', [double]$Size = 10, [string]$Font = 'Segoe UI', [string]$Style = 'Regular', [string]$Color = 'Text', [string]$Align = 'TopLeft')
    $label = [Windows.Forms.Label]::new(); $label.UseMnemonic = $false; $label.AutoSize = $false
    $label.Location = [Drawing.Point]::new((Get-Px $X), (Get-Px $Y)); $label.Size = [Drawing.Size]::new((Get-Px $Width), (Get-Px $Height))
    $label.Text = $Text; $label.Font = Get-UiFont $Font $Size $Style; $label.ForeColor = $script:Col[$Color]; $label.TextAlign = $Align
    $label.BackColor = if ($Parent -is [Windows.Forms.Form]) { [Drawing.Color]::Transparent } else { $Parent.BackColor }
    $Parent.Controls.Add($label)
    return $label
}

# ---- Hintergrund: Kopfband mit Motiv (alte Festplatte -> neuer PC), heller Körper, zwei Karten mit Schatten
function Add-CardShape { param([Drawing.Graphics]$Graphics, [double]$X, [double]$Y, [double]$Width, [double]$Height)
    $radius = Get-Pf 16
    for ($i = 8; $i -ge 1; $i--) {
        $rect = [Drawing.RectangleF]::new((Get-Pf ($X - $i * 0.6)), (Get-Pf ($Y + $i * 0.7)), (Get-Pf ($Width + $i * 1.2)), (Get-Pf ($Height + $i * 0.6)))
        $path = New-RoundedPath -Rect $rect -Radius ([float]($radius + $i)); $brush = [Drawing.SolidBrush]::new([Drawing.Color]::FromArgb(7, 20, 50, 90))
        try { $Graphics.FillPath($brush, $path) } finally { $brush.Dispose(); $path.Dispose() }
    }
    $rect = [Drawing.RectangleF]::new((Get-Pf $X), (Get-Pf $Y), (Get-Pf $Width), (Get-Pf $Height))
    $path = New-RoundedPath -Rect $rect -Radius $radius
    $brush = [Drawing.Drawing2D.LinearGradientBrush]::new($rect, [Drawing.Color]::White, (Get-UiColor '#FBFDFF'), [float]90)
    $pen = [Drawing.Pen]::new((Get-UiColor '#D3DEEA'), [float]1)
    try { $Graphics.FillPath($brush, $path); $Graphics.DrawPath($pen, $path) } finally { $brush.Dispose(); $pen.Dispose(); $path.Dispose() }
}
function Add-DiskArt { param([Drawing.Graphics]$Graphics, [double]$X, [double]$Y, [double]$Width, [double]$Height)
    # Alte Festplatte (Metallgehäuse, Scheibe, Lesearm)
    $body = [Drawing.RectangleF]::new((Get-Pf $X), (Get-Pf $Y), (Get-Pf $Width), (Get-Pf $Height))
    $path = New-RoundedPath -Rect $body -Radius (Get-Pf 7)
    $metal = [Drawing.Drawing2D.LinearGradientBrush]::new($body, (Get-UiColor '#F6F9FC'), (Get-UiColor '#9DAEC2'), [float]65)
    $edge = [Drawing.Pen]::new([Drawing.Color]::FromArgb(170, 255, 255, 255), [float](Get-Pf 1.2))
    try { $Graphics.FillPath($metal, $path); $Graphics.DrawPath($edge, $path) } finally { $metal.Dispose(); $edge.Dispose(); $path.Dispose() }
    $r = $Width * 0.38; $cx = $X + $Width / 2; $cy = $Y + $Height * 0.42
    $disc = [Drawing.RectangleF]::new((Get-Pf ($cx - $r)), (Get-Pf ($cy - $r)), (Get-Pf (2 * $r)), (Get-Pf (2 * $r)))
    $discBrush = [Drawing.Drawing2D.LinearGradientBrush]::new($disc, [Drawing.Color]::White, (Get-UiColor '#AEBDD0'), [float]50)
    $ring = [Drawing.Pen]::new((Get-UiColor '#7D90A8' 150), [float](Get-Pf 1))
    $hub = [Drawing.SolidBrush]::new((Get-UiColor '#4C5E76'))
    $arm = [Drawing.Pen]::new((Get-UiColor '#4C5E76'), [float](Get-Pf ($Width * 0.07))); $arm.StartCap = 'Round'; $arm.EndCap = 'Round'
    $screw = [Drawing.SolidBrush]::new((Get-UiColor '#5D6F86' 140))
    try {
        $Graphics.FillEllipse($discBrush, $disc); $Graphics.DrawEllipse($ring, $disc)
        $inner = $r * 0.55; $Graphics.DrawEllipse($ring, (Get-Pf ($cx - $inner)), (Get-Pf ($cy - $inner)), (Get-Pf (2 * $inner)), (Get-Pf (2 * $inner)))
        $hr = $Width * 0.075; $Graphics.FillEllipse($hub, (Get-Pf ($cx - $hr)), (Get-Pf ($cy - $hr)), (Get-Pf (2 * $hr)), (Get-Pf (2 * $hr)))
        $Graphics.DrawLine($arm, (Get-Pf ($X + $Width * 0.8)), (Get-Pf ($Y + $Height * 0.88)), (Get-Pf ($cx + $r * 0.35)), (Get-Pf ($cy + $r * 0.2)))
        $pr = $Width * 0.06; $Graphics.FillEllipse($hub, (Get-Pf ($X + $Width * 0.8 - $pr)), (Get-Pf ($Y + $Height * 0.88 - $pr)), (Get-Pf (2 * $pr)), (Get-Pf (2 * $pr)))
        foreach ($pt in @(@(0.1, 0.07), @(0.9, 0.07), @(0.1, 0.93), @(0.9, 0.93))) { $sr = 2.2; $Graphics.FillEllipse($screw, (Get-Pf ($X + $Width * $pt[0] - $sr)), (Get-Pf ($Y + $Height * $pt[1] - $sr)), (Get-Pf (2 * $sr)), (Get-Pf (2 * $sr))) }
    } finally { $discBrush.Dispose(); $ring.Dispose(); $hub.Dispose(); $arm.Dispose(); $screw.Dispose() }
}
function Add-ArrowArt { param([Drawing.Graphics]$Graphics, [double]$X, [double]$Y, [double]$Width, [double]$Height)
    $pts = @(@(0, 0.3), @(0.58, 0.3), @(0.58, 0), @(1, 0.5), @(0.58, 1), @(0.58, 0.7), @(0, 0.7)) | ForEach-Object { [Drawing.PointF]::new((Get-Pf ($X + $Width * $_[0])), (Get-Pf ($Y + $Height * $_[1]))) }
    $path = [Drawing.Drawing2D.GraphicsPath]::new(); $path.AddPolygon([Drawing.PointF[]]$pts)
    $rect = [Drawing.RectangleF]::new((Get-Pf $X), (Get-Pf $Y), (Get-Pf $Width), (Get-Pf $Height))
    $brush = [Drawing.Drawing2D.LinearGradientBrush]::new($rect, (Get-UiColor '#8DF5B4'), (Get-UiColor '#1FA85A'), [float]90)
    $pen = [Drawing.Pen]::new([Drawing.Color]::FromArgb(150, 255, 255, 255), [float](Get-Pf 1.2))
    try { $Graphics.FillPath($brush, $path); $Graphics.DrawPath($pen, $path) } finally { $brush.Dispose(); $pen.Dispose(); $path.Dispose() }
}
function Add-MonitorArt { param([Drawing.Graphics]$Graphics, [double]$X, [double]$Y, [double]$Width, [double]$Height)
    # Neuer PC: Monitor mit Metallrahmen, blauem Bildschirm, Ordner-Symbol und Standfuß
    $frameH = $Height * 0.76
    $frame = [Drawing.RectangleF]::new((Get-Pf $X), (Get-Pf $Y), (Get-Pf $Width), (Get-Pf $frameH))
    $path = New-RoundedPath -Rect $frame -Radius (Get-Pf 7)
    $metal = [Drawing.Drawing2D.LinearGradientBrush]::new($frame, (Get-UiColor '#F7FAFD'), (Get-UiColor '#A3B4C8'), [float]80)
    $edge = [Drawing.Pen]::new([Drawing.Color]::FromArgb(170, 255, 255, 255), [float](Get-Pf 1.2))
    $screen = [Drawing.RectangleF]::new((Get-Pf ($X + 5)), (Get-Pf ($Y + 5)), (Get-Pf ($Width - 10)), (Get-Pf ($frameH - 12)))
    $screenPath = New-RoundedPath -Rect $screen -Radius (Get-Pf 4)
    $screenBrush = [Drawing.Drawing2D.LinearGradientBrush]::new($screen, (Get-UiColor '#79CCFF'), (Get-UiColor '#1B5BBE'), [float]90)
    $glare = [Drawing.SolidBrush]::new([Drawing.Color]::FromArgb(42, 255, 255, 255))
    $folderBrush = [Drawing.Drawing2D.LinearGradientBrush]::new($screen, (Get-UiColor '#FFE38A'), (Get-UiColor '#F2B33D'), [float]90)
    $neckRect = [Drawing.RectangleF]::new((Get-Pf ($X + $Width * 0.44)), (Get-Pf ($Y + $frameH)), (Get-Pf ($Width * 0.12)), (Get-Pf ($Height * 0.13)))
    $baseRect = [Drawing.RectangleF]::new((Get-Pf ($X + $Width * 0.27)), (Get-Pf ($Y + $Height * 0.88)), (Get-Pf ($Width * 0.46)), (Get-Pf ($Height * 0.09)))
    $standBrush = [Drawing.Drawing2D.LinearGradientBrush]::new($baseRect, (Get-UiColor '#EEF3F9'), (Get-UiColor '#93A6BD'), [float]90)
    try {
        $Graphics.FillRectangle($standBrush, $neckRect)
        $basePath = New-RoundedPath -Rect $baseRect -Radius ([float]($baseRect.Height / 2)); $Graphics.FillPath($standBrush, $basePath); $basePath.Dispose()
        $Graphics.FillPath($metal, $path); $Graphics.DrawPath($edge, $path)
        $Graphics.FillPath($screenBrush, $screenPath)
        $Graphics.SetClip($screenPath)
        $Graphics.FillPolygon($glare, [Drawing.PointF[]]@([Drawing.PointF]::new($screen.X, $screen.Y), [Drawing.PointF]::new([float]($screen.X + $screen.Width * 0.55), $screen.Y), [Drawing.PointF]::new([float]($screen.X + $screen.Width * 0.3), $screen.Bottom), [Drawing.PointF]::new($screen.X, $screen.Bottom)))
        $Graphics.ResetClip()
        # Ordner in der Bildschirmmitte
        $fw = $screen.Width * 0.36; $fh = $screen.Height * 0.46; $fx = $screen.X + ($screen.Width - $fw) / 2; $fy = $screen.Y + ($screen.Height - $fh) / 2
        $folder = [Drawing.Drawing2D.GraphicsPath]::new()
        $folder.AddLines([Drawing.PointF[]]@([Drawing.PointF]::new([float]$fx, [float]$fy), [Drawing.PointF]::new([float]($fx + $fw * 0.4), [float]$fy), [Drawing.PointF]::new([float]($fx + $fw * 0.5), [float]($fy + $fh * 0.16)), [Drawing.PointF]::new([float]($fx + $fw), [float]($fy + $fh * 0.16)), [Drawing.PointF]::new([float]($fx + $fw), [float]($fy + $fh)), [Drawing.PointF]::new([float]$fx, [float]($fy + $fh))))
        $folder.CloseFigure(); $Graphics.FillPath($folderBrush, $folder); $folder.Dispose()
    } finally { $metal.Dispose(); $edge.Dispose(); $path.Dispose(); $screenPath.Dispose(); $screenBrush.Dispose(); $glare.Dispose(); $folderBrush.Dispose(); $standBrush.Dispose() }
}
function New-BackgroundBitmap { param([int]$Width, [int]$Height)
    $bitmap = [Drawing.Bitmap]::new($Width, $Height, [Drawing.Imaging.PixelFormat]::Format32bppPArgb)
    $g = [Drawing.Graphics]::FromImage($bitmap)
    try {
        $g.SmoothingMode = [Drawing.Drawing2D.SmoothingMode]::AntiAlias; $g.PixelOffsetMode = [Drawing.Drawing2D.PixelOffsetMode]::HighQuality
        $w = [float]$Width; $h = [float]$Height; $hh = Get-Pf 100
        $body = [Drawing.Drawing2D.LinearGradientBrush]::new([Drawing.RectangleF]::new(0, 0, $w, $h), (Get-UiColor '#F1F6FC'), (Get-UiColor '#D5E2F0'), [float]90)
        $g.FillRectangle($body, [float]0, [float]0, $w, $h); $body.Dispose()
        # Kopfband
        $head = [Drawing.Drawing2D.LinearGradientBrush]::new([Drawing.RectangleF]::new(0, 0, $w, $hh), (Get-UiColor '#0D3770'), (Get-UiColor '#2E86DF'), [float]0)
        $g.FillRectangle($head, [float]0, [float]0, $w, $hh); $head.Dispose()
        $glow = [Drawing.SolidBrush]::new([Drawing.Color]::FromArgb(16, 255, 255, 255))
        $g.FillEllipse($glow, [float]($w * 0.52), [float](-$hh * 1.1), [float]($hh * 2.6), [float]($hh * 2.6)); $g.FillEllipse($glow, [float]($w * 0.8), [float](-$hh * 0.5), [float]($hh * 1.7), [float]($hh * 1.7)); $glow.Dispose()
        $gloss = [Drawing.Drawing2D.LinearGradientBrush]::new([Drawing.RectangleF]::new(0, 0, $w, [float]($hh / 2 + 1)), [Drawing.Color]::FromArgb(38, 255, 255, 255), [Drawing.Color]::FromArgb(0, 255, 255, 255), [float]90)
        $g.FillRectangle($gloss, [float]0, [float]0, $w, [float]($hh / 2)); $gloss.Dispose()
        $shade = [Drawing.Drawing2D.LinearGradientBrush]::new([Drawing.RectangleF]::new(0, $hh, $w, (Get-Pf 10)), [Drawing.Color]::FromArgb(45, 10, 40, 80), [Drawing.Color]::FromArgb(0, 10, 40, 80), [float]90)
        $g.FillRectangle($shade, [float]0, $hh, $w, (Get-Pf 9)); $shade.Dispose()
        Write-UiText -Graphics $g -Text 'Datenumzug' -Font (Get-UiFont 'Segoe UI Light' 25) -Color ([Drawing.Color]::White) -X (Get-Pf 30) -Y (Get-Pf 10) -Width (Get-Pf 520) -Height (Get-Pf 50)
        Write-UiText -Graphics $g -Text 'Daten vom alten PC in dieses Benutzerkonto übernehmen' -Font (Get-UiFont 'Segoe UI' 11.5) -Color ([Drawing.Color]::FromArgb(225, 255, 255, 255)) -X (Get-Pf 33) -Y (Get-Pf 58) -Width (Get-Pf 560) -Height (Get-Pf 26)
        Add-DiskArt -Graphics $g -X 652 -Y 16 -Width 56 -Height 70
        Add-ArrowArt -Graphics $g -X 722 -Y 37 -Width 54 -Height 28
        Add-MonitorArt -Graphics $g -X 790 -Y 12 -Width 96 -Height 80
        # Karten
        Add-CardShape -Graphics $g -X 24 -Y 122 -Width 256 -Height 534
        Add-CardShape -Graphics $g -X 300 -Y 122 -Width 716 -Height 476
        Write-UiText -Graphics $g -Text 'ABLAUF' -Font (Get-UiFont 'Segoe UI Semibold' 9) -Color $script:Col.Muted -X (Get-Pf 46) -Y (Get-Pf 136) -Width (Get-Pf 200) -Height (Get-Pf 22)
        $line = [Drawing.Pen]::new($script:Col.Line, [float]1); $g.DrawLine($line, (Get-Pf 44), (Get-Pf 490), (Get-Pf 260), (Get-Pf 490)); $line.Dispose()
    } finally { $g.Dispose() }
    return $bitmap
}

# ---- Ablauf-Menü (links)
$script:Nav = @(
    @{ Title = 'Zielkonto';       Sub = ''; Hover = $false },
    @{ Title = 'Alte Festplatte'; Sub = 'noch nicht gewählt'; Hover = $false },
    @{ Title = 'Benutzerprofil';  Sub = '–'; Hover = $false },
    @{ Title = 'Plan prüfen';     Sub = '–'; Hover = $false },
    @{ Title = 'Datenumzug';      Sub = 'bereit'; Hover = $false }
)
$script:Page = 0; $script:MaxPage = 0; $script:NavLocked = $false
function Invoke-NavPaint { param([Windows.Forms.Control]$Control, [Drawing.Graphics]$Graphics)
    $i = [int]$Control.Tag; $st = $script:Nav[$i]
    $w = [float]$Control.ClientSize.Width; $h = [float]$Control.ClientSize.Height
    $Graphics.SmoothingMode = [Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $active = ($i -eq $script:Page); $reachable = ($i -le $script:MaxPage) -and -not $script:NavLocked
    $done = ($i -lt $script:MaxPage -and -not $active) -or ($script:TransferDone)
    if ($active -or ($st.Hover -and $reachable)) {
        $path = New-RoundedPath -Rect ([Drawing.RectangleF]::new(0.5, 0.5, [float]($w - 1), [float]($h - 1))) -Radius (Get-Pf 12)
        $fill = [Drawing.SolidBrush]::new($(if ($active) { $script:Col.Sel } else { $script:Col.Hover }))
        try { $Graphics.FillPath($fill, $path) } finally { $fill.Dispose(); $path.Dispose() }
        if ($active) {
            $bar = New-RoundedPath -Rect ([Drawing.RectangleF]::new(0, [float]($h * 0.22), (Get-Pf 4), [float]($h * 0.56))) -Radius (Get-Pf 2)
            $barBrush = [Drawing.SolidBrush]::new($script:Col.Blue); try { $Graphics.FillPath($barBrush, $bar) } finally { $barBrush.Dispose(); $bar.Dispose() }
        }
    }
    $d = Get-Pf 30; $cx = Get-Pf 14; $cy = [float](($h - $d) / 2)
    $circle = [Drawing.RectangleF]::new($cx, $cy, $d, $d)
    $c1, $c2 = if ($done) { '#8DF5B4', '#1FA85A' } elseif ($active) { '#6CC4FF', '#1F74DA' } else { '#F2F6FA', '#C9D6E5' }
    $ball = [Drawing.Drawing2D.LinearGradientBrush]::new($circle, (Get-UiColor $c1), (Get-UiColor $c2), [float]90)
    $ringPen = [Drawing.Pen]::new([Drawing.Color]::FromArgb(190, 255, 255, 255), [float](Get-Pf 1.2))
    try { $Graphics.FillEllipse($ball, $circle); $Graphics.DrawEllipse($ringPen, $circle) } finally { $ball.Dispose(); $ringPen.Dispose() }
    if ($done) {
        $pen = [Drawing.Pen]::new([Drawing.Color]::White, (Get-Pf 2.4)); $pen.StartCap = 'Round'; $pen.EndCap = 'Round'; $pen.LineJoin = 'Round'
        try { $Graphics.DrawLines($pen, [Drawing.PointF[]]@([Drawing.PointF]::new([float]($cx + $d * 0.28), [float]($cy + $d * 0.52)), [Drawing.PointF]::new([float]($cx + $d * 0.44), [float]($cy + $d * 0.68)), [Drawing.PointF]::new([float]($cx + $d * 0.73), [float]($cy + $d * 0.34)))) } finally { $pen.Dispose() }
    } else {
        $numColor = if ($active) { [Drawing.Color]::White } else { $script:Col.Muted }
        Write-UiText -Graphics $Graphics -Text ([string]($i + 1)) -Font (Get-UiFont 'Segoe UI Semibold' 11) -Color $numColor -X $cx -Y $cy -Width $d -Height $d -Align 'Center'
    }
    $tx = [float]($cx + $d + (Get-Pf 12)); $tw = [float]($w - $tx - (Get-Pf 8))
    $titleColor = if ($active -or $done -or $reachable) { $script:Col.Text } else { $script:Col.Muted }
    Write-UiText -Graphics $Graphics -Text $st.Title -Font (Get-UiFont 'Segoe UI Semibold' 11.5) -Color $titleColor -X $tx -Y ([float]($h * 0.1)) -Width $tw -Height ([float]($h * 0.46))
    Write-UiText -Graphics $Graphics -Text $st.Sub -Font (Get-UiFont 'Segoe UI' 9) -Color $script:Col.Muted -X $tx -Y ([float]($h * 0.52)) -Width $tw -Height ([float]($h * 0.36))
}
function Update-Nav {
    foreach ($label in $script:NavLabels) { $label.Cursor = if ([int]$label.Tag -le $script:MaxPage -and -not $script:NavLocked) { [Windows.Forms.Cursors]::Hand } else { [Windows.Forms.Cursors]::Default }; $label.Invalidate() }
}

# ---- Auswahllisten (Festplatte, Profil) als Kartenzeilen
$script:Choices = @{}
function Invoke-ChoicePaint { param([Windows.Forms.Control]$Control, [Drawing.Graphics]$Graphics)
    $tag = $Control.Tag; $list = $script:Choices[$tag.Key]; $item = $list.Items[$tag.Index]
    $selected = ($list.Selected -eq $tag.Index); $hover = $tag.Hover -and -not $item.Disabled
    $w = [float]$Control.ClientSize.Width; $h = [float]($Control.ClientSize.Height - (Get-Pf 8))
    $Graphics.SmoothingMode = [Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $path = New-RoundedPath -Rect ([Drawing.RectangleF]::new(1, 1, [float]($w - 3), [float]($h - 2))) -Radius (Get-Pf 12)
    $fill = [Drawing.SolidBrush]::new($(if ($selected) { $script:Col.Sel } elseif ($hover) { $script:Col.Hover } else { $script:Col.Soft }))
    $pen = if ($selected) { [Drawing.Pen]::new($script:Col.Blue, (Get-Pf 1.8)) } else { [Drawing.Pen]::new($script:Col.Line, [float]1) }
    try { $Graphics.FillPath($fill, $path); $Graphics.DrawPath($pen, $path) } finally { $fill.Dispose(); $pen.Dispose(); $path.Dispose() }
    $textX = Get-Pf 18
    if (-not $item.Disabled) {
        $d = Get-Pf 18; $rx = Get-Pf 18; $ry = [float](($h - $d) / 2)
        $ring = [Drawing.Pen]::new($(if ($selected) { $script:Col.Blue } else { Get-UiColor '#9FB2C8' }), (Get-Pf 1.6))
        try { $Graphics.DrawEllipse($ring, $rx, $ry, $d, $d) } finally { $ring.Dispose() }
        if ($selected) { $dot = [Drawing.SolidBrush]::new($script:Col.Blue); try { $Graphics.FillEllipse($dot, [float]($rx + $d * 0.25), [float]($ry + $d * 0.25), [float]($d * 0.5), [float]($d * 0.5)) } finally { $dot.Dispose() } }
        $textX = Get-Pf 50
    }
    $badgeWidth = [float]0
    if ($item.Badge) {
        $font = Get-UiFont 'Segoe UI Semibold' 8.5
        $badgeWidth = [float]($Graphics.MeasureString($item.Badge, $font, [Drawing.PointF]::new(0, 0), [Drawing.StringFormat]::GenericTypographic).Width + (Get-Pf 22))
        $bh = Get-Pf 24; $bx = [float]($w - $badgeWidth - (Get-Pf 16)); $by = [float](($h - $bh) / 2)
        $back, $fore = switch ($item.BadgeKind) { 'green' { '#DDF5E6', '#17703C' } 'orange' { '#FFEED6', '#9A5A00' } default { '#E8EEF5', '#4F647C' } }
        $bp = New-RoundedPath -Rect ([Drawing.RectangleF]::new($bx, $by, $badgeWidth, $bh)) -Radius ([float]($bh / 2))
        $bb = [Drawing.SolidBrush]::new((Get-UiColor $back)); try { $Graphics.FillPath($bb, $bp) } finally { $bb.Dispose(); $bp.Dispose() }
        Write-UiText -Graphics $Graphics -Text $item.Badge -Font $font -Color (Get-UiColor $fore) -X $bx -Y $by -Width $badgeWidth -Height $bh -Align 'Center'
        $badgeWidth += Get-Pf 24
    }
    $tw = [float]($w - $textX - $badgeWidth - (Get-Pf 10))
    Write-UiText -Graphics $Graphics -Text $item.Title -Font (Get-UiFont 'Segoe UI Semibold' 12) -Color $script:Col.Text -X $textX -Y ([float]($h * 0.1)) -Width $tw -Height ([float]($h * 0.46))
    Write-UiText -Graphics $Graphics -Text $item.Sub -Font (Get-UiFont 'Segoe UI' 9.5) -Color $script:Col.Muted -X $textX -Y ([float]($h * 0.52)) -Width $tw -Height ([float]($h * 0.38))
}
function Set-ChoiceList { param([Windows.Forms.Panel]$Container, [string]$Key, [object[]]$Items, [int]$Selected = -1, [scriptblock]$OnSelect)
    foreach ($old in @($Container.Controls)) { $Container.Controls.Remove($old); $old.Dispose() }
    $list = @{ Items = $Items; Selected = -1; Rows = @(); OnSelect = $OnSelect }
    $script:Choices[$Key] = $list
    $rowHeight = Get-Px 66
    $width = $Container.ClientSize.Width - $(if ($Items.Count * $rowHeight -gt $Container.ClientSize.Height) { [Windows.Forms.SystemInformation]::VerticalScrollBarWidth + 2 } else { 0 })
    for ($i = 0; $i -lt $Items.Count; $i++) {
        $row = [Windows.Forms.Label]::new(); $row.Text = ''; $row.Location = [Drawing.Point]::new(0, $i * $rowHeight); $row.Size = [Drawing.Size]::new($width, $rowHeight)
        $row.BackColor = $Container.BackColor; $row.Tag = @{ Key = $Key; Index = $i; Hover = $false }
        if (-not $Items[$i].Disabled) { $row.Cursor = [Windows.Forms.Cursors]::Hand }
        Set-ControlDoubleBuffered $row
        $row.Add_Paint({ param($ctl, $ev) Invoke-ChoicePaint -Control $ctl -Graphics $ev.Graphics })
        $row.Add_MouseEnter({ $this.Tag.Hover = $true; $this.Invalidate() })
        $row.Add_MouseLeave({ $this.Tag.Hover = $false; $this.Invalidate() })
        $row.Add_Click({ Select-Choice -Key $this.Tag.Key -Index $this.Tag.Index })
        $row.Add_DoubleClick({ Select-Choice -Key $this.Tag.Key -Index $this.Tag.Index; if ($script:Choices[$this.Tag.Key].Selected -ge 0) { Invoke-Next } })
        $Container.Controls.Add($row); $list.Rows += $row
    }
    if ($Selected -ge 0 -and $Selected -lt $Items.Count) { Select-Choice -Key $Key -Index $Selected }
}
function Select-Choice { param([string]$Key, [int]$Index)
    $list = $script:Choices[$Key]; $item = $list.Items[$Index]
    if ($item.Disabled) { return }
    $list.Selected = $Index
    foreach ($row in $list.Rows) { $row.Invalidate() }
    if ($list.OnSelect) { & $list.OnSelect $item }
    Update-Buttons
}

# ---- Fortschrittsbalken (Pille; Busy = wandernder Abschnitt)
$script:Bars = @{}
function Invoke-BarPaint { param([Windows.Forms.Control]$Control, [Drawing.Graphics]$Graphics)
    $state = $script:Bars[$Control.Name]
    $w = [float]$Control.ClientSize.Width; $h = [float]$Control.ClientSize.Height
    $Graphics.SmoothingMode = [Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $track = New-RoundedPath -Rect ([Drawing.RectangleF]::new(0.5, 0.5, [float]($w - 1), [float]($h - 1))) -Radius ([float](($h - 1) / 2))
    $trackBrush = [Drawing.SolidBrush]::new((Get-UiColor '#E2EAF3')); try { $Graphics.FillPath($trackBrush, $track) } finally { $trackBrush.Dispose(); $track.Dispose() }
    if ($state.Busy) { $segment = $w * 0.28; $x = [float](($w + $segment) * $state.Phase - $segment); $fillWidth = [float]$segment }
    else { $x = [float]0; $fillWidth = [float]($w * [Math]::Max(0, [Math]::Min(1, $state.Value))) }
    if ($fillWidth -ge $h) {
        $rect = [Drawing.RectangleF]::new([float]($x + 0.5), 0.5, [float]($fillWidth - 1), [float]($h - 1))
        $path = New-RoundedPath -Rect $rect -Radius ([float](($h - 1) / 2))
        $hex = if ($state.Busy) { @('#7DCBFF','#2F8FF0','#1F74DA','#3A92F0') } else { @('#8DF5B4','#2FC46E','#1FA85A','#2BBB68') }
        $colors = [Drawing.Color[]]@($hex | ForEach-Object { Get-UiColor $_ })
        $brush = [Drawing.Drawing2D.LinearGradientBrush]::new([Drawing.RectangleF]::new($rect.X, -1, [Math]::Max(1, $rect.Width), [float]($h + 2)), $colors[0], $colors[3], [float]90)
        $blend = [Drawing.Drawing2D.ColorBlend]::new(4); $blend.Colors = $colors; $blend.Positions = [single[]]@(0, 0.48, 0.52, 1); $brush.InterpolationColors = $blend
        $clip = New-RoundedPath -Rect ([Drawing.RectangleF]::new(0.5, 0.5, [float]($w - 1), [float]($h - 1))) -Radius ([float](($h - 1) / 2))
        try { $Graphics.SetClip($clip); $Graphics.FillPath($brush, $path); $Graphics.ResetClip() } finally { $brush.Dispose(); $path.Dispose(); $clip.Dispose() }
    }
}
function New-Bar { param([Windows.Forms.Control]$Parent, [string]$Name, [double]$X, [double]$Y, [double]$Width, [double]$Height)
    $bar = [Windows.Forms.Label]::new(); $bar.Name = $Name; $bar.Text = ''; $bar.BackColor = $Parent.BackColor
    $bar.Location = [Drawing.Point]::new((Get-Px $X), (Get-Px $Y)); $bar.Size = [Drawing.Size]::new((Get-Px $Width), (Get-Px $Height))
    $script:Bars[$Name] = @{ Value = 0.0; Busy = $false; Phase = 0.0 }
    Set-ControlDoubleBuffered $bar
    $bar.Add_Paint({ param($ctl, $ev) Invoke-BarPaint -Control $ctl -Graphics $ev.Graphics })
    $Parent.Controls.Add($bar)
    return $bar
}
function Add-ColoredLine { param([Windows.Forms.RichTextBox]$Box, [string]$Text, [Drawing.Color]$Color, [switch]$Bold)
    $Box.SelectionStart = $Box.TextLength; $Box.SelectionLength = 0; $Box.SelectionColor = $Color
    $Box.SelectionFont = if ($Bold) { Get-UiFont 'Segoe UI Semibold' 9.5 } else { $Box.Font }
    $Box.AppendText($Text + "`n"); $Box.SelectionColor = $Box.ForeColor; $Box.ScrollToCaret()
}
function Get-LineColor { param([string]$Text)
    if ($Text -match 'FEHLER|ACHTUNG|nicht übernommen –') { return $script:Col.Red }
    if ($Text -match '^(HINWEIS|WARNUNG|Nicht vergessen|Outlook:|Browser:|Cloud-Speicher)') { return $script:Col.Orange }
    if ($Text -match '^(Alle Dateien|Programmliste:|===)') { return $script:Col.Green }
    if ($Text -match '^Kopiere ') { return $script:Col.Text }
    return $script:Col.Muted
}

# ---------------------------------------------------------------------------
# Fenster aufbauen
# ---------------------------------------------------------------------------
$targetName = Split-Path -Leaf $TargetProfile
$script:Nav[0].Sub = "Ziel: $targetName"
$form = [Windows.Forms.Form]::new()
$form.Text = "Datenumzug alter PC – Version $($script:ToolVersion)$(if ($Test) { '  (TESTMODUS ohne Adminrechte)' })"
$form.AutoScaleMode = 'None'; $form.FormBorderStyle = 'FixedSingle'; $form.MaximizeBox = $false; $form.StartPosition = 'CenterScreen'
$form.ClientSize = [Drawing.Size]::new((Get-Px 1040), (Get-Px 680)); $form.Font = Get-UiFont 'Segoe UI' 10
try { $form.Icon = [Drawing.Icon]::ExtractAssociatedIcon((Join-Path $env:WINDIR 'System32\migwiz\migwiz.exe')) } catch { try { $form.Icon = [Drawing.Icon]::ExtractAssociatedIcon((Join-Path $env:WINDIR 'explorer.exe')) } catch {} }
Set-ControlDoubleBuffered $form
$script:Background = New-BackgroundBitmap -Width $form.ClientSize.Width -Height $form.ClientSize.Height
$form.BackgroundImageLayout = 'None'; $form.BackgroundImage = $script:Background
$script:Form = $form

$versionPill = New-PillButton -Parent $form -Name 'version' -Text ("Version {0}" -f $script:ToolVersion) -Style 'glass' -Icon '' -X 912 -Y 36 -Width 104 -Height 28 -FontSize 9
$versionPill.Cursor = [Windows.Forms.Cursors]::Default

# Ablauf links
$script:NavLabels = @()
for ($i = 0; $i -lt 5; $i++) {
    # Achtung: nicht $nav nennen – Variablennamen sind case-insensitiv und würden $script:Nav überschreiben.
    $navLabel = [Windows.Forms.Label]::new(); $navLabel.Text = ''; $navLabel.Tag = $i; $navLabel.BackColor = [Drawing.Color]::White
    $navLabel.Location = [Drawing.Point]::new((Get-Px 36), (Get-Px (164 + $i * 64))); $navLabel.Size = [Drawing.Size]::new((Get-Px 232), (Get-Px 56))
    Set-ControlDoubleBuffered $navLabel
    $navLabel.Add_Paint({ param($ctl, $ev) Invoke-NavPaint -Control $ctl -Graphics $ev.Graphics })
    $navLabel.Add_MouseEnter({ $script:Nav[[int]$this.Tag].Hover = $true; $this.Invalidate() })
    $navLabel.Add_MouseLeave({ $script:Nav[[int]$this.Tag].Hover = $false; $this.Invalidate() })
    $navLabel.Add_Click({ $index = [int]$this.Tag; if ($index -le $script:MaxPage -and -not $script:NavLocked -and $index -ne $script:Page) { Show-Page $index } })
    $form.Controls.Add($navLabel); $script:NavLabels += $navLabel
}
function New-NavLink { param([string]$Text, [double]$Y, [scriptblock]$Action)
    $link = New-UiLabel -Parent $form -X 46 -Y $Y -Width 220 -Height 28 -Text $Text -Size 10 -Font 'Segoe UI Semibold' -Color 'Blue' -Align 'MiddleLeft'
    $link.BackColor = [Drawing.Color]::White; $link.Cursor = [Windows.Forms.Cursors]::Hand; $link.Tag = $Action
    $link.Add_MouseEnter({ $this.Font = Get-UiFont 'Segoe UI Semibold' 10 'Underline' })
    $link.Add_MouseLeave({ $this.Font = Get-UiFont 'Segoe UI Semibold' 10 })
    $link.Add_Click({ & $this.Tag })
    return $link
}
[void](New-NavLink -Text ([string][char]0x203A + '  Protokollordner öffnen') -Y 502 -Action {
    $dir = if ($script:LogDir -and (Test-Path -LiteralPath $script:LogDir)) { $script:LogDir } else { $base = if ($LogRoot) { $LogRoot } else { Join-Path $PSScriptRoot 'Protokolle' }; New-Item -ItemType Directory -Path $base -Force | Out-Null; $base }
    Start-Process explorer.exe -ArgumentList ('"{0}"' -f $dir)
})
[void](New-NavLink -Text ([string][char]0x203A + '  Anleitung anzeigen') -Y 532 -Action {
    $readme = Join-Path $PSScriptRoot 'LIESMICH.txt'; if (Test-Path -LiteralPath $readme) { Start-Process notepad.exe -ArgumentList ('"{0}"' -f $readme) }
})
$exitButton = New-PillButton -Parent $form -Name 'btn_exit' -Text 'Beenden' -Style 'grey' -Icon '' -X 44 -Y 596 -Width 216 -Height 42
$exitButton.BackColor = [Drawing.Color]::White
$exitButton.Add_Click({ $script:Form.Close() })

# Fußleiste rechts
$script:BackButton = New-PillButton -Parent $form -Name 'btn_back' -Text 'Zurück' -Style 'grey' -Icon 'back' -X 704 -Y 612 -Width 140 -Height 44
$script:NextButton = New-PillButton -Parent $form -Name 'btn_next' -Text 'Weiter' -Style 'blue' -Icon 'next' -X 856 -Y 612 -Width 160 -Height 44
$script:BackButton.Add_Click({ if ($script:Page -gt 0 -and $script:Page -lt 4 -and -not $script:Worker) { Show-Page ($script:Page - 1) } })
$script:NextButton.Add_Click({ Invoke-Next })
$script:FooterLabel = New-UiLabel -Parent $form -X 302 -Y 612 -Width 390 -Height 44 -Text '' -Size 9.5 -Color 'Muted' -Align 'MiddleLeft'

# Seiten (weiße Flächen in der rechten Karte)
$script:Pages = @()
for ($i = 0; $i -lt 5; $i++) {
    $panel = [Windows.Forms.Panel]::new(); $panel.BackColor = [Drawing.Color]::White
    $panel.Location = [Drawing.Point]::new((Get-Px 326), (Get-Px 142)); $panel.Size = [Drawing.Size]::new((Get-Px 664), (Get-Px 440)); $panel.Visible = ($i -eq 0)
    $form.Controls.Add($panel); $script:Pages += $panel
}

# Seite 1: Zielkonto
$p = $script:Pages[0]
[void](New-UiLabel -Parent $p -X 0 -Y 0 -Width 664 -Height 36 -Text 'Daten vom alten PC übernehmen' -Size 17 -Font 'Segoe UI Semibold')
$targetBox = [Windows.Forms.Label]::new(); $targetBox.Text = ''; $targetBox.BackColor = [Drawing.Color]::White
$targetBox.Location = [Drawing.Point]::new(0, (Get-Px 46)); $targetBox.Size = [Drawing.Size]::new((Get-Px 664), (Get-Px 76))
$targetBox.Add_Paint({ param($ctl, $ev)
    $g = $ev.Graphics; $g.SmoothingMode = 'AntiAlias'; $w = [float]$ctl.ClientSize.Width; $h = [float]$ctl.ClientSize.Height
    $rect = [Drawing.RectangleF]::new(0.5, 0.5, [float]($w - 1), [float]($h - 1)); $path = New-RoundedPath -Rect $rect -Radius (Get-Pf 12)
    $brush = [Drawing.Drawing2D.LinearGradientBrush]::new($rect, (Get-UiColor '#EAF4FF'), (Get-UiColor '#DCEBFC'), [float]90); $pen = [Drawing.Pen]::new((Get-UiColor '#B9D4F2'), [float]1)
    try { $g.FillPath($brush, $path); $g.DrawPath($pen, $path) } finally { $brush.Dispose(); $pen.Dispose(); $path.Dispose() }
    Write-UiText -Graphics $g -Text 'ZIELKONTO (angemeldet)' -Font (Get-UiFont 'Segoe UI Semibold' 8.5) -Color $script:Col.Blue -X (Get-Pf 18) -Y (Get-Pf 8) -Width (Get-Pf 600) -Height (Get-Pf 20)
    Write-UiText -Graphics $g -Text $targetName -Font (Get-UiFont 'Segoe UI Semibold' 14) -Color $script:Col.Text -X (Get-Pf 18) -Y (Get-Pf 26) -Width (Get-Pf 620) -Height (Get-Pf 28)
    Write-UiText -Graphics $g -Text $TargetProfile -Font (Get-UiFont 'Segoe UI' 9.5) -Color $script:Col.Muted -X (Get-Pf 18) -Y (Get-Pf 52) -Width (Get-Pf 620) -Height (Get-Pf 20)
})
$p.Controls.Add($targetBox)
[void](New-UiLabel -Parent $p -X 0 -Y 130 -Width 664 -Height 40 -Text 'Gehören die Daten in ein anderes Konto: Tool beenden, an diesem PC mit dem Konto des Kunden anmelden und das Tool dort starten.' -Size 9.5 -Color 'Muted')
[void](New-UiLabel -Parent $p -X 0 -Y 178 -Width 664 -Height 26 -Text 'Das wird übernommen' -Size 11.5 -Font 'Segoe UI Semibold')
$bullets = @(
    'Desktop, Dokumente, Bilder, Musik, Videos, Downloads – in die eigentlichen Ordner',
    'Selbst angelegte Ordner und Dateien im Benutzerordner (keine versteckten)',
    'Cloud-Ordner: nur lokal vorhandene Dateien – danach beim Dienst anmelden',
    'Outlook-PST-Dateien, auf Wunsch Browser- und Mailprofile',
    'Liste der installierten Programme auf den Desktop'
)
for ($i = 0; $i -lt $bullets.Count; $i++) {
    $bullet = [Windows.Forms.Label]::new(); $bullet.Text = ''; $bullet.Tag = $bullets[$i]; $bullet.BackColor = [Drawing.Color]::White
    $bullet.Location = [Drawing.Point]::new(0, (Get-Px (210 + $i * 32))); $bullet.Size = [Drawing.Size]::new((Get-Px 664), (Get-Px 30))
    $bullet.Add_Paint({ param($ctl, $ev)
        $g = $ev.Graphics; $g.SmoothingMode = 'AntiAlias'; $h = [float]$ctl.ClientSize.Height; $d = Get-Pf 20; $y = [float](($h - $d) / 2)
        $rect = [Drawing.RectangleF]::new((Get-Pf 2), $y, $d, $d)
        $brush = [Drawing.Drawing2D.LinearGradientBrush]::new($rect, (Get-UiColor '#8DF5B4'), (Get-UiColor '#1FA85A'), [float]90)
        $pen = [Drawing.Pen]::new([Drawing.Color]::White, (Get-Pf 2)); $pen.StartCap = 'Round'; $pen.EndCap = 'Round'
        try {
            $g.FillEllipse($brush, $rect)
            $g.DrawLines($pen, [Drawing.PointF[]]@([Drawing.PointF]::new([float]($rect.X + $d * 0.27), [float]($y + $d * 0.53)), [Drawing.PointF]::new([float]($rect.X + $d * 0.44), [float]($y + $d * 0.7)), [Drawing.PointF]::new([float]($rect.X + $d * 0.74), [float]($y + $d * 0.33))))
        } finally { $brush.Dispose(); $pen.Dispose() }
        Write-UiText -Graphics $g -Text $ctl.Tag -Font (Get-UiFont 'Segoe UI' 10.5) -Color $script:Col.Text -X (Get-Pf 34) -Y 0 -Width ([float]($ctl.ClientSize.Width - (Get-Pf 34))) -Height $h
    })
    $p.Controls.Add($bullet)
}
[void](New-UiLabel -Parent $p -X 0 -Y 380 -Width 664 -Height 24 -Text 'Es wird nichts gelöscht – weder auf der alten Platte noch auf diesem PC.' -Size 10.5 -Font 'Segoe UI Semibold' -Color 'Green')
if ($Test) { [void](New-UiLabel -Parent $p -X 0 -Y 408 -Width 664 -Height 24 -Text 'TESTMODUS: ohne Adminrechte – fremde Profile und die Programmliste sind evtl. nicht lesbar.' -Size 9.5 -Font 'Segoe UI Semibold' -Color 'Orange') }

# Seite 2: Alte Festplatte
$p = $script:Pages[1]
[void](New-UiLabel -Parent $p -X 0 -Y 0 -Width 664 -Height 36 -Text 'Alte Festplatte auswählen' -Size 17 -Font 'Segoe UI Semibold')
[void](New-UiLabel -Parent $p -X 0 -Y 40 -Width 664 -Height 42 -Text 'Die Platte des alten PCs per USB-Adapter anschließen. Angezeigt werden Laufwerke mit einem Ordner "Users" – das Windows-Laufwerk dieses PCs nicht.' -Size 9.5 -Color 'Muted')
$script:DiskList = [Windows.Forms.Panel]::new(); $script:DiskList.BackColor = [Drawing.Color]::White; $script:DiskList.AutoScroll = $true
$script:DiskList.Location = [Drawing.Point]::new(0, (Get-Px 88)); $script:DiskList.Size = [Drawing.Size]::new((Get-Px 664), (Get-Px 266)); $p.Controls.Add($script:DiskList)
$script:BitLockerLabel = New-UiLabel -Parent $p -X 0 -Y 358 -Width 664 -Height 36 -Text '' -Size 9.5 -Font 'Segoe UI Semibold' -Color 'Orange'
$refresh = New-PillButton -Parent $p -Name 'btn_refresh' -Text 'Erneut suchen' -Style 'grey' -Icon 'refresh' -X 0 -Y 398 -Width 190 -Height 40 -FontSize 10.5
$refresh.Add_Click({ Update-DiskList })

# Seite 3: Benutzerprofil
$p = $script:Pages[2]
[void](New-UiLabel -Parent $p -X 0 -Y 0 -Width 664 -Height 36 -Text 'Benutzerprofil auswählen' -Size 17 -Font 'Segoe UI Semibold')
$script:ProfileHint = New-UiLabel -Parent $p -X 0 -Y 40 -Width 664 -Height 42 -Text 'Welches Benutzerkonto des alten PCs soll übernommen werden? Vorgeschlagen ist das zuletzt benutzte.' -Size 9.5 -Color 'Muted'
$script:ProfileList = [Windows.Forms.Panel]::new(); $script:ProfileList.BackColor = [Drawing.Color]::White; $script:ProfileList.AutoScroll = $true
$script:ProfileList.Location = [Drawing.Point]::new(0, (Get-Px 88)); $script:ProfileList.Size = [Drawing.Size]::new((Get-Px 664), (Get-Px 350)); $p.Controls.Add($script:ProfileList)

# Seite 4: Plan prüfen
$p = $script:Pages[3]
[void](New-UiLabel -Parent $p -X 0 -Y 0 -Width 664 -Height 36 -Text 'Plan prüfen' -Size 17 -Font 'Segoe UI Semibold')
$script:PlanBusy = [Windows.Forms.Panel]::new(); $script:PlanBusy.BackColor = [Drawing.Color]::White
$script:PlanBusy.Location = [Drawing.Point]::new(0, (Get-Px 40)); $script:PlanBusy.Size = [Drawing.Size]::new((Get-Px 664), (Get-Px 400)); $p.Controls.Add($script:PlanBusy)
$script:PlanBusyTitle = New-UiLabel -Parent $script:PlanBusy -X 0 -Y 110 -Width 664 -Height 30 -Text 'Umfang wird ermittelt …' -Size 13 -Font 'Segoe UI Semibold' -Align 'MiddleCenter'
$script:PlanBusyText = New-UiLabel -Parent $script:PlanBusy -X 0 -Y 144 -Width 664 -Height 24 -Text '' -Size 9.5 -Color 'Muted' -Align 'MiddleCenter'
$script:PlanBusyBar = New-Bar -Parent $script:PlanBusy -Name 'bar_plan' -X 132 -Y 184 -Width 400 -Height 12
$script:PlanBusyNote = New-UiLabel -Parent $script:PlanBusy -X 40 -Y 214 -Width 584 -Height 60 -Text 'Bei großen Profilen kann das einige Minuten dauern (alle Dateien werden gezählt).' -Size 9 -Color 'Muted' -Align 'TopCenter'
$script:PlanRetry = New-PillButton -Parent $script:PlanBusy -Name 'btn_retry' -Text 'Erneut versuchen' -Style 'grey' -Icon 'refresh' -X 237 -Y 284 -Width 190 -Height 40 -FontSize 10.5
$script:PlanRetry.Visible = $false; $script:PlanRetry.Add_Click({ Start-PlanWorker })
$script:PlanView = [Windows.Forms.Panel]::new(); $script:PlanView.BackColor = [Drawing.Color]::White; $script:PlanView.Visible = $false
$script:PlanView.Location = [Drawing.Point]::new(0, (Get-Px 40)); $script:PlanView.Size = [Drawing.Size]::new((Get-Px 664), (Get-Px 400)); $p.Controls.Add($script:PlanView)
$script:PlanList = [Windows.Forms.ListView]::new(); $script:PlanList.View = 'Details'; $script:PlanList.FullRowSelect = $true; $script:PlanList.HeaderStyle = 'Nonclickable'
$script:PlanList.BorderStyle = 'FixedSingle'; $script:PlanList.Font = Get-UiFont 'Segoe UI' 9.5; $script:PlanList.ForeColor = $script:Col.Text; $script:PlanList.MultiSelect = $false
$script:PlanList.Location = [Drawing.Point]::new(0, 0); $script:PlanList.Size = [Drawing.Size]::new((Get-Px 664), (Get-Px 214))
[void]$script:PlanList.Columns.Add('Bereich', (Get-Px 230)); [void]$script:PlanList.Columns.Add('Größe', (Get-Px 82), 'Right'); [void]$script:PlanList.Columns.Add('Ziel auf diesem PC', (Get-Px 330))
$script:PlanView.Controls.Add($script:PlanList)
$script:BrowserCheck = [Windows.Forms.CheckBox]::new(); $script:BrowserCheck.Location = [Drawing.Point]::new(0, (Get-Px 222)); $script:BrowserCheck.Size = [Drawing.Size]::new((Get-Px 664), (Get-Px 24))
$script:BrowserCheck.Font = Get-UiFont 'Segoe UI Semibold' 10; $script:BrowserCheck.ForeColor = $script:Col.Text; $script:BrowserCheck.Checked = $true; $script:BrowserCheck.BackColor = [Drawing.Color]::White
$script:BrowserCheck.Add_CheckedChanged({ Update-PlanView }); $script:PlanView.Controls.Add($script:BrowserCheck)
$script:BrowserNote = New-UiLabel -Parent $script:PlanView -X 20 -Y 246 -Width 644 -Height 34 -Text 'Lesezeichen, Verlauf, Erweiterungen, Thunderbird-Mails. Gespeicherte Passwörter von Chrome/Edge/Brave/Vivaldi/Opera sind an das alte Windows gebunden (Browser-Sync nutzen). Ein schon benutztes Profil auf diesem PC wird ersetzt.' -Size 8.5 -Color 'Muted'
$script:HintBox = [Windows.Forms.RichTextBox]::new(); $script:HintBox.ReadOnly = $true; $script:HintBox.BorderStyle = 'None'; $script:HintBox.BackColor = $script:Col.Soft
$script:HintBox.Font = Get-UiFont 'Segoe UI' 9; $script:HintBox.ForeColor = $script:Col.Muted; $script:HintBox.ScrollBars = 'Vertical'; $script:HintBox.DetectUrls = $false
$script:HintBox.Location = [Drawing.Point]::new(0, (Get-Px 286)); $script:HintBox.Size = [Drawing.Size]::new((Get-Px 664), (Get-Px 76)); $script:PlanView.Controls.Add($script:HintBox)
$script:TotalLabel = New-UiLabel -Parent $script:PlanView -X 0 -Y 368 -Width 664 -Height 30 -Text '' -Size 11 -Font 'Segoe UI Semibold' -Align 'MiddleLeft'

# Seite 5: Datenumzug
$p = $script:Pages[4]
$script:RunTitle = New-UiLabel -Parent $p -X 0 -Y 0 -Width 664 -Height 36 -Text 'Datenumzug' -Size 17 -Font 'Segoe UI Semibold'
$script:RunCurrent = New-UiLabel -Parent $p -X 0 -Y 42 -Width 664 -Height 26 -Text '' -Size 11 -Font 'Segoe UI Semibold' -Align 'MiddleLeft'
$script:RunBar = New-Bar -Parent $p -Name 'bar_run' -X 0 -Y 74 -Width 664 -Height 20
$script:RunInfo = New-UiLabel -Parent $p -X 0 -Y 100 -Width 664 -Height 22 -Text '' -Size 9.5 -Color 'Muted' -Align 'MiddleLeft'
$script:RunResult = New-UiLabel -Parent $p -X 0 -Y 128 -Width 664 -Height 30 -Text '' -Size 12 -Font 'Segoe UI Semibold' -Align 'MiddleLeft'
$script:LogBox = [Windows.Forms.RichTextBox]::new(); $script:LogBox.ReadOnly = $true; $script:LogBox.BorderStyle = 'None'; $script:LogBox.BackColor = $script:Col.Soft
$script:LogBox.Font = Get-UiFont 'Segoe UI' 9; $script:LogBox.ForeColor = $script:Col.Muted; $script:LogBox.ScrollBars = 'Vertical'; $script:LogBox.DetectUrls = $false
$script:LogBox.Location = [Drawing.Point]::new(0, (Get-Px 164)); $script:LogBox.Size = [Drawing.Size]::new((Get-Px 664), (Get-Px 222)); $p.Controls.Add($script:LogBox)
$script:OpenLogsButton = New-PillButton -Parent $p -Name 'btn_logs' -Text 'Protokollordner' -Style 'grey' -Icon 'folder' -X 0 -Y 396 -Width 196 -Height 40 -FontSize 10.5
$script:OpenListButton = New-PillButton -Parent $p -Name 'btn_list' -Text 'Programmliste' -Style 'grey' -Icon 'doc' -X 208 -Y 396 -Width 186 -Height 40 -FontSize 10.5
$script:OpenFailButton = New-PillButton -Parent $p -Name 'btn_fail' -Text 'Fehlerliste' -Style 'grey' -Icon 'doc' -X 406 -Y 396 -Width 170 -Height 40 -FontSize 10.5
foreach ($b in $script:OpenLogsButton, $script:OpenListButton, $script:OpenFailButton) { $b.Visible = $false }
$script:OpenLogsButton.Add_Click({ if ($script:LogDir) { Start-Process explorer.exe -ArgumentList ('"{0}"' -f $script:LogDir) } })
$script:OpenListButton.Add_Click({ if ($script:Result -and $script:Result.ListFile -and (Test-Path -LiteralPath $script:Result.ListFile)) { Start-Process notepad.exe -ArgumentList ('"{0}"' -f $script:Result.ListFile) } })
$script:OpenFailButton.Add_Click({ if ($script:Result -and $script:Result.FailFile -and (Test-Path -LiteralPath $script:Result.FailFile)) { Start-Process notepad.exe -ArgumentList ('"{0}"' -f $script:Result.FailFile) } })

# ---------------------------------------------------------------------------
# Ablauflogik
# ---------------------------------------------------------------------------
$script:OldRoot = $null; $script:OldProfile = $null; $script:Plan = $null; $script:PlanKey = $null; $script:PlanOut = $null
$script:Worker = $null; $script:WorkerKind = $null; $script:Result = $null; $script:TransferDone = $false
$script:DiskKey = $null; $script:LogPos = [int64]0; $script:LogRest = ''; $script:Tick = 0

function Update-DiskList {
    $script:Form.Cursor = [Windows.Forms.Cursors]::WaitCursor
    try {
        $disks = @(Get-OldDiskCandidates)
        $locked = @(); try { $locked = @(Get-BitLockerVolume -ErrorAction Stop | Where-Object { $_.LockStatus -eq 'Locked' } | ForEach-Object { $_.MountPoint }) } catch {}
        $script:BitLockerLabel.Text = if ($locked.Count) { 'BitLocker-gesperrt: {0} – mit dem Wiederherstellungsschlüssel entsperren (Explorer: Doppelklick auf das Laufwerk), dann "Erneut suchen".' -f ($locked -join ', ') } else { '' }
        $items = @()
        foreach ($d in $disks) {
            $title = $d.Root; if ($d.Label) { $title += '  ' + $d.Label }
            $sub = if ($d.Size) { '{0} gesamt  ·  {1} frei' -f (Format-Size $d.Size), (Format-Size $d.Free) } else { 'Größe unbekannt' }
            $items += [pscustomobject]@{ Title = $title; Sub = $sub; Badge = $(if ($d.HasWindows) { 'Windows-Installation' } else { 'nur Benutzerordner' }); BadgeKind = $(if ($d.HasWindows) { 'green' } else { 'grey' }); Value = $d.Root; Disabled = $false }
        }
        if (-not $items.Count) { $items = @([pscustomobject]@{ Title = 'Keine alte Windows-Platte gefunden'; Sub = 'Platte per USB-Adapter anschließen (ggf. BitLocker entsperren) und "Erneut suchen" klicken.'; Badge = ''; BadgeKind = ''; Value = $null; Disabled = $true }) }
        $preselect = -1
        for ($i = 0; $i -lt $items.Count; $i++) { if ($items[$i].Value -and $items[$i].Value -eq $script:OldRoot) { $preselect = $i } }
        if ($preselect -lt 0 -and @($disks | Where-Object { $_.HasWindows }).Count -eq 1) { for ($i = 0; $i -lt $disks.Count; $i++) { if ($disks[$i].HasWindows) { $preselect = $i } } }
        if ($preselect -lt 0 -and $disks.Count -eq 1) { $preselect = 0 }
        Set-ChoiceList -Container $script:DiskList -Key 'disk' -Items $items -Selected $preselect -OnSelect {
            param($item)
            if ($item.Value -ne $script:OldRoot) {
                $script:OldRoot = $item.Value; $script:OldProfile = $null; $script:Plan = $null; $script:PlanKey = $null
                $script:MaxPage = [Math]::Min($script:MaxPage, 1)
                $script:Nav[2].Sub = '–'; $script:Nav[3].Sub = '–'
            }
            $script:Nav[1].Sub = $item.Title
            Update-Nav
        }
        if ($preselect -lt 0) { $script:OldRoot = $null; $script:Nav[1].Sub = 'noch nicht gewählt'; $script:MaxPage = [Math]::Min($script:MaxPage, 1); Update-Nav }
    } finally { $script:Form.Cursor = [Windows.Forms.Cursors]::Default }
    Update-Buttons
}

function Update-ProfileList {
    $profiles = @(Get-OldProfiles -OldRoot $script:OldRoot)
    $items = @()
    foreach ($pr in $profiles) {
        $sub = if ($pr.LastUsed) { 'zuletzt benutzt: {0:dd.MM.yyyy}' -f $pr.LastUsed } else { 'keine Anmeldedaten (NTUSER.DAT) gefunden' }
        $items += [pscustomobject]@{ Title = $pr.Name; Sub = $sub; Badge = ''; BadgeKind = ''; Value = $pr.Path; Disabled = $false }
    }
    if ($items.Count) { $items[0].Badge = 'zuletzt benutzt'; $items[0].BadgeKind = 'green'; if (-not $profiles[0].LastUsed) { $items[0].Badge = '' } }
    if (-not $items.Count) { $items = @([pscustomobject]@{ Title = 'Keine Benutzerprofile gefunden'; Sub = "Unter $($script:OldRoot)Users liegt kein Profil – andere Platte wählen."; Badge = ''; BadgeKind = ''; Value = $null; Disabled = $true }) }
    $preselect = 0
    for ($i = 0; $i -lt $items.Count; $i++) { if ($items[$i].Value -and $items[$i].Value -eq $script:OldProfile) { $preselect = $i } }
    if ($items[0].Disabled) { $preselect = -1 }
    Set-ChoiceList -Container $script:ProfileList -Key 'profile' -Items $items -Selected $preselect -OnSelect {
        param($item)
        if ($item.Value -ne $script:OldProfile) { $script:OldProfile = $item.Value; $script:Plan = $null; $script:PlanKey = $null; $script:MaxPage = [Math]::Min($script:MaxPage, 2); $script:Nav[3].Sub = '–' }
        $script:Nav[2].Sub = $item.Title
        Update-Nav
    }
    $script:DiskKey = $script:OldRoot
}

function Start-Worker { param([string]$WorkerMode, [string]$JobFile)
    $argList = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{0}" -Mode {1} -DataFile "{2}"' -f $PSCommandPath, $WorkerMode, $JobFile
    if ($Test) { $argList += ' -Test' }
    Remove-Item -LiteralPath (Join-Path $script:LogDir 'status.txt') -Force -ErrorAction SilentlyContinue
    $process = Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -ArgumentList $argList -WindowStyle Hidden -PassThru
    $null = $process.Handle   # sonst ist ExitCode nach dem Ende leer
    $script:Worker = $process; $script:WorkerKind = $WorkerMode
}

function Start-PlanWorker {
    if (-not $script:LogDir) { Initialize-Log $null; Write-Log "=== $($script:ToolName) auf $($env:COMPUTERNAME), Zielkonto $TargetProfile ===" }
    Write-Log "Alte Platte: $($script:OldRoot); altes Profil: $($script:OldProfile)"
    $script:PlanOut = Join-Path $script:LogDir 'plan.json'
    Remove-Item -LiteralPath $script:PlanOut, ($script:PlanOut + '.err') -Force -ErrorAction SilentlyContinue
    $job = [pscustomobject]@{ LogDir = $script:LogDir; OldRoot = $script:OldRoot; OldProfile = $script:OldProfile; TargetProfile = $TargetProfile; TargetSid = $TargetSid; OutFile = $script:PlanOut }
    $jobFile = Join-Path $script:LogDir 'plan-auftrag.json'; Write-JsonFile -Path $jobFile -Object $job
    $script:Plan = $null; $script:PlanKey = '{0}|{1}' -f $script:OldRoot, $script:OldProfile
    $script:PlanView.Visible = $false; $script:PlanBusy.Visible = $true; $script:PlanRetry.Visible = $false
    $script:PlanBusyTitle.Text = 'Umfang wird ermittelt …'; $script:PlanBusyTitle.ForeColor = $script:Col.Text; $script:PlanBusyText.Text = 'Benutzerordner des alten PCs werden gelesen …'
    $script:PlanBusyBar.Visible = $true; $script:Bars['bar_plan'].Busy = $true
    $script:PlanBusyNote.Text = 'Bei großen Profilen kann das einige Minuten dauern (alle Dateien werden gezählt).'
    $script:Nav[3].Sub = 'wird ermittelt …'; Update-Nav
    Start-Worker -WorkerMode 'Plan' -JobFile $jobFile
    Update-Buttons
}

function Get-PlanTotal {
    $total = [int64]$script:Plan.LooseBytes
    foreach ($it in @($script:Plan.Items)) { if (-not $it) { continue }; if ($it.Kind -eq 'browser' -and -not $script:BrowserCheck.Checked) { continue }; $total += [int64]$it.Bytes }
    return $total
}
function Update-PlanView {
    $plan = $script:Plan; if (-not $plan) { return }
    $withProfiles = $script:BrowserCheck.Checked
    $script:PlanList.BeginUpdate()
    try {
        $script:PlanList.Items.Clear()
        foreach ($it in @($plan.Items)) {
            if (-not $it) { continue }
            $size = if ($it.Cloud) { 'nur lokal' } else { Format-Size ([int64]$it.Bytes) }
            $row = [Windows.Forms.ListViewItem]::new([string[]]@($it.Label, $size, $it.Target))
            if ($it.Kind -eq 'browser' -and -not $withProfiles) { $row.ForeColor = Get-UiColor '#A6B4C4'; $row.Text = $it.Label + ' (nicht gewählt)' }
            elseif ($it.Kind -eq 'cloud') { $row.ForeColor = $script:Col.Orange }
            [void]$script:PlanList.Items.Add($row)
        }
        $loose = @($plan.LooseFiles | Where-Object { $_ })
        if ($loose.Count) { [void]$script:PlanList.Items.Add([Windows.Forms.ListViewItem]::new([string[]]@("lose Dateien ($($loose.Count))", (Format-Size ([int64]$plan.LooseBytes)), $plan.TargetProfile))) }
        $listRow = [Windows.Forms.ListViewItem]::new([string[]]@('Programmliste (neu erstellt)', '', (Join-Path $plan.DesktopTarget 'Installierte Programme (alter PC).txt'))); $listRow.ForeColor = $script:Col.Green
        [void]$script:PlanList.Items.Add($listRow)
    } finally { $script:PlanList.EndUpdate() }
    $total = Get-PlanTotal; $free = [int64]$plan.FreeBytes
    $script:TotalLabel.Text = 'Gesamt ca. {0}   ·   frei auf {1} {2}{3}' -f (Format-Size $total), $plan.FreeRoot, (Format-Size $free), $(if ($total -gt $free) { '   –   NICHT GENUG PLATZ!' })
    $script:TotalLabel.ForeColor = if ($total -gt $free) { $script:Col.Red } else { $script:Col.Text }
    $script:Nav[3].Sub = 'ca. ' + (Format-Size $total); Update-Nav
}
function Show-PlanResult {
    $plan = $script:Plan
    $browsers = @($plan.Browsers | Where-Object { $_ })
    $script:BrowserCheck.Visible = [bool]$browsers.Count; $script:BrowserNote.Visible = [bool]$browsers.Count
    if ($browsers.Count) { $script:BrowserCheck.Text = 'Browser- und Mailprofile übernehmen ({0})' -f (($browsers | ForEach-Object { $_.Name }) -join ', ') }
    $script:HintBox.Clear()
    $hints = @($plan.Hints | Where-Object { $_ })
    if (-not $hints.Count) { Add-ColoredLine -Box $script:HintBox -Text 'Keine Besonderheiten gefunden.' -Color $script:Col.Green }
    foreach ($h in $hints) { Add-ColoredLine -Box $script:HintBox -Text $h.Text -Color $(if ($h.Level -eq 'warn') { $script:Col.Orange } else { $script:Col.Muted }) }
    $script:HintBox.SelectionStart = 0; $script:HintBox.ScrollToCaret()
    $script:PlanBusy.Visible = $false; $script:PlanView.Visible = $true
    Update-PlanView
}

function Start-Transfer {
    $plan = $script:Plan; if (-not $plan) { return }
    $withProfiles = $script:BrowserCheck.Visible -and $script:BrowserCheck.Checked
    $total = Get-PlanTotal; $free = [int64]$plan.FreeBytes
    $text = "Datenumzug jetzt starten?`n`nVon:  {0}`nNach:  {1}`nUmfang:  ca. {2}" -f $plan.OldProfile, $plan.TargetProfile, (Format-Size $total)
    $icon = 'Question'
    if ($total -gt $free) { $text += "`n`nACHTUNG: Auf {0} sind nur {1} frei – es passen nicht alle Daten!" -f $plan.FreeRoot, (Format-Size $free); $icon = 'Warning' }
    if ([Windows.Forms.MessageBox]::Show($script:Form, $text, 'Datenumzug', 'YesNo', $icon) -ne 'Yes') { return }
    if ($withProfiles) {
        while ($true) {
            $running = @(@($plan.Browsers) | Where-Object { $_ -and (Get-Process -Name $_.Process -ErrorAction SilentlyContinue) } | ForEach-Object { $_.Name } | Select-Object -Unique)
            if (-not $running.Count) { break }
            $answer = [Windows.Forms.MessageBox]::Show($script:Form, ("Bitte zuerst schließen: {0}`n`nWiederholen = erneut prüfen`nAbbrechen = Browser-/Mailprofile diesmal nicht übernehmen" -f ($running -join ', ')), 'Datenumzug', 'RetryCancel', 'Warning')
            if ($answer -ne 'Retry') { $withProfiles = $false; $script:BrowserCheck.Checked = $false; break }
        }
    }
    $plan.WithProfiles = [bool]$withProfiles
    $jobFile = Join-Path $script:LogDir 'umzug.json'; Write-JsonFile -Path $jobFile -Object $plan
    Remove-Item -LiteralPath $plan.ResultFile -Force -ErrorAction SilentlyContinue
    try { $script:FreeStart = [int64]([IO.DriveInfo]::new($plan.FreeRoot)).AvailableFreeSpace } catch { $script:FreeStart = [int64]0 }
    $script:TransferStart = Get-Date; $script:TransferTotal = Get-PlanTotal
    $script:LogPos = if (Test-Path -LiteralPath $script:Log) { [int64](Get-Item -LiteralPath $script:Log).Length } else { [int64]0 }; $script:LogRest = ''
    $script:LogBox.Clear(); $script:RunResult.Text = ''
    $script:RunTitle.Text = 'Datenumzug läuft …'; $script:RunCurrent.Text = 'Wird gestartet …'; $script:RunInfo.Text = ''
    $script:Bars['bar_run'].Busy = $false; $script:Bars['bar_run'].Value = 0.0
    $script:NavLocked = $true
    Start-Worker -WorkerMode 'Copy' -JobFile $jobFile
    Show-Page 4
}

function Read-WorkerStatus {
    $file = Join-Path $script:LogDir 'status.txt'
    if (-not (Test-Path -LiteralPath $file)) { return $null }
    try {
        $stream = [IO.FileStream]::new($file, 'Open', 'Read', 'ReadWrite, Delete')
        try { $reader = [IO.StreamReader]::new($stream, [Text.Encoding]::UTF8); $text = $reader.ReadToEnd() } finally { $stream.Dispose() }
    } catch { return $null }
    $parts = $text.Split([char]'|', 6)
    if ($parts.Count -lt 6) { return $null }
    try { return [pscustomobject]@{ Index = [int]$parts[0]; Count = [int]$parts[1]; Done = [int64]$parts[2]; ItemBytes = [int64]$parts[3]; Total = [int64]$parts[4]; Text = $parts[5] } } catch { return $null }
}
function Read-NewLogLines {
    if (-not $script:Log -or -not (Test-Path -LiteralPath $script:Log)) { return }
    $read = 0
    try {
        $stream = [IO.FileStream]::new($script:Log, 'Open', 'Read', 'ReadWrite, Delete')
        try {
            if ($stream.Length -lt $script:LogPos) { $script:LogPos = 0 }
            [void]$stream.Seek($script:LogPos, 'Begin')
            $buffer = New-Object byte[] ([Math]::Max([int64]0, $stream.Length - $script:LogPos))
            if ($buffer.Length) { $read = $stream.Read($buffer, 0, $buffer.Length); $script:LogPos += $read }
        } finally { $stream.Dispose() }
    } catch { return }
    if ($read -le 0) { return }
    $text = $script:LogRest + [Text.Encoding]::UTF8.GetString($buffer, 0, $read)
    $lines = $text -split "`r?`n"
    $script:LogRest = $lines[-1]
    if ($lines.Count -lt 2) { return }
    foreach ($line in $lines[0..($lines.Count - 2)]) {
        $m = [regex]::Match($line.TrimStart([char]0xFEFF), '^\[(\d\d:\d\d:\d\d)\] (.*)$')
        if (-not $m.Success) { continue }   # Robocopy-Rohzeilen nur im Protokoll
        $content = $m.Groups[2].Value
        if ($content -match '^\s+Robocopy-Code') { continue }
        $content = $content -replace '^Kopiere (.+?): .+ -> (.+)$', 'Kopiere $1 -> $2'
        Add-ColoredLine -Box $script:LogBox -Text ('{0}  {1}' -f $m.Groups[1].Value, $content) -Color (Get-LineColor $content)
    }
}
function Update-TransferProgress {
    $status = Read-WorkerStatus
    if (-not $status) { return }
    $written = [int64]0
    try { $written = $script:FreeStart - [int64]([IO.DriveInfo]::new($script:Plan.FreeRoot)).AvailableFreeSpace } catch {}
    $current = [Math]::Min([Math]::Max([int64]$written, [int64]$status.Done), [int64]($status.Done + $status.ItemBytes))
    $value = if ($status.Total -gt 0) { [double]$current / $status.Total } elseif ($status.Count -gt 0) { [double]($status.Index - 1) / $status.Count } else { 0 }
    $value = [Math]::Max(0, [Math]::Min(0.99, $value))
    $script:Bars['bar_run'].Value = $value; $script:RunBar.Invalidate()
    $script:RunCurrent.Text = 'Bereich {0} von {1}:  {2}' -f $status.Index, $status.Count, $status.Text
    $script:RunInfo.Text = '{0:N0} %   ·   {1} von ca. {2}   ·   Laufzeit {3:hh\:mm\:ss}' -f ($value * 100), (Format-Size $current), (Format-Size $status.Total), ((Get-Date) - $script:TransferStart)
    $script:Nav[4].Sub = 'läuft – {0:N0} %' -f ($value * 100); $script:NavLabels[4].Invalidate()
}
function Complete-Plan { param([int]$ExitCode)
    if ($script:PlanOut -and (Test-Path -LiteralPath $script:PlanOut)) {
        try { $script:Plan = Read-JsonFile $script:PlanOut; Show-PlanResult; return } catch { $message = $_.Exception.Message }
    } else {
        $err = $script:PlanOut + '.err'
        $message = if (Test-Path -LiteralPath $err) { Get-Content -LiteralPath $err -Raw -Encoding UTF8 } else { "Der Hintergrundprozess wurde beendet (Code $ExitCode)." }
    }
    $script:Bars['bar_plan'].Busy = $false; $script:PlanBusyBar.Visible = $false
    $script:PlanBusyTitle.Text = 'Der Plan konnte nicht erstellt werden'; $script:PlanBusyTitle.ForeColor = $script:Col.Red
    $script:PlanBusyText.Text = ''; $script:PlanBusyNote.Text = $message; $script:PlanRetry.Visible = $true
    $script:Nav[3].Sub = 'Fehler'; Update-Nav
}
function Complete-Transfer { param([int]$ExitCode)
    Read-NewLogLines
    $script:Result = $null
    if ($script:Plan.ResultFile -and (Test-Path -LiteralPath $script:Plan.ResultFile)) { try { $script:Result = Read-JsonFile $script:Plan.ResultFile } catch {} }
    $script:TransferDone = $true; $script:MaxPage = 4
    $script:Bars['bar_run'].Value = 1.0; $script:RunBar.Invalidate()
    if (-not $script:Result -or $script:Result.Error) {
        $script:RunTitle.Text = 'Datenumzug abgebrochen'
        $script:RunResult.Text = if ($script:Result) { 'Fehler: ' + $script:Result.Error } else { "Der Hintergrundprozess wurde beendet (Code $ExitCode) – Protokoll prüfen." }
        $script:RunResult.ForeColor = $script:Col.Red; $script:Nav[4].Sub = 'abgebrochen'
    } else {
        $script:RunTitle.Text = 'Datenumzug abgeschlossen'
        $script:RunCurrent.Text = 'Dauer {0}' -f $script:Result.Duration
        if ([int]$script:Result.FailureCount) { $script:RunResult.Text = '{0} Datei(en) nicht übernommen – siehe Fehlerliste' -f $script:Result.FailureCount; $script:RunResult.ForeColor = $script:Col.Red }
        else { $script:RunResult.Text = 'Alle Dateien wurden übernommen.'; $script:RunResult.ForeColor = $script:Col.Green }
        $script:Nav[4].Sub = 'abgeschlossen'
    }
    $script:OpenLogsButton.Visible = $true
    $script:OpenListButton.Visible = [bool]($script:Result -and $script:Result.ListFile)
    $script:OpenFailButton.Visible = [bool]($script:Result -and $script:Result.FailFile)
    if ($script:OpenListButton.Visible -eq $false) { $script:OpenFailButton.Left = $script:OpenListButton.Left }
    Update-Nav; Update-Buttons
}

function Show-Page { param([int]$Index)
    for ($i = 0; $i -lt $script:Pages.Count; $i++) { $script:Pages[$i].Visible = ($i -eq $Index) }
    $script:Page = $Index
    if ($Index -gt $script:MaxPage) { $script:MaxPage = $Index }
    switch ($Index) {
        1 { if (-not $script:Choices.ContainsKey('disk')) { Update-DiskList } }
        2 { if ($script:DiskKey -ne $script:OldRoot -or -not $script:Choices.ContainsKey('profile')) { Update-ProfileList } }
        3 { $key = '{0}|{1}' -f $script:OldRoot, $script:OldProfile; if ($script:PlanKey -ne $key -and -not $script:Worker) { Start-PlanWorker } }
    }
    $script:FooterLabel.Text = switch ($Index) {
        0 { 'Schritt 1 von 5' } 1 { 'Schritt 2 von 5  ·  Doppelklick wählt und geht weiter' } 2 { 'Schritt 3 von 5  ·  Doppelklick wählt und geht weiter' }
        3 { 'Schritt 4 von 5  ·  noch wird nichts kopiert' } 4 { 'Schritt 5 von 5' }
    }
    Update-Nav; Update-Buttons
}
function Update-Buttons {
    $busy = [bool]$script:Worker
    $script:BackButton.Visible = ($script:Page -ge 1 -and $script:Page -le 3)
    Set-PillButton -Button $script:BackButton -Enabled (-not $busy)
    switch ($script:Page) {
        0 { Set-PillButton -Button $script:NextButton -Text 'Weiter' -Style 'blue' -Icon 'next' -Enabled $true }
        1 { Set-PillButton -Button $script:NextButton -Text 'Weiter' -Style 'blue' -Icon 'next' -Enabled ([bool]$script:OldRoot) }
        2 { Set-PillButton -Button $script:NextButton -Text 'Weiter' -Style 'blue' -Icon 'next' -Enabled ([bool]$script:OldProfile) }
        3 { Set-PillButton -Button $script:NextButton -Text 'Umzug starten' -Style 'green' -Icon 'play' -Enabled ([bool]$script:Plan -and -not $busy) }
        4 { if ($script:TransferDone) { Set-PillButton -Button $script:NextButton -Text 'Fertig' -Style 'blue' -Icon 'check' -Enabled $true } else { Set-PillButton -Button $script:NextButton -Text 'Läuft …' -Style 'green' -Icon '' -Enabled $false } }
    }
}
function Invoke-Next {
    if (-not $script:NextButton.Enabled) { return }
    switch ($script:Page) {
        0 { Show-Page 1 }
        1 { if ($script:OldRoot) { Show-Page 2 } }
        2 { if ($script:OldProfile) { Show-Page 3 } }
        3 { Start-Transfer }
        4 { if ($script:TransferDone) { $script:Form.Close() } }
    }
}

$script:Timer = [Windows.Forms.Timer]::new(); $script:Timer.Interval = 60
$script:Timer.Add_Tick({
    try {
        $script:Tick++
        foreach ($name in 'bar_plan') { $bar = $script:Bars[$name]; if ($bar.Busy -and $script:PlanBusyBar.Visible -and $script:Pages[3].Visible) { $bar.Phase = ($bar.Phase + 0.012) % 1; $script:PlanBusyBar.Invalidate() } }
        if (-not $script:Worker) { return }
        if ($script:Tick % 6 -eq 0) {
            if ($script:WorkerKind -eq 'Plan') { $status = Read-WorkerStatus; if ($status -and $status.Text) { $script:PlanBusyText.Text = if ($status.Count) { '{0}   ({1} von {2})' -f $status.Text, $status.Index, $status.Count } else { $status.Text } } }
            else { Update-TransferProgress; Read-NewLogLines }
        }
        if ($script:Worker.HasExited) {
            $kind = $script:WorkerKind; $code = $script:Worker.ExitCode
            $script:Worker.Dispose(); $script:Worker = $null; $script:WorkerKind = $null
            if ($kind -eq 'Plan') { Complete-Plan -ExitCode $code } else { Complete-Transfer -ExitCode $code }
            Update-Buttons
        }
    } catch { Write-Log ("Oberfläche: {0}" -f $_.Exception.Message) }
})
$form.Add_Shown({ Show-Page 0; $script:Timer.Start() })
$form.Add_FormClosing({ param($ctl, $ev)
    if ($script:Worker -and -not $script:Worker.HasExited) {
        $question = if ($script:WorkerKind -eq 'Copy') { 'Der Datenumzug läuft noch. Wirklich abbrechen? Bereits kopierte Dateien bleiben erhalten.' } else { 'Die Ermittlung läuft noch. Abbrechen und beenden?' }
        if ([Windows.Forms.MessageBox]::Show($script:Form, $question, 'Datenumzug', 'YesNo', 'Warning') -ne 'Yes') { $ev.Cancel = $true; return }
        try { & taskkill.exe /PID $script:Worker.Id /T /F 2>&1 | Out-Null } catch {}
        Write-Log 'Vom Benutzer abgebrochen.'
    }
    $script:Timer.Stop()
})

try { [void]$form.ShowDialog() }
catch {
    Write-Log ("FEHLER Oberfläche: {0}" -f $_.Exception.Message)
    [void][Windows.Forms.MessageBox]::Show(("Unerwarteter Fehler:`n{0}" -f $_.Exception.Message), 'Datenumzug', 'OK', 'Error')
}
finally { $script:Timer.Dispose(); $form.Dispose(); if ($script:Background) { $script:Background.Dispose() } }
