# Werkzeuge einrichten – prüft, ob die (nicht mitgelieferten) Fremdprogramme an der richtigen Stelle liegen,
# und öffnet auf Wunsch die offizielle Download-Seite des Herstellers.
# Die Programme werden NICHT automatisch heruntergeladen: Lizenz und Download liegen beim jeweiligen Hersteller.
# Start: Rechtsklick > "Mit PowerShell ausführen" (keine Adminrechte nötig).

$Root = $PSScriptRoot
$tools = @(
    [pscustomobject]@{ Name = 'BlueScreenView (NirSoft) für WinLiveStick'; Path = 'WinLiveStick\BlueScreenView\x64\BlueScreenView.exe'; Url = 'https://www.nirsoft.net/utils/blue_screen_view.html'
        Hint = '64-Bit-ZIP herunterladen und nach WinLiveStick\BlueScreenView\x64\ entpacken. Wertet Bluescreen-Abbilder aus (optional).' },
    [pscustomobject]@{ Name = 'CrystalDiskInfo für WinLiveStick (SMART im PE)'; Path = 'CrystalDiskInfo\DiskInfo64.exe'; Url = 'https://crystalmark.info/en/software/crystaldiskinfo/'
        Hint = 'ZIP-Version (Standard Edition) entpacken. Auf dem Stick NEBEN den Ordner WinLiveStick legen: <PE-Medium>\Programs\CrystalDiskInfo\ (hier im Repository: CrystalDiskInfo\).' },
    [pscustomobject]@{ Name = 'BlueScreenView (NirSoft) für System-Service-Kit'; Path = 'System-Service-Kit\Tools\BlueScreenView\x64\BlueScreenView.exe'; Url = 'https://www.nirsoft.net/utils/blue_screen_view.html'
        Hint = '64-Bit-ZIP nach System-Service-Kit\Tools\BlueScreenView\x64\, 32-Bit-ZIP nach ...\x86\ entpacken.' },
    [pscustomobject]@{ Name = 'CrystalDiskInfo für System-Service-Kit'; Path = 'System-Service-Kit\Tools\CrystalDiskInfo9_9_5\DiskInfo64.exe'; Url = 'https://crystalmark.info/en/software/crystaldiskinfo/'
        Hint = 'ZIP-Version entpacken nach System-Service-Kit\Tools\CrystalDiskInfo9_9_5\ (Ordnername genau so, unabhängig von der Version).' },
    [pscustomobject]@{ Name = 'AdwCleaner (Malwarebytes)'; Path = 'System-Service-Kit\Tools\adwcleaner.exe'; Url = 'https://www.malwarebytes.com/adwcleaner'
        Hint = 'Datei als System-Service-Kit\Tools\adwcleaner.exe speichern.' },
    [pscustomobject]@{ Name = 'Emsisoft Emergency Kit'; Path = 'System-Service-Kit\Tools\EEK\Start Scanner.exe'; Url = 'https://www.emsisoft.com/en/home/emergencykit/'
        Hint = 'Emergency Kit nach System-Service-Kit\Tools\EEK\ entpacken (enthält "Start Scanner.exe").' },
    [pscustomobject]@{ Name = 'HWMonitor (CPUID)'; Path = 'System-Service-Kit\Tools\hwmonitor_1.68\HWMonitor_x64.exe'; Url = 'https://www.cpuid.com/softwares/hwmonitor.html'
        Hint = 'ZIP-Version nach System-Service-Kit\Tools\hwmonitor_1.68\ entpacken (Ordnername genau so).' },
    [pscustomobject]@{ Name = 'HeavyLoad (JAM Software)'; Path = 'System-Service-Kit\Tools\HeavyLoad-x64\HeavyLoad.exe'; Url = 'https://www.jam-software.com/heavyload'
        Hint = 'Programmdateien (HeavyLoad.exe usw.) nach System-Service-Kit\Tools\HeavyLoad-x64\ kopieren.' },
    [pscustomobject]@{ Name = 'y-cruncher (CPU-Belastungstest, Lizenz: gewerbliche Nutzung nur nach Absprache mit dem Autor)'; Path = 'System-Service-Kit\Tools\y-cruncher\y-cruncher.exe'; Url = 'http://www.numberworld.org/y-cruncher/'
        Hint = 'Inhalt des ZIP-Ordners "y-cruncher v<Version>" nach System-Service-Kit\Tools\y-cruncher\ kopieren (y-cruncher.exe + Binaries).' },
    [pscustomobject]@{ Name = 'Prime95 (CPU-Belastungstest)'; Path = 'System-Service-Kit\Tools\Prime95\prime95.exe'; Url = 'https://www.mersenne.org/download/'
        Hint = 'Windows-64-Bit-ZIP nach System-Service-Kit\Tools\Prime95\ entpacken (enthält prime95.exe).' }
)

Write-Host 'Werkzeuge für WinLiveStick und System-Service-Kit' -ForegroundColor Cyan
Write-Host 'Alle Werkzeuge sind optional: fehlt eines, läuft die jeweilige Prüfung ohne dieses Werkzeug weiter.' -ForegroundColor DarkGray
Write-Host ''
$missing = @()
foreach ($t in $tools) {
    $full = Join-Path $Root $t.Path
    if (Test-Path -LiteralPath $full -PathType Leaf) { Write-Host ('[OK]     {0}' -f $t.Name) -ForegroundColor Green }
    else { Write-Host ('[FEHLT]  {0}' -f $t.Name) -ForegroundColor Yellow; $missing += $t }
}
if (-not $missing.Count) { Write-Host "`nAlle Werkzeuge sind vorhanden." -ForegroundColor Green; Read-Host 'Enter zum Beenden' | Out-Null; return }

Write-Host ''
foreach ($t in $missing) {
    Write-Host $t.Name -ForegroundColor Cyan
    Write-Host ('  Ziel:   {0}' -f (Join-Path $Root $t.Path))
    Write-Host ('  Hinweis: {0}' -f $t.Hint)
    Write-Host ('  Seite:  {0}' -f $t.Url)
    $dir = Split-Path -Parent (Join-Path $Root $t.Path)
    $a = (Read-Host '  Download-Seite öffnen und Zielordner anlegen? [j/N]').Trim().ToLowerInvariant()
    if ($a -in 'j', 'ja', 'y') {
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        Start-Process $t.Url
        Start-Process explorer.exe -ArgumentList "`"$dir`""
    }
    Write-Host ''
}
Write-Host 'Nach dem Ablegen der Dateien dieses Skript erneut starten, um zu prüfen.' -ForegroundColor DarkGray
Read-Host 'Enter zum Beenden' | Out-Null
