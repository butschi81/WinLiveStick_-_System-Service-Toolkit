param(
    [switch]$Worker,
    [string]$TaskId,
    [string]$LogPath,
    [string]$FolderPath,
    [string]$SourcePath,
    [string]$CustomerName,
    [string]$TargetUserSid,
    [switch]$IncludeProfiles,
    [switch]$IncludeOneDrive,
    [switch]$IncludeDrivers,
    [switch]$EnableSystemProtection,
    [string]$Option,
    [string]$VisitDir
)

$ErrorActionPreference = 'Stop'
$script:LogPath = $LogPath
# Versionsnummer des Kits (bei jeder Änderung erhöhen; Ordner auf dem Stick heißt 'System-Service-Kit V<Version>').
$script:KitVersion = '2.15 Beta'
$script:WorkerMode = [bool]$Worker
$script:Utf8NoBom = [Text.UTF8Encoding]::new($false)
$script:TaskIssues = New-Object 'System.Collections.Generic.List[string]'
$script:CopyFailures = $null
# Windows-Architektur (auch aus einem 32-Bit-Prozess korrekt): AMD64, x86 oder ARM64.
$script:OsArchitecture = 'AMD64'
try { $script:OsArchitecture = [string](Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Environment' -ErrorAction Stop).PROCESSOR_ARCHITECTURE } catch {}
$script:OsBuild = [Environment]::OSVersion.Version.Build
# x64-Programme laufen auf ARM64 erst ab Windows 11 (Build 22000) in der Emulation.
$script:CanRunX64 = ($script:OsArchitecture -eq 'AMD64') -or ($script:OsArchitecture -eq 'ARM64' -and $script:OsBuild -ge 22000)
$script:ToolPaths = @{
    tool_adwcleaner      = 'Tools\adwcleaner.exe'
    tool_hwmonitor       = if ($script:CanRunX64) { 'Tools\hwmonitor_1.68\HWMonitor_x64.exe' } else { 'Tools\hwmonitor_1.68\HWMonitor_x32.exe' }
    tool_emsisoft        = 'Tools\EEK\Start Scanner.exe'
    tool_heavyload       = if ($script:CanRunX64) { 'Tools\HeavyLoad-x64\HeavyLoad.exe' } else { $null }
    tool_crystaldiskinfo = switch ($script:OsArchitecture) { 'ARM64' { 'Tools\CrystalDiskInfo9_9_5\DiskInfoA64.exe' } 'x86' { 'Tools\CrystalDiskInfo9_9_5\DiskInfo32.exe' } default { 'Tools\CrystalDiskInfo9_9_5\DiskInfo64.exe' } }
    # CPU-Belastungstest mit Fehlererkennung (Menü 'CPU-Belastungstest'); Ordnernamen fest, Programmversion beliebig.
    tool_ycruncher       = if ($script:CanRunX64) { 'Tools\y-cruncher\y-cruncher.exe' } else { $null }
    tool_prime95         = if ($script:CanRunX64) { 'Tools\Prime95\prime95.exe' } else { $null }
}
# Offizielle Download-Seiten der fremden Werkzeuge (werden in der öffentlichen Version nicht mitgeliefert).
$script:ToolDownloads = @{
    tool_adwcleaner      = 'https://www.malwarebytes.com/adwcleaner'
    tool_hwmonitor       = 'https://www.cpuid.com/softwares/hwmonitor.html'
    tool_emsisoft        = 'https://www.emsisoft.com/en/home/emergencykit/'
    tool_heavyload       = 'https://www.jam-software.com/heavyload'
    tool_crystaldiskinfo = 'https://crystalmark.info/en/software/crystaldiskinfo/'
    tool_bluescreenview  = 'https://www.nirsoft.net/utils/blue_screen_view.html'
    tool_ycruncher       = 'http://www.numberworld.org/y-cruncher/'
    tool_prime95         = 'https://www.mersenne.org/download/'
}

function Show-MissingToolDialog {
    # Hinweis "Programm nicht gefunden" mit anklickbarem Download-Link und Knopf für den Zielordner.
    param($Owner, [string]$Title, [string]$ToolPath, [string]$Url)
    $dlg = New-Object Windows.Forms.Form
    $dlg.Text = $Title; $dlg.FormBorderStyle = 'FixedDialog'; $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false; $dlg.ShowInTaskbar = $false
    $dlg.StartPosition = if ($Owner) { 'CenterParent' } else { 'CenterScreen' }
    $dlg.Font = New-Object Drawing.Font('Segoe UI', 9.5); $dlg.BackColor = [Drawing.Color]::White; $dlg.AutoScaleMode = 'Dpi'
    $dlg.ClientSize = New-Object Drawing.Size(560, 10)
    $y = 18
    $head = New-Object Windows.Forms.Label
    $head.Text = 'Programm nicht gefunden'; $head.Font = New-Object Drawing.Font('Segoe UI', 12, [Drawing.FontStyle]::Bold); $head.ForeColor = [Drawing.Color]::FromArgb(180, 90, 0)
    $head.AutoSize = $true; $head.Location = New-Object Drawing.Point(20, $y); $dlg.Controls.Add($head); $y += 34
    $folder = Split-Path -Parent $ToolPath
    $text = "Erwartet wird:`r`n$ToolPath`r`n`r`n"
    if ($Url) { $text += 'Fremde Werkzeuge werden nicht mit dem Kit verteilt. Bitte von der Herstellerseite herunterladen und (ggf. entpackt) unter genau diesem Pfad ablegen; der Ordnername muss stimmen.' }
    else { $text += 'Die Datei fehlt im Programmordner des Kits. Bitte das Kit vollständig neu kopieren.' }
    $info = New-Object Windows.Forms.Label
    $info.Text = $text; $info.AutoSize = $true; $info.MaximumSize = New-Object Drawing.Size(520, 0); $info.Location = New-Object Drawing.Point(20, $y)
    $dlg.Controls.Add($info); $y += $info.PreferredHeight + 12
    if ($Url) {
        $link = New-Object Windows.Forms.LinkLabel
        $link.Text = $Url; $link.AutoSize = $true; $link.MaximumSize = New-Object Drawing.Size(520, 0); $link.Location = New-Object Drawing.Point(20, $y); $link.Tag = $Url
        $link.Add_LinkClicked({ param($sender, $e) try { Start-Process -FilePath ([string]$sender.Tag) } catch { [Windows.Forms.MessageBox]::Show($_.Exception.Message, 'Link', 'OK', 'Warning') | Out-Null } })
        $dlg.Controls.Add($link); $y += $link.PreferredHeight + 10
        $setup = Join-Path (Split-Path -Parent $PSScriptRoot) 'Werkzeuge-einrichten.ps1'
        if ([IO.File]::Exists($setup)) {
            $hint = New-Object Windows.Forms.Label
            $hint.Text = 'Alle fehlenden Werkzeuge auf einmal: Werkzeuge-einrichten.ps1 im Hauptordner starten.'; $hint.ForeColor = [Drawing.Color]::DimGray
            $hint.AutoSize = $true; $hint.MaximumSize = New-Object Drawing.Size(520, 0); $hint.Location = New-Object Drawing.Point(20, $y); $dlg.Controls.Add($hint); $y += $hint.PreferredHeight + 10
        }
    }
    $y += 8
    $ok = New-Object Windows.Forms.Button
    $ok.Text = 'Schließen'; $ok.Size = New-Object Drawing.Size(110, 32); $ok.Location = New-Object Drawing.Point(430, $y); $ok.DialogResult = 'OK'
    $dlg.Controls.Add($ok); $dlg.AcceptButton = $ok; $dlg.CancelButton = $ok
    if ($Url) {
        $open = New-Object Windows.Forms.Button
        $open.Text = 'Download-Seite öffnen'; $open.Size = New-Object Drawing.Size(170, 32); $open.Location = New-Object Drawing.Point(20, $y); $open.Tag = $Url
        $open.Add_Click({ param($sender, $e) try { Start-Process -FilePath ([string]$sender.Tag) } catch {} })
        $dlg.Controls.Add($open)
        $dir = New-Object Windows.Forms.Button
        $dir.Text = 'Zielordner öffnen'; $dir.Size = New-Object Drawing.Size(150, 32); $dir.Location = New-Object Drawing.Point(200, $y); $dir.Tag = $folder
        $dir.Add_Click({ param($sender, $e) try { $p = [string]$sender.Tag; if (-not (Test-Path -LiteralPath $p)) { New-Item -ItemType Directory -Path $p -Force | Out-Null }; Start-Process -FilePath 'explorer.exe' -ArgumentList ('"{0}"' -f $p) } catch {} })
        $dlg.Controls.Add($dir)
    }
    $dlg.ClientSize = New-Object Drawing.Size(560, ($y + 50))
    try { if ($Owner) { [void]$dlg.ShowDialog($Owner) } else { [void]$dlg.ShowDialog() } } finally { $dlg.Dispose() }
}

# Weitere Tools (Kit 2.05, aus dem Python-Kit 2.1): Programme, die einfach in den Tools-Ordner gelegt werden, erkennt das Kit
# beim Start selbst – jede.exe direkt in Tools\ und je Unterordner das Hauptprogramm. Ordner der fest eingebauten Tools werden
# übersprungen. Wählt das Kit im Unterordner das falsche Programm: Textdatei "Start.txt" in den Ordner legen
# (1. Zeile = Dateiname der exe, optional 2. Zeile = Anzeigename).
$script:ExtraToolsBuiltin = @('adwcleaner.exe', 'hwmonitor_1.68', 'eek', 'heavyload-x64', 'crystaldiskinfo9_9_5', 'datenumzug', 'bluescreenview', 'y-cruncher', 'prime95')
$script:ExtraToolsHelper = '(?i)(unins|uninst|setup|install|update|updater|helper|crash|report|vcredist|dotnet|redist|elevat|service|svc|launcher_helper|_x32|x86|32\.exe$)'

function Get-ExtraToolStartFile {
    param([string]$Folder)
    $start = Join-Path $Folder 'Start.txt'
    if (Test-Path -LiteralPath $start -PathType Leaf) {
        $lines = @([IO.File]::ReadAllLines($start, [Text.Encoding]::UTF8))
        return [pscustomobject]@{ Exe = $(if ($lines.Count) { $lines[0].Trim() } else { '' }); Name = $(if ($lines.Count -gt 1) { $lines[1].Trim() } else { '' }) }
    }
    return $null
}

function Get-ExtraToolMainExe {
    # Hauptprogramm eines Unterordners: Start.txt, sonst ohne Hilfsprogramme, x64 bevorzugt, Name ähnlich dem Ordner, größte Datei.
    param([string]$Folder)
    $start = Get-ExtraToolStartFile -Folder $Folder
    if ($start -and $start.Exe -and (Test-Path -LiteralPath (Join-Path $Folder $start.Exe) -PathType Leaf)) { return (Get-Item -LiteralPath (Join-Path $Folder $start.Exe)) }
    $root = $Folder.TrimEnd('\') + '\'
    $exes = @(Get-ChildItem -LiteralPath $Folder -Filter *.exe -File -Recurse -Depth 1 -ErrorAction SilentlyContinue)
    if (-not $exes.Count) { return $null }
    $main = @($exes | Where-Object { $_.Name -notmatch $script:ExtraToolsHelper }); if (-not $main.Count) { $main = $exes }
    $x64 = @($main | Where-Object { $_.Name -match '(?i)(x64|64\.exe$)' })
    if ($x64.Count -and $script:OsArchitecture -ne 'x86') { $main = $x64 }
    $folderKey = ((Split-Path -Leaf $Folder).ToLower() -replace '[^a-z0-9]', '')
    return @($main | Sort-Object @{ Expression = { ($_.FullName.Substring($root.Length) -split '\\').Count } },
        @{ Expression = { $k = ($_.BaseName.ToLower() -replace '[^a-z0-9]', ''); if ($k.Length -ge 4) { $k = $k.Substring(0, 4) }; if ($k -and $folderKey.Contains($k)) { 0 } else { 1 } } },
        @{ Expression = { $_.Length }; Descending = $true })[0]
}

function Get-ExtraTools {
    # Liste der weiteren Tools: Objekte Name, Exe (voller Pfad).
    param([string]$KitDir = $PSScriptRoot)
    $toolsDir = Join-Path $KitDir 'Tools'
    if (-not (Test-Path -LiteralPath $toolsDir -PathType Container)) { return @() }
    $found = @()
    foreach ($entry in @(Get-ChildItem -LiteralPath $toolsDir -ErrorAction SilentlyContinue | Sort-Object Name)) {
        if ($script:ExtraToolsBuiltin -contains $entry.Name.ToLower() -or $entry.Name -match '^[._]') { continue }
        try {
            if (-not $entry.PSIsContainer -and $entry.Extension -ieq '.exe') {
                $info = $entry.VersionInfo
                $name = if ($info.ProductName -and $info.ProductName.Trim()) { $info.ProductName.Trim() } elseif ($info.FileDescription -and $info.FileDescription.Trim()) { $info.FileDescription.Trim() } else { $entry.BaseName }
                $found += [pscustomobject]@{ Name = $name; Exe = $entry.FullName }
            } elseif ($entry.PSIsContainer) {
                $exe = Get-ExtraToolMainExe -Folder $entry.FullName
                if ($exe) {
                    $start = Get-ExtraToolStartFile -Folder $entry.FullName
                    $found += [pscustomobject]@{ Name = $(if ($start -and $start.Name) { $start.Name } else { $entry.Name }); Exe = $exe.FullName }
                }
            }
        } catch {}
    }
    return $found
}

function Show-ExtraToolsDialog {
    # Liste der weiteren Tools: anklicken und starten (Doppelklick oder "Starten"). Rückgabe: gestartetes Tool oder $null.
    param($Owner)
    $tools = @(Get-ExtraTools)
    $dlg = New-Object Windows.Forms.Form
    $dlg.Text = 'Weitere Tools'; $dlg.FormBorderStyle = 'FixedDialog'; $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false; $dlg.ShowInTaskbar = $false
    $dlg.StartPosition = if ($Owner) { 'CenterParent' } else { 'CenterScreen' }
    $dlg.Font = New-Object Drawing.Font('Segoe UI', 9.5); $dlg.BackColor = [Drawing.Color]::FromArgb(230, 238, 247); $dlg.AutoScaleMode = 'Dpi'
    $dlg.ClientSize = New-Object Drawing.Size(720, 440)
    $head = New-Object Windows.Forms.Label
    $head.Text = "Weitere Tools`r`nProgramme, die zusätzlich im Tools-Ordner liegen"; $head.Font = New-Object Drawing.Font('Segoe UI Semibold', 11)
    $head.BackColor = [Drawing.Color]::FromArgb(31, 116, 218); $head.ForeColor = [Drawing.Color]::White; $head.Padding = New-Object Windows.Forms.Padding(14, 8, 14, 8)
    $head.Location = New-Object Drawing.Point(0, 0); $head.Size = New-Object Drawing.Size(720, 58); $dlg.Controls.Add($head)
    $y = 70
    $list = New-Object Windows.Forms.ListView
    $list.View = 'Details'; $list.FullRowSelect = $true; $list.MultiSelect = $false; $list.HideSelection = $false
    [void]$list.Columns.Add('Programm', 260); [void]$list.Columns.Add('Datei', 420)
    foreach ($t in $tools) { $it = New-Object Windows.Forms.ListViewItem($t.Name); [void]$it.SubItems.Add($t.Exe.Substring($PSScriptRoot.TrimEnd('\').Length + 1)); $it.Tag = $t; [void]$list.Items.Add($it) }
    if ($tools.Count) { $list.Location = New-Object Drawing.Point(18, $y); $list.Size = New-Object Drawing.Size(684, 250); $dlg.Controls.Add($list); $list.Items[0].Selected = $true; $y += 260 }
    $hint = New-Object Windows.Forms.Label
    $hint.Text = if ($tools.Count) { 'Neues Programm: die exe oder seinen ganzen Ordner in den Tools-Ordner legen – beim nächsten Öffnen dieser Liste ist es da. Startet im Ordner das falsche Programm: Datei „Start.txt“ in den Ordner legen (1. Zeile = Name der exe, 2. Zeile = Anzeigename).' } else { 'Noch keine weiteren Tools. Neues Programm: die exe oder seinen ganzen Ordner in den Tools-Ordner legen.' }
    $hint.ForeColor = [Drawing.Color]::FromArgb(91, 112, 137); $hint.AutoSize = $true; $hint.MaximumSize = New-Object Drawing.Size(684, 0); $hint.Location = New-Object Drawing.Point(18, $y)
    $dlg.Controls.Add($hint); $y += $hint.PreferredHeight + 14
    $script:ExtraToolStarted = $null
    $startSelected = {
        if (-not $list.SelectedItems.Count) { return }
        $t = $list.SelectedItems[0].Tag
        try { Start-Process -FilePath $t.Exe -WorkingDirectory (Split-Path -Parent $t.Exe) -ErrorAction Stop | Out-Null; $script:ExtraToolStarted = $t; $dlg.DialogResult = 'OK'; $dlg.Close() }
        catch { [Windows.Forms.MessageBox]::Show($dlg, ("Konnte nicht gestartet werden:`r`n{0}" -f $_.Exception.Message), $t.Name, 'OK', 'Error') | Out-Null }
    }
    $folder = New-Object Windows.Forms.Button
    $folder.Text = 'Tools-Ordner öffnen'; $folder.Size = New-Object Drawing.Size(160, 32); $folder.Location = New-Object Drawing.Point(18, $y)
    $folder.Add_Click({ try { $p = Join-Path $PSScriptRoot 'Tools'; if (-not (Test-Path -LiteralPath $p)) { New-Item -ItemType Directory -Path $p -Force | Out-Null }; Start-Process -FilePath 'explorer.exe' -ArgumentList ('"{0}"' -f $p) } catch {} })
    $dlg.Controls.Add($folder)
    $close = New-Object Windows.Forms.Button
    $close.Text = 'Schließen'; $close.Size = New-Object Drawing.Size(110, 32); $close.Location = New-Object Drawing.Point($(if ($tools.Count) { 474 } else { 592 }), $y); $close.DialogResult = 'Cancel'
    $dlg.Controls.Add($close); $dlg.CancelButton = $close
    if ($tools.Count) {
        $go = New-Object Windows.Forms.Button
        $go.Text = 'Starten'; $go.Size = New-Object Drawing.Size(110, 32); $go.Location = New-Object Drawing.Point(592, $y)
        $go.BackColor = [Drawing.Color]::FromArgb(26, 143, 76); $go.ForeColor = [Drawing.Color]::White; $go.FlatStyle = 'Flat'; $go.FlatAppearance.BorderSize = 0
        $go.Add_Click($startSelected); $dlg.Controls.Add($go); $dlg.AcceptButton = $go
        $list.Add_DoubleClick($startSelected)
    }
    $dlg.ClientSize = New-Object Drawing.Size(720, ($y + 50))
    try { if ($Owner) { [void]$dlg.ShowDialog($Owner) } else { [void]$dlg.ShowDialog() } } finally { $dlg.Dispose() }
    return $script:ExtraToolStarted
}

function Show-CpuStressDialog {
    # CPU-Belastungstest MIT Fehlererkennung (y-cruncher, Prime95): erkennt Rechenfehler instabiler bzw. geschädigter CPUs
    # (z. B. Intel 13./14. Gen, Vmin Shift). HeavyLoad erzeugt nur Last und erkennt keine Rechenfehler.
    # y-cruncher läuft automatisch: "stress -TL:<Sekunden>" mit Protokolldatei; ausgewertet werden "Running <Test>: Passed"
    # und "Test Finished" (mit Version 0.8.7 geprüft). Prime95 wird normal gestartet (Torture Test von Hand),
    # danach results.txt geprüft und das Ergebnis beim Techniker abgefragt.
    param($Owner)
    if ($script:CpuStressRun -and $script:CpuStressRun.Process -and -not $script:CpuStressRun.Process.HasExited) {
        [Windows.Forms.MessageBox]::Show($Owner, ('{0} läuft bereits. Bitte zuerst dort beenden.' -f $script:CpuStressRun.Name), 'CPU-Belastungstest', 'OK', 'Information') | Out-Null; return
    }
    $dlg = New-Object Windows.Forms.Form
    $dlg.Text = 'Hardwaretest (CPU/RAM)'; $dlg.FormBorderStyle = 'FixedDialog'; $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false; $dlg.ShowInTaskbar = $false
    $dlg.StartPosition = if ($Owner) { 'CenterParent' } else { 'CenterScreen' }
    $dlg.Font = New-Object Drawing.Font('Segoe UI', 9.5); $dlg.BackColor = [Drawing.Color]::White; $dlg.AutoScaleMode = 'Dpi'
    $y = 18
    $head = New-Object Windows.Forms.Label
    $head.Text = 'Prozessor und Arbeitsspeicher prüfen'; $head.Font = New-Object Drawing.Font('Segoe UI', 12, [Drawing.FontStyle]::Bold); $head.ForeColor = [Drawing.Color]::FromArgb(30, 80, 150)
    $head.AutoSize = $true; $head.Location = New-Object Drawing.Point(20, $y); $dlg.Controls.Add($head); $y += 34
    $cpuText = ''
    try {
        $cpu = Get-IntelRaptorLakeInfo
        if ($cpu.Cpu) { $cpuText = 'Prozessor: ' + $cpu.Cpu + $(if ($cpu.Generation) { ' – ' + $cpu.Generation + ', Mikrocode ' + $cpu.RevisionText } else { '' }) }
        if ($cpu.NeedsUpdate) { $cpuText += ("`r`nACHTUNG: Mikrocode zu alt – zuerst das BIOS aktualisieren (mindestens 0x{0:X}), sonst testet man den alten, fehlerhaften Zustand." -f $cpu.MinRevision) }
    } catch {}
    $text = "Prüft, ob die CPU unter Last falsch rechnet (instabile oder geschädigte CPU, z. B. Intel Core 13./14. Gen). Nachweisen lässt sich eine Schädigung nur so – HeavyLoad erkennt keine Rechenfehler.`r`n`r`n" +
        "• Vorher alle Programme schließen, Notebook ans Netzteil. Temperatur mit HWMonitor beobachten; über ca. 95 °C das Testfenster schließen.`r`n" +
        "• y-cruncher (empfohlen, findet Schäden am schnellsten): läuft automatisch die gewählte Zeit; das Kit wertet das Ergebnis selbst aus.`r`n" +
        "• Prime95 (zusätzlich, Hitze/Volllast): 'Just Stress Testing' -> 'Small FFTs' -> OK; zum Beenden Test -> Stop, dann Prime95 schließen. Danach fragt das Kit das Ergebnis ab.`r`n" +
        "• Arbeitsspeicher: startet die Windows-Speicherdiagnose (PC startet neu und testet vor Windows, ca. 10–20 min). Das Ergebnis wertet die Systemdiagnose aus. Gründlicher: MemTest86 vom USB-Stick.`r`n" +
        "• Das Ergebnis kommt in den Sitzungsbericht."
    if ($cpuText) { $text = $cpuText + "`r`n`r`n" + $text }
    $info = New-Object Windows.Forms.Label
    $info.Text = $text; $info.AutoSize = $true; $info.MaximumSize = New-Object Drawing.Size(600, 0); $info.Location = New-Object Drawing.Point(20, $y)
    $dlg.Controls.Add($info); $y += $info.PreferredHeight + 12
    $durLabel = New-Object Windows.Forms.Label; $durLabel.Text = 'Dauer y-cruncher:'; $durLabel.AutoSize = $true; $durLabel.Location = New-Object Drawing.Point(20, ($y + 4)); $dlg.Controls.Add($durLabel)
    $dur = New-Object Windows.Forms.ComboBox; $dur.DropDownStyle = 'DropDownList'; $dur.Location = New-Object Drawing.Point(150, $y); $dur.Width = 120
    foreach ($m in 15, 30, 45, 60) { [void]$dur.Items.Add(('{0} Minuten' -f $m)) }
    $dur.SelectedIndex = 1; $dlg.Controls.Add($dur)
    $hw = New-Object Windows.Forms.CheckBox
    $hw.Text = 'HWMonitor mitstarten'; $hw.Checked = [bool]$script:ToolPaths['tool_hwmonitor']; $hw.AutoSize = $true; $hw.Location = New-Object Drawing.Point(300, ($y + 2))
    $dlg.Controls.Add($hw); $y += 42
    $yc = New-Object Windows.Forms.Button; $yc.Text = 'y-cruncher starten'; $yc.Size = New-Object Drawing.Size(180, 34); $yc.Location = New-Object Drawing.Point(20, $y); $yc.DialogResult = 'Yes'
    $p95 = New-Object Windows.Forms.Button; $p95.Text = 'Prime95 starten'; $p95.Size = New-Object Drawing.Size(160, 34); $p95.Location = New-Object Drawing.Point(210, $y); $p95.DialogResult = 'No'
    $ram = New-Object Windows.Forms.Button; $ram.Text = 'Arbeitsspeicher testen'; $ram.Size = New-Object Drawing.Size(170, 34); $ram.Location = New-Object Drawing.Point(380, $y); $ram.DialogResult = 'Retry'
    $close = New-Object Windows.Forms.Button; $close.Text = 'Schließen'; $close.Size = New-Object Drawing.Size(80, 34); $close.Location = New-Object Drawing.Point(560, $y); $close.DialogResult = 'Cancel'
    $dlg.Controls.AddRange(@($yc, $p95, $ram, $close)); $dlg.CancelButton = $close; $dlg.AcceptButton = $yc
    $dlg.ClientSize = New-Object Drawing.Size(640, ($y + 54))
    $result = 'Cancel'; $minutes = 30; $startHw = $false
    try {
        $result = if ($Owner) { $dlg.ShowDialog($Owner) } else { $dlg.ShowDialog() }
        $minutes = [int](([string]$dur.SelectedItem) -replace '\D', ''); $startHw = $hw.Checked
    } finally { $dlg.Dispose() }
    if ($result -eq 'Retry') { Start-MemoryDiagnostic -Owner $Owner; return }
    if ($result -eq 'Yes') { $id = 'tool_ycruncher'; $name = 'y-cruncher' } elseif ($result -eq 'No') { $id = 'tool_prime95'; $name = 'Prime95' } else { return }
    if (-not $script:ToolPaths[$id]) { [Windows.Forms.MessageBox]::Show($Owner, ('{0} gibt es nur für 64-Bit-Windows.' -f $name), 'CPU-Belastungstest', 'OK', 'Information') | Out-Null; return }
    $tool = Join-Path $PSScriptRoot $script:ToolPaths[$id]
    if (-not (Test-Path -LiteralPath $tool -PathType Leaf)) { Show-MissingToolDialog -Owner $Owner -Title ('{0} fehlt' -f $name) -ToolPath $tool -Url $script:ToolDownloads[$id]; return }
    $dir = Split-Path -Parent $tool
    if ($startHw -and $script:ToolPaths['tool_hwmonitor']) {
        $hwTool = Join-Path $PSScriptRoot $script:ToolPaths['tool_hwmonitor']
        if (Test-Path -LiteralPath $hwTool -PathType Leaf) { try { Start-Process -FilePath $hwTool -WorkingDirectory (Split-Path -Parent $hwTool) | Out-Null } catch {} }
    }
    $logFile = ''; $resultsFile = Join-Path $dir 'results.txt'; $resultsStart = 0L
    if ($id -eq 'tool_ycruncher') {
        $logDir = if ($script:Visit -and $script:Visit.VisitDir) { $script:Visit.VisitDir } else { $env:TEMP }
        $logFile = Join-Path $logDir ('CPU-Belastungstest_y-cruncher_{0:yyyyMMdd_HHmmss}.txt' -f (Get-Date))
        # pause:-1 = am Ende nicht anhalten, nur bei einem Fehler (Fenster bleibt dann offen, bis der Techniker es schließt)
        $argList = @('skip-warnings', 'pause:-1', ('logfile:"{0}"' -f $logFile), 'stress', ('-TL:{0}' -f ($minutes * 60)))
    } else {
        try { if (Test-Path -LiteralPath $resultsFile) { $resultsStart = (Get-Item -LiteralPath $resultsFile).Length } } catch {}
        $argList = @()
    }
    try {
        $proc = if ($argList.Count) { Start-Process -FilePath $tool -ArgumentList $argList -WorkingDirectory $dir -PassThru -ErrorAction Stop } else { Start-Process -FilePath $tool -WorkingDirectory $dir -PassThru -ErrorAction Stop }
    } catch { [Windows.Forms.MessageBox]::Show($Owner, $_.Exception.Message, ('{0} konnte nicht gestartet werden' -f $name), 'OK', 'Error') | Out-Null; return }
    [void]$proc.Handle   # sonst sind ExitCode/HasExited später nicht zuverlässig
    $script:CpuStressRun = [pscustomobject]@{ Id = $id; Name = $name; Process = $proc; Started = Get-Date; Minutes = $minutes; Log = $logFile; Results = $resultsFile; ResultsStart = $resultsStart; Owner = $Owner; Timer = $null }
    $timer = New-Object Windows.Forms.Timer; $timer.Interval = 2000
    $timer.Add_Tick({
        $run = $script:CpuStressRun
        if (-not $run -or -not $run.Process.HasExited) { return }
        $run.Timer.Stop(); $run.Timer.Dispose()
        Complete-CpuStressRun $run
    })
    $script:CpuStressRun.Timer = $timer; $timer.Start()
}

function Start-MemoryDiagnostic {
    # Windows-Speicherdiagnose (mdsched.exe): testet den Arbeitsspeicher beim nächsten Neustart vor Windows.
    # Ergebnis steht danach im Ereignisprotokoll (MemoryDiagnostics-Results) und wird von der Systemdiagnose ausgewertet.
    param($Owner)
    $exe = Get-WindowsToolPath 'mdsched.exe'
    if (-not (Test-Path -LiteralPath $exe -PathType Leaf)) { [Windows.Forms.MessageBox]::Show($Owner, 'Die Windows-Speicherdiagnose (mdsched.exe) ist auf diesem PC nicht vorhanden. Alternative: MemTest86 vom USB-Stick starten.', 'Arbeitsspeicher testen', 'OK', 'Information') | Out-Null; return }
    $q = "Die Windows-Speicherdiagnose testet den Arbeitsspeicher beim nächsten Neustart (vor Windows, ca. 10–20 Minuten, länger bei viel RAM). Im nächsten Fenster 'Jetzt neu starten' oder 'Beim nächsten Start' wählen.`r`n`r`nVorher alles speichern. Das Kit nach dem Neustart wieder öffnen und die Systemdiagnose ausführen – sie zeigt das Ergebnis.`r`n`r`nWeiter?"
    if ([Windows.Forms.MessageBox]::Show($Owner, $q, 'Arbeitsspeicher testen', 'YesNo', 'Question') -ne 'Yes') { return }
    try { Start-Process -FilePath $exe -ErrorAction Stop | Out-Null }
    catch { [Windows.Forms.MessageBox]::Show($Owner, $_.Exception.Message, 'Speicherdiagnose konnte nicht gestartet werden', 'OK', 'Error') | Out-Null; return }
    $record = Register-SessionTask -Task 'Arbeitsspeichertest (Windows-Speicherdiagnose)' -Status 'Gestartet – der Test läuft beim nächsten Neustart; Ergebnis zeigt danach die Systemdiagnose.' -LogPath '' -ExitCode 0
    $record.StartedAt = Get-Date; $record.FinishedAt = Get-Date
}

function Get-MemoryDiagnosticResult {
    # Letztes Ergebnis der Windows-Speicherdiagnose (Ereignisse von MemoryDiagnostics-Results, sprachunabhängig über die Ereignisnummer).
    param([int]$Days = 60)
    try { $ev = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-MemoryDiagnostics-Results'; StartTime = (Get-Date).AddDays(-$Days) } -MaxEvents 20 -ErrorAction Stop) } catch { return $null }
    if (-not $ev.Count) { return $null }
    $last = $ev | Sort-Object TimeCreated -Descending | Select-Object -First 1
    $msg = ([string]$last.Message -replace '\s+', ' ').Trim()
    $state = Get-MemoryDiagnosticState -Id $last.Id -Message $msg
    return [pscustomobject]@{ Time = $last.TimeCreated; Ok = $state.Ok; Failed = $state.Failed; Message = $msg }
}

function Get-YCruncherStressResult {
    # Wertet das Protokoll von "y-cruncher stress" aus: Tests, bestandene Tests, Fehlerzeilen, regulär beendet.
    param([string]$Path)
    $r = [pscustomobject]@{ Exists = $false; Tests = 0; Passed = 0; Errors = @(); Finished = $false; Iterations = 0 }
    if (-not $Path -or -not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $r }
    $r.Exists = $true
    $lines = @()
    try {
        $fs = [IO.FileStream]::new($Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]'ReadWrite,Delete')
        try { $lines = (New-Object IO.StreamReader($fs, [Text.Encoding]::UTF8)).ReadToEnd() -split "`r?`n" } finally { $fs.Dispose() }
    } catch { return $r }
    $errors = New-Object 'System.Collections.Generic.List[string]'
    foreach ($l in $lines) {
        if ($l -match '^\s*Iteration:\s*\d+') { $r.Iterations++ }
        elseif ($l -match '^\s*Running\s+(\S+):\s*(.*)$') { $r.Tests++; if ($Matches[2] -match '^Passed') { $r.Passed++ } else { [void]$errors.Add($l.Trim()) } }
        elseif ($l -match '(?i)\b(error|errors|failed|failure|mismatch|exception|incorrect)\b' -and $l -notmatch '(?i)Stop on Error|pause on errors') { [void]$errors.Add($l.Trim()) }
        if ($l -match '(?i)Test Finished') { $r.Finished = $true }
    }
    $r.Errors = @($errors | Select-Object -First 5)
    return $r
}

function Complete-CpuStressRun {
    # Ergebnis eines beendeten CPU-Belastungstests auswerten bzw. abfragen und in die Sitzung eintragen.
    param($Run)
    $script:CpuStressRun = $null
    $minutes = [int][Math]::Round(((Get-Date) - $Run.Started).TotalMinutes)
    $errorFound = $null; $detail = ''
    if ($Run.Id -eq 'tool_ycruncher') {
        $yc = Get-YCruncherStressResult -Path $Run.Log
        if (-not $yc.Exists -or -not $yc.Tests) { $detail = 'kein auswertbares Protokoll' }
        elseif ($yc.Errors.Count) { $errorFound = $true; $detail = ('{0} von {1} Testläufen fehlerhaft: {2}' -f ($yc.Tests - $yc.Passed), $yc.Tests, ($yc.Errors -join ' | ')) }
        elseif ($yc.Finished) { $errorFound = $false; $detail = ('{0} Testläufe in {1} Durchgängen bestanden' -f $yc.Passed, $yc.Iterations) }
        else { $detail = ('vorzeitig beendet nach {0} bestandenen Testläufen' -f $yc.Passed) }
        if ($null -eq $errorFound) {
            # Vorzeitig geschlossen: Absturz/Einfrieren der CPU oder vom Techniker abgebrochen? -> nachfragen
            $q = "y-cruncher wurde nach {0} Minuten vorzeitig beendet ({1}).`r`n`r`nIst das Testfenster abgestürzt bzw. hat der PC sich aufgehängt (= Fehler)?`r`n`r`nJa = Absturz/Fehler   Nein = von Hand abgebrochen" -f $minutes, $detail
            $a = [Windows.Forms.MessageBox]::Show($Run.Owner, $q, 'CPU-Belastungstest – Ergebnis', 'YesNo', 'Question', 'Button2')
            if ($a -eq 'Yes') { $errorFound = $true; $detail += '; laut Techniker Absturz' } else { $errorFound = $false; $detail += '; von Hand abgebrochen' }
        }
    } else {
        $found = @()
        if (Test-Path -LiteralPath $Run.Results) {
            try {
                $fs = [IO.FileStream]::new($Run.Results, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]'ReadWrite,Delete')
                try { [void]$fs.Seek([Math]::Min([int64]$Run.ResultsStart, $fs.Length), 'Begin'); $new = (New-Object IO.StreamReader($fs)).ReadToEnd() } finally { $fs.Dispose() }
                $found = @(($new -split "`r?`n") | Where-Object { $_ -match '(?i)fatal error|round ?off|hardware failure|possible hardware|torture test.*(error|fail)|expected .* got|SUM\(INPUTS\) != SUM\(OUTPUTS\)' } | Select-Object -First 3)
            } catch {}
        }
        $q = "Prime95 wurde nach {0} Minuten beendet.`r`n`r`n" -f $minutes
        if ($found.Count) { $q += "In results.txt stehen Fehler:`r`n" + ($found -join "`r`n") + "`r`n`r`n" }
        $q += "Hat der Test Fehler ('FATAL ERROR', 'ROUND OFF', 'Hardware failure'), einen gestoppten Worker oder einen Absturz gezeigt?`r`n`r`nJa = Fehler   Nein = ohne Fehler   Abbrechen = nicht eintragen"
        $a = [Windows.Forms.MessageBox]::Show($Run.Owner, $q, 'CPU-Belastungstest – Ergebnis', 'YesNoCancel', 'Question', $(if ($found.Count) { 'Button1' } else { 'Button2' }))
        if ($a -eq 'Cancel') { return }
        $errorFound = ($a -eq 'Yes'); $detail = $(if ($found.Count) { 'results.txt: ' + ($found -join ' | ') } else { '' })
    }
    $status = if ($errorFound) { 'FEHLER: Rechenfehler bzw. Absturz im Belastungstest ({0} min{1}) – CPU instabil bzw. geschädigt: BIOS-Stand, Temperatur und Arbeitsspeicher prüfen, sonst Garantie.' -f $minutes, $(if ($detail) { '; ' + $detail } else { '' }) }
              elseif ($minutes -lt 20) { 'Ohne Fehler, aber nur {0} min{1} – für eine sichere Aussage 30–60 min testen.' -f $minutes, $(if ($detail) { ' (' + $detail + ')' } else { '' }) }
              else { 'Erfolgreich: {0} min ohne Rechenfehler{1}.' -f $minutes, $(if ($detail) { ' (' + $detail + ')' } else { '' }) }
    $record = Register-SessionTask -Task ('CPU-Belastungstest ({0})' -f $Run.Name) -Status $status -LogPath '' -ExitCode $(if ($errorFound) { 2 } else { 0 })
    $record.StartedAt = $Run.Started; $record.FinishedAt = Get-Date
    $icon = if ($errorFound) { 'Warning' } else { 'Information' }
    [Windows.Forms.MessageBox]::Show($Run.Owner, $status, ('CPU-Belastungstest ({0})' -f $Run.Name), 'OK', $icon) | Out-Null
}

function Write-TaskLog {
    param([Parameter(Mandatory=$true)][AllowEmptyString()][string]$Text)
    $line = '[{0}] {1}' -f (Get-Date -Format 'HH:mm:ss'), $Text
    if (-not $script:LogPath) { return }
    # Das GUI liest das Protokoll parallel; bei kurzzeitig gesperrter Datei (z. B. Virenscanner) erneut versuchen.
    for ($attempt = 1; $attempt -le 5; $attempt++) {
        try { [IO.File]::AppendAllText($script:LogPath, $line + [Environment]::NewLine, $script:Utf8NoBom); return }
        catch [IO.IOException] { Start-Sleep -Milliseconds 50 }
    }
}

function Add-TaskIssue {
    # Merkt eine Warnung; die Aufgabe endet dann mit Code 2 ("Abgeschlossen mit Warnungen").
    param([Parameter(Mandatory=$true)][string]$Text)
    [void]$script:TaskIssues.Add($Text)
    Write-TaskLog "WARNUNG: $Text"
}

function ConvertTo-ProcessArgument {
    param([AllowEmptyString()][string]$Value)
    if ($null -eq $Value) { $Value = '' }
    if ($Value.Length -gt 0 -and $Value -notmatch '[\s"]') { return $Value }

    $builder = [Text.StringBuilder]::new()
    [void]$builder.Append('"')
    $slashes = 0
    foreach ($character in $Value.ToCharArray()) {
        if ($character -eq '\') { $slashes++; continue }
        if ($character -eq '"') {
            if ($slashes -gt 0) { [void]$builder.Append(('\' * (2 * $slashes))) }
            [void]$builder.Append('\"')
        } else {
            if ($slashes -gt 0) { [void]$builder.Append(('\' * $slashes)) }
            [void]$builder.Append($character)
        }
        $slashes = 0
    }
    if ($slashes -gt 0) { [void]$builder.Append(('\' * (2 * $slashes))) }
    [void]$builder.Append('"')
    return $builder.ToString()
}

function Join-ProcessArguments {
    param([string[]]$Arguments)
    return (($Arguments | ForEach-Object { ConvertTo-ProcessArgument ([string]$_) }) -join ' ')
}

function Get-OemEncoding {
    # Konsolenprogramme (DISM, CHKDSK, Robocopy, manage-bde) schreiben umgeleitet in der OEM-Codepage (z. B. 850).
    if ($script:OemEncoding) { return $script:OemEncoding }
    try {
        $codePage = [int](Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\Nls\CodePage' -ErrorAction Stop).OEMCP
        $script:OemEncoding = [Text.Encoding]::GetEncoding($codePage)
    } catch { $script:OemEncoding = [Text.Encoding]::GetEncoding(850) }
    return $script:OemEncoding
}

function Get-ServicingBusyText {
    # Beschreibt, ob Windows gerade mit Update-/Komponentenwartung beschäftigt ist. Dann warten DISM, SFC und die Update-Liste
    # (Win32_QuickFixEngineering) auf die Wartungssperre – Update-Liste 7 min, SFC /verifyonly 24 min ohne Ausgabe.
    $parts = @()
    try {
        $ti = @(Get-Process -Name TiWorker -ErrorAction SilentlyContinue)
        if ($ti.Count) {
            $cpu = 0; foreach ($p in $ti) { try { $cpu += $p.CPU } catch {} }
            $since = $null; foreach ($p in $ti) { try { if (-not $since -or $p.StartTime -lt $since) { $since = $p.StartTime } } catch {} }
            $parts += ('Windows-Modulinstaller (TiWorker) arbeitet{0}, CPU-Zeit {1:N0} s' -f $(if ($since) { ' seit ' + $since.ToString('HH:mm') } else { '' }), $cpu)
        }
    } catch {}
    if (Test-Path -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') { $parts += 'Neustart für Updates ausstehend' }
    if (Test-Path -LiteralPath (Join-Path $env:WINDIR 'WinSxS\pending.xml')) { $parts += 'ausstehende Wartungsvorgänge (pending.xml)' }
    return ($parts -join '; ')
}

function Invoke-NativeCommand {
    param(
        [Parameter(Mandatory=$true)][string]$FilePath,
        [Parameter(Mandatory=$true)][string[]]$Arguments,
        [string]$Name = $FilePath,
        # Oem: DISM, Robocopy, manage-bde | Ansi: CHKDSK (schreibt umgeleitet in der ANSI-Codepage) | Unicode: SFC
        [ValidateSet('Oem','Ansi','Unicode')][string]$OutputEncoding = 'Oem',
        [int[]]$SuccessCodes = @(0),
        [scriptblock]$OnLine,
        [switch]$NoIssue,
        # Ohne neue Ausgabe: alle n Minuten Hinweis ins Protokoll (mit Windows-Wartungszustand); MaxSilentMinutes > 0 beendet das
        # Programm danach (nur für reine Prüfungen wie SFC /verifyonly). Rückgabe dann -2.
        [int]$SilenceHintMinutes = 3,
        [int]$MaxSilentMinutes = 0,
        # OnTick: etwa jede Sekunde, solange das Programm läuft; SilenceText: eigener Hinweis bei langer Stille (Minuten -> Text)
        [scriptblock]$OnTick,
        [scriptblock]$SilenceText
    )

    if (-not (Test-Path -LiteralPath $FilePath -PathType Leaf)) {
        Add-TaskIssue "Befehl nicht gefunden: $FilePath"
        return 1
    }

    # Fremdsprachiges Windows: DISM englisch ausgeben lassen (ausgewertet wird nur deutsch/englisch)
    if ((Split-Path -Leaf $FilePath) -ieq 'Dism.exe' -and [Globalization.CultureInfo]::CurrentUICulture.TwoLetterISOLanguageName -notin 'de','en') { $Arguments = @('/English') + $Arguments }
    Write-TaskLog ("Starte: {0} {1}" -f $Name, ($Arguments -join ' '))
    $encoding = switch ($OutputEncoding) { 'Unicode' { [Text.Encoding]::Unicode } 'Ansi' { [Text.Encoding]::Default } default { Get-OemEncoding } }
    $startInfo = [Diagnostics.ProcessStartInfo]::new()
    $startInfo.FileName = $FilePath
    $startInfo.Arguments = Join-ProcessArguments $Arguments
    $startInfo.UseShellExecute = $false
    $startInfo.CreateNoWindow = $true
    $startInfo.RedirectStandardOutput = $true
    $startInfo.RedirectStandardError = $true
    $startInfo.StandardOutputEncoding = $encoding
    $startInfo.StandardErrorEncoding = $encoding

    $process = [Diagnostics.Process]::new()
    $process.StartInfo = $startInfo
    try {
        [void]$process.Start()
        $stderrTask = $process.StandardError.ReadToEndAsync()
        # Ausgabe zeilenweise und sofort protokollieren, damit das Fortschrittsfenster live mitläuft.
        # Fortschrittszeilen (DISM-Balken, "Überprüfung 45 % abgeschlossen" …) nur in 10-%-Schritten, bei Stillstand
        # höchstens alle 2 Minuten (RestoreHealth stand 10 min bei 63 % -> 60 gleiche Zeilen).
        $lastProgress = [datetime]::MinValue; $lastBucket = -1; $lastPercent = ''
        $oemEncoding = Get-OemEncoding
        $silenceStart = Get-Date; $nextHint = $SilenceHintMinutes; $silentAbort = $false
        $readTask = $process.StandardOutput.ReadLineAsync()
        $nextTick = [datetime]::MinValue
        while ($true) {
            if ($OnTick -and (Get-Date) -ge $nextTick) { & $OnTick $process; $nextTick = (Get-Date).AddSeconds(1) }
            if (-not $readTask.Wait($(if ($OnTick) { 1000 } else { 15000 }))) {
                $silent = ((Get-Date) - $silenceStart).TotalMinutes
                if ($SilenceHintMinutes -gt 0 -and $silent -ge $nextHint) {
                    $busy = Get-ServicingBusyText
                    if ($SilenceText) { Write-TaskLog ((& $SilenceText ([int][Math]::Floor($silent))) + $(if ($busy) { ' Windows arbeitet nebenbei an Updates, das bremst (' + $busy + ').' } else { '' })) }
                    else { Write-TaskLog ("{0} läuft seit {1:N0} Minuten ohne neue Ausgabe{2}" -f $Name, [Math]::Floor($silent), $(if ($busy) { ' – Windows ist beschäftigt: ' + $busy } else { ' – bitte warten' })) }
                    $nextHint += $SilenceHintMinutes
                }
                if ($MaxSilentMinutes -gt 0 -and $silent -ge $MaxSilentMinutes) {
                    $silentAbort = $true
                    try { $process.Kill() } catch {}
                    break
                }
                continue
            }
            $line = $readTask.Result
            if ($null -eq $line) { break }
            $silenceStart = Get-Date; $nextHint = $SilenceHintMinutes
            $readTask = $process.StandardOutput.ReadLineAsync()
            $text = ($line -replace "`0", '').Trim()
            if ([string]::IsNullOrWhiteSpace($text)) { continue }
            # Manche Windows-Versionen geben CHKDSK im laufenden Windows in der ANSI- statt der OEM-Codepage aus
            # (beides in der Praxis gesehen; falsch gelesen z. B. "Datensõtze", "³berpr³ft"). Diese Zeichen kommen in
            # echtem deutschem OEM-Text nicht vor -> Zeile als ANSI neu dekodieren.
            if ($OutputEncoding -eq 'Oem' -and $text -match '[õ³▀▄÷]') { try { $text = [Text.Encoding]::Default.GetString($oemEncoding.GetBytes($text)) } catch {} }
            if ($text -match '\d\s?%' -and $text.Length -lt 160) {
                $percentText = ''; $bucket = -1
                $percentMatches = [regex]::Matches($text, '(\d{1,3})(?:[.,]\d+)?\s?%')
                if ($percentMatches.Count) { $percentText = $percentMatches[$percentMatches.Count - 1].Value; $bucket = [int][Math]::Floor([int]$percentMatches[$percentMatches.Count - 1].Groups[1].Value / 10) }
                $age = ((Get-Date) - $lastProgress).TotalSeconds
                if ($bucket -ne $lastBucket -or ($age -ge 120 -and $percentText -ne $lastPercent)) {
                    Write-TaskLog ('Fortschritt: {0}' -f ($text -replace '[\[\]=]+', ' ' -replace '\s{2,}', ' ').Trim())
                    $lastProgress = Get-Date; $lastBucket = $bucket; $lastPercent = $percentText
                }
                continue
            }
            if ($OnLine) { & $OnLine $text }
            Write-TaskLog $text
        }
        $process.WaitForExit()
        if ($silentAbort) {
            $busy = Get-ServicingBusyText
            Write-TaskLog ("WARNUNG: {0} nach {1} Minuten ohne Ausgabe abgebrochen{2}." -f $Name, $MaxSilentMinutes, $(if ($busy) { ' – Windows war mit Updates beschäftigt (' + $busy + ')' } else { '' }))
            return -2
        }
        $stderr = $stderrTask.GetAwaiter().GetResult()
        foreach ($errorLine in ($stderr -split "`r?`n")) {
            $errorText = ($errorLine -replace "`0", '').Trim()
            if ($errorText) { Write-TaskLog "STDERR: $errorText" }
        }
        $exitCode = [int]$process.ExitCode
        Write-TaskLog ("{0} beendet mit Code {1}." -f $Name, $exitCode)
        if (-not $NoIssue -and $exitCode -notin $SuccessCodes) { Add-TaskIssue ("{0} meldete Rückgabecode {1}." -f $Name, $exitCode) }
        return $exitCode
    } catch {
        Add-TaskIssue ("{0} konnte nicht ausgeführt werden: {1}" -f $Name, $_.Exception.Message)
        return 1
    } finally {
        $process.Dispose()
    }
}

# Wertet DISM-Meldungen aus: ein beschädigter Komponentenspeicher oder eine fehlende Reparaturquelle wird als Warnung gemeldet.
$script:DismFindingCheck = {
    param($text)
    if ($text -match '(?i)(component store is repairable|Komponentenspeicher kann repariert werden)') {
        Add-TaskIssue 'DISM: Der Komponentenspeicher ist beschädigt, aber reparierbar – "Windows reparieren" ausführen.'
    } elseif ($text -match '(?i)(component store cannot be repaired|Komponentenspeicher kann nicht repariert werden)') {
        Add-TaskIssue 'DISM: Der Komponentenspeicher kann nicht repariert werden – eine Reparaturinstallation (Inplace-Upgrade) ist nötig.'
    } elseif ($text -match '(?i)0x800f081f|0x800f0906|0x800f0915|0x800f0950') {
        Add-TaskIssue ('DISM fand keine Reparaturquelle ({0}): Internetverbindung und Windows Update prüfen oder ein Installationsmedium derselben Windows-Version als Quelle verwenden. Bei Insider-Builds stellt Windows Update oft keine Quelle bereit.' -f $Matches[0])
    }
}

# ---- Auswertung unabhängig von der Windows-Sprache (SrtTrail-Funktionen gleich wie im WinLiveStick)
function ConvertTo-SrtDate {
    # Zeitpunkt (GMT) in beliebiger Schreibweise -> lokale Zeit oder $null. Bei Schrägstrich entscheidet die Windows-Sprache über Tag/Monat.
    param([string]$Text,[string]$Language)
    $m=[regex]::Match($Text,'(\d{1,4})\s*([./\-])\s*(\d{1,2})\s*[./\-]\s*(\d{1,4})\D+?(\d{1,2})[:.](\d{2})(?:[:.](\d{2}))?')
    if(-not $m.Success){return $null}
    $a=[int]$m.Groups[1].Value;$b=[int]$m.Groups[3].Value;$c=[int]$m.Groups[4].Value;$hour=[int]$m.Groups[5].Value;$sec=0;if($m.Groups[7].Success){$sec=[int]$m.Groups[7].Value}
    $pm=$Text -match '(?i)\bp\.?\s?m\b|下午|午後|오후';$am=$Text -match '(?i)\ba\.?\s?m\b|上午|午前|오전'
    if($pm -and $hour -lt 12){$hour+=12}elseif($am -and $hour -eq 12){$hour=0}
    if($a -gt 31){$y=$a;$mo=$b;$d=$c}
    else{
        $monthFirst=$false
        if($a -gt 12){$monthFirst=$false}elseif($b -gt 12){$monthFirst=$true}
        elseif($m.Groups[2].Value -eq '/'){
            $monthFirst=$true
            if($Language){try{$monthFirst=([Globalization.CultureInfo]::GetCultureInfo($Language).DateTimeFormat.ShortDatePattern -match '^\W*M')}catch{}}
        }
        $y=$c;if($monthFirst){$mo=$a;$d=$b}else{$d=$a;$mo=$b}
    }
    if($y -lt 100){$y+=2000}
    try{return [datetime]::new($y,$mo,$d,$hour,[int]$m.Groups[6].Value,$sec,[DateTimeKind]::Utc).ToLocalTime()}catch{return $null}
}

function ConvertFrom-SrtTrail {
    # Wertet SrtTrail.txt über den Aufbau aus, nicht über die (übersetzten) Beschriftungen:
    # Kopf = "<Text>: <Zeitpunkt>" und "<Text>: <Anzahl>"; Ursache = Abschnitt nach einer Strichlinie ohne Fehlercode/Dauer.
    param([string[]]$Lines,[string]$Language)
    $clean=@($Lines | ForEach-Object {([string]$_) -replace '[\u200E\u200F\u202A-\u202E\uFEFF]',''})
    $lastBoot='';$attempts='';$causes=New-Object 'System.Collections.Generic.List[string]'
    foreach($l in $clean){
        if($l -match '\\Device\\'){break}
        if(-not $lastBoot -and $l -match '^[^:：]+[:：]\s*(.*\d{1,4}\s*[./\-]\s*\d{1,2}\s*[./\-]\s*\d{1,4}\D.*)$'){$lastBoot=$Matches[1].Trim()}
        elseif(-not $attempts -and $l -match '^[^:：]+[:：]\s*(\d+)\s*$'){$attempts=$Matches[1]}
    }
    for($i=1;$i -lt $clean.Count;$i++){
        if($clean[$i] -notmatch '^\s*-{5,}\s*$' -or -not $clean[$i-1].Trim()){continue}
        $body=@();for($j=$i+1;$j -lt $clean.Count;$j++){$t=$clean[$j].Trim();if(-not $t){if($body.Count){break};continue};if($t -match '^-{5,}$'){$body=@();break};$body+=$t}
        if(-not $body.Count -or $body.Count -gt 3){continue}
        if(@($body | Where-Object {$_ -match '(?i)0x[0-9a-f]+|=\s*\S|\\Device\\|[:：]\s*\d'}).Count){continue}
        if(-not $causes.Contains($body[0])){[void]$causes.Add($body[0])}
    }
    return [pscustomobject]@{LastBoot=$lastBoot;LastBootDate=$(if($lastBoot){ConvertTo-SrtDate -Text $lastBoot -Language $Language}else{$null});Attempts=$attempts;Causes=$causes.ToArray();Recognised=[bool]($lastBoot -or $attempts -or $causes.Count)}
}

function Get-SfcResultFromCbs {
    # Ergebnis eines SFC-Laufs aus CBS.log-Zeilen (immer englisch). $null = keine SFC-Einträge seit $Start.
    param([string[]]$Lines,[datetime]$Start)
    $seen = $false; $failed = @{}; $repaired = @{}; $since = $Start.ToString('yyyy-MM-dd HH:mm:ss',[Globalization.CultureInfo]::InvariantCulture)
    foreach ($line in $Lines) {
        if ($line.Length -lt 19 -or $line.IndexOf('[SR] ',[StringComparison]::Ordinal) -lt 0 -or [string]::CompareOrdinal($line.Substring(0,19),$since) -lt 0) { continue }
        $seen = $true
        $m = [regex]::Match($line,"Cannot repair member file[^']*'([^']+)'")
        if ($m.Success) { $failed[$m.Groups[1].Value] = 1; continue }
        $m = [regex]::Match($line,'\[SR\] Repair(?:ing|ed) file (.+?)(?: from store| by copying|$)')
        if ($m.Success) { $repaired[[regex]::Match($m.Groups[1].Value.Trim().Trim("'"),'[^\\/]+$').Value] = 1 }
    }
    if (-not $seen) { return $null }
    return [pscustomobject]@{ Failed = @($failed.Keys | Sort-Object); Repaired = @($repaired.Keys | Where-Object { -not $failed.ContainsKey($_) } | Sort-Object) }
}

function Get-SfcResultText {
    # Formulierung wie im deutschen Windows - darauf bauen Empfehlungen und Berichte auf.
    param($Result,[switch]$VerifyOnly)
    if ($null -eq $Result) { return 'HINWEIS SFC: Ergebnis in dieser Windows-Sprache nicht auswertbar – Ausgabe oben bzw. CBS.log ansehen.' }
    $names = { param($f) ' ({0}: {1}{2})' -f @($f).Count, (@($f | Select-Object -First 15) -join ', '), $(if (@($f).Count -gt 15) { ' …' } else { '' }) }
    if (@($Result.Failed).Count) { return 'Der Windows-Ressourcenschutz hat ' + $(if ($VerifyOnly) { 'Integritätsverletzungen gefunden' } else { 'beschädigte Dateien gefunden, konnte einige davon nicht reparieren' }) + (& $names $Result.Failed) + ' – laut CBS.log.' }
    if (@($Result.Repaired).Count) { return 'Der Windows-Ressourcenschutz hat beschädigte Dateien gefunden und erfolgreich repariert' + (& $names $Result.Repaired) + ' – laut CBS.log.' }
    return 'Der Windows-Ressourcenschutz hat keine Integritätsverletzungen gefunden – laut CBS.log.'
}

function Invoke-SfcScan {
    param([switch]$VerifyOnly,[int]$MaxSilentMinutes = 0)
    $script:SfcKnownResult = $false; $start = Get-Date
    $check = { param($text) if ($text -match '(?i)Integritätsverletzung|beschädigte Dateien gefunden|integrity violations|found corrupt files|could not (perform|start)|nicht (ausführen|ausgeführt|starten|gestartet)') { $script:SfcKnownResult = $true } }
    $code = Invoke-NativeCommand (Get-WindowsToolPath 'sfc.exe') @($(if ($VerifyOnly) { '/verifyonly' } else { '/scannow' })) $(if ($VerifyOnly) { 'SFC VerifyOnly' } else { 'SFC scannow' }) -OutputEncoding Unicode -MaxSilentMinutes $MaxSilentMinutes -OnLine $check
    if ($code -ne -2 -and -not $script:SfcKnownResult) {
        $cbsDir = Join-Path $env:WINDIR 'Logs\CBS'; $sr = New-Object 'System.Collections.Generic.List[string]'
        foreach ($f in @(Get-ChildItem -LiteralPath $cbsDir -Filter 'CbsPersist_*.log' -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -ge $start } | ForEach-Object { $_.FullName }) + @(Join-Path $cbsDir 'CBS.log')) {
            try {
                $reader = New-Object IO.StreamReader ([IO.FileStream]::new($f,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]'ReadWrite,Delete'))
                try { while ($null -ne ($line = $reader.ReadLine())) { if ($line.IndexOf('[SR] ',[StringComparison]::Ordinal) -ge 0) { [void]$sr.Add($line) } } } finally { $reader.Dispose() }
            } catch {}
        }
        Write-TaskLog (Get-SfcResultText -Result (Get-SfcResultFromCbs -Lines $sr.ToArray() -Start $start) -VerifyOnly:$VerifyOnly)
    }
    return $code
}

function Test-KitKnownLanguage { return ([Globalization.CultureInfo]::CurrentUICulture.TwoLetterISOLanguageName -in 'de','en') }

# ---- Ereignisse: Nummern und Datenfelder statt übersetzter Meldungstexte
function Test-NtfsHealthyEvent {
    # Ntfs 98 "Volume fehlerfrei" für dieses Gerät? Felder: DriveName, DeviceName, CorruptionActionState (0 = fehlerfrei).
    param($Event,[string]$Device)
    $p = @($Event.Properties | ForEach-Object { [string]$_.Value })
    if ($p.Count -ge 3) { return ($p[1] -ieq $Device -and $p[2] -eq '0') }
    $text = [string]$Event.Message
    return ($text -match '(?i)fehlerfrei|is healthy|keine Aktion erforderlich|no action is needed' -and $text -match ([regex]::Escape($Device) + '(?!\d)'))
}

function Get-MemoryDiagnosticState {
    # 1101/1201 = keine Fehler, 1102/1202 = Hardwarefehler; sonst nach dem Text.
    param([int]$Id,[string]$Message)
    if ($Id -in 1101,1201) { return [pscustomobject]@{ Ok = $true; Failed = $false } }
    if ($Id -in 1102,1202) { return [pscustomobject]@{ Ok = $false; Failed = $true } }
    $ok = ($Message -match '(?i)no errors|keine Fehler')
    return [pscustomobject]@{ Ok = $ok; Failed = (-not $ok -and $Message -match '(?i)error|Fehler') }
}

function Get-CrashLabel {
    # Programmname für die Protokollzeile eines Absturzes (Application Error 1000), daraus zählt der Kundenbericht.
    param($Event)
    if ($Event.ProviderName -eq 'Application Error' -and $Event.Id -eq 1000 -and @($Event.Properties).Count -and $Event.Properties[0].Value) { return ('[{0}] ' -f $Event.Properties[0].Value) }
    return ''
}

function Get-CrashedPrograms {
    # Programmabstürze im Protokoll zählen (je Zeile einmal).
    param([string]$LogText)
    $result = @{}
    foreach ($line in ($LogText -split "`r?`n")) {
        $m = [regex]::Match($line,'Application Error ID 1000: \[([^\]\r\n]+)\]|(?:Name der fehlerhaften Anwendung|Fehlerhafter Anwendungsname|Faulting application name): ([^,\r\n]+?\.exe)')
        if ($m.Success) { $n = ($m.Groups[1].Value + $m.Groups[2].Value).Trim(); $result[$n] = 1 + [int]$result[$n] }
    }
    return $result
}

function Test-WinHttpProxySet {
    # Registry-Wert WinHttpSettings: Proxy eingetragen? (Flags ab Byte 8, Bit 1; fehlt der Wert = direkter Zugriff)
    param([byte[]]$Blob)
    return ($null -ne $Blob -and $Blob.Length -ge 16 -and ([BitConverter]::ToUInt32($Blob,8) -band 2) -ne 0 -and [BitConverter]::ToUInt32($Blob,12) -gt 0)
}

function Test-VolumeNeedsRepair {
    # Windows führt das Laufwerk als reparaturbedürftig (Werte von Get-Volume sind nicht übersetzt).
    param([string]$Drive)
    try { $v = Get-Volume -DriveLetter $Drive.Substring(0,1) -ErrorAction Stop; return ("$($v.HealthStatus) $($v.OperationalStatus)" -match '(?i)Unhealthy|Warning|Spot ?Fix|Full ?Repair|At ?Risk') } catch { return $false }
}

function Get-WinReState {
    # reagentc /info: aktiviert? In fremden Sprachen am Speicherort erkennen (nur bei aktivierter WinRE vorhanden). $null = unbekannt.
    param([string[]]$Lines)
    $status = [string](@($Lines | Where-Object { $_ -match '(?i)Windows RE.{0,12}status\s*:' }) | Select-Object -First 1); $all = $Lines -join "`n"
    if ($status -match '(?i)\b(Enabled|Aktiviert)\b') { return $true }
    if ($status -match '(?i)\b(Disabled|Deaktiviert)\b') { return $false }
    if ($all -match '(?i)harddisk\d+\\partition\d+\\') { return $true }
    if ($all.Contains('00000000-0000-0000-0000-000000000000')) { return $false }
    return $null
}

function Get-WindowsToolPath {
    param([Parameter(Mandatory=$true)][string]$Name)
    # Aus einem 32-Bit-Prozess auf 64-Bit-Windows zeigt System32 auf SysWOW64; Sysnative liefert die echten 64-Bit-Programme.
    if ([Environment]::Is64BitOperatingSystem -and -not [Environment]::Is64BitProcess) { return Join-Path $env:WINDIR ("Sysnative\{0}" -f $Name) }
    return Join-Path $env:WINDIR ("System32\{0}" -f $Name)
}

# ---------------------------------------------------------------------------
# Benutzerkontext: Das Kit läuft erhöht. Wurde die UAC-Abfrage mit einem anderen
# (Admin-)Konto bestätigt, zeigen $env:USERPROFILE/APPDATA/TEMP auf dieses Konto
# und nicht auf den angemeldeten Kunden. Deshalb wird der Benutzer an der Konsole
# (Besitzer von explorer.exe in dieser Sitzung) ermittelt.
# ---------------------------------------------------------------------------

function Get-UserContext {
    param([Parameter(Mandatory=$true)][string]$Sid)
    $currentSid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $isCurrent = ($Sid -eq $currentSid)
    $profilePath = $null
    try { $profilePath = [string](Get-ItemProperty -LiteralPath "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList\$Sid" -ErrorAction Stop).ProfileImagePath } catch {}
    if ($profilePath) { $profilePath = [Environment]::ExpandEnvironmentVariables($profilePath).TrimEnd('\') }
    if (-not $profilePath -and $isCurrent) { $profilePath = $env:USERPROFILE }
    if (-not $profilePath) { throw "Profilordner für SID $Sid nicht ermittelbar." }
    $name = $Sid
    try { $name = ([Security.Principal.SecurityIdentifier]::new($Sid)).Translate([Security.Principal.NTAccount]).Value } catch {}

    $oneDrive = @{}
    $environmentKey = "Registry::HKEY_USERS\$Sid\Environment"
    if (Test-Path -LiteralPath $environmentKey) {
        try {
            $environment = Get-ItemProperty -LiteralPath $environmentKey -ErrorAction Stop
            foreach ($variable in 'OneDrive','OneDriveConsumer','OneDriveCommercial') { if ($environment.$variable) { $oneDrive[$variable] = [string]$environment.$variable } }
        } catch {}
    }
    if ($isCurrent) {
        foreach ($variable in 'OneDrive','OneDriveConsumer','OneDriveCommercial') {
            $value = [Environment]::GetEnvironmentVariable($variable)
            if ($value -and -not $oneDrive.ContainsKey($variable)) { $oneDrive[$variable] = $value }
        }
    }
    return [pscustomobject]@{ Sid=$Sid; Name=$name; ProfilePath=$profilePath; IsCurrent=$isCurrent; OneDrive=$oneDrive }
}

function Get-InteractiveUser {
    $sid = $null
    try {
        $sessionId = [Diagnostics.Process]::GetCurrentProcess().SessionId
        foreach ($explorer in @(Get-CimInstance -ClassName Win32_Process -Filter "Name='explorer.exe'" -ErrorAction Stop | Where-Object { $_.SessionId -eq $sessionId })) {
            $owner = Invoke-CimMethod -InputObject $explorer -MethodName GetOwnerSid -ErrorAction Stop
            if ($owner.ReturnValue -eq 0 -and $owner.Sid) { $sid = [string]$owner.Sid; break }
        }
    } catch {}
    if (-not $sid) { $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value }
    try { return Get-UserContext -Sid $sid }
    catch { return Get-UserContext -Sid ([Security.Principal.WindowsIdentity]::GetCurrent().User.Value) }
}

function Get-TaskUser {
    if ($TargetUserSid) { return Get-UserContext -Sid $TargetUserSid }
    return Get-InteractiveUser
}

$script:ShellFolderMap = @(
    [pscustomobject]@{ Name='Desktop';   Value='Desktop';     Default='Desktop' },
    [pscustomobject]@{ Name='Dokumente'; Value='Personal';    Default='Documents' },
    [pscustomobject]@{ Name='Bilder';    Value='My Pictures'; Default='Pictures' },
    [pscustomobject]@{ Name='Musik';     Value='My Music';    Default='Music' },
    [pscustomobject]@{ Name='Videos';    Value='My Video';    Default='Videos' },
    [pscustomobject]@{ Name='Downloads'; Value='{374DE290-123F-4565-9164-39C4925E467B}'; Default='Downloads' }
)

function Read-ShellFolderValues {
    param([Parameter(Mandatory=$true)][string]$HiveName)
    $result = @{}
    $key = [Microsoft.Win32.Registry]::Users.OpenSubKey("$HiveName\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders")
    if (-not $key) { return $result }
    try {
        foreach ($item in $script:ShellFolderMap) {
            $value = [string]$key.GetValue($item.Value, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
            if ($value) { $result[$item.Name] = $value }
        }
        foreach ($valueName in 'AppData','Local AppData') {
            $value = [string]$key.GetValue($valueName, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
            if ($value) { $result[$valueName] = $value }
        }
    } finally { $key.Close() }
    return $result
}

function Get-ProfileShellFolderValues {
    # Angemeldete Profile direkt unter HKEY_USERS lesen, sonst NTUSER.DAT vorübergehend einhängen.
    param([Parameter(Mandatory=$true)][string]$ProfilePath,[string]$Sid)
    $ErrorActionPreference = 'Continue'
    if ($Sid -and (Test-Path -LiteralPath "Registry::HKEY_USERS\$Sid")) {
        try { return Read-ShellFolderValues -HiveName $Sid } catch { Write-TaskLog ("Shell-Ordner von {0} nicht lesbar: {1}" -f $ProfilePath, $_.Exception.Message); return @{} }
    }
    $hivePath = Join-Path $ProfilePath 'NTUSER.DAT'
    if (-not (Test-Path -LiteralPath $hivePath -PathType Leaf)) { return @{} }
    $hive = 'SSK_{0}_{1}' -f $PID, ([guid]::NewGuid().ToString('N').Substring(0,8))
    $reg = Get-WindowsToolPath 'reg.exe'
    $null = & $reg load "HKU\$hive" $hivePath 2>&1
    if ($LASTEXITCODE -ne 0) { Write-TaskLog "Registry des Profils $ProfilePath nicht ladbar (Profil evtl. in Benutzung)."; return @{} }
    try { return Read-ShellFolderValues -HiveName $hive }
    catch { Write-TaskLog ("Shell-Ordner von {0} nicht lesbar: {1}" -f $ProfilePath, $_.Exception.Message); return @{} }
    finally {
        [gc]::Collect(); [gc]::WaitForPendingFinalizers()
        $null = & $reg unload "HKU\$hive" 2>&1
        if ($LASTEXITCODE -ne 0) { Add-TaskIssue "Registry-Hive HKU\$hive konnte nicht entladen werden." }
    }
}

function Resolve-ProfileFolderPath {
    # Wandelt einen Registry-Pfad in einen echten Pfad um. Bei einer eingebundenen Kundenplatte (WindowsRoot)
    # beziehen sich C:\ und %SystemDrive% auf deren Laufwerk.
    param([string]$RawPath,[Parameter(Mandatory=$true)][string]$ProfilePath,[string]$WindowsRoot)
    if ([string]::IsNullOrWhiteSpace($RawPath)) { return $null }
    $path = $RawPath.Trim().Trim('"')
    if ($WindowsRoot) {
        $root = $WindowsRoot.TrimEnd('\')
        if ($path -match '(?i)^C:(\\.*)?$') { $path = $root + $Matches[1] }
        $path = [regex]::Replace($path, '%SystemDrive%', $root.Replace('$','$$'), [Text.RegularExpressions.RegexOptions]::IgnoreCase)
    }
    $path = [regex]::Replace($path, '%USERPROFILE%', $ProfilePath.TrimEnd('\').Replace('$','$$'), [Text.RegularExpressions.RegexOptions]::IgnoreCase)
    if (-not $WindowsRoot) { $path = [Environment]::ExpandEnvironmentVariables($path) }
    return ($path -replace '(?<!^)\\{2,}', '\').TrimEnd('\')
}

function Get-ProfileSidMap {
    $map = @{}
    try {
        foreach ($key in Get-ChildItem -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList' -ErrorAction Stop) {
            $path = [string](Get-ItemProperty -LiteralPath $key.PSPath -ErrorAction SilentlyContinue).ProfileImagePath
            if ($path) { $map[[Environment]::ExpandEnvironmentVariables($path).TrimEnd('\').ToLowerInvariant()] = $key.PSChildName }
        }
    } catch {}
    return $map
}

# ---------------------------------------------------------------------------
# Diagnose und Leistung
# ---------------------------------------------------------------------------

$script:ExternalBusTypes = @('USB','SD','MMC','1394','iSCSI','Fibre Channel','Virtual','File Backed Virtual')

function Get-InternalDiskInfo {
    # Im Gerät verbaute Datenträger – ohne USB-Sticks/-Platten (auch den Service-Stick), Speicherkarten und virtuelle Platten.
    # Grundlage für Berichtskopf und alle Diagnosen. Known = $false: Storage-Anbieter nicht lesbar -> nichts ausfiltern.
    if ($null -ne $script:InternalDiskCache) { return $script:InternalDiskCache }
    $numbers = @(); $letters = @(); $serials = @(); $models = @(); $known = $false
    try {
        foreach ($disk in @(Get-Disk -ErrorAction Stop)) {
            $external = ([string]$disk.BusType -in $script:ExternalBusTypes) -or ([string]$disk.Path -match '(?i)usbstor')
            if ($external -and -not ($disk.IsSystem -or $disk.IsBoot)) { continue }
            $numbers += [int]$disk.Number
            if ($disk.SerialNumber) { $serials += ([string]$disk.SerialNumber -replace '[\s._-]', '').ToUpperInvariant() }
            if ($disk.FriendlyName) { $models += ([string]$disk.FriendlyName).Trim() }
        }
        $known = $true
        foreach ($partition in @(Get-Partition -ErrorAction Stop | Where-Object { $_.DriveLetter -and [int]$_.DiskNumber -in $numbers })) { $letters += ([string]$partition.DriveLetter).ToUpperInvariant() }
    } catch {}
    $script:InternalDiskCache = [pscustomobject]@{ Known = $known; Numbers = $numbers; Letters = @($letters | Select-Object -Unique); Serials = $serials; Models = $models }
    return $script:InternalDiskCache
}

function Test-InternalDriveLetter {
    param([string]$Letter)
    $internal = Get-InternalDiskInfo
    if (-not $internal.Known -or -not $Letter) { return $true }
    return ($Letter.Substring(0, 1).ToUpperInvariant() -in $internal.Letters)
}

# Bekannte SSD-Firmwarefehler (Modellname laut CrystalDiskInfo). Neue Fälle nur hier eintragen; gleiche Tabelle im Python-Kit
# (KNOWN_SSD_FIRMWARE_ISSUES) und im WinLiveStick. Micron: Dell KB 000464492 (Techniker-News 21.12.2026).
$script:KnownSsdFirmwareIssues = @(
    [pscustomobject]@{
        Name       = 'Micron 5100/5200/5300/5400'
        Model      = '(?i)micron.?5[1-4]00|^MTFDD[AV]K\d+T(BY|CB|CC|DC|DD|DN|DS|DT|GA|GB)\b'
        WarnHours  = 60000
        LimitHours = 65535
        Note       = 'Firmwarefehler (Dell KB 000464492, Cisco FN74426): ab 65.535 Betriebsstunden extrem langsam, SMART kann unauffällig bleiben. Aus- und Einschalten hilft nur vorübergehend (ca. 1 Stunde). Mindest-Firmware Dell: 5100 L013, 5200 F006, 5300/5400 noch ohne Lösung (Stand 12/2026); Cisco: 5300 D3MC001, 5400 D4CS003'
    }
)

function Get-SsdFirmwareIssue {
    # Bekannter SSD-Firmwarefehler? -> @{ Level = 'limit'|'warn'|'info'; Text } oder $null (gleiche Texte wie das Python-Kit).
    param([string]$Model, [string]$HoursText, [string]$Firmware)
    $hours = $null; $m = [regex]::Match([string]$HoursText, "\d[\d.,' ]*"); if ($m.Success) { $d = $m.Value -replace '\D', ''; if ($d) { $hours = [int64]$d } }
    $de = [Globalization.CultureInfo]'de-DE'
    foreach ($i in $script:KnownSsdFirmwareIssues) {
        if ($Model.Trim() -notmatch $i.Model) { continue }
        $fw = if ($Firmware) { ', Firmware ' + $Firmware } else { '' }
        if ($null -ne $hours -and $hours -ge ($i.LimitHours - 50)) { return @{ Level = 'limit'; Text = ('SMART: SSD-FIRMWAREFEHLER {0} ({1}{2}): {3} Betriebsstunden – {4}.' -f $Model, $i.Name, $fw, $hours.ToString('N0', $de), $i.Note) } }
        if ($null -ne $hours -and $hours -ge $i.WarnHours) { return @{ Level = 'warn'; Text = ('HINWEIS SMART: {0} ({1}{2}) hat {3} Betriebsstunden – kurz vor der Grenze {4}: {5}.' -f $Model, $i.Name, $fw, $hours.ToString('N0', $de), ([int64]$i.LimitHours).ToString('N0', $de), $i.Note) } }
        return @{ Level = 'info'; Text = ('SMART: {0} gehört zu {1}{2} – bekannter Firmwarefehler ab {3} Betriebsstunden (derzeit {4}).' -f $Model, $i.Name, $fw, ([int64]$i.LimitHours).ToString('N0', $de), $(if ($null -eq $hours) { 'unbekannt' } else { $hours.ToString('N0', $de) })) }
    }
    return $null
}

function Invoke-SmartCheck {
    # SMART-Werte der im Gerät verbauten Datenträger über das mitgelieferte CrystalDiskInfo (/CopyExit erzeugt DiskInfo.txt).
    # USB-Sticks/-Platten (auch der Service-Stick) werden nicht bewertet.
    $exe = Join-Path $PSScriptRoot $script:ToolPaths['tool_crystaldiskinfo']
    if (-not (Test-Path -LiteralPath $exe -PathType Leaf)) { Write-TaskLog "SMART: CrystalDiskInfo nicht gefunden ($exe)."; return }
    $work = Split-Path -Parent $exe
    try {
        $probe = Join-Path $work ('ssk_{0}.tmp' -f [guid]::NewGuid().ToString('N'))
        [IO.File]::WriteAllText($probe, 'x'); Remove-Item -LiteralPath $probe -Force -ErrorAction Stop
    } catch {
        # Schreibgeschützter Speicherort (z. B. CD/ISO): Programmordner in den Temp-Ordner kopieren.
        $copy = Join-Path ([IO.Path]::GetTempPath()) 'SSK_CrystalDiskInfo'
        if (-not (Test-Path -LiteralPath (Join-Path $copy (Split-Path -Leaf $exe)))) { Copy-Item -LiteralPath $work -Destination $copy -Recurse -Force -ErrorAction SilentlyContinue }
        $work = $copy
    }
    $report = Join-Path $work 'DiskInfo.txt'
    Remove-Item -LiteralPath $report -Force -ErrorAction SilentlyContinue
    try {
        $process = Start-Process -FilePath (Join-Path $work (Split-Path -Leaf $exe)) -ArgumentList '/CopyExit' -WorkingDirectory $work -WindowStyle Hidden -PassThru -ErrorAction Stop
        if (-not $process.WaitForExit(180000)) { try { $process.Kill() } catch {}; Write-TaskLog 'SMART: CrystalDiskInfo reagiert nicht (Zeitlimit 3 Minuten).'; return }
    } catch { Write-TaskLog ("SMART: CrystalDiskInfo konnte nicht gestartet werden: {0}" -f $_.Exception.Message); return }
    if (-not (Test-Path -LiteralPath $report -PathType Leaf)) { Write-TaskLog 'SMART: CrystalDiskInfo hat keinen Bericht erzeugt.'; return }
    # Bericht von CrystalDiskInfo zum Termin legen; den Verlauf (Smart\<Modell+Seriennummer>) nicht im Tools-Ordner sammeln.
    $reportLines = @(Get-Content -LiteralPath $report -Encoding UTF8 -ErrorAction SilentlyContinue)
    if ($script:LogPath) { try { Copy-Item -LiteralPath $report -Destination (Join-Path (Split-Path -Parent $script:LogPath) ([IO.Path]::GetFileNameWithoutExtension($script:LogPath) + '_SMART_CrystalDiskInfo.txt')) -Force -ErrorAction Stop; Write-TaskLog 'SMART: Bericht von CrystalDiskInfo im Protokollordner abgelegt.' } catch {} }
    foreach ($leftover in (Join-Path $work 'Smart'), $report) { if (Test-Path -LiteralPath $leftover) { Remove-Item -LiteralPath $leftover -Recurse -Force -ErrorAction SilentlyContinue } }

    $blocks = New-Object 'System.Collections.Generic.List[object]'; $current = $null
    foreach ($line in $reportLines) {
        if ([string]$line -match '^\s*\(\d+\)\s+\S') { $current = @{}; [void]$blocks.Add($current); continue }
        if ($current -and [string]$line -match '^\s*([A-Za-z][A-Za-z \-/]*?)\s*:\s*(.*\S)\s*$') { if (-not $current.ContainsKey($Matches[1])) { $current[$Matches[1]] = $Matches[2] } }
    }
    $disks = @($blocks | Where-Object { $_.ContainsKey('Model') })
    if (-not $disks.Count) { Write-TaskLog 'SMART: keine Datenträger mit SMART-Daten erkannt (z. B. RAID-Controller oder virtuelle Platte).'; return }
    $internal = Get-InternalDiskInfo
    if ($internal.Known) {
        $skipped = 0
        $disks = @($disks | Where-Object {
            $blockLetters = @([regex]::Matches([string]$_['Drive Letter'], '([A-Za-z]):') | ForEach-Object { $_.Groups[1].Value.ToUpperInvariant() })
            $serial = ([string]$_['Serial Number'] -replace '[\s._-]', '').ToUpperInvariant()
            $model = ([string]$_['Model']).Trim()
            $isInternal = (@($blockLetters | Where-Object { $_ -in $internal.Letters }).Count -gt 0) -or
                ($serial -and @($internal.Serials | Where-Object { $_ -and ($_.Contains($serial) -or $serial.Contains($_)) }).Count -gt 0) -or
                (-not $blockLetters.Count -and $model -and @($internal.Models | Where-Object { $_ -eq $model }).Count -gt 0)
            if (-not $isInternal) { $skipped++ }
            $isInternal
        })
        if ($skipped) { Write-TaskLog ("SMART: {0} externe(r) Datenträger (USB-Stick/-Platte, Service-Stick) nicht bewertet." -f $skipped) }
        if (-not $disks.Count) { Write-TaskLog 'SMART: keine im Gerät verbauten Datenträger mit SMART-Daten erkannt.'; return }
    }
    foreach ($disk in $disks) {
        $health = [string]$disk['Health Status']
        Write-TaskLog ("SMART: {0} | Zustand: {1} | Temperatur: {2} | Betriebsstunden: {3} | Laufwerke: {4}" -f $disk['Model'], $health, $disk['Temperature'], $disk['Power On Hours'], $(if ([string]$disk['Drive Letter']) { $disk['Drive Letter'] } else { 'kein Laufwerksbuchstabe' }))
        if ($health -match '(?i)^(bad|schlecht)') { Add-TaskIssue ("SMART: Datenträger {0} ist in SCHLECHTEM Zustand – Daten sichern, Austausch empfohlen." -f $disk['Model']) }
        elseif ($health -match '(?i)^(caution|vorsicht)') { Add-TaskIssue ("SMART: Datenträger {0} meldet VORSICHT – Zustand beobachten, Datensicherung empfohlen." -f $disk['Model']) }
        $fwIssue = Get-SsdFirmwareIssue -Model ([string]$disk['Model']) -HoursText ([string]$disk['Power On Hours']) -Firmware ([string]$disk['Firmware'])
        if ($fwIssue) { if ($fwIssue.Level -eq 'limit') { Add-TaskIssue $fwIssue.Text } else { Write-TaskLog $fwIssue.Text } }
    }
}

function ConvertTo-KitCustomerFinding {
    # Eindeutiger Befund in verständlichen Worten zu einer Empfehlung, sonst '' (nur Eindeutiges für den Kundenbericht).
    param([string]$Text)
    switch -Regex ($Text) {
        'Benutzerprofil beschädigt' { return 'Ein Benutzerprofil ist beschädigt: Windows meldet dieses Konto mit einem leeren, vorübergehenden Profil an. Neue Dateien gehen dabei beim Abmelden verloren.' }
        'Benutzerprofil ließ sich zeitweise nicht laden|^Programmstart: ' { return '' }
        'SSD mit bekanntem Firmwarefehler' { return 'Die SSD hat einen bekannten Firmwarefehler des Herstellers: Nach sehr langer Betriebszeit wird sie extrem langsam, obwohl sie sonst als gesund gemeldet wird.' }
        'Windows 11 ohne aktives TPM' { return 'Windows 11 läuft ohne aktiven Sicherheitschip (TPM). Seit dem Update vom November 2026 macht das laut Microsoft den Computer langsam (hohe Prozessorlast, langsame Anmeldung).' }
        'erreicht bald die Grenze von 65.535 Stunden|Legacy-BIOS-Modus – künftige' { return '' }
        'Netzwerk: Neustart erforderlich' { return '' }
        'Netzwerk: MTU zu groß' { return 'Die Internetverbindung hat große Datenpakete verloren. Deshalb ließen sich viele Webseiten nicht laden (Zeitüberschreitung), während einzelne Seiten wie Google funktionierten.' }
        'Netzwerk: Webseiten laufen in Zeitüberschreitung' { return 'Viele Webseiten ließen sich nicht laden (Zeitüberschreitung), obwohl eine Internetverbindung bestand.' }
        'Netzwerk: Webseiten nicht erreichbar' { return 'Mehrere Webseiten waren nicht erreichbar, weil die Verbindung dorthin nicht aufgebaut werden konnte.' }
        'Netzwerk: Reste eines deinstallierten Virenschutzes' { return 'Reste eines früher installierten Virenschutzprogramms greifen noch in den Internetverkehr ein.' }
        'Netzwerk: Winsock-Katalog beschädigt|Netzwerk: Fremde Winsock' { return 'Ein Programm hat sich in die Netzwerkfunktionen von Windows eingeklinkt (typisch für Werbe- oder alte Schutzprogramme).' }
        'Netzwerk: Proxy eingetragen' { return 'In den Internetoptionen ist ein Umleitungsserver (Proxy) eingetragen; so etwas stammt oft von Werbeprogrammen.' }
        'Netzwerk: hosts-Datei' { return 'In einer Windows-Systemdatei (hosts) sind Umleitungen für Internetadressen eingetragen.' }
        'Netzwerk: Namensauflösung \(DNS\)|Netzwerk: DNS-Server antwortet' { return 'Internetadressen konnten nicht zuverlässig aufgelöst werden (DNS).' }
        'Netzwerk: Keine aktive Netzwerkverbindung' { return 'Der Computer hatte keine funktionierende Netzwerkverbindung.' }
        'Netzwerk: Firewall blockiert ausgehende' { return 'Die Firewall blockiert ausgehende Internetverbindungen.' }
        'Netzwerk: Uhrzeit weicht' { return 'Die Uhrzeit des Computers ist falsch; sichere Webseiten lassen sich dann nicht öffnen.' }
        'Netzwerk: VPN' { return 'Eine VPN- bzw. Tunnelverbindung ist aktiv und leitet den Internetverkehr um.' }
        'Netzwerk: Hardwarefehler am Netzwerkadapter' { return 'Der Netzwerkanschluss des Computers meldet wiederholt Übertragungsfehler auf Hardware-Ebene. Das kann Verbindungsabbrüche und Zeitüberschreitungen beim Laden von Webseiten verursachen.' }
        'Netzwerk: ' { return '' }
        'Windows-Version ohne Sicherheitsupdates' { return 'Die installierte Windows-11-Version erhält keine Sicherheitsupdates mehr.' }
        'Windows-Version: Supportende' { return '' }
        'Windows-Update lässt sich nicht installieren' { return 'Ein Windows-Update lässt sich nicht installieren; der Computer bleibt dadurch auf einem älteren Sicherheitsstand.' }
        'Verdacht auf geschädigte CPU' { return 'Die Abstürze passen zu einem bekannten, vom Hersteller bestätigten Schaden dieser Intel-Prozessorserie. Ob der Prozessor bereits geschädigt ist, klärt ein Belastungstest.' }
        'Arbeitsspeicher defekt' { return 'Der Arbeitsspeicher ist defekt – der Speichertest hat Fehler gefunden.' }
        'Windows 10 ohne Sicherheitsupdates' { return 'Auf dem Computer läuft Windows 10. Es erhält seit Oktober 2025 keine regulären Sicherheitsupdates mehr.' }
        'Akku stark verschlissen|Akku verschlissen' { return 'Der Akku hat deutlich an Kapazität verloren – die Laufzeit ist kürzer als im Neuzustand.' }
        'Secure-Boot-Zertifikate 2023' { return 'Die Sicherheitszertifikate für den Windows-Start (Secure Boot) sind veraltet; neue Sicherheitsupdates für den Startvorgang kommen so nicht an.' }
        'Windows ist nicht aktiviert' { return 'Windows ist nicht aktiviert.' }
        'Bluescreens durch Treiber' { return 'Ein Gerätetreiber hat Abstürze (Bluescreens) verursacht.' }
        'Grafiktreiber fehlt' { return 'Der Grafiktreiber fehlt – die Bildschirmdarstellung ist eingeschränkt.' }
        'Treiber fehlen für' { return 'Für einzelne Geräte ist kein Treiber installiert.' }
        'mit Treiberfehler' { return 'Mindestens ein Gerät funktioniert wegen eines Treiberproblems nicht richtig.' }
        'Treiber-Update\(s\) bei Windows Update' { return 'Für einzelne Geräte stehen neuere Treiber bereit.' }
        'Treiber nicht signiert' { return 'Es ist ein Treiber ohne gültige digitale Signatur installiert.' }
        'Fehlgeschlagene Treiberinstallationen' { return 'Einzelne Treiberinstallationen sind fehlgeschlagen.' }
        'Einfrieren belegt' { return 'Der Computer friert ein und musste mehrfach hart ausgeschaltet werden.' }
        'Abstürze beim Energiesparen' { return 'Der Computer stürzt beim Energiesparen bzw. Aufwachen ab.' }
        'Hardwarefehler \(WHEA\)' { return 'Windows hat Hardwarefehler (Prozessor, Arbeitsspeicher oder Mainboard) protokolliert.' }
        'Grafiktreiber stürzt ab' { return 'Der Grafiktreiber stürzt wiederholt ab.' }
        'NVIDIA-Grafikfehler gehäuft' { return 'Die NVIDIA-Grafik meldet gehäuft Fehler, meist bei einem bestimmten Spiel oder Programm.' }
        'Arbeitsspeicher wird knapp' { return 'Der Arbeitsspeicher reicht zeitweise nicht aus.' }
        'Zeitüberschreitungen interner' { return 'Die Festplatte reagiert zeitweise nicht – der Computer hängt dann.' }
        'Programm hängt häufig|Explorer hängt häufig' { return 'Einzelne Programme reagieren häufig nicht mehr.' }
        'drohenden Ausfall|SCHLECHT' { return 'Die Festplatte meldet einen drohenden Ausfall. Ihre Daten sind gefährdet.' }
        'Festplatte \(HDD\)' { return 'Windows liegt auf einer älteren, langsamen Festplatte (HDD).' }
        'Arbeitsspeicher – für|GB Arbeitsspeicher' { return 'Der Arbeitsspeicher reicht für diese Windows-Version nicht aus.' }
        'Arbeitsspeicher zu' { return 'Der Arbeitsspeicher ist dauerhaft fast voll.' }
        'fast voll|GB frei auf' { return 'Die Festplatte ist fast voll.' }
        'Sekunden zum Start' { return 'Windows startet sehr langsam.' }
        'Programme starten automatisch' { return 'Zu viele Programme starten automatisch mit Windows.' }
        'Mehrere Virenscanner' { return 'Zwei Virenschutzprogramme laufen gleichzeitig und bremsen sich gegenseitig.' }
        'Firmware drosselt' { return 'Der Prozessor wird gebremst (Überhitzung oder Stromversorgung).' }
        'Energiesparmodus' { return 'Der Energiesparmodus bremst den Computer.' }
        'kein echter Neustart' { return 'Der Computer wurde lange nicht neu gestartet.' }
        'Dateisystemfehler auf dem Systemlaufwerk|CHKDSK meldet' { return 'Auf der Festplatte wurden Fehler im Dateisystem festgestellt.' }
        'Komponentenspeicher|Integritätsverletzungen|Systemdateien beschädigt' { return 'Windows-Systemdateien sind beschädigt.' }
        'Ausstehende Update' { return 'Ein Windows-Update wartet auf seinen Abschluss.' }
        'unerwartete Abschaltungen' { return 'Der Computer hat sich mehrfach unerwartet ausgeschaltet bzw. neu gestartet.' }
        'Bluescreen' { return 'Windows ist mit Bluescreens abgestürzt.' }
        'Computerschutz ist aus|Computerschutz einschalten' { return 'Der Computerschutz (Wiederherstellungspunkte) ist ausgeschaltet.' }
        'Wiederherstellungsumgebung' { return 'Die eingebaute Reparaturfunktion von Windows ist ausgeschaltet.' }
        'Gerät\(e\) mit Fehler' { return 'Mindestens ein Gerät funktioniert nicht richtig (Treiberproblem).' }
        'kommt als Ursache in Frage' { return 'Ein fehlerhaftes Windows-Update verursacht Probleme.' }
        'dauerhaft eingestellt|Abgesicherten Modus beenden' { return 'Windows startet dauerhaft im abgesicherten Modus.' }
    }
    return ''
}

function ConvertTo-KitCustomerRepair {
    param([string]$Text)
    switch -Regex ($Text) {
        'Benutzerprofil beschädigt' { return 'Persönliche Dateien sichern und das Benutzerprofil reparieren' }
        'Benutzerprofil ließ sich zeitweise nicht laden|^Programmstart: ' { return '' }
        'Netzwerk: Neustart erforderlich' { return 'Computer neu starten, damit die Zurücksetzung der Netzwerkeinstellungen wirksam wird' }
        'Netzwerk: MTU' { return 'Paketgröße (MTU) der Netzwerkverbindung anpassen' }
        'Netzwerk: Webseiten laufen in Zeitüberschreitung' { return 'Netzwerkeinstellungen zurücksetzen und störende Schutz- bzw. Werbeprogramme entfernen' }
        'Netzwerk: Webseiten nicht erreichbar|Netzwerk: Firewall' { return 'Firewall- und Router-Einstellungen prüfen' }
        'Netzwerk: Reste eines deinstallierten Virenschutzes' { return 'Reste des alten Virenschutzes mit dem Entfernungswerkzeug des Herstellers entfernen' }
        'Netzwerk: Virenschutz mit Web' { return 'Webschutz des Virenschutzprogramms prüfen bzw. Programm aktualisieren' }
        'Netzwerk: Winsock|Netzwerk: Fremde Winsock' { return 'Netzwerkfunktionen von Windows zurücksetzen' }
        'Netzwerk: Proxy' { return 'Ungewollten Proxy-Eintrag entfernen' }
        'Netzwerk: hosts-Datei' { return 'Umleitungen aus der hosts-Datei entfernen' }
        'Netzwerk: Namensauflösung|Netzwerk: DNS-Server' { return 'DNS-Einstellungen von Computer und Router prüfen' }
        'Netzwerk: Keine aktive' { return 'Netzwerkverbindung (Kabel/WLAN, Router, Treiber) prüfen' }
        'Netzwerk: VPN' { return 'VPN-Verbindung prüfen bzw. trennen' }
        'Netzwerk: Uhrzeit' { return 'Datum, Uhrzeit und Zeitzone korrigieren' }
        'Netzwerk: Hardwarefehler am Netzwerkadapter' { return 'Netzwerktreiber und BIOS aktualisieren, Netzwerkanschluss prüfen' }
        'Netzwerk: ' { return '' }
        'Windows-Version ohne Sicherheitsupdates|Windows-Version: Supportende' { return 'Installation des aktuellen Windows-Funktionsupdates' }
        'Windows-Update lässt sich nicht installieren' { return 'Reparatur von Windows und erneute Installation des Updates' }
        'Verdacht auf geschädigte CPU' { return 'BIOS-Update und Belastungstest des Prozessors; bei Bestätigung Austausch über die Herstellergarantie' }
        'Arbeitsspeicher defekt' { return 'Austausch des defekten Arbeitsspeichers' }
        'erfüllt die Windows-11-Anforderungen nicht' { return 'Ersatz bzw. Aufrüstung des Geräts besprechen (Windows 11 ist so nicht möglich)' }
        'Windows 11 nach BIOS-Einstellung' { return 'BIOS-Einstellungen anpassen und kostenloses Upgrade auf Windows 11' }
        'Windows-11-Tauglichkeit unklar' { return 'Prüfen, ob ein Upgrade auf Windows 11 möglich ist' }
        'Gerät ist Windows-11-tauglich' { return 'Kostenloses Upgrade auf Windows 11' }
        'Akku stark verschlissen|Akku verschlissen' { return 'Austausch des Akkus' }
        'Secure-Boot-Zertifikate 2023' { return 'Aktualisieren der Secure-Boot-Zertifikate (Windows-Update bzw. BIOS-Update)' }
        'Windows ist nicht aktiviert' { return 'Windows-Aktivierung klären' }
        'Grafiktreiber fehlt' { return 'Installation des passenden Grafiktreibers' }
        'Bluescreens durch Treiber' { return 'Aktualisieren bzw. Neuinstallation des Treibers, der die Abstürze verursacht' }
        'Einfrieren belegt' { return 'Prüfung von Kühlung, Arbeitsspeicher und Treibern' }
        'Abstürze beim Energiesparen' { return 'Aktualisieren von Treibern und BIOS, Energieoptionen anpassen' }
        'Hardwarefehler \(WHEA\)' { return 'Hardwaretest (Arbeitsspeicher, Temperatur) und BIOS-Update' }
        'Grafiktreiber stürzt ab' { return 'Neuinstallation des Grafiktreibers' }
        'NVIDIA-Grafikfehler gehäuft' { return 'Andere Version des Grafiktreibers testen und das betroffene Spiel bzw. Programm prüfen' }
        'Arbeitsspeicher wird knapp' { return 'Arbeitsspeicher aufrüsten bzw. Hintergrundprogramme reduzieren' }
        'Zeitüberschreitungen interner' { return 'Prüfung von Festplatte, Anschluss und Speichertreibern' }
        'Programm hängt häufig|Explorer hängt häufig' { return 'Aktualisieren bzw. Neuinstallation der betroffenen Programme' }
        'drohenden Ausfall|SCHLECHT|Daten sichern, SMART' { return 'Sofortige Datensicherung und Austausch der Festplatte' }
        'Festplatte \(HDD\)' { return 'Austausch der Festplatte gegen eine schnelle SSD' }
        'RAM aufrüsten' { return 'Arbeitsspeicher aufrüsten' }
        'Programme starten automatisch|Autostart' { return 'Unnötige Autostart-Programme abschalten' }
        'Temp bereinigen|Speicher freigeben|fast voll' { return 'Festplatte aufräumen und Speicher freigeben' }
        'Virenscanner' { return 'Zweites Virenschutzprogramm entfernen' }
        'Firmware drosselt|Lüfter' { return 'Reinigung und Prüfung der Kühlung bzw. Stromversorgung' }
        'Energiesparmodus' { return 'Energieplan auf „Ausbalanciert“ stellen' }
        'kein echter Neustart|neu starten' { return 'Neustart des Computers' }
        'Abgesicherten Modus beenden' { return 'Abgesicherten Modus beenden und normal starten' }
        'Update entfernen' { return 'Entfernen des fehlerhaften Windows-Updates' }
        'Windows reparieren|Komponentenspeicher|Integritätsverletzungen' { return 'Reparatur der Windows-Systemdateien' }
        'Computerschutz' { return 'Computerschutz (Wiederherstellungspunkte) einschalten' }
        'Wiederherstellungsumgebung' { return 'Windows-Reparaturfunktion wieder einschalten' }
        'Systemwiederherstellung' { return 'Zurücksetzen von Windows auf einen früheren, funktionierenden Stand' }
        'Treiber' { return 'Aktualisieren bzw. Neuinstallation der Gerätetreiber' }
        'BitLocker' { return 'BitLocker-Wiederherstellungsschlüssel sichern' }
    }
    return ''
}

function Get-KitSteps {
    # Schritt-für-Schritt-Anleitung für den Techniker zu einer Empfehlung.
    param([string]$Text)
    switch -Regex ($Text) {
        'Benutzerprofil beschädigt' { return @('Profilordner unter C:\Users zuerst sichern, nichts löschen (dort liegen die Dateien des Kunden).','regedit: HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList exportieren. Gibt es die SID mit und ohne .bak: Eintrag ohne .bak umbenennen (.alt), beim anderen .bak entfernen, State und RefCount auf 0.','Neu starten und anmelden. Hilft es nicht: neues Konto anlegen und Daten zurückspielen. SMART prüfen.') }
        'Benutzerprofil ließ sich zeitweise nicht laden' { return @('Ereignisanzeige > Anwendung, Quelle User Profiles Service: Zeitpunkt und Datei ansehen.','SMART-Werte prüfen; Virenschutz und Sicherungsprogramme beachten, die NTUSER.DAT beim Anmelden sperren.') }
        '^Programmstart: ' { return @('Protokoll der Aufzeichnung ansehen: gestartete Programme, Rückgabewerte, Abstürze, Laufwerk.',"Kit: 'Was wurde zuletzt geändert?' – passt der Beginn zu einem Update, Treiber oder neuen Programm?",'Sauberer Start zum Eingrenzen: msconfig > Dienste > alle Microsoft-Dienste ausblenden, übrige deaktivieren, Autostart aus, neu starten, erneut aufzeichnen.','Spiele: Dateien im Starter überprüfen lassen (z. B. Steam > Eigenschaften > Installierte Dateien).') }
        'SSD mit bekanntem Firmwarefehler|erreicht bald die Grenze von 65.535 Stunden' { return @('SSD schon langsam: PC ganz aus- und wieder einschalten, sie kann dann etwa 1 Stunde normal schnell sein – diese Zeit für die Datensicherung nutzen.',"Kit: 'Benutzerdaten sichern' auf ein externes Laufwerk.",'Firmware-Update beim Gerätehersteller suchen (Dell: Support-Seite mit Service-Tag, Dell KB 000464492; Mindest-Firmware 5100 L013, 5200 F006; Cisco: FN74426, 5300 D3MC001, 5400 D4CS003) bzw. Micron Storage Executive. Keine Firmware eines anderen Geräteherstellers aufspielen.','Gibt es für das Gerät keine Firmware (z. B. Dell mit 5300/5400) oder ist die Grenze schon erreicht: SSD tauschen und System klonen bzw. neu installieren.','Danach Kit: Systemdiagnose (SMART-Zeile mit Firmwarestand prüfen).') }
        'Windows 11 ohne aktives TPM' { return @('BIOS/UEFI öffnen (beim Start F2/Entf/F10), TPM einschalten: Intel „PTT“ bzw. AMD „fTPM“ (Security/Advanced/Trusted Computing).','Achtung BitLocker: nach dem Einschalten kann der Wiederherstellungsschlüssel abgefragt werden – vorher Schlüssel sichern bzw. BitLocker anhalten.','Unter Windows: tpm.msc zeigt „TPM ist einsatzbereit“; danach neu starten und CPU-Last (svchost.exe) im Task-Manager prüfen.','Hat das Gerät kein TPM: mit dem Kunden Aufrüstung (TPM-Modul) bzw. Ersatz besprechen.') }
        'Legacy-BIOS-Modus – künftige' { return @("Kit: 'Benutzerdaten sichern'.",'BitLocker anhalten (manage-bde -protectors -disable C:).','Eingabeaufforderung als Administrator: mbr2gpt /validate /allowFullOS, bei Erfolg mbr2gpt /convert /allowFullOS.','Neu starten, im BIOS auf UEFI umstellen (CSM/Legacy aus, ggf. Secure Boot ein); danach BitLocker fortsetzen und Kit: Systemdiagnose.') }
        'Netzwerk[^:]*: Hardwarefehler am Netzwerkadapter' { return @('Ereignisanzeige > Windows-Protokolle > System, Quelle WHEA-Logger, ID 17: Gerät (Bus/Gerät/Funktion, VEN/DEV) prüfen – steht auch im Kit-Protokoll.','Netzwerktreiber direkt vom Hersteller (Lenovo Vantage bzw. Realtek/Intel), BIOS und Chipsatztreiber aktualisieren.','PCIe-Energiesparen aus: Energieoptionen > Erweiterte Einstellungen > PCI Express > Verbindungszustand-Energieverwaltung = Aus; im Geräte-Manager beim Adapter Energiesparfunktionen (Energy Efficient Ethernet/Green Ethernet, "Computer kann das Gerät ausschalten") deaktivieren.','Gegenprobe mit anderer Verbindung (WLAN statt LAN oder USB-Netzwerkadapter). Läuft es damit stabil und die Fehler bleiben: Netzwerkkarte/Mainboard defekt -> Garantie/Service bzw. Steckkarte.') }
        'Netzwerk[^:]*: Neustart erforderlich' { return @('PC neu starten.',"Kit: 'Netzwerk prüfen und zurücksetzen' > Nur prüfen – alle Testseiten erreichbar?",'Feste IP-Einstellungen (falls TCP/IP zurückgesetzt): Werte aus dem Protokoll wieder eintragen.') }
        'Netzwerk[^:]*: MTU' { return @("Kit: 'Netzwerk prüfen und zurücksetzen' > Prüfen und beheben > 'Paketgröße (MTU) anpassen' (setzt die gemessene Pfad-MTU).",'Von Hand: netsh interface ipv4 show subinterfaces; netsh interface ipv4 set subinterface "<Adapter>" mtu=<Wert> store=persistent.','Ursache meist Router/Zugang (DSL-PPPoE 1492, DS-Lite/Mobilfunk kleiner): Router-Firmware aktualisieren, dort MTU/MSS-Clamping prüfen. Betrifft es alle Geräte im Haus -> Router bzw. Anbieter.') }
        'Netzwerk[^:]*: Webseiten laufen in Zeitüberschreitung' { return @('Reihenfolge: Proxy/hosts/Winsock zurücksetzen (Kit), Reste alter Virenscanner mit Herstellertool entfernen, AdwCleaner.','Test mit anderem Netz (Handy-Hotspot): geht es dort, liegt es am Router/Anschluss (Router neu starten, Firmware, MTU).','Browser: Erweiterungen deaktivieren, sicheres DNS (DoH) testweise aus, Browser zurücksetzen.',"Danach 'Netzwerk prüfen und zurücksetzen' > Nur prüfen.") }
        'Netzwerk[^:]*: Webseiten nicht erreichbar' { return @('Firewall/Virenschutz testweise deaktivieren, Router neu starten.','Anderes Netz (Hotspot) testen; Kindersicherung/Filter im Router prüfen.') }
        'Netzwerk[^:]*: Reste eines deinstallierten Virenschutzes' { return @('Entfernungstool des Herstellers (Avast Clear/AVG Clear im abgesicherten Modus, MCPR für McAfee, Norton Remove and Reinstall -> nur entfernen, ESET Uninstaller, kavremover, Bitdefender Uninstall Tool, G DATA AV-Cleaner), danach Neustart.','Kontrolle: Kit-Netzwerkprüfung – Filtertreiber nicht mehr gelistet.','Notfalls Treiberdienst deaktivieren: sc config <Name> start= disabled (nur wenn das Programm sicher entfernt ist).') }
        'Netzwerk[^:]*: Virenschutz mit Web' { return @('Webschutz/HTTPS-Prüfung des Virenschutzes testweise ausschalten und Seiten erneut laden.','Programm aktualisieren oder durch Microsoft Defender ersetzen (Entfernungstool des Herstellers).') }
        'Netzwerk[^:]*: Winsock|Netzwerk: Fremde Winsock' { return @("Kit: 'Netzwerk prüfen und zurücksetzen' > 'Winsock zurücksetzen' (netsh winsock reset), danach Neustart.",'Programm, das den Eintrag angelegt hat (Pfad im Protokoll), deinstallieren; AdwCleaner.') }
        'Netzwerk[^:]*: Proxy' { return @('Mit dem Kunden klären, ob ein Proxy nötig ist (Firmennetz).',"Kit: 'Netzwerk prüfen und zurücksetzen' > 'Proxy entfernen' bzw. Einstellungen > Netzwerk und Internet > Proxy.",'AdwCleaner ausführen (Werbeprogramme setzen Proxy/PAC oft wieder).') }
        'Netzwerk[^:]*: hosts-Datei' { return @('Einträge im Protokoll ansehen (gewollte Sperrlisten/Firmeneinträge?).',"Kit: 'Netzwerk prüfen und zurücksetzen' > 'hosts-Datei auf Standard zurücksetzen' (Sicherung hosts.bak_*).") }
        'Netzwerk[^:]*: Namensauflösung|Netzwerk: DNS-Server' { return @('Adapter-DNS auf automatisch (DHCP) stellen bzw. Router-DNS prüfen; testweise öffentlichen DNS (z. B. 1.1.1.1/9.9.9.9) eintragen.','Router neu starten; DNS-Einstellungen im Router prüfen.') }
        'Netzwerk[^:]*: Keine aktive' { return @('Kabel/WLAN-Verbindung und Router prüfen; Flugmodus aus.',"Netzwerktreiber im Geräte-Manager prüfen (Kit: 'Treiber prüfen').") }
        'Netzwerk[^:]*: VPN' { return @('VPN-Programm trennen bzw. beenden und erneut testen.','Nicht benötigte VPN-Software deinstallieren.') }
        'Netzwerk[^:]*: Firewall' { return @('Windows-Firewall: Erweiterte Einstellungen > Eigenschaften – ausgehende Verbindungen auf Zulassen; fremde Firewall prüfen.') }
        'Netzwerk[^:]*: TCP-Autotuning' { return @("Kit: 'Netzwerk prüfen und zurücksetzen' > 'TCP-Autotuning auf Standard' (netsh int tcp set global autotuninglevel=normal).") }
        'Netzwerk[^:]*: IPv6' { return @('Router: IPv6 korrekt einrichten bzw. Firmware aktualisieren.','Nur wenn nötig: IPv6 am Adapter testweise abschalten (Adapter-Eigenschaften), danach erneut prüfen.') }
        'Netzwerk: Uhrzeit' { return @('Einstellungen > Zeit und Sprache: Uhrzeit automatisch, Zeitzone prüfen; jetzt synchronisieren.','Geht die Uhr nach Neustart wieder falsch: BIOS-Batterie (CR2032) tauschen.') }
        'Windows-Version ohne Sicherheitsupdates|Windows-Version: Supportende' { return @('Einstellungen > Windows Update: Funktionsupdate auf die aktuelle Version (25H2 oder neuer) anbieten lassen und installieren; von 24H2 aus genügt ein kleines Aktivierungspaket mit einem Neustart.',"Wird nichts angeboten bzw. älter als 24H2: vorher Kit 'Benutzerdaten sichern', dann Windows-11-Installationsassistent bzw. aktuelle ISO (setup.exe, 'Dateien und Apps behalten').",'Kontrolle: winver bzw. Kit-Systemdiagnose – Zeile „Windows-Version … Sicherheitsupdates bis …“.') }
        'Windows-Update lässt sich nicht installieren' { return @("Kit: 'Windows reparieren' (DISM RestoreHealth, SFC), danach neu starten.",'Einstellungen > Windows Update erneut ausführen; Fehlercode unter Windows Update > Updateverlauf prüfen.','Bei bekanntem Microsoft-Problem: Schritte laut Empfehlung (KB5135566/0x800f081f: Windows Update erneut ausführen, sonst Einstellungen > System > Wiederherstellung > „Jetzt neu installieren“); sonst Release-Health-Seite der Windows-Version prüfen.',"Bleibt der Fehler: Inplace-Upgrade mit aktueller Windows-ISO (setup.exe, 'Dateien und Apps behalten'); vorher Kit 'Benutzerdaten sichern'.") }
        'Verdacht auf geschädigte CPU' { return @('Gerät/Mainboard ermitteln, BIOS mit Intel-Mikrocode 0x12F (oder neuer) einspielen, danach „Intel Default Settings“, XMP testweise aus.','Arbeitsspeicher ausschließen: MemTest86 (mindestens 1 Durchlauf).','Belastungstest mit Fehlererkennung 30–60 min, Kit-Menü „CPU-Belastungstest“: y-cruncher (läuft und prüft automatisch), zusätzlich Prime95 Small FFTs; Temperatur mit HWMonitor. HeavyLoad genügt nicht (erkennt keine Rechenfehler).','Rechenfehler, neue WHEA-Ereignisse oder Abstürze im Alltag (Spiele, Entpacken) -> CPU geschädigt: Garantie über Händler bzw. Intel (um 2 Jahre verlängert; Kaufbeleg und CPU-Seriennummer bereithalten).','Test bestanden: Kunde beobachten lassen; bei erneuten Abstürzen Systemdiagnose wiederholen.') }
        'Arbeitsspeicher defekt' { return @('Bestätigen mit MemTest86 vom USB-Stick (mindestens 1 Durchlauf), danach Riegel einzeln testen bzw. Steckplätze tauschen, um den defekten Riegel zu finden.','XMP/EXPO bzw. Übertaktung im BIOS testweise aus; bleibt der Fehler: Riegel ersetzen (Typ/Takt laut CPU-Z bzw. Herstellerangaben).','Danach Kit: „Hardwaretest (CPU/RAM)“ > Arbeitsspeicher testen, dann Systemdiagnose (Ergebnis „keine Fehler“).') }
        'erfüllt die Windows-11-Anforderungen nicht' { return @('Mit dem Kunden besprechen: Windows 10 bekommt keine Sicherheitsupdates mehr – für Online-Banking/E-Mail nicht mehr empfehlenswert.','Optionen: neues Gerät (Daten per Kit „Datenumzug“ übernehmen) bzw. Aufrüstung (z. B. RAM, Datenträger). Windows 11 auf nicht unterstützter Hardware nur auf ausdrücklichen Wunsch (ohne Update-Garantie).') }
        'Windows 10 ohne Sicherheitsupdates' { return @("Kit: 'Benutzerdaten sichern'.",'Offene BIOS-Punkte erledigen (TPM: Intel PTT/AMD fTPM einschalten; Legacy-BIOS: mbr2gpt /validate /allowFullOS, dann mbr2gpt /convert /allowFullOS, im BIOS auf UEFI umstellen – BitLocker vorher anhalten).','Upgrade über Einstellungen > Windows Update bzw. Windows-11-Installationsassistent; unklare CPU: PC-Integritätsprüfung von Microsoft.','Danach Kit: Systemdiagnose (Treiber, Aktivierung).') }
        'Akku stark verschlissen|Akku verschlissen' { return @('Akkubericht (…_Akkubericht.html im Kundenordner) mit dem Kunden ansehen: Kapazitätsverlauf, Laufzeitschätzung.','Ersatzakku über den Gerätehersteller (Modell/Teilenummer laut Akkubericht bzw. Typenschild); Original oder hochwertiger Nachbau.','Wölbt sich Gehäuse/Touchpad (aufgeblähter Akku): sofort tauschen, nicht mehr laden.') }
        'Secure-Boot-Zertifikate 2023' { return @('Windows Update vollständig ausführen und zweimal neu starten (Microsoft verteilt die neuen Zertifikate schrittweise).','Status (Administrator-PowerShell): Get-ItemProperty HKLM:\SYSTEM\CurrentControlSet\Control\SecureBoot\Servicing | Select-Object UEFICA2023Status, UEFICA2023Error – Ziel „Updated“.','Von Hand anstoßen laut Microsoft-Anleitung (Wert dort prüfen): reg add HKLM\SYSTEM\CurrentControlSet\Control\SecureBoot /v AvailableUpdates /t REG_DWORD /d 0x5944 /f; Start-ScheduledTask -TaskPath "\Microsoft\Windows\PI\" -TaskName "Secure-Boot-Update"; zweimal neu starten. Vorher BitLocker-Wiederherstellungsschlüssel bereithalten.','Lehnt die Firmware das Update ab (Ereignisprotokoll System, Quelle TPM-WMI): BIOS des Herstellers aktualisieren. Nach einem BIOS-Reset auf Werkseinstellungen erneut prüfen (Kit: Systemdiagnose).') }
        'Windows ist nicht aktiviert' { return @('Einstellungen > System > Aktivierung: Fehlercode ablesen; nach Hardwaretausch Problembehandlung „Ich habe kürzlich die Hardware geändert“ (Microsoft-Konto des Kunden).','Herstellerschlüssel im BIOS vorhanden: nur die passende Edition aktiviert sich (Home-Schlüssel aktiviert kein Pro); Details: slmgr /dli.','Sonst Lizenz mit dem Kunden klären (Kaufbeleg, Schlüssel, Aufkleber).') }
        'Bluescreens durch Treiber' { return @('Absturzdetails im Protokoll (Treiberdatei, Fehlercode); bei Bedarf BlueScreenView öffnen (Tools\BlueScreenView).','Grafiktreiber: DDU im abgesicherten Modus, dann aktuellen Treiber vom Hersteller. Virenschutz: Entfernungstool des Herstellers. Sonstige: Treiber bzw. Programm aktualisieren oder deinstallieren.',"Einige Tage beobachten, danach erneut 'Treiber prüfen' (neue Absturzabbilder?).") }
        'Grafiktreiber fehlt|Treiber fehlen für' { return @("Kit: 'Treiber installieren (Windows Update)'.",'Sonst Herstellerwerkzeug bzw. Supportseite des Geräts (Modell/Seriennummer); Hardware-ID aus dem Protokoll (VEN/DEV) zur Suche nutzen.','Kontrolle im Geräte-Manager: kein gelbes Ausrufezeichen, Grafik mit richtiger Auflösung.') }
        'mit Treiberfehler' { return @('Geräte-Manager: Gerät > Eigenschaften > Status (Fehlercode) prüfen.','Gerät deinstallieren (Haken "Treiber entfernen"), neu starten, aktuellen Herstellertreiber installieren.','Code 43/10 bei USB-Geräten: anderen Anschluss bzw. anderes Kabel testen.') }
        'Treiber-Update\(s\) bei Windows Update' { return @("Kit: 'Treiber installieren (Windows Update)' – Auswahl prüfen (Grafiktreiber besser direkt vom Hersteller).",'Danach neu starten.') }
        'Treiber nicht signiert|Fehlgeschlagene Treiberinstallationen|wiederholt nicht geladen' { return @('Details im Protokoll (INF-Datei, Fehlercode, Treibername).','Treiber vom Hersteller neu installieren bzw. zugehöriges Programm entfernen (pnputil /enum-drivers zeigt die Treiberpakete).') }
        'Sehr alte Treiber|Treiber und BIOS aktuell' { return @('Herstellerwerkzeug bzw. Supportseite des Geräts nutzen (Treiber, BIOS/Firmware).','Eigenbau-PC: Supportseite des Mainboards; Grafik über NVIDIA App, AMD Software bzw. Intel Driver & Support Assistant.') }
        'Einfrieren belegt' { return @('Temperatur unter Last: HWMonitor + HeavyLoad 10–15 min (CPU > 90 °C oder Einfrieren -> Lüfter/Kühlkörper reinigen, Wärmeleitpaste).','Arbeitsspeicher testen: mdsched (Windows-Speicherdiagnose) oder MemTest86 vom Stick, mehrere Durchläufe.','Reste alter Virenscanner mit dem Entfernungstool des Herstellers entfernen (z. B. Avast Clear im abgesicherten Modus); AdwCleaner.',"Kit: 'Windows reparieren'; Grafik-/Chipsatztreiber vom Gerätehersteller.",'Zuverlässigkeitsverlauf (perfmon /rel) mit dem Kunden durchgehen: Was lief beim Einfrieren?') }
        'Abstürze beim Energiesparen' { return @('Chipsatz-, Grafik- und Intel-ME-Treiber sowie BIOS vom Gerätehersteller aktualisieren.','Testweise Schnellstart (Energieoptionen) und Hybrid-Standby deaktivieren; powercfg /sleepstudy bzw. /energy auswerten.') }
        'Hardwarefehler \(WHEA\)' { return @('Ereignisanzeige > System > WHEA-Logger: Komponente (Prozessor/Speicher/PCI Express) ablesen.','Arbeitsspeicher testen (MemTest86), Riegel einzeln testen bzw. tauschen.','Temperatur prüfen, BIOS aktualisieren, Übertaktung/XMP testweise deaktivieren.') }
        'Grafiktreiber stürzt ab' { return @('Grafiktreiber mit DDU (abgesicherter Modus) entfernen und aktuellen Treiber vom Geräte- bzw. Grafikkartenhersteller installieren.','Temperatur der Grafik unter Last prüfen (HWMonitor), Lüfter reinigen.') }
        'NVIDIA-Grafikfehler gehäuft' { return @('Ereignisanzeige > System > nvlddmkm: Zeitpunkte mit Spiel- bzw. Programmabstürzen vergleichen.','Übertaktung von Grafikkarte, CPU und Arbeitsspeicher testweise zurücknehmen, Overlays beenden.','Andere Version des NVIDIA-Treibers testen (vorher mit DDU im abgesicherten Modus entfernen), danach die Ereignisse erneut prüfen.','Bleiben die Fehler in mehreren Programmen: Stromstecker, Netzteil, Temperatur und Grafikkarte prüfen.') }
        'Arbeitsspeicher wird knapp' { return @("Kit: 'Leistungsanalyse' (Speicherverbraucher, Autostart).",'Autostart-Programme reduzieren, Browser-Tabs/Erweiterungen prüfen.','Arbeitsspeicher aufrüsten (Typ/Steckplätze mit CPU-Z bzw. Herstellerangaben ermitteln).') }
        'Zeitüberschreitungen interner' { return @('SMART prüfen (CrystalDiskInfo), SATA-Kabel/Anschluss bzw. M.2-Sitz prüfen.','Speichercontroller-Treiber (Intel RST/AHCI) und SSD-Firmware aktualisieren.') }
        'Programm hängt häufig|Explorer hängt häufig' { return @('Betroffene Programme aktualisieren bzw. deinstallieren und neu installieren.','Beim Explorer: Shell-Erweiterungen mit ShellExView prüfen, Netzlaufwerke trennen.') }
        'drohenden Ausfall|SCHLECHT' { return @("Kit: 'Benutzerdaten sichern' auf ein externes Laufwerk.",'Festplatte tauschen (Klonen nur, wenn SMART es zulässt), sonst Neuinstallation und Daten zurückspielen.') }
        'Festplatte \(HDD\)' { return @("Kit: 'Benutzerdaten sichern'.",'SSD einbauen und System klonen (z. B. per USB-Adapter), danach von der SSD starten.',"Kit: 'Interne Laufwerke optimieren' (TRIM).") }
        'Windows reparieren|Komponentenspeicher|Integritätsverletzungen' { return @("Kit: 'Windows reparieren' (Wiederherstellungspunkt, DISM RestoreHealth, SFC, CHKDSK /scan).",'Neustart, danach erneut die Systemdiagnose ausführen.','Bleibt der Komponentenspeicher defekt: Inplace-Upgrade mit aktueller Windows-ISO (Daten und Programme bleiben).') }
        'Update entfernen' { return @("Kit: 'Kumulatives Update entfernen' (Install-Datum prüfen).",'Neustart, Entfernung abschließen lassen.',"Kit: 'Windows Update pausieren'.") }
        'Abgesicherten Modus beenden' { return @("Kit: 'Abgesicherten Modus beenden' (Startprotokollierung: Ja).",'Normal neu starten; bei Bluescreen Stoppcode und .sys notieren, abgesichert starten und Startprobleme analysieren.') }
        'Computerschutz' { return @("Kit: 'Windows reparieren' – Rückfrage Computerschutz mit Ja beantworten (aktiviert, 5 %, legt Punkt an).",'Alternativ: Systemsteuerung > System > Computerschutz > Konfigurieren.') }
        'Wiederherstellungsumgebung' { return @('Eingabeaufforderung (Administrator): reagentc /enable','Kontrolle: reagentc /info – Status „Enabled“.','Schlägt es fehl: Winre.wim fehlt/defekt – aus passender Windows-ISO wiederherstellen.') }
        'BitLocker' { return @('Wiederherstellungsschlüssel ermitteln: manage-bde -protectors -get C: bzw. Microsoft-Konto des Kunden (aka.ms/myrecoverykey).','Schlüssel dem Kunden aushändigen bzw. sicher ablegen – vor jedem Hardware-/BIOS-Eingriff.') }
        'Programme starten automatisch' { return @('Task-Manager > Autostart: Updater, Herstellertools, Messenger deaktivieren.','Neustart, erneut Leistungsanalyse ausführen und Startdauer vergleichen.') }
        'Temp bereinigen|fast voll' { return @("Kit: 'Bereinigung (Temp & Caches)'.",'Große Kundendaten (Downloads, Videos) mit dem Kunden auslagern.') }
        'Vmin Shift' { return @('Mainboard/Gerät ermitteln (Berichtskopf), aktuelles BIOS beim Hersteller laden – in den Versionshinweisen nach Intel-Mikrocode 0x12F (bzw. 0x3A) suchen.','BIOS aktualisieren (Netzteil/Akku angeschlossen, nicht unterbrechen), danach im BIOS „Intel Default Settings“ bzw. das Standardprofil wählen, nicht übertakten.','Kontrolle: Systemdiagnose erneut ausführen (Zeile „Prozessor: … Mikrocode …“).','Bleiben Abstürze/WHEA-Fehler danach bestehen: CPU kann bereits geschädigt sein -> Garantie über Händler/Intel (um 2 Jahre verlängert).') }
        'WlanExt\.exe' { return @('Beobachten: Get-Process WlanExt | Select-Object Name, @{n="Privat_MB";e={[math]::Round($_.PrivateMemorySize64/1MB)}} – Wert notieren, nach 2–3 Stunden erneut messen.','Wächst er weiter: WLAN-Treiber des Geräteherstellers (Supportseite/Herstellerwerkzeug) installieren, neu starten, erneut messen.','Nur bei reproduzierbarem Anstieg: älteren Intel-Treiber (24.0.2) testen. Kurzfristig hilft ein Neustart.') }
        'bekanntes Startproblem' { return @('Einstellungen > Apps: zugehöriges Programm (Roxio/Sonic/Corel-Brennsoftware, alte Photoshop Elements) deinstallieren oder aktualisieren; danach neu starten.','Windows Update vollständig ausführen: ab dem Update vom 08.12.2026 (KB5135566) behebt Microsoft den Startfehler auch bei altem Treiber.','Kontrolle (PowerShell): (Get-Item "$env:windir\System32\drivers\PxHlpa64.sys").VersionInfo.FileVersion – Datei weg oder mindestens 3.1.17.','Startet Windows normal nicht: im WinRE/WinLiveStick ren <LW>:\Windows\System32\drivers\PxHlpa64.sys PxHlpa64.sys.old, dann neu starten (BitLocker: Wiederherstellungsschlüssel bereithalten).') }
        'Zusatzsoftware mit dem Kunden' { return @('Mit dem Kunden klären, was davon gewollt ist. Abo-Programme: Abbuchungen (Konto/Kreditkarte) prüfen – Deinstallieren kündigt das Abo NICHT, Kündigung im Kundenkonto des Anbieters.','Nicht Gewolltes entfernen: Virenschutz mit dem Herstellertool (MCPR für McAfee, Norton Remove and Reinstall, Avast Clear/AVG Clear, ESET Uninstaller, kavremover, G DATA AV-Cleaner, Bitdefender Uninstall Tool), sonst Einstellungen > Apps; danach Neustart.','AdwCleaner ausführen (Reste von Werbeprogrammen, Browser-Einstellungen, geplante Aufgaben); Browser-Erweiterungen und Startseite/Suchmaschine prüfen.','Windows-Sicherheit öffnen: Viren- & Bedrohungsschutz, Echtzeit- und Manipulationsschutz aktiv.','Bloatware/Testversionen: Einstellungen > Apps > Installierte Apps entfernen. Store-Apps für alle Konten (Administrator-PowerShell): Get-AppxPackage -AllUsers *candycrush* | Remove-AppxPackage -AllUsers; damit sie bei neuen Konten nicht wiederkommen: Get-AppxProvisionedPackage -Online | Where-Object DisplayName -like *CandyCrush* | Remove-AppxProvisionedPackage -Online. Treiber-/Support-Werkzeuge des Herstellers (Vantage, HP Support Assistant, MyASUS, SupportAssist, MSI Center) behalten.') }
        'Virenscanner' { return @('Einen der Virenscanner vollständig deinstallieren (Hersteller-Entfernungstool).','Windows Defender bzw. den verbleibenden Scanner prüfen.') }
        'Firmware drosselt' { return @('Temperaturen mit HWMonitor unter Last (HeavyLoad) prüfen.','Lüfter/Kühlkörper reinigen, Wärmeleitpaste erneuern; Netzteil bzw. Akku/Ladegerät prüfen.') }
        'Datenträger-/Dateisystemfehler|CHKDSK meldet' { return @("Kit: 'Benutzerdaten sichern'.",'CHKDSK C: /F beim nächsten Neustart (Eingabeaufforderung als Administrator), SMART prüfen.') }
    }
    return @()
}

function Complete-Recommendations {
    # Gibt Empfehlungen sortiert aus (Priorität 1–2 = Warnung) und speichert sie für Bericht und Anzeige (<Protokoll>.empfehlungen.json).
    param($List,[string]$NoneText)
    Write-TaskLog '==================== EMPFEHLUNGEN ===================='
    $sorted = @($List | Sort-Object Priority); $number = 0
    foreach ($item in $sorted) {
        $number++
        if ($item.Priority -le 2) { Add-TaskIssue ("EMPFEHLUNG {0}: {1}" -f $number, $item.Text) } else { Write-TaskLog ("EMPFEHLUNG {0}: {1}" -f $number, $item.Text) }
    }
    if (-not $number -and $NoneText) { Write-TaskLog ("EMPFEHLUNG: {0}" -f $NoneText) }
    try {
        $records = @($sorted | ForEach-Object { [pscustomobject]@{ Priority = $_.Priority; Text = $_.Text; Plain = (ConvertTo-KitCustomerFinding $_.Text); Repair = (ConvertTo-KitCustomerRepair $_.Text); Steps = @(Get-KitSteps $_.Text) } })
        $data = [pscustomobject]@{ Task = $TaskId; Recs = $records; None = $NoneText }
        if ($script:LogPath) { [IO.File]::WriteAllText([IO.Path]::ChangeExtension($script:LogPath, '.empfehlungen.json'), ($data | ConvertTo-Json -Depth 5), [Text.UTF8Encoding]::new($false)) }
    } catch { Write-TaskLog ("Empfehlungen konnten nicht gespeichert werden: {0}" -f $_.Exception.Message) }
}

function Invoke-SystemDiagnosis {
    Write-TaskLog 'Systemdiagnose gestartet (Prüfmodus; keine Reparaturen).'
    try {
        $os = Get-CimInstance Win32_OperatingSystem -ErrorAction Stop
        $cpu = Get-CimInstance Win32_Processor -ErrorAction Stop | Select-Object -First 1
        Write-TaskLog ("Windows: {0}; Version {1}; Build {2}" -f $os.Caption, $os.Version, $os.BuildNumber)
        Write-TaskLog ("RAM sichtbar: {0:N1} GB; CPU: {1}" -f ($os.TotalVisibleMemorySize / 1MB), $cpu.Name)
        Write-TaskLog ("Letzter Start: {0}" -f $os.LastBootUpTime)
    } catch { Write-TaskLog ("Systemdaten nicht lesbar: {0}" -f $_.Exception.Message) }

    try {
        Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' -ErrorAction Stop | Where-Object { Test-InternalDriveLetter $_.DeviceID } |
            ForEach-Object { Write-TaskLog ("Laufwerk {0} ({1}): {2:N1} GB frei von {3:N1} GB" -f $_.DeviceID, $_.VolumeName, ($_.FreeSpace / 1GB), ($_.Size / 1GB)) }
    } catch { Write-TaskLog ("Laufwerksdaten nicht lesbar: {0}" -f $_.Exception.Message) }

    try {
        Get-PhysicalDisk -ErrorAction Stop | Where-Object { [string]$_.BusType -notin $script:ExternalBusTypes } | ForEach-Object {
            Write-TaskLog ("Datenträger {0}: Bus {1}; Zustand {2}; Status {3}" -f $_.FriendlyName, $_.BusType, $_.HealthStatus, ($_.OperationalStatus -join ', '))
        }
    } catch { Write-TaskLog ("Physischer Datenträgerstatus nicht verfügbar: {0}" -f $_.Exception.Message) }
    Invoke-SmartCheck

    $servicingBusy = Get-ServicingBusyText
    if ($servicingBusy) { Write-TaskLog ("HINWEIS Windows-Wartung: {0} – Update-Liste, DISM und SFC können deshalb deutlich länger dauern." -f $servicingBusy) }
    try {
        # Win32_QuickFixEngineering wartet bei laufender Windows-Wartung minutenlang (z. B. 7 min) -> Zeitlimit 60 s.
        Get-CimInstance Win32_QuickFixEngineering -OperationTimeoutSec 60 -ErrorAction Stop |
            Sort-Object { try { [datetime]::Parse([string]$_.InstalledOn, [Globalization.CultureInfo]::InvariantCulture) } catch { [datetime]::MinValue } } -Descending | Select-Object -First 10 |
            ForEach-Object { Write-TaskLog ("Update: {0}; installiert {1}" -f $_.HotFixID, $_.InstalledOn) }
    } catch { Write-TaskLog ("Update-Liste nicht lesbar (Zeitlimit 60 s bzw. Fehler): {0}" -f $_.Exception.Message) }

    $since = (Get-Date).AddDays(-7)
    $maxEvents = 200
    foreach ($logName in @('System','Application','Microsoft-Windows-WindowsUpdateClient/Operational')) {
        try {
            $events = @(Get-WinEvent -FilterHashtable @{LogName=$logName; Level=1,2,3; StartTime=$since} -MaxEvents $maxEvents -ErrorAction Stop)
            $countText = if ($events.Count -ge $maxEvents) { "mindestens $maxEvents" } else { [string]$events.Count }
            Write-TaskLog ("Ereignisse {0} (7 Tage): {1} Warnungen/Fehler" -f $logName, $countText)
            foreach ($event in $events | Select-Object -First 10) {
                $message = ([string]$event.Message -replace '\s+', ' ').Trim()
                if ($message.Length -gt 350) { $message = $message.Substring(0,350) + '…' }
                Write-TaskLog ("{0} {1} {2} ID {3}: {4}" -f $event.TimeCreated, $event.LevelDisplayName, $event.ProviderName, $event.Id, ((Get-CrashLabel $event) + $message))
            }
        } catch { Write-TaskLog ("Ereignisprotokoll {0} nicht lesbar/keine Treffer: {1}" -f $logName, $_.Exception.Message) }
    }

    $dism = Invoke-NativeCommand (Get-WindowsToolPath 'Dism.exe') @('/Online','/Cleanup-Image','/ScanHealth') 'DISM ScanHealth' -SuccessCodes 0,3010 -OnLine $script:DismFindingCheck
    # /verifyonly ändert nichts -> nach 15 min ohne Ausgabe abbrechen (wartet sonst unbegrenzt auf laufende Windows-Wartung).
    $sfc = Invoke-SfcScan -VerifyOnly -MaxSilentMinutes 15
    $systemDrive = $env:SystemDrive
    try {
        $volume = Get-Volume -DriveLetter $systemDrive.TrimEnd(':') -ErrorAction Stop
        if ($volume.FileSystem -eq 'NTFS') {
            Invoke-ChkdskOnlineScan $systemDrive
        } else { Write-TaskLog ("CHKDSK /scan übersprungen: {0} ist nicht NTFS." -f $systemDrive) }
    } catch { Write-TaskLog ("CHKDSK-Volumeprüfung übersprungen: {0}" -f $_.Exception.Message) }

    # ---- BitLocker (alle Laufwerke)
    $bitLockerOn = @(); $bitLockerKnown = $false
    try {
        foreach ($volume in @(Get-BitLockerVolume -ErrorAction Stop | Where-Object { Test-InternalDriveLetter ([string]$_.MountPoint) } | Sort-Object MountPoint)) {
            $bitLockerKnown = $true
            $protectors = (@($volume.KeyProtector | ForEach-Object { [string]$_.KeyProtectorType } | Select-Object -Unique) -join ', ')
            Write-TaskLog ("BitLocker {0}: Status {1}; Schutz {2}; verschlüsselt {3} %{4}" -f $volume.MountPoint, $volume.VolumeStatus, $volume.ProtectionStatus, $volume.EncryptionPercentage, $(if ($protectors) { "; Schlüsselschutz: $protectors" } else { '' }))
            if ([string]$volume.ProtectionStatus -eq 'On' -or [string]$volume.VolumeStatus -in 'FullyEncrypted','EncryptionInProgress') { $bitLockerOn += [string]$volume.MountPoint }
        }
    } catch {
        # Fallback (z. B. Windows Home ohne BitLocker-Modul): manage-bde
        try {
            $lines = @(Get-NativeOutput (Get-WindowsToolPath 'manage-bde.exe') @('-status'))
            $current = ''
            foreach ($line in $lines) {
                if ($line -match '^\s*(Volume|Volumen)\s+([A-Z]:)') { $current = if (Test-InternalDriveLetter $Matches[2]) { $Matches[2] } else { '' }; $bitLockerKnown = $true }
                elseif ($current -and $line -match '^\s*(Protection Status|Schutzstatus)\s*:\s*(.+)$') { Write-TaskLog ("BitLocker {0}: Schutzstatus {1}" -f $current, $Matches[2].Trim()); if ($Matches[2] -match '(?i)\bOn\b|Ein|aktiviert') { $bitLockerOn += $current } }
            }
            if (-not $lines.Count) { Write-TaskLog 'BitLocker-Status nicht ermittelbar.' }
        } catch { Write-TaskLog ("BitLocker-Status nicht ermittelbar: {0}" -f $_.Exception.Message) }
    }
    if (-not $bitLockerKnown) { Write-TaskLog 'BitLocker-Status nicht ermittelbar (Adminrechte erforderlich).' }
    elseif (-not $bitLockerOn.Count) { Write-TaskLog 'BitLocker: auf keinem Laufwerk aktiv.' }

    # ---- Wiederherstellung: Computerschutz (Wiederherstellungspunkte) und Windows-Wiederherstellungsumgebung (WinRE)
    $protection = $null; $points = @(); $winReEnabled = $null
    try {
        $protection = Get-SystemProtectionState
        $points = @(Get-ComputerRestorePoint -ErrorAction SilentlyContinue)
        $newest = if ($points.Count) { ([Management.ManagementDateTimeConverter]::ToDateTime(($points | Sort-Object SequenceNumber | Select-Object -Last 1).CreationTime)).ToString('dd.MM.yyyy HH:mm') } else { '' }
        Write-TaskLog ("Computerschutz {0}: {1}; Wiederherstellungspunkte: {2}{3}" -f $protection.Drive, $(if ($protection.Enabled) { 'aktiv' } elseif ($protection.BlockedByPolicy) { 'per Richtlinie gesperrt' } else { 'aus' }), $points.Count, $(if ($newest) { ", neuester $newest" } else { '' }))
    } catch { Write-TaskLog ("Computerschutz nicht ermittelbar: {0}" -f $_.Exception.Message) }
    try {
        $reLines = @(Get-NativeOutput (Get-WindowsToolPath 'reagentc.exe') @('/info'))
        $locationLine = $reLines | Where-Object { $_ -match '(?i)Windows RE.{0,12}(location|Speicherort|Ort)\s*:' } | Select-Object -First 1
        $winReEnabled = Get-WinReState -Lines $reLines
        if ($null -ne $winReEnabled) {
            Write-TaskLog ("Windows-Wiederherstellungsumgebung (WinRE): {0}{1}" -f $(if ($winReEnabled) { 'aktiviert' } else { 'DEAKTIVIERT' }), $(if ($locationLine) { '; ' + (($locationLine -replace '^[^:]*:\s*', '').Trim()) } else { '' }))
        } else { Write-TaskLog 'Windows-Wiederherstellungsumgebung (WinRE): Status nicht lesbar.' }
    } catch { Write-TaskLog ("WinRE-Status nicht ermittelbar: {0}" -f $_.Exception.Message) }

    $subscriptionSoftware = @(Invoke-SubscriptionSoftwareCheck)

    # ---- Auswertung -> Empfehlungen (nächste sinnvolle Schritte)
    $recommendations = New-Object 'System.Collections.Generic.List[object]'
    $recommend = { param([int]$Priority,[string]$Text) [void]$recommendations.Add([pscustomobject]@{ Priority = $Priority; Text = $Text }) }
    $logText = ''; try { $logText = [IO.File]::ReadAllText($script:LogPath, [Text.Encoding]::UTF8) } catch {}
    $issues = @($script:TaskIssues)
    if (@($issues | Where-Object { $_ -match '^SMART:.*SCHLECHT' }).Count) { & $recommend 1 'SMART: Ein Datenträger meldet einen drohenden Ausfall – sofort Daten sichern und den Datenträger tauschen.' }
    elseif (@($issues | Where-Object { $_ -match '^SMART:.*VORSICHT' }).Count) { & $recommend 2 'SMART: Ein Datenträger meldet Auffälligkeiten – Daten sichern, Zustand beobachten bzw. zeitnah tauschen.' }
    $fwBad = @($issues | Where-Object { $_ -like 'SMART: SSD-FIRMWAREFEHLER *' }) | Select-Object -First 1
    $fwNear = [regex]::Match($logText, 'HINWEIS SMART: (.+?) \((.+?)\) hat ([\d.]+) Betriebsstunden – kurz vor der Grenze')
    if ($fwBad) { & $recommend 2 ("SSD mit bekanntem Firmwarefehler: {0} Daten sichern, dann Firmware des Geräteherstellers (z. B. Dell) bzw. von Micron prüfen und aktualisieren; gibt es keine, SSD tauschen." -f $fwBad.Substring('SMART: SSD-FIRMWAREFEHLER '.Length)) }
    elseif ($fwNear.Success) { & $recommend 4 ("SSD {0} ({1}) hat {2} Betriebsstunden und erreicht bald die Grenze von 65.535 Stunden, ab der die Firmware die SSD extrem verlangsamt: Firmware-Update prüfen bzw. Tausch einplanen." -f $fwNear.Groups[1].Value, $fwNear.Groups[2].Value, $fwNear.Groups[3].Value) }
    if ($logText -match '(?i)component store cannot be repaired|Komponentenspeicher kann nicht repariert werden') { & $recommend 2 "Komponentenspeicher nicht reparierbar: 'Windows reparieren' versuchen; hilft es nicht, Inplace-Upgrade mit aktueller Windows-ISO." }
    elseif ($logText -match '(?i)component store is repairable|Komponentenspeicher kann repariert werden') { & $recommend 2 "Komponentenspeicher beschädigt, aber reparierbar: 'Windows reparieren' ausführen." }
    # "keine Integritätsverletzungen gefunden" / "did not find any integrity violations" ist KEIN Befund (Fehlalarm bis Kit 1.8).
    if ($logText -match '(?i)(?<!did not find any )(?<!not )found integrity violations|(?<!keine )Integritätsverletzungen gefunden') { & $recommend 2 "SFC hat Integritätsverletzungen gefunden (Systemdateien beschädigt): 'Windows reparieren' ausführen." }
    # Nur den CHKDSK-Abschnitt auswerten (im Protokoll stehen davor auch Ereignistexte, die ähnliche Worte enthalten können).
    $chkIndex = $logText.LastIndexOf('Starte: CHKDSK Online-Scan'); $chkText = if ($chkIndex -ge 0) { $logText.Substring($chkIndex) } else { '' }
    if ($chkText -match '(?i)found problems|Probleme gefunden|Fehler gefunden|errors found|must be fixed offline|offline repariert werden') { & $recommend 2 'CHKDSK meldet Probleme im Dateisystem von C: – Daten sichern, dann CHKDSK C: /F beim nächsten Neustart.' }
    try { $c = Get-CimInstance Win32_LogicalDisk -Filter ("DeviceID='{0}'" -f $env:SystemDrive) -ErrorAction Stop; if ($c.Size -and ($c.FreeSpace -lt 15GB -or $c.FreeSpace / $c.Size -lt 0.1)) { & $recommend 2 ("Systemlaufwerk fast voll ({0:N1} GB frei): 'Bereinigung (Temp & Caches)', Daten auslagern." -f ($c.FreeSpace / 1GB)) } } catch {}
    if ((Test-Path -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') -or (Test-Path -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired')) { & $recommend 3 'Ausstehende Updates: Computer neu starten, damit Windows die Installation abschließt.' }
    if ($protection -and -not $protection.Enabled -and -not $protection.BlockedByPolicy) { & $recommend 3 'Computerschutz ist aus: Computerschutz einschalten, damit vor Änderungen Wiederherstellungspunkte entstehen.' }
    if ($winReEnabled -eq $false) { & $recommend 3 'Die Windows-Wiederherstellungsumgebung ist deaktiviert – bei Startproblemen gibt es dann keine Startreparatur/Systemwiederherstellung: reagentc /enable ausführen.' }
    foreach ($item in @(Get-FreezeIndicators)) { & $recommend $item.Priority $item.Text }
    if ($subscriptionSoftware.Count) { & $recommend 5 (Get-SubscriptionRecommendation $subscriptionSoftware) }
    Invoke-ProfileCheck -Recommend $recommend
    Invoke-KnownProblemDriverCheck -Recommend $recommend
    Invoke-IntelCpuCheck -Recommend $recommend
    $secureBoot = Invoke-SecureBootCheck -Recommend $recommend
    Invoke-Windows11ReadinessCheck -Recommend $recommend -SecureBoot $secureBoot
    Invoke-Windows11TpmCheck -Recommend $recommend
    Invoke-LegacyBiosWindows11Check -Recommend $recommend -SecureBoot $secureBoot
    Invoke-WindowsServicingCheck -Recommend $recommend
    Invoke-WindowsUpdateFailureCheck -Recommend $recommend
    Invoke-WindowsLicenseCheck -Recommend $recommend
    Invoke-BatteryCheck -Recommend $recommend
    $memTest = Get-MemoryDiagnosticResult
    if ($memTest) {
        Write-TaskLog ("Windows-Speicherdiagnose vom {0:dd.MM.yyyy HH:mm}: {1}" -f $memTest.Time, $(if ($memTest.Ok) { 'keine Fehler' } elseif ($memTest.Failed) { 'FEHLER gefunden – ' + $memTest.Message } else { $memTest.Message }))
        if ($memTest.Failed) { & $recommend 1 ("Arbeitsspeicher defekt: Die Windows-Speicherdiagnose vom {0:dd.MM.yyyy} hat Hardwarefehler gefunden – Riegel einzeln testen (MemTest86) und den defekten tauschen." -f $memTest.Time) }
    } else { Write-TaskLog 'Windows-Speicherdiagnose: kein Ergebnis in den letzten 60 Tagen (Test über Menü „Hardwaretest (CPU/RAM)“).' }
    if ($bitLockerOn.Count) { & $recommend 4 ("BitLocker ist aktiv ({0}): Wiederherstellungsschlüssel sichern bzw. dem Kunden aushändigen – ohne ihn sind die Daten bei Reparatur oder Hardwaretausch nicht zugänglich." -f ($bitLockerOn -join ', ')) }
    if ($sfc -eq -2) { & $recommend 3 "SFC-Prüfung abgebrochen, weil Windows mit Updates beschäftigt war: Computer neu starten, Updates fertig installieren lassen und die 'Windows-Systemdiagnose' wiederholen." }
    if (-not $recommendations.Count) { & $recommend 6 "Keine Fehler gefunden. Bei Langsamkeit: 'Leistungsanalyse'; bei Startproblemen: 'Startprobleme analysieren'." }
    Write-TaskLog ("Diagnose beendet. DISM-Code {0}; SFC-Code {1}." -f $dism, $sfc)
    Complete-Recommendations -List $recommendations -NoneText 'Keine Auffälligkeiten.'
}

function Get-ManualOffUntil {
    # Zeitpunkt, bis zu dem der Kunde im Wartungsprogramm "Selbst ausgeschaltet" bestätigt hat (z. B. weil ein Spiel hing).
    # Abschaltungen ohne Bluescreen bis dahin zählen nicht. Datei: %LOCALAPPDATA%\Wartungsprogramm\selbst-ausgeschaltet.txt des Kunden.
    $profilePath = $null; try { $profilePath = (Get-TaskUser).ProfilePath } catch {}
    if (-not $profilePath) { $profilePath = $env:USERPROFILE }
    try {
        $file = Join-Path $profilePath 'AppData\Local\Wartungsprogramm\selbst-ausgeschaltet.txt'
        if (Test-Path -LiteralPath $file) { return [datetime]::ParseExact(([string](Get-Content -LiteralPath $file -TotalCount 1)).Trim(), 'yyyy-MM-dd HH:mm:ss', [Globalization.CultureInfo]::InvariantCulture) }
    } catch {}
    return $null
}

function Get-LiveKernelReports {
    # LiveKernelEvents ohne Wiederholungen. Windows schreibt Ereignis 1001 bei jedem Sendeversuch eines nicht gesendeten Berichts
    # erneut (488 Ereignisse zu 49 Berichten, der jüngste Grafik-Hänger vom 11.10.2026). Je Bericht: Code und
    # Time = Zeitpunkt aus dem Dump-Namen (WATCHDOG-JJJJMMTT-HHMM.dmp), sonst erstes Ereignis. Liefert Reports (letzte $Days Tage) und Events.
    param([int]$Days = 30)
    $seen = @{}; $count = 0
    $events = @(try { Get-WinEvent -FilterHashtable @{ LogName = 'Application'; ProviderName = 'Windows Error Reporting'; Id = 1001; StartTime = (Get-Date).AddDays(-$Days) } -MaxEvents 5000 -ErrorAction Stop } catch { })
    foreach ($wer in $events) {
        # Datenfelder: 2 = Ereignisname, 5 = P1; Meldungstext nur, falls sie fehlen
        $props = @($wer.Properties | ForEach-Object { [string]$_.Value })
        $msg = [string]$wer.Message + "`n" + ($props -join "`n")
        if ($msg -notmatch '(?i)LiveKernelEvent') { continue }
        if (-not ($props.Count -gt 5 -and $props[2] -eq 'LiveKernelEvent' -and $props[5].Trim() -match '^([0-9a-fA-F]+)$') -and $msg -notmatch '(?i)P1\s*[:：]\s*([0-9a-f]+)') { continue }
        $code = $Matches[1].ToUpperInvariant(); $count++
        $key = $null; $time = $null
        if ($msg -match '(?i)\\[A-Za-z0-9_]+-(\d{8})-(\d{4})[^\\\r\n]*\.dmp') {
            $key = $Matches[0].ToLowerInvariant()
            try { $time = [datetime]::ParseExact($Matches[1] + $Matches[2], 'yyyyMMddHHmm', [Globalization.CultureInfo]::InvariantCulture) } catch {}
        } elseif ($msg -match '(?im)(?:(?:Berichts-ID|Report Id)\s*:\s*|^)([0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12})\b') { $key = $Matches[1].ToLowerInvariant() }
        else { $key = "ev$count" }
        if (-not $time) { $time = $wer.TimeCreated }
        if (-not $seen.ContainsKey($key) -or $time -lt $seen[$key].Time) { $seen[$key] = [pscustomobject]@{ Code = $code; Time = $time } }
    }
    $cutoff = (Get-Date).AddDays(-$Days)
    return [pscustomobject]@{ Reports = @($seen.Values | Where-Object { $_.Time -ge $cutoff }); Events = $count }
}

function Get-GpuDriverInstall {
    # Jüngste Treiberinstallation einer Grafikkarte (DEVPKEY_Device_InstallDate; ändert sich bei Neuinstallation, z. B. nach DDU).
    $best = $null
    foreach ($dev in @(Get-PnpDevice -Class Display -PresentOnly -ErrorAction SilentlyContinue)) {
        if ([string]$dev.FriendlyName -match '(?i)Basic Display|Basic Render|Remote|Virtual|Parsec|Mirage') { continue }
        $date = $null; try { $date = (Get-PnpDeviceProperty -InstanceId $dev.InstanceId -KeyName DEVPKEY_Device_InstallDate -ErrorAction Stop).Data } catch {}
        if ($date -and (-not $best -or [datetime]$date -gt $best.Time)) { $best = [pscustomobject]@{ Time = [datetime]$date; Name = [string]$dev.FriendlyName } }
    }
    return $best
}

function Test-InAutostart {
    # Steht ein Programm aus der Windows-Startmessung (Name/Datei) in einem der übergebenen Autostart-Einträge?
    # Nur Buchstaben/Ziffern vergleichen: "IONOS HiDrive" (Verknüpfung) = Anfang von "ionos_hidrive_next.exe".
    param([string]$Name,[string[]]$Files,[object[]]$Entries)
    $norm = { param([string]$s) ($s.ToLowerInvariant() -replace '[^a-z0-9]', '') }
    $keys = @(@($Name) + @($Files) | Where-Object { $_ } | ForEach-Object { & $norm (((([string]$_).Replace('/', '\').TrimEnd('\')) -split '\\')[-1] -replace '(?i)\.exe$', '') } | Where-Object { $_.Length -ge 4 } | Select-Object -Unique)
    foreach ($entry in $Entries) {
        $entryName = & $norm ([string]$entry.Name); $hay = & $norm ('{0} {1}' -f $entry.Name, $entry.Command)
        foreach ($key in $keys) { if ($hay.Contains($key) -or ($entryName.Length -ge 4 -and $key.Contains($entryName))) { return $true } }
    }
    return $false
}

function Get-NvidiaErrors {
    # nvlddmkm 13 ("Graphics Exception"): einzelne Einträge sind normal, meist von einem Spiel; der Treiber läuft dabei weiter.
    # Protokolliert die Anzahl; Empfehlungstext erst ab 100 seit der letzten Treiberinstallation, sonst '' (gleich im Python-Kit).
    param([datetime[]]$Times, $Install)
    $times = @($Times | Sort-Object)
    if (-not $times.Count) { return '' }
    $text = 'NVIDIA-Grafikfehler (nvlddmkm 13): {0}x in 30 Tagen, zuletzt {1}' -f $times.Count, $times[-1].ToString('dd.MM.yyyy HH:mm')
    if ($Install -and [string]$Install.Name -match '(?i)NVIDIA|GeForce|Quadro|\bRTX\b' -and $times[0] -lt $Install.Time) {
        $times = @($times | Where-Object { $_ -ge $Install.Time })
        $text += '; davon {0} seit der Treiberinstallation am {1}' -f $times.Count, $Install.Time.ToString('dd.MM.yyyy HH:mm')
    }
    Write-TaskLog ($text + '. Meist von einem einzelnen Spiel oder Programm, der Treiber läuft dabei weiter.')
    if ($times.Count -lt 100) { return '' }
    return ('NVIDIA-Grafikfehler gehäuft ({0}x nvlddmkm 13 in 30 Tagen): betroffenes Spiel/Programm feststellen, Übertaktung zurücknehmen, andere Version des Grafiktreibers testen.' -f $times.Count)
}

function Get-FreezeIndicators {
    # Prüfung "Gerät friert ein / hängt sich auf" (30 Tage, nur lesend). Schreibt Befunde ins Protokoll, liefert Empfehlungen (Priority, Text).
    # Harte Abschaltung = Kernel-Power 41 ohne Bluescreen (BugcheckCode 0); PowerButtonTimestamp <> 0 = Netzschalter gedrückt gehalten.
    $result = New-Object 'System.Collections.Generic.List[object]'
    $add = { param([int]$Priority,[string]$Text) [void]$result.Add([pscustomobject]@{ Priority = $Priority; Text = $Text }) }
    $since = (Get-Date).AddDays(-30)
    $read = { param([hashtable]$Filter,[int]$Max) try { @(Get-WinEvent -FilterHashtable $Filter -MaxEvents $Max -ErrorAction Stop) } catch { @() } }
    Write-TaskLog '---- Prüfung Einfrieren/Aufhängen (letzte 30 Tage) ----'

    # Unerwartete Abschaltungen
    $hard = 0; $button = 0; $sleep = 0; $bugcheck = 0; $lastHard = $null; $manual = 0
    $manualUntil = Get-ManualOffUntil
    foreach ($event in (& $read @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-Power'; Id = 41; StartTime = $since } 200)) {
        $data = @{}; try { foreach ($node in ([xml]$event.ToXml()).Event.EventData.Data) { $data[[string]$node.Name] = [string]$node.'#text' } } catch {}
        if ($data['BugcheckCode'] -and $data['BugcheckCode'] -ne '0') { $bugcheck++; continue }
        if ($manualUntil -and $event.TimeCreated -le $manualUntil) { $manual++; continue }
        $hard++; if (-not $lastHard -or $event.TimeCreated -gt $lastHard) { $lastHard = $event.TimeCreated }
        if ($data['PowerButtonTimestamp'] -and $data['PowerButtonTimestamp'] -ne '0') { $button++ }
        # Absturz beim Energiesparen/Aufwachen: eigener Befund, nicht als "Einfrieren" zählen.
        if ($data['SleepInProgress'] -and $data['SleepInProgress'] -ne '0' -and $data['SleepInProgress'] -ne 'false') { $sleep++; $hard-- }
    }
    Write-TaskLog ("Unerwartete Abschaltungen ohne Bluescreen (im Betrieb): {0}{1} (davon Netzschalter gedrückt gehalten: {2}); zusätzlich beim Energiesparen/Aufwachen: {3}; mit Bluescreen: {4}" -f $hard, $(if ($lastHard) { ', zuletzt ' + $lastHard.ToString('dd.MM.yyyy HH:mm') } else { '' }), $button, $sleep, $bugcheck)
    if ($manual) { Write-TaskLog ("Vom Kunden als 'Selbst ausgeschaltet' bestätigt (Wartungsprogramm, {0}): {1} Abschaltung(en) ohne Bluescreen davor werden nicht gewertet." -f $manualUntil.ToString('dd.MM.yyyy HH:mm'), $manual) }
    if ($hard -ge 2) { & $add 2 ("Einfrieren belegt: {0} harte Abschaltungen ohne Bluescreen in 30 Tagen ({1}x Netzschalter gedrückt gehalten): Temperatur unter Last prüfen, Lüfter reinigen, Arbeitsspeicher testen, Treiber und Reste alter Virenscanner prüfen." -f $hard, $button) }
    if ($sleep -ge 2) { & $add 3 ("{0} Abstürze beim Energiesparen/Aufwachen: Chipsatz-/Grafiktreiber und BIOS aktualisieren, testweise Energiesparen/Schnellstart deaktivieren." -f $sleep) }

    # Hardwarefehler (WHEA): 18 = schwerwiegend, 17/19/47 = korrigiert (PCIe/CPU-Cache/Speicher)
    $whea = @(& $read @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WHEA-Logger'; StartTime = $since } 500)
    if ($whea.Count) {
        foreach ($group in ($whea | Group-Object Id)) { Write-TaskLog ("Hardwarefehler WHEA {0}: {1}x, zuletzt {2:dd.MM.yyyy HH:mm}" -f $group.Name, $group.Count, ($group.Group | Sort-Object TimeCreated -Descending | Select-Object -First 1).TimeCreated) }
        $fatal = @($whea | Where-Object { $_.Id -in 1,18,20,46 }).Count
        if ($fatal) { & $add 1 ("Hardwarefehler (WHEA) schwerwiegend: {0}x – Prozessor/Arbeitsspeicher/Mainboard: Speichertest, Temperatur prüfen, BIOS aktualisieren, Übertaktung entfernen." -f $fatal) }
        elseif ($whea.Count -ge 5) { & $add 3 ("Hardwarefehler (WHEA) korrigiert: {0}x – Hardware wird instabil: Speichertest, Temperatur, BIOS-Update, PCIe-Geräte prüfen." -f $whea.Count) }
    } else { Write-TaskLog 'Hardwarefehler (WHEA): keine.' }

    # Grafiktreiber: Display 4101 (Treiber reagierte nicht und wurde neu gestartet), LiveKernelEvent 141/117 (WER)
    $tdrEvents = @(& $read @{ LogName = 'System'; ProviderName = 'Display'; Id = 4101; StartTime = $since } 200)
    $liveInfo = Get-LiveKernelReports -Days 30
    $reports = @($liveInfo.Reports)
    $liveGroups = @($reports | Group-Object Code | Sort-Object Count -Descending)
    Write-TaskLog ("Grafiktreiber-Abstürze (Display 4101): {0}; LiveKernelEvent: {1}{2}{3}" -f $tdrEvents.Count, $reports.Count, $(if ($liveGroups.Count) { ' (Code ' + (($liveGroups | ForEach-Object { '{0} {1}x' -f $_.Name, $_.Count }) -join ', ') + ')' } else { '' }), $(if ($liveInfo.Events -gt $reports.Count) { ' – {0} Ereignisse, Windows meldet nicht gesendete Berichte bei jedem Sendeversuch erneut' -f $liveInfo.Events } else { '' }))
    # Nur 141/117 (Grafik hing und wurde zurückgesetzt) und 1A8 zählen als Absturz. 193/1B0 sind Diagnose-Abbilder des
    # Grafiksystems ohne sichtbaren Fehler (486 in 30 Tagen, 0x Display 4101, keine Probleme).
    $gpuReports = @($reports | Where-Object { $_.Code -in '141','117','1A8' })
    # Abstürze vor der letzten Neuinstallation des Grafiktreibers (z. B. nach DDU) sind damit behandelt
    $nvEvents = @(& $read @{ LogName = 'System'; ProviderName = 'nvlddmkm'; Id = 13; StartTime = $since } 5000)
    $install = if ($gpuReports.Count -or $tdrEvents.Count -or $nvEvents.Count) { Get-GpuDriverInstall } else { $null }
    if ($install) {
        $before = @($gpuReports | Where-Object { $_.Time -lt $install.Time }).Count + @($tdrEvents | Where-Object { $_.TimeCreated -lt $install.Time }).Count
        if ($before) {
            $gpuReports = @($gpuReports | Where-Object { $_.Time -ge $install.Time })
            $tdrEvents = @($tdrEvents | Where-Object { $_.TimeCreated -ge $install.Time })
            Write-TaskLog ("Grafiktreiber neu installiert am {0} ({1}): {2} Grafik-Absturz/-Abstürze davor werden nicht gewertet{3}" -f $install.Time.ToString('dd.MM.yyyy HH:mm'), $install.Name, $before, $(if (-not $gpuReports.Count -and -not $tdrEvents.Count) { '; seitdem keine – beobachten.' } else { '.' }))
        }
    }
    $tdr = $tdrEvents.Count
    $gpuGroups = @($gpuReports | Group-Object Code | Sort-Object Count -Descending)
    $gpuLive = $gpuReports.Count
    # nur die tatsächlich gefundenen Codes nennen, nicht die feste Liste
    $gpuTxt = if ($gpuLive) { ', {0}x LiveKernelEvent {1}' -f $gpuLive, (($gpuGroups | ForEach-Object { $_.Name }) -join '/') } else { '' }
    if ($tdr -ge 2 -or $gpuLive -ge 3) { & $add 3 ("Grafiktreiber stürzt ab ({0}x Display 4101{1}): Grafiktreiber vom Gerätehersteller sauber neu installieren (DDU), Temperatur der Grafik prüfen." -f $tdr, $gpuTxt) }
    elseif ($gpuLive -or $tdr) { Write-TaskLog ("Grafik: vereinzelte Rücksetzungen ({0}x Display 4101{1}) – nur beobachten." -f $tdr, $gpuTxt) }
    $nvText = Get-NvidiaErrors @($nvEvents | ForEach-Object { $_.TimeCreated }) $install
    if ($nvText) { & $add 4 $nvText }

    # Arbeitsspeicher knapp (Resource-Exhaustion-Detector 2004)
    $lowMemory = @(& $read @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Resource-Exhaustion-Detector'; Id = 2004; StartTime = $since } 200)
    Write-TaskLog ("Warnungen 'Arbeitsspeicher knapp' (2004): {0}" -f $lowMemory.Count)
    if ($lowMemory.Count) {
        $culprits = @($lowMemory | ForEach-Object { [regex]::Matches([string]$_.Message, '([\w.\-]+\.exe)\s*[(（]\d+[)）]') | Select-Object -First 1 | ForEach-Object { $_.Groups[1].Value } } | Group-Object | Sort-Object Count -Descending | Select-Object -First 3 | ForEach-Object { $_.Name })
        & $add 2 ("Arbeitsspeicher wird knapp ({0}x Warnung 2004{1}): Arbeitsspeicher aufrüsten, Autostart reduzieren, speicherhungrige Programme schließen." -f $lowMemory.Count, $(if ($culprits.Count) { '; größte Verbraucher: ' + ($culprits -join ', ') } else { '' }))
    }

    # Firmware-Drosselung (Hitze/Stromversorgung)
    $throttle = @(& $read @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-Processor-Power'; Id = 37; StartTime = $since } 200).Count
    Write-TaskLog ("CPU-Drosselung durch die Firmware (Kernel-Processor-Power 37): {0}" -f $throttle)
    if ($throttle) { & $add 2 ("Die Firmware drosselt die CPU ({0}x in 30 Tagen, Hitze/Stromversorgung): Lüfter/Kühlkörper reinigen, Wärmeleitpaste erneuern, Netzteil bzw. Akku prüfen; Temperaturen mit HWMonitor kontrollieren." -f $throttle) }

    # Zeitüberschreitungen interner Datenträger (153/129): System hängt, während die Platte nicht antwortet
    $timeouts = @(& $read @{ LogName = 'System'; Id = 129,153; StartTime = $since } 500 | Where-Object { $_.ProviderName -match '(?i)disk|stor|nvme|iaStor' -and (Get-EventDiskTarget $_).Kind -in 'System','Intern' })
    Write-TaskLog ("Zeitüberschreitungen/Resets interner Datenträger (129/153): {0}" -f $timeouts.Count)
    if ($timeouts.Count -ge 5) { & $add 2 ("{0} Zeitüberschreitungen interner Datenträger (129/153): Das System hängt, solange die Platte nicht antwortet – SMART prüfen, SATA-Kabel/Anschluss, Speichercontroller-Treiber und SSD-Firmware aktualisieren." -f $timeouts.Count) }

    # Programme, die nicht mehr reagieren (Application Hang 1002)
    $hangs = @(& $read @{ LogName = 'Application'; ProviderName = 'Application Hang'; Id = 1002; StartTime = $since } 500)
    $hangApps = @($hangs | ForEach-Object { if ($_.Properties.Count) { [string]$_.Properties[0].Value } } | Where-Object { $_ } | Group-Object | Sort-Object Count -Descending)
    Write-TaskLog ("Programme ohne Reaktion (Application Hang): {0}{1}" -f $hangs.Count, $(if ($hangApps.Count) { ' – ' + (($hangApps | Select-Object -First 5 | ForEach-Object { '{0} {1}x' -f $_.Name, $_.Count }) -join ', ') } else { '' }))
    $frequent = @($hangApps | Where-Object { $_.Count -ge 3 -and $_.Name -notmatch '(?i)^explorer\.exe$' } | Select-Object -First 3)
    if ($frequent.Count) { & $add 4 ("Programm hängt häufig: {0} – aktualisieren bzw. neu installieren." -f (($frequent | ForEach-Object { '{0} ({1}x)' -f $_.Name, $_.Count }) -join ', ')) }
    if (@($hangApps | Where-Object { $_.Name -match '(?i)^explorer\.exe$' -and $_.Count -ge 3 }).Count) { & $add 3 'Windows-Explorer hängt häufig: Shell-Erweiterungen (z. B. Cloud-/Packprogramme), Netzlaufwerke und Systemdateien prüfen.' }
    return $result.ToArray()
}

function Get-FolderSizeBytes {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Container)) { return 0 }
    $sum = (Get-ChildItem -LiteralPath $Path -Force -Recurse -File -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
    if ($sum) { return [int64]$sum } else { return 0 }
}

function Get-AutostartEntries {
    # Autostart-Einträge (Run-Schlüssel, Autostart-Ordner) des Systems und des angemeldeten Benutzers; Enabled laut StartupApproved.
    param([string]$UserSid,[string]$UserProfile)
    $entries = New-Object 'System.Collections.Generic.List[object]'
    $approved = @{}
    $roots = @(@{ Hive = 'HKLM:'; Scope = 'Alle Benutzer' })
    if ($UserSid -and (Test-Path -LiteralPath "Registry::HKEY_USERS\$UserSid")) { $roots += @{ Hive = "Registry::HKEY_USERS\$UserSid"; Scope = 'Benutzer' } }
    foreach ($root in $roots) {
        foreach ($sub in 'Run','Run32','StartupFolder') {
            $key = "$($root.Hive)\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\$sub"
            try { $values = Get-ItemProperty -LiteralPath $key -ErrorAction Stop; foreach ($property in $values.PSObject.Properties) { if ($property.Name -notlike 'PS*' -and $property.Value -is [byte[]] -and $property.Value.Length) { $approved["$($root.Scope)|$($property.Name)"] = (($property.Value[0] -band 1) -eq 0) } } } catch {}
        }
        foreach ($runKey in "$($root.Hive)\Software\Microsoft\Windows\CurrentVersion\Run","$($root.Hive)\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run") {
            try {
                $values = Get-ItemProperty -LiteralPath $runKey -ErrorAction Stop
                foreach ($property in $values.PSObject.Properties) {
                    if ($property.Name -like 'PS*') { continue }
                    $enabled = $true; $id = "$($root.Scope)|$($property.Name)"; if ($approved.ContainsKey($id)) { $enabled = $approved[$id] }
                    [void]$entries.Add([pscustomobject]@{ Name = $property.Name; Scope = $root.Scope; Command = [string]$property.Value; Enabled = $enabled })
                }
            } catch {}
        }
    }
    $folders = @(@{ Path = (Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs\Startup'); Scope = 'Alle Benutzer' })
    if ($UserProfile) { $folders += @{ Path = (Join-Path $UserProfile 'AppData\Roaming\Microsoft\Windows\Start Menu\Programs\Startup'); Scope = 'Benutzer' } }
    foreach ($folder in $folders) {
        foreach ($file in @(Get-ChildItem -LiteralPath $folder.Path -File -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'desktop.ini' })) {
            $enabled = $true; $id = "$($folder.Scope)|$($file.Name)"; if ($approved.ContainsKey($id)) { $enabled = $approved[$id] }
            [void]$entries.Add([pscustomobject]@{ Name = $file.BaseName; Scope = $folder.Scope; Command = $file.FullName; Enabled = $enabled })
        }
    }
    # Rest einer Deinstallation? Programmdatei des Befehls existiert nicht mehr.
    foreach ($entry in $entries) {
        $command = [Environment]::ExpandEnvironmentVariables([string]$entry.Command).Trim()
        $exe = if ($command -match '^"([^"]+)"') { $Matches[1] } elseif ($command -match '^(.+?\.(exe|cmd|bat|lnk|vbs|ps1))(\s|$)') { $Matches[1] } else { ($command -split '\s+')[0] }
        $missing = $false
        if ($exe -and $exe -match '^[A-Za-z]:\\' -and -not (Test-Path -LiteralPath $exe)) { $missing = $true }
        if ([string]::IsNullOrWhiteSpace($command)) { $missing = $true }
        $entry | Add-Member -NotePropertyName Missing -NotePropertyValue $missing -Force
    }
    return $entries.ToArray()
}

function Get-WlanExtMemoryInfo {
    # Speicherverbrauch von WlanExt.exe (WLAN-Erweiterung des Herstellers). Anwenderberichte im Intel-Forum (Stand 12/2026,
    # von Intel nicht bestätigt): ab Treiberpaket 24.10 wächst der Prozess bei AX210/AX211 um ca. 75–90 MB/Std., auch mit 24.80.
    # Auffällig erst ab 500 MB und mindestens 30 MB/Std. über mindestens 2 Std. Laufzeit. $null, wenn der Prozess nicht läuft.
    $processes = @(Get-Process -Name WlanExt -ErrorAction SilentlyContinue)
    if (-not $processes.Count) { return $null }
    $privateMb = [Math]::Round((($processes | Measure-Object PrivateMemorySize64 -Sum).Sum) / 1MB)
    $start = $null
    foreach ($p in $processes) { try { if ($p.StartTime -and (-not $start -or $p.StartTime -lt $start)) { $start = $p.StartTime } } catch {} }
    if (-not $start) { try { $start = (Get-CimInstance Win32_OperatingSystem -ErrorAction Stop).LastBootUpTime } catch {} }
    $hours = if ($start) { [Math]::Max(0.01, ((Get-Date) - $start).TotalHours) } else { 0 }
    $rate = if ($hours -gt 0) { $privateMb / $hours } else { 0 }
    $adapter = ''; $driver = ''
    try {
        $wifi = Get-CimInstance Win32_PnPSignedDriver -Filter "DeviceClass='NET'" -ErrorAction Stop | Where-Object { [string]$_.DeviceName -match '(?i)Wi-?Fi|Wireless|WLAN' -and [string]$_.DeviceName -notmatch '(?i)Virtual|Direct' } | Select-Object -First 1
        if ($wifi) { $adapter = [string]$wifi.DeviceName; $driver = [string]$wifi.DriverVersion }
    } catch {}
    return [pscustomobject]@{
        PrivateMb = $privateMb; Hours = $hours; MbPerHour = $rate; Adapter = $adapter; DriverVersion = $driver
        Suspicious = ($privateMb -ge 500 -and $hours -ge 2 -and $rate -ge 30)
    }
}

function Invoke-PerformanceSummary {
    # Leistungsanalyse (nur lesend): sucht die typischen Ursachen langsamer Geräte und gibt sortierte Empfehlungen aus.
    Write-TaskLog 'Leistungsanalyse gestartet (nur lesend, es wird nichts geändert).'
    $recommendations = New-Object 'System.Collections.Generic.List[object]'
    $recommend = { param([int]$Priority,[string]$Text) [void]$recommendations.Add([pscustomobject]@{ Priority = $Priority; Text = $Text }) }
    $finding = { param([string]$Text) Write-TaskLog "BEFUND: $Text" }
    $os = $null; $isWin11 = $script:OsBuild -ge 22000

    # ---- System, Laufzeit seit dem letzten echten Neustart
    try {
        $os = Get-CimInstance Win32_OperatingSystem -ErrorAction Stop
        $uptime = (Get-Date) - $os.LastBootUpTime
        & $finding ("{0}, Build {1}; läuft seit {2:N1} Tagen ohne Neustart (letzter Start {3:dd.MM.yyyy HH:mm})" -f $os.Caption, $os.BuildNumber, $uptime.TotalDays, $os.LastBootUpTime)
        $fastStartup = $false; try { $fastStartup = ([int](Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' -ErrorAction Stop).HiberbootEnabled -eq 1) } catch {}
        if ($uptime.TotalDays -ge 7) { & $recommend 3 ("Seit {0:N0} Tagen kein echter Neustart{1}: einmal 'Neu starten' wählen (Herunterfahren genügt bei aktivem Schnellstart nicht)." -f $uptime.TotalDays, $(if ($fastStartup) { ' (Schnellstart aktiv)' } else { '' })) }
    } catch { Write-TaskLog ("Systemdaten nicht lesbar: {0}" -f $_.Exception.Message) }
    if ((Test-Path -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') -or (Test-Path -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired')) {
        & $finding 'Ein Neustart für Updates steht aus.'; & $recommend 2 'Ausstehende Updates: neu starten – halb installierte Updates bremsen das System (TrustedInstaller/TiWorker).'
    }

    # ---- CPU: Auslastung über 5 Sekunden und die größten Verbraucher (nach Programm zusammengefasst)
    try {
        $cpu = Get-CimInstance Win32_Processor -ErrorAction Stop | Select-Object -First 1
        $before = @{}; foreach ($process in @(Get-Process -ErrorAction SilentlyContinue)) { try { $before[$process.Id] = $process.TotalProcessorTime.TotalMilliseconds } catch {} }
        $samples = @(); for ($i = 0; $i -lt 5; $i++) { try { $samples += [int](Get-CimInstance Win32_PerfFormattedData_PerfOS_Processor -Filter "Name='_Total'" -ErrorAction Stop).PercentProcessorTime } catch {}; Start-Sleep -Seconds 1 }
        $load = if ($samples.Count) { [Math]::Round(($samples | Measure-Object -Average).Average) } else { $null }
        Write-TaskLog ("CPU {0} ({1} Kerne/{2} Threads): Auslastung {3}% (Mittel über 5 s)" -f $cpu.Name.Trim(), $cpu.NumberOfCores, $cpu.NumberOfLogicalProcessors, $load)
        $usage = @{}
        foreach ($process in @(Get-Process -ErrorAction SilentlyContinue)) { try { if ($before.ContainsKey($process.Id)) { $delta = $process.TotalProcessorTime.TotalMilliseconds - $before[$process.Id]; if ($delta -gt 0) { $usage[$process.ProcessName] = [double]$usage[$process.ProcessName] + $delta } } } catch {} }
        $elapsed = 5000.0 * [Math]::Max(1, $cpu.NumberOfLogicalProcessors)
        foreach ($entry in ($usage.GetEnumerator() | Sort-Object Value -Descending | Select-Object -First 5)) { if ($entry.Value / $elapsed -ge 0.02) { Write-TaskLog ("CPU-Verbraucher {0}: {1:N0}%" -f $entry.Key, ($entry.Value / $elapsed * 100)) } }
        if ($null -ne $load -and $load -ge 80) {
            $top = ($usage.GetEnumerator() | Sort-Object Value -Descending | Select-Object -First 1)
            & $recommend 2 ("CPU dauerhaft ausgelastet ({0}%){1}: Verursacher prüfen (Virenscan, Updates, Malware – AdwCleaner/Emsisoft)." -f $load, $(if ($top) { ", vor allem $($top.Key)" } else { '' }))
        }
    } catch { Write-TaskLog ("CPU-Messung nicht möglich: {0}" -f $_.Exception.Message) }
    if ($isWin11) { Invoke-Windows11TpmCheck -Recommend $recommend }   # Windows 11 ohne TPM: svchost-Last seit KB5132061

    # ---- Arbeitsspeicher
    try {
        $totalGb = [Math]::Round($os.TotalVisibleMemorySize / 1MB, 1); $freeGb = [Math]::Round($os.FreePhysicalMemory / 1MB, 1)
        $usedPercent = [Math]::Round((1 - $os.FreePhysicalMemory / $os.TotalVisibleMemorySize) * 100)
        Write-TaskLog ("Arbeitsspeicher frei: {0:N1} GB von {1:N1} GB (belegt {2}%)" -f $freeGb, $totalGb, $usedPercent)
        $commitPercent = [Math]::Round((1 - $os.FreeVirtualMemory / $os.TotalVirtualMemorySize) * 100)
        foreach ($pageFile in @(Get-CimInstance Win32_PageFileUsage -ErrorAction SilentlyContinue)) { & $finding ("Auslagerungsdatei {0}: {1} MB von {2} MB genutzt (Höchstwert {3} MB)" -f $pageFile.Name, $pageFile.CurrentUsage, $pageFile.AllocatedBaseSize, $pageFile.PeakUsage) }
        $minimum = if ($isWin11) { 8 } else { 4 }
        if ($totalGb -lt ($minimum - 0.5)) { & $recommend 1 ("Nur {0} GB Arbeitsspeicher – für {1} zu wenig (empfohlen mindestens {2} GB, besser 16 GB): RAM aufrüsten." -f $totalGb, $(if ($isWin11) { 'Windows 11' } else { 'Windows 10' }), $minimum) }
        elseif ($usedPercent -ge 85 -or $commitPercent -ge 90) { & $recommend 2 ("Arbeitsspeicher zu {0}% belegt (zugesicherter Speicher {1}%): Autostart/Hintergrundprogramme reduzieren oder RAM aufrüsten." -f $usedPercent, $commitPercent) }
        $groups = @(Get-Process -ErrorAction SilentlyContinue | Group-Object ProcessName | ForEach-Object { [pscustomobject]@{ Name = $_.Name; Count = $_.Count; Bytes = ($_.Group | Measure-Object WorkingSet64 -Sum).Sum } } | Sort-Object Bytes -Descending | Select-Object -First 10)
        foreach ($group in $groups) { Write-TaskLog ("Prozess {0}: {1:N0} MB RAM{2}" -f $group.Name, ($group.Bytes / 1MB), $(if ($group.Count -gt 1) { " ($($group.Count) Instanzen)" } else { '' })) }
    } catch { Write-TaskLog ("Arbeitsspeicher nicht auswertbar: {0}" -f $_.Exception.Message) }
    try {
        $wlanLeak = Get-WlanExtMemoryInfo
        if ($wlanLeak) {
            Write-TaskLog ("WLAN-Hilfsprozess WlanExt.exe: {0:N0} MB privater Speicher, läuft seit {1:N1} Std. (ca. {2:N0} MB/Std.){3}" -f $wlanLeak.PrivateMb, $wlanLeak.Hours, $wlanLeak.MbPerHour, $(if ($wlanLeak.Adapter) { "; $($wlanLeak.Adapter), Treiber $($wlanLeak.DriverVersion)" } else { '' }))
            if ($wlanLeak.Suspicious) {
                & $finding ("WlanExt.exe belegt {0:N0} MB und wächst (ca. {1:N0} MB/Std.)" -f $wlanLeak.PrivateMb, $wlanLeak.MbPerHour)
                & $recommend 3 ("WLAN-Hilfsprozess WlanExt.exe belegt {0:N0} MB (ca. {1:N0} MB pro Stunde): passt zum gemeldeten, von Intel nicht bestätigten Speicherverlust der Intel-WLAN-Treiber ab Paket 24.10 (AX210/AX211, laut Berichten auch 24.80). Neustart hilft vorübergehend; WLAN-Treiber des Geräteherstellers installieren und nach einigen Stunden erneut messen – kein pauschales Downgrade ohne reproduzierbaren Anstieg." -f $wlanLeak.PrivateMb, $wlanLeak.MbPerHour)
            }
        }
    } catch {}

    # ---- Datenträger: HDD als Systemlaufwerk ist die häufigste Ursache
    try {
        $systemDisk = Get-Partition -DriveLetter $env:SystemDrive.TrimEnd(':') -ErrorAction Stop | Select-Object -First 1 | Get-Disk -ErrorAction Stop
        $physical = Get-PhysicalDisk -ErrorAction Stop | Where-Object { [string]$_.DeviceId -eq [string]$systemDisk.Number } | Select-Object -First 1
        $media = if ($physical) { [string]$physical.MediaType } else { 'Unspecified' }
        & $finding ("Systemlaufwerk {0}: {1} ({2}, {3}, Zustand {4})" -f $env:SystemDrive, $systemDisk.FriendlyName, $media, $systemDisk.BusType, $(if ($physical) { $physical.HealthStatus } else { '?' }))
        if ($media -eq 'HDD') { & $recommend 1 'Windows liegt auf einer Festplatte (HDD): Der Umstieg auf eine SSD bringt mit Abstand den größten Geschwindigkeitsgewinn (Klonen auf SSD).' }
        elseif ($physical -and [string]$physical.HealthStatus -ne 'Healthy') { & $recommend 1 ("Systemdatenträger meldet Zustand {0}: Daten sichern, SMART prüfen (Systemdiagnose)." -f $physical.HealthStatus) }
    } catch { Write-TaskLog ("Systemdatenträger nicht ermittelbar: {0}" -f $_.Exception.Message) }
    try {
        foreach ($disk in @(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' -ErrorAction Stop | Where-Object { Test-InternalDriveLetter $_.DeviceID })) {
            Write-TaskLog ("Laufwerk {0}: {1:N1} GB frei von {2:N1} GB" -f $disk.DeviceID, ($disk.FreeSpace / 1GB), ($disk.Size / 1GB))
            if ($disk.DeviceID -eq $env:SystemDrive -and $disk.Size) {
                $freePercent = $disk.FreeSpace / $disk.Size * 100
                $bigText = ''
                if ($disk.FreeSpace -lt 50GB -or $freePercent -lt 25) { try { $bigText = Invoke-LargestFoldersReport } catch { Write-TaskLog ("Größte Ordner nicht ermittelbar: {0}" -f $_.Exception.Message) } }
                if ($disk.FreeSpace -lt 15GB -or $freePercent -lt 10) { & $recommend 2 ("Systemlaufwerk fast voll ({0:N1} GB frei): Temp bereinigen, Downloads/alte Daten auslagern; unter 10–15 GB werden Windows und Updates deutlich langsamer.{1}" -f ($disk.FreeSpace / 1GB), $(if ($bigText) { ' ' + $bigText + '.' } else { '' })) }
            }
        }
        $user = Get-TaskUser
        $tempBytes = (Get-FolderSizeBytes (Join-Path $user.ProfilePath 'AppData\Local\Temp')) + (Get-FolderSizeBytes (Join-Path $env:WINDIR 'Temp'))
        & $finding ("Temporäre Dateien (Benutzer-Temp + Windows-Temp): {0:N0} MB" -f ($tempBytes / 1MB))
        if ($tempBytes -gt 2GB) { & $recommend 4 ("{0:N1} GB temporäre Dateien: 'Bereinigung (Temp & Caches)' ausführen." -f ($tempBytes / 1GB)) }
    } catch {}

    # ---- Startdauer laut Windows-Messung (Diagnostics-Performance) und namentliche Bremsen
    try {
        $bootEvents = @(Get-WinEvent -FilterHashtable @{ LogName = 'Microsoft-Windows-Diagnostics-Performance/Operational'; Id = 100 } -MaxEvents 5 -ErrorAction Stop)
        $bootTimes = @(foreach ($bootEvent in $bootEvents) { $data = @{}; foreach ($node in ([xml]$bootEvent.ToXml()).Event.EventData.Data) { $data[[string]$node.Name] = [string]$node.'#text' }; [pscustomobject]@{ Time = $bootEvent.TimeCreated; Seconds = [Math]::Round([double]$data['BootTime'] / 1000) } })
        if ($bootTimes.Count) {
            & $finding ("Startdauer laut Windows (letzte {0} Starts): {1} Sekunden" -f $bootTimes.Count, (($bootTimes | ForEach-Object { $_.Seconds }) -join ', '))
            $median = ($bootTimes | Sort-Object Seconds | Select-Object -Index ([int][Math]::Floor($bootTimes.Count / 2))).Seconds
            if ($median -ge 90) { & $recommend 2 ("Windows braucht typischerweise {0} Sekunden zum Start: Autostart ausdünnen und die unten genannten Bremsen prüfen." -f $median) }
        }
        $slow = @(Get-WinEvent -FilterHashtable @{ LogName = 'Microsoft-Windows-Diagnostics-Performance/Operational'; Id = 101,102,103,106,109; StartTime = (Get-Date).AddDays(-30) } -MaxEvents 300 -ErrorAction SilentlyContinue)
        $culprits = @(foreach ($slowEvent in $slow) {
            $data = @{}; foreach ($node in ([xml]$slowEvent.ToXml()).Event.EventData.Data) { $data[[string]$node.Name] = [string]$node.'#text' }
            $name = @($data['FriendlyName'], $data['Name'], $data['FileName']) | Where-Object { $_ } | Select-Object -First 1
            $kind = switch ($slowEvent.Id) { 101 { 'Programm' } 102 { 'Treiber' } 103 { 'Dienst' } 106 { 'Hintergrundoptimierung' } 109 { 'Gerät' } }
            [pscustomobject]@{ Kind = $kind; Name = $name; Ms = [double]$data['DegradationTime']; Files = @(@($data['Name'], $data['FileName']) | Where-Object { $_ }) }
        })
        # Windows zählt auch Programme, die kurz nach dem Anmelden von Hand gestartet wurden (Spiel
        # 'Trollheim Gnomes' über Steam). "Aus dem Autostart nehmen" nur, wenn das Programm aktiv im Autostart steht.
        $autoOn = $null; try { $autoUser = Get-TaskUser; $autoOn = @(Get-AutostartEntries -UserSid $autoUser.Sid -UserProfile $autoUser.ProfilePath | Where-Object { $_.Enabled }) } catch {}
        foreach ($group in ($culprits | Where-Object { $_.Name } | Group-Object Kind, Name | Sort-Object { ($_.Group | Measure-Object Ms -Sum).Sum } -Descending | Select-Object -First 8)) {
            $notAuto = $group.Group[0].Kind -eq 'Programm' -and $null -ne $autoOn -and -not (Test-InAutostart -Name $group.Group[0].Name -Files @($group.Group | ForEach-Object { $_.Files }) -Entries $autoOn)
            & $finding (("Bremst den Start: {0} '{1}' – {2}x in 30 Tagen, zusammen {3:N0} s Verzögerung" -f $group.Group[0].Kind, $group.Group[0].Name, $group.Count, (($group.Group | Measure-Object Ms -Sum).Sum / 1000)) + $(if ($notAuto) { ' – nicht im Autostart (kurz nach dem Anmelden gestartet bzw. Autostart inzwischen aus)' } else { '' }))
            if ($notAuto) { continue }
            $delaySeconds = ($group.Group | Measure-Object Ms -Sum).Sum / 1000
            if ($delaySeconds -ge 60 -and $group.Group[0].Name -notmatch '(?i)Defender|MsMpEng|Antimalware|Windows Modules Installer|TiWorker|Hostprozess|svchost|Telemetry') { & $recommend 4 ("{0} '{1}' verzögerte den Start in 30 Tagen um {2:N0} s: aus dem Autostart nehmen, aktualisieren oder deinstallieren, falls nicht benötigt." -f $group.Group[0].Kind, $group.Group[0].Name, $delaySeconds) }
        }
    } catch { Write-TaskLog ("Startmessung (Diagnostics-Performance) nicht verfügbar: {0}" -f $_.Exception.Message) }

    # ---- Autostart
    try {
        $user = Get-TaskUser
        $autostart = @(Get-AutostartEntries -UserSid $user.Sid -UserProfile $user.ProfilePath)
        $active = @($autostart | Where-Object { $_.Enabled })
        & $finding ("Autostart: {0} aktive Einträge ({1} deaktiviert)" -f $active.Count, ($autostart.Count - $active.Count))
        foreach ($entry in $active) { Write-TaskLog ("Autostart aktiv ({0}): {1} = {2}{3}" -f $entry.Scope, $entry.Name, $(if ($entry.Command.Length -gt 120) { $entry.Command.Substring(0,120) + '…' } else { $entry.Command }), $(if ($entry.Missing) { '  [Datei fehlt – Rest einer Deinstallation]' } else { '' })) }
        $orphans = @($active | Where-Object { $_.Missing })
        if ($orphans.Count) {
            & $finding ("Autostart-Reste (Programmdatei fehlt): {0}" -f (($orphans | ForEach-Object { $_.Name }) -join ', '))
            & $recommend 4 ("{0} Autostart-Eintrag/-Einträge zeigen auf gelöschte Programme ({1}): im Task-Manager (Autostart) deaktivieren bzw. Reste mit dem Entfernungstool des Herstellers beseitigen." -f $orphans.Count, (($orphans | ForEach-Object { $_.Name }) -join ', '))
        }
        if ($active.Count -ge 12) { & $recommend 3 ("{0} Programme starten automatisch: im Task-Manager (Registerkarte Autostart) Unnötiges deaktivieren (Updater, Herstellertools, Messenger)." -f $active.Count) }
    } catch { Write-TaskLog ("Autostart nicht lesbar: {0}" -f $_.Exception.Message) }

    # ---- Virenschutz: zwei aktive Scanner bremsen sich gegenseitig
    try {
        $products = @(Get-CimInstance -Namespace 'root/SecurityCenter2' -ClassName AntiVirusProduct -ErrorAction Stop)
        # Rest einer Deinstallation: im Sicherheitscenter noch registriert, Programmdatei fehlt (McAfee).
        foreach ($product in $products) {
            $exe = [Environment]::ExpandEnvironmentVariables([string]$product.pathToSignedProductExe)
            $remnant = ($exe -and $exe -match '^[A-Za-z]:\\' -and -not (Test-Path -LiteralPath $exe)) -and [string]$product.displayName -notmatch '(?i)Windows Defender|Microsoft Defender'
            $product | Add-Member -NotePropertyName Remnant -NotePropertyValue $remnant -Force
        }
        $activeAv = @($products | Where-Object { (([int]$_.productState -shr 12) -band 0xF) -eq 1 -and -not $_.Remnant })
        & $finding ("Virenschutz: {0}" -f (($products | ForEach-Object { '{0} ({1})' -f $_.displayName, $(if ($_.Remnant) { 'REST einer Deinstallation – Programmdatei fehlt' } elseif ((([int]$_.productState -shr 12) -band 0xF) -eq 1) { 'aktiv' } else { 'inaktiv' }) }) -join ', '))
        $remnants = @($products | Where-Object { $_.Remnant })
        if ($remnants.Count) { & $recommend 3 ("Reste deinstallierter Virenscanner ({0}): mit dem Entfernungstool des Herstellers beseitigen (z. B. MCPR für McAfee, Avast Clear, AVG Clear, Norton Remove and Reinstall), danach Windows Defender prüfen." -f (($remnants | ForEach-Object { $_.displayName }) -join ', ')) }
        if ($activeAv.Count -gt 1) { & $recommend 2 ("Mehrere Virenscanner gleichzeitig aktiv ({0}): nur einen behalten, die anderen deinstallieren." -f (($activeAv | ForEach-Object { $_.displayName }) -join ', ')) }
    } catch { Write-TaskLog 'Virenschutz-Status nicht lesbar (Windows Server oder Sicherheitscenter nicht verfügbar).' }
    $subscriptionSoftware = @(Invoke-SubscriptionSoftwareCheck)
    if ($subscriptionSoftware.Count) { & $recommend 5 (Get-SubscriptionRecommendation $subscriptionSoftware) }

    # ---- Energie: Energiesparplan und CPU-Drosselung
    try {
        $scheme = (Get-NativeOutput (Get-WindowsToolPath 'powercfg.exe') @('/getactivescheme')) -join ' '
        & $finding ("Energieplan: {0}" -f (($scheme -replace '^[^:]*:\s*','') -replace '\s+',' ').Trim())
        if ($scheme -match '(?i)a1841308-3541-4fab-bc81-f71556f20b4a') { & $recommend 2 "Energieplan 'Energiesparmodus' drosselt die CPU: auf 'Ausbalanciert' umstellen (Systemsteuerung > Energieoptionen)." }
        $throttle = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-Processor-Power'; Id = 37; StartTime = (Get-Date).AddDays(-7) } -MaxEvents 200 -ErrorAction SilentlyContinue)
        if ($throttle.Count) {
            & $finding ("CPU-Drosselung durch die Firmware: {0}x in 7 Tagen (Ereignis 37)" -f $throttle.Count)
            & $recommend 2 'Die Firmware drosselt die CPU (Temperatur/Stromversorgung): Lüfter/Kühlkörper reinigen, Wärmeleitpaste, Netzteil bzw. Akku/Ladegerät prüfen; Temperaturen mit HWMonitor kontrollieren.'
        }
    } catch {}

    # ---- Datenträgerzustand
    try { Get-PhysicalDisk -ErrorAction Stop | Where-Object { [string]$_.BusType -notin $script:ExternalBusTypes } | ForEach-Object { Write-TaskLog ("Datenträger {0}: {1}; Bus {2}; Zustand {3}; Status {4}" -f $_.FriendlyName, $_.MediaType, $_.BusType, $_.HealthStatus, ($_.OperationalStatus -join ', ')) } } catch { Write-TaskLog 'Datenträgerzustand über den Storage-Anbieter nicht verfügbar.' }

    # ---- Ergebnis
    Complete-Recommendations -List $recommendations -NoneText 'Keine typische Bremse gefunden. Weitere Ansätze: Malware-Prüfung (AdwCleaner/Emsisoft), Browser-Erweiterungen, Temperaturen unter Last (HeavyLoad + HWMonitor).'
    Write-TaskLog 'Hinweis: CPU- und Speicherwerte sind Messungen während der Analyse; Temperaturen zeigt HWMonitor.'
}

function Remove-OldTemporaryFiles {
    # Entfernt Dateien, die älter als $Days Tage sind (0 = alle), und danach leere Unterordner. Rückgabe: freigegebene Bytes.
    # Getestet: Get-ChildItem -Recurse folgt in PS 5.1 keinen Verzeichnis-Junctions; reparse-markierte Dateien werden zusätzlich ausgelassen.
    param([Parameter(Mandatory=$true)][string]$Path,[int]$Days = 7,[switch]$Quiet)
    if (-not (Test-Path -LiteralPath $Path -PathType Container)) { Write-TaskLog "Ordner nicht gefunden: $Path"; return [int64]0 }
    $cutoff = (Get-Date).AddDays(-$Days)
    $files = @(Get-ChildItem -LiteralPath $Path -Force -Recurse -File -ErrorAction SilentlyContinue |
        Where-Object { ($Days -le 0 -or $_.LastWriteTime -lt $cutoff) -and -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) })
    $removed = 0; $skipped = 0; [int64]$freed = 0
    foreach ($file in $files) {
        try { $size = $file.Length; Remove-Item -LiteralPath $file.FullName -Force -ErrorAction Stop; $removed++; $freed += $size }
        catch { $skipped++; if ($skipped -le 20) { Write-TaskLog ("Übersprungen: {0} ({1})" -f $file.FullName, $_.Exception.Message) } }
    }
    if ($skipped -gt 20) { Write-TaskLog ("… und {0} weitere übersprungene Dateien (in Benutzung)." -f ($skipped - 20)) }
    # Leere Unterordner entfernen (tiefste zuerst; Junctions/Reparse-Ordner nie anfassen).
    $emptyRemoved = 0
    foreach ($folder in @(Get-ChildItem -LiteralPath $Path -Force -Recurse -Directory -ErrorAction SilentlyContinue | Where-Object { -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) } | Sort-Object { $_.FullName.Length } -Descending)) {
        try { if (-not @(Get-ChildItem -LiteralPath $folder.FullName -Force -ErrorAction Stop).Count -and ($Days -le 0 -or $folder.LastWriteTime -lt $cutoff)) { Remove-Item -LiteralPath $folder.FullName -Force -ErrorAction Stop; $emptyRemoved++ } } catch {}
    }
    $ageText = if ($Days -le 0) { 'alle' } else { "älter als $Days Tage" }
    # -Quiet: Einzelordner (Caches) nur ins Protokoll, nicht in den Sitzungsbericht (dort steht die Summe je Bereich).
    Write-TaskLog ("{6}{0}: {1} Dateien ({2}) entfernt, {3:N0} MB frei geworden; {4} übersprungen; {5} leere Ordner entfernt." -f $Path, $removed, $ageText, ($freed / 1MB), $skipped, $emptyRemoved, $(if ($Quiet) { 'Bereinigt: ' } else { '' }))
    return $freed
}

# ---------------------------------------------------------------------------
# Bereinigung. NIE bereinigt werden (bewusst, bitte nicht "nachrüsten"):
#   C:\Windows\Installer    – ohne ihn funktionieren Deinstallation/Reparatur vieler Programme nicht mehr
#   WinSxS von Hand, DISM /ResetBase – macht installierte Updates unentfernbar ("Kumulatives Update entfernen" ginge nicht mehr)
#   alte Treiber im DriverStore, Wiederherstellungspunkte, Prefetch (Startbeschleunigung), Schriftarten-Cache, Auslagerungsdatei
# ---------------------------------------------------------------------------

function Remove-FolderTree {
    # Entfernt einen Ordner samt Inhalt, auch wenn er TrustedInstaller gehört (Windows.old, $Windows.~BT). Rückgabe: freigegebene Bytes.
    param([Parameter(Mandatory=$true)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return [int64]0 }
    $before = Get-FolderSizeBytes $Path
    $icacls = Get-WindowsToolPath 'icacls.exe'
    # Besitz und Vollzugriff für die Administratoren (SID, sprachunabhängig), danach löschen.
    [void](Invoke-NativeCommand $icacls @($Path,'/setowner','*S-1-5-32-544','/T','/C','/Q') "Besitz übernehmen: $Path" -NoIssue)
    [void](Invoke-NativeCommand $icacls @($Path,'/grant','*S-1-5-32-544:F','/T','/C','/Q') "Zugriff erteilen: $Path" -NoIssue)
    [void](Invoke-NativeCommand (Join-Path $env:WINDIR 'System32\cmd.exe') @('/c','rd','/s','/q',$Path) "Ordner löschen: $Path" -NoIssue)
    $after = Get-FolderSizeBytes $Path
    if (Test-Path -LiteralPath $Path) { Write-TaskLog ("{0} konnte nicht vollständig entfernt werden (Rest {1:N0} MB, Dateien in Benutzung)." -f $Path, ($after / 1MB)) }
    return [int64][Math]::Max([int64]0, $before - $after)
}

function Invoke-UserTempCleanup {
    # Benutzer-Temp und Caches des angemeldeten Benutzers. Alles hier wird bei Bedarf neu aufgebaut.
    # -Temp: Temp-Dateien, Programm-/Grafik-Caches, Miniaturansichten; -Browser: Browser-Caches. -NoSummary: Summe meldet der Aufrufer.
    param([Parameter(Mandatory=$true)]$User,[bool]$Temp=$true,[bool]$Browser=$true,[switch]$NoSummary)
    $local = Join-Path $User.ProfilePath 'AppData\Local'; $localLow = Join-Path $User.ProfilePath 'AppData\LocalLow'
    [int64]$total = 0
    if ($Temp) {
    $total += Remove-OldTemporaryFiles -Path (Join-Path $local 'Temp')
    Write-TaskLog 'Caches (werden bei Bedarf automatisch neu aufgebaut):'
    # Programm-Absturzabbilder (CrashDumps) sind Diagnosedaten -> nicht hier, sondern nur mit der Option "dumps" (Bereinigung).
    foreach ($cache in @('Microsoft\Windows\INetCache','D3DSCache','NVIDIA\DXCache','NVIDIA\GLCache','AMD\DxCache','AMD\DxcCache','AMD\GLCache','AMD\VkCache')) {
        $path = Join-Path $local $cache; if (Test-Path -LiteralPath $path) { $total += Remove-OldTemporaryFiles -Path $path -Days 0 -Quiet }
    }
    foreach ($cache in @('NVIDIA\PerDriverVersion\DXCache','NVIDIA\PerDriverVersion\GLCache','Intel\ShaderCache')) {
        $path = Join-Path $localLow $cache; if (Test-Path -LiteralPath $path) { $total += Remove-OldTemporaryFiles -Path $path -Days 0 -Quiet }
    }
    # Miniaturansichten/Symbol-Cache: Explorer sperrt einen Teil; gesperrte Dateien werden übersprungen.
    $explorerCache = Join-Path $local 'Microsoft\Windows\Explorer'
    [int64]$thumbs = 0; $thumbCount = 0
    foreach ($file in @(Get-ChildItem -LiteralPath $explorerCache -File -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -like 'thumbcache_*.db' -or $_.Name -like 'iconcache_*.db' })) {
        try { $size = $file.Length; Remove-Item -LiteralPath $file.FullName -Force -ErrorAction Stop; $thumbs += $size; $thumbCount++ } catch {}
    }
    Write-TaskLog ("Miniaturansichten-Cache: {0} Dateien, {1:N0} MB frei geworden (in Benutzung befindliche übersprungen)." -f $thumbCount, ($thumbs / 1MB)); $total += $thumbs
    }
    if ($Browser) {
    # Browser-Caches: nur Cache-Ordner (Anmeldungen, Cookies, Lesezeichen bleiben). Laufende Browser werden übersprungen.
    $cacheNames = @('Cache','Code Cache','GPUCache','GrShaderCache','ShaderCache','DawnCache','DawnGraphiteCache','DawnWebGPUCache','cache2','startupCache','CacheStorage','Crashpad')
    $browserProcesses = @{ 'Google Chrome'='chrome'; 'Microsoft Edge'='msedge'; 'Brave'='brave'; 'Vivaldi'='vivaldi'; 'Mozilla Firefox'='firefox'; 'Opera'='opera'; 'Opera GX'='opera' }
    foreach ($mapping in (Get-BrowserProfileMappings)) {
        $roots = @(Join-Path $local $mapping.SubPath) | Where-Object { Test-Path -LiteralPath $_ }
        if (-not $roots.Count) { continue }
        if (Get-Process -Name $browserProcesses[$mapping.Name] -ErrorAction SilentlyContinue) { Write-TaskLog ("{0} ist geöffnet (bei Edge evtl. im Hintergrund/Start-Boost) – Cache übersprungen. Browser schließen und Bereinigung wiederholen." -f $mapping.Name); continue }
        [int64]$browserFreed = 0
        foreach ($root in $roots) {
            foreach ($folder in @(Get-ChildItem -LiteralPath $root -Directory -Force -Recurse -Depth 4 -ErrorAction SilentlyContinue | Where-Object { $_.Name -in $cacheNames -and -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) })) {
                if ($folder.Name -eq 'CacheStorage' -and $folder.Parent.Name -ne 'Service Worker') { continue }
                if (@($cacheNames | Where-Object { $folder.FullName -match ('\\' + [regex]::Escape($_) + '\\') }).Count) { continue }   # schon im übergeordneten Cache enthalten
                $browserFreed += Remove-OldTemporaryFiles -Path $folder.FullName -Days 0 -Quiet
            }
        }
        Write-TaskLog ("Browser-Cache {0}: {1:N0} MB frei geworden." -f $mapping.Name, ($browserFreed / 1MB)); $total += $browserFreed
    }
    }
    $script:CleanupFreed += $total
    if (-not $NoSummary) { Write-TaskLog ("Bereinigung abgeschlossen: insgesamt {0:N0} MB frei geworden." -f ($total / 1MB)) }
}

function Get-SetupFolderKeepReason {
    # Warum $Windows.~BT bzw. $Windows.~WS erhalten bleiben muss ('' = darf gelöscht werden). Ein vorbereitetes Upgrade wartet
    # ohne laufendes Setup und ohne Windows.old auf den Neustart; wird der Ordner dann gelöscht, scheitert das Upgrade.
    param([Parameter(Mandatory=$true)][string]$Path,[bool]$SetupRunning,[bool]$RebootPending,[int]$Days = 30)
    if ($SetupRunning) { return 'Ein Windows-Setup läuft gerade.' }
    if ($RebootPending) { return 'Ein Update oder Upgrade wartet auf den Neustart.' }
    try {
        $limit = (Get-Date).AddDays(-$Days)
        $items = @(Get-Item -LiteralPath $Path -Force -ErrorAction Stop) + @(Get-ChildItem -LiteralPath $Path -Recurse -Force -ErrorAction SilentlyContinue)
        # Auch das Erstelldatum zählt: Entpackte Setup-Dateien behalten ihr altes Änderungsdatum.
        foreach ($item in $items) { if ($item.LastWriteTime -gt $limit -or $item.CreationTime -gt $limit) { return "In den letzten $Days Tagen benutzt, möglicherweise ein vorbereitetes Windows-Upgrade." } }
    } catch { return 'Alter nicht feststellbar.' }
    return ''
}

function Invoke-WindowsTempCleanup {
    # Windows-Temp, Übermittlungsoptimierung, Update-Download-Cache, Setup-Reste, Komponentenspeicher.
    # Optional (nur nach Rückfrage im Hauptfenster, -Option): windowsold, dumps, hiberfil.
    # Teile über -Options: wintemp (Windows-Temp, Fehlerberichte > 30 Tage, Setup-Reste), updatecache, components; fehlen alle drei, laufen alle drei.
    param([string]$Options = '',[switch]$NoSummary)
    $selected = @($Options -split ',' | ForEach-Object { $_.Trim().ToLowerInvariant() } | Where-Object { $_ })
    if (-not @($selected | Where-Object { $_ -in @('wintemp','updatecache','components','none') }).Count) { $selected += @('wintemp','updatecache','components') }
    [int64]$total = 0
    if ($selected -contains 'wintemp') {
        $total += Remove-OldTemporaryFiles -Path (Join-Path $env:WINDIR 'Temp')
        # Windows-Fehlerberichte nur, wenn älter als 30 Tage (jüngere sind Diagnosegrundlage).
        foreach ($werFolder in 'ReportArchive','ReportQueue','Temp') { $total += Remove-OldTemporaryFiles -Path (Join-Path $env:ProgramData "Microsoft\Windows\WER\$werFolder") -Days 30 -Quiet }
    }
    # LiveKernelReports (Grafik-/Treiber-Hänger) sind Diagnosedaten -> nur mit der Option "dumps" (Rückfrage im Hauptfenster).
    if ($selected -contains 'updatecache') { try {
        $doCache = Join-Path $env:WINDIR 'ServiceProfiles\NetworkService\AppData\Local\Microsoft\Windows\DeliveryOptimization\Cache'
        $before = Get-FolderSizeBytes $doCache
        if (Get-Command Delete-DeliveryOptimizationCache -ErrorAction SilentlyContinue) { Delete-DeliveryOptimizationCache -Force -ErrorAction Stop }
        $freedDo = [Math]::Max([int64]0, $before - (Get-FolderSizeBytes $doCache)); $total += $freedDo
        Write-TaskLog ("Übermittlungsoptimierung (Update-Verteilung im Netz): Cache geleert, {0:N0} MB frei geworden." -f ($freedDo / 1MB))
    } catch { Write-TaskLog ("Cache der Übermittlungsoptimierung nicht geleert: {0}" -f $_.Exception.Message) } }
    # Update-Download-Cache nur, wenn kein Update auf einen Neustart wartet (dann werden die Dateien noch gebraucht).
    $download = Join-Path $env:WINDIR 'SoftwareDistribution\Download'
    $rebootPending = (Test-Path -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') -or (Test-Path -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') -or (Test-Path -LiteralPath (Join-Path $env:WINDIR 'WinSxS\pending.xml'))
    if ($rebootPending -and ($selected -contains 'updatecache' -or $selected -contains 'components')) { Write-TaskLog 'Update-Download-Cache und Komponentenspeicher übersprungen: Ein Update wartet auf den Neustart. Nach dem Neustart erneut bereinigen.' }
    elseif (-not $rebootPending) {
        if ($selected -contains 'updatecache' -and (Test-Path -LiteralPath $download)) {
            Stop-UpdateServices
            try { $total += Remove-OldTemporaryFiles -Path $download -Days 0 }
            finally { foreach ($serviceName in @('cryptsvc','bits','wuauserv')) { try { Start-Service -Name $serviceName -ErrorAction Stop } catch { Write-TaskLog ("Dienst {0} nicht gestartet (startet bei Bedarf selbst): {1}" -f $serviceName, $_.Exception.Message) } } }
            Write-TaskLog 'Update-Download-Cache geleert; Windows lädt benötigte Updates bei Bedarf neu.'
        }
        # Ersetzte Update-Altstände entfernen (das aktuelle Update bleibt deinstallierbar; bewusst KEIN /ResetBase).
        if ($selected -contains 'components') {
        $freeBefore = ([IO.DriveInfo]::new($env:SystemDrive)).AvailableFreeSpace
        [void](Invoke-NativeCommand (Get-WindowsToolPath 'Dism.exe') @('/Online','/Cleanup-Image','/StartComponentCleanup') 'DISM Komponentenspeicher bereinigen' -SuccessCodes 0,3010)
        $freedComponents = [Math]::Max([int64]0, ([IO.DriveInfo]::new($env:SystemDrive)).AvailableFreeSpace - $freeBefore); $total += $freedComponents
        Write-TaskLog ("Komponentenspeicher bereinigt: ca. {0:N0} MB frei geworden." -f ($freedComponents / 1MB))
        }
    }
    # Setup-Reste: nur ohne laufendes/wartendes Setup und nur, wenn sie alt sind; mit Windows.old zusätzlich nur mit der Windows.old-Option.
    $setupRunning = [bool](Get-Process -Name 'SetupHost','setupprep','SetupPlatform','WindowsUpdateBox' -ErrorAction SilentlyContinue)
    $windowsOld = Join-Path $env:SystemDrive 'Windows.old'
    foreach ($leftover in @(if ($selected -contains 'wintemp' -or $selected -contains 'windowsold') { '$Windows.~BT','$Windows.~WS' })) {
        $path = Join-Path ($env:SystemDrive + '\') $leftover
        if (-not (Test-Path -LiteralPath $path)) { continue }
        $keepReason = Get-SetupFolderKeepReason -Path $path -SetupRunning $setupRunning -RebootPending $rebootPending
        if ($keepReason) { Write-TaskLog "$path bleibt erhalten: $keepReason"; continue }
        if ((Test-Path -LiteralPath $windowsOld) -and $selected -notcontains 'windowsold') { Write-TaskLog "$path bleibt erhalten (gehört zur möglichen Rückkehr zur vorherigen Windows-Version)."; continue }
        $freed = Remove-FolderTree -Path $path; $total += $freed; Write-TaskLog ("Setup-Reste {0} entfernt: {1:N0} MB frei geworden." -f $path, ($freed / 1MB))
    }
    # ---- Optionen (nur nach ausdrücklicher Rückfrage)
    if ($selected -contains 'windowsold' -and (Test-Path -LiteralPath $windowsOld)) {
        if ($setupRunning) { Write-TaskLog 'Windows.old übersprungen: Ein Windows-Setup läuft gerade.' }
        else { $freed = Remove-FolderTree -Path $windowsOld; $total += $freed; Write-TaskLog ("Windows.old entfernt: {0:N0} MB frei geworden. Eine Rückkehr zur vorherigen Windows-Version ist nicht mehr möglich." -f ($freed / 1MB)) }
    }
    if ($selected -contains 'dumps') {
        [int64]$dumpFreed = 0
        $fullDump = Join-Path $env:WINDIR 'MEMORY.DMP'
        if (Test-Path -LiteralPath $fullDump -PathType Leaf) { try { $size = (Get-Item -LiteralPath $fullDump -Force).Length; Remove-Item -LiteralPath $fullDump -Force -ErrorAction Stop; $dumpFreed += $size } catch { Write-TaskLog ("MEMORY.DMP nicht gelöscht: {0}" -f $_.Exception.Message) } }
        $dumpFreed += Remove-OldTemporaryFiles -Path (Join-Path $env:WINDIR 'Minidump') -Days 0
        $dumpFreed += Remove-OldTemporaryFiles -Path (Join-Path $env:WINDIR 'LiveKernelReports') -Days 0
        try { $taskUser = Get-TaskUser; $crash = Join-Path $taskUser.ProfilePath 'AppData\Local\CrashDumps'; if (Test-Path -LiteralPath $crash) { $dumpFreed += Remove-OldTemporaryFiles -Path $crash -Days 0 -Quiet } } catch {}
        $total += $dumpFreed; Write-TaskLog ("Speicherabbilder (Bluescreens, Kernel-Berichte, Programm-Abstürze) entfernt: {0:N0} MB frei geworden." -f ($dumpFreed / 1MB))
    }
    if ($selected -contains 'hiberfil') {
        $hiberfil = Join-Path $env:SystemDrive 'hiberfil.sys'
        $size = 0; try { $size = (Get-Item -LiteralPath $hiberfil -Force -ErrorAction Stop).Length } catch {}
        if ((Invoke-NativeCommand (Get-WindowsToolPath 'powercfg.exe') @('/hibernate','off') 'Ruhezustand ausschalten') -eq 0) {
            $total += $size; Write-TaskLog ("Ruhezustand ausgeschaltet, hiberfil.sys entfernt: {0:N0} MB frei geworden. Schnellstart und Ruhezustand sind damit aus (wieder an: powercfg /hibernate on)." -f ($size / 1MB))
        }
    }
    $script:CleanupFreed += $total
    if (-not $NoSummary) { Write-TaskLog ("Bereinigung abgeschlossen: insgesamt {0:N0} MB frei geworden." -f ($total / 1MB)) }
}

function Invoke-CombinedCleanup {
    # Aufgabe "Bereinigung": die im Hauptfenster einzeln bestätigten Teile nacheinander (-Options, kommagetrennt):
    # user, browser, wintemp, updatecache, components, windowsold, dumps, hiberfil.
    param([string]$Options = '')
    $selected = @($Options -split ',' | ForEach-Object { $_.Trim().ToLowerInvariant() } | Where-Object { $_ })
    if (-not $selected.Count) { Write-TaskLog 'Keine Bereinigung ausgewählt.'; return }
    [int64]$script:CleanupFreed = 0
    $names = @{user='Benutzer-Temp und Programm-Caches';browser='Browser-Caches';wintemp='Windows-Temp und alte Fehlerberichte';updatecache='Update-Caches';components='Komponentenspeicher';windowsold='Windows.old';dumps='Speicherabbilder';hiberfil='Ruhezustandsdatei'}
    Write-TaskLog ('Ausgewählt: {0}' -f ((@($selected | ForEach-Object { if ($names.ContainsKey($_)) { $names[$_] } else { $_ } })) -join ', '))
    if ($selected -contains 'user' -or $selected -contains 'browser') {
        $user = Get-TaskUser
        Write-TaskLog "Benutzerkonto: $($user.Name)"
        Invoke-UserTempCleanup -User $user -Temp ($selected -contains 'user') -Browser ($selected -contains 'browser') -NoSummary
    }
    $windowsParts = @($selected | Where-Object { $_ -in @('wintemp','updatecache','components','windowsold','dumps','hiberfil') })
    if ($windowsParts.Count) {
        # Ohne einen der drei Grundteile würde Invoke-WindowsTempCleanup alle drei ausführen -> Platzhalter 'none'.
        if (-not @($windowsParts | Where-Object { $_ -in @('wintemp','updatecache','components') }).Count) { $windowsParts += 'none' }
        Invoke-WindowsTempCleanup -Options ($windowsParts -join ',') -NoSummary
    }
    Write-TaskLog ("Bereinigung abgeschlossen: insgesamt {0:N0} MB frei geworden." -f ($script:CleanupFreed / 1MB))
}

function Get-InternalDriveLetters {
    $excludedBusTypes = @('USB','SD','1394','iSCSI','Fibre Channel','Unknown','Virtual','File Backed Virtual')
    $disks = @(Get-Disk -ErrorAction Stop | Where-Object { $bus = [string]$_.BusType; $bus -and $bus -notin $excludedBusTypes })
    $diskNumbers = @($disks | ForEach-Object { [int]$_.Number })
    $partitions = @(Get-Partition -ErrorAction Stop | Where-Object { $diskNumbers -contains [int]$_.DiskNumber -and $_.DriveLetter })
    return @($partitions | ForEach-Object { ([string]$_.DriveLetter).ToUpperInvariant() } | Sort-Object -Unique)
}

function Write-OptimizeOutput {
    # Ausgabe von Optimize-Volume -Verbose ohne Fortschritts- und Leerzeilen; mehrzeilige Berichtsblöcke zeilenweise.
    param($Line)
    if ($null -eq $Line) { return }
    foreach ($part in ([string]$Line -split "`r?`n")) {
        $text = $part.Trim()
        if (-not $text -or $text -match '\d+\s?%\s+abgeschlossen|\d+\s?%\s+complete') { continue }
        Write-TaskLog $text
    }
}

function Invoke-ChkdskOnlineScan {
    # CHKDSK /scan im laufenden Windows. Ausgabe OEM (bei ANSI-Ausgabe korrigiert Invoke-NativeCommand die Umlaute).
    # Code ungleich 0 mit "online behoben" ist kein Fehler (Code 5, verlorene Datei online wieder eingehängt).
    param([string]$Drive)
    $script:ChkdskFixedOnline = $false
    $code = Invoke-NativeCommand (Get-WindowsToolPath 'chkdsk.exe') @($Drive,'/scan') 'CHKDSK Online-Scan' -NoIssue -OnLine { param($text) if ($text -match '(?i)online behoben|online repariert|fixed online|corrected online') { $script:ChkdskFixedOnline = $true } }
    if ($code -eq 0) { return }
    if (-not $script:ChkdskFixedOnline -and -not (Test-KitKnownLanguage)) {
        # Meldungstext nicht auswertbar: zweiter Lauf. Ist er sauber, wurden die Fehler beim ersten online behoben.
        Write-TaskLog ("CHKDSK meldete Code {0}; zweiter Prüflauf zeigt, ob die Fehler schon behoben sind." -f $code)
        $again = Invoke-NativeCommand (Get-WindowsToolPath 'chkdsk.exe') @($Drive,'/scan') 'CHKDSK Online-Scan (Kontrolle)' -NoIssue
        if ($again -eq 0) { $script:ChkdskFixedOnline = $true }
        elseif (Test-VolumeNeedsRepair $Drive) { Add-TaskIssue ("CHKDSK: Fehler im Dateisystem gefunden auf {0}, sie müssen offline repariert werden (Code {1})." -f $Drive, $again); return }
    }
    if ($script:ChkdskFixedOnline) { Write-TaskLog ("BEFUND: CHKDSK hat Dateisystemfehler auf {0} gefunden und im laufenden Betrieb behoben (Code {1}) – keine weitere Aktion nötig." -f $Drive, $code) }
    else { Add-TaskIssue ("CHKDSK Online-Scan meldete Rückgabecode {0}." -f $code) }
}

function Invoke-OptimizeInternalVolumes {
    # Passend zum Laufwerkstyp: SSD = TRIM, HDD = Defragmentierung (wie Windows' eigene Laufwerksoptimierung). Externe Laufwerke werden nicht angefasst.
    try { $letters = @(Get-InternalDriveLetters) }
    catch { Add-TaskIssue ("Interne Laufwerke nicht sicher ermittelbar: {0}" -f $_.Exception.Message); return }
    if (-not $letters.Count) { Write-TaskLog 'Keine internen Laufwerke mit Laufwerksbuchstaben gefunden.'; return }
    Write-TaskLog ("Interne Laufwerke: {0}" -f (($letters | ForEach-Object { '{0}:' -f $_ }) -join ', '))
    $mediaByDisk = @{}; try { foreach ($physical in @(Get-PhysicalDisk -ErrorAction Stop)) { $mediaByDisk[[string]$physical.DeviceId] = [string]$physical.MediaType } } catch {}
    foreach ($letter in $letters) {
        $media = 'Unspecified'
        try { $diskNumber = [string](Get-Partition -DriveLetter $letter -ErrorAction Stop | Select-Object -First 1).DiskNumber; if ($mediaByDisk.ContainsKey($diskNumber)) { $media = $mediaByDisk[$diskNumber] } } catch {}
        try {
            if ($media -eq 'HDD') {
                Write-TaskLog "Laufwerk ${letter}: ist eine Festplatte (HDD) – Defragmentierung wird ausgeführt (kann je nach Füllstand lange dauern)."
                $output = @(Optimize-Volume -DriveLetter ([char]$letter) -Defrag -Verbose -ErrorAction Stop 4>&1)
                foreach ($line in $output) { Write-OptimizeOutput $line }   # ohne Fortschrittszeilen (108 Zeilen "% abgeschlossen")
                Write-TaskLog "Defragmentierung für Laufwerk ${letter}: abgeschlossen."
            } else {
                Write-TaskLog ("Fordere TRIM für Laufwerk {0}: an ({1})." -f $letter, $(if ($media -eq 'SSD') { 'SSD' } else { 'Typ unbekannt' }))
                $output = @(Optimize-Volume -DriveLetter ([char]$letter) -ReTrim -Verbose -ErrorAction Stop 4>&1)
                foreach ($line in $output) { Write-OptimizeOutput $line }   # ohne Fortschrittszeilen (108 Zeilen "% abgeschlossen")
                Write-TaskLog "TRIM-Anforderung für Laufwerk ${letter}: abgeschlossen."
            }
        } catch { Write-TaskLog ("Optimierung für Laufwerk {0}: nicht unterstützt oder fehlgeschlagen: {1}" -f $letter, $_.Exception.Message) }
    }
    # Automatische Optimierung von Windows (geplante Aufgabe) prüfen.
    try {
        $scheduled = Get-ScheduledTask -TaskPath '\Microsoft\Windows\Defrag\' -TaskName 'ScheduledDefrag' -ErrorAction Stop
        if ([string]$scheduled.State -eq 'Disabled') { Add-TaskIssue 'Die automatische Laufwerksoptimierung von Windows ist deaktiviert (Aufgabenplanung: Defrag\ScheduledDefrag) – wieder aktivieren empfohlen.' }
        else { Write-TaskLog 'Automatische Laufwerksoptimierung von Windows ist aktiv.' }
    } catch {}
}

# ---------------------------------------------------------------------------
# Reparatur
# ---------------------------------------------------------------------------

function Get-SystemProtectionState {
    # Computerschutz (Systemwiederherstellung) für das Systemlaufwerk: aktiv, aus oder per Gruppenrichtlinie gesperrt.
    $drive = $env:SystemDrive.TrimEnd('\').ToUpperInvariant()
    $globalOn = $false; $clients = $null; $blocked = $false
    try { $globalOn = ([int](Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore' -ErrorAction Stop).RPSessionInterval -eq 1) } catch {}
    try {
        $clientKey = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SPP\Clients' -ErrorAction Stop
        $clients = (@($clientKey.PSObject.Properties | Where-Object { $_.Name -notlike 'PS*' } | ForEach-Object { @($_.Value) -join ' ' }) -join ' ')
    } catch {}
    # Geschützte Laufwerke stehen dort als "...:(C%3A)"; fehlt die Liste ganz, gilt der globale Schalter.
    $driveListed = if ($clients) { $clients -match [regex]::Escape('(' + $drive.Replace(':','%3A') + ')') } else { $true }
    try {
        $policy = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\SystemRestore' -ErrorAction Stop
        $blocked = ([int]$policy.DisableSR -eq 1 -or [int]$policy.DisableConfig -eq 1)
    } catch {}
    return [pscustomobject]@{ Drive=$drive; Enabled=($globalOn -and $driveListed -and -not $blocked); BlockedByPolicy=$blocked }
}

function Enable-SystemProtection {
    $drive = $env:SystemDrive.TrimEnd('\') + '\'
    # Ohne Volumeschattenkopie-Dienste kann Windows keine Wiederherstellungspunkte anlegen.
    foreach ($serviceName in 'VSS','swprv') {
        try {
            $service = Get-CimInstance -ClassName Win32_Service -Filter "Name='$serviceName'" -ErrorAction Stop
            if ($service -and $service.StartMode -eq 'Disabled') { Set-Service -Name $serviceName -StartupType Manual -ErrorAction Stop; Write-TaskLog "Dienst $serviceName war deaktiviert und steht jetzt auf 'Manuell'." }
        } catch { Write-TaskLog ("Dienst {0} konnte nicht umgestellt werden: {1}" -f $serviceName, $_.Exception.Message) }
    }
    Enable-ComputerRestore -Drive $drive -ErrorAction Stop
    Write-TaskLog "Computerschutz für $drive aktiviert."
}

function New-SafetyRestorePoint {
    # Legt vor einer Reparatur einen Wiederherstellungspunkt an. Mit -EnableProtection wird ein ausgeschalteter Computerschutz
    # vorher aktiviert; schlägt der Punkt dann fehl, bricht die Reparatur ab (der Benutzer hat ausdrücklich einen Punkt verlangt).
    # Ohne Wiederherstellungspunkt (abgesicherter Modus, Schutz aus/gesperrt, Fehler) wird stattdessen die Registry gesichert
    # (Format des WinLiveStick, offline zurückspielbar).
    param([Parameter(Mandatory=$true)][string]$Description,[switch]$EnableProtection)
    $backupReason = ($Description -replace '^System-Service-Kit:\s*','')
    if (Test-SafeMode) {
        Write-TaskLog 'Computerschutz: Im abgesicherten Modus kann Windows keine Wiederherstellungspunkte anlegen (der Volumeschattenkopie-Dienst läuft nicht). Stattdessen wird die Registry gesichert.'
        if (-not (New-RegistryBackupPoint -Reason $backupReason)) { throw 'Weder Wiederherstellungspunkt noch Registry-Sicherung möglich. Die Aufgabe wurde zur Sicherheit nicht gestartet.' }
        return
    }
    $state = Get-SystemProtectionState
    $newlyEnabled = $false
    if (-not $state.Enabled) {
        if (-not $EnableProtection) {
            Write-TaskLog "Computerschutz für $($state.Drive) ist nicht aktiv; es wird ohne Wiederherstellungspunkt gearbeitet (so ausgewählt). Stattdessen wird die Registry gesichert."
            [void](New-RegistryBackupPoint -Reason $backupReason)
            return
        }
        if ($state.BlockedByPolicy) { throw 'Der Computerschutz ist per Gruppenrichtlinie gesperrt und kann nicht aktiviert werden. Die Reparatur wurde nicht gestartet.' }
        try { Enable-SystemProtection; $newlyEnabled = $true }
        catch { throw ("Computerschutz konnte nicht aktiviert werden: {0} Die Reparatur wurde nicht gestartet." -f $_.Exception.Message) }
    }

    # Windows erlaubt normalerweise nur einen Punkt pro 24 Stunden – die Sperre für diesen Aufruf aufheben und danach zurücksetzen.
    $restoreKey = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore'
    $previousFrequency = (Get-ItemProperty -LiteralPath $restoreKey -ErrorAction SilentlyContinue).SystemRestorePointCreationFrequency
    try {
        Set-ItemProperty -LiteralPath $restoreKey -Name 'SystemRestorePointCreationFrequency' -Value 0 -Type DWord -ErrorAction Stop
        $countBefore = @(Get-ComputerRestorePoint -ErrorAction SilentlyContinue).Count
        $messages = @(Checkpoint-Computer -Description $Description -RestorePointType 'MODIFY_SETTINGS' -ErrorAction Stop 3>&1)
        foreach ($message in $messages) { Write-TaskLog ("Hinweis Computerschutz: {0}" -f $message) }
        $points = @(Get-ComputerRestorePoint -ErrorAction SilentlyContinue)
        if ($points.Count -le $countBefore) { throw 'Windows hat keinen neuen Wiederherstellungspunkt gemeldet.' }
        $latest = $points | Sort-Object SequenceNumber | Select-Object -Last 1
        Write-TaskLog ("Wiederherstellungspunkt angelegt: {0} (Nr. {1})" -f $Description, $latest.SequenceNumber)
    } catch {
        $message = "Wiederherstellungspunkt konnte nicht angelegt werden: $($_.Exception.Message)"
        if ($EnableProtection) { throw "$message Die Reparatur wurde zur Sicherheit nicht gestartet." }
        Add-TaskIssue $message
        [void](New-RegistryBackupPoint -Reason $backupReason)
    } finally {
        if ($null -eq $previousFrequency) { Remove-ItemProperty -LiteralPath $restoreKey -Name 'SystemRestorePointCreationFrequency' -ErrorAction SilentlyContinue }
        else { Set-ItemProperty -LiteralPath $restoreKey -Name 'SystemRestorePointCreationFrequency' -Value $previousFrequency -Type DWord -ErrorAction SilentlyContinue }
    }
    if ($newlyEnabled) {
        # Speicherplatz für Wiederherstellungspunkte auf 5 % begrenzen (die Zuordnung existiert erst nach dem ersten Punkt).
        $systemDrive = $env:SystemDrive.TrimEnd('\')
        $code = Invoke-NativeCommand (Get-WindowsToolPath 'vssadmin.exe') @('Resize','ShadowStorage',"/For=$systemDrive","/On=$systemDrive",'/MaxSize=5%') 'Speicher für Computerschutz auf 5 % begrenzen' -NoIssue
        if ($code -eq 0) { Write-TaskLog "Computerschutz: maximal 5 % von $systemDrive für Wiederherstellungspunkte." }
    }
}

function Get-StickInstallWim {
    # Sucht auf angeschlossenen Laufwerken (WinLiveStick-Datenpartition) <LW>\sources\install*.wim mit passender Edition.
    # Rückgabe: @{ Path; Index; Name } oder $null. Online ist /Source:WIM:<Datei>:<Index> erlaubt (offline nicht).
    try {
        $cv = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction Stop
        $build = [int]$cv.CurrentBuildNumber; $family = if ($build -ge 22000) { 'Windows 11' } else { 'Windows 10' }
        $editionName = switch ([string]$cv.EditionID) { 'Core' { 'Home' } 'CoreN' { 'Home N' } 'CoreSingleLanguage' { 'Home Single Language' } 'Professional' { 'Pro' } 'ProfessionalN' { 'Pro N' } 'Education' { 'Education' } 'Enterprise' { 'Enterprise' } default { [string]$cv.EditionID } }
        $wanted = "$family $editionName"
        $names = if ($family -eq 'Windows 11') { 'install_win11.wim','install.wim' } else { 'install_win10.wim','install.wim' }
        foreach ($drive in [IO.DriveInfo]::GetDrives()) {
            if (-not $drive.IsReady -or $drive.RootDirectory.FullName -eq ($env:SystemDrive + '\')) { continue }
            foreach ($name in $names) {
                $wim = Join-Path $drive.RootDirectory.FullName "sources\$name"
                if (-not (Test-Path -LiteralPath $wim -PathType Leaf)) { continue }
                foreach ($image in @(Get-WindowsImage -ImagePath $wim -ErrorAction SilentlyContinue)) {
                    if ([string]$image.ImageName -eq $wanted) { return [pscustomobject]@{ Path = $wim; Index = [int]$image.ImageIndex; Name = $image.ImageName } }
                }
            }
        }
    } catch {}
    return $null
}

function Invoke-SystemRepair {
    Write-TaskLog 'Windows-Reparatur gestartet. Es wird kein automatischer Neustart ausgeführt.'
    New-SafetyRestorePoint -Description 'System-Service-Kit: vor Windows-Reparatur' -EnableProtection:$EnableSystemProtection
    $dism = Get-WindowsToolPath 'Dism.exe'
    $safeMode = Test-SafeMode
    if ($safeMode) { Write-TaskLog 'Hinweis: Im abgesicherten Modus steht Windows Update als Reparaturquelle für DISM meist nicht zur Verfügung. Ist ein WinLiveStick mit install.wim angeschlossen, wird dieser als Quelle genutzt; sonst DISM RestoreHealth nach dem normalen Start wiederholen.' }
    [void](Invoke-NativeCommand $dism @('/Online','/Cleanup-Image','/CheckHealth') 'DISM CheckHealth' -SuccessCodes 0,3010)
    [void](Invoke-NativeCommand $dism @('/Online','/Cleanup-Image','/ScanHealth') 'DISM ScanHealth' -SuccessCodes 0,3010)
    $restoreCode = Invoke-NativeCommand $dism @('/Online','/Cleanup-Image','/RestoreHealth') 'DISM RestoreHealth' -SuccessCodes 0,3010 -OnLine $script:DismFindingCheck
    if ($restoreCode -notin 0,3010 -and -not $safeMode) {
        # Erfahrung WinLiveStick (0x800f0915): Altstände im Komponentenspeicher bereinigen und erneut reparieren.
        Write-TaskLog 'DISM RestoreHealth war nicht erfolgreich: Komponentenspeicher bereinigen (StartComponentCleanup) und erneut versuchen.'
        [void](Invoke-NativeCommand $dism @('/Online','/Cleanup-Image','/StartComponentCleanup') 'DISM StartComponentCleanup' -SuccessCodes 0,3010)
        $restoreCode = Invoke-NativeCommand $dism @('/Online','/Cleanup-Image','/RestoreHealth') 'DISM RestoreHealth (2. Versuch)' -SuccessCodes 0,3010 -OnLine $script:DismFindingCheck
        if ($restoreCode -in 0,3010) { Write-TaskLog 'DISM RestoreHealth im 2. Versuch erfolgreich.' }
    }
    if ($restoreCode -notin 0,3010) {
        # Keine Quelle über Windows Update (0x800f081f/0x800f0906/0x800f0915, v. a. im abgesicherten Modus): install.wim vom Stick versuchen.
        $source = Get-StickInstallWim
        if ($source) {
            Write-TaskLog ("Reparaturquelle vom Stick: {0} (Index {1}, {2}). Hinweis: Ist das Abbild älter als das installierte Windows, lassen sich neuere Komponenten daraus nicht reparieren." -f $source.Path, $source.Index, $source.Name)
            $restoreCode = Invoke-NativeCommand $dism @('/Online','/Cleanup-Image','/RestoreHealth',("/Source:WIM:{0}:{1}" -f $source.Path, $source.Index),'/LimitAccess') 'DISM RestoreHealth (Quelle Stick)' -SuccessCodes 0,3010 -OnLine $script:DismFindingCheck
            if ($restoreCode -in 0,3010) { Write-TaskLog 'DISM RestoreHealth mit der Quelle vom Stick erfolgreich.' }
        } else { Write-TaskLog 'Keine passende install.wim auf einem angeschlossenen Stick gefunden (Ordner sources).' }
    }
    $sfcCode = Invoke-SfcScan
    if ($restoreCode -eq -2146498283 -and $sfcCode -eq 0) {
        Write-TaskLog 'Einordnung: DISM 0x800f0915 bei sauberem SFC betrifft nur Altstände im Komponentenspeicher, nicht die aktiven Systemdateien – für Start und Betrieb unkritisch. Später im normalen Modus mit Internet erneut "Windows reparieren"; bleibt der Befund, ist er ohne Folgen.'
    }
    if ($safeMode) { Write-TaskLog 'CHKDSK /scan übersprungen: Im abgesicherten Modus läuft der dafür nötige Schattenkopie-Dienst nicht (Code 11). Nach dem normalen Start wiederholen oder mit dem WinLiveStick offline prüfen.' }
    else { Invoke-ChkdskOnlineScan $env:SystemDrive }
    Write-TaskLog 'Windows-Reparatur abgeschlossen. Bitte die gemeldeten Rückgabecodes und Details prüfen.'
}

function Remove-OldUpdateCacheBackups {
    # Entfernt nur die von diesem Kit angelegten *.bak_JJJJMMTT_HHMMSS-Ordner, die älter als 14 Tage sind.
    $cutoff = (Get-Date).AddDays(-14)
    foreach ($parent in @($env:WINDIR, (Join-Path $env:WINDIR 'System32'))) {
        foreach ($folder in @(Get-ChildItem -LiteralPath $parent -Directory -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^(SoftwareDistribution|catroot2)\.bak_\d{8}_\d{6}$' -and $_.CreationTime -lt $cutoff })) {
            try { Remove-Item -LiteralPath $folder.FullName -Recurse -Force -ErrorAction Stop; Write-TaskLog "Alte Cache-Sicherung entfernt: $($folder.FullName)" }
            catch { Write-TaskLog ("Alte Cache-Sicherung nicht vollständig entfernt: {0}; {1}" -f $folder.FullName, $_.Exception.Message) }
        }
    }
}

function Stop-UpdateServices {
    foreach ($serviceName in @('bits','wuauserv','cryptsvc')) {
        try {
            $service = Get-Service -Name $serviceName -ErrorAction Stop
            if ($service.Status -ne 'Stopped') { Stop-Service -Name $serviceName -Force -ErrorAction Stop; $service.WaitForStatus('Stopped',[TimeSpan]::FromSeconds(30)); Write-TaskLog "Dienst gestoppt: $serviceName" }
            else { Write-TaskLog "Dienst lief bereits nicht: $serviceName" }
        } catch { Write-TaskLog ("Dienst {0} konnte nicht gestoppt werden: {1}" -f $serviceName, $_.Exception.Message) }
    }
}

function Invoke-WindowsUpdateRepair {
    Write-TaskLog 'Windows-Update-Reparatur gestartet. Cache-Ordner werden umbenannt und nicht gelöscht.'
    if (Test-SafeMode) {
        # Im abgesicherten Modus starten wuauserv/BITS nicht -> Reparatur hier sinnlos.
        Add-TaskIssue "Windows-Update-Reparatur im abgesicherten Modus nicht möglich: Die Dienste Windows Update und BITS starten dort nicht. Stattdessen 'Windows reparieren' (SFC, DISM mit Quelle vom Stick) ausführen und diese Aufgabe nach dem normalen Start wiederholen. Es wurde nichts geändert."
        return
    }
    New-SafetyRestorePoint -Description 'System-Service-Kit: vor Windows-Update-Reparatur' -EnableProtection:$EnableSystemProtection
    Remove-OldUpdateCacheBackups
    Stop-UpdateServices

    $stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
    foreach ($cachePath in @((Join-Path $env:WINDIR 'SoftwareDistribution'),(Join-Path $env:WINDIR 'System32\catroot2'))) {
        if (-not (Test-Path -LiteralPath $cachePath -PathType Container)) { Write-TaskLog "Cache-Ordner nicht vorhanden: $cachePath"; continue }
        $newName = '{0}.bak_{1}' -f (Split-Path -Leaf $cachePath), $stamp
        $renamed = $false
        for ($attempt = 1; $attempt -le 3 -and -not $renamed; $attempt++) {
            try { Rename-Item -LiteralPath $cachePath -NewName $newName -ErrorAction Stop; $renamed = $true; Write-TaskLog "Cache gesichert: $cachePath -> $newName" }
            catch {
                # Windows startet wuauserv/cryptsvc gelegentlich sofort wieder -> erneut stoppen und nochmals versuchen.
                if ($attempt -lt 3) { Start-Sleep -Seconds 3; Stop-UpdateServices }
                else { Add-TaskIssue ("Cache konnte nicht umbenannt werden: {0}; {1}" -f $cachePath, $_.Exception.Message) }
            }
        }
    }

    foreach ($serviceName in @('cryptsvc','wuauserv','bits')) {
        try { Start-Service -Name $serviceName -ErrorAction Stop; Write-TaskLog "Dienst gestartet: $serviceName" }
        catch { Add-TaskIssue ("Dienst {0} konnte nicht gestartet werden: {1}" -f $serviceName, $_.Exception.Message) }
    }
    [void](Invoke-NativeCommand (Get-WindowsToolPath 'Dism.exe') @('/Online','/Cleanup-Image','/RestoreHealth') 'DISM RestoreHealth' -SuccessCodes 0,3010 -OnLine $script:DismFindingCheck)
    [void](Invoke-SfcScan)
    Write-TaskLog 'Windows-Update-Reparatur abgeschlossen. Öffne die Update-Einstellungen.'
    try { Start-Process -FilePath 'ms-settings:windowsupdate' } catch { Write-TaskLog ("Update-Einstellungen nicht geöffnet: {0}" -f $_.Exception.Message) }
}

# ---------------------------------------------------------------------------
# Datensicherung / Wiederherstellung
# Ordnerstruktur identisch zu WinLiveStick:
#   <Ziel>\Datensicherung\<Kunde>_<JJJJ-MM-TT_HHMMSS>\<Profil>\
#       Desktop, Dokumente, Bilder, Musik, Videos, Downloads, <Name>_Extern,
#       _Browser_Profile\<Browser>, _Mail_Profile\Thunderbird|Outlook, OneDrive\<Ordnername>
# Die Wiederherstellung liest zusätzlich das ältere Format...\Benutzer\<Profil>\Browserprofile.
# ---------------------------------------------------------------------------

$script:BrowserCacheDirs = @('Cache','Code Cache','GPUCache','Service Worker','GrShaderCache','ShaderCache','DawnCache','DawnGraphiteCache','DawnWebGPUCache','cache2','startupCache','Crash Reports','Crashpad')

function Get-BrowserProfileMappings {
    return @(
        [pscustomobject]@{ Name='Google Chrome';   Base='Local';   SubPath='Google\Chrome\User Data' },
        [pscustomobject]@{ Name='Microsoft Edge';  Base='Local';   SubPath='Microsoft\Edge\User Data' },
        [pscustomobject]@{ Name='Brave';           Base='Local';   SubPath='BraveSoftware\Brave-Browser\User Data' },
        [pscustomobject]@{ Name='Vivaldi';         Base='Local';   SubPath='Vivaldi\User Data' },
        [pscustomobject]@{ Name='Mozilla Firefox'; Base='Roaming'; SubPath='Mozilla\Firefox' },
        [pscustomobject]@{ Name='Opera';           Base='Roaming'; SubPath='Opera Software\Opera Stable' },
        [pscustomobject]@{ Name='Opera GX';        Base='Roaming'; SubPath='Opera Software\Opera GX Stable' }
    )
}

# ---- Fortschrittsbalken beim Kopieren ----------------------------------------------------------
# Der Worker schreibt "Prozent|Text" in eine kleine Datei unter TEMP, das Aufgabenfenster liest sie zweimal je Sekunde.
# Robocopy meldet mit /NFL /NP selbst keinen Fortschritt: gemessen wird, wie viel der Prozess schon geschrieben hat.
function Get-TaskProgressFile {
    param([string]$Path)
    if (-not $Path) { return $null }
    return (Join-Path ([IO.Path]::GetTempPath()) ('SSK_{0}.fortschritt' -f [IO.Path]::GetFileNameWithoutExtension($Path)))
}

function Write-TaskProgress {
    # Percent -1 = Dauer unbekannt (Balken läuft durch)
    param([double]$Percent, [string]$Text)
    $file = Get-TaskProgressFile $script:LogPath
    if (-not $file) { return }
    try { [IO.File]::WriteAllText($file, ('{0}|{1}' -f [int][Math]::Floor($Percent), $Text), [Text.UTF8Encoding]::new($false)) } catch {}
}

function Initialize-CopyHelper {
    if ('SskCopy' -as [type]) { return $true }
    try {
        Add-Type -ErrorAction Stop -TypeDefinition @'
using System; using System.Collections.Generic; using System.IO; using System.Linq; using System.Runtime.InteropServices; using System.Text.RegularExpressions;
public static class SskCopy {
    [StructLayout(LayoutKind.Sequential)] struct Io { public ulong ReadOps, WriteOps, OtherOps, ReadBytes, WriteBytes, OtherBytes; }
    [DllImport("kernel32.dll")] static extern bool GetProcessIoCounters(IntPtr process, out Io counters);
    public static long Written(IntPtr process) { Io c; return GetProcessIoCounters(process, out c) ? (long)c.WriteBytes : 0; }
    static bool Any(string name, List<Regex> masks) { foreach (var m in masks) if (m.IsMatch(name)) return true; return false; }
    static List<Regex> Masks(IEnumerable<string> m) { return (m ?? new string[0]).Where(x => !string.IsNullOrEmpty(x)).Select(x => new Regex("^" + Regex.Escape(x).Replace("\\*", ".*").Replace("\\?", ".") + "$", RegexOptions.IgnoreCase)).ToList(); }
    // Datenmenge mit denselben Ausnahmen wie beim Kopieren; localOnly: ohne reine Online-Dateien der Cloud
    public static long TreeSize(string source, string[] masks, string[] excludeDirs, string[] excludeFiles, bool localOnly) {
        var names = new HashSet<string>(StringComparer.OrdinalIgnoreCase) { "$RECYCLE.BIN", "System Volume Information" }; var paths = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach (var d in excludeDirs ?? new string[0]) { if (string.IsNullOrEmpty(d)) continue; if (d.Contains("\\")) paths.Add(d.TrimEnd('\\')); else names.Add(d); }
        var skip = Masks((excludeFiles ?? new string[0]).Concat(new[] { "desktop.ini", "thumbs.db" })); var want = Masks(masks);
        long total = 0; var stack = new Stack<string>(); stack.Push(source);
        while (stack.Count > 0) {
            try {
                foreach (var e in new DirectoryInfo(stack.Pop()).EnumerateFileSystemInfos()) {
                    try {
                        int a = (int)e.Attributes; var f = e as FileInfo;
                        if (f == null) { if (!names.Contains(e.Name) && !paths.Contains(e.FullName) && (localOnly || (a & 0x400) == 0)) stack.Push(e.FullName); }
                        else if (!(localOnly && (a & 0x441000) != 0) && !Any(e.Name, skip) && (want.Count == 0 || Any(e.Name, want))) total += f.Length;
                    } catch (Exception) { }
                }
            } catch (Exception) { }
        }
        return total;
    }
}
'@
        return $true
    } catch { return $false }
}

function Format-CopyAmount { param([double]$Bytes) if ($Bytes -ge 1GB) { return ('{0:N1} GB' -f ($Bytes / 1GB)) }; return ('{0:N0} MB' -f ($Bytes / 1MB)) }

function Initialize-CopyPlan {
    # Vorab die Datenmenge ermitteln. Jobs: @{ Path; Masks; ExcludeDirs; ExcludeFiles; LocalOnly }
    param([object[]]$Jobs)
    $script:CopyPlan = @{ Sizes = @{}; Total = [long]0; Done = [long]0; Current = [long]0; Size = [long]0; HintMark = [long]0; Label = ''; Started = (Get-Date); Shown = [datetime]::MinValue }
    if (-not (Initialize-CopyHelper)) { return }
    Write-TaskProgress -1 'Datenmenge wird ermittelt …'
    foreach ($job in $Jobs) {
        $key = ([string]$job.Path).TrimEnd('\').ToLowerInvariant()
        if (-not $key -or $script:CopyPlan.Sizes.ContainsKey($key) -or -not (Test-Path -LiteralPath $job.Path -PathType Container)) { continue }
        $size = [SskCopy]::TreeSize([string]$job.Path, [string[]]@($job.Masks), [string[]]@($job.ExcludeDirs), [string[]]@($job.ExcludeFiles), [bool]$job.LocalOnly)
        $script:CopyPlan.Sizes[$key] = $size; $script:CopyPlan.Total += $size
    }
    $script:CopyPlan.Started = Get-Date
    Show-CopyProgress -Force
}

function Show-CopyProgress {
    param([switch]$Force)
    $p = $script:CopyPlan
    if (-not $p -or -not $p.Total) { return }
    $now = Get-Date
    if (-not $Force -and ($now - $p.Shown).TotalSeconds -lt 0.5) { return }
    $p.Shown = $now
    $ready = [Math]::Min([double]($p.Done + $p.Current), [double]$p.Total)
    $text = '{0} von {1}' -f (Format-CopyAmount $ready), (Format-CopyAmount $p.Total)
    if ($p.Label) { $text += '  ·  ' + $p.Label }
    $spent = ($now - $p.Started).TotalSeconds
    if ($spent -ge 20 -and $ready -ge $p.Total * 0.02 -and $ready -lt $p.Total) {
        $minutes = $spent / $ready * ($p.Total - $ready) / 60
        $text += if ($minutes -lt 1) { '  ·  noch unter 1 Minute' } else { '  ·  noch etwa {0:N0} Min.' -f $minutes }
    }
    # 100 % erst am Ende der Aufgabe: danach folgen noch Treiber und das Zählen
    Write-TaskProgress ([Math]::Min(99, 100 * $ready / $p.Total)) $text
}

function Start-CopyStep {
    param([string]$Source, [string]$Label)
    $p = $script:CopyPlan
    if (-not $p) { return }
    $p.Label = $Label; $p.Current = [long]0; $p.HintMark = $p.Done; $p.Size = [long]0
    $key = $Source.TrimEnd('\').ToLowerInvariant()
    if ($p.Sizes.ContainsKey($key)) { $p.Size = $p.Sizes[$key] }
    Show-CopyProgress -Force
}

function Complete-CopyStep {
    $p = $script:CopyPlan
    if (-not $p) { return }
    $p.Done += $p.Size; $p.Current = [long]0
    Show-CopyProgress -Force
}

function Get-CopySilenceText {
    param([int]$Minutes)
    $p = $script:CopyPlan
    if (-not $p -or -not $p.Total) { return 'Kopieren läuft weiter.' }
    $ready = $p.Done + $p.Current; $moved = $ready -gt $p.HintMark; $p.HintMark = $ready
    $amount = '{0} von {1}' -f (Format-CopyAmount ([Math]::Min([double]$ready, [double]$p.Total))), (Format-CopyAmount $p.Total)
    if ($moved) { return "Kopieren läuft weiter: $amount." }
    return ('Seit mindestens {0} Minuten wurde nichts mehr kopiert: {1} – bitte weiter warten.' -f [Math]::Min($Minutes, 3), $amount)
}

function Invoke-Robocopy {
    param(
        [Parameter(Mandatory=$true)][string]$Source,
        [Parameter(Mandatory=$true)][string]$Destination,
        [string[]]$FileMasks,
        [string[]]$ExcludeDirs,
        [string[]]$ExcludeFiles,
        [switch]$BackupMode,
        [switch]$KeepNewer   # /XO: im Ziel neuere Dateien nicht überschreiben (Cloud-Ordner nach Anmeldung)
    )
    if (-not (Test-Path -LiteralPath $Source -PathType Container)) { Write-TaskLog "Quelle nicht gefunden: $Source"; return $false }
    $arguments = @($Source,$Destination)
    if ($FileMasks -and $FileMasks.Count) { $arguments += $FileMasks } else { $arguments += '*' }
    $arguments += '/E'
    # /ZB: Sicherungsmodus bei fehlenden Rechten (Admin), /MT: schneller bei vielen kleinen Dateien.
    # /ZB setzt das Sicherungsrecht voraus (nur erhöht vorhanden); ohne Adminrechte bricht Robocopy damit sofort mit Code 16 ab.
    if ($null -eq $script:IsAdministrator) { $script:IsAdministrator = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) }
    if ($BackupMode -and $script:IsAdministrator) { $arguments += @('/ZB','/MT:8') } elseif ($BackupMode) { $arguments += @('/Z','/MT:8') } else { $arguments += '/Z' }
    # /NFL /NDL: keine Liste jeder Datei (Protokoll bleibt klein); Fehler werden trotzdem ausgegeben.
    if ($KeepNewer) { $arguments += '/XO' }
    $arguments += @('/R:1','/W:2','/XJ','/NP','/NFL','/NDL','/XD','$RECYCLE.BIN','System Volume Information')
    if ($ExcludeDirs) { $arguments += $ExcludeDirs }
    $arguments += @('/XF','desktop.ini','thumbs.db')
    if ($ExcludeFiles) { $arguments += $ExcludeFiles }
    Write-TaskLog "Kopiere: $Source -> $Destination"
    $onLine = {
        param($text)
        if ($null -ne $script:CopyFailures) {
            $match = [regex]::Match($text, '(\d+) \(0x[0-9A-Fa-f]{8}\)\s+.*?([A-Za-z]:\\.+?)\s*$')
            if ($match.Success) { [void]$script:CopyFailures.Add([pscustomobject]@{ Code=$match.Groups[1].Value; Path=$match.Groups[2].Value }) }
        }
    }
    $onTick = { param($process) if ($script:CopyPlan -and $script:CopyPlan.Total) { try { $script:CopyPlan.Current = [Math]::Min([long]$script:CopyPlan.Size, [SskCopy]::Written($process.Handle)) } catch {}; Show-CopyProgress } }
    Start-CopyStep -Source $Source -Label ('{0}\{1}' -f (Split-Path -Leaf (Split-Path -Parent $Destination)), (Split-Path -Leaf $Destination))
    $code = Invoke-NativeCommand (Get-WindowsToolPath 'robocopy.exe') $arguments 'Robocopy' -SuccessCodes (0..7) -OnLine $onLine -OnTick $onTick -SilenceText { param($minutes) Get-CopySilenceText $minutes }
    Complete-CopyStep
    return ($code -lt 8)
}

function Save-CopyFailureList {
    param([Parameter(Mandatory=$true)][string]$TargetFolder,[Parameter(Mandatory=$true)][string]$FileName)
    if ($null -eq $script:CopyFailures -or -not $script:CopyFailures.Count) { return }
    $unique = @($script:CopyFailures | Group-Object Path | ForEach-Object { $_.Group[0] })
    $file = Join-Path $TargetFolder $FileName
    try {
        [IO.File]::WriteAllLines($file, [string[]]@($unique | ForEach-Object { '{0} | Fehlercode {1}' -f $_.Path, $_.Code }), [Text.UTF8Encoding]::new($true))
        Write-TaskLog ("Fehlerliste: {0} Datei(en) nicht kopiert, siehe {1}" -f $unique.Count, $file)
    } catch { Write-TaskLog ("Fehlerliste konnte nicht geschrieben werden: {0}" -f $_.Exception.Message) }
    foreach ($group in ($unique | Group-Object Code)) {
        $hint = switch ($group.Name) { '32' { ' (Datei in Benutzung – Programm schließen)' } '5' { ' (Zugriff verweigert)' } '1920' { ' (Cloud-Platzhalter nicht abrufbar)' } default { '' } }
        Add-TaskIssue ("{0} Datei(en) mit Robocopy-Fehler {1}{2}." -f $group.Count, $group.Name, $hint)
    }
}

function Test-PathInside {
    param([string]$Path,[string]$Parent)
    $p = $Path.TrimEnd('\'); $q = $Parent.TrimEnd('\')
    return ($p -ieq $q -or $p.StartsWith($q + '\', [StringComparison]::OrdinalIgnoreCase))
}

# Cloud-Speicher direkt im Benutzerordner : nicht mehr komplett sichern, sondern Hinweis
# "beim Dienst neu anmelden"; nur LOKAL vorhandene Dateien kommen nach <Profil>\Cloud\<Ordnername>.
$script:CloudFolderPatterns = @(
    @('OneDrive*','OneDrive'), @('Dropbox*','Dropbox'), @('Google Drive*','Google Drive'), @('GoogleDrive*','Google Drive'), @('My Drive','Google Drive'),
    @('iCloudDrive','iCloud'), @('iCloud Drive','iCloud'), @('iCloudPhotos','iCloud'), @('iCloud Photos','iCloud'), @('MEGA','MEGA'), @('MEGAsync*','MEGA'),
    @('Nextcloud*','Nextcloud'), @('ownCloud*','ownCloud'), @('pCloud*','pCloud'), @('Box','Box'), @('Box Sync','Box'), @('HiDrive*','HiDrive'),
    @('MagentaCLOUD*','MagentaCLOUD'), @('Tresorit*','Tresorit'), @('Creative Cloud Files*','Adobe Creative Cloud'), @('SynologyDrive*','Synology Drive'),
    @('Proton Drive*','Proton Drive'), @('Seafile*','Seafile'), @('Sync','Sync.com'), @('WEB.DE*','WEB.DE Online-Speicher'), @('GMX*','GMX Cloud')
)
# Von Windows angelegte Ordner im Benutzerverzeichnis (werden nicht als "eigene Ordner" gesichert; Standardordner laufen separat).
$script:ProfileSystemFolders = @('AppData','Application Data','Anwendungsdaten','Contacts','Kontakte','Cookies','Desktop','Documents','Eigene Dateien','My Documents',
    'Downloads','Favorites','Favoriten','Links','Local Settings','Lokale Einstellungen','Music','Pictures','Videos','NetHood','Netzwerkumgebung','PrintHood',
    'Druckumgebung','Recent','Zuletzt verwendet','Saved Games','Gespeicherte Spiele','Searches','Suchvorgänge','SendTo','Start Menu','Startmenü','Templates',
    'Vorlagen','3D Objects','3D-Objekte','IntelGraphicsProfiles','MicrosoftEdgeBackups','Tracing','ansel')

function Get-ProfileCloudFolders {
    param([Parameter(Mandatory=$true)][string]$ProfilePath)
    $result = @()
    foreach ($dir in @(Get-ChildItem -LiteralPath $ProfilePath -Directory -Force -ErrorAction SilentlyContinue)) {
        if ($dir.Name -like '.*') { continue }
        foreach ($pattern in $script:CloudFolderPatterns) {
            if ($dir.Name -like $pattern[0]) { $result += [pscustomobject]@{ Name = $dir.Name; Path = $dir.FullName.TrimEnd('\'); Service = $pattern[1] }; break }
        }
    }
    return $result
}

function Get-ProfileExtraItems {
    # Vom Nutzer selbst angelegte Ordner und lose Dateien direkt im Benutzerverzeichnis (C:\Users\<Name>).
    # Nie: versteckte/System-Einträge, Namen mit "." am Anfang (.cache,.codex …), Verknüpfungen/Junctions, Windows-Ordner, Cloud-Ordner.
    param([Parameter(Mandatory=$true)][string]$ProfilePath,[string[]]$SkipPaths = @())
    $folders = @(); $files = @(); $ignored = @()
    foreach ($entry in @(Get-ChildItem -LiteralPath $ProfilePath -Force -ErrorAction SilentlyContinue)) {
        $hiddenOrSystem = [bool]($entry.Attributes -band ([IO.FileAttributes]::Hidden -bor [IO.FileAttributes]::System))
        if ($entry.PSIsContainer) {
            if ($entry.Name -in $script:ProfileSystemFolders) { continue }
            if (@($script:CloudFolderPatterns | Where-Object { $entry.Name -like $_[0] }).Count) { continue }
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

function Copy-LocalCloudFiles {
    # Kopiert aus einem Cloud-Ordner nur Dateien, die wirklich auf der Platte liegen. Reine Online-Dateien
    # (Offline / RecallOnOpen / RecallOnDataAccess) werden übersprungen, damit nichts aus der Cloud heruntergeladen wird.
    param([Parameter(Mandatory=$true)][string]$Source,[Parameter(Mandatory=$true)][string]$Destination,[string[]]$ExcludeDirs = @())
    $stats = [pscustomobject]@{ Copied = 0; Bytes = [int64]0; OnlineOnly = 0; Failed = 0 }
    # Ausschlüsse auf den langen Pfad bringen (8.3-Kurznamen wie ABCDEF~1 würden sonst nicht passen).
    $exclude = @($ExcludeDirs | Where-Object { $_ } | ForEach-Object { $i = Get-Item -LiteralPath $_ -Force -ErrorAction SilentlyContinue; if ($i) { $i.FullName.TrimEnd('\') } else { $_.TrimEnd('\') } })
    $stack = New-Object 'System.Collections.Generic.Stack[object]'
    $stack.Push(@($Source.TrimEnd('\'), $Destination.TrimEnd('\'), 0))
    Start-CopyStep -Source $Source -Label ('Cloud\{0}' -f (Split-Path -Leaf $Source.TrimEnd('\')))
    while ($stack.Count) {
        $current = $stack.Pop(); $srcDir = $current[0]; $dstDir = $current[1]; $depth = $current[2]
        try { $entries = @([IO.DirectoryInfo]::new($srcDir).EnumerateFileSystemInfos()) }
        catch { $stats.Failed++; [void]$script:CopyFailures.Add([pscustomobject]@{ Code = 'Ordner nicht lesbar'; Path = $srcDir }); continue }
        foreach ($entry in $entries) {
            if ($entry.Name -like '.*') { continue }
            $attr = [int]$entry.Attributes
            if ($entry -is [IO.DirectoryInfo]) {
                if (($attr -band 0x2) -and ($attr -band 0x4)) { continue }   # versteckt + System
                if ($depth -ge 40 -or @($exclude | Where-Object { $_ -ieq $entry.FullName.TrimEnd('\') }).Count) { continue }
                $stack.Push(@($entry.FullName, (Join-Path $dstDir $entry.Name), ($depth + 1))); continue
            }
            if ($entry.Name -in 'desktop.ini','thumbs.db' -or (($attr -band 0x2) -and ($attr -band 0x4))) { continue }
            if ($attr -band (0x1000 -bor 0x40000 -bor 0x400000)) { $stats.OnlineOnly++; continue }
            $target = Join-Path $dstDir $entry.Name
            try {
                if (-not (Test-Path -LiteralPath $dstDir -PathType Container)) { New-Item -ItemType Directory -Path $dstDir -Force | Out-Null }
                if (Test-Path -LiteralPath $target -PathType Leaf) { [IO.File]::SetAttributes($target, [IO.FileAttributes]::Normal) }
                [IO.File]::Copy($entry.FullName, $target, $true)
                [IO.File]::SetLastWriteTimeUtc($target, $entry.LastWriteTimeUtc)
                $stats.Copied++; $stats.Bytes += ([IO.FileInfo]$entry).Length
                if ($script:CopyPlan) { $script:CopyPlan.Current = [Math]::Min([long]$script:CopyPlan.Size, [long]$stats.Bytes); Show-CopyProgress }
            } catch { $stats.Failed++; [void]$script:CopyFailures.Add([pscustomobject]@{ Code = 'Kopie'; Path = $entry.FullName }) }
        }
    }
    Complete-CopyStep
    return $stats
}

# ---- Liste der installierten Programme (gleiche Funktion in WinLiveStick und System-Service-Kit)
$script:SubscriptionSoftwarePatterns = @(
    # Zusatzsoftware, die ungewollt installiert sein oder Probleme machen kann (im Kundenbericht
    # unter 'Weitere Hinweise'). Gleiche Liste in WinLiveStick und System-Service-Kit. Der ERSTE Treffer zählt:
    # PUP vor Sicherheit (McAfee WebAdvisor, 'Secure Browser'), Optimierung vor Sicherheit (AVG TuneUp, Avast Cleanup).
    # PUP: Adware, Browser-Entführer, Toolbars, mitinstallierte Beigaben
    @('(?i)\b(McAfee WebAdvisor|McAfee Security Scan|Norton Safe Web|Norton Security Scan)\b', 'PUP'),
    @('(?i)\b(Avast|AVG|Norton|CCleaner|Avira) (Secure |Safe |Private )?Browser\b', 'PUP'),
    @('(?i)\b(Wave ?Browser|OneLaunch|WebDiscover|Shift Browser|Web Companion|Search ?Baron|Search ?Protect|Snap\.Do|MyPC Backup|Coupon Printer|WildTangent|PC App Store|Pokki)\b', 'PUP'),
    @('(?i)\b(Ask Toolbar|Yahoo!? Toolbar|Conduit|Babylon|Delta Toolbar|Mindspark|MyWay|Iminent|Wajam|Linkury|Crossrider|Superfish)\b', 'PUP'),
    @('(?i)\b(RAV Endpoint Protection|RAV Antivirus|RAV VPN|Hola VPN|Hola Better Internet)\b', 'PUP'),
    @('(?i)(µTorrent|\buTorrent\b|^BitTorrent\b)', 'PUP'),
    @('(?i)^Chromium$', 'PUP'),
    # Bloatware : vom Hersteller bzw. von Windows vorinstallierte Beigaben.
    # Werbe-App = Spiele/Shopping-Werbung (kann weg, jederzeit wieder installierbar); Herstellerbeigabe = Willkommens-/Werbe-
    # programme der Gerätehersteller (kann weg; Treiber-/Support-Werkzeuge wie Vantage, HP Support Assistant, MyASUS,
    # SupportAssist bewusst NICHT aufgeführt); Testversion = mit dem Kunden klären (läuft ab bzw. wird zum Abo).
    @('(?i)\b(Candy Crush|Bubble Witch|Farm Heroes|Royal Match|Hidden City|March of Empires|Disney Magic Kingdoms|Dragon Mania|Booking\.com)\b', 'Werbe-App'),
    @('(?i)\b(HP JumpStart|HP Documentation|HP Connection Optimizer|HP QuickDrop|Dell Digital Delivery|Dell Customer Connect|Acer Jumpstart|Acer Collection|Acer Portal|Lenovo Now|Lenovo Welcome|ASUS GiftBox)\b', 'Herstellerbeigabe'),
    @('(?i)\b(CyberLink (Power2Go|PowerDirector|PowerDVD|PhotoDirector|YouCam|Media Suite)|ExpressVPN|Dropbox Promotion|Dropbox 25 GB)\b', 'Testversion'),
    # Optimierung: "Tuning"-, Cleaner- und Treiber-Update-Programme (meist Abo, oft übertriebene Fehlermeldungen)
    @('(?i)\b(TuneUp|Avast Cleanup|AVG Cleaner|Norton Utilities|Avast Driver Updater|AVG Driver Updater)\b', 'Optimierung'),
    @('(?i)\b(Restoro|Fortect|Reimage)\b', 'Optimierung'), @('(?i)\b(Advanced SystemCare|Driver Booster)\b', 'Optimierung'),
    @('(?i)\b(Driver ?Easy|DriverFix|Driver Support|Driver Updater|DriverMax|Driver Genius|Outbyte)\b', 'Optimierung'),
    @('(?i)\b(PC Optimizer|PC Cleaner|PC Repair|Total System Care|WinZip System Utilities|SlimCleaner|Advanced PC Cleanup|Smart PC Care|Systweak|Auslogics BoostSpeed|CCleaner|CleanMyPC)\b', 'Optimierung'),
    # Sicherheit: kostenpflichtige bzw. werbefinanzierte Virenschutz-Suiten (Microsoft Defender genügt in der Regel)
    @('(?i)\bTotal ?AV\b', 'Sicherheit'), @('(?i)\bMcAfee\b', 'Sicherheit'), @('(?i)^Norton\b', 'Sicherheit'), @('(?i)^AVG\b', 'Sicherheit'),
    @('(?i)^Avast\b', 'Sicherheit'), @('(?i)\bG ?DATA\b', 'Sicherheit'), @('(?i)\bBullGuard\b', 'Sicherheit'), @('(?i)\bKaspersky\b', 'Sicherheit'),
    @('(?i)\bBitdefender\b', 'Sicherheit'), @('(?i)^ESET\b', 'Sicherheit'), @('(?i)\bAvira\b', 'Sicherheit'), @('(?i)^Panda (Dome|Free|Security|Antivirus|Internet|Global)', 'Sicherheit'),
    @('(?i)\bTrend Micro\b', 'Sicherheit'), @('(?i)\bF-Secure\b', 'Sicherheit'), @('(?i)\bWebroot\b', 'Sicherheit'), @('(?i)\bSophos Home\b', 'Sicherheit'),
    @('(?i)\bScanguard\b', 'Sicherheit'), @('(?i)\bPC Matic\b', 'Sicherheit'), @('(?i)\bShield Antivirus\b', 'Sicherheit'), @('(?i)\b(Segurazo|SAntivirus)\b', 'Sicherheit'),
    @('(?i)\bByteFence\b', 'Sicherheit'), @('(?i)\bVIPRE\b', 'Sicherheit'), @('(?i)\bSurfshark Antivirus\b', 'Sicherheit'), @('(?i)\bWISO Internet Security\b', 'Sicherheit'),
    @('(?i)\bAshampoo Anti-?Virus\b', 'Sicherheit'),
    # Veraltet: keine Sicherheitsupdates mehr
    @('(?i)\b(Adobe Flash Player|Shockwave Player|Microsoft Silverlight|QuickTime)\b', 'Veraltet')
)

function Get-SubscriptionSoftware {
    # Sucht Zusatzsoftware (Abo-Sicherheit, Optimierer, PUP, veraltet) in den Uninstall-Schlüsseln. $Roots = Liste @(RegistryKey-Basis, Pfad).
    # Online: Standard (HKLM 64/32 Bit + HKU\<Sid>). Liefert Objekte Name, Category (Sicherheit|Optimierung).
    param([object[]]$Roots, [string]$UserSid)
    if (-not $Roots) {
        $Roots = @(,@([Microsoft.Win32.Registry]::LocalMachine, 'SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall'))
        $Roots += ,@([Microsoft.Win32.Registry]::LocalMachine, 'SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall')
        if ($UserSid) { $Roots += ,@([Microsoft.Win32.Registry]::Users, "$UserSid\Software\Microsoft\Windows\CurrentVersion\Uninstall") }
    }
    $found = @{}
    foreach ($root in $Roots) {
        $key = $null; try { $key = $root[0].OpenSubKey($root[1]) } catch {}
        if (-not $key) { continue }
        try {
            foreach ($name in $key.GetSubKeyNames()) {
                $k = $null; try { $k = $key.OpenSubKey($name) } catch {}
                if (-not $k) { continue }
                try {
                    $dn = ([string]$k.GetValue('DisplayName')).Trim()
                    if (-not $dn -or $dn -match '(?i)Microsoft Defender|Windows Defender|Windows-Sicherheit') { continue }
                    if ([string]$k.GetValue('SystemComponent') -eq '1' -or $k.GetValue('ParentKeyName')) { continue }
                    foreach ($p in $script:SubscriptionSoftwarePatterns) {
                        if ($dn -match $p[0]) { if (-not $found.ContainsKey($dn)) { $found[$dn] = [pscustomobject]@{ Name = $dn; Category = $p[1] } }; break }
                    }
                } finally { $k.Close() }
            }
        } finally { $key.Close() }
    }
    return @($found.Values | Sort-Object Category, Name)
}

# ---- Intel Core 13./14. Generation Desktop: Vmin-Shift-Instabilität (Stick + Kit identisch)
# Von Intel bestätigt: betroffene Desktop-Prozessoren werden durch zu hohe Spannungen instabil bzw. dauerhaft geschädigt
# (Abstürze in Spielen, Shader-/Entpackfehler, WHEA 19, Bluescreens). Abhilfe nur per BIOS-Update mit Mikrocode:
# 0x125 (06/2024), 0x129 (08/2024), 0x12B (09/2024), 0x12F (05/2025, aktuell). Bereits geschädigte CPUs heilt das nicht ->
# Garantie (Intel hat sie um 2 Jahre verlängert). Nicht betroffen: 12. Generation, Mobilprozessoren, Core Ultra.
# Erkennung über die CPU-Kennung: Model 183 (0xB7, Raptor-Lake-Chip, auch HX-Mobil) -> mindestens 0x12F (Mobil ausgenommen);
# Model 191 (0xBF) und 151 (0x97) = Alder-Lake-Chip (12. Gen sowie kleinere 13./14.-Gen-i5 wie 13400/14400) -> nicht betroffen.
function Get-IntelRaptorLakeInfo {
    $result = [pscustomobject]@{ Cpu = ''; Model = 0; Revision = $null; RevisionText = 'unbekannt'; Generation = ''; Affected = $false; Mobile = $false; MinRevision = $null; NeedsUpdate = $false }
    try {
        $key = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey('HARDWARE\DESCRIPTION\System\CentralProcessor\0')
        if (-not $key) { return $result }
        try {
            $result.Cpu = ([string]$key.GetValue('ProcessorNameString')).Trim()
            if ([string]$key.GetValue('VendorIdentifier') -ne 'GenuineIntel') { return $result }
            if ([string]$key.GetValue('Identifier') -match 'Family 6 Model (\d+)') { $result.Model = [int]$Matches[1] }
            $bytes = $key.GetValue('Update Revision')
            if ($bytes -is [byte[]]) {
                if ($bytes.Length -ge 8) { $result.Revision = [BitConverter]::ToUInt32($bytes, 4) } elseif ($bytes.Length -ge 4) { $result.Revision = [BitConverter]::ToUInt32($bytes, 0) }
                if ($null -ne $result.Revision) { $result.RevisionText = '0x{0:X}' -f $result.Revision }
            }
        } finally { $key.Close() }
    } catch { return $result }
    $result.Mobile = ($result.Cpu -match '(?i)\b1[34]\d{3}(H|HX|P|U)\b')
    switch ($result.Model) {
        151 { $result.Generation = '12. Generation (Alder Lake)' }
        154 { $result.Generation = '12. Generation (Alder Lake, mobil)' }
        183 { $result.Generation = '13./14. Generation (Raptor Lake)'; $result.MinRevision = 0x12F; $result.Affected = -not $result.Mobile }
        191 { $result.Generation = '13./14. Generation mit Alder-Lake-Chip (z. B. i5-13400/14400 H0) – laut Intel nicht von Vmin Shift betroffen' }
        186 { $result.Generation = '13./14. Generation (mobil)' }
    }
    if ($result.Affected -and $null -ne $result.Revision -and $result.Revision -lt $result.MinRevision) { $result.NeedsUpdate = $true }
    return $result
}

function Get-IntelRaptorLakeAdvice {
    # Technikertext zur Vmin-Shift-Prüfung; '' wenn nichts zu tun.
    param($Info)
    if (-not $Info -or -not $Info.Affected) { return '' }
    $min = '0x{0:X}' -f $Info.MinRevision
    if ($Info.NeedsUpdate) { return ("Intel-Prozessor {0} gehört zu den von der Instabilität (Vmin Shift) betroffenen 13./14.-Gen-Desktop-CPUs und läuft mit Mikrocode {1} (mindestens {2} nötig): BIOS des Mainboards aktualisieren, danach 'Intel Default Settings' im BIOS. Treten bereits Abstürze/WHEA-Fehler auf, kann die CPU geschädigt sein – das heilt das Update nicht (Intel-Garantie wurde um 2 Jahre verlängert)." -f $Info.Cpu, $Info.RevisionText, $min) }
    if ($null -eq $Info.Revision) { return ("Intel-Prozessor {0} gehört zu den von der Instabilität (Vmin Shift) betroffenen 13./14.-Gen-Desktop-CPUs; Mikrocode nicht lesbar: BIOS-Version prüfen (Mikrocode mindestens {1})." -f $Info.Cpu, $min) }
    return ''
}
function Get-IntelCpuDamageAdvice {
    # Verdacht auf eine bereits geschädigte CPU (Vmin Shift): betroffene CPU + Instabilitätszeichen. '' = kein Verdacht.
    # Eine Schädigung lässt sich per Software nicht sicher nachweisen – nur über Anzeichen und einen Belastungstest mit Fehlererkennung.
    param($Info, [int]$Whea, [int]$Bluescreens, [int]$CrashApps, [int]$Days = 30)
    if (-not $Info -or -not $Info.Affected) { return '' }
    $signs = @()
    if ($Whea -ge 1) { $signs += ('{0}x WHEA-Hardwarefehler' -f $Whea) }
    if ($Bluescreens -ge 2) { $signs += ('{0} Abstürze mit Bluescreen' -f $Bluescreens) }
    if ($CrashApps -ge 3) { $signs += ('Abstürze in {0} verschiedenen Programmen' -f $CrashApps) }
    if (-not $signs.Count) { return '' }
    $min = '0x{0:X}' -f $Info.MinRevision
    if ($Info.NeedsUpdate) { $state = ("Mikrocode {0} ist noch alt: zuerst BIOS aktualisieren (mindestens {1}) und 'Intel Default Settings' setzen, erst danach testen." -f $Info.RevisionText, $min) }
    elseif ($null -eq $Info.Revision) { $state = ("Mikrocode nicht lesbar: BIOS-Version prüfen (mindestens {0}), danach testen." -f $min) }
    else { $state = ("Mikrocode {0} enthält das Update bereits – traten die Abstürze auch NACH dem BIOS-Update auf, ist die CPU sehr wahrscheinlich geschädigt." -f $Info.RevisionText) }
    return ("Verdacht auf geschädigte CPU: {0} (betroffene Intel-13./14.-Gen-Serie) zeigt Instabilitätszeichen ({1}; letzte {2} Tage). {3} Nachweis: Arbeitsspeicher ausschließen (MemTest86), dann Belastungstest MIT Fehlererkennung 30–60 min (y-cruncher, zusätzlich Prime95 Small FFTs; HeavyLoad erkennt keine Rechenfehler). Rechenfehler, neue WHEA-Fehler oder Abstürze = CPU geschädigt -> über Händler/Intel in Garantie geben (um 2 Jahre verlängert); das BIOS-Update heilt sie nicht." -f $Info.Cpu, ($signs -join ', '), $Days, $state)
}
# ---- UEFI/ACPI-Firmware (Stick + Kit identisch): Secure-Boot-Zertifikate 2023 und Windows-Schlüssel des Herstellers (MSDM)
# Die Microsoft-Zertifikate von 2011 (KEK CA 2011, UEFI CA 2011, Windows Production PCA 2011) laufen ab Juni 2026 ab.
# Geräte starten weiter, bekommen ohne 'Windows UEFI CA 2023' (db) bzw. 'Microsoft Corporation KEK 2K CA 2023' (KEK)
# aber keine neuen Sicherheitsupdates für den Startvorgang mehr (Start-Manager, Sperrliste dbx).
# Gelesen wird direkt aus den UEFI-Variablen (online und im PE gleich, braucht Adminrechte); der Schlüssel aus der
# ACPI-Tabelle MSDM (ab Offset 56, 29 Zeichen) geht auch ohne Adminrechte und wird nur maskiert ausgegeben.
function Initialize-FirmwareApi {
    if ('WinLiveFirmware' -as [type]) { return $true }
    $source = @"
using System;
using System.Runtime.InteropServices;
public static class WinLiveFirmware {
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool GetFirmwareType(out int type);
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)] static extern uint GetFirmwareEnvironmentVariableExW(string name, string guid, byte[] buffer, uint size, out uint attributes);
    [DllImport("kernel32.dll", SetLastError = true)] static extern uint GetSystemFirmwareTable(uint provider, uint id, byte[] buffer, uint size);
    [DllImport("kernel32.dll")] static extern IntPtr GetCurrentProcess();
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr handle);
    [DllImport("advapi32.dll", SetLastError = true)] static extern bool OpenProcessToken(IntPtr process, uint access, out IntPtr token);
    [DllImport("advapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)] static extern bool LookupPrivilegeValueW(string system, string name, out long luid);
    [StructLayout(LayoutKind.Sequential, Pack = 4)] struct TokenPrivilege { public int Count; public long Luid; public int Attributes; }
    [DllImport("advapi32.dll", SetLastError = true)] static extern bool AdjustTokenPrivileges(IntPtr token, bool disableAll, ref TokenPrivilege state, int length, IntPtr previous, IntPtr returnLength);
    public static int LastError;
    public static int FirmwareType() { int t; try { if (GetFirmwareType(out t)) { return t; } } catch { } return 0; }
    public static bool EnablePrivilege(string name) {
        IntPtr token;
        if (!OpenProcessToken(GetCurrentProcess(), 0x28, out token)) { return false; }
        try {
            long luid;
            if (!LookupPrivilegeValueW(null, name, out luid)) { return false; }
            TokenPrivilege tp = new TokenPrivilege(); tp.Count = 1; tp.Luid = luid; tp.Attributes = 2;
            if (!AdjustTokenPrivileges(token, false, ref tp, 0, IntPtr.Zero, IntPtr.Zero)) { return false; }
            return Marshal.GetLastWin32Error() == 0;
        } finally { CloseHandle(token); }
    }
    public static byte[] ReadVariable(string name, string guid) {
        uint size = 65536; LastError = 0;
        for (int i = 0; i < 4; i++) {
            byte[] buffer = new byte[size]; uint attributes;
            uint read = GetFirmwareEnvironmentVariableExW(name, guid, buffer, size, out attributes);
            if (read > 0) { byte[] result = new byte[read]; Array.Copy(buffer, result, read); return result; }
            LastError = Marshal.GetLastWin32Error();
            if (LastError == 122) { size *= 4; continue; }
            return null;
        }
        return null;
    }
    public static byte[] ReadAcpiTable(string signature) {
        uint id = (uint)(signature[0] | (signature[1] << 8) | (signature[2] << 16) | (signature[3] << 24));
        uint size = GetSystemFirmwareTable(0x41435049, id, null, 0);
        if (size == 0) { return null; }
        byte[] buffer = new byte[size];
        if (GetSystemFirmwareTable(0x41435049, id, buffer, size) == 0) { return null; }
        return buffer;
    }
}
"@
    try { Add-Type -TypeDefinition $source -ErrorAction Stop; return $true } catch { return $false }
}

function Get-SecureBootCertInfo {
    # Firmware (UEFI/BIOS), Secure Boot an/aus und ob die Microsoft-Zertifikate 2023 in db/KEK stehen ($null = nicht lesbar).
    $r = [pscustomobject]@{ Firmware = 'unbekannt'; Readable = $false; Supported = $null; SecureBoot = $null; SetupMode = $null; Db2023 = $null; Kek2023 = $null; DefaultDb2023 = $null; Error = '' }
    if (-not (Initialize-FirmwareApi)) { $r.Error = 'Firmware-Schnittstelle nicht verfügbar'; return $r }
    switch ([WinLiveFirmware]::FirmwareType()) { 1 { $r.Firmware = 'BIOS' } 2 { $r.Firmware = 'UEFI' } }
    if ($r.Firmware -ne 'UEFI') { return $r }
    [void][WinLiveFirmware]::EnablePrivilege('SeSystemEnvironmentPrivilege')
    $global = '{8BE4DF61-93CA-11D2-AA0D-00E098032B8C}'; $dbGuid = '{D719B2CB-3D3A-4596-A3BC-DAD00E67656F}'
    $state = [WinLiveFirmware]::ReadVariable('SecureBoot', $global)
    if ($null -eq $state) {
        # 203 = Variable fehlt -> Firmware kann kein Secure Boot; 1314 = Recht fehlt (ohne Adminrechte)
        if ([WinLiveFirmware]::LastError -eq 203) { $r.Readable = $true; $r.Supported = $false; $r.SecureBoot = $false }
        else { $r.Error = ('UEFI-Variablen nicht lesbar (Code {0}{1})' -f [WinLiveFirmware]::LastError, $(if ([WinLiveFirmware]::LastError -eq 1314) { ', Adminrechte nötig' } else { '' })) }
        return $r
    }
    $r.Readable = $true; $r.Supported = $true; $r.SecureBoot = ($state.Length -ge 1 -and $state[0] -eq 1)
    $db = [WinLiveFirmware]::ReadVariable('db', $dbGuid); $kek = [WinLiveFirmware]::ReadVariable('KEK', $global)
    $setup = [WinLiveFirmware]::ReadVariable('SetupMode', $global); if ($null -ne $setup -and $setup.Length) { $r.SetupMode = ($setup[0] -eq 1) }
    # Setup-Modus = keine Schlüssel hinterlegt (db/KEK fehlen, Code 203); dbDefault = Werksschlüssel der Firmware (Stand nach 'Werkschlüssel laden')
    if ($null -ne $db) { $r.Db2023 = [Text.Encoding]::ASCII.GetString($db).Contains('Windows UEFI CA 2023') }
    $dbDefault = [WinLiveFirmware]::ReadVariable('dbDefault', $global); if ($null -ne $dbDefault) { $r.DefaultDb2023 = [Text.Encoding]::ASCII.GetString($dbDefault).Contains('Windows UEFI CA 2023') }
    if ($null -ne $kek) { $text = [Text.Encoding]::ASCII.GetString($kek); $r.Kek2023 = ($text.Contains('KEK 2K CA 2023') -or $text.Contains('KEK CA 2023')) }
    return $r
}

function Get-SecureBootCertAdvice {
    # Technikertext, wenn bei eingeschaltetem Secure Boot die Zertifikate 2023 fehlen; sonst ''.
    param($Info)
    if (-not $Info -or -not $Info.Readable -or -not $Info.SecureBoot) { return '' }
    $missing = @()
    if ($Info.Db2023 -eq $false) { $missing += "'Windows UEFI CA 2023' (db)" }
    if ($Info.Kek2023 -eq $false) { $missing += "'Microsoft KEK 2K CA 2023' (KEK)" }
    if (-not $missing.Count) { return '' }
    return ("Secure-Boot-Zertifikate 2023 fehlen: {0}. Die Microsoft-Zertifikate von 2011 laufen ab Juni 2026 ab – der PC startet weiter, bekommt aber keine neuen Sicherheitsupdates für den Startvorgang mehr. Windows-Updates installieren (Microsoft verteilt die Zertifikate schrittweise), sonst Secure-Boot-Update von Hand anstoßen bzw. BIOS des Herstellers aktualisieren." -f ($missing -join ', '))
}

function Get-FirmwareProductKey {
    # Windows-Schlüssel des Herstellers aus der ACPI-Tabelle MSDM (vorinstallierte Geräte ab Windows 8). Nur maskiert.
    $r = [pscustomobject]@{ Readable = $false; Present = $false; Masked = '' }
    if (-not (Initialize-FirmwareApi)) { return $r }
    $table = $null
    try { $table = [WinLiveFirmware]::ReadAcpiTable('MSDM'); $r.Readable = $true } catch { return $r }
    if ($null -eq $table -or $table.Length -lt 85) { return $r }
    $key = [Text.Encoding]::ASCII.GetString($table, 56, 29)
    if ($key -match '^[A-Z0-9]{5}(-[A-Z0-9]{5}){4}$') { $r.Present = $true; $r.Masked = 'XXXXX-XXXXX-XXXXX-XXXXX-' + $key.Substring(24) }
    return $r
}
# ---- Prüfsummen (Stick + Kit identisch): Pruefsummen.txt entsteht beim Abgleich der Sticks (SHA256 der eigenen Skripte).
# Erkennt unvollständige/beschädigte Kopien und unbemerkte Änderungen – nicht jemanden, der auch die Liste neu erzeugt.
function Test-ToolkitIntegrity {
    param([string]$Root = $PSScriptRoot)
    $r = [pscustomobject]@{ Present = $false; Created = ''; Changed = @(); Missing = @(); Extra = @() }
    $list = Join-Path $Root 'Pruefsummen.txt'
    if (-not (Test-Path -LiteralPath $list -PathType Leaf)) { return $r }
    $r.Present = $true
    $expected = @{}
    foreach ($line in [IO.File]::ReadAllLines($list, [Text.Encoding]::UTF8)) {
        if ($line -match '^#.*erzeugt\s+(.+)$') { $r.Created = $Matches[1].Trim(); continue }
        if ($line -match '^([0-9A-Fa-f]{64})\s+(.+)$') { $expected[$Matches[2].Trim()] = $Matches[1].ToUpperInvariant() }
    }
    $rootFull = ([IO.Path]::GetFullPath($Root)).TrimEnd('\') + '\'
    $actual = @{}
    foreach ($file in @(Get-ChildItem -LiteralPath $Root -Recurse -File -Force -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in '.ps1', '.psm1', '.bat', '.cmd', '.vbs' })) {
        $rel = $file.FullName.Substring($rootFull.Length)
        if ($rel -match '^(Protokolle|sources)\\') { continue }
        $actual[$rel] = $file.FullName
    }
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        foreach ($rel in @($expected.Keys)) {
            if (-not $actual.ContainsKey($rel)) { $r.Missing += $rel; continue }
            $hash = ''
            try { $fs = [IO.File]::OpenRead($actual[$rel]); try { $hash = [BitConverter]::ToString($sha.ComputeHash($fs)).Replace('-', '') } finally { $fs.Dispose() } } catch {}
            if ($hash -ne $expected[$rel]) { $r.Changed += $rel }
        }
    } finally { $sha.Dispose() }
    foreach ($rel in @($actual.Keys)) { if (-not $expected.ContainsKey($rel)) { $r.Extra += $rel } }
    return $r
}

function Confirm-ToolkitIntegrity {
    # Beim Start: weichen Skripte von Pruefsummen.txt ab, warnen und nur auf ausdrücklichen Wunsch starten. $false = beenden.
    param([string]$Name)
    $check = $null
    try { $check = Test-ToolkitIntegrity } catch { return $true }
    if (-not $check.Present -or -not ($check.Changed.Count + $check.Missing.Count + $check.Extra.Count)) { return $true }
    $lines = @()
    foreach ($x in $check.Changed) { $lines += 'geändert:  ' + $x }
    foreach ($x in $check.Missing) { $lines += 'fehlt:     ' + $x }
    foreach ($x in $check.Extra) { $lines += 'zusätzlich: ' + $x }
    if ($lines.Count -gt 12) { $lines = @($lines[0..11]) + ('… und {0} weitere' -f ($lines.Count - 12)) }
    $msg = "Die Programmdateien von {0} stimmen nicht mit der Prüfsummenliste{1} überein:`r`n`r`n{2}`r`n`r`nMögliche Ursachen: unvollständige Kopie, defekter Datenträger oder eine nachträgliche, nicht abgeglichene Änderung. Programm neu auf den Stick kopieren bzw. den Stick neu abgleichen.`r`n`r`nTrotzdem starten?" -f $Name, $(if ($check.Created) { ' vom ' + $check.Created } else { '' }), ($lines -join "`r`n")
    Add-Type -AssemblyName System.Windows.Forms
    return ([Windows.Forms.MessageBox]::Show($msg, ('{0} – Prüfsummen' -f $Name), 'YesNo', 'Warning', 'Button2') -eq [Windows.Forms.DialogResult]::Yes)
}
# ---- Treiber mit bekannten Startproblemen (Stick + Kit identisch)
# PxHlpa64.sys bis 3.1.16 (Sonic/Roxio/Corel-Brennsoftware, ältere Adobe Photoshop Elements): Windows 11 24H2 bis 26H2 startet
# mit aktivierter virtualisierungsbasierter Sicherheit (VBS) nach den Updates ab 28.10.2026 nicht mehr (Startlogo hängt,
# Neustartschleife, automatische Reparatur). Von Microsoft am 02.12.2026 bestätigt, mit KB5135566 (08.12.2026) behoben, Recovery-Update
# KB5143112 (26H1: KB5143091) – Techniker-News 14.12.2026. Abhilfe ohne Update: Treiber umbenennen,
# danach die Software aktualisieren (ab 3.1.17) oder deinstallieren.
$script:KnownProblemDrivers = @(
    [pscustomobject]@{
        File         = 'PxHlpa64.sys'
        FixedVersion = [version]'3.1.17'
        Software     = 'ältere Brennsoftware (Sonic, Roxio, Corel) bzw. ältere Adobe Photoshop Elements'
        Problem      = 'Windows 11 (24H2 bis 26H2) startet mit aktivierter virtualisierungsbasierter Sicherheit (VBS) nach den Updates ab 28.10.2026 nicht mehr (Startlogo, Neustartschleife, automatische Reparatur) – von Microsoft am 02.12.2026 bestätigt, mit dem Windows-Update vom 08.12.2026 (KB5135566) behoben; Notfall-Wiederherstellung über Quick Machine Recovery (KB5143112)'
    }
)

function Get-KnownProblemDrivers {
    # Liefert vorhandene Treiber aus $script:KnownProblemDrivers, deren Version unter der korrigierten liegt (oder nicht lesbar ist).
    param([string]$WindowsRoot = ($env:SystemDrive + '\'))
    $result = @()
    foreach ($d in $script:KnownProblemDrivers) {
        $path = Join-Path $WindowsRoot ('Windows\System32\drivers\' + $d.File)
        $exists = $false
        try { $exists = [IO.File]::Exists($path) } catch {}
        if (-not $exists) { continue }
        $ver = $null; $text = ''
        try {
            $vi = [Diagnostics.FileVersionInfo]::GetVersionInfo($path)
            if ($vi.FileMajorPart -or $vi.FileMinorPart -or $vi.FileBuildPart) { $ver = New-Object Version ([int]$vi.FileMajorPart), ([int]$vi.FileMinorPart), ([int]$vi.FileBuildPart), ([int]$vi.FilePrivatePart) }
            $text = ([string]$vi.FileVersion).Trim()
        } catch {}
        if ($ver -and $ver -ge $d.FixedVersion) { continue }
        $result += [pscustomobject]@{
            File = $d.File; Path = $path; FixedVersion = [string]$d.FixedVersion; Software = $d.Software; Problem = $d.Problem
            Version = $(if ($ver) { [string]$ver } elseif ($text) { $text } else { 'unbekannt' })
        }
    }
    return $result
}

# ---- Supportende der Windows-11-Versionen (Stick + Kit identisch). Quelle: Microsoft Lifecycle/Release Health (Stand 14.12.2026,
# Techniker-News). Home/Pro/Pro Education/Pro for Workstations 24 Monate, Enterprise/Education/IoT Enterprise 36 Monate; LTSC hat
# eigene Fristen (nicht geprüft). Windows 10 bewertet das Kit gesondert (Windows-11-Tauglichkeit). Neue Versionen hier nachtragen.
$script:WindowsServicingEnd = @(
    [pscustomobject]@{ Version = '21H2'; Build = 22000; Consumer = [datetime]'2023-10-10'; Enterprise = [datetime]'2024-10-08' }
    [pscustomobject]@{ Version = '22H2'; Build = 22621; Consumer = [datetime]'2024-10-08'; Enterprise = [datetime]'2025-10-14' }
    [pscustomobject]@{ Version = '23H2'; Build = 22631; Consumer = [datetime]'2025-11-11'; Enterprise = [datetime]'2026-11-10' }
    [pscustomobject]@{ Version = '24H2'; Build = 26100; Consumer = [datetime]'2026-10-13'; Enterprise = [datetime]'2027-10-12' }
)

function Get-WindowsServicingAdvice {
    # $null = Version unbekannt bzw. nicht in der Tabelle (Windows 10, LTSC, neuere Version). Sonst Version, Gruppe, Ende, Expired und
    # Text = Empfehlung ('Windows-Version ohne Sicherheitsupdates: …' bzw. 'Windows-Version: Supportende …' ab 60 Tagen vorher, sonst '').
    param([string]$Edition, [string]$Build, [string]$DisplayVersion, [datetime]$Today = (Get-Date))
    $b = 0; [void][int]::TryParse(([string]$Build).Split('.')[0], [ref]$b)
    if ($b -lt 22000 -or $Edition -match '(?i)EnterpriseS|Server') { return $null }
    $entry = $null
    if ($DisplayVersion) { $entry = @($script:WindowsServicingEnd | Where-Object { $_.Version -eq $DisplayVersion.Trim().ToUpperInvariant() }) | Select-Object -First 1 }
    if (-not $entry) { $entry = @($script:WindowsServicingEnd | Where-Object { $_.Build -eq $b }) | Select-Object -First 1 }
    if (-not $entry) { return $null }
    $enterprise = ($Edition -match '(?i)^(Enterprise|Education|IoTEnterprise)')
    $end = if ($enterprise) { $entry.Enterprise } else { $entry.Consumer }
    $group = if ($enterprise) { 'Enterprise/Education' } else { 'Home/Pro' }
    $how = if ($entry.Version -eq '24H2') { 'von 24H2 aus nur kleines Aktivierungspaket mit einem Neustart' } else { 'Windows-11-Installationsassistent bzw. aktuelle ISO, Dateien und Apps behalten' }
    $expired = ($Today.Date -gt $end)
    $text = ''
    if ($expired) { $text = ("Windows-Version ohne Sicherheitsupdates: Windows 11 {0} ({1}) wird seit {2:dd.MM.yyyy} nicht mehr unterstützt – Funktionsupdate auf Version 25H2 oder neuer installieren (Einstellungen > Windows Update; {3})." -f $entry.Version, $group, $end, $how) }
    elseif ($end -le $Today.Date.AddDays(60)) { $text = ("Windows-Version: Supportende am {0:dd.MM.yyyy} für Windows 11 {1} ({2}) – Funktionsupdate auf Version 25H2 oder neuer einplanen ({3})." -f $end, $entry.Version, $group, $how) }
    return [pscustomobject]@{ Version = $entry.Version; Group = $group; End = $end; Expired = $expired; Text = $text }
}

function Invoke-WindowsServicingCheck {
    # Supportende der installierten Windows-11-Version: Protokollzeile + Empfehlung über $Recommend.
    param([scriptblock]$Recommend)
    try {
        $cv = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction Stop
        $adv = Get-WindowsServicingAdvice -Edition ([string]$cv.EditionID) -Build ([string]$cv.CurrentBuildNumber) -DisplayVersion ([string]$cv.DisplayVersion)
        if (-not $adv) { return }
        Write-TaskLog ("Windows-Version {0} ({1}): Sicherheitsupdates bis {2:dd.MM.yyyy}{3}" -f $adv.Version, $adv.Group, $adv.End, $(if ($adv.Expired) { ' – ABGELAUFEN' } else { '' }))
        if ($adv.Text -and $Recommend) { & $Recommend $(if ($adv.Expired) { 3 } else { 6 }) $adv.Text }
    } catch { Write-TaskLog ("Supportende der Windows-Version nicht prüfbar: {0}" -f $_.Exception.Message) }
}

# ---- Bekannte Installationsfehler kumulativer Updates (Techniker-News 14.12.2026). Kb = betroffenes Update, Codes = Regex der
# Fehlercodes, Related = Update, das laut Microsoft vorher installiert war (nur Hinweis), Note = Stand laut Microsoft.
$script:KnownUpdateInstallIssues = @(
    [pscustomobject]@{
        Kb      = 'KB5135566'
        Codes   = '(?i)^0x800f(081f|0989|0993)$'
        Related = 'KB5127936'
        Note    = 'von Microsoft am 11.12.2026 bestätigt, seit 16.12.2026 gemildert (automatische Reparatur über Windows Update); bricht teils bei 99 % ab, betroffen vor allem Geräte mit der Vorschau KB5127936 vom 28.10.2026'
        # Abhilfe laut Microsoft (Stand 18.12.2026, Techniker-News 21.12.2026)
        Steps   = '1. Windows Update erneut ausführen (die Reparatur kommt automatisch), 2. falls weiter fehlgeschlagen: Einstellungen > System > Wiederherstellung > „Jetzt neu installieren“ (Apps und Dateien bleiben), 3. erst danach Inplace-Upgrade mit aktueller Windows-ISO'
    }
)

# Update-Verlauf von Windows Update (wie Einstellungen > Windows Update > Updateverlauf) im eigenen Prozess mit Zeitlimit.
# Die Ereignisse 19/20 (WindowsUpdateClient) protokolliert aktuelles Windows 11 nicht mehr zuverlässig (keine).
$script:WuHistoryJob = {
    $session = New-Object -ComObject Microsoft.Update.Session
    $searcher = $session.CreateUpdateSearcher()
    $count = $searcher.GetTotalHistoryCount()
    if ($count -le 0) { return }
    foreach ($h in $searcher.QueryHistory(0, [Math]::Min($count, 500))) {
        if ([int]$h.Operation -ne 1) { continue }   # 1 = Installation
        [pscustomobject]@{ Title = [string]$h.Title; Time = ([datetime]$h.Date).ToLocalTime(); Result = [int]$h.ResultCode; Code = ('0x{0:x8}' -f [int]$h.HResult) }
    }
}

function Invoke-WindowsUpdateFailureCheck {
    # Fehlgeschlagene Installationen von kumulativen/Sicherheitsupdates der letzten 30 Tage (Update-Verlauf, Ergebnis 4), die danach
    # nicht doch noch installiert wurden (Ergebnis 2/3). Protokollzeile + Empfehlung über $Recommend (bekannte Probleme s. o.).
    param([scriptblock]$Recommend)
    $history = @()
    $job = Start-Job -ScriptBlock $script:WuHistoryJob
    try {
        if (-not (Wait-Job -Job $job -Timeout 60)) { Write-TaskLog 'Windows-Update-Verlauf: keine Antwort nach 60 s – übersprungen.'; return }
        $history = @(Receive-Job -Job $job -ErrorAction Stop)
    } catch { Write-TaskLog ("Windows-Update-Verlauf nicht lesbar: {0}" -f $_.Exception.Message); return }
    finally { Remove-Job -Job $job -Force -ErrorAction SilentlyContinue }
    $kbOf = { param([string]$Title) $m = [regex]::Match($Title, '(?i)\bKB\d{6,8}\b'); if ($m.Success) { $m.Value.ToUpperInvariant() } else { '' } }
    $installed = @{}
    foreach ($h in @($history | Where-Object { $_.Result -in 2, 3 })) { $kb = & $kbOf $h.Title; if ($kb -and (-not $installed.ContainsKey($kb) -or $h.Time -gt $installed[$kb])) { $installed[$kb] = $h.Time } }
    $since = (Get-Date).AddDays(-30)
    $failed = @($history | Where-Object { $_.Result -eq 4 -and $_.Time -ge $since } | ForEach-Object {
        $title = $_.Title
        $known = @($script:KnownUpdateInstallIssues | Where-Object { $title -match ('(?i)\b' + $_.Kb + '\b') }).Count
        if (-not $known -and ($title -notmatch '(?i)kumulativ|cumulative|sicherheitsupdate|security update' -or $title -match '(?i)defender|intelligence|sicherheitsinformation|antimalware|malicious software|entfernen bösartiger')) { return }
        [pscustomobject]@{ Kb = (& $kbOf $title); Code = $(if ($_.Code -ne '0x00000000') { $_.Code } else { '' }); Time = $_.Time }
    } | Where-Object { $_.Kb })
    $groups = @($failed | Group-Object Kb | Where-Object { $last = ($_.Group | Sort-Object Time | Select-Object -Last 1); -not ($installed.ContainsKey($_.Name) -and $installed[$_.Name] -gt $last.Time) })
    if (-not $groups.Count) { Write-TaskLog 'Windows Update: keine offen fehlgeschlagenen Update-Installationen (30 Tage).'; return }
    $codeTexts = @{ '0x800f081f' = 'Quelldateien fehlen im Komponentenspeicher'; '0x80073712' = 'Komponentenspeicher beschädigt'; '0x800f0922' = 'Installationsschritt fehlgeschlagen, oft zu wenig Platz in der Systempartition' }
    foreach ($g in ($groups | Select-Object -First 3)) {
        $last = $g.Group | Sort-Object Time | Select-Object -Last 1
        $codeText = if ($last.Code -and $codeTexts.ContainsKey($last.Code)) { ' ({0})' -f $codeTexts[$last.Code] } else { '' }
        Write-TaskLog ("Windows Update: Installation von {0} fehlgeschlagen – {1}x seit {2:dd.MM.yyyy}, zuletzt {3:dd.MM.yyyy HH:mm}, Fehler {4}{5}" -f $g.Name, $g.Count, ($g.Group | Sort-Object Time | Select-Object -First 1).Time, $last.Time, $(if ($last.Code) { $last.Code } else { 'unbekannt' }), $codeText)
        if (-not $Recommend) { continue }
        $issue = @($script:KnownUpdateInstallIssues | Where-Object { $_.Kb -eq $g.Name -and $last.Code -match $_.Codes }) | Select-Object -First 1
        $head = "Windows-Update lässt sich nicht installieren: {0} – {1}x fehlgeschlagen, zuletzt {2:dd.MM.yyyy}, Fehler {3}{4}." -f $g.Name, $g.Count, $last.Time, $(if ($last.Code) { $last.Code } else { 'unbekannt' }), $codeText
        if ($issue) {
            $related = if ($issue.Related -and $installed.ContainsKey($issue.Related)) { (' Auf diesem PC war {0} installiert ({1:dd.MM.yyyy}).' -f $issue.Related, $installed[$issue.Related]) } else { '' }
            $steps = if ($issue.Steps) { $issue.Steps } else { "Kit 'Windows reparieren' ausführen und Windows Update erneut starten; bleibt der Fehler, Korrektur von Microsoft abwarten bzw. Inplace-Upgrade mit aktueller Windows-ISO (Dateien und Apps bleiben)" }
            & $Recommend 3 ("{0} Bekanntes Microsoft-Problem: {1}.{2} {3}." -f $head, $issue.Note, $related, $steps)
        } else {
            & $Recommend 3 ("{0} Kit 'Windows reparieren' ausführen (DISM/SFC), danach Windows Update erneut starten; bleibt der Fehler: Inplace-Upgrade mit aktueller Windows-ISO (Dateien und Apps bleiben)." -f $head)
        }
    }
}

function Invoke-KnownProblemDriverCheck {
    # Protokollzeile "HINWEIS Problemtreiber:..." (-> Kundenbericht) und Empfehlung über den übergebenen $recommend-Skriptblock.
    param([scriptblock]$Recommend)
    $list = @()
    try { $list = @(Get-KnownProblemDrivers) } catch { Write-TaskLog ("Prüfung auf bekannte Problemtreiber nicht möglich: {0}" -f $_.Exception.Message); return }
    if (-not $list.Count) {
        Write-TaskLog 'Bekannte Problemtreiber (PxHlpa64.sys < 3.1.17): keine gefunden.'
        # Früher abgeschaltete bzw. von Hand gelöschte Problemtreiber: Zustand nennen; ein verbliebener Dienst-Eintrag erzeugt bei jedem
        # Start 'Starttreiber nicht geladen' (Ereignis 7026) –.
        foreach ($d in $script:KnownProblemDrivers) {
            $svc = [IO.Path]::GetFileNameWithoutExtension($d.File)
            $file = Join-Path $env:WINDIR ('System32\drivers\' + $d.File)
            $renamed = @(Get-ChildItem -LiteralPath (Join-Path $env:WINDIR 'System32\drivers') -Filter ($d.File + '.*') -File -Force -ErrorAction SilentlyContinue)
            $svcKey = Test-Path -LiteralPath ('HKLM:\SYSTEM\CurrentControlSet\Services\' + $svc)
            if ([IO.File]::Exists($file)) { continue }
            if ($renamed.Count) { Write-TaskLog ("Problemtreiber {0}: abgeschaltet (umbenannt in {1}){2}." -f $d.File, $renamed[0].Name, $(if ($svcKey) { ', Dienst-Eintrag noch vorhanden' } else { '' })) }
            elseif ($svcKey) { Write-TaskLog ("Problemtreiber {0}: Datei entfernt, Dienst-Eintrag '{1}' noch vorhanden (Windows meldet bei jedem Start 'Starttreiber nicht geladen')." -f $d.File, $svc) }
            else { continue }
            if ($svcKey -and $Recommend) { & $Recommend 5 ("Rest des Problemtreibers {0}: Dienst-Eintrag entfernen (sc.exe delete {1}) bzw. zugehöriges Programm ({2}) deinstallieren – sonst bei jedem Start Ereignis 7026." -f $d.File, $svc, $d.Software) }
        }
        return
    }
    foreach ($kd in $list) {
        Write-TaskLog ("HINWEIS Problemtreiber: {0} Version {1} (behoben ab {2}) – {3}" -f $kd.Path, $kd.Version, $kd.FixedVersion, $kd.Software)
        if ($Recommend) {
            $prio = $(if (Test-SafeMode) { 1 } else { 3 })
            & $Recommend $prio ("Treiber {0} Version {1} (bekanntes Startproblem): {2}. Zugehöriges Programm ({3}) deinstallieren oder so aktualisieren, dass der Treiber mindestens Version {4} hat; startet Windows normal nicht, Treiber umbenennen." -f $kd.File, $kd.Version, $kd.Problem, $kd.Software, $kd.FixedVersion)
        }
    }
}

function Invoke-IntelCpuCheck {
    # Intel Core 13./14. Gen Desktop (Vmin Shift): Protokollzeile + Empfehlung über den übergebenen $recommend-Skriptblock.
    param([scriptblock]$Recommend)
    try {
        $cpu = Get-IntelRaptorLakeInfo
        if ($cpu.Generation) { Write-TaskLog ("Prozessor: {0} – {1}, Mikrocode {2}" -f $cpu.Cpu, $cpu.Generation, $cpu.RevisionText) }
        $advice = Get-IntelRaptorLakeAdvice $cpu
        if ($cpu.Affected) {
            # Anzeichen einer bereits geschädigten CPU (30 Tage): WHEA, Bluescreens, Abstürze in verschiedenen Programmen
            $since = (Get-Date).AddDays(-30)
            $whea = 0; $bsod = 0; $apps = 0
            try { $whea = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WHEA-Logger'; StartTime = $since } -MaxEvents 500 -ErrorAction Stop).Count } catch {}
            try { $bsod = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WER-SystemErrorReporting'; Id = 1001; StartTime = $since } -MaxEvents 200 -ErrorAction Stop).Count } catch {}
            try { $apps = @(Get-WinEvent -FilterHashtable @{ LogName = 'Application'; ProviderName = 'Application Error'; Id = 1000; StartTime = $since } -MaxEvents 1000 -ErrorAction Stop | ForEach-Object { if ($_.Properties.Count) { ([string]$_.Properties[0].Value).ToLowerInvariant() } } | Where-Object { $_ } | Select-Object -Unique).Count } catch {}
            Write-TaskLog ("Intel 13./14. Gen – Instabilitätszeichen (30 Tage): WHEA {0}, Bluescreens {1}, abgestürzte Programme {2} verschiedene" -f $whea, $bsod, $apps)
            $damage = Get-IntelCpuDamageAdvice -Info $cpu -Whea $whea -Bluescreens $bsod -CrashApps $apps -Days 30
            if ($damage) {
                Write-TaskLog ("HINWEIS Intel-Prozessor Verdacht Schaden: {0}, Mikrocode {1} – Instabilitätszeichen vorhanden, Belastungstest mit Fehlererkennung nötig" -f $cpu.Cpu, $cpu.RevisionText)
                if ($Recommend) { & $Recommend 1 $damage }
                return
            }
        }
        if ($advice) {
            Write-TaskLog ("HINWEIS Intel-Prozessor: {0}, Mikrocode {1} – BIOS-Update nötig (Instabilität 13./14. Gen)" -f $cpu.Cpu, $cpu.RevisionText)
            if ($Recommend) { & $Recommend 2 $advice }
        } elseif ($cpu.Affected) { Write-TaskLog ("Intel 13./14. Gen: Mikrocode {0} enthält das Stabilitätsupdate (mindestens 0x{1:X})." -f $cpu.RevisionText, $cpu.MinRevision) }
    } catch {}
}

function Invoke-SecureBootCheck {
    # Secure Boot + Zertifikate 2023 (Protokoll, Empfehlung über $Recommend). Liefert die Firmware-Infos (für die Windows-11-Prüfung).
    param([scriptblock]$Recommend)
    $sb = $null
    try { $sb = Get-SecureBootCertInfo } catch { Write-TaskLog ("Secure Boot nicht prüfbar: {0}" -f $_.Exception.Message); return $null }
    $yn = { param($v) if ($null -eq $v) { 'nicht lesbar' } elseif ($v) { 'ja' } else { 'NEIN' } }
    if ($sb.Firmware -ne 'UEFI') { Write-TaskLog ("Firmware: {0} (kein UEFI) – Secure Boot nicht möglich." -f $sb.Firmware) }
    elseif (-not $sb.Readable) { Write-TaskLog ("Firmware: UEFI; Secure Boot: {0}" -f $sb.Error) }
    elseif ($sb.Supported -eq $false) { Write-TaskLog 'Firmware: UEFI; Secure Boot wird von der Firmware nicht unterstützt.' }
    else {
        Write-TaskLog ("Firmware: UEFI; Secure Boot: {0}{1}; Zertifikat 'Windows UEFI CA 2023' (db): {2}; 'KEK 2K CA 2023': {3}; Werkschlüssel der Firmware enthalten CA 2023: {4}" -f $(if ($sb.SecureBoot) { 'ein' } else { 'AUS' }), $(if ($sb.SetupMode) { ' (Setup-Modus, keine Schlüssel hinterlegt)' } else { '' }), (& $yn $sb.Db2023), (& $yn $sb.Kek2023), (& $yn $sb.DefaultDb2023))
    }
    try {
        $svc = Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\SecureBoot\Servicing' -ErrorAction Stop
        $avail = (Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\SecureBoot' -ErrorAction SilentlyContinue).AvailableUpdates
        if ($svc.UEFICA2023Status) { Write-TaskLog ("Secure-Boot-Update durch Windows: Status {0}{1}{2}" -f $svc.UEFICA2023Status, $(if ($svc.UEFICA2023Error) { ', Fehler ' + $svc.UEFICA2023Error } else { '' }), $(if ($avail) { (', AvailableUpdates 0x{0:X}' -f [int]$avail) } else { '' })) }
    } catch {}
    $advice = Get-SecureBootCertAdvice $sb
    if ($advice) { Write-TaskLog ("HINWEIS Secure Boot: Zertifikate 2023 fehlen ({0})" -f $(if ($sb.Db2023 -eq $false) { 'db' } else { 'KEK' })); if ($Recommend) { & $Recommend 4 $advice } }
    return $sb
}

function Invoke-WindowsLicenseCheck {
    # Aktivierung, Lizenzkanal und Herstellerschlüssel im BIOS (MSDM). Schlüssel nur maskiert.
    param([scriptblock]$Recommend)
    $fw = $null; try { $fw = Get-FirmwareProductKey } catch {}
    $fwText = if (-not $fw -or -not $fw.Readable) { 'nicht lesbar' } elseif ($fw.Present) { 'vorhanden (' + $fw.Masked + ') – eine Neuinstallation derselben Edition aktiviert sich automatisch' } else { 'keiner (Lizenz per Aufkleber, Kauf oder digitale Lizenz/Microsoft-Konto)' }
    $edition = ''; try { $edition = [string](Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction Stop).EditionID } catch {}
    $product = $null
    try { $product = Get-CimInstance -ClassName SoftwareLicensingProduct -Filter "ApplicationID='55c92734-d682-4d71-983e-d6ec3f16059f' AND PartialProductKey IS NOT NULL" -OperationTimeoutSec 60 -ErrorAction Stop | Sort-Object LicenseStatus | Select-Object -First 1 } catch {}
    if (-not $product) { Write-TaskLog ("Windows-Lizenz: Aktivierungsstatus nicht ermittelbar; Edition {0}; Herstellerschlüssel im BIOS: {1}" -f $edition, $fwText); return }
    $names = @{ 0 = 'NICHT AKTIVIERT'; 1 = 'aktiviert'; 2 = 'Kulanzzeit (nicht aktiviert)'; 3 = 'Kulanzzeit nach Hardwareänderung'; 4 = 'Kulanzzeit (keine Originalsoftware)'; 5 = 'NICHT AKTIVIERT (Benachrichtigungsmodus)'; 6 = 'verlängerte Kulanzzeit' }
    $status = [int]$product.LicenseStatus
    $statusText = if ($names.ContainsKey($status)) { $names[$status] } else { "Status $status" }
    Write-TaskLog ("Windows-Lizenz: {0}; Edition {1}; Kanal {2}; Schlüssel endet auf {3}; Herstellerschlüssel im BIOS: {4}" -f $statusText, $edition, $product.ProductKeyChannel, $product.PartialProductKey, $fwText)
    if ([string]$product.ProductKeyChannel -match '(?i)GVLK') {
        $domain = $false; try { $domain = [bool](Get-CimInstance Win32_ComputerSystem -ErrorAction Stop).PartOfDomain } catch {}
        if (-not $domain) { Write-TaskLog 'Windows-Lizenz: Volumenlizenz (KMS) auf einem Gerät ohne Firmennetz – bei Privatgeräten ungewöhnlich (mögliches Aktivierungsprogramm), mit dem Kunden klären.' }
    }
    if ($status -ne 1 -and $Recommend) { & $Recommend 4 ("Windows ist nicht aktiviert ({0}): Einstellungen > System > Aktivierung prüfen; Herstellerschlüssel im BIOS: {1}." -f $statusText, $(if ($fw -and $fw.Present) { 'vorhanden – passt die Edition (Home/Pro)?' } else { 'keiner' })) }
}

function Test-Windows11Cpu {
    # Grobe Namensregel für die Windows-11-Prozessorliste: $true/$false, $null = unklar (Microsoft-Liste prüfen).
    param([string]$Name)
    if (-not $Name) { return $null }
    if ($Name -match '(?i)Core\(TM\) Ultra|Core Ultra|Ryzen AI') { return $true }
    if ($Name -match '(?i)\bi[3579]-(\d{3,5})') {
        $n = $Matches[1]
        if ($n.Length -eq 3) { return $false }
        $gen = if ($n.StartsWith('1')) { [int]$n.Substring(0, 2) } else { [int]$n.Substring(0, 1) }
        return ($gen -ge 8)
    }
    if ($Name -match '(?i)Ryzen\s+(?:Threadripper\s+)?(?:\d\s+)?(?:PRO\s+)?(\d)\d{3}([A-Z]*)') {
        $series = [int]$Matches[1]; $suffix = $Matches[2].ToUpperInvariant()
        if ($series -le 1) { return $false }
        if ($series -eq 2) { return -not ($suffix -match '^(G|U|H)') }
        return $true
    }
    return $null
}

function Invoke-Windows11ReadinessCheck {
    # Nur unter Windows 10: Windows-11-Anforderungen (TPM 2.0, UEFI/Secure Boot, Prozessor, RAM, Datenträger).
    param([scriptblock]$Recommend, $SecureBoot)
    $build = 0; try { $build = [int](Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction Stop).CurrentBuildNumber } catch {}
    if (-not $build -or $build -ge 22000) { return }
    Write-TaskLog '---- Windows 11: Tauglichkeit (Windows 10 erhält seit 14.10.2025 keine regulären Sicherheitsupdates mehr) ----'
    $blockers = @(); $fixable = @(); $unknown = @()
    $tpm = $null
    try { $t = Get-CimInstance -Namespace 'root\cimv2\Security\MicrosoftTpm' -ClassName Win32_Tpm -ErrorAction Stop | Select-Object -First 1; $tpm = if ($t) { ([string]$t.SpecVersion).Split(',')[0].Trim() } else { '' } } catch {}
    if ($null -eq $tpm) { $unknown += 'TPM (Adminrechte nötig)' }
    elseif (-not $tpm) { $fixable += 'kein TPM aktiv (im BIOS Intel PTT bzw. AMD fTPM einschalten)' }
    elseif ($tpm -notmatch '^2\.0') { $blockers += ('TPM {0} (2.0 nötig)' -f $tpm) }
    if (-not $SecureBoot -or $SecureBoot.Firmware -eq 'unbekannt') { $unknown += 'Firmwaremodus' }
    elseif ($SecureBoot.Firmware -eq 'BIOS') { $fixable += 'Start im Legacy-BIOS-Modus (auf UEFI umstellen: mbr2gpt, dann im BIOS UEFI/Secure Boot)' }
    elseif ($SecureBoot.Supported -eq $false) { $blockers += 'Firmware ohne Secure Boot' }
    elseif ($SecureBoot.Readable -and -not $SecureBoot.SecureBoot) { Write-TaskLog 'Windows 11: Secure Boot ist aus – für das Upgrade nicht nötig (Gerät muss es nur können), danach einschalten empfohlen.' }
    $cpuName = ''; try { $cpuName = ([string](Get-ItemProperty -LiteralPath 'HKLM:\HARDWARE\DESCRIPTION\System\CentralProcessor\0' -ErrorAction Stop).ProcessorNameString).Trim() } catch {}
    $cpuOk = Test-Windows11Cpu $cpuName
    if ($cpuOk -eq $false) { $blockers += ('Prozessor {0} nicht auf der Windows-11-Liste' -f $cpuName) } elseif ($null -eq $cpuOk) { $unknown += ('Prozessor {0} (Microsoft-Liste prüfen)' -f $cpuName) }
    $ram = 0; try { $ram = [int64](Get-CimInstance Win32_ComputerSystem -ErrorAction Stop).TotalPhysicalMemory } catch {}
    if ($ram -and $ram -lt 3.5GB) { $blockers += ('nur {0:N1} GB RAM (4 GB nötig)' -f ($ram / 1GB)) }
    $diskSize = 0
    try { $diskSize = [int64](Get-Partition -DriveLetter $env:SystemDrive.TrimEnd(':') -ErrorAction Stop | Get-Disk -ErrorAction Stop).Size } catch { try { $diskSize = [int64](Get-CimInstance Win32_LogicalDisk -Filter ("DeviceID='{0}'" -f $env:SystemDrive) -ErrorAction Stop).Size } catch {} }
    if ($diskSize -and $diskSize -lt 60GB) { $blockers += ('Systemdatenträger nur {0:N0} GB (64 GB nötig)' -f ($diskSize / 1GB)) }
    Write-TaskLog ("Windows 11 – TPM: {0}; Firmware: {1}; Prozessor: {2} ({3}); RAM: {4:N1} GB; Systemdatenträger: {5:N0} GB" -f $(if ($null -eq $tpm) { 'nicht lesbar' } elseif ($tpm) { $tpm } else { 'keins' }), $(if ($SecureBoot) { $SecureBoot.Firmware } else { '?' }), $cpuName, $(if ($cpuOk) { 'passt' } elseif ($cpuOk -eq $false) { 'NICHT unterstützt' } else { 'unklar' }), ($ram / 1GB), ($diskSize / 1GB))
    if (-not $Recommend) { return }
    $lead = 'Windows 10 ohne Sicherheitsupdates (Support seit 14.10.2025 beendet, Verlängerung für Privatkunden bis Oktober 2026)'
    if ($blockers.Count) { & $Recommend 3 ("{0} – Gerät erfüllt die Windows-11-Anforderungen nicht: {1}{2}. Mit dem Kunden Ersatz bzw. Aufrüstung besprechen." -f $lead, ($blockers -join '; '), $(if ($fixable.Count) { '; außerdem: ' + ($fixable -join '; ') } else { '' })) }
    elseif ($fixable.Count) { & $Recommend 3 ("{0} – Windows 11 nach BIOS-Einstellung möglich: {1}{2}. Danach kostenloses Upgrade (vorher Daten sichern)." -f $lead, ($fixable -join '; '), $(if ($unknown.Count) { '; noch offen: ' + ($unknown -join '; ') } else { '' })) }
    elseif ($unknown.Count) { & $Recommend 3 ("{0} – Windows-11-Tauglichkeit unklar ({1}): PC-Integritätsprüfung von Microsoft ausführen." -f $lead, ($unknown -join '; ')) }
    else { & $Recommend 3 ("{0} – Gerät ist Windows-11-tauglich: kostenloses Upgrade auf Windows 11 (Einstellungen > Windows Update bzw. Installationsassistent), vorher Daten sichern." -f $lead) }
}

function Invoke-Windows11TpmCheck {
    # Windows 11 ohne aktives TPM: seit KB5132061 (10.11.2026) bekanntes Microsoft-Problem (bestätigt 15.12.2026) – hohe CPU-Last durch
    # svchost, langsame Anmeldung, Hänger (Techniker-News 21.12.2026). Gleiche Texte wie das Python-Kit.
    param([scriptblock]$Recommend)
    $build = 0; try { $build = [int](Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction Stop).CurrentBuildNumber } catch {}
    if ($build -lt 22000) { return }
    $tpm = $null
    try { $t = Get-CimInstance -Namespace 'root\cimv2\Security\MicrosoftTpm' -ClassName Win32_Tpm -ErrorAction Stop | Select-Object -First 1; $tpm = if ($t -and $t.IsEnabled_InitialValue -ne $false) { ([string]$t.SpecVersion).Split(',')[0].Trim() } else { '' } } catch {}
    if ($null -eq $tpm) { Write-TaskLog 'Windows 11 – TPM: nicht lesbar (Adminrechte nötig).'; return }
    if ($tpm) { Write-TaskLog ('Windows 11 – TPM {0} aktiv.' -f $tpm); return }
    $proof = ''
    try {
        $fixes = @(Get-CimInstance Win32_QuickFixEngineering -OperationTimeoutSec 60 -ErrorAction Stop)
        if (@($fixes | Where-Object { $_.HotFixID -eq 'KB5132061' }).Count) { $proof = 'KB5132061' }
        else { $late = @($fixes | Where-Object { $_.InstalledOn -is [datetime] -and $_.InstalledOn -ge [datetime]'2026-11-10' } | Sort-Object InstalledOn | Select-Object -Last 1); if ($late.Count) { $proof = '{0} vom {1:dd.MM.yyyy}' -f $late[0].HotFixID, $late[0].InstalledOn } }
    } catch {}
    Write-TaskLog ('Windows 11 – KEIN TPM aktiv; November-Update (KB5132061) oder neuer: {0}' -f $(if ($proof) { 'ja (' + $proof + ')' } else { 'nein/unbekannt' }))
    # Beleg (Techniker-News 28.12.2026): Aufgabe KeyPreGenTask scheitert mit 0x80090010 / 0x80090030 (sprachunabhängig über Get-ScheduledTaskInfo)
    $kpCode = ''; $kpRun = ''
    try {
        $kp = Get-ScheduledTask -TaskName 'KeyPreGenTask' -ErrorAction Stop | Select-Object -First 1 | Get-ScheduledTaskInfo -ErrorAction Stop
        if ($kp) { $kpCode = '0x{0:X8}' -f ([uint32]$kp.LastTaskResult); if ($kp.LastRunTime -is [datetime] -and $kp.LastRunTime.Year -gt 2000) { $kpRun = $kp.LastRunTime.ToString('dd.MM.yyyy HH:mm') } }
    } catch {}
    $kpHit = $kpCode -in @('0x80090010', '0x80090030')
    if ($kpCode) { Write-TaskLog ('Windows 11 – Aufgabe KeyPreGenTask: letztes Ergebnis {0}{1}{2}.' -f $kpCode, $(if ($kpRun) { ' am ' + $kpRun } else { '' }), $(if ($kpHit) { ' – typischer Fehler des TPM-Problems seit KB5132061' } else { '' })) }
    if ($Recommend -and ($proof -or $kpHit)) {
        $kpText = if ($kpHit) { ' Beleg: die Aufgabe KeyPreGenTask scheitert mit {0}.' -f $kpCode } else { '' }
        & $Recommend 3 ('Windows 11 ohne aktives TPM – bekanntes Microsoft-Problem seit dem November-Update KB5132061 (von Microsoft am 15.12.2026 bestätigt): hohe CPU-Last durch svchost.exe, langsame Anmeldung, Hänger.' + $kpText + ' TPM im BIOS einschalten (Intel PTT bzw. AMD fTPM); hat das Gerät keins, mit dem Kunden Aufrüstung/Ersatz besprechen.')
    }
}

function Invoke-LegacyBiosWindows11Check {
    # Windows 11 im Legacy-BIOS-Modus: künftige Windows-11-Versionen brauchen UEFI (Microsoft 12.12.2026, voraussichtlich ab 27H2).
    param([scriptblock]$Recommend, $SecureBoot)
    $build = 0; try { $build = [int](Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction Stop).CurrentBuildNumber } catch {}
    if ($build -lt 22000 -or -not $SecureBoot -or $SecureBoot.Firmware -ne 'BIOS') { return }
    Write-TaskLog 'Windows 11 startet im Legacy-BIOS-Modus (kein UEFI) – künftige Windows-11-Versionen benötigen UEFI.'
    if ($Recommend) { & $Recommend 6 'Hinweis: Windows startet im Legacy-BIOS-Modus – künftige Windows-11-Versionen benötigen UEFI (Microsoft, 12.12.2026; voraussichtlich ab 27H2, die heutige Version läuft weiter). Bei Gelegenheit umstellen: Daten sichern, BitLocker anhalten, mbr2gpt /validate /allowFullOS und mbr2gpt /convert /allowFullOS, danach im BIOS auf UEFI umstellen (CSM aus).' }
}

function Get-BatteryHealth {
    # Akkuzustand über powercfg /batteryreport (XML), Rückfall WMI (root\wmi). Liefert je Akku Name, Kapazitäten (mWh), Zyklen, Zustand in %.
    $list = New-Object 'System.Collections.Generic.List[object]'
    $xmlPath = Join-Path ([IO.Path]::GetTempPath()) ('ssk_akku_{0}.xml' -f [guid]::NewGuid().ToString('N'))
    try {
        [void](Get-NativeOutput (Get-WindowsToolPath 'powercfg.exe') @('/batteryreport', '/xml', '/output', $xmlPath))
        if (Test-Path -LiteralPath $xmlPath -PathType Leaf) {
            $doc = New-Object Xml.XmlDocument; $doc.Load($xmlPath)
            foreach ($b in @($doc.GetElementsByTagName('Battery'))) {
                $get = { param($n) $node = $b.GetElementsByTagName($n) | Select-Object -First 1; if ($node) { [string]$node.InnerText } else { '' } }
                $design = 0L; $full = 0L; $cycles = -1
                [void][int64]::TryParse((& $get 'DesignCapacity'), [ref]$design); [void][int64]::TryParse((& $get 'FullChargeCapacity'), [ref]$full); [void][int]::TryParse((& $get 'CycleCount'), [ref]$cycles)
                if ($cycles -le 0) { $cycles = -1 }   # 0/leer = vom Akku nicht gemeldet (Akkubericht zeigt "-")
                if ($design -le 0) { continue }
                [void]$list.Add([pscustomobject]@{ Name = ((& $get 'Id') + ' ' + (& $get 'Manufacturer')).Trim(); Design = $design; Full = $full; Cycles = $cycles; Health = [int][Math]::Round($full * 100.0 / $design) })
            }
        }
    } catch {} finally { Remove-Item -LiteralPath $xmlPath -Force -ErrorAction SilentlyContinue }
    if ($list.Count) { return $list.ToArray() }
    try {
        $static = @(Get-CimInstance -Namespace 'root\wmi' -ClassName BatteryStaticData -ErrorAction Stop)
        $fullData = @(Get-CimInstance -Namespace 'root\wmi' -ClassName BatteryFullChargedCapacity -ErrorAction Stop)
        $cycleData = @(); try { $cycleData = @(Get-CimInstance -Namespace 'root\wmi' -ClassName BatteryCycleCount -ErrorAction Stop) } catch {}
        for ($i = 0; $i -lt $static.Count; $i++) {
            $design = [int64]$static[$i].DesignedCapacity; if ($design -le 0 -or $i -ge $fullData.Count) { continue }
            $full = [int64]$fullData[$i].FullChargedCapacity
            [void]$list.Add([pscustomobject]@{ Name = ([string]$static[$i].DeviceName).Trim(); Design = $design; Full = $full; Cycles = $(if ($i -lt $cycleData.Count -and [int]$cycleData[$i].CycleCount -gt 0) { [int]$cycleData[$i].CycleCount } else { -1 }); Health = [int][Math]::Round($full * 100.0 / $design) })
        }
    } catch {}
    return $list.ToArray()
}

function Invoke-BatteryCheck {
    # Nur bei Geräten mit Akku: Zustand ins Protokoll, Akkubericht (HTML) in den Protokollordner, Empfehlung bei Verschleiß.
    param([scriptblock]$Recommend)
    $present = 0; try { $present = @(Get-CimInstance Win32_Battery -ErrorAction Stop).Count } catch {}
    if (-not $present) { Write-TaskLog 'Akku: keiner (Desktop-PC bzw. nicht erkannt).'; return }
    $batteries = @(Get-BatteryHealth)
    if ($script:LogPath) {
        $html = Join-Path (Split-Path -Parent $script:LogPath) ([IO.Path]::GetFileNameWithoutExtension($script:LogPath) + '_Akkubericht.html')
        try { [void](Get-NativeOutput (Get-WindowsToolPath 'powercfg.exe') @('/batteryreport', '/output', $html)); if (Test-Path -LiteralPath $html) { Write-TaskLog ('Akkubericht von Windows abgelegt: {0}' -f (Split-Path -Leaf $html)) } } catch {}
    }
    if (-not $batteries.Count) { Write-TaskLog 'Akku: vorhanden, Zustand nicht lesbar (Akkubericht ansehen).'; return }
    foreach ($b in $batteries) {
        Write-TaskLog ("Akku {0}: {1} % der ursprünglichen Kapazität ({2:N0} von {3:N0} mWh){4}" -f $b.Name, $b.Health, $b.Full, $b.Design, $(if ($b.Cycles -ge 0) { ", $($b.Cycles) Ladezyklen" } else { '' }))
        if (-not $Recommend) { continue }
        if ($b.Health -lt 50) { & $Recommend 3 ("Akku stark verschlissen: nur noch {0} % der ursprünglichen Kapazität{1} – Akku tauschen (Akkubericht im Kundenordner)." -f $b.Health, $(if ($b.Cycles -ge 0) { " nach $($b.Cycles) Ladezyklen" } else { '' })) }
        elseif ($b.Health -lt 70) { & $Recommend 5 ("Akku verschlissen: noch {0} % der ursprünglichen Kapazität{1} – Austausch, wenn die Laufzeit nicht mehr reicht." -f $b.Health, $(if ($b.Cycles -ge 0) { " nach $($b.Cycles) Ladezyklen" } else { '' })) }
    }
}

function Get-FolderSizeLimited {
    # Belegter Platz eines Ordners (ohne Junctions/Verknüpfungen und ohne reine Online-Dateien); hört bei $Deadline auf (Partial).
    param([string]$Path, [datetime]$Deadline)
    $total = [int64]0; $partial = $false
    $onlineMask = [int](0x1000 -bor 0x40000 -bor 0x400000)   # Offline, RecallOnOpen, RecallOnDataAccess
    $stack = New-Object 'System.Collections.Generic.Stack[IO.DirectoryInfo]'
    try { $stack.Push([IO.DirectoryInfo]::new($Path)) } catch { return [pscustomobject]@{ Bytes = 0L; Partial = $false } }
    while ($stack.Count) {
        if ([datetime]::Now -gt $Deadline) { $partial = $true; break }
        $dir = $stack.Pop()
        try {
            foreach ($item in $dir.EnumerateFileSystemInfos()) {
                $attr = [int]$item.Attributes
                if ($item -is [IO.DirectoryInfo]) { if (-not ($attr -band 0x400)) { $stack.Push($item) } }
                elseif (-not ($attr -band $onlineMask)) { $total += $item.Length }
            }
        } catch {}
    }
    return [pscustomobject]@{ Bytes = $total; Partial = $partial }
}

function Invoke-LargestFoldersReport {
    # Speicherfresser auf dem Systemlaufwerk (Zeitbudget 90 s): Benutzerordner, Programme, eigene Ordner im Laufwerkshauptverzeichnis.
    # Liefert einen kurzen Text für die Empfehlung.
    $deadline = [datetime]::Now.AddSeconds(90)
    $root = $env:SystemDrive + '\'
    $candidates = New-Object 'System.Collections.Generic.List[string]'
    try {
        $user = Get-TaskUser
        if ($user.ProfilePath -and (Test-Path -LiteralPath $user.ProfilePath)) {
            foreach ($d in @(Get-ChildItem -LiteralPath $user.ProfilePath -Directory -Force -ErrorAction SilentlyContinue | Where-Object { -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) -and $_.Name -ne 'AppData' })) { [void]$candidates.Add($d.FullName) }
            foreach ($sub in 'AppData\Local', 'AppData\Roaming') { $p = Join-Path $user.ProfilePath $sub; if (Test-Path -LiteralPath $p) { [void]$candidates.Add($p) } }
        }
    } catch {}
    foreach ($d in @(Get-ChildItem -LiteralPath $root -Directory -Force -ErrorAction SilentlyContinue | Where-Object { -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) -and $_.Name -notin 'Windows', 'Users', 'Benutzer', '$Recycle.Bin', 'System Volume Information', 'Recovery', 'Config.Msi', '$WinREAgent', 'Documents and Settings' })) { [void]$candidates.Add($d.FullName) }
    $results = New-Object 'System.Collections.Generic.List[object]'; $anyPartial = $false
    foreach ($c in $candidates) {
        if ([datetime]::Now -gt $deadline) { $anyPartial = $true; break }
        $s = Get-FolderSizeLimited -Path $c -Deadline $deadline
        if ($s.Partial) { $anyPartial = $true }
        [void]$results.Add([pscustomobject]@{ Path = $c; Bytes = $s.Bytes; Partial = $s.Partial })
    }
    foreach ($file in 'hiberfil.sys', 'pagefile.sys', 'swapfile.sys') { try { $fi = [IO.FileInfo]::new((Join-Path $root $file)); if ($fi.Exists) { [void]$results.Add([pscustomobject]@{ Path = $fi.FullName; Bytes = $fi.Length; Partial = $false }) } } catch {} }
    $top = @($results | Where-Object { $_.Bytes -ge 1GB } | Sort-Object Bytes -Descending | Select-Object -First 10)
    Write-TaskLog ('---- Größte Ordner auf {0}{1} ----' -f $env:SystemDrive, $(if ($anyPartial) { ' (Zeitlimit erreicht, Werte teils Mindestgrößen)' } else { '' }))
    foreach ($r in $top) { Write-TaskLog ('Speicherbelegung: {0} {1:N1} GB{2}' -f $r.Path, ($r.Bytes / 1GB), $(if ($r.Partial) { ' (mindestens)' } else { '' })) }
    if (-not $top.Count) { Write-TaskLog 'Speicherbelegung: kein einzelner Ordner über 1 GB gefunden.'; return '' }
    $profileRoot = ''; try { $profileRoot = (Get-TaskUser).ProfilePath.TrimEnd('\') + '\' } catch {}
    return ('Größte Ordner: ' + (($top | Select-Object -First 4 | ForEach-Object { $label = if ($profileRoot -and $_.Path.StartsWith($profileRoot, [StringComparison]::OrdinalIgnoreCase)) { $_.Path.Substring($profileRoot.Length) } else { $_.Path }; '{0} {1:N0} GB' -f $label, ($_.Bytes / 1GB) }) -join ', '))
}

function Invoke-SubscriptionSoftwareCheck {
    # Schreibt je Fund "HINWEIS Zusatzsoftware: <Name> [<Kategorie>]" ins Protokoll (-> Kundenbericht 'Weitere Hinweise') und liefert die Funde.
    $sid = $null; try { $sid = (Get-TaskUser).Sid } catch {}
    $list = @()
    try { $list = @(Get-SubscriptionSoftware -UserSid $sid) } catch { Write-TaskLog ("Prüfung auf Zusatzsoftware nicht möglich: {0}" -f $_.Exception.Message); return @() }
    # Vorinstallierte Store-Apps (Bloatware): alle Konten bzw. ohne Adminrechte nur das eigene, dazu die für neue Konten bereitgestellten.
    try {
        $packages = @()
        try { $packages = @(Get-AppxPackage -AllUsers -ErrorAction Stop | ForEach-Object { $_.PackageFullName }) } catch { try { $packages = @(Get-AppxPackage -ErrorAction Stop | ForEach-Object { $_.PackageFullName }) } catch {} }
        try { $packages += @(Get-AppxProvisionedPackage -Online -ErrorAction Stop | ForEach-Object { $_.PackageName }) } catch {}
        $list = @($list + @(Get-StoreAppBloatware -PackageNames $packages))
    } catch { Write-TaskLog ("Store-Apps nicht prüfbar: {0}" -f $_.Exception.Message) }
    if (-not $list.Count) { Write-TaskLog 'Zusatzsoftware (Abo-Virenschutz, Optimierer, PUP, Bloatware/Testversionen, veraltet): keine gefunden.' }
    foreach ($item in $list) { Write-TaskLog ("HINWEIS Zusatzsoftware: {0} [{1}]" -f $item.Name, $item.Category) }
    try {
        $prev = Get-KitPreviousSoftware
        if ($prev -and @($prev.Names).Count) {
            $current = @($list | ForEach-Object { [string]$_.Name })
            $gone = @($prev.Names | Where-Object { $current -notcontains $_ })
            if ($gone.Count) { Write-TaskLog ("BEFUND: Zusatzsoftware seit der Prüfung vom {0:dd.MM.yyyy HH:mm} entfernt: {1}" -f $prev.Time, ($gone -join ', ')) }
        }
    } catch {}
    return $list
}

function Get-KitPreviousSoftware {
    # Zusatzsoftware der letzten früheren Prüfung dieses Kunden (Kit: Systemdiagnose/Leistungsanalyse -> Tech-Zeilen 'HINWEIS Zusatzsoftware:',
    # Stick: Fehleranalyse -> Detail 'Zusatzsoftware'). Für 'seit der letzten Prüfung entfernt'. Ohne Kundenordner: $null.
    if (-not $VisitDir) { return $null }
    $customerDir = Split-Path -Parent $VisitDir
    if (-not $customerDir -or -not (Test-Path -LiteralPath $customerDir -PathType Container)) { return $null }
    $best = $null
    foreach ($session in @(Get-ChildItem -LiteralPath $customerDir -Directory -ErrorAction SilentlyContinue)) {
        foreach ($name in 'Kit-Aufgaben.jsonl', 'Stick-Aufgaben.jsonl') {
            $file = Join-Path $session.FullName $name
            if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { continue }
            foreach ($line in [IO.File]::ReadAllLines($file, [Text.Encoding]::UTF8)) {
                if (-not $line.Trim()) { continue }
                try { $raw = $line | ConvertFrom-Json } catch { continue }
                $isCheck = ([string]$raw.Title -in 'Windows-Systemdiagnose', 'Leistungsanalyse') -or ([string]$raw.TaskId -eq 'Diagnose')
                if (-not $isCheck -or [string]$raw.Status -notin 'Erfolgreich', 'Hinweis') { continue }
                $time = $null; try { $time = [datetime]::ParseExact([string]$raw.Start, 'yyyy-MM-dd HH:mm:ss', [Globalization.CultureInfo]::InvariantCulture) } catch { continue }
                $names = @()
                foreach ($t in @($raw.Tech)) { if ([string]$t -match '^HINWEIS (?:Zusatzsoftware|Abo-Software): (.+?)\s*(\[[^\]]*\])?\s*$') { $names += $Matches[1].Trim() } }
                foreach ($d in @($raw.Details)) { if ($d -and [string]$d.Name -in 'Zusatzsoftware', 'Abo-Software') { foreach ($part in ([string]$d.Value -split ';\s*')) { if ($part -match '^(.+?)\s*(\[[^\]]*\])?\s*$' -and $Matches[1].Trim()) { $names += $Matches[1].Trim() } } } }
                if (-not $best -or $time -gt $best.Time) { $best = [pscustomobject]@{ Time = $time; Names = @($names | Select-Object -Unique) } }
            }
        }
    }
    return $best
}

# Vorinstallierte Store-Apps (stehen nicht in den Uninstall-Schlüsseln): Paketname -> Anzeigename, Kategorie wie oben.
$script:StoreAppBloatwarePatterns = @(
    @('(?i)^king\.com\.CandyCrush', 'Candy Crush (Store-App)', 'Werbe-App'),
    @('(?i)^king\.com\.BubbleWitch', 'Bubble Witch (Store-App)', 'Werbe-App'),
    @('(?i)^king\.com\.FarmHeroes', 'Farm Heroes (Store-App)', 'Werbe-App'),
    @('(?i)^king\.com\.', 'King-Spiel (Store-App)', 'Werbe-App'),
    @('(?i)^(A278AB0D|GAMELOFTSA)\.', 'Gameloft-Spiel (Store-App)', 'Werbe-App'),
    @('(?i)^Playtika\.', 'Playtika-Spiel (Store-App)', 'Werbe-App'),
    @('(?i)^PricelinePartnerNetwork\.Booking', 'Booking.com (Store-App)', 'Werbe-App'),
    @('(?i)^Amazon\.com\.Amazon', 'Amazon Shopping (Store-App)', 'Werbe-App'),
    @('(?i)^(AD2F1837\.HPJumpStarts|AD2F1837\.HPWelcome)', 'HP JumpStart (Store-App)', 'Herstellerbeigabe'),
    @('(?i)^(E046963F\.LenovoWelcome|E0469640\.LenovoNow)', 'Lenovo Welcome/Now (Store-App)', 'Herstellerbeigabe'),
    @('(?i)^(AcerIncorporated\.AcerCollection|AcerIncorporated\.AcerJumpstart|AcerIncorporated\.PlanetNine)', 'Acer-Beigabe (Store-App)', 'Herstellerbeigabe'),
    @('(?i)^(DellInc\.DellDigitalDelivery|DellInc\.DellCustomerConnect)', 'Dell-Beigabe (Store-App)', 'Herstellerbeigabe'),
    @('(?i)^ExpressVPN\.', 'ExpressVPN (Store-App)', 'Testversion'),
    @('(?i)^(DropboxInc\.DropboxOEM|C27EB4BA\.DropboxOEM)', 'Dropbox-Angebot (Store-App)', 'Testversion'),
    @('(?i)^(CyberLinkCorp\.|CyberLink\.)', 'CyberLink (Store-App)', 'Testversion')
)

function Get-StoreAppBloatware {
    # Ordnet Paketnamen (Get-AppxPackage / Ordner in WindowsApps, z. B. king.com.CandyCrushSaga_1.2.3.0_x86__kgqvnymyfvs32) zu.
    param([string[]]$PackageNames)
    $found = @{}
    foreach ($pkg in @($PackageNames | Where-Object { $_ })) {
        foreach ($p in $script:StoreAppBloatwarePatterns) {
            if ($pkg -match $p[0]) { if (-not $found.ContainsKey($p[1])) { $found[$p[1]] = [pscustomobject]@{ Name = $p[1]; Category = $p[2] } }; break }
        }
    }
    return @($found.Values | Sort-Object Category, Name)
}

function Get-SubscriptionRecommendation {
    # Technikertext (Kit: Empfehlung; Stick: Begründung von 'Zusatzsoftware mit dem Kunden klären').
    param($List)
    $labels = [ordered]@{ Sicherheit = 'Abo-Sicherheitssoftware'; Optimierung = 'Optimierer'; PUP = 'unerwünschte Programme (PUP)'; Testversion = 'Testversionen (mit Kunde klären)'; 'Werbe-App' = 'Bloatware/Werbe-Apps (entfernen)'; Herstellerbeigabe = 'Herstellerbeigaben (entfernen; Treiber-/Support-Werkzeug des Herstellers behalten)'; Veraltet = 'veraltet' }
    $parts = @(foreach ($c in $labels.Keys) { $n = @($List | Where-Object { $_.Category -eq $c } | ForEach-Object { $_.Name }); if ($n.Count) { '{0}: {1}' -f $labels[$c], ($n -join ', ') } })
    $text = 'Zusatzsoftware mit dem Kunden klären – ' + ($parts -join '; ') + '. Nicht Gewolltes deinstallieren (Herstellertools), danach AdwCleaner; Microsoft Defender prüfen.'
    return $text
}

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
function Export-CustomerDrivers {
    # Treiber von Drittherstellern (ohne Windows-eigene) nach <Sicherung>\_Treiber – für eine Neuinstallation auf demselben Gerät,
    # besonders wenn der Hersteller ältere Treiber nicht mehr anbietet. $WindowsRoot leer = laufendes Windows.
    param([string]$WindowsRoot, [string]$BackupRoot)
    $target = Join-Path $BackupRoot '_Treiber'
    try {
        New-Item -ItemType Directory -Path $target -Force | Out-Null
        Write-TaskLog ('>>> Treiber sichern ({0}) nach {1}' -f $(if ($WindowsRoot) { 'Kundenplatte ' + $WindowsRoot } else { 'laufendes Windows' }), $target)
        $drivers = if ($WindowsRoot) { @(Export-WindowsDriver -Path $WindowsRoot -Destination $target -ErrorAction Stop) } else { @(Export-WindowsDriver -Online -Destination $target -ErrorAction Stop) }
        $bytes = [int64](Get-ChildItem -LiteralPath $target -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
        $classes = @($drivers | ForEach-Object { [string]$_.ClassName } | Where-Object { $_ } | Group-Object | Sort-Object Count -Descending | Select-Object -First 6 | ForEach-Object { '{0} {1}' -f $_.Name, $_.Count })
        Write-TaskLog ('Treiber gesichert: {0} Treiberpakete, {1:N0} MB{2}' -f $drivers.Count, ($bytes / 1MB), $(if ($classes.Count) { ' (' + ($classes -join ', ') + ')' } else { '' }))
        $readme = "Treiber von Drittherstellern, gesichert am {0:dd.MM.yyyy HH:mm} mit dem System-Service-Kit {1}.`r`n`r`nNur auf DEMSELBEN Gerät nach einer Neuinstallation verwenden – auf anderer Hardware nicht installieren.`r`n`r`nAlle installieren (Eingabeaufforderung als Administrator, im Ordner _Treiber):`r`n    pnputil /add-driver *.inf /subdirs /install`r`n`r`nOder im Geräte-Manager: Gerät > Treiber aktualisieren > Auf meinem Computer suchen > diesen Ordner (mit Unterordnern).`r`n" -f (Get-Date), $script:KitVersion
        [IO.File]::WriteAllText((Join-Path $target 'LIESMICH.txt'), $readme, (New-Object Text.UTF8Encoding($true)))
        if (-not $drivers.Count) { Write-TaskLog 'Treiber: keine Treiber von Drittherstellern gefunden (nur Windows-eigene).' }
    } catch { Add-TaskIssue ('Treiber konnten nicht gesichert werden: {0}' -f $_.Exception.Message) }
}

function Invoke-BackupUserData {
    param([string]$SourceRoot,[string]$DestinationRoot,[string]$Customer,[bool]$Profiles,[bool]$OneDrive,[bool]$Drivers)
    if ([string]::IsNullOrWhiteSpace($SourceRoot) -or -not (Test-Path -LiteralPath $SourceRoot -PathType Container)) { throw 'Quelllaufwerk ist nicht verfügbar.' }
    if ([string]::IsNullOrWhiteSpace($DestinationRoot) -or -not (Test-Path -LiteralPath $DestinationRoot -PathType Container)) { throw 'Sicherungsziel ist kein vorhandener Ordner.' }
    $sourceDrive = [IO.Path]::GetPathRoot([IO.Path]::GetFullPath($SourceRoot))
    $rootPath = [IO.Path]::GetPathRoot([IO.Path]::GetFullPath($DestinationRoot))
    if ($rootPath.TrimEnd('\') -ieq $sourceDrive.TrimEnd('\')) { throw 'Quelllaufwerk und Sicherungsziel liegen auf demselben Laufwerk. Wähle ein anderes Ziellaufwerk.' }
    # Nur in Ordnernamen verbotene Zeichen ersetzen (Komma, Klammern, & usw. sind erlaubt – 'Nachname, Vorname').
    $Customer = (($Customer -replace '[\\/:*?"<>|\x00-\x1f]', '_').Trim()).TrimEnd('.', ' ')
    if (-not $Customer -or $Customer -match '^[._ ]+$') { throw 'Bitte einen Kundennamen bzw. eine Auftragsnummer eingeben.' }
    $usersRoot = Join-Path $SourceRoot 'Users'
    if (-not (Test-Path -LiteralPath $usersRoot -PathType Container)) { throw "Auf dem Quelllaufwerk wurde kein Benutzerprofilordner gefunden: $usersRoot" }
    $excludedProfiles = @('Public','Default','Default User','All Users','defaultuser0')
    $profilesFound = @(Get-ChildItem -LiteralPath $usersRoot -Directory -Force -ErrorAction Stop | Where-Object { $_.Name -notin $excludedProfiles -and -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) })
    if (-not $profilesFound.Count) { throw "Unter $usersRoot wurden keine Benutzerprofile gefunden." }

    $isRunningSystem = ($sourceDrive.TrimEnd('\') -ieq ([IO.Path]::GetPathRoot($env:WINDIR)).TrimEnd('\'))
    $windowsRoot = if ($isRunningSystem) { $null } else { $sourceDrive }
    $sidMap = if ($isRunningSystem) { Get-ProfileSidMap } else { @{} }
    $backupRoot = Join-Path $DestinationRoot (Join-Path 'Datensicherung' ('{0}_{1}' -f $Customer, (Get-Date -Format 'yyyy-MM-dd_HHmmss')))
    New-Item -ItemType Directory -Path $backupRoot -Force | Out-Null
    Write-TaskLog "Quelllaufwerk: $sourceDrive ($(if ($isRunningSystem) { 'laufendes Windows' } else { 'eingebundene Kundenplatte' }))"
    Write-TaskLog "Sicherungsziel: $backupRoot"
    Write-TaskLog ("Gefundene Benutzerprofile: {0}" -f (($profilesFound | ForEach-Object Name) -join ', '))
    $script:CopyFailures = New-Object 'System.Collections.Generic.List[object]'
    $copyCount = 0
    $profileExcludeFiles = @('NTUSER.DAT*','ntuser.ini','UsrClass.dat*')

    # Vorab alle Profile lesen und die Datenmenge für den Fortschrittsbalken ermitteln (dieselben Ordner wie unten beim Kopieren).
    Write-TaskProgress -1 'Benutzerprofile werden gelesen …'
    $profileInfo = @{}; $jobs = @()
    foreach ($profile in $profilesFound) {
        $cloudFolders = @(Get-ProfileCloudFolders -ProfilePath $profile.FullName)

        # Verschobene Ordner (z. B. Dokumente auf D:\ oder per OneDrive-Ordnersicherung) vorher ermitteln:
        # Liegt einer davon IN einem anderen Standardordner (z. B. Musik in Downloads\Music), wird er dort ausgeklammert
        # und nur einmal als <Name>_Extern gesichert – sonst landet er beim Zurückspielen doppelt (Downloads\Music + Musik).
        $sid = $sidMap[$profile.FullName.TrimEnd('\').ToLowerInvariant()]
        $shellFolders = Get-ProfileShellFolderValues -ProfilePath $profile.FullName -Sid $sid
        $redirected = @()
        foreach ($item in $script:ShellFolderMap) {
            if (-not $shellFolders.ContainsKey($item.Name)) { continue }
            $resolved = Resolve-ProfileFolderPath -RawPath $shellFolders[$item.Name] -ProfilePath $profile.FullName -WindowsRoot $windowsRoot
            if (-not $resolved) { continue }
            if ($resolved -ieq (Join-Path $profile.FullName $item.Default).TrimEnd('\') -or $resolved -ieq $profile.FullName.TrimEnd('\')) { continue }
            $redirected += [pscustomobject]@{ Item = $item; Path = $resolved }
        }
        $profileInfo[$profile.FullName] = @{ Clouds = $cloudFolders; Sid = $sid; Redirected = $redirected }
        foreach ($item in $script:ShellFolderMap) {
            $source = Join-Path $profile.FullName $item.Default
            $jobs += @{ Path = $source; ExcludeFiles = $profileExcludeFiles; ExcludeDirs = @($redirected | Where-Object { $_.Item.Name -ne $item.Name -and $_.Path.TrimEnd('\') -ine $source.TrimEnd('\') -and (Test-PathInside -Path $_.Path -Parent $source) } | ForEach-Object { $_.Path }) }
        }
        foreach ($entry in $redirected) { $jobs += @{ Path = $entry.Path; LocalOnly = [bool]@($cloudFolders | Where-Object { Test-PathInside -Path $entry.Path -Parent $_.Path }).Count } }
        foreach ($cloud in $cloudFolders) { $jobs += @{ Path = $cloud.Path; LocalOnly = $true; ExcludeDirs = @($redirected | Where-Object { Test-PathInside -Path $_.Path -Parent $cloud.Path } | ForEach-Object { $_.Path }) } }
        foreach ($dir in (Get-ProfileExtraItems -ProfilePath $profile.FullName -SkipPaths (@($redirected | ForEach-Object { $_.Path }) + @($cloudFolders | ForEach-Object { $_.Path }))).Folders) { $jobs += @{ Path = $dir.FullName } }
        if ($Profiles) {
            foreach ($mapping in Get-BrowserProfileMappings) { $jobs += @{ Path = (Join-Path $profile.FullName (Join-Path ('AppData\' + $mapping.Base) $mapping.SubPath)); ExcludeDirs = $script:BrowserCacheDirs } }
            $jobs += @{ Path = (Join-Path $profile.FullName 'AppData\Roaming\Thunderbird'); ExcludeDirs = $script:BrowserCacheDirs }
            $jobs += @{ Path = (Join-Path $profile.FullName 'AppData\Local\Microsoft\Outlook'); Masks = @('*.pst') }
        }
    }
    Initialize-CopyPlan -Jobs $jobs
    if ($script:CopyPlan.Total) { Write-TaskLog ('Zu sichern: etwa {0}; auf dem Ziel frei: {1}' -f (Format-CopyAmount $script:CopyPlan.Total), $(try { Format-CopyAmount ([IO.DriveInfo]::new($rootPath).AvailableFreeSpace) } catch { 'unbekannt' })) }

    foreach ($profile in $profilesFound) {
        Write-TaskLog ">>> Benutzerprofil: $($profile.Name)"
        $profileBackup = Join-Path $backupRoot $profile.Name
        New-Item -ItemType Directory -Path $profileBackup -Force | Out-Null
        $cloudFolders = $profileInfo[$profile.FullName].Clouds; $sid = $profileInfo[$profile.FullName].Sid; $redirected = $profileInfo[$profile.FullName].Redirected

        foreach ($item in $script:ShellFolderMap) {
            $source = Join-Path $profile.FullName $item.Default
            if (Test-Path -LiteralPath $source -PathType Container) {
                $nested = @($redirected | Where-Object { $_.Item.Name -ne $item.Name -and $_.Path.TrimEnd('\') -ine $source.TrimEnd('\') -and (Test-PathInside -Path $_.Path -Parent $source) } | ForEach-Object { $_.Path })
                foreach ($n in $nested) { Write-TaskLog "In $($item.Name) liegt ein verschobener Benutzerordner ($n) – er wird nur einmal (als _Extern) gesichert." }
                [void](Invoke-Robocopy -Source $source -Destination (Join-Path $profileBackup $item.Name) -ExcludeFiles $profileExcludeFiles -ExcludeDirs $nested -BackupMode); $copyCount++
            } else { Write-TaskLog "Ordner nicht vorhanden: $source" }
        }

        foreach ($entry in $redirected) {
            $item = $entry.Item; $resolved = $entry.Path
            if (-not (Test-Path -LiteralPath $resolved -PathType Container)) { Add-TaskIssue "Verschobener Ordner $($item.Name) von $($profile.Name) nicht erreichbar: $resolved"; continue }
            Write-TaskLog "Verschobener Ordner $($item.Name): $resolved"
            $inCloud = @($cloudFolders | Where-Object { Test-PathInside -Path $resolved -Parent $_.Path }) | Select-Object -First 1
            if ($inCloud) {
                # z. B. OneDrive-Ordnersicherung: Bilder liegen in OneDrive\Bilder -> als _Extern sichern (kommt beim Zurückspielen
                # in den normalen Ordner), aber nur lokal vorhandene Dateien.
                $stats = Copy-LocalCloudFiles -Source $resolved -Destination (Join-Path $profileBackup ($item.Name + '_Extern'))
                Write-TaskLog ("  liegt im Cloud-Ordner {0}: {1} lokale Datei(en) gesichert, {2} nur online (beim Dienst), {3} Fehler." -f $inCloud.Service, $stats.Copied, $stats.OnlineOnly, $stats.Failed)
            } else {
                [void](Invoke-Robocopy -Source $resolved -Destination (Join-Path $profileBackup ($item.Name + '_Extern')) -BackupMode)
            }
            $copyCount++
        }

        # Cloud-Ordner: Hinweis + nur lokal vorhandene Dateien (ohne die schon als _Extern gesicherten Benutzerordner darin).
        foreach ($cloud in $cloudFolders) {
            $inner = @($redirected | Where-Object { Test-PathInside -Path $_.Path -Parent $cloud.Path } | ForEach-Object { $_.Path })
            $cloudDest = Join-Path $profileBackup (Join-Path 'Cloud' $cloud.Name)
            $stats = Copy-LocalCloudFiles -Source $cloud.Path -Destination $cloudDest -ExcludeDirs $inner
            if ($stats.Copied) { $copyCount++ } elseif (Test-Path -LiteralPath $cloudDest) { Remove-Item -LiteralPath $cloudDest -Recurse -Force -ErrorAction SilentlyContinue }
            Write-TaskLog ("HINWEIS Cloud-Speicher: {0} ({1}) bei {2}. Auf dem neuen System beim Dienst wieder anmelden bzw. bei Bedarf manuell sichern. {3}" -f $cloud.Service, $cloud.Path, $profile.Name,
                $(if ($stats.Copied) { "{0} lokal vorhandene Datei(en) ({1:N2} GB) nach Cloud\{2} gesichert; {3} Datei(en) nur online beim Dienst." -f $stats.Copied, ($stats.Bytes / 1GB), $cloud.Name, $stats.OnlineOnly } else { "Keine lokal vorhandenen Dateien – nichts gesichert ({0} Datei(en) nur online beim Dienst)." -f $stats.OnlineOnly }))
        }

        # Selbst angelegte Ordner und lose Dateien im Benutzerverzeichnis (nie versteckte, System- oder "."-Einträge).
        $extra = Get-ProfileExtraItems -ProfilePath $profile.FullName -SkipPaths (@($redirected | ForEach-Object { $_.Path }) + @($cloudFolders | ForEach-Object { $_.Path }))
        foreach ($dir in $extra.Folders) {
            Write-TaskLog "Eigener Ordner im Benutzerverzeichnis: $($dir.Name)"
            [void](Invoke-Robocopy -Source $dir.FullName -Destination (Join-Path $profileBackup (Join-Path '_Weitere_Ordner' $dir.Name)) -BackupMode); $copyCount++
        }
        if ($extra.Files.Count) {
            $looseDest = Join-Path $profileBackup '_Weitere_Dateien'
            New-Item -ItemType Directory -Path $looseDest -Force | Out-Null
            foreach ($file in $extra.Files) {
                try { Copy-Item -LiteralPath $file.FullName -Destination $looseDest -Force -ErrorAction Stop } catch { [void]$script:CopyFailures.Add([pscustomobject]@{ Code = 'Kopie'; Path = $file.FullName }) }
            }
            Write-TaskLog ("Lose Dateien im Benutzerverzeichnis: {0} ({1})" -f $extra.Files.Count, (($extra.Files | Select-Object -First 10 | ForEach-Object Name) -join ', ')); $copyCount++
        }
        if ($extra.Ignored.Count) { Write-TaskLog ("Nicht gesichert (versteckt, System oder beginnt mit '.'): {0}" -f ($extra.Ignored -join ', ')) }
        # Liste der installierten Programme auf den gesicherten Desktop (kommt beim Zurückspielen auf den Desktop des neuen Kontos).
        try {
            $programList = Get-InstalledProgramsText -WindowsRoot $windowsRoot -ProfilePath $profile.FullName -UserSid $sid -ToolName ('System-Service-Kit ' + $script:KitVersion)
            if ($programList) {
                $listDir = Join-Path $profileBackup 'Desktop'; New-Item -ItemType Directory -Path $listDir -Force | Out-Null
                [IO.File]::WriteAllText((Join-Path $listDir 'Installierte Programme (alter PC).txt'), $programList, (New-Object Text.UTF8Encoding($true)))
                Write-TaskLog 'Liste der installierten Programme gespeichert: Desktop\Installierte Programme (alter PC).txt'
            } else { Write-TaskLog 'Liste der installierten Programme: Registry des Kunden-Windows nicht lesbar (Adminrechte?).' }
        } catch { Write-TaskLog ("WARNUNG: Liste der installierten Programme nicht erstellt: {0}" -f $_.Exception.Message) }

        if ($Profiles) {
            foreach ($mapping in Get-BrowserProfileMappings) {
                $source = Join-Path $profile.FullName (Join-Path ('AppData\' + $mapping.Base) $mapping.SubPath)
                if (Test-Path -LiteralPath $source -PathType Container) {
                    [void](Invoke-Robocopy -Source $source -Destination (Join-Path $profileBackup (Join-Path '_Browser_Profile' $mapping.Name)) -ExcludeDirs $script:BrowserCacheDirs -BackupMode); $copyCount++
                }
            }
            # Thunderbird komplett (inkl. profiles.ini/installs.ini), damit das Profil nach der Wiederherstellung erkannt wird.
            $thunderbird = Join-Path $profile.FullName 'AppData\Roaming\Thunderbird'
            if (Test-Path -LiteralPath $thunderbird -PathType Container) {
                [void](Invoke-Robocopy -Source $thunderbird -Destination (Join-Path $profileBackup '_Mail_Profile\Thunderbird') -ExcludeDirs $script:BrowserCacheDirs -BackupMode); $copyCount++
            }
            # Outlook: nur PST (Archive/Datendateien). OST ist nur der Zwischenspeicher des Postfachs und kommt nach der Anmeldung neu.
            # PST-Dateien in Dokumente\Outlook-Dateien sind über "Dokumente" schon gesichert.
            $outlook = Join-Path $profile.FullName 'AppData\Local\Microsoft\Outlook'
            if (Test-Path -LiteralPath $outlook -PathType Container) {
                if (@(Get-ChildItem -LiteralPath $outlook -Filter '*.pst' -Recurse -File -Force -ErrorAction SilentlyContinue).Count) {
                    [void](Invoke-Robocopy -Source $outlook -Destination (Join-Path $profileBackup '_Mail_Profile\Outlook') -FileMasks @('*.pst') -BackupMode); $copyCount++
                }
                $ost = @(Get-ChildItem -LiteralPath $outlook -Filter '*.ost' -Recurse -File -Force -ErrorAction SilentlyContinue)
                if ($ost.Count) { Write-TaskLog ("Outlook: {0} OST-Datei(en) nicht gesichert (Zwischenspeicher des Postfachs, wird nach der Anmeldung neu geladen)." -f $ost.Count) }
            }
        }
    }

    if ($copyCount -eq 0) { Add-TaskIssue 'Es wurden keine bekannten Benutzerordner zum Sichern gefunden.' }
    if ($Drivers) { Write-TaskProgress -1 'Treiber werden gesichert (meist 1 bis 3 Minuten) …'; Export-CustomerDrivers -WindowsRoot $windowsRoot -BackupRoot $backupRoot }
    Write-TaskProgress -1 'Sicherung wird nachgezählt …'
    Save-CopyFailureList -TargetFolder $backupRoot -FileName 'Backup_Fehlerliste.txt'
    try {
        $files = @(Get-ChildItem -LiteralPath $backupRoot -Recurse -File -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'Backup_Fehlerliste.txt' })
        Write-TaskLog ("Gesicherte Datenmenge: {0:N0} Dateien, {1:N2} GB in {2}" -f $files.Count, (($files | Measure-Object Length -Sum).Sum / 1GB), $backupRoot)
    } catch {}
    Write-TaskLog 'Datensicherung beendet.'
}

function Test-IsProfileBackupFolder {
    param([string]$Path)
    if (-not $Path -or -not (Test-Path -LiteralPath $Path -PathType Container)) { return $false }
    $markers = @('Desktop','Dokumente','Bilder','Musik','Videos','Downloads','_Browser_Profile','Browserprofile','_Mail_Profile','OneDrive','Cloud','_Weitere_Ordner','_Weitere_Dateien')
    foreach ($child in @(Get-ChildItem -LiteralPath $Path -Directory -Force -ErrorAction SilentlyContinue)) {
        if ($child.Name -in $markers -or $child.Name -like '*_Extern') { return $true }
    }
    return $false
}

function Get-BackupProfileFolders {
    # Liefert die Profilordner einer Sicherung: WinLiveStick/aktuell (<Sicherung>\<Profil>) und älteres Format (<Sicherung>\Benutzer\<Profil>).
    param([Parameter(Mandatory=$true)][string]$BackupRoot)
    # Der Hauptordner zählt nur zusätzlich: Liegen dort lose Ordner wie "Bilder" UND Profilordner (<Konto>\Bilder …),
    # wurden früher nur die losen Ordner zurückgespielt (31 MB statt ~100 GB).
    $found = @()
    if (Test-IsProfileBackupFolder $BackupRoot) { $found += @(Get-Item -LiteralPath $BackupRoot -Force) }
    foreach ($base in @((Join-Path $BackupRoot 'Benutzer'), $BackupRoot)) {
        if (Test-Path -LiteralPath $base -PathType Container) {
            $found += @(Get-ChildItem -LiteralPath $base -Directory -Force -ErrorAction SilentlyContinue | Where-Object { Test-IsProfileBackupFolder $_.FullName })
        }
    }
    return @($found | Sort-Object FullName -Unique)
}

function Register-ThunderbirdProfiles {
    # Für Sicherungen, die nur den Profiles-Ordner enthalten (WinLiveStick): profiles.ini anlegen, falls noch keine existiert.
    param([Parameter(Mandatory=$true)][string]$ThunderbirdRoot,[string[]]$ProfileNames)
    if (-not $ProfileNames -or -not $ProfileNames.Count) { return }
    $ini = Join-Path $ThunderbirdRoot 'profiles.ini'
    if (Test-Path -LiteralPath $ini -PathType Leaf) {
        Write-TaskLog ("Hinweis: Thunderbird hat bereits eine profiles.ini. Wiederhergestelltes Profil bei Bedarf mit 'thunderbird.exe -P' auswählen: {0}" -f ($ProfileNames -join ', '))
        return
    }
    $default = @($ProfileNames | Where-Object { $_ -like '*.default-release' } | Select-Object -First 1)
    $default = if ($default.Count) { $default[0] } else { $ProfileNames[0] }
    $lines = New-Object 'System.Collections.Generic.List[string]'
    foreach ($line in @('[General]','StartWithLastProfile=1','Version=2','')) { [void]$lines.Add($line) }
    $index = 0
    foreach ($name in $ProfileNames) {
        [void]$lines.Add("[Profile$index]"); [void]$lines.Add('Name=' + ($name -replace '^[^.]+\.', '')); [void]$lines.Add('IsRelative=1'); [void]$lines.Add("Path=Profiles/$name")
        if ($name -eq $default) { [void]$lines.Add('Default=1') }
        [void]$lines.Add(''); $index++
    }
    [IO.File]::WriteAllLines($ini, [string[]]$lines, $script:Utf8NoBom)
    Write-TaskLog "Thunderbird: profiles.ini angelegt, Standardprofil $default."
}

function Resolve-OneDriveRestoreTarget {
    param([Parameter(Mandatory=$true)][string]$Name,[Parameter(Mandatory=$true)]$User)
    $direct = Join-Path $User.ProfilePath $Name
    if ($Name -like 'OneDrive*' -and (Test-Path -LiteralPath $direct -PathType Container)) { return $direct }
    $candidates = @()
    if ($Name -match '^(Personal|Consumer|OneDrive)$') { $candidates = @('OneDriveConsumer','OneDrive') }
    elseif ($Name -match '^(Business|OneDrive - .+)$') { $candidates = @('OneDriveCommercial') }
    foreach ($variable in $candidates) {
        $path = $User.OneDrive[$variable]
        if ($path -and (Test-Path -LiteralPath $path -PathType Container)) { return $path }
    }
    return $null
}

function Get-NestedExternDuplicates {
    # Ältere Sicherungen (vor WinLiveStick 2.24 / Kit 1.13): Lag ein verschobener Benutzerordner IN einem anderen
    # Standardordner (z. B. Musik in Downloads\Music), steckt er doppelt in der Sicherung (Downloads\Music UND Musik_Extern).
    # Erkennung: Unterordner (Tiefe 1-2) eines Standardordners mit genau gleicher Dateianzahl und Bytezahl wie <Name>_Extern.
    # Rückgabe: Hashtable Standardordner-Name -> Liste @{ Path (voller Pfad in der Sicherung); Relative; Extern }.
    param([Parameter(Mandatory=$true)][string]$BackupRoot)
    $result = @{}
    $externs = @()
    foreach ($item in $script:ShellFolderMap) {
        $path = Join-Path $BackupRoot ($item.Name + '_Extern')
        if (-not (Test-Path -LiteralPath $path -PathType Container)) { continue }
        $count = 0; $bytes = [int64]0
        try { foreach ($file in [IO.Directory]::EnumerateFiles($path, '*', [IO.SearchOption]::AllDirectories)) { $count++; try { $bytes += ([IO.FileInfo]::new($file)).Length } catch {} } } catch { continue }
        if ($count) { $externs += [pscustomobject]@{ Name = $item.Name; Count = $count; Bytes = $bytes } }
    }
    if (-not $externs.Count) { return $result }
    foreach ($item in $script:ShellFolderMap) {
        $std = (Join-Path $BackupRoot $item.Name).TrimEnd('\')
        if (-not (Test-Path -LiteralPath $std -PathType Container)) { continue }
        $agg = @{}
        try {
            foreach ($file in [IO.Directory]::EnumerateFiles($std, '*', [IO.SearchOption]::AllDirectories)) {
                $parts = $file.Substring($std.Length + 1).Split('\')
                if ($parts.Count -lt 2) { continue }
                $len = [int64]0; try { $len = ([IO.FileInfo]::new($file)).Length } catch {}
                for ($depth = 1; $depth -le [Math]::Min(2, $parts.Count - 1); $depth++) {
                    $key = $parts[0..($depth - 1)] -join '\'
                    if (-not $agg.ContainsKey($key)) { $agg[$key] = [int64[]]@(0, 0) }
                    $agg[$key][0]++; $agg[$key][1] += $len
                }
            }
        } catch { Write-TaskLog ("Doppelte Ordner in {0} nicht prüfbar: {1}" -f $std, $_.Exception.Message); continue }
        foreach ($extern in $externs) {
            if ($extern.Name -eq $item.Name) { continue }
            foreach ($key in @($agg.Keys | Sort-Object Length)) {
                if ($agg[$key][0] -eq $extern.Count -and $agg[$key][1] -eq $extern.Bytes) {
                    if (-not $result.ContainsKey($item.Name)) { $result[$item.Name] = @() }
                    # Unterordner eines schon gefundenen Treffers (alle Dateien in einem Unterordner) nicht noch einmal melden.
                    if (@($result[$item.Name] | Where-Object { $key.StartsWith($_.Relative + '\', [StringComparison]::OrdinalIgnoreCase) }).Count) { continue }
                    $result[$item.Name] += [pscustomobject]@{ Path = (Join-Path $std $key); Relative = $key; Extern = $extern.Name }
                }
            }
        }
    }
    return $result
}

function Invoke-RestoreUserData {
    param([string]$BackupRoot,[bool]$Profiles,[bool]$OneDrive)
    if (-not (Test-Path -LiteralPath $BackupRoot -PathType Container)) { throw 'Der gewählte Sicherungsordner wurde nicht gefunden.' }
    $user = Get-TaskUser
    Write-TaskLog "Wiederherstellung aus: $BackupRoot"
    Write-TaskLog "Zielkonto: $($user.Name) ($($user.ProfilePath))"
    $shellFolders = Get-ProfileShellFolderValues -ProfilePath $user.ProfilePath -Sid $user.Sid
    $script:CopyFailures = New-Object 'System.Collections.Generic.List[object]'
    $restored = 0
    $duplicates = Get-NestedExternDuplicates -BackupRoot $BackupRoot
    $jobs = @()
    foreach ($item in $script:ShellFolderMap) {
        $jobs += @{ Path = (Join-Path $BackupRoot $item.Name); ExcludeDirs = @(if ($duplicates.ContainsKey($item.Name)) { $duplicates[$item.Name] | ForEach-Object { $_.Path } }) }
        $jobs += @{ Path = (Join-Path $BackupRoot ($item.Name + '_Extern')) }
    }
    foreach ($group in @('_Weitere_Ordner') + $(if ($OneDrive) { 'Cloud','OneDrive' }) + $(if ($Profiles) { '_Browser_Profile','Browserprofile','_Mail_Profile' })) {
        if ($group -and (Test-Path -LiteralPath (Join-Path $BackupRoot $group) -PathType Container)) { foreach ($dir in @(Get-ChildItem -LiteralPath (Join-Path $BackupRoot $group) -Directory -Force -ErrorAction SilentlyContinue)) { $jobs += @{ Path = $dir.FullName } } }
    }
    $jobs += @{ Path = (Join-Path $BackupRoot '_Weitere_Dateien') }
    Initialize-CopyPlan -Jobs $jobs
    foreach ($driverDir in @((Join-Path $BackupRoot '_Treiber'), (Join-Path (Split-Path -Parent $BackupRoot.TrimEnd('\')) '_Treiber'))) {
        if (Test-Path -LiteralPath (Join-Path $driverDir 'LIESMICH.txt')) { Write-TaskLog ("Hinweis: Die Sicherung enthält Treiber ({0}). Nur auf demselben Gerät nach einer Neuinstallation verwenden: pnputil /add-driver *.inf /subdirs /install (siehe LIESMICH.txt)." -f $driverDir); break }
    }

    foreach ($item in $script:ShellFolderMap) {
        $target = Join-Path $user.ProfilePath $item.Default
        if ($shellFolders.ContainsKey($item.Name)) {
            $resolved = Resolve-ProfileFolderPath -RawPath $shellFolders[$item.Name] -ProfilePath $user.ProfilePath
            if ($resolved) { $target = $resolved }
        }
        foreach ($folderName in @($item.Name, ($item.Name + '_Extern'))) {
            $source = Join-Path $BackupRoot $folderName
            if (Test-Path -LiteralPath $source -PathType Container) {
                $exclude = @()
                if ($folderName -eq $item.Name -and $duplicates.ContainsKey($item.Name)) {
                    foreach ($dup in $duplicates[$item.Name]) {
                        $exclude += $dup.Path
                        Write-TaskLog ("Doppelt gesichert: {0}\{1} = {2}_Extern – wird nur in den Ordner {2} zurückgespielt, nicht zusätzlich nach {0}." -f $item.Name, $dup.Relative, $dup.Extern)
                    }
                }
                Write-TaskLog "Wiederhergestellt: $folderName -> $target"
                [void](Invoke-Robocopy -Source $source -Destination $target -ExcludeDirs $exclude); $restored++
            }
        }
    }

    # Selbst angelegte Ordner und lose Dateien zurück ins Benutzerverzeichnis (gleicher Name wie beim Kunden).
    $extraDirs = Join-Path $BackupRoot '_Weitere_Ordner'
    if (Test-Path -LiteralPath $extraDirs -PathType Container) {
        foreach ($dir in @(Get-ChildItem -LiteralPath $extraDirs -Directory -Force -ErrorAction SilentlyContinue)) {
            $target = Join-Path $user.ProfilePath $dir.Name
            Write-TaskLog "Wiederhergestellt: eigener Ordner $($dir.Name) -> $target"
            [void](Invoke-Robocopy -Source $dir.FullName -Destination $target); $restored++
        }
    }
    $extraFiles = Join-Path $BackupRoot '_Weitere_Dateien'
    if (Test-Path -LiteralPath $extraFiles -PathType Container) {
        Write-TaskLog "Wiederhergestellt: lose Dateien -> $($user.ProfilePath)"
        [void](Invoke-Robocopy -Source $extraFiles -Destination $user.ProfilePath); $restored++
    }

    # Cloud-Ordner (OneDrive, Dropbox …): nur in einen schon eingerichteten Cloud-Ordner, neuere Dateien dort bleiben.
    $cloudBackup = Join-Path $BackupRoot 'Cloud'
    if (Test-Path -LiteralPath $cloudBackup -PathType Container) {
        foreach ($folder in @(Get-ChildItem -LiteralPath $cloudBackup -Directory -Force -ErrorAction SilentlyContinue)) {
            $target = Join-Path $user.ProfilePath $folder.Name
            if (-not (Test-Path -LiteralPath $target -PathType Container) -and $folder.Name -like 'OneDrive*') { $target = Resolve-OneDriveRestoreTarget -Name $folder.Name -User $user }
            if (-not $OneDrive) { Write-TaskLog "HINWEIS Cloud-Speicher: Sicherung enthält lokale Dateien aus '$($folder.Name)' (Ordner Cloud\$($folder.Name)) – nicht zurückgespielt (nicht gewählt)."; continue }
            if ($target -and (Test-Path -LiteralPath $target -PathType Container)) {
                Write-TaskLog "Wiederhergestellt: Cloud '$($folder.Name)' -> $target (neuere Dateien im Ziel bleiben erhalten)"
                [void](Invoke-Robocopy -Source $folder.FullName -Destination $target -KeepNewer); $restored++
            } else {
                Add-TaskIssue "Cloud-Ordner '$($folder.Name)' ist auf diesem PC nicht eingerichtet. Dienst einrichten/anmelden und die Wiederherstellung erneut starten (Daten liegen in der Sicherung unter Cloud\$($folder.Name))."
            }
        }
    }

    if ($Profiles) {
        $localAppData = Join-Path $user.ProfilePath 'AppData\Local'
        $roamingAppData = Join-Path $user.ProfilePath 'AppData\Roaming'
        if ($shellFolders.ContainsKey('Local AppData')) { $resolved = Resolve-ProfileFolderPath -RawPath $shellFolders['Local AppData'] -ProfilePath $user.ProfilePath; if ($resolved) { $localAppData = $resolved } }
        if ($shellFolders.ContainsKey('AppData')) { $resolved = Resolve-ProfileFolderPath -RawPath $shellFolders['AppData'] -ProfilePath $user.ProfilePath; if ($resolved) { $roamingAppData = $resolved } }

        foreach ($mapping in Get-BrowserProfileMappings) {
            $base = if ($mapping.Base -eq 'Local') { $localAppData } else { $roamingAppData }
            foreach ($area in @('_Browser_Profile','Browserprofile')) {
                $source = Join-Path $BackupRoot (Join-Path $area $mapping.Name)
                if (Test-Path -LiteralPath $source -PathType Container) {
                    $target = Join-Path $base $mapping.SubPath
                    Write-TaskLog "Wiederhergestellt: $($mapping.Name) -> $target"
                    [void](Invoke-Robocopy -Source $source -Destination $target); $restored++
                    break
                }
            }
        }

        $thunderbirdSource = Join-Path $BackupRoot '_Mail_Profile\Thunderbird'
        if (Test-Path -LiteralPath $thunderbirdSource -PathType Container) {
            $thunderbirdTarget = Join-Path $roamingAppData 'Thunderbird'
            if (Test-Path -LiteralPath (Join-Path $thunderbirdSource 'profiles.ini') -PathType Leaf) {
                Write-TaskLog "Wiederhergestellt: Thunderbird -> $thunderbirdTarget"
                [void](Invoke-Robocopy -Source $thunderbirdSource -Destination $thunderbirdTarget); $restored++
            } else {
                $profileTarget = Join-Path $thunderbirdTarget 'Profiles'
                Write-TaskLog "Wiederhergestellt: Thunderbird-Profile -> $profileTarget"
                [void](Invoke-Robocopy -Source $thunderbirdSource -Destination $profileTarget); $restored++
                Register-ThunderbirdProfiles -ThunderbirdRoot $thunderbirdTarget -ProfileNames @(Get-ChildItem -LiteralPath $thunderbirdSource -Directory -Force -ErrorAction SilentlyContinue | ForEach-Object Name)
            }
        }

        $outlookSource = Join-Path $BackupRoot '_Mail_Profile\Outlook'
        if (Test-Path -LiteralPath $outlookSource -PathType Container) {
            $outlookTarget = Join-Path $localAppData 'Microsoft\Outlook'
            Write-TaskLog "Wiederhergestellt: Outlook-Datendateien -> $outlookTarget"
            [void](Invoke-Robocopy -Source $outlookSource -Destination $outlookTarget); $restored++
            Write-TaskLog 'Hinweis: PST-Dateien in Outlook über Datei > Kontoeinstellungen > Datendateien einbinden. OST-Dateien sind nur Zwischenspeicher und werden vom Postfach neu geladen.'
        }
        Write-TaskLog 'Hinweis: In Chrome, Edge, Brave, Vivaldi und Opera gespeicherte Passwörter und Anmeldungen sind an das alte Windows-Konto gebunden und nach einer Neuinstallation meist nicht lesbar. Lesezeichen, Verlauf und Erweiterungen bleiben erhalten; Passwörter über die Browser-Synchronisierung oder einen Export übernehmen.'
    }

    if ($OneDrive) {
        $oneDriveBackup = Join-Path $BackupRoot 'OneDrive'
        if (Test-Path -LiteralPath $oneDriveBackup -PathType Container) {
            foreach ($folder in @(Get-ChildItem -LiteralPath $oneDriveBackup -Directory -Force -ErrorAction SilentlyContinue)) {
                $target = Resolve-OneDriveRestoreTarget -Name $folder.Name -User $user
                if ($target) { Write-TaskLog "Wiederhergestellt: OneDrive '$($folder.Name)' -> $target"; [void](Invoke-Robocopy -Source $folder.FullName -Destination $target); $restored++ }
                else { Add-TaskIssue "Kein passender OneDrive-Ordner für '$($folder.Name)' gefunden. OneDrive zuerst einrichten und die Wiederherstellung erneut starten." }
            }
        }
    }

    if ($restored -eq 0) { Add-TaskIssue 'Im gewählten Ordner wurden keine wiederherstellbaren Daten gefunden.' }
    Save-CopyFailureList -TargetFolder (Split-Path -Parent $script:LogPath) -FileName ('Wiederherstellung_Fehlerliste_{0}.txt' -f (Get-Date -Format 'yyyyMMdd_HHmmss'))
    Write-TaskLog 'Wiederherstellung beendet. Robocopy löscht keine zusätzlichen Dateien im Ziel; gleichnamige Dateien können überschrieben worden sein.'
}

# ---------------------------------------------------------------------------
# BitLocker
# ---------------------------------------------------------------------------

function Invoke-DisableBitLocker {
    $drive = $env:SystemDrive
    $manageBde = Get-WindowsToolPath 'manage-bde.exe'
    [void](Invoke-NativeCommand $manageBde @('-status',$drive) "BitLocker-Status $drive" -NoIssue)
    $volumeStatus = $null
    try {
        $volume = Get-BitLockerVolume -MountPoint $drive -ErrorAction Stop
        $volumeStatus = [string]$volume.VolumeStatus
        Write-TaskLog ("BitLocker {0}: Status {1}; Schutz {2}; verschlüsselt {3} Prozent" -f $drive, $volume.VolumeStatus, $volume.ProtectionStatus, $volume.EncryptionPercentage)
    } catch { Write-TaskLog ("BitLocker-Status per PowerShell nicht lesbar: {0}" -f $_.Exception.Message) }
    if ($volumeStatus -eq 'FullyDecrypted') { Write-TaskLog "Laufwerk $drive ist bereits vollständig entschlüsselt. Es ist nichts zu tun."; return }
    if ($volumeStatus -eq 'DecryptionInProgress') { Write-TaskLog "Laufwerk $drive wird bereits entschlüsselt. Fortschritt: manage-bde -status $drive"; return }
    Write-TaskLog 'Wiederherstellungsschlüssel vor der Entschlüsselung (Protokoll vertraulich behandeln):'
    [void](Invoke-NativeCommand $manageBde @('-protectors','-get',$drive,'-Type','RecoveryPassword') 'BitLocker-Wiederherstellungsschlüssel' -NoIssue)
    [void](Invoke-NativeCommand $manageBde @('-off',$drive) "BitLocker vollständig entschlüsseln $drive")
    Write-TaskLog "Windows setzt die vollständige Entschlüsselung im Hintergrund fort. Fortschritt: manage-bde -status $drive"
}

# ---------------------------------------------------------------------------
# Abgestimmt mit WinLiveStick (Offline-Toolkit): Funktionen für das laufende Windows
# und den abgesicherten Modus.
# ---------------------------------------------------------------------------

function Test-SafeMode {
    # Windows setzt SAFEBOOT_OPTION (Minimal / Network) für alle Prozesse im abgesicherten Modus.
    return [bool]$env:SAFEBOOT_OPTION
}

function Get-NativeOutput {
    # Führt ein Konsolenprogramm aus und liefert nur die Ausgabezeilen (ohne Protokoll), z. B. für bcdedit.
    param([Parameter(Mandatory=$true)][string]$FilePath,[string[]]$Arguments=@())
    $startInfo = [Diagnostics.ProcessStartInfo]::new()
    $startInfo.FileName = $FilePath; $startInfo.Arguments = Join-ProcessArguments $Arguments
    $startInfo.UseShellExecute = $false; $startInfo.CreateNoWindow = $true
    $startInfo.RedirectStandardOutput = $true; $startInfo.RedirectStandardError = $true
    $startInfo.StandardOutputEncoding = Get-OemEncoding; $startInfo.StandardErrorEncoding = Get-OemEncoding
    $process = [Diagnostics.Process]::new(); $process.StartInfo = $startInfo
    try {
        [void]$process.Start()
        $stderrTask = $process.StandardError.ReadToEndAsync()
        $text = $process.StandardOutput.ReadToEnd(); $process.WaitForExit(); [void]$stderrTask.GetAwaiter().GetResult()
        return @($text -split "`r?`n")
    } finally { $process.Dispose() }
}

function Get-VolumeSerial {
    param([string]$Root)
    try {
        $lines = Get-NativeOutput (Join-Path $env:WINDIR 'System32\cmd.exe') @('/c',('vol {0}' -f $Root.TrimEnd('\')))
        $match = [regex]::Match(($lines -join ' '),'([0-9A-F]{4}-[0-9A-F]{4})')
        if ($match.Success) { return $match.Groups[1].Value }
    } catch {}
    return ''
}

function Get-RegistryBackupRoot {
    # Bevorzugt die Datenpartition des WinLiveStick (Ordner WinLive_Sicherungspunkte oder sources\install*.wim), sonst das Systemlaufwerk.
    foreach ($drive in [IO.DriveInfo]::GetDrives()) {
        try {
            if (-not $drive.IsReady -or $drive.DriveType -notin @([IO.DriveType]::Fixed,[IO.DriveType]::Removable)) { continue }
            $root = $drive.RootDirectory.FullName
            if ($root.TrimEnd('\') -ieq $env:SystemDrive) { continue }
            if ((Test-Path -LiteralPath (Join-Path $root 'WinLive_Sicherungspunkte') -PathType Container) -or @(Get-ChildItem -LiteralPath (Join-Path $root 'sources') -Filter 'install*.wim' -File -ErrorAction SilentlyContinue).Count) { return $root }
        } catch {}
    }
    return ($env:SystemDrive + '\')
}

function New-RegistryBackupPoint {
    # Registry-Sicherung im Format des WinLiveStick: WinLive_Sicherungspunkte\<Zeit>_<Anlass>\config\<Hive> + info.txt.
    # Zurückspielen offline mit dem WinLiveStick (Link "Sicherungspunkt zurückspielen"). Rückgabe: Pfad oder $null.
    param([Parameter(Mandatory=$true)][string]$Reason)
    # Dem Kunden zugeordnet: im Kundenordner (Berichte-Logs\<Kunde>\<Termin>\Sicherungspunkte); ohne Termin wie früher.
    $safeReason = ($Reason -replace '[^\p{L}\p{N}-]+','_').Trim('_')
    $pointBase = if ($VisitDir) { Join-Path $VisitDir 'Sicherungspunkte' } else { Join-Path (Get-RegistryBackupRoot) 'WinLive_Sicherungspunkte' }
    $destination = Join-Path $pointBase ('{0}_{1}' -f (Get-Date -Format 'yyyyMMdd_HHmmss'), $safeReason)
    $config = Join-Path $destination 'config'
    try { New-Item -ItemType Directory -Path $config -Force -ErrorAction Stop | Out-Null }
    catch { Add-TaskIssue ("Registry-Sicherung: Ordner nicht anlegbar ({0}): {1}" -f $destination, $_.Exception.Message); return $null }
    Write-TaskLog "Lege Registry-Sicherungspunkt an: $destination"
    $reg = Get-WindowsToolPath 'reg.exe'
    $hives = [ordered]@{ SYSTEM='HKLM\SYSTEM'; SOFTWARE='HKLM\SOFTWARE'; SAM='HKLM\SAM'; SECURITY='HKLM\SECURITY'; DEFAULT='HKU\.DEFAULT'; DRIVERS='HKLM\DRIVERS'; COMPONENTS='HKLM\COMPONENTS' }
    $saved = New-Object 'System.Collections.Generic.List[string]'
    foreach ($name in $hives.Keys) {
        $file = Join-Path $config $name
        $code = Invoke-NativeCommand $reg @('save',$hives[$name],$file,'/y') "Registry sichern: $name" -NoIssue
        if ($code -ne 0 -and $name -in @('COMPONENTS','DRIVERS')) {
            # Diese Hives sind nicht immer geladen: vorübergehend laden, sichern, wieder entladen.
            $temporaryKey = "HKLM\SSK_$name"
            if ((Invoke-NativeCommand $reg @('load',$temporaryKey,(Join-Path $env:WINDIR "System32\config\$name")) "Hive laden: $name" -NoIssue) -eq 0) {
                $code = Invoke-NativeCommand $reg @('save',$temporaryKey,$file,'/y') "Registry sichern: $name" -NoIssue
                [gc]::Collect(); [gc]::WaitForPendingFinalizers()
                [void](Invoke-NativeCommand $reg @('unload',$temporaryKey) "Hive entladen: $name" -NoIssue)
            }
        }
        if ($code -eq 0 -and (Test-Path -LiteralPath $file -PathType Leaf)) { [void]$saved.Add($name) }
        elseif ($name -in @('COMPONENTS','DRIVERS')) { Write-TaskLog "Registry-Sicherung: $name ist im laufenden Windows gesperrt und wird nicht gesichert (offline mit dem WinLiveStick möglich)." }
        else { Write-TaskLog "Registry-Sicherung: $name nicht gesichert." }
    }
    if (-not ($saved.Contains('SYSTEM') -and $saved.Contains('SOFTWARE'))) {
        Add-TaskIssue 'Registry-Sicherung unvollständig: SYSTEM oder SOFTWARE konnte nicht gesichert werden.'
        return $null
    }
    $pending = Join-Path $env:WINDIR 'WinSxS\pending.xml'
    if (Test-Path -LiteralPath $pending -PathType Leaf) { try { Copy-Item -LiteralPath $pending -Destination (Join-Path $destination 'pending.xml') -Force -ErrorAction Stop } catch {} }
    $build = ''; $edition = ''
    try { $cv = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction Stop; $build = '{0}.{1}' -f $cv.CurrentBuildNumber, $cv.UBR; $edition = [string]$cv.EditionID } catch {}
    $customer = if ($CustomerName) { $CustomerName } else { '' }
    $info = @(
        "Erstellt=$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')", "Anlass=$Reason", "Windows=$($env:SystemDrive)\", "Seriennummer=$(Get-VolumeSerial $env:SystemDrive)",
        "Build=$build", "Edition=$edition", "Kunde=$customer", "Geraet=$($env:COMPUTERNAME)", "Termin=$(if ($VisitDir) { $VisitDir } else { '' })", "Toolkit=System-Service-Kit v$($script:KitVersion) (online)", "Dateien=$($saved -join ',')",
        "PendingXml=$([bool](Test-Path -LiteralPath (Join-Path $destination 'pending.xml')))", "AbgesicherterModus=$(Test-SafeMode)"
    )
    [IO.File]::WriteAllLines((Join-Path $destination 'info.txt'), [string[]]$info, [Text.UTF8Encoding]::new($true))
    $size = (Get-ChildItem -LiteralPath $config -File | Measure-Object Length -Sum).Sum
    Write-TaskLog ("Registry-Sicherungspunkt angelegt: {0} ({1} Hives, {2:N0} MB). Zurückspielen offline mit dem WinLiveStick (Sicherungspunkt zurückspielen)." -f $destination, $saved.Count, ($size / 1MB))
    return $destination
}

function Read-FileTail {
    # Liest das Ende einer (evtl. noch geöffneten) Textdatei.
    param([string]$Path,[int]$MaxBytes = 4MB,[Text.Encoding]$Encoding = [Text.Encoding]::UTF8)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return @() }
    $stream = [IO.FileStream]::new($Path,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]'ReadWrite,Delete')
    try {
        $length = $stream.Length; $start = [Math]::Max([int64]0, $length - $MaxBytes)
        if ($Encoding -is [Text.UnicodeEncoding] -and ($start % 2)) { $start++ }
        [void]$stream.Seek($start,[IO.SeekOrigin]::Begin)
        $buffer = New-Object byte[] ($length - $start); $read = 0
        while ($read -lt $buffer.Length) { $n = $stream.Read($buffer,$read,$buffer.Length - $read); if ($n -le 0) { break }; $read += $n }
        $lines = $Encoding.GetString($buffer,0,$read) -split "`r?`n"
        if ($start -gt 0 -and $lines.Count -gt 1) { $lines = $lines[1..($lines.Count - 1)] }
        return $lines
    } finally { $stream.Dispose() }
}

function Get-BugcheckName {
    # Schlüssel als Hex-Text (PS 5.1 liest 0xC000021A als negative Int32-Zahl).
    param([uint32]$Code)
    $names = @{'A'='IRQL_NOT_LESS_OR_EQUAL';'19'='BAD_POOL_HEADER';'1A'='MEMORY_MANAGEMENT';'1E'='KMODE_EXCEPTION_NOT_HANDLED';'24'='NTFS_FILE_SYSTEM';'3B'='SYSTEM_SERVICE_EXCEPTION';'50'='PAGE_FAULT_IN_NONPAGED_AREA';'6B'='PROCESS1_INITIALIZATION_FAILED';'7A'='KERNEL_DATA_INPAGE_ERROR';'7B'='INACCESSIBLE_BOOT_DEVICE';'7E'='SYSTEM_THREAD_EXCEPTION_NOT_HANDLED';'9F'='DRIVER_POWER_STATE_FAILURE';'C2'='BAD_POOL_CALLER';'C4'='DRIVER_VERIFIER_DETECTED_VIOLATION';'D1'='DRIVER_IRQL_NOT_LESS_OR_EQUAL';'ED'='UNMOUNTABLE_BOOT_VOLUME';'EF'='CRITICAL_PROCESS_DIED';'F4'='CRITICAL_OBJECT_TERMINATION';'101'='CLOCK_WATCHDOG_TIMEOUT';'116'='VIDEO_TDR_FAILURE';'119'='VIDEO_SCHEDULER_INTERNAL_ERROR';'124'='WHEA_UNCORRECTABLE_ERROR';'133'='DPC_WATCHDOG_VIOLATION';'139'='KERNEL_SECURITY_CHECK_FAILURE';'154'='UNEXPECTED_STORE_EXCEPTION';'1000007E'='SYSTEM_THREAD_EXCEPTION_NOT_HANDLED_M';'1000008E'='KERNEL_MODE_EXCEPTION_NOT_HANDLED_M';'C000021A'='STATUS_SYSTEM_PROCESS_TERMINATED'}
    $key = '{0:X}' -f $Code
    if ($names.ContainsKey($key)) { return $names[$key] }
    return ''
}

function Get-RollupPackages {
    # Installierte kumulative Updates (RollupFix) mit Installationsdatum, neueste zuerst.
    $packages = @(Get-WindowsPackage -Online -ErrorAction Stop | Where-Object { $_.PackageName -like 'Package_for_RollupFix~*' -and [string]$_.PackageState -eq 'Installed' })
    return @($packages | Sort-Object InstallTime -Descending | ForEach-Object {
        $version = if ($_.PackageName -match '~~([\d.]+)$') { $Matches[1] } else { $_.PackageName }
        [pscustomobject]@{ PackageName = $_.PackageName; Version = $version; InstallTime = $_.InstallTime }
    })
}

function Get-EventDiskTarget {
    # Ordnet ein Datenträger-/NTFS-Ereignis einem Laufwerk zu. Rückgabe: Kind = System | Intern | Extern | Entfernt | Unbekannt, Label = Text.
    # Grundlage ist der HEUTIGE Zustand: Datenträgernummern/Buchstaben älterer Ereignisse können sich durch An-/Abstecken verschoben haben.
    param($Event)
    if ($null -eq $script:DiskMap) {
        $script:DiskMap = @{}; $script:LetterMap = @{}; $script:SystemDiskNumber = -1; $script:SystemVolumeDevice = ''
        try { foreach ($disk in @(Get-Disk -ErrorAction Stop)) { $script:DiskMap[[int]$disk.Number] = $disk } } catch {}
        try { foreach ($partition in @(Get-Partition -ErrorAction Stop | Where-Object { $_.DriveLetter })) { $script:LetterMap[([string]$partition.DriveLetter).ToUpperInvariant()] = [int]$partition.DiskNumber } } catch {}
        $systemLetter = $env:SystemDrive.TrimEnd(':').ToUpperInvariant()
        if ($script:LetterMap.ContainsKey($systemLetter)) { $script:SystemDiskNumber = $script:LetterMap[$systemLetter] }
        try {
            if (-not ('SskDosDevice' -as [type])) { Add-Type -TypeDefinition 'using System; using System.Text; using System.Runtime.InteropServices; public static class SskDosDevice { [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)] public static extern uint QueryDosDevice(string name, StringBuilder target, int max); }' }
            $buffer = New-Object Text.StringBuilder 1024
            if ([SskDosDevice]::QueryDosDevice($env:SystemDrive, $buffer, 1024) -gt 0) { $script:SystemVolumeDevice = $buffer.ToString() }
        } catch {}
    }
    $describe = {
        param([int]$Number,[string]$Prefix)
        if ($Number -eq $script:SystemDiskNumber) { return [pscustomobject]@{ Kind = 'System'; Label = "Systemlaufwerk $($env:SystemDrive)" } }
        if (-not $script:DiskMap.ContainsKey($Number)) { return [pscustomobject]@{ Kind = 'Entfernt'; Label = "$Prefix (heute nicht mehr angeschlossen – vermutlich geprüfte Kunden-/Fremdplatte)" } }
        $disk = $script:DiskMap[$Number]; $bus = [string]$disk.BusType
        $letters = @($script:LetterMap.Keys | Where-Object { $script:LetterMap[$_] -eq $Number } | Sort-Object | ForEach-Object { "${_}:" }) -join ', '
        $name = ('{0}: heute {1} (Datenträger {2}, {3}{4})' -f $Prefix, $disk.FriendlyName, $Number, $bus, $(if ($letters) { ', ' + $letters } else { '' }))
        if ($bus -in @('USB','SD','1394','File Backed Virtual','Virtual') -or [string]$disk.Path -match '(?i)usbstor') { return [pscustomobject]@{ Kind = 'Extern'; Label = "$name – extern/USB (Zuordnung nach heutigem Stand; Nummern/Buchstaben wechseln beim An-/Abstecken)" } }
        return [pscustomobject]@{ Kind = 'Intern'; Label = "$name – intern" }
    }
    if ([string]$Event.ProviderName -match '(?i)uasp|usbstor') { return [pscustomobject]@{ Kind = 'Extern'; Label = 'USB-Adapter/-Platte' } }
    $text = ([string]$Event.Message) + ' ' + ((@($Event.Properties) | ForEach-Object { [string]$_.Value }) -join ' ')
    if ($text -match '(?i)\b(?:Volume|Laufwerk|drive)\s+"?([A-Z]):') {
        $letter = $Matches[1].ToUpperInvariant()
        if ("${letter}:" -ieq $env:SystemDrive) { return [pscustomobject]@{ Kind = 'System'; Label = "Systemlaufwerk $($env:SystemDrive)" } }
        if ($script:LetterMap.ContainsKey($letter)) { return (& $describe $script:LetterMap[$letter] "Laufwerk ${letter}:") }
        return [pscustomobject]@{ Kind = 'Entfernt'; Label = "Laufwerk ${letter}: (heute nicht vorhanden – vermutlich geprüfte Kunden-/Fremdplatte)" }
    }
    if ($text -match '\\Device\\Harddisk(\d+)\\' -or $text -match '(?i)f(?:ü|ue)r den Datentr(?:ä|ae)ger "(\d+)"|for disk (\d+)') {
        $number = [int]($Matches[1..3] | Where-Object { $_ } | Select-Object -First 1)
        return (& $describe $number "Datenträger $number")
    }
    if ($text -match '(\\Device\\HarddiskVolume\d+)(?!\d)') {
        if ($script:SystemVolumeDevice -and $Matches[1] -ieq $script:SystemVolumeDevice) { return [pscustomobject]@{ Kind = 'System'; Label = "Systemlaufwerk $($env:SystemDrive)" } }
        return [pscustomobject]@{ Kind = 'Unbekannt'; Label = ($Matches[1] -replace '^\\Device\\','') }
    }
    return [pscustomobject]@{ Kind = 'Unbekannt'; Label = 'nicht zuordenbares Laufwerk' }
}

function Invoke-StartupAnalysis {
    # Startprobleme im laufenden bzw. abgesichert gestarteten Windows analysieren (nur lesen).
    Write-TaskLog 'Startprobleme analysieren gestartet (nur lesend, es wird nichts geändert).'
    $recommendations = New-Object 'System.Collections.Generic.List[object]'
    $recommend = { param([int]$Priority,[string]$Text) [void]$recommendations.Add([pscustomobject]@{ Priority = $Priority; Text = $Text }) }
    $finding = { param([string]$Text) Write-TaskLog "BEFUND: $Text" }
    $windowsRoot = $env:SystemDrive + '\'

    # ---- Startmodus und Startkonfiguration
    if (Test-SafeMode) { & $finding ("Windows läuft im abgesicherten Modus ({0})." -f $env:SAFEBOOT_OPTION) }
    try {
        $bcd = @(Get-NativeOutput (Get-WindowsToolPath 'bcdedit.exe') @('/enum','{current}'))
        $safeboot = $bcd | Where-Object { $_ -match '^\s*safeboot\s+(\S+)' } | Select-Object -First 1
        if ($safeboot) {
            & $finding ("Der abgesicherte Modus ist in der Startkonfiguration dauerhaft eingestellt ({0}) – Windows startet so bei jedem Neustart abgesichert." -f ($safeboot.Trim() -replace '\s+',' '))
            & $recommend 1 "Abgesicherten Modus beenden (Aufgabe 'Abgesicherten Modus beenden'), danach normal neu starten und prüfen."
        }
        if ($bcd | Where-Object { $_ -match '^\s*bootlog\s+(Yes|Ja)' }) {
            & $finding 'Startprotokollierung ist eingeschaltet (Windows\ntbtlog.txt).'
            if (Test-SafeMode) { & $finding 'Startprotokollierung bis zur Lösung des Startproblems eingeschaltet lassen – das Protokoll des nächsten Fehlstarts zeigt den zuletzt geladenen Treiber.' }
            else { & $recommend 6 "Startprotokollierung ist noch eingeschaltet: Wird sie nicht mehr gebraucht, ausschalten (Aufgabe 'Abgesicherten Modus beenden' -> 'Nein' bzw. Eingabeaufforderung als Administrator: bcdedit /deletevalue {current} bootlog)." }
        }
    } catch { Write-TaskLog ("Startkonfiguration nicht lesbar: {0}" -f $_.Exception.Message) }
    try {
        $os = Get-CimInstance Win32_OperatingSystem -ErrorAction Stop
        & $finding ("Windows {0}, Build {1}; letzter Start {2:dd.MM.yyyy HH:mm}" -f $os.Caption, $os.BuildNumber, $os.LastBootUpTime)
        $freeGb = [Math]::Round(([IO.DriveInfo]::new($windowsRoot)).AvailableFreeSpace / 1GB, 1)
        & $finding ("Freier Speicher auf {0}: {1} GB" -f $env:SystemDrive, $freeGb)
        if ($freeGb -lt 10) { & $recommend 2 ("Nur {0} GB frei auf {1}: Updates scheitern so häufig. Speicher freigeben (Temp bereinigen, Daten auslagern)." -f $freeGb, $env:SystemDrive) }
    } catch {}

    # ---- Windows-Startreparatur (SrtTrail)
    $srtPath = Join-Path $env:WINDIR 'System32\LogFiles\Srt\SrtTrail.txt'
    $faultyLcu = $false; $srtTime = $null; $lastGoodBoot = $null; $srtStale = $false
    if (Test-Path -LiteralPath $srtPath -PathType Leaf) {
        $srtTime = (Get-Item -LiteralPath $srtPath -Force).LastWriteTime
        $srtInfo = ConvertFrom-SrtTrail -Lines @(Read-FileTail -Path $srtPath -MaxBytes 2MB -Encoding ([Text.Encoding]::Unicode)) -Language ([Globalization.CultureInfo]::InstalledUICulture.Name)
        $lastGoodBoot = $srtInfo.LastBootDate; $attempts = $(if ($srtInfo.Attempts) { $srtInfo.Attempts } else { 'unbekannt viele' })
        $lastBoot = $(if ($lastGoodBoot) { $lastGoodBoot.ToString('dd.MM.yyyy HH:mm') } elseif ($srtInfo.LastBoot) { $srtInfo.LastBoot } else { 'unbekannt' })
        $causeText = $(if (@($srtInfo.Causes).Count) { @($srtInfo.Causes) -join ' | ' } elseif ($srtInfo.Recognised) { 'keine' } else { 'Protokoll nicht auswertbar' })
        $binary = Join-Path $env:WINDIR 'System32\LogFiles\Srt\SrtTrail.log'
        if (Test-Path -LiteralPath $binary -PathType Leaf) { try { $faultyLcu = ([Text.Encoding]::Unicode.GetString([IO.File]::ReadAllBytes($binary)) -match 'FaultyLCUInstalled') } catch {} }
        & $finding ("Windows-Startreparatur: {0} Versuch(e), letzter erfolgreicher Start {1}, zuletzt gelaufen {2:dd.MM.yyyy HH:mm}; Ursache: {3}{4}" -f $attempts, $lastBoot, $srtTime, $causeText, $(if ($faultyLcu) { ' [fehlerhaftes kumulatives Update]' } else { '' }))
    } else { & $finding 'Kein Protokoll der Windows-Startreparatur vorhanden.' }
    # Läuft Windows gerade NORMAL und wurde nach dem SrtTrail-Eintrag gestartet, ist dessen Befund überholt.
    if ($srtTime -and -not (Test-SafeMode)) {
        try { $bootTime = (Get-CimInstance Win32_OperatingSystem -ErrorAction Stop).LastBootUpTime; if ($bootTime -gt $srtTime) { $srtStale = $true; $faultyLcu = $false; & $finding ("Das Startreparatur-Protokoll ist überholt: Windows ist danach normal gestartet ({0:dd.MM.yyyy HH:mm}). Dessen Ursache wird nicht mehr gewertet." -f $bootTime) } } catch {}
    }

    # ---- Ausstehende Update-Vorgänge
    $pendingReasons = New-Object 'System.Collections.Generic.List[string]'
    $cbsKey = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing'
    if (Test-Path -LiteralPath (Join-Path $env:WINDIR 'WinSxS\pending.xml')) { [void]$pendingReasons.Add('pending.xml') }
    if (Test-Path -LiteralPath "$cbsKey\RebootPending") { [void]$pendingReasons.Add('RebootPending') }
    if (Test-Path -LiteralPath "$cbsKey\PackagesPending") { [void]$pendingReasons.Add('PackagesPending') }
    if (Test-Path -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') { [void]$pendingReasons.Add('Windows Update: Neustart erforderlich') }
    try { $state = (Get-ItemProperty -LiteralPath $cbsKey -ErrorAction Stop).ExecuteState; if ($null -ne $state) { $u = [BitConverter]::ToUInt32([BitConverter]::GetBytes([int]$state),0); if ($u -ne [uint32]::MaxValue) { [void]$pendingReasons.Add(('ExecuteState 0x{0:X8}' -f $u)) } } } catch {}
    if ($pendingReasons.Count) {
        & $finding ('Ausstehende Update-Vorgänge: ' + ($pendingReasons -join ', '))
        & $recommend 2 "Ausstehende Update-Vorgänge: PC normal neu starten und Windows die Vorgänge abschließen lassen (nicht ausschalten). Hängt der Start dabei oder erscheint eine Schleife 'Änderungen werden rückgängig gemacht': mit dem WinLiveStick 'Offline-Windows reparieren' (bietet das Zurücknehmen an)."
    } else { & $finding 'Keine ausstehenden Update-Vorgänge.' }

    # ---- CBS.log (Update-Installationen der letzten Zeit)
    $cbsLatest = $null; $newerRemoved = $null
    try {
        foreach ($line in @(Read-FileTail -Path (Join-Path $env:WINDIR 'Logs\CBS\CBS.log') -MaxBytes 6MB)) {
            if ($line -match '^(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}),.*Reporting package change completion for package: Package_for_RollupFix~[^~]*~[^~]*~~([\d.]+), current: Installed') { $cbsLatest = [pscustomobject]@{ Time = [datetime]::ParseExact($Matches[1],'yyyy-MM-dd HH:mm:ss',[Globalization.CultureInfo]::InvariantCulture); Version = $Matches[2] } }
        }
    } catch {}

    # ---- Installierte kumulative Updates
    $newest = $null
    try {
        $packages = @(Get-RollupPackages)
        if ($packages.Count) { $newest = $packages[0]; & $finding ("Kumulatives Update installiert: {0} (seit {1:dd.MM.yyyy HH:mm})" -f $newest.Version, $newest.InstallTime) }
        if ($cbsLatest -and $newest) {
            $toVersion = { param($s) try { [version](($s -split '\.')[0..1] -join '.') } catch { [version]'0.0' } }
            if ((& $toVersion $cbsLatest.Version) -gt (& $toVersion $newest.Version)) { $newerRemoved = $cbsLatest; & $finding ("Das zuletzt installierte Update {0} ({1:dd.MM.yyyy}) ist nicht mehr installiert – vermutlich bereits durch die Windows-Startreparatur oder manuell entfernt." -f $cbsLatest.Version, $cbsLatest.Time) }
        }
    } catch { Write-TaskLog ("Update-Liste nicht lesbar: {0}" -f $_.Exception.Message) }

    # ---- Absturzabbilder
    $dumpFiles = @()
    $miniDir = Join-Path $env:WINDIR 'Minidump'
    if (Test-Path -LiteralPath $miniDir) { $dumpFiles += @(Get-ChildItem -LiteralPath $miniDir -Filter '*.dmp' -File -Force -ErrorAction SilentlyContinue) }
    $fullDump = Join-Path $env:WINDIR 'MEMORY.DMP'; if (Test-Path -LiteralPath $fullDump -PathType Leaf) { $dumpFiles += Get-Item -LiteralPath $fullDump -Force }
    $recentCodes = New-Object 'System.Collections.Generic.List[string]'
    foreach ($dump in ($dumpFiles | Sort-Object LastWriteTime -Descending | Select-Object -First 8)) {
        $code = $null
        try {
            $stream = [IO.FileStream]::new($dump.FullName,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]'ReadWrite,Delete')
            try { $header = New-Object byte[] 0x60; [void]$stream.Read($header,0,$header.Length) } finally { $stream.Dispose() }
            $signature = [Text.Encoding]::ASCII.GetString($header,0,8)
            if ($signature -eq 'PAGEDU64') { $code = [BitConverter]::ToUInt32($header,0x38) } elseif ($signature -eq 'PAGEDUMP') { $code = [BitConverter]::ToUInt32($header,0x20) }
        } catch {}
        $codeText = if ($null -ne $code) { ('0x{0:X8} {1}' -f $code, (Get-BugcheckName $code)).Trim() } else { 'Code nicht lesbar' }
        & $finding ("Bluescreen {0:dd.MM.yyyy HH:mm} ({1}): {2}" -f $dump.LastWriteTime, $dump.Name, $codeText)
        if ($null -ne $code -and $dump.LastWriteTime -ge (Get-Date).AddDays(-30)) { [void]$recentCodes.Add(('{0:X}' -f $code)) }
    }
    if (-not $dumpFiles.Count) { & $finding 'Keine Absturzabbilder (Bluescreens) vorhanden.' }
    $codes = @($recentCodes | Select-Object -Unique)
    if (@($codes | Where-Object { $_ -in '7B','ED' }).Count) { & $recommend 2 'Bluescreen INACCESSIBLE_BOOT_DEVICE/UNMOUNTABLE_BOOT_VOLUME: im BIOS den SATA-/NVMe-Modus (AHCI/RAID/Intel VMD) prüfen und den Datenträger testen (Systemdiagnose, CrystalDiskInfo).' }
    if (@($codes | Where-Object { $_ -in '124','1A','7A','154','24','101' }).Count) { & $recommend 2 'Bluescreens deuten auf Hardware (RAM, Datenträger, CPU): Daten sichern, Speicher- und Datenträgertest, HWMonitor/HeavyLoad zur Kontrolle.' }
    if (@($codes | Where-Object { $_ -in 'EF','F4','C000021A','6B' }).Count) { & $recommend 3 "Bluescreen durch abgestürzten Systemprozess: 'Windows reparieren' (DISM/SFC) ausführen." }
    if (@($codes | Where-Object { $_ -in 'A','1E','3B','50','7E','9F','C2','C4','D1','116','119','133','139','1000007E','1000008E' }).Count) { & $recommend 3 'Bluescreens deuten auf einen Treiber (Grafik, Virenschutz, WLAN, Speicher): zuletzt installierte Treiber/Software prüfen, im abgesicherten Modus entfernen bzw. aktualisieren.' }

    # ---- Ereignisprotokoll (14 Tage)
    $diskErrors = 0; $diskErrorsInternal = @(); $diskErrorsUnknown = 0; $diskRetries = 0; $unexpected = 0
    try {
        # Nur Warnungen/Fehler (Level 1-3): Ntfs 98 ist z. B. meist nur die Info 'Volume fehlerfrei'.
        $events = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; Id = 41,6008,1001,7,11,51,153,129,55,98,7000,7001,7023,7026,7031,7034; Level = 1,2,3; StartTime = (Get-Date).AddDays(-14) } -MaxEvents 500 -ErrorAction Stop)
        # Datenträgerereignisse (7/11/51/55/129/153) erst nach Zuordnung intern/extern weiter unten ausgeben.
        foreach ($group in ($events | Where-Object { $_.Id -notin 7,11,51,55,129,153 } | Group-Object Id, ProviderName)) {
            $last = ($group.Group | Sort-Object TimeCreated -Descending | Select-Object -First 1).TimeCreated
            & $finding ("Ereignis {0} ({1}): {2}x, zuletzt {3:dd.MM.yyyy HH:mm}" -f $group.Group[0].Id, $group.Group[0].ProviderName, $group.Count, $last)
        }
        # Echte Defekte (fehlerhafte Blöcke, Controllerfehler, Auslagerungsfehler, beschädigtes Dateisystem) getrennt von Wiederholungen/Resets (153/129, oft USB).
        # Jeder Fehler wird dem Datenträger zugeordnet: Nur Fehler des Systemlaufwerks führen zu einer dringenden Empfehlung,
        # Fehler anderer Platten (z. B. zur Prüfung/Sicherung angeschlossene Kundenplatten) erscheinen nur als Befund.
        $diskErrorEvents = @($events | Where-Object { ($_.Id -in 7,11,51 -and $_.ProviderName -match '(?i)^(disk|stor|nvme|iaStor|stornvme|storahci)') -or ($_.Id -eq 55 -and $_.ProviderName -match '(?i)ntfs') })
        # NTFS-Selbstreparatur: Meldet Windows dasselbe Volume danach als fehlerfrei (Ntfs 98, Info), gilt der Fehler als erledigt.
        try {
            $healthy = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Ntfs'; Id = 98; StartTime = (Get-Date).AddDays(-14) } -MaxEvents 2000 -ErrorAction Stop)
            $resolved = @($diskErrorEvents | Where-Object { $error55 = $_; $_.Id -eq 55 -and ($device = [regex]::Match(((@($_.Properties) | ForEach-Object { [string]$_.Value }) -join ' '), '\\Device\\HarddiskVolume\d+(?!\d)').Value) -and @($healthy | Where-Object { $_.TimeCreated -gt $error55.TimeCreated -and (Test-NtfsHealthyEvent -Event $_ -Device $device) }).Count })
            if ($resolved.Count) {
                & $finding ("{0} NTFS-Fehler wurden danach von Windows selbst repariert (Volume als fehlerfrei gemeldet) und werden nicht gewertet." -f $resolved.Count)
                $diskErrorEvents = @($diskErrorEvents | Where-Object { $resolved -notcontains $_ })
            }
        } catch {}
        $diskRetryEvents = @($events | Where-Object { $_.Id -in 153,129 -and $_.ProviderName -match '(?i)disk|stor|nvme|iaStor|uasp' })
        # Kernel-Power 41 und EventLog 6008 beschreiben meist denselben Vorfall (nur einmal zählen); Abschaltungen im Energiesparen
        # zählen nicht (1x 41 beim Aufwachen + 2x 6008 = fälschlich '3 unerwartete Abschaltungen').
        $all41 = @($events | Where-Object { $_.Id -eq 41 })
        $sleep41 = @($all41 | Where-Object { $x = $null; try { $x = [xml]$_.ToXml() } catch {}; $x -and @($x.Event.EventData.Data | Where-Object { $_.Name -eq 'SleepInProgress' -and [string]$_.'#text' -notin '', '0' }).Count })
        $lone6008 = @($events | Where-Object { $e6008 = $_; $e6008.Id -eq 6008 -and -not @($all41 | Where-Object { [Math]::Abs(($_.TimeCreated - $e6008.TimeCreated).TotalMinutes) -le 10 }).Count })
        $unexpected = ($all41.Count - $sleep41.Count) + $lone6008.Count
        # Kunde hat im Wartungsprogramm "Selbst ausgeschaltet" bestätigt: Abschaltungen ohne Bluescreen davor nicht werten
        $manualUntil = Get-ManualOffUntil
        if ($manualUntil) {
            $manual = 0
            foreach ($e41 in $all41) {
                if ($sleep41 -contains $e41 -or $e41.TimeCreated -gt $manualUntil) { continue }
                $x = $null; try { $x = [xml]$e41.ToXml() } catch {}
                if ($x -and @($x.Event.EventData.Data | Where-Object { $_.Name -eq 'BugcheckCode' -and [string]$_.'#text' -notin '', '0' }).Count) { continue }
                $manual++
            }
            $manual += @($lone6008 | Where-Object { $_.TimeCreated -le $manualUntil }).Count
            if ($manual) { $unexpected -= $manual; & $finding ("Vom Kunden als 'Selbst ausgeschaltet' bestätigt (Wartungsprogramm, {0}): {1} Abschaltung(en) ohne Bluescreen davor werden nicht gewertet." -f $manualUntil.ToString('dd.MM.yyyy HH:mm'), $manual) }
        }
        foreach ($item in @($diskErrorEvents + $diskRetryEvents)) { $item | Add-Member -NotePropertyName Target -NotePropertyValue (Get-EventDiskTarget $item) -Force }
        # Externe bzw. heute nicht mehr angeschlossene Datenträger (USB-Sticks/-Platten, Service-Stick, geprüfte Kundenplatten) gehören nicht zum Gerät -> nicht werten.
        $externalEvents = @(@($diskErrorEvents + $diskRetryEvents) | Where-Object { $_.Target.Kind -in 'Extern','Entfernt' })
        if ($externalEvents.Count) {
            Write-TaskLog ("{0} Datenträger-Ereignisse externer bzw. nicht mehr angeschlossener Laufwerke (USB-Stick/-Platte) werden nicht gewertet." -f $externalEvents.Count)
            $diskErrorEvents = @($diskErrorEvents | Where-Object { $_.Target.Kind -notin 'Extern','Entfernt' })
            $diskRetryEvents = @($diskRetryEvents | Where-Object { $_.Target.Kind -notin 'Extern','Entfernt' })
        }
        foreach ($group in (@($diskErrorEvents | ForEach-Object { $_ | Add-Member -NotePropertyName Kind -NotePropertyValue $_.Target.Kind -Force -PassThru | Add-Member -NotePropertyName Where -NotePropertyValue $_.Target.Label -Force -PassThru }) | Group-Object Kind, Where)) {
            & $finding ("Datenträger-/Dateisystemfehler: {0}x auf {1}, zuletzt {2:dd.MM.yyyy HH:mm}" -f $group.Count, $group.Group[0].Where, ($group.Group | Sort-Object TimeCreated -Descending | Select-Object -First 1).TimeCreated)
        }
        foreach ($group in (@($diskRetryEvents | ForEach-Object { $_ | Add-Member -NotePropertyName Where -NotePropertyValue $_.Target.Label -Force -PassThru }) | Group-Object Where)) {
            & $finding ("Wiederholungen/Resets (153/129): {0}x auf {1}" -f $group.Count, $group.Name)
        }
        $diskErrors = @($diskErrorEvents | Where-Object { $_.Target.Kind -eq 'System' }).Count
        $diskErrorsInternal = @($diskErrorEvents | Where-Object { $_.Target.Kind -eq 'Intern' })
        $diskErrorsUnknown = @($diskErrorEvents | Where-Object { $_.Target.Kind -eq 'Unbekannt' }).Count
        $diskRetries = @($diskRetryEvents | Where-Object { $_.Target.Kind -in 'System','Intern' }).Count
    } catch { if ($_.FullyQualifiedErrorId -notlike 'NoMatchingEventsFound*') { Write-TaskLog ("Ereignisprotokoll nicht lesbar: {0}" -f $_.Exception.Message) } else { & $finding 'Ereignisprotokoll: keine auffälligen Ereignisse in 14 Tagen.' } }
    if ($diskErrors) { & $recommend 2 ("{0} Datenträger-/Dateisystemfehler auf dem Systemlaufwerk {1}: Daten sichern, SMART prüfen (Systemdiagnose), CHKDSK." -f $diskErrors, $env:SystemDrive) }
    if ($diskErrorsInternal.Count) { & $recommend 3 ("{0} Datenträger-/Dateisystemfehler auf {1}: SMART prüfen (Systemdiagnose), Daten sichern, CHKDSK für dieses Laufwerk." -f $diskErrorsInternal.Count, (($diskErrorsInternal | ForEach-Object { $_.Target.Label } | Select-Object -Unique) -join '; ')) }
    if ($diskErrorsUnknown) { & $recommend 4 ("{0} Datenträger-/Dateisystemfehler ohne erkennbares Laufwerk: SMART des Systemlaufwerks prüfen (Systemdiagnose)." -f $diskErrorsUnknown) }
    if ($diskRetries -ge 10) { & $recommend 5 ("{0} Wiederholungen/Resets interner Datenträger (Ereignis 153/129): Kabel/Anschluss und SMART prüfen." -f $diskRetries) }
    if ($unexpected -ge 3) { & $recommend 4 ("{0} unerwartete Abschaltungen/Neustarts in 14 Tagen: Netzteil/Akku, Temperatur (HWMonitor) und Absturzabbilder (Minidump) prüfen." -f $unexpected) }

    # ---- Geräte mit Fehler
    try {
        $problemDevices = @(Get-PnpDevice -PresentOnly -ErrorAction Stop | Where-Object { [string]$_.Status -eq 'Error' })
        foreach ($device in ($problemDevices | Select-Object -First 15)) { & $finding ("Gerät mit Fehler: {0} ({1})" -f $device.FriendlyName, $device.Class) }
        if ($problemDevices.Count -and (Test-SafeMode)) { & $finding ("Die {0} Geräte mit Fehler sind im abgesicherten Modus normal (deren Treiber werden dort nicht geladen) – erst im Normalstart bewerten." -f $problemDevices.Count) }
        elseif ($problemDevices.Count) { & $recommend 4 ("{0} Gerät(e) mit Fehler im Geräte-Manager: Treiber neu installieren bzw. aktualisieren." -f $problemDevices.Count) }
    } catch {}

    # ---- Startprotokoll
    $bootLog = Join-Path $env:WINDIR 'ntbtlog.txt'
    if (Test-Path -LiteralPath $bootLog -PathType Leaf) {
        $sessions = 0; $lastLoaded = ''; $lastStart = ''
        # Je Start: Kopfzeile 'Microsoft (R) Windows...', darauf folgend die Datumszeile (Monat Tag Jahr), dann BOOTLOG_LOADED/NOT_LOADED bzw. deutsche Texte.
        $expectDate = $false; $loadedCount = 0; $bootSummary = New-Object 'System.Collections.Generic.List[string]'
        foreach ($line in @(Read-FileTail -Path $bootLog -MaxBytes 3MB -Encoding ([Text.Encoding]::Unicode))) {
            $line = ([string]$line).Trim([char]0xFEFF).Trim()
            if ($line -match '^Microsoft \(R\) Windows') { if ($sessions) { $bootSummary.Add(('{0}: {1} Treiber, zuletzt {2}' -f $lastStart, $loadedCount, $lastLoaded)) }; $sessions++; $lastStart = ''; $lastLoaded = ''; $loadedCount = 0; $expectDate = $true; continue }
            if ($expectDate -and $line) { $lastStart = $line; $expectDate = $false; continue }
            if ($line -match '(?i)^(BOOTLOG_LOADED|Treiber wurde geladen|Loaded driver)\s+(.+)$') { $lastLoaded = ($Matches[2] -split '\\')[-1]; $loadedCount++ }
        }
        if ($sessions) { $bootSummary.Add(('{0}: {1} Treiber, zuletzt {2}' -f $lastStart, $loadedCount, $lastLoaded)) }
        & $finding ("Startprotokoll ntbtlog.txt: {0} Start(s); letzter {1} (Monat Tag Jahr), zuletzt geladener Treiber: {2}" -f $sessions, $lastStart, $lastLoaded)
        foreach ($entry in ($bootSummary | Select-Object -Last 5)) { Write-TaskLog "  Start $entry" }
    }

    # ---- Computerschutz und Wiederherstellungspunkte
    try {
        $protection = Get-SystemProtectionState
        $points = @(Get-ComputerRestorePoint -ErrorAction SilentlyContinue)
        & $finding ("Computerschutz {0}: {1}; Wiederherstellungspunkte: {2}{3}" -f $protection.Drive, $(if ($protection.Enabled) { 'aktiv' } elseif ($protection.BlockedByPolicy) { 'per Richtlinie gesperrt' } else { 'aus' }), $points.Count, $(if ($points.Count) { ', neuester ' + ([Management.ManagementDateTimeConverter]::ToDateTime(($points | Sort-Object SequenceNumber | Select-Object -Last 1).CreationTime)).ToString('dd.MM.yyyy HH:mm') } else { '' }))
        if (-not $protection.Enabled -and -not $protection.BlockedByPolicy) { & $recommend 5 "Computerschutz ist aus: bei der nächsten Reparatur aktivieren lassen ('Windows reparieren' bietet das an)." }
        if ($points.Count -and (($srtTime -and -not $srtStale) -or $codes.Count -or $pendingReasons.Count)) { & $recommend 6 'Alternative: Systemwiederherstellung (rstrui.exe) auf einen Punkt vor Beginn des Problems.' }
    } catch {}

    # ---- Kumulatives Update als Ursache?
    if ($newest) {
        $recentUpdate = $newest.InstallTime -ge (Get-Date).AddDays(-10)
        $problemAfterUpdate = ($codes.Count -gt 0) -or ($unexpected -gt 0) -or ($null -ne $srtTime -and $srtTime -ge $newest.InstallTime)
        # Wurde ein neueres Update schon entfernt, ist das jetzige nur "wieder aktiv geworden" (Windows setzt dabei das Installationsdatum neu).
        # Ebenso, wenn es erst NACH dem letzten erfolgreichen Start "installiert" wurde – auf einem nicht startenden PC kann das nur eine Entfernung gewesen sein.
        # Nicht bei überholtem Startreparatur-Protokoll: Dann ist ein Update nach dem 'letzten erfolgreichen Start' einfach neu installiert
        # (neues LCU 10248 galt als 'nur wieder aktiv geworden').
        $reactivated = ($null -ne $newerRemoved) -or (-not $srtStale -and $null -ne $lastGoodBoot -and $newest.InstallTime -gt $lastGoodBoot)
        if ($reactivated) {
            & $finding ("Update {0} ist vermutlich nur wieder aktiv geworden, weil ein neueres entfernt wurde (Datum {1:dd.MM.yyyy HH:mm} = Zeitpunkt der Entfernung) – es ist nicht die Ursache." -f $newest.Version, $newest.InstallTime)
            & $recommend 3 "Kein weiteres Update entfernen: Das fehlerhafte Update ist bereits entfernt. Stattdessen normal neu starten; startet Windows, 'Windows reparieren' ausführen (DISM/SFC)."
        } elseif (-not (Test-SafeMode) -and ($faultyLcu -or ($recentUpdate -and $problemAfterUpdate))) {
            & $finding ("Windows läuft gerade normal – das Update {0} nicht entfernen (es ist offenbar nicht die Ursache bzw. ein Problem tritt nur gelegentlich auf). Bei Bluescreens die Absturzanalyse oben beachten." -f $newest.Version)
        } elseif ($faultyLcu -or ($recentUpdate -and $problemAfterUpdate)) {
            & $recommend 3 ("Das kumulative Update {0} (installiert {1:dd.MM.yyyy}) kommt als Ursache in Frage: 'Kumulatives Update entfernen', danach 'Windows Update pausieren', damit es nicht sofort zurückkommt." -f $newest.Version, $newest.InstallTime)
        }
    }
    Invoke-ProfileCheck -Recommend $recommend
    Invoke-KnownProblemDriverCheck -Recommend $recommend
    Invoke-IntelCpuCheck -Recommend $recommend
    if ((Test-SafeMode) -and -not @($recommendations | Where-Object { $_.Priority -le 3 }).Count) { & $recommend 3 "Im abgesicherten Modus keine eindeutige Ursache: 'Windows reparieren' (SFC) ausführen; Treiber/Virenschutz als Ursache prüfen; danach normal starten." }

    # ---- Ergebnis
    Complete-Recommendations -List $recommendations -NoneText 'Keine Auffälligkeiten gefunden, die auf ein Startproblem hindeuten.'
}

# ---------------------------------------------------------------------------
# Benutzerprofile, letzte Änderungen, Programmstart aufzeichnen (Kit 2.15, wie Python-Kit V2.2) – alles nur lesend
# ---------------------------------------------------------------------------
function Get-ProfileProblems {
    # Nur echte Benutzerkonten (S-1-5-21-…). Temporäre Profile der Windows-Hilfskonten (UMFD, Font Driver Host, S-1-5-96-…) sind harmlos.
    # Profiles: Sid, Path, State, Name. Events: Time, Sid, Name.
    param($Profiles,$Events)
    $bySid = @{}; foreach ($p in @($Profiles)) { $bySid[[string]$p.Sid] = $p }
    $isTemp = {
        param($p)
        if (([int64]$p.State -band 0x800) -ne 0) { return $true }
        return ((([string]$p.Path).TrimEnd('\') -split '\\')[-1] -match '^TEMP(\..+)?$' -and [string]$p.Name -ne 'temp')
    }
    $damaged = @(); $temp = @()
    foreach ($p in @($Profiles)) {
        $sid = [string]$p.Sid
        if ($sid -match '^(S-1-5-21-[\d-]+)\.bak$') {
            $base = $Matches[1]; $live = $bySid[$base]      # heiler Eintrag daneben:.bak ist nur ein alter Rest
            if (-not $live -or (& $isTemp $live)) { $damaged += [pscustomobject]@{ Sid = $base; Name = $p.Name } }
        } elseif ($sid -match '^S-1-5-21-[\d-]+$' -and (& $isTemp $p)) { $temp += [pscustomobject]@{ Sid = $sid; Name = $p.Name } }
    }
    [pscustomobject]@{ Damaged = @($damaged); Temp = @($temp); Events = @($Events | Where-Object { [string]$_.Sid -match '^S-1-5-21-[\d-]+$' }) }
}

function Invoke-ProfileCheck {
    param([Parameter(Mandatory=$true)][scriptblock]$Recommend)
    try {
        $nameOf = { param($s) try { ((New-Object Security.Principal.SecurityIdentifier(($s -replace '\.bak$',''))).Translate([Security.Principal.NTAccount]).Value -split '\\')[-1] } catch { '' } }
        $profiles = @(Get-ChildItem -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList' -ErrorAction Stop | ForEach-Object {
            $q = Get-ItemProperty -LiteralPath $_.PSPath -ErrorAction SilentlyContinue
            [pscustomobject]@{ Sid = $_.PSChildName; Path = [string]$q.ProfileImagePath; State = [int64]$(if ($null -ne $q.State) { $q.State } else { 0 }); Name = [string](& $nameOf $_.PSChildName) }
        })
        $events = @()
        try {
            $events = @(Get-WinEvent -FilterHashtable @{ LogName = 'Application'; ProviderName = 'Microsoft-Windows-User Profiles Service'; Id = 1500,1502,1508,1511,1515; StartTime = (Get-Date).AddDays(-30) } -MaxEvents 300 -ErrorAction Stop |
                ForEach-Object { [pscustomobject]@{ Time = $_.TimeCreated; Sid = [string]$_.UserId; Name = [string](& $nameOf ([string]$_.UserId)) } })
        } catch {}
        $r = Get-ProfileProblems -Profiles $profiles -Events $events
        $users = @($profiles | Where-Object { $_.Sid -match '^S-1-5-21-[\d-]+$' }); $bad = @($r.Damaged) + @($r.Temp)
        $names = { param($items) (@($items | ForEach-Object { if ($_.Name) { $_.Name } else { 'unbekanntes Konto' } }) | Select-Object -Unique) -join ', ' }
        Write-TaskLog ("Benutzerprofile: {0} Benutzerkonto/-konten geprüft, {1}" -f $users.Count, $(if ($bad.Count) { 'beschädigt: ' + (& $names $bad) } else { 'keine beschädigten Profile' }))
        if ($bad.Count) {
            $current = ''; try { $current = [string](Get-TaskUser).Sid } catch {}
            & $Recommend $(if (@($bad | Where-Object { $_.Sid -eq $current }).Count) { 1 } else { 2 }) ("Benutzerprofil beschädigt (Konto {0}): Windows meldet mit einem temporären Profil an, neue Dateien gehen beim Abmelden verloren. Daten sichern, dann das Profil reparieren." -f (& $names $bad))
        } elseif ($r.Events.Count) {
            $last = ($r.Events | Sort-Object Time | Select-Object -Last 1).Time
            & $Recommend 4 ("Benutzerprofil ließ sich zeitweise nicht laden (Konto {0}, {1} Meldung(en) in 30 Tagen, zuletzt {2:dd.MM.yyyy HH:mm}); jetzt ist es in Ordnung. Datenträger und Virenschutz prüfen." -f (& $names $r.Events), $r.Events.Count, $last)
        }
    } catch { Write-TaskLog "Benutzerprofile nicht prüfbar: $($_.Exception.Message)" }
}

function ConvertTo-InstallDate {
    # InstallDate JJJJMMTT; manche Programme schreiben Unsinn (z. B. 20263508)
    param([string]$Value)
    $d = [datetime]::MinValue
    if ([datetime]::TryParseExact($Value.Trim(),'yyyyMMdd',[Globalization.CultureInfo]::InvariantCulture,'None',[ref]$d)) { return $d }
    return $null
}

function Invoke-RecentChanges {
    $days = 7; $since = (Get-Date).AddDays(-$days)
    Write-TaskLog "Änderungen der letzten $days Tage (nur lesend, es wird nichts geändert)."
    $list = New-Object 'System.Collections.Generic.List[object]'
    $add = { param($Time,[string]$Text,[bool]$Timed = $true) [void]$list.Add([pscustomobject]@{ Time = $Time; Text = ($Text -replace '\s+',' ').Trim(); Timed = $Timed }) }
    $user = $null; try { $user = Get-TaskUser } catch {}
    $un = 'SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
    $paths = @("HKLM:\$un",('HKLM:\' + $un.Replace('SOFTWARE\','SOFTWARE\WOW6432Node\'))); if ($user -and $user.Sid) { $paths += "Registry::HKEY_USERS\$($user.Sid)\$un" }
    foreach ($p in @(Get-ItemProperty -Path $paths -ErrorAction SilentlyContinue)) {
        if (-not $p.DisplayName -or $p.SystemComponent) { continue }
        $d = ConvertTo-InstallDate ([string]$p.InstallDate)
        if ($d -and $d -ge $since.Date -and $d -le (Get-Date)) { & $add $d ("Programm: {0} {1}" -f $p.DisplayName,$p.DisplayVersion) $false }
    }
    $read = { param($Log,$Provider,$Ids) try { @(Get-WinEvent -FilterHashtable @{ LogName = $Log; ProviderName = $Provider; Id = $Ids; StartTime = $since } -MaxEvents 300 -ErrorAction Stop) } catch { @() } }
    foreach ($e in @(& $read 'Application' 'MsiInstaller' @(1033,1034,1036))) {
        $v = @($e.Properties | ForEach-Object { [string]$_.Value })
        if ($e.Id -eq 1033 -and $v.Count -gt 3 -and $v[3] -notin '','0','3010') { & $add $e.TimeCreated ("Programm: Installation fehlgeschlagen: {0} (Fehler {1})" -f $v[0],$v[3]) }
        else { & $add $e.TimeCreated ("Programm: {0} {1} {2}" -f $v[0],$v[1],$(switch ($e.Id) { 1033 { 'installiert' } 1034 { 'entfernt' } default { 'Update installiert' } })) }
    }
    $counted = @{}
    foreach ($e in @(& $read 'System' 'Microsoft-Windows-WindowsUpdateClient' @(19,20))) {
        $v = @($e.Properties | ForEach-Object { [string]$_.Value })
        $title = if ($e.Id -eq 19) { $v[0] } else { $t = @($v | Where-Object { $_.Length -gt 12 -and $_ -notmatch '^(0x|\{|-?\d+$)' }); if ($t.Count) { $t[0] } else { $v[0] } }
        $group = if ($title -match 'KB2267602|KB4052623|Security Intelligence|Sicherheitsintelligenz|Definition') { 'Virendefinitionen' } elseif ($title -cmatch '^9[A-Z0-9]{11}-') { 'Store-Apps' } else { '' }
        if ($group -and $e.Id -eq 19) { $k = "{0:yyyyMMdd}|{1}" -f $e.TimeCreated,$group; if (-not $counted.ContainsKey($k)) { $counted[$k] = @() }; $counted[$k] += $e.TimeCreated }
        else { & $add $e.TimeCreated ("Windows-Update: {0}{1}" -f $title,$(if ($e.Id -eq 20) { ' – fehlgeschlagen' })) }
    }
    foreach ($k in $counted.Keys) { & $add ($counted[$k] | Sort-Object | Select-Object -Last 1) ("Windows-Update: {0}: {1}x aktualisiert" -f ($k -split '\|')[1],$counted[$k].Count) }
    foreach ($e in @(& $read 'System' 'Service Control Manager' @(7045))) {
        $path = [string]$e.Properties[1].Value; if ($path -match '(?i)^\s*"?(.+?\.(?:exe|sys|dll))\b') { $path = $Matches[1] }
        & $add $e.TimeCreated ("Dienst/Treiber neu: {0} ({1})" -f $e.Properties[0].Value,$path)
    }
    foreach ($e in @(& $read 'System' 'Microsoft-Windows-Kernel-General' @(12))) { & $add $e.TimeCreated 'Start: Windows gestartet' }
    foreach ($e in @(& $read 'System' 'Microsoft-Windows-Kernel-Power' @(41))) { & $add $e.TimeCreated 'Start: Vorher nicht ordnungsgemäß heruntergefahren (Absturz, Stromausfall oder Netzschalter)' }
    foreach ($e in @(& $read 'System' 'User32' @(1074))) { & $add $e.TimeCreated ("Neustart/Herunterfahren ausgelöst durch {0}" -f (([string]$e.Properties[0].Value -replace '\s*\(.*$','') -split '\\')[-1]) }

    $setup = @(Get-SetupApiDriverEvents -Path (Join-Path $env:WINDIR 'INF\setupapi.dev.log') -Days $days)
    $routine = @($setup | Group-Object Label | Where-Object { @($_.Group | ForEach-Object { $_.Time.Date } | Select-Object -Unique).Count -ge 3 } | ForEach-Object { $_.Name })
    foreach ($d in $setup) { if (-not $d.Arrival -and $routine -notcontains $d.Label) { & $add $d.Time ("Treiber: {0}{1}" -f $d.Label,$(if ($d.Status -ne 'OK') { " – fehlgeschlagen $($d.Code) $($d.CodeText)" })) } }
    if ($user -and $user.ProfilePath) {
        foreach ($line in @(Get-Content -LiteralPath (Join-Path $user.ProfilePath 'AppData\Local\Wartungsprogramm\log.txt') -Encoding UTF8 -ErrorAction SilentlyContinue)) {
            if ($line -match '^\W*(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d)\s+((?:Update gestartet|Update beendet|Aufgeräumt|Aktion).*)$') {
                $text = $Matches[2]; $t = [datetime]::ParseExact($Matches[1],'yyyy-MM-dd HH:mm:ss',[Globalization.CultureInfo]::InvariantCulture)
                if ($t -ge $since) { & $add $t "Systemwartung: $text" }
            }
        }
    }
    foreach ($line in @(Get-Content -LiteralPath (Join-Path $env:ProgramData 'Wartungsprogramm\auto-updates.txt') -Encoding UTF8 -ErrorAction SilentlyContinue)) {
        $v = $line -split '\|'; $t = [datetime]::MinValue
        if ($v.Count -ge 7 -and [datetime]::TryParseExact($v[0].Trim(),'yyyy-MM-dd HH:mm',[Globalization.CultureInfo]::InvariantCulture,'None',[ref]$t) -and $t -ge $since) { & $add $t ("Systemwartung: {0} {1} -> {2}: {3}" -f $v[2],$v[3],$v[4],$v[6]) }
    }

    if (-not $list.Count) { Write-TaskLog 'Keine Änderungen gefunden.'; return }
    $culture = [Globalization.CultureInfo]::GetCultureInfo('de-DE'); $total = 0
    $byDay = @($list | Group-Object { $_.Time.ToString('yyyyMMdd') } | Sort-Object Name -Descending)
    foreach ($day in $byDay) {
        Write-TaskLog ("---- {0} ----" -f $day.Group[0].Time.ToString('dddd, dd.MM.yyyy',$culture))
        $lines = @($day.Group | Sort-Object @{e={-not $_.Timed}},Time,Text | ForEach-Object { '{0}  {1}' -f $(if ($_.Timed) { $_.Time.ToString('HH:mm') } else { '  –  ' }),$_.Text } | Select-Object -Unique)
        $total += $lines.Count
        foreach ($l in @($lines | Select-Object -First 60)) { Write-TaskLog $l }
        if ($lines.Count -gt 60) { Write-TaskLog ("… und {0} weitere" -f ($lines.Count - 60)) }
    }
    Write-TaskLog ("BEFUND: Änderungen der letzten {0} Tage: {1} Einträge an {2} Tag(en), Liste im Protokoll." -f $days,$total,$byDay.Count)
    if ($routine.Count) { Write-TaskLog ('Nicht aufgeführt, weil Windows sie fast täglich neu einrichtet: ' + (@($routine | Select-Object -First 8) -join ', ')) }
    Write-TaskLog 'Programme ohne eigenes Installationsdatum fehlen in dieser Liste; Einträge mit „–“ haben nur ein Datum.'
}

$script:LaunchNoise = @('conhost','wmiprvse','dllhost','backgroundtaskhost','searchprotocolhost','searchfilterhost','runtimebroker','svchost','taskhostw','smartscreen','consent','audiodg',
    'werfault','wermgr','sppsvc','trustedinstaller','tiworker','mobsync','compattelrunner','msmpeng','mpcmdrun','ctfmon','applicationframehost','useroobebroker','sihost','rundll32','ngen',
    'ngentask','mscorsvw','microsoftedgeupdate','googleupdate','updater','systemsettingsbroker','shellexperiencehost','wmiadap')
$script:LaunchExitTexts = @{ 'C0000135' = 'eine benötigte Programmdatei (DLL) fehlt'; 'C0000142' = 'eine Programmdatei (DLL) ließ sich nicht laden'; 'C000007B' = 'falsche oder beschädigte Laufzeitdateien (32/64 Bit)'
    'C0000005' = 'Speicherzugriffsfehler'; 'C0000409' = 'vom Programm selbst abgebrochen (Schutzprüfung)'; 'C0000374' = 'beschädigter Programmspeicher'; 'C000001D' = 'Prozessor kennt einen Befehl nicht'
    'E0434352' = 'Fehler in einer .NET-Anwendung'; 'C0000022' = 'Zugriff verweigert' }

function Get-LaunchFindings {
    # Auswertung ohne Systemzugriff. Procs: Name, Path, Start, Window, MaxHung, End, Exit. Disks: Name, Active, Busy, Rate. Top: Name, MB. Crashes: App, Module, Code.
    param($Procs,$Disks,$Top,$Crashes)
    $findings = @(); $recs = @()
    $rec = { param($Priority,$Text) [pscustomobject]@{ Priority = $Priority; Text = $Text } }
    $Procs = @($Procs | Where-Object { $_ -and $script:LaunchNoise -notcontains ([string]$_.Name).ToLower() } | Sort-Object Start)
    $names = { param($items) (@($items | ForEach-Object { $_.Name } | Select-Object -Unique) | Select-Object -First 4) -join ', ' }
    foreach ($p in @($Procs | Select-Object -First 25)) {
        $parts = @(('gestartet nach {0:N0} s' -f $p.Start),$(if ($null -ne $p.Window) { 'Fenster nach {0:N0} s' -f $p.Window } else { 'kein Fenster' }))
        if ($p.MaxHung -ge 3) { $parts += 'Fenster reagierte zeitweise nicht' }
        if ($null -ne $p.End) {
            $t = 'beendet nach {0:N0} s' -f [Math]::Max(0,$p.End - $p.Start)
            if ($p.Exit -and $p.Exit -ne '00000000') { $t += ", Rückgabewert 0x$($p.Exit)"; if ($script:LaunchExitTexts[$p.Exit]) { $t += " ($($script:LaunchExitTexts[$p.Exit]))" } }
            $parts += $t
        } else { $parts += 'läuft noch' }
        $findings += ('{0}: {1}{2}' -f $p.Name,($parts -join ', '),$(if ($p.Path) { " [$($p.Path)]" }))
    }
    foreach ($c in @($Crashes | Where-Object { $_ })) {
        $findings += "Absturz laut Windows: $($c.App), fehlerhaftes Modul $($c.Module), Code 0x$($c.Code)"
        $recs += & $rec 2 "Programmstart: $($c.App) ist abgestürzt (Modul $($c.Module)). Modul zuordnen: gehört es zum Programm, dieses neu installieren; gehört es zu Grafiktreiber, Overlay oder einem anderen Programm, dieses aktualisieren bzw. testweise beenden."
    }
    $crashed = $recs.Count -gt 0
    $badExit = @($Procs | Where-Object { $_.Exit -and $script:LaunchExitTexts[$_.Exit] })
    if (-not $Procs.Count) {
        $findings += 'In der Messzeit wurde kein neues Programm gestartet.'
        $recs += & $rec 4 'Programmstart: Windows hat kein neues Programm gestartet. Entweder lief es schon im Hintergrund (Task-Manager prüfen, beenden, Aufzeichnung wiederholen) oder der Aufruf kam nicht an (Verknüpfung, Virenschutz, Starter prüfen).'
    } elseif ($badExit.Count -and -not $crashed) {
        $recs += & $rec 2 "Programmstart: $($badExit[0].Name) bricht ab, $($script:LaunchExitTexts[$badExit[0].Exit]) (0x$($badExit[0].Exit)). Laufzeitpakete (Visual C++, .NET, DirectX) und das Programm reparieren bzw. neu installieren."
    } elseif (-not $crashed -and -not @($Procs | Where-Object { $null -ne $_.Window }).Count) {
        $running = @($Procs | Where-Object { $null -eq $_.End })
        if ($running.Count) { $recs += & $rec 3 "Programmstart: $(& $names $running) läuft, öffnet aber kein Fenster. Overlays und Hilfsprogramme (Übertaktung, Fensterverwaltung, Aufnahme) beenden, Virenschutz prüfen, dann erneut aufzeichnen." }
        else { $recs += & $rec 3 "Programmstart: $(& $names $Procs) beendet sich ohne Fenster und ohne Fehlermeldung. 'Was wurde zuletzt geändert?' ansehen, Programm reparieren, danach erneut aufzeichnen." }
    }
    $hung = @($Procs | Where-Object { $_.MaxHung -ge 3 })
    if ($hung.Count) { $recs += & $rec 3 "Programmstart: $(& $names $hung) öffnet ein Fenster, reagiert aber nicht." }
    $Top = @($Top | Where-Object { $_ })
    foreach ($d in @($Disks | Where-Object { $_ } | Sort-Object Active -Descending)) {
        if ($d.Active -ge 5) { $findings += ('Laufwerk {0}: im Mittel {1:N0}% ausgelastet, {2:N0}% der Zeit voll, {3:N1} MB/s' -f $d.Name,$d.Active,($d.Busy * 100),$d.Rate) }
        if ($d.Busy -ge 0.5) {
            $by = if ($Top.Count) { ", am meisten $($Top[0].Name)" } else { '' }
            if ($d.Rate -lt 20) { $recs += & $rec 3 ('Programmstart: Laufwerk {0} war {1:N0}% der Zeit voll ausgelastet, schaffte aber nur {2:N1} MB/s{3}. Bei einer Festplatte (HDD) normal, bei einer SSD auffällig: SMART prüfen (Systemdiagnose).' -f $d.Name,($d.Busy * 100),$d.Rate,$by) }
            else { $recs += & $rec 4 ('Programmstart: Laufwerk {0} war {1:N0}% der Zeit voll ausgelastet ({2:N0} MB/s{3}).' -f $d.Name,($d.Busy * 100),$d.Rate,$by) }
        }
    }
    if ($Top.Count) { $findings += 'Meiste Lese-/Schreibdaten (auch Netzwerk): ' + (@($Top | ForEach-Object { '{0} {1:N0} MB' -f $_.Name,$_.MB }) -join ', ') }
    [pscustomobject]@{ Findings = @($findings); Recs = @($recs) }
}

function Invoke-LaunchRecord {
    param([int]$Seconds = 60)
    Write-TaskLog 'Programmstart aufzeichnen (nur lesend, es wird nichts geändert). Vorbereitung …'
    $trace = $true
    try {
        Register-CimIndicationEvent -ClassName Win32_ProcessStartTrace -SourceIdentifier sskStart -ErrorAction Stop
        Register-CimIndicationEvent -ClassName Win32_ProcessStopTrace -SourceIdentifier sskStop -ErrorAction Stop
    } catch { $trace = $false }
    $null = @(Get-CimInstance Win32_PerfFormattedData_PerfDisk_PhysicalDisk -ErrorAction SilentlyContinue); $null = @(Get-CimInstance Win32_PerfFormattedData_PerfProc_Process -ErrorAction SilentlyContinue)
    $t0 = Get-Date; $procs = @{}; $disks = @{}; $io = @{}
    Write-TaskLog ("Aufzeichnung läuft $Seconds Sekunden – JETZT das Programm starten.{0}" -f $(if (-not $trace) { ' (Sehr kurz laufende Prozesse werden an diesem PC nicht erfasst.)' }))
    $get = { param($Name,$Id,$Start) $k = "$Id|$($Name.ToLower())"
        if (-not $procs.ContainsKey($k)) { $procs[$k] = [pscustomobject]@{ Name = $Name; Path = ''; Start = $Start; Window = $null; Hung = 0; MaxHung = 0; End = $null; Exit = ''; Last = $Start }
            if ($script:LaunchNoise -notcontains $Name.ToLower()) { Write-TaskLog ('  {0,4:N0} s  neu: {1}' -f $Start,$Name) } }
        $procs[$k] }
    try {
        while (((Get-Date) - $t0).TotalSeconds -lt $Seconds) {
            $now = Get-Date; $sec = ($now - $t0).TotalSeconds
            Write-TaskProgress -Percent ([Math]::Min(99,100 * $sec / $Seconds)) -Text ('JETZT das Programm starten. Noch {0:N0} Sekunden' -f ($Seconds - $sec))
            foreach ($d in @(Get-CimInstance Win32_PerfFormattedData_PerfDisk_PhysicalDisk -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne '_Total' })) {
                $n = (@([regex]::Matches([string]$d.Name,'[A-Z]:') | ForEach-Object { $_.Value }) -join ' '); if (-not $n) { $n = "Datenträger $($d.Name)" }
                if (-not $disks.ContainsKey($n)) { $disks[$n] = New-Object 'System.Collections.Generic.List[object]' }
                [void]$disks[$n].Add([pscustomobject]@{ A = [Math]::Max(0,100 - [int]$d.PercentIdleTime); R = ([double]$d.DiskReadBytesPersec + [double]$d.DiskWriteBytesPersec) / 1MB })
            }
            foreach ($p in @(Get-CimInstance Win32_PerfFormattedData_PerfProc_Process -ErrorAction SilentlyContinue | Where-Object { $_.Name -notin '_Total','Idle' -and $_.IDProcess -ne $PID -and $_.IODataBytesPersec -gt 0 } | Sort-Object IODataBytesPersec -Descending | Select-Object -First 6)) {
                $n = $p.Name -replace '#\d+$',''; $io[$n] = [double]$io[$n] + $p.IODataBytesPersec * 2 / 1MB
            }
            $stops = @()
            foreach ($id in 'sskStart','sskStop') { foreach ($e in @(Get-Event -SourceIdentifier $id -ErrorAction SilentlyContinue)) {
                $n = $e.SourceEventArgs.NewEvent; $name = [string]$n.ProcessName -replace '\.exe$',''; $s = ($e.TimeGenerated - $t0).TotalSeconds
                if ($n.ProcessID -ne $PID -and $s -ge 0) { if ($id -eq 'sskStart') { $null = & $get $name ([int]$n.ProcessID) $s } else { $stops += ,@("$([int]$n.ProcessID)|$($name.ToLower())",$s,('{0:X8}' -f [uint32]$n.ExitStatus)) } }
                Remove-Event -EventIdentifier $e.EventIdentifier -ErrorAction SilentlyContinue
            } }
            $alive = @{}
            foreach ($p in @(Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | Where-Object { $_.CreationDate -ge $t0 -and $_.ProcessId -ne $PID })) {
                $name = $p.Name -replace '\.exe$',''; $r = & $get $name ([int]$p.ProcessId) (($p.CreationDate - $t0).TotalSeconds); $alive["$([int]$p.ProcessId)|$($name.ToLower())"] = $true
                if (-not $r.Path) { $r.Path = [string]$p.ExecutablePath }; $r.Last = $sec
                $g = Get-Process -Id $p.ProcessId -ErrorAction SilentlyContinue; $win = $g -and $g.MainWindowHandle -ne [IntPtr]::Zero
                if ($win -and $null -eq $r.Window) { $r.Window = $sec }
                if ($win -and -not $g.Responding) { $r.Hung++ } else { $r.Hung = 0 }; $r.MaxHung = [Math]::Max($r.MaxHung,$r.Hung)
            }
            foreach ($x in $stops) { if ($procs.ContainsKey($x[0])) { $procs[$x[0]].End = $x[1]; $procs[$x[0]].Exit = $x[2] } }
            foreach ($k in @($procs.Keys)) { if (-not $alive.ContainsKey($k) -and $null -eq $procs[$k].End -and $procs[$k].Last -lt $sec - 1) { $procs[$k].End = $sec } }
            $rest = 2000 - ((Get-Date) - $now).TotalMilliseconds; if ($rest -gt 0) { Start-Sleep -Milliseconds ([int]$rest) }
        }
    } finally {
        foreach ($id in 'sskStart','sskStop') { Unregister-Event -SourceIdentifier $id -ErrorAction SilentlyContinue; Get-Event -SourceIdentifier $id -ErrorAction SilentlyContinue | Remove-Event -ErrorAction SilentlyContinue }
    }
    $crashes = @(); try { $crashes = @(Get-WinEvent -FilterHashtable @{ LogName = 'Application'; ProviderName = 'Application Error'; Id = 1000; StartTime = $t0 } -MaxEvents 20 -ErrorAction Stop | ForEach-Object {
        [pscustomobject]@{ App = [string]$_.Properties[0].Value; Module = [string]$_.Properties[3].Value; Code = ([string]$_.Properties[6].Value -replace '^0x','') } }) } catch {}
    $diskRows = @($disks.Keys | ForEach-Object { $v = $disks[$_].ToArray(); [pscustomobject]@{ Name = $_; Active = ($v | ForEach-Object { [Math]::Min(100,$_.A) } | Measure-Object -Average).Average; Busy = @($v | Where-Object { $_.A -ge 90 }).Count / $v.Count; Rate = ($v | Measure-Object R -Average).Average } })
    $top = @($io.GetEnumerator() | Where-Object { $_.Value -ge 5 } | Sort-Object Value -Descending | Select-Object -First 5 | ForEach-Object { [pscustomobject]@{ Name = $_.Key; MB = $_.Value } })
    $r = Get-LaunchFindings -Procs @($procs.Values) -Disks $diskRows -Top $top -Crashes $crashes
    foreach ($f in $r.Findings) { Write-TaskLog "BEFUND: $f" }
    Complete-Recommendations -List $r.Recs -NoneText 'Das Programm hat ein Fenster geöffnet, das Laufwerk war nicht überlastet.'
}

function Invoke-RemoveCumulativeUpdate {
    param([Parameter(Mandatory=$true)][string]$PackageName)
    Write-TaskLog "Kumulatives Update entfernen: $PackageName"
    New-SafetyRestorePoint -Description 'System-Service-Kit: vor Update-Entfernung' -EnableProtection:$EnableSystemProtection
    $package = $null
    try { $package = Get-WindowsPackage -Online -PackageName $PackageName -ErrorAction Stop } catch { throw "Paket nicht gefunden: $PackageName" }
    if ([string]$package.PackageState -ne 'Installed') { throw ("Paket ist nicht als installiert gemeldet (Status {0}); nichts entfernt." -f $package.PackageState) }
    Write-TaskLog ("Paket bestätigt: Status {0}, installiert {1}" -f $package.PackageState, $package.InstallTime)
    $code = Invoke-NativeCommand (Get-WindowsToolPath 'Dism.exe') @('/Online','/Remove-Package',"/PackageName:$PackageName",'/NoRestart') 'DISM Update entfernen' -SuccessCodes 0,3010
    if ($code -in 0,3010) {
        Write-TaskLog 'Update entfernt. Windows muss neu gestartet werden, um die Entfernung abzuschließen (nicht ausschalten, bis der Neustart fertig ist).'
        Write-TaskLog "Empfehlung: danach 'Windows Update pausieren', damit das Update nicht sofort erneut installiert wird."
    } elseif ($code -eq -2146498523) {
        Add-TaskIssue "Fehler 0x800F0825: Dieses Update lässt sich nicht deinstallieren (dauerhaftes bzw. mit dem Wartungsstapel kombiniertes Paket). Es wurde nichts geändert. Alternativen: Systemwiederherstellung auf einen Punkt vor der Installation (rstrui bzw. WinLiveStick 'Systemwiederherstellung (Windows)'), WinRE > Problembehandlung > 'Updates deinstallieren' > 'Neuestes Qualitätsupdate deinstallieren'. Läuft Windows normal, Update nicht entfernen."
    } elseif ($code -eq -2146498513) {
        Add-TaskIssue 'Fehler 0x800F082F: Ein Update-Vorgang ist noch offen. Zuerst neu starten und Windows den Vorgang abschließen lassen, danach erneut versuchen.'
    }
}

function Invoke-PauseWindowsUpdate {
    param([int]$Days)
    $key = 'HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings'
    $names = @('PauseUpdatesStartTime','PauseUpdatesExpiryTime','PauseFeatureUpdatesStartTime','PauseFeatureUpdatesEndTime','PauseQualityUpdatesStartTime','PauseQualityUpdatesEndTime')
    if ($Days -le 0) {
        foreach ($name in $names) { Remove-ItemProperty -LiteralPath $key -Name $name -ErrorAction SilentlyContinue }
        Write-TaskLog 'Pause für Windows Update aufgehoben.'
    } else {
        $Days = [Math]::Min(35, $Days)
        $start = (Get-Date).ToUniversalTime(); $end = $start.AddDays($Days)
        $startText = $start.ToString('yyyy-MM-ddTHH:mm:ssZ',[Globalization.CultureInfo]::InvariantCulture); $endText = $end.ToString('yyyy-MM-ddTHH:mm:ssZ',[Globalization.CultureInfo]::InvariantCulture)
        if (-not (Test-Path -LiteralPath $key)) { New-Item -Path $key -Force | Out-Null }
        $values = @{ PauseUpdatesStartTime = $startText; PauseUpdatesExpiryTime = $endText; PauseFeatureUpdatesStartTime = $startText; PauseFeatureUpdatesEndTime = $endText; PauseQualityUpdatesStartTime = $startText; PauseQualityUpdatesEndTime = $endText }
        foreach ($name in $values.Keys) { Set-ItemProperty -LiteralPath $key -Name $name -Value $values[$name] -Type String -ErrorAction Stop }
        Write-TaskLog ("Windows Update pausiert bis {0:dd.MM.yyyy HH:mm} ({1} Tage). Die Einstellungsseite zeigt die Pause zur Kontrolle an." -f $end.ToLocalTime(), $Days)
    }
    if (-not (Test-SafeMode)) { try { Start-Process -FilePath 'ms-settings:windowsupdate' } catch {} }
}

function Invoke-ExitSafeMode {
    param([string]$BootLog)
    $bcdedit = Get-WindowsToolPath 'bcdedit.exe'
    $bcd = @(Get-NativeOutput $bcdedit @('/enum','{current}'))
    $changed = $false
    foreach ($property in 'safeboot','safebootalternateshell') {
        if ($bcd | Where-Object { $_ -match ('^\s*{0}\s' -f $property) }) {
            if ((Invoke-NativeCommand $bcdedit @('/deletevalue','{current}',$property) "Startkonfiguration: $property entfernen") -eq 0) { $changed = $true }
        }
    }
    if ($changed) { Write-TaskLog 'Abgesicherter Modus beendet: Beim nächsten Neustart startet Windows normal.' }
    else { Write-TaskLog 'Abgesicherter Modus ist in der Startkonfiguration nicht dauerhaft eingestellt (kein safeboot-Eintrag). Ein normaler Neustart genügt.' }
    if ($BootLog -eq 'on') { if ((Invoke-NativeCommand $bcdedit @('/set','{current}','bootlog','Yes') 'Startprotokollierung einschalten') -eq 0) { Write-TaskLog 'Startprotokollierung eingeschaltet: Beim nächsten Start schreibt Windows C:\Windows\ntbtlog.txt (danach mit "Startprobleme analysieren" auswerten).' } }
    elseif ($BootLog -eq 'off') { if ((Invoke-NativeCommand $bcdedit @('/set','{current}','bootlog','No') 'Startprotokollierung ausschalten') -eq 0) { Write-TaskLog 'Startprotokollierung ausgeschaltet.' } }
}

# ---------------------------------------------------------------------------
# Treiber: gemeinsame Hilfsfunktionen (gleich in System-Service-Kit und WinLiveStick)
# Get-DriverHint, Get-BlueScreenDrivers (BlueScreenView), Get-SetupApiDriverEvents (setupapi.dev.log)
# ---------------------------------------------------------------------------
$script:SetupApiErrorTexts = @{ 'E0000203' = 'kein Treiber ausgewählt'; 'E0000228' = 'kein passender Treiber gefunden'; 'E000022F' = 'Treiberpaket ohne Signaturkatalog'; 'E000024B' = 'Datei nicht im Signaturkatalog (Signatur ungültig)'; 'E0000247' = 'Aufnahme in den Treiberspeicher fehlgeschlagen'; 'E0000248' = 'Installation per Richtlinie blockiert'; 'E0000235' = 'falsche Architektur (32/64 Bit)'; '800B0109' = 'Zertifikat nicht vertrauenswürdig'; '800B0100' = 'keine digitale Signatur'; '80070005' = 'Zugriff verweigert'; '00000005' = 'Zugriff verweigert'; '000005B4' = 'Zeitüberschreitung' }

function Get-DriverHint {
    # Ordnet bekannte Treiberdateien einem Gerät bzw. Programm zu (Bluescreens, Startprotokolle).
    param([string]$Driver)
    $d = ([string]$Driver).Trim().ToLowerInvariant()
    if (-not $d) { return '' }
    $table = [ordered]@{
        '^(ntoskrnl|ntkrnlmp|ntkrnlpa|ntkrpamp)\.exe$' = 'Windows-Kern – keine eindeutige Treiberursache (oft Arbeitsspeicher, Datenträger oder ein anderer Treiber)'
        '^hal\.dll$' = 'Windows-Hardwareschicht – oft Hardware/BIOS'
        '^(nvlddmkm|nvhda|nvvad|nvvhci)' = 'NVIDIA-Grafiktreiber'
        '^(atikmdag|atikmpag|amdkmdag|amdkmpfd|amdfendr|amdxe)' = 'AMD-Grafiktreiber'
        '^(igdkmd|igfx|iumd)' = 'Intel-Grafiktreiber'
        '^(dxgkrnl|dxgmms\d|watchdog)\.sys$' = 'Windows-Grafiksystem – Ursache meist der Grafiktreiber'
        '^(rt640x64|rt68cx21|rtcx21|rt25cx21|rtux64w10|rtump64x64)' = 'Realtek-Netzwerktreiber (LAN)'
        '^(rtwlan|rtl8|rtkfilter)' = 'Realtek-WLAN-Treiber'
        '^(netwtw|netwbw|netwsw|netwns)' = 'Intel-WLAN-Treiber'
        '^(e1d|e1r|e1i|e1c|e2f|ixgbn)' = 'Intel-Netzwerktreiber (LAN)'
        '^(athw|athr|qcamain|qcwlan)' = 'Qualcomm/Atheros-WLAN-Treiber'
        '^(bcmwl|bcmpcie)' = 'Broadcom-WLAN-Treiber'
        '^(iastor|iavroc|rstmwdrv)' = 'Intel-RST-Speichertreiber (RAID/VMD)'
        '^(secnvme|samsungnvme)' = 'Samsung-NVMe-Treiber'
        '^(rtkvhd64|rtkhdaud|rtkvhda)' = 'Realtek-Audiotreiber'
        '^(intcaudiobus|intcoed|intcdaud|ismserv)' = 'Intel-Audiotreiber'
        '^(stornvme|storport|storahci|nvme|disk|classpnp|ataport|msahci|partmgr|volmgr|volsnap|mountmgr)\.sys$' = 'Windows-Speichertreiber – oft Datenträger, Kabel oder Firmware'
        '^(win32k\w*|cng|ksecdd|fltmgr|ntfs|ndis|tcpip|netio|afd|http|clfs|ci|pci|acpi|wdf01000|wudfrd|ks|portcls|hdaudbus|usbport|usbxhci|ucx01000|usbhub3|usbccgp|hidclass|i8042prt|kbdclass|mouclass|wfplwfs|fwpkclnt|msrpc|tm|pdc|intelppm|amdppm)\.(sys|dll)$' = 'Windows-Bestandteil – Ursache meist ein darunterliegender Fremdtreiber oder Hardware'
        '^(asw|avgsp|avgsnx|avgmonflt)' = 'Avast/AVG-Virenschutz'
        '^(klif|kl1|klflt|klhk|klgse|kneps|klwfp)' = 'Kaspersky-Virenschutz'
        '^mfe' = 'McAfee-Virenschutz'
        '^(symefasi|srtsp|symnets|sysplant|bhdrvx|ccsetx|idsvia|eectrl)' = 'Norton/Symantec-Virenschutz'
        '^(bddevflt|trufos|avc3|avckf|gzflt|bdsandbox|bdvedisk|atc)\.sys$' = 'Bitdefender-Virenschutz'
        '^(eamonm|ehdrv|epfw|epfwwfp|edevmon)' = 'ESET-Virenschutz'
        '^(avgntflt|avipbb|avkmgr|avnetflt)' = 'Avira-Virenschutz'
        '^(gdbehave|gdkbflt|gdwfpcd|hookcentre|psinprot|psinfile)' = 'G DATA-Virenschutz'
        '^(fsdfw|fsbts|fshs|fsgk)' = 'F-Secure-Virenschutz'
        '^(mbam|farflt|mwac)' = 'Malwarebytes'
        '^(vboxdrv|vboxsup|vboxnetlwf|vmci|vmx86|vmnetuserif)' = 'Virtualisierungssoftware (VirtualBox/VMware)'
        '^(easyanticheat|beservice|bedaisy|vgk|faceit)' = 'Anti-Cheat-Treiber eines Spiels'
        '^(cpuz|hwinfo|aida|winring0|rtcore64|gdrv|asio|atsziousb|glckio|iqvw64e)' = 'Hardware-Tool (Übertaktung/Überwachung, z. B. MSI Afterburner, CPU-Z)'
        '^(dtsoftbus|dtlitescsibus|sptd)' = 'Laufwerksemulation (DAEMON Tools o. ä.)'
    }
    foreach ($pattern in $table.Keys) { if ($d -match $pattern) { return $table[$pattern] } }
    return ''
}

function Get-BlueScreenDrivers {
    # Wertet Minidumps mit BlueScreenView aus (auslösender Treiber laut Absturz-Stack). Die Abbilder werden vorher in einen
    # Arbeitsordner kopiert (Original bleibt unberührt; klappt auch bei gesperrtem Minidump-Ordner). Rückgabe: ein Objekt je Absturz.
    param([string]$DumpFolder,[string]$ToolPath,[int]$Days = 60,[string]$WorkRoot = [IO.Path]::GetTempPath())
    $result = New-Object 'System.Collections.Generic.List[object]'
    if (-not $ToolPath -or -not (Test-Path -LiteralPath $ToolPath -PathType Leaf)) { return @() }
    if (-not $DumpFolder -or -not (Test-Path -LiteralPath $DumpFolder -PathType Container)) { return @() }
    $dumps = @(Get-ChildItem -LiteralPath $DumpFolder -Filter '*.dmp' -File -Force -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -ge (Get-Date).AddDays(-$Days) } | Sort-Object LastWriteTime -Descending | Select-Object -First 20)
    if (-not $dumps.Count) { return @() }
    $work = Join-Path $WorkRoot ('BSV_' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    try {
        New-Item -ItemType Directory -Path $work -Force | Out-Null
        foreach ($dump in $dumps) { try { Copy-Item -LiteralPath $dump.FullName -Destination $work -Force -ErrorAction Stop } catch {} }
        $xmlPath = Join-Path $work 'ergebnis.xml'
        $process = Start-Process -FilePath $ToolPath -ArgumentList @('/LoadFrom', '1', '/MiniDumpFolder', ('"{0}"' -f $work), '/sxml', ('"{0}"' -f $xmlPath)) -WindowStyle Hidden -PassThru
        $null = $process.Handle
        if (-not $process.WaitForExit(120000)) { try { $process.Kill() } catch {}; return @() }
        if (-not (Test-Path -LiteralPath $xmlPath -PathType Leaf)) { return @() }
        $bytes = [IO.File]::ReadAllBytes($xmlPath)
        $text = [Text.Encoding]::Default.GetString($bytes)
        if ($text -cmatch 'Ã[\u0080-¿]') { $text = [Text.Encoding]::UTF8.GetString($bytes) }
        $xml = New-Object Xml.XmlDocument; $xml.LoadXml($text)
        foreach ($item in @($xml.DocumentElement.ChildNodes | Where-Object { $_.NodeType -eq 'Element' })) {
            $values = @{}
            foreach ($child in @($item.ChildNodes | Where-Object { $_.NodeType -eq 'Element' })) { $values[($child.Name -replace '[^A-Za-z0-9]', '').ToLowerInvariant()] = ([string]$child.InnerText).Trim() }
            $file = [string]$values['dumpfile']
            $source = $dumps | Where-Object { $_.Name -ieq $file } | Select-Object -First 1
            $driver = [string]$values['causedbydriver']
            [void]$result.Add([pscustomobject]@{ File = $file; Time = $(if ($source) { $source.LastWriteTime } else { $null }); Code = [string]$values['bugcheckcode']; Name = [string]$values['bugcheckstring']; Driver = $driver; Description = [string]$values['filedescription']; Product = [string]$values['productname']; Company = [string]$values['company']; Version = [string]$values['fileversion']; Hint = (Get-DriverHint $driver) })
        }
    } catch {
    } finally { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }
    return $result.ToArray()
}

function Get-SetupApiDriverEvents {
    # Treiberinstallationen aus setupapi.dev.log (Abschnitte '>>>  [Titel]'... '<<<  [Exit status: SUCCESS|FAILURE(0x...)]').
    # Arrival = reine Geräteanmeldung (Hardware initiated + SUCCESS), kein neuer Treiber.
    param([string]$Path,[int]$Days = 30,[datetime]$Now = (Get-Date))
    $list = New-Object 'System.Collections.Generic.List[object]'
    if (-not $Path -or -not (Test-Path -LiteralPath $Path -PathType Leaf)) { return @() }
    $lines = @()
    try {
        $stream = [IO.FileStream]::new($Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]'ReadWrite,Delete')
        try {
            $start = [Math]::Max([int64]0, $stream.Length - 8MB); [void]$stream.Seek($start, [IO.SeekOrigin]::Begin)
            $buffer = New-Object byte[] ($stream.Length - $start); $read = 0
            while ($read -lt $buffer.Length) { $n = $stream.Read($buffer, $read, $buffer.Length - $read); if ($n -le 0) { break }; $read += $n }
            $lines = [Text.Encoding]::Default.GetString($buffer, 0, $read) -split "`r?`n"
        } finally { $stream.Dispose() }
    } catch { return @() }
    $since = $Now.AddDays(-$Days); $current = $null
    foreach ($line in $lines) {
        if ($line -match '^>>>\s+\[(.+)\]\s*$') { $current = [pscustomobject]@{ Title = $Matches[1].Trim(); Time = $null; Description = ''; Inf = ''; Status = ''; Code = ''; CodeText = ''; Arrival = $false }; continue }
        if ($null -eq $current) { continue }
        if ($null -eq $current.Time -and $line -match '^>>>\s+Section start (\d{4})/(\d{2})/(\d{2}) (\d{2}):(\d{2}):(\d{2})') { try { $current.Time = [datetime]::new([int]$Matches[1], [int]$Matches[2], [int]$Matches[3], [int]$Matches[4], [int]$Matches[5], [int]$Matches[6]) } catch {}; continue }
        if (-not $current.Description -and $line -match '(?i)\bDescription\s*[-:]\s*\[([^\]]+)\]') { $current.Description = $Matches[1].Trim() }
        if (-not $current.Inf -and $line -match '(?i)\b(oem\d+\.inf)\b') { $current.Inf = $Matches[1] }
        if ($line -match '^<<<\s+\[Exit status:\s*(SUCCESS|FAILURE)(?:\((0x[0-9a-fA-F]+)\))?') {
            $current.Status = if ($Matches[1] -eq 'SUCCESS') { 'OK' } else { 'FEHLER' }
            if ($Matches[2]) { $hex = $Matches[2].Substring(2).ToUpperInvariant().PadLeft(8, '0'); $current.Code = '0x' + $hex; $current.CodeText = [string]$script:SetupApiErrorTexts[$hex] }
            $current.Arrival = ($current.Status -eq 'OK' -and $current.Title -match '(?i)Hardware initiated')
            $current | Add-Member -NotePropertyName Label -NotePropertyValue $(if ($current.Description) { $current.Description } else { $current.Title -replace '^(.+?) - .*\\([^\\]+\.inf)\s*$', '$1 - $2' }) -Force
            $relevant = $current.Title -match '(?i)^(Device Install \(|Install Driver Package|Import Driver Package|SetupCopyOEMInf|Driver Install|Install Device)'
            if ($relevant -and $current.Time -and $current.Time -ge $since) { [void]$list.Add($current) }
            $current = $null
        }
    }
    return $list.ToArray()
}

function Get-OpenSetupApiFailures {
    # Fehlgeschlagene Installationen, für die danach keine erfolgreiche Installation desselben Geräts/Pakets folgte.
    param([object[]]$Events)
    $failed = @($Events | Where-Object { $_.Status -eq 'FEHLER' })
    return @($failed | Where-Object { $f = $_; -not @($Events | Where-Object { $_.Status -eq 'OK' -and $_.Title -eq $f.Title -and $_.Time -gt $f.Time }).Count })
}

# ---------------------------------------------------------------------------
# Treiber prüfen / installieren (Kit 1.16) und Computerschutz einrichten
# ---------------------------------------------------------------------------
$script:DeviceProblemTexts = @{
    1 = 'nicht richtig konfiguriert (Treiber fehlt oder passt nicht)'; 3 = 'Treiber beschädigt oder zu wenig Systemressourcen'; 10 = 'Gerät kann nicht gestartet werden'
    12 = 'Ressourcenkonflikt'; 14 = 'Neustart erforderlich'; 18 = 'Treiber muss neu installiert werden'; 19 = 'Registrierungseintrag beschädigt'
    21 = 'wird gerade entfernt'; 22 = 'deaktiviert'; 24 = 'nicht vorhanden oder Treiber unvollständig'; 28 = 'kein Treiber installiert'
    29 = 'von der Firmware (BIOS) deaktiviert'; 31 = 'Treiber kann nicht geladen werden'; 32 = 'Treiberdienst deaktiviert'; 33 = 'Ressourcen nicht ermittelbar'
    35 = 'BIOS-/Firmware-Tabelle fehlerhaft'; 37 = 'Treiber meldet Fehler beim Start'; 38 = 'alte Treiberinstanz noch geladen'; 39 = 'Treiber beschädigt oder fehlt'
    40 = 'Registrierung des Treiberdienstes fehlerhaft'; 41 = 'Treiber geladen, Hardware nicht gefunden'; 43 = 'Gerät hat ein Problem gemeldet und wurde angehalten'
    44 = 'von einem Programm angehalten'; 47 = 'zum sicheren Entfernen vorbereitet'; 48 = 'Treiber wegen bekannter Probleme blockiert'; 49 = 'Registrierung zu groß'
    50 = 'Eigenschaften nicht anwendbar'; 51 = 'wartet auf ein anderes Gerät'; 52 = 'digitale Signatur des Treibers ungültig'; 54 = 'Fehler beim Zurücksetzen (ACPI)'
}
$script:HardwareVendorIds = @{ '8086' = 'Intel'; '8087' = 'Intel'; '10DE' = 'NVIDIA'; '1002' = 'AMD'; '1022' = 'AMD'; '10EC' = 'Realtek'; '0BDA' = 'Realtek'; '14E4' = 'Broadcom'; '0A5C' = 'Broadcom'; '168C' = 'Qualcomm Atheros'; '17CB' = 'Qualcomm'; '0CF3' = 'Qualcomm Atheros'; '1B21' = 'ASMedia'; '1912' = 'Renesas'; '144D' = 'Samsung'; '15B7' = 'SanDisk/WD'; '1C5C' = 'SK hynix'; '197B' = 'JMicron'; '1217' = 'O2Micro'; '13D3' = 'AzureWave/IMC'; '04F2' = 'Chicony (Kamera)'; '5986' = 'Bison (Kamera)'; '0C45' = 'Microdia (Kamera)'; '06CB' = 'Synaptics'; '04F3' = 'Elan'; '27C6' = 'Goodix (Fingerabdruck)'; '138A' = 'Synaptics/Validity (Fingerabdruck)'; '1180' = 'Ricoh' }

function Get-BlueScreenViewPath {
    $sub = if ($script:CanRunX64) { 'x64' } else { 'x86' }
    $path = Join-Path $PSScriptRoot ("Tools\BlueScreenView\$sub\BlueScreenView.exe")
    if (Test-Path -LiteralPath $path -PathType Leaf) { return $path }
    return $null
}

function Get-DriverVendorAdvice {
    # Hersteller erkennen und passendes Treiberwerkzeug nennen (installiert ja/nein); Eigenbau -> Mainboard-Hersteller.
    $cs = $null; $board = $null
    try { $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction Stop } catch {}
    try { $board = Get-CimInstance Win32_BaseBoard -ErrorAction Stop | Select-Object -First 1 } catch {}
    $maker = ([string]$cs.Manufacturer).Trim(); $model = ([string]$cs.Model).Trim()
    $placeholder = '(?i)^(system manufacturer|system product name|to be filled by o\.?e\.?m\.?|default string|o\.?e\.?m\.?|not applicable|none|)$'
    $eigenbau = ($maker -match $placeholder) -or ($model -match $placeholder)
    $vendorName = if ($eigenbau -and $board) { ([string]$board.Manufacturer).Trim() } else { $maker }
    $device = if ($eigenbau -and $board) { 'Eigenbau-PC – Mainboard {0} {1}' -f $vendorName, ([string]$board.Product).Trim() } else { ('{0} {1}' -f $maker, $model).Trim() }
    $names = New-Object 'System.Collections.Generic.List[string]'
    foreach ($path in 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*') {
        try { foreach ($entry in @(Get-ItemProperty -Path $path -ErrorAction SilentlyContinue)) { if ($entry.DisplayName) { $names.Add([string]$entry.DisplayName) } } } catch {}
    }
    try { foreach ($app in @(Get-AppxPackage -AllUsers -ErrorAction Stop)) { $names.Add([string]$app.Name) } } catch {}
    $catalog = @(
        @{ Match = '(?i)lenovo'; Tool = 'Lenovo Vantage (Microsoft Store) bzw. Lenovo System Update'; Detect = '(?i)Lenovo (Vantage|System Update|Commercial Vantage)|LenovoCompanion|LenovoSettingsforEnterprise'; Url = 'pcsupport.lenovo.com' }
        @{ Match = '(?i)^dell'; Tool = 'Dell Command | Update bzw. Dell SupportAssist'; Detect = '(?i)Dell (Command \| Update|SupportAssist|Update)'; Url = 'dell.com/support' }
        @{ Match = '(?i)^(hp|hewlett)'; Tool = 'HP Support Assistant (Business-Geräte: HP Image Assistant)'; Detect = '(?i)HP Support (Assistant|Solutions)|HP Image Assistant|HPSupportAssistant'; Url = 'support.hp.com' }
        @{ Match = '(?i)asus'; Tool = $(if ($eigenbau) { 'ASUS Armoury Crate bzw. Supportseite des Mainboards' } else { 'MyASUS' }); Detect = '(?i)MyASUS|ASUSPCAssistant|Armoury Crate'; Url = 'asus.com/support' }
        @{ Match = '(?i)^acer'; Tool = 'Acer Care Center'; Detect = '(?i)Acer Care Center|AcerCareCenter'; Url = 'acer.com/support' }
        @{ Match = '(?i)micro-star|^msi'; Tool = 'MSI Center'; Detect = '(?i)MSI Center|MICRO-STARINTERNATION'; Url = 'msi.com/support' }
        @{ Match = '(?i)gigabyte'; Tool = 'GIGABYTE Control Center'; Detect = '(?i)GIGABYTE Control Center|App Center'; Url = 'gigabyte.com/support' }
        @{ Match = '(?i)asrock'; Tool = 'Supportseite des Mainboards (ASRock)'; Detect = '(?i)^$'; Url = 'asrock.com/support' }
        @{ Match = '(?i)medion'; Tool = 'Treiber von der Medion-Supportseite'; Detect = '(?i)^$'; Url = 'medion.com/support' }
        @{ Match = '(?i)fujitsu'; Tool = 'Fujitsu DeskUpdate'; Detect = '(?i)DeskUpdate'; Url = 'support.ts.fujitsu.com' }
        @{ Match = '(?i)samsung'; Tool = 'Samsung Update'; Detect = '(?i)Samsung Update|SamsungUpdate'; Url = 'samsung.com/support' }
        @{ Match = '(?i)microsoft'; Tool = 'Windows Update (Surface-Treiber und Firmware kommen darüber)'; Detect = '(?i)^$'; Url = 'support.microsoft.com/surface' }
    )
    $entry = $catalog | Where-Object { $vendorName -match $_.Match } | Select-Object -First 1
    $tool = ''; $url = ''; $installed = $false
    if ($entry) { $tool = $entry.Tool; $url = $entry.Url; $installed = [bool](@($names | Where-Object { $_ -match $entry.Detect }).Count) }
    elseif ($eigenbau) { $tool = 'Supportseite des Mainboard-Herstellers ({0})' -f $device }
    elseif ($vendorName) { $tool = 'Supportseite bzw. Treiberwerkzeug von {0}' -f $vendorName }
    $gpuTools = @()
    $gpus = @(); try { $gpus = @(Get-CimInstance Win32_VideoController -ErrorAction Stop | ForEach-Object { [string]$_.Name }) } catch {}
    if (@($gpus | Where-Object { $_ -match '(?i)nvidia' }).Count) { $gpuTools += 'NVIDIA App (NVIDIA-Grafik)' }
    if (@($gpus | Where-Object { $_ -match '(?i)\b(amd|radeon)\b' }).Count) { $gpuTools += 'AMD Software: Adrenalin Edition (AMD-Grafik)' }
    if (@($gpus | Where-Object { $_ -match '(?i)intel' }).Count) { $gpuTools += 'Intel Driver & Support Assistant (Intel-Grafik, -WLAN, -Bluetooth)' }
    return [pscustomobject]@{ Device = $device; Eigenbau = $eigenbau; Tool = $tool; Url = $url; Installed = $installed; GpuTools = $gpuTools }
}

# Windows Update (COM) läuft in einem eigenen PowerShell-Prozess (Start-Job), damit eine hängende Suche per Zeitlimit abgebrochen werden kann.
$script:WuDriverJob = {
    param([string]$IdList, [bool]$Install)
    $ErrorActionPreference = 'Stop'
    $wanted = @($IdList -split ',' | Where-Object { $_ })
    $session = New-Object -ComObject Microsoft.Update.Session
    $session.ClientApplicationID = 'System-Service-Kit'
    $searcher = $session.CreateUpdateSearcher()
    $searcher.Online = $true
    $found = $searcher.Search("IsInstalled=0 and Type='Driver' and IsHidden=0")
    $items = New-Object System.Collections.ArrayList
    $selection = New-Object -ComObject Microsoft.Update.UpdateColl
    for ($i = 0; $i -lt $found.Updates.Count; $i++) {
        $u = $found.Updates.Item($i)
        $id = [string]$u.Identity.UpdateID
        $date = ''; try { $date = ([datetime]$u.DriverVerDate).ToString('dd.MM.yyyy') } catch {}
        [void]$items.Add([pscustomobject]@{ Id = $id; Title = [string]$u.Title; Class = [string]$u.DriverClass; Model = [string]$u.DriverModel; Provider = [string]$u.DriverProvider; Date = $date; SizeMB = [Math]::Round([double]$u.MaxDownloadSize / 1MB, 1); Result = ''; Reboot = $false })
        if ($Install -and $wanted -contains $id) { if (-not $u.EulaAccepted) { $u.AcceptEula() }; [void]$selection.Add($u) }
    }
    if ($Install -and $selection.Count -gt 0) {
        $downloader = $session.CreateUpdateDownloader(); $downloader.Updates = $selection; [void]$downloader.Download()
        $installer = $session.CreateUpdateInstaller(); $installer.Updates = $selection
        $outcome = $installer.Install()
        for ($i = 0; $i -lt $selection.Count; $i++) {
            $r = $outcome.GetUpdateResult($i); $id = [string]$selection.Item($i).Identity.UpdateID
            $item = $items | Where-Object { $_.Id -eq $id } | Select-Object -First 1
            $item.Result = switch ([int]$r.ResultCode) { 2 { 'installiert' } 3 { 'installiert (mit Fehlern)' } 4 { 'FEHLGESCHLAGEN (0x{0:X8})' -f $r.HResult } 5 { 'abgebrochen' } default { 'nicht installiert' } }
            $item.Reboot = [bool]$r.RebootRequired
        }
    }
    $items
}

function Invoke-WindowsUpdateDriverJob {
    param([string[]]$Ids = @(), [switch]$Install, [int]$TimeoutSeconds = 300)
    $job = Start-Job -ScriptBlock $script:WuDriverJob -ArgumentList ((@($Ids) -join ',')), ([bool]$Install)
    try {
        if (-not (Wait-Job -Job $job -Timeout $TimeoutSeconds)) { throw ('Windows Update hat nach {0} Minuten nicht geantwortet.' -f [Math]::Ceiling($TimeoutSeconds / 60)) }
        return @(Receive-Job -Job $job -ErrorAction Stop)
    } finally { Remove-Job -Job $job -Force -ErrorAction SilentlyContinue }
}

function Invoke-DriverCheck {
    Write-TaskLog 'Treiber prüfen gestartet (nur lesend; Windows Update wird nur durchsucht, nichts installiert).'
    $recommendations = New-Object 'System.Collections.Generic.List[object]'
    $recommend = { param([int]$Priority,[string]$Text) [void]$recommendations.Add([pscustomobject]@{ Priority = $Priority; Text = $Text }) }
    $finding = { param([string]$Text) Write-TaskLog "BEFUND: $Text" }
    $safeMode = Test-SafeMode
    if ($safeMode) { & $finding 'Windows läuft im abgesicherten Modus: Viele Treiber sind dort absichtlich nicht geladen. Gerätefehler und Windows Update erst im Normalstart bewerten.' }

    # ---- 1. Gerät und Hersteller
    $vendor = Get-DriverVendorAdvice
    Write-TaskLog ("Gerät: {0}" -f $vendor.Device)
    if ($vendor.Tool) { Write-TaskLog ("Treiberquelle des Herstellers: {0}{1}{2}" -f $vendor.Tool, $(if ($vendor.Url) { " ($($vendor.Url))" } else { '' }), $(if ($vendor.Installed) { ' – installiert' } else { ' – nicht installiert' })) }
    foreach ($gpuTool in $vendor.GpuTools) { Write-TaskLog "Grafiktreiber direkt vom Chiphersteller: $gpuTool" }

    # ---- 2. Geräte ohne bzw. mit fehlerhaftem Treiber
    $devices = @()
    try { $devices = @(Get-CimInstance Win32_PnPEntity -Filter 'ConfigManagerErrorCode <> 0' -ErrorAction Stop) } catch { Write-TaskLog ("Geräteliste nicht lesbar: {0}" -f $_.Exception.Message) }
    $missing = @(); $faulty = @(); $disabled = @()
    foreach ($dev in $devices) {
        $code = [int]$dev.ConfigManagerErrorCode
        if ($code -eq 45) { continue }
        $name = if ($dev.Name) { [string]$dev.Name } else { 'Unbekanntes Gerät' }
        $hw = [string]$dev.PNPDeviceID; $idText = ''
        $ids = [regex]::Match($hw, '(?i)(VEN|VID)_([0-9A-F]{4})&(DEV|PID)_([0-9A-F]{4})')
        if ($ids.Success) { $maker = [string]$script:HardwareVendorIds[$ids.Groups[2].Value.ToUpperInvariant()]; $idText = ' [{0}{1}]' -f $ids.Value.ToUpperInvariant(), $(if ($maker) { " = $maker" } else { '' }) }
        elseif ($hw -match '^(ACPI|HID)\\([^\\]+)') { $idText = ' [{0}\{1}]' -f $Matches[1], $Matches[2] }
        $entry = [pscustomobject]@{ Name = $name; Class = [string]$dev.PNPClass; Code = $code; Text = [string]$script:DeviceProblemTexts[$code]; Id = $idText }
        if ($code -eq 22) { $disabled += $entry }
        elseif ($code -in 1, 18, 28 -or -not $dev.PNPClass) { $missing += $entry }
        else { $faulty += $entry }
    }
    foreach ($e in $missing) { & $finding ("Kein Treiber: {0}{1} (Code {2}: {3})" -f $e.Name, $e.Id, $e.Code, $e.Text) }
    foreach ($e in $faulty) { & $finding ("Gerät mit Treiberfehler: {0} ({1}){2} – Code {3}: {4}" -f $e.Name, $e.Class, $e.Id, $e.Code, $e.Text) }
    foreach ($e in $disabled) { Write-TaskLog ("Gerät deaktiviert (vom Benutzer bzw. Hersteller): {0}" -f $e.Name) }
    if (-not ($missing.Count + $faulty.Count)) { & $finding 'Alle Geräte haben einen funktionierenden Treiber (keine Fehlercodes im Geräte-Manager).' }
    $basicDisplay = @()
    if (-not $safeMode) { try { $basicDisplay = @(Get-CimInstance Win32_VideoController -ErrorAction Stop | Where-Object { [string]$_.Name -match '(?i)Basic Display|Basisanzeige|Standard-?VGA' } | ForEach-Object { [string]$_.Name }) } catch {} }
    if ($basicDisplay.Count) { & $finding ("Grafik läuft nur mit dem Windows-Standardtreiber ({0}) – der richtige Grafiktreiber fehlt." -f ($basicDisplay -join ', ')) }

    # ---- 3. Installierte Treiber (wichtige Klassen), Alter und Signatur
    $signed = @()
    try { $signed = @(Get-CimInstance Win32_PnPSignedDriver -ErrorAction Stop | Where-Object { $_.DeviceName }) } catch { Write-TaskLog ("Treiberliste nicht lesbar: {0}" -f $_.Exception.Message) }
    $important = @{ 'DISPLAY' = 'Grafik'; 'NET' = 'Netzwerk/WLAN'; 'MEDIA' = 'Audio'; 'SCSIADAPTER' = 'Speicher-Controller'; 'HDC' = 'Speicher-Controller'; 'BLUETOOTH' = 'Bluetooth' }
    $oldDrivers = @()
    $driverLines = [ordered]@{}   # gleiche Zeilen nur einmal mit Anzahl (4x "Bluetooth Device")
    foreach ($drv in ($signed | Where-Object { $important.ContainsKey(([string]$_.DeviceClass).ToUpperInvariant()) } | Sort-Object DeviceClass, DeviceName)) {
        if ([string]$drv.DeviceName -match '(?i)WAN Miniport|Hyper-V|Virtual|Kernel Debug|Teredo|ISATAP|Personal Area|RAS Async|Remote NDIS|Wi-Fi Direct|Bluetooth Device \(RFCOMM') { continue }
        $date = $drv.DriverDate; $provider = [string]$drv.DriverProviderName
        $driverLine = ("Treiber {0}: {1} – Version {2} vom {3} ({4})" -f $important[([string]$drv.DeviceClass).ToUpperInvariant()], $drv.DeviceName, $drv.DriverVersion, $(if ($date) { $date.ToString('dd.MM.yyyy') } else { '?' }), $provider)
        if ($driverLines.Contains($driverLine)) { $driverLines[$driverLine]++; continue }; $driverLines[$driverLine] = 1
        if ($date -and $date.Year -ge 2000 -and $date -lt (Get-Date).AddYears(-5) -and $provider -notmatch '(?i)^Microsoft') { $oldDrivers += ('{0} ({1:yyyy})' -f $drv.DeviceName, $date) }
    }
    foreach ($entry in $driverLines.GetEnumerator()) { Write-TaskLog ($(if ($entry.Value -gt 1) { "{0} ({1}x)" -f $entry.Key, $entry.Value } else { $entry.Key })) }
    $unsigned = @($signed | Where-Object { $_.IsSigned -eq $false } | ForEach-Object { '{0} ({1})' -f $_.DeviceName, $_.InfName } | Select-Object -Unique)
    foreach ($u in $unsigned) { & $finding ("Treiber ohne gültige Signatur: {0}" -f $u) }

    # ---- 4. Bluescreens: auslösender Treiber (BlueScreenView)
    $crashes = @()
    $bsv = Get-BlueScreenViewPath
    $miniDir = Join-Path $env:WINDIR 'Minidump'
    $dumpCount = @(Get-ChildItem -LiteralPath $miniDir -Filter '*.dmp' -File -Force -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -ge (Get-Date).AddDays(-60) }).Count
    if (-not $dumpCount) { & $finding 'Keine Bluescreen-Abbilder der letzten 60 Tage.' }
    elseif (-not $bsv) { Write-TaskLog ("{0} Bluescreen-Abbild(er) vorhanden, BlueScreenView fehlt (Tools\BlueScreenView) – Treiber nicht ermittelbar." -f $dumpCount) }
    else {
        $crashes = @(Get-BlueScreenDrivers -DumpFolder $miniDir -ToolPath $bsv -Days 60)
        if (-not $crashes.Count) { Write-TaskLog ("{0} Bluescreen-Abbild(er) vorhanden, aber von BlueScreenView nicht auswertbar." -f $dumpCount) }
        foreach ($group in ($crashes | Group-Object Driver | Sort-Object Count -Descending)) {
            $c = $group.Group[0]
            $last = ($group.Group | Where-Object { $_.Time } | Sort-Object Time -Descending | Select-Object -First 1).Time
            $what = @(@($c.Hint, $c.Description, $c.Company) | Where-Object { $_ } | Select-Object -Unique)
            & $finding ("Bluescreen-Ursache laut Absturzabbild: {0} – {1}x, zuletzt {2}; {3}{4}" -f $(if ($group.Name) { $group.Name } else { 'unbekannt' }), $group.Count, $(if ($last) { $last.ToString('dd.MM.yyyy HH:mm') } else { '?' }), ((@($group.Group | ForEach-Object { ('{0} {1}' -f $_.Name, $_.Code).Trim() } | Select-Object -Unique)) -join ', '), $(if ($what.Count) { ' (' + ($what -join '; ') + ')' } else { '' }))
        }
    }
    $thirdParty = @($crashes | Where-Object { $_.Driver -and [string]$_.Company -notmatch '(?i)microsoft' -and [string]$_.Hint -notmatch '^Windows-' } | Group-Object Driver)
    foreach ($group in $thirdParty) {
        $c = $group.Group[0]
        $label = @(@($c.Hint, $c.Description) | Where-Object { $_ }) | Select-Object -First 1
        $advice = if ([string]$c.Hint -match 'Virenschutz|Malwarebytes') { 'das Programm mit dem Entfernungstool des Herstellers deinstallieren bzw. neu installieren' } elseif ([string]$c.Hint -match 'Grafik') { 'Grafiktreiber mit DDU entfernen und aktuellen Treiber vom Hersteller installieren' } elseif ([string]$c.Hint -match 'Hardware-Tool|Anti-Cheat|Laufwerksemulation|Virtualisierung') { 'das zugehörige Programm aktualisieren oder deinstallieren' } else { 'Treiber vom Geräte- bzw. Chiphersteller aktualisieren oder neu installieren' }
        & $recommend 2 ("Bluescreens durch Treiber {0}{1} ({2}x in 60 Tagen): {3}." -f $group.Name, $(if ($label) { " ($label)" } else { '' }), $group.Count, $advice)
    }
    if ($crashes.Count -and -not $thirdParty.Count) { & $recommend 3 ("Bluescreens ({0}x in 60 Tagen) ohne eindeutigen Fremdtreiber (gemeldet: {1}): Arbeitsspeicher testen, SMART prüfen, 'Windows reparieren', Treiber aktualisieren." -f $crashes.Count, ((@($crashes | ForEach-Object { $_.Driver } | Where-Object { $_ } | Select-Object -Unique)) -join ', ')) }

    # ---- 5. Ereignisprotokoll (30 Tage): nicht geladene Treiber, Grafiktreiber-Neustarts
    $since = (Get-Date).AddDays(-30)
    $notLoaded = @{}
    try {
        foreach ($ev in @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; Id = 7026; StartTime = $since } -MaxEvents 200 -ErrorAction Stop)) {
            foreach ($n in @(([string]$ev.Properties[0].Value) -split '[\r\n,]+' | ForEach-Object { $_.Trim() } | Where-Object { $_ })) { $notLoaded[$n] = 1 + [int]$notLoaded[$n] }
        }
    } catch {}
    # 'dam' (Desktop Activity Moderator) lädt auf Desktop-PCs ohne Modern Standby nie – normal, nicht werten.
    foreach ($n in @($notLoaded.Keys | Where-Object { $_ -in 'dam' })) { $notLoaded.Remove($n) }
    $microsoftDrivers = @()
    foreach ($n in @($notLoaded.Keys)) {
        $company = ''
        try { $image = [string](Get-ItemProperty -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Services\$n" -ErrorAction Stop).ImagePath; $clean = ($image -replace '^\\SystemRoot\\', '' -replace '^(?i)%systemroot%\\', '' -replace '^\\\?\?\\', '').Trim('"'); $file = if ($clean -match '^[A-Za-z]:\\') { $clean } else { Join-Path $env:WINDIR $clean.TrimStart('\') }; if (Test-Path -LiteralPath $file -PathType Leaf) { $company = [string](Get-Item -LiteralPath $file -Force).VersionInfo.CompanyName } } catch {}
        if ($company -match '(?i)microsoft') { $microsoftDrivers += $n }
        & $finding ("Starttreiber nicht geladen (Ereignis 7026): {0} – {1}x in 30 Tagen{2}" -f $n, $notLoaded[$n], $(if ($company -match '(?i)microsoft') { ' (Windows-Treiber, meist harmlos)' } elseif ($company) { " ($company)" } else { '' }))
    }
    foreach ($n in $microsoftDrivers) { $notLoaded.Remove($n) }
    $pnpFail = @{}
    try {
        foreach ($ev in @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-PnP'; Id = 219; StartTime = $since } -MaxEvents 500 -ErrorAction Stop)) {
            $m = [regex]::Match([string]$ev.Message, '\\Driver\\([^\s.,]+)'); $n = if ($m.Success) { $m.Groups[1].Value } else { 'unbekannt' }
            $pnpFail[$n] = 1 + [int]$pnpFail[$n]
        }
    } catch {}
    foreach ($n in $pnpFail.Keys) { & $finding ("Treiber {0} konnte für ein Gerät nicht geladen werden (Kernel-PnP 219): {1}x in 30 Tagen{2}" -f $n, $pnpFail[$n], $(if ($n -ieq 'WudfRd') { ' – meist harmlos (Windows-Treiberrahmen beim Start)' } else { '' })) }
    $tdr = 0; try { $tdr = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; Id = 4101; StartTime = $since } -MaxEvents 200 -ErrorAction Stop).Count } catch {}
    if ($tdr) { & $finding ("Grafiktreiber reagierte nicht mehr und wurde neu gestartet (Display 4101): {0}x in 30 Tagen" -f $tdr) }

    # ---- 6. Treiberinstallationen (setupapi.dev.log, 30 Tage)
    $setup = @(Get-SetupApiDriverEvents -Path (Join-Path $env:WINDIR 'INF\setupapi.dev.log') -Days 30)
    $open = @(Get-OpenSetupApiFailures -Events $setup)
    # 0x00000103 (ERROR_NO_MORE_ITEMS): Treiberpaket passt zu keinem vorhandenen Gerät – kein echter Fehler
    # (Xbox-Treiber synthgpdriver/XboxSyntheticDeviceExt 13x bei jedem Xbox-App-Update).
    $notApplicable = @($open | Where-Object { [string]$_.Code -match '(?i)^0x0*103$' })
    if ($notApplicable.Count) { Write-TaskLog ("Treiberpakete ohne passendes Gerät (0x00000103, kein Fehler): {0}" -f ((@($notApplicable | ForEach-Object { $_.Label }) | Select-Object -Unique) -join '; ')) }
    $open = @($open | Where-Object { [string]$_.Code -notmatch '(?i)^0x0*103$' })
    # Treiber der Xbox-App/Gaming Services: werden bei jedem Update der App neu versucht, Fehler dort sind harmlos.
    $xboxInf = '(?i)\b(xbox[\w-]*|xvdd|gameflt|gameinput[\w-]*)\.inf\b'
    $gaming = @($open | Where-Object { ([string]$_.Title + ' ' + [string]$_.Label) -match $xboxInf })
    if ($gaming.Count) { Write-TaskLog ("Treiberpakete der Xbox-App/Gaming Services nicht installiert (harmlos, wird bei deren Update erneut versucht): {0}" -f ((@($gaming | ForEach-Object { $_.Label }) | Select-Object -Unique) -join '; ')) }
    $open = @($open | Where-Object { ([string]$_.Title + ' ' + [string]$_.Label) -notmatch $xboxInf })
    foreach ($group in ($open | Group-Object Label | Select-Object -First 10)) {
        $last = $group.Group | Sort-Object Time -Descending | Select-Object -First 1
        & $finding ("Treiberinstallation fehlgeschlagen: {0} – {1}x, zuletzt {2:dd.MM.yyyy HH:mm}; {3}{4}" -f $group.Name, $group.Count, $last.Time, $last.Code, $(if ($last.CodeText) { " ($($last.CodeText))" } else { '' }))
    }
    $newDrivers = @($setup | Where-Object { $_.Status -eq 'OK' -and -not $_.Arrival })
    if ($newDrivers.Count) {
        Write-TaskLog ("Treiberinstallationen der letzten 30 Tage: {0}" -f $newDrivers.Count)
        foreach ($i in ($newDrivers | Sort-Object Time -Descending | Select-Object -First 10)) { Write-TaskLog ("  {0:dd.MM.yyyy HH:mm} {1}{2}" -f $i.Time, $i.Label, $(if ($i.Inf) { " ($($i.Inf))" } else { '' })) }
    }

    # ---- 7. Windows Update: angebotene Treiber
    $wuItems = @()
    if ($safeMode) { Write-TaskLog 'Windows Update: im abgesicherten Modus nicht verfügbar – übersprungen.' }
    else {
        Write-TaskLog 'Suche bei Windows Update nach Treibern (Internetverbindung nötig, bis zu 5 Minuten) …'
        try {
            $wuItems = @(Invoke-WindowsUpdateDriverJob -TimeoutSeconds 300)
            foreach ($w in $wuItems) { & $finding ("Treiber-Update bei Windows Update: {0} – {1}{2}, {3} MB" -f $w.Title, $w.Class, $(if ($w.Date) { ", Version vom $($w.Date)" } else { '' }), $w.SizeMB) }
            if (-not $wuItems.Count) { & $finding 'Windows Update bietet keine weiteren Treiber an.' }
            if ($script:LogPath) { [IO.File]::WriteAllText([IO.Path]::ChangeExtension($script:LogPath, '.treiber.json'), (ConvertTo-Json -InputObject @($wuItems | Select-Object Id, Title, Class, Provider, Date, SizeMB) -Depth 3), [Text.UTF8Encoding]::new($false)) }
        } catch { Write-TaskLog ("Windows-Update-Suche nicht möglich: {0}" -f $_.Exception.Message) }
    }

    # ---- Empfehlungen
    if (-not $safeMode) {
        if ($basicDisplay.Count) { & $recommend 3 ("Grafiktreiber fehlt (Windows-Standardtreiber aktiv): Grafiktreiber über {0} installieren." -f $(if ($vendor.GpuTools.Count) { ($vendor.GpuTools -join ' bzw. ') } elseif ($vendor.Tool) { $vendor.Tool } else { 'die Supportseite des Herstellers' })) }
        if ($missing.Count) { & $recommend 3 ("Treiber fehlen für {0} Gerät(e) ({1}): 'Treiber installieren (Windows Update)' bzw. {2}." -f $missing.Count, ((@($missing | ForEach-Object { $_.Name + $_.Id }) | Select-Object -First 3) -join '; '), $(if ($vendor.Tool) { $vendor.Tool } else { 'Supportseite des Herstellers' })) }
        if ($faulty.Count) { & $recommend 3 ("{0} Gerät(e) mit Treiberfehler ({1}): Treiber neu installieren (Geräte-Manager: Gerät deinstallieren inkl. Treiber, neu starten) bzw. aktuellen Herstellertreiber installieren." -f $faulty.Count, ((@($faulty | ForEach-Object { '{0}, Code {1}' -f $_.Name, $_.Code }) | Select-Object -First 3) -join '; ')) }
    }
    if ($tdr -ge 3) { & $recommend 3 ("Grafiktreiber stürzt ab ({0}x in 30 Tagen neu gestartet): Grafiktreiber mit DDU entfernen und aktuellen Treiber installieren; Temperatur prüfen." -f $tdr) }
    if ($unsigned.Count) { & $recommend 4 ("{0} Treiber nicht signiert ({1}): Herkunft prüfen, durch signierte Herstellertreiber ersetzen bzw. zugehöriges Programm entfernen." -f $unsigned.Count, ((@($unsigned) | Select-Object -First 3) -join '; ')) }
    if ($open.Count) { & $recommend 4 ("Fehlgeschlagene Treiberinstallationen in 30 Tagen ({0}): betroffene Treiber vom Hersteller neu installieren (Details im Protokoll)." -f @($open | Group-Object Label).Count) }
    $pnpReal = @($pnpFail.Keys | Where-Object { $_ -ine 'WudfRd' -and $pnpFail[$_] -ge 3 })
    if ($pnpReal.Count) { & $recommend 4 ("Treiber wird wiederholt nicht geladen ({0}): zugehöriges Gerät/Programm prüfen, Treiber neu installieren." -f ($pnpReal -join ', ')) }
    # Inzwischen entfernte Dienste (z. B. von Hand gelöschter Problemtreiber) erzeugen keine neuen Meldungen mehr -> nicht empfehlen.
    $notLoadedGone = @($notLoaded.Keys | Where-Object { -not (Test-Path -LiteralPath ('HKLM:\SYSTEM\CurrentControlSet\Services\' + $_)) })
    if ($notLoadedGone.Count) { Write-TaskLog ("Starttreiber-Meldungen für inzwischen entfernte Dienste ({0}) – frühere Meldungen, kein Handlungsbedarf." -f ($notLoadedGone -join ', ')) }
    $notLoadedReal = @($notLoaded.Keys | Where-Object { $notLoaded[$_] -ge 3 -and $notLoadedGone -notcontains $_ })
    if ($notLoadedReal.Count) { & $recommend 5 ("Starttreiber werden wiederholt nicht geladen ({0}): oft Rest eines deinstallierten Programms – zugehöriges Programm prüfen bzw. entfernen." -f ($notLoadedReal -join ', ')) }
    if ($wuItems.Count) { & $recommend 4 ("{0} Treiber-Update(s) bei Windows Update verfügbar: Aufgabe 'Treiber installieren (Windows Update)'." -f $wuItems.Count) }
    if ($oldDrivers.Count) { & $recommend 5 ("Sehr alte Treiber (älter als 5 Jahre): {0} – beim Gerätehersteller nach neueren Versionen sehen." -f ((@($oldDrivers) | Select-Object -First 4) -join '; ')) }
    if ($vendor.Tool) { & $recommend 6 ("Treiber und BIOS aktuell halten: {0}{1}{2}." -f $vendor.Tool, $(if ($vendor.Url) { " (Support: $($vendor.Url))" } else { '' }), $(if ($vendor.Installed) { ' – ist installiert' } else { ' – ist nicht installiert' })) }
    Complete-Recommendations -List $recommendations -NoneText 'Keine Treiberprobleme gefunden.'
}

function Invoke-DriverInstall {
    param([string]$IdList)
    $ids = @($IdList -split ',' | Where-Object { $_ })
    if (-not $ids.Count) { throw 'Keine Treiber ausgewählt.' }
    if (Test-SafeMode) { throw 'Im abgesicherten Modus kann Windows Update keine Treiber installieren. Normal starten und erneut versuchen.' }
    Write-TaskLog ("Treiber installieren (Windows Update): {0} Treiber ausgewählt." -f $ids.Count)
    New-SafetyRestorePoint -Description 'System-Service-Kit: vor Treiberinstallation' -EnableProtection:$EnableSystemProtection
    Write-TaskLog 'Suche, Download und Installation über Windows Update (je nach Treiber 5–30 Minuten) …'
    $items = @(Invoke-WindowsUpdateDriverJob -Ids $ids -Install -TimeoutSeconds 5400)
    $selected = @($items | Where-Object { $ids -contains $_.Id })
    $gone = @($ids | Where-Object { @($items | ForEach-Object { $_.Id }) -notcontains $_ })
    if ($gone.Count) { Write-TaskLog ("{0} ausgewählte(r) Treiber wird von Windows Update nicht mehr angeboten (inzwischen installiert?)." -f $gone.Count) }
    $reboot = $false
    foreach ($item in $selected) {
        Write-TaskLog ("Treiber-Installation: {0} – {1}" -f $item.Title, $item.Result)
        if ([string]$item.Result -notmatch '^installiert') { Add-TaskIssue ("Treiber nicht installiert: {0} ({1})" -f $item.Title, $item.Result) }
        if ($item.Reboot) { $reboot = $true }
    }
    if ($reboot) { Write-TaskLog 'Neustart erforderlich: Windows schließt die Treiberinstallation beim nächsten Neustart ab.' }
}

function Set-ShadowStorageLimit {
    # Speicher für Wiederherstellungspunkte begrenzen. Die Zuordnung (ShadowStorage) existiert oft erst nach dem ersten Punkt.
    param([int]$Percent = 2)
    $drive = $env:SystemDrive.TrimEnd('\')
    $vss = Get-WindowsToolPath 'vssadmin.exe'
    $code = Invoke-NativeCommand $vss @('Resize', 'ShadowStorage', "/For=$drive", "/On=$drive", "/MaxSize=$Percent%") ("Speicher für Computerschutz auf $Percent % begrenzen") -NoIssue
    if ($code -ne 0) {
        try { $null = Invoke-CimMethod -ClassName Win32_ShadowStorage -MethodName Create -Arguments @{ Volume = "$drive\"; DiffVolume = "$drive\" } -ErrorAction Stop } catch {}
        $code = Invoke-NativeCommand $vss @('Resize', 'ShadowStorage', "/For=$drive", "/On=$drive", "/MaxSize=$Percent%") ("Speicher für Computerschutz auf $Percent % begrenzen (2. Versuch)") -NoIssue
    }
    if ($code -eq 0) { Write-TaskLog ("Computerschutz: maximal {0} % von {1} für Wiederherstellungspunkte." -f $Percent, $drive) }
    else { Add-TaskIssue ("Speichergrenze für Wiederherstellungspunkte konnte nicht auf {0} % gesetzt werden (vssadmin Code {1}). Manuell: Systemsteuerung > System > Computerschutz > Konfigurieren." -f $Percent, $code) }
}

function New-NamedRestorePoint {
    param([string]$Description = 'RECOVERY')
    $restoreKey = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore'
    $previousFrequency = (Get-ItemProperty -LiteralPath $restoreKey -ErrorAction SilentlyContinue).SystemRestorePointCreationFrequency
    try {
        # Windows erlaubt normalerweise nur einen Punkt pro 24 Stunden – Sperre für diesen Aufruf aufheben.
        Set-ItemProperty -LiteralPath $restoreKey -Name 'SystemRestorePointCreationFrequency' -Value 0 -Type DWord -ErrorAction Stop
        $countBefore = @(Get-ComputerRestorePoint -ErrorAction SilentlyContinue).Count
        $messages = @(Checkpoint-Computer -Description $Description -RestorePointType 'MODIFY_SETTINGS' -ErrorAction Stop 3>&1)
        foreach ($message in $messages) { Write-TaskLog ("Hinweis Computerschutz: {0}" -f $message) }
        $points = @(Get-ComputerRestorePoint -ErrorAction SilentlyContinue)
        if ($points.Count -le $countBefore) { throw 'Windows hat keinen neuen Wiederherstellungspunkt gemeldet.' }
        $latest = $points | Sort-Object SequenceNumber | Select-Object -Last 1
        Write-TaskLog ("Wiederherstellungspunkt angelegt: {0} (Nr. {1}, {2:dd.MM.yyyy HH:mm})" -f $Description, $latest.SequenceNumber, [Management.ManagementDateTimeConverter]::ToDateTime($latest.CreationTime))
        return $true
    } catch {
        Add-TaskIssue ("Wiederherstellungspunkt {0} konnte nicht angelegt werden: {1}" -f $Description, $_.Exception.Message)
        return $false
    } finally {
        if ($null -eq $previousFrequency) { Remove-ItemProperty -LiteralPath $restoreKey -Name 'SystemRestorePointCreationFrequency' -ErrorAction SilentlyContinue }
        else { Set-ItemProperty -LiteralPath $restoreKey -Name 'SystemRestorePointCreationFrequency' -Value $previousFrequency -Type DWord -ErrorAction SilentlyContinue }
    }
}

function Invoke-SystemProtectionSetup {
    # Computerschutz prüfen, auf Wunsch aktivieren (max. 2 %) und Wiederherstellungspunkt "RECOVERY" anlegen.
    # Optionen (vom Menü abgefragt): enable = aktivieren, point = Punkt anlegen.
    param([string]$Options)
    $opts = @($Options -split ',' | Where-Object { $_ })
    if (Test-SafeMode) { throw 'Im abgesicherten Modus kann Windows keine Wiederherstellungspunkte anlegen (Volumeschattenkopie-Dienst läuft nicht).' }
    $state = Get-SystemProtectionState
    $points = @(Get-ComputerRestorePoint -ErrorAction SilentlyContinue)
    Write-TaskLog ("Computerschutz {0}: {1}; Wiederherstellungspunkte: {2}{3}" -f $state.Drive, $(if ($state.Enabled) { 'aktiv' } elseif ($state.BlockedByPolicy) { 'per Richtlinie gesperrt' } else { 'aus' }), $points.Count, $(if ($points.Count) { ', neuester ' + ([Management.ManagementDateTimeConverter]::ToDateTime(($points | Sort-Object SequenceNumber | Select-Object -Last 1).CreationTime)).ToString('dd.MM.yyyy HH:mm') } else { '' }))
    if ($state.BlockedByPolicy) { throw 'Der Computerschutz ist per Gruppenrichtlinie gesperrt und kann nicht aktiviert werden.' }
    $enabledNow = $false
    if (-not $state.Enabled) {
        if ($opts -notcontains 'enable') { Add-TaskIssue 'Computerschutz ist aus und bleibt aus (so gewählt): Windows legt keine Wiederherstellungspunkte an.'; return }
        Enable-SystemProtection; $enabledNow = $true
        if (-not (Get-SystemProtectionState).Enabled) { throw 'Computerschutz ließ sich nicht aktivieren.' }
    }
    if ($opts -contains 'point') { [void](New-NamedRestorePoint -Description 'RECOVERY') }
    else { Write-TaskLog 'Kein Wiederherstellungspunkt angelegt (so gewählt).' }
    if ($enabledNow) { Set-ShadowStorageLimit -Percent 2 }
    [void](Invoke-NativeCommand (Get-WindowsToolPath 'vssadmin.exe') @('List', 'ShadowStorage', ('/For={0}' -f $env:SystemDrive.TrimEnd('\'))) 'Speicherbelegung Computerschutz' -NoIssue)
}

function Invoke-WlanProfiles {
    # WLAN-Profile sichern bzw. zurückspielen – gleiche Ablage wie der WLAN-Profil-Manager auf dem Stick (.bat/.exe):
    #   <Ablage>\<Computername>_<JJJJ-MM-TT_HH-mm>\*.xml   (Ablage = <Kunden-Termin>\WLAN-Profile, ohne Termin <Stick>\Datensicherung\WLAN-Profile)
    # Option: 'backup' | 'restore' (+ ',delete' = Sicherung nach vollständigem Import löschen). Kennwörter stehen im Klartext in den XML-Dateien
    # und werden NIE ins Protokoll geschrieben (netsh meldet nur Profilnamen und Dateipfade).
    param([Parameter(Mandatory=$true)][string]$Folder, [string]$Options)
    $opts = @($Options -split ',' | Where-Object { $_ })
    $netsh = Get-WindowsToolPath 'netsh.exe'
    if ($opts -contains 'backup') {
        $target = Join-Path $Folder ('{0}_{1:yyyy-MM-dd_HH-mm}' -f $env:COMPUTERNAME, (Get-Date))
        try { New-Item -ItemType Directory -Path $target -Force -ErrorAction Stop | Out-Null } catch { throw "Ordner kann nicht angelegt werden (Stick schreibgeschützt?): $target – $($_.Exception.Message)" }
        Write-TaskLog "Sicherungsordner: $target"
        $code = Invoke-NativeCommand $netsh @('wlan', 'export', 'profile', ('folder=' + $target), 'key=clear') 'netsh WLAN-Export' -NoIssue
        $files = @(Get-ChildItem -LiteralPath $target -Filter '*.xml' -File -ErrorAction SilentlyContinue)
        if (-not $files.Count) {
            Remove-Item -LiteralPath $target -Force -ErrorAction SilentlyContinue
            Add-TaskIssue 'Keine WLAN-Profile gefunden (kein WLAN-Adapter, WLAN-Dienst aus oder keine gespeicherten Netze). Der leere Ordner wurde entfernt.'
            return
        }
        if ($code -ne 0) { Add-TaskIssue "netsh meldete Code $code – Protokoll prüfen." }
        Write-TaskLog ('WLAN-Profile gesichert: {0} ({1})' -f $files.Count, (($files | ForEach-Object { $_.BaseName -replace '^[^-]+-', '' }) -join ', '))
        Write-TaskLog "Ablage: $target"
        Write-TaskLog 'HINWEIS: Die Dateien enthalten die WLAN-Kennwörter im Klartext – nach dem Zurückspielen beim Kunden löschen (das Zurückspielen bietet es an).'
        return
    }
    if (-not (Test-Path -LiteralPath $Folder -PathType Container)) { throw "Sicherungsordner nicht gefunden: $Folder" }
    $files = @(Get-ChildItem -LiteralPath $Folder -Filter '*.xml' -File -ErrorAction SilentlyContinue)
    if (-not $files.Count) { throw "Im Ordner liegen keine WLAN-Profile (*.xml): $Folder" }
    Write-TaskLog ('Zurückspielen aus {0} ({1} Profil(e))' -f $Folder, $files.Count)
    $interfaceCode = Invoke-NativeCommand $netsh @('wlan', 'show', 'interfaces') 'netsh WLAN-Schnittstellen' -NoIssue
    $ok = 0; $failed = 0
    foreach ($file in $files) {
        $code = Invoke-NativeCommand $netsh @('wlan', 'add', 'profile', ('filename=' + $file.FullName), 'user=all') ('Import ' + $file.Name) -NoIssue
        if ($code -eq 0) { $ok++ } else { $failed++ }
    }
    Write-TaskLog ('WLAN-Profile importiert: {0}, Fehler: {1}' -f $ok, $failed)
    if ($failed) {
        if (-not $ok -and $interfaceCode -ne 0) { Add-TaskIssue 'Keine WLAN-Schnittstelle gefunden: zuerst den WLAN-Treiber installieren bzw. den WLAN-Dienst starten und das Zurückspielen wiederholen. Die Sicherung bleibt erhalten.' }
        else { Add-TaskIssue ('{0} WLAN-Profil(e) konnten nicht importiert werden – Meldungen im Protokoll beachten. Die Sicherung bleibt erhalten.' -f $failed) }
        return
    }
    if ($opts -contains 'delete') {
        try {
            # Ältere Sicherungen lagen ohne Unterordner direkt in der Ablage: dann nur die XML-Dateien löschen.
            if ((Split-Path -Leaf $Folder.TrimEnd('\')) -ieq 'WLAN-Profile') { $files | Remove-Item -Force -ErrorAction Stop }
            else { Remove-Item -LiteralPath $Folder -Recurse -Force -ErrorAction Stop }
            Write-TaskLog "WLAN-Profile: Sicherung gelöscht (Kennwörter im Klartext): $Folder"
        } catch { Add-TaskIssue ('Sicherung konnte nicht gelöscht werden: {0} – bitte von Hand löschen (Kennwörter im Klartext).' -f $_.Exception.Message) }
    } else { Write-TaskLog 'HINWEIS: Die Sicherung bleibt erhalten – sie enthält die WLAN-Kennwörter im Klartext.' }
}

# ---------------------------------------------------------------------------
# Programme aktualisieren (winget) – 
# Suche: "winget upgrade" (Textausgabe, Spalten über die Kopfzeile). Fernwartungsprogramme werden nicht angezeigt.
# ---------------------------------------------------------------------------
$script:WingetHiddenIds = '(?i)TeamViewer|AnyDesk|RustDesk|Splashtop|RealVNC|TightVNC|UltraVNC|Remote ?Utilities|LogMeIn|ScreenConnect|ConnectWise'
# Kit 2.05 (aus dem Python-Kit 2.1): installierte Version, die winget nicht erkennt ("Unknown"/"< 1.0")
$script:WingetUnknownVersion = '(?i)^(unknown|unbekannt|<)'
# Programme, die sich selbst aktualisieren (bzw. über Windows Update/Hersteller-Werkzeug) – erscheinen nicht in der Liste
# "Programme ohne winget-Update". Gleiche Liste wie kit_data.SELF_UPDATING im Python-Kit (Platzhalter * wie -like).
$script:SelfUpdatingPrograms = @(
    'Google Chrome*', 'Mozilla Firefox*', 'Mozilla Maintenance Service*', 'Mozilla Thunderbird*', 'Microsoft Edge*', 'Brave*', 'Opera*',
    'Vivaldi*', 'Discord*', 'Spotify*', 'Zoom*', 'Microsoft Teams*', 'Microsoft OneDrive*', 'Dropbox*', 'IONOS HiDrive*', 'Steam*',
    'Epic Games Launcher*', 'Ubisoft Connect*', 'EA app*', 'GOG GALAXY*', 'Battle.net*', 'Meta Horizon*', 'World of Tanks*',
    'World of Warships*', 'Oculus*', 'WhatsApp*', 'Signal*', 'Telegram*', 'Skype*', 'TeamViewer*', 'AnyDesk*', 'Adobe Acrobat*',
    'Adobe Creative Cloud*', 'Logitech G HUB*', 'Logi Options*', 'SteelSeries*', 'Razer Synapse*', 'Corsair iCUE*', 'NZXT CAM*',
    'Visual Studio Code*', 'Microsoft Visual Studio*', 'Python Launcher*', 'Git*',
    'Microsoft Office*', 'Microsoft 365*', 'Microsoft Update Health Tools*', 'Microsoft Windows Application Compatibility*',
    'Microsoft Visual C++*', 'Microsoft .NET*', 'Microsoft Edge WebView2*', 'Windows PC Health Check*', 'Windows-PC-Integritätsprüfung*',
    'Microsoft GameInput*', 'Update for *', 'Xbox*', 'Copilot*', 'Microsoft Copilot*', 'Fotos*', 'Microsoft Fotos*', 'Microsoft Photos*',
    '* Treiber*', '* Driver*', '*Grafiktreiber*', '*HD-Audiotreiber*', 'NVIDIA*', 'AMD *', 'Intel*', 'Realtek*', 'Micron*',
    'Samsung Magician*', 'Lenovo*', 'Dell *', 'HP *', 'ASUS*', 'MSI Center*', 'Brother*', 'Canon*', 'Epson*', '*Anti-Cheat*', 'Denuvo*',
    'Easy Anti-Cheat*', 'BattlEye*', 'System-Service-Kit*', 'Systemwartung*', 'Wartungsprogramm*', 'Datensicherung*'
)
# Spiele (Installationsort/Deinstallationsbefehl) haben eigene Launcher und erscheinen ebenfalls nicht
$script:GameLocations = '(?i)\\steamapps\\|\\Steam\\|Epic Games|EpicGamesLauncher|Ubisoft|\\EA Games\\|Electronic Arts|GOG Galaxy|\\GOG Games\\|Battle\.net|Riot Games|Wargaming|\\Oculus\\Software\\|\\Meta Horizon\\|steam://'

function Get-WingetPath {
    $command = Get-Command winget.exe -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($command) { return $command.Source }
    $local = Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\winget.exe'
    if (Test-Path -LiteralPath $local) { return $local }
    $dir = Get-ChildItem -LiteralPath (Join-Path $env:ProgramFiles 'WindowsApps') -Filter 'Microsoft.DesktopAppInstaller_*_x64__8wekyb3d8bbwe' -Directory -ErrorAction SilentlyContinue | Sort-Object Name -Descending | Select-Object -First 1
    if ($dir -and (Test-Path -LiteralPath (Join-Path $dir.FullName 'winget.exe'))) { return (Join-Path $dir.FullName 'winget.exe') }
    return $null
}

function Invoke-WingetCommand {
    # Startet winget unsichtbar; Rückgabe @{Code;Lines}. Fortschrittsanzeigen (\r, Spinner) werden entfernt.
    param([string]$Arguments, [int]$TimeoutSeconds = 180)
    $winget = Get-WingetPath
    if (-not $winget) { throw 'winget (App-Installer) ist auf diesem PC nicht vorhanden. Abhilfe: Microsoft Store > "App-Installer" aktualisieren bzw. installieren.' }
    $psi = New-Object Diagnostics.ProcessStartInfo $winget
    $psi.Arguments = $Arguments; $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = [Text.Encoding]::UTF8; $psi.StandardErrorEncoding = [Text.Encoding]::UTF8
    $process = [Diagnostics.Process]::Start($psi)
    $outTask = $process.StandardOutput.ReadToEndAsync(); $errTask = $process.StandardError.ReadToEndAsync()
    if (-not $process.WaitForExit($TimeoutSeconds * 1000)) { try { $process.Kill() } catch {}; throw ("winget hat nach {0} Minuten nicht geantwortet und wurde beendet." -f [Math]::Round($TimeoutSeconds / 60)) }
    $process.WaitForExit()
    $text = $outTask.Result + "`n" + $errTask.Result
    $lines = @($text -split "`n" | ForEach-Object { $l = $_.TrimEnd("`r"); $l = ($l -split "`r")[-1]; $l -replace '[\x08]', '' } | Where-Object { $_ -match '\S' -and $_ -notmatch '^\s*[-\\|/]\s*$' -and $_ -notmatch '[█▒]' })
    return @{ Code = $process.ExitCode; Lines = $lines }
}

function ConvertFrom-WingetTable {
    # Erste Tabelle der winget-Ausgabe (Kopfzeile + Strichlinie) in Objekte: Name, Id, Version, Available, Source.
    # MinEnd: Spalte, die jede Zeile erreichen muss (3 = Verfügbar bei 'upgrade'; 2 = Version bei 'list', dort fehlt Verfügbar meist).
    param([string[]]$Lines, [int]$MinEnd = 3)
    $dash = -1
    for ($i = 1; $i -lt $Lines.Count; $i++) { if ($Lines[$i] -match '^-{20,}\s*$') { $dash = $i; break } }
    if ($dash -lt 1) { return @() }
    $heads = @([regex]::Matches($Lines[$dash - 1], '\S+'))
    $starts = @($heads | ForEach-Object { $_.Index })
    if ($starts.Count -lt 4) { return @() }
    # Spalten über die Überschrift zuordnen: bei 'winget list' fehlt "Verfügbar", wenn kein Update bekannt ist (sonst landete
    # die Quelle in Available). Unbekannte Sprache -> feste Reihenfolge wie bisher.
    $availCol = $null; $srcCol = $null
    for ($h = 0; $h -lt $heads.Count; $h++) {
        if ($null -eq $availCol -and $heads[$h].Value -match '^(?i)(verf|avail)') { $availCol = $h }
        if ($null -eq $srcCol -and $heads[$h].Value -match '^(?i)(quelle|source)') { $srcCol = $h }
    }
    if ($null -eq $availCol -and $null -eq $srcCol) { $availCol = 3; if ($starts.Count -gt 4) { $srcCol = 4 } }
    $result = @()
    for ($i = $dash + 1; $i -lt $Lines.Count; $i++) {
        $line = $Lines[$i]
        if ($line.Length -lt $starts[$MinEnd] -or $line -match '^\d+ (Aktualisierung|upgrade|package)') { break }
        $cell = { param($n) if ($starts[$n] -ge $line.Length) { return '' }; $end = if ($n + 1 -lt $starts.Count) { [Math]::Min($starts[$n + 1], $line.Length) } else { $line.Length }; return $line.Substring($starts[$n], $end - $starts[$n]).Trim() }
        $item = [pscustomobject]@{ Name = (& $cell 0); Id = (& $cell 1); Version = (& $cell 2)
            Available = $(if ($null -ne $availCol) { & $cell $availCol } else { '' }); Source = $(if ($null -ne $srcCol) { & $cell $srcCol } else { '' }) }
        # ARP-Kennungen (Programme ohne winget-Paket) enthalten oft Leerzeichen: ARP\Machine\X86\Adobe Photoshop CS2 - {…}
        if ($item.Id -and ($item.Id.StartsWith('ARP\') -or $item.Id -notmatch '\s')) { $result += $item }
    }
    return $result
}

function Get-WingetUpgrades {
    # Installierte Programme mit verfügbarem Update (ohne Fernwartungsprogramme).
    # --include-unknown: auch Programme, deren installierte Version winget nicht erkennt (Kennzeichen "Unknown").
    $run = Invoke-WingetCommand -Arguments 'upgrade --include-unknown --accept-source-agreements --disable-interactivity' -TimeoutSeconds 180
    return @(ConvertFrom-WingetTable -Lines $run.Lines | Where-Object { $_.Id -notmatch $script:WingetHiddenIds -and $_.Name -notmatch $script:WingetHiddenIds })
}

function Get-UninstallEntryForWinget {
    # winget-Id ARP\Machine|User\X64|X86\<Schlüssel> -> Werte des Deinstallationseintrags (leer, wenn nicht lesbar).
    param([string]$ArpId)
    if ($ArpId -notmatch '^ARP\\(Machine|User)\\(X64|X86)\\(.+)$') { return @{} }
    $hive = if ($Matches[1] -eq 'User') { 'HKCU:' } else { 'HKLM:' }
    $wow = if ($Matches[1] -eq 'Machine' -and $Matches[2] -eq 'X86') { '\WOW6432Node' } else { '' }
    $out = @{}
    try {
        $key = Get-ItemProperty -LiteralPath ('{0}\SOFTWARE{1}\Microsoft\Windows\CurrentVersion\Uninstall\{2}' -f $hive, $wow, $Matches[3]) -ErrorAction Stop
        foreach ($n in 'InstallLocation', 'UninstallString', 'DisplayIcon', 'SystemComponent', 'ParentKeyName') { if ($null -ne $key.$n) { $out[$n] = $key.$n } }
    } catch {}
    return $out
}

function Get-UnmanagedPrograms {
    # Klassische Programme, die winget nicht kennt und die sich nicht erkennbar selbst aktualisieren: Objekte Name, Version.
    # Ausnahmen: $script:SelfUpdatingPrograms und Spiele ($script:GameLocations). Store-Apps aktualisiert der Microsoft Store.
    $run = Invoke-WingetCommand -Arguments 'list --accept-source-agreements --disable-interactivity' -TimeoutSeconds 180
    $found = @{}
    foreach ($item in @(ConvertFrom-WingetTable -Lines $run.Lines -MinEnd 2)) {
        $name = $item.Name.Trim('"')
        if ($item.Source -or -not $item.Id.StartsWith('ARP\')) { continue }
        if (@($script:SelfUpdatingPrograms | Where-Object { $name -like $_ }).Count) { continue }
        $u = Get-UninstallEntryForWinget -ArpId $item.Id
        if ($u['SystemComponent'] -eq 1 -or $u['ParentKeyName']) { continue }
        if ((@('InstallLocation', 'UninstallString', 'DisplayIcon') | ForEach-Object { [string]$u[$_] }) -join ' ' -match $script:GameLocations) { continue }
        $found[$name] = if ($item.Version -match $script:WingetUnknownVersion) { '' } else { $item.Version }
    }
    return @($found.Keys | Sort-Object | ForEach-Object { [pscustomobject]@{ Name = $_; Version = $found[$_] } })
}

function Get-WingetResultText {
    param([int]$Code)
    switch ($Code) {
        0 { return 'aktualisiert' }
        -1978335189 { return 'kein passendes Update (bereits aktuell bzw. nicht anwendbar)' }      # 0x8A15002B
        -1978335212 { return 'Paket nicht gefunden' }                                               # 0x8A150014
        -1978334975 { return 'Programm läuft noch – bitte schließen und erneut versuchen' }          # 0x8A150101
        -1978334974 { return 'Installation läuft bereits (anderes Setup aktiv)' }                    # 0x8A150102
        -1978334971 { return 'Datenträger voll' }                                                    # 0x8A150105
        -1978334967 { return 'Neustart erforderlich, um die Installation abzuschließen' }            # 0x8A150109
        -1978334966 { return 'Neustart vor der Installation erforderlich' }                          # 0x8A15010A
        3010 { return 'aktualisiert – Neustart erforderlich' }
        default { return ('Fehler 0x{0:X8}' -f $Code) }
    }
}

function Invoke-ProgramUpdates {
    param([string]$IdList)
    $ids = @($IdList -split ',' | Where-Object { $_ -and $_ -notmatch $script:WingetHiddenIds })
    if (-not $ids.Count) { throw 'Keine Programme ausgewählt.' }
    if (Test-SafeMode) { throw 'Im abgesicherten Modus funktioniert winget nicht zuverlässig. Windows normal starten und erneut versuchen.' }
    Write-TaskLog ("Programme aktualisieren (winget): {0} Programm(e) ausgewählt." -f $ids.Count)
    New-SafetyRestorePoint -Description 'System-Service-Kit: vor Programm-Updates' -EnableProtection:$EnableSystemProtection
    $ok = 0; $reboot = $false
    foreach ($id in $ids) {
        Write-TaskLog ("Aktualisiere {0} … (Download und Installation, je nach Programm 1–15 Minuten)" -f $id)
        try {
            $run = Invoke-WingetCommand -Arguments ('upgrade --id "{0}" --exact --silent --include-unknown --accept-package-agreements --accept-source-agreements --disable-interactivity' -f $id) -TimeoutSeconds 1800
            $text = Get-WingetResultText $run.Code
            foreach ($l in @($run.Lines | Select-Object -Last 4)) { Write-TaskLog ("  winget: {0}" -f $l.Trim()) }
            Write-TaskLog ("Programm-Update: {0} – {1}" -f $id, $text)
            if ($run.Code -in 0, 3010) { $ok++ } elseif ($run.Code -ne -1978335189) { Add-TaskIssue ("Programm nicht aktualisiert: {0} ({1})" -f $id, $text) }
            if ($run.Code -in 3010, -1978334967, -1978334966) { $reboot = $true }
        } catch { Add-TaskIssue ("Programm nicht aktualisiert: {0} ({1})" -f $id, $_.Exception.Message) }
    }
    Write-TaskLog ("Programme aktualisiert: {0} von {1}." -f $ok, $ids.Count)
    if ($reboot) { Write-TaskLog 'Neustart erforderlich, um die Updates abzuschließen.' }
    # Programme, die winget nicht kennt und die sich nicht selbst aktualisieren: nur auflisten (Kit 2.05)
    $manual = @()
    try { $manual = @(Get-UnmanagedPrograms) } catch { Write-TaskLog ("Programme ohne winget: nicht ermittelbar ({0})" -f $_.Exception.Message) }
    if ($manual.Count) {
        Write-TaskLog ("Programme ohne winget-Update ({0}) – im Programm selbst bzw. beim Hersteller prüfen:" -f $manual.Count)
        foreach ($m in $manual) { Write-TaskLog ("  {0}{1}" -f $m.Name, $(if ($m.Version) { "  ($($m.Version))" } else { '' })) }
        $names = (@($manual | Select-Object -First 8 | ForEach-Object { $_.Name }) -join ', ') + $(if ($manual.Count -gt 8) { " und $($manual.Count - 8) weitere" } else { '' })
        Write-TaskLog ("EMPFEHLUNG: Programme ohne automatische Updates im Programm selbst bzw. auf der Herstellerseite aktualisieren: {0}." -f $names)
    }
}

# ---------------------------------------------------------------------------
# Netzwerk prüfen und zurücksetzen (Kit 2.00,, Fall z. B. Google lässt sich aufrufen und anpingen,
# andere Webseiten laufen in eine Zeitüberschreitung). Typische Ursachen für dieses Bild:
#  - MTU-"Schwarzes Loch": große Pakete gehen verloren; Google begrenzt die Paketgröße selbst bzw. nutzt QUIC (UDP) -> geht.
#  - Reste deinstallierter Virenschutzprogramme (WFP-/NDIS-Filtertreiber), fremde Winsock-Einträge (LSP),
#    Proxy-/PAC-Einträge von Werbeprogrammen, Umleitungen in der hosts-Datei, VPN-Adapter, gesperrte ausgehende Firewall.
# Prüfung ändert nichts; Behebung nur für ausgewählte Teile (Option 'fix,<teil>,…'), vorher Wiederherstellungspunkt.
# ---------------------------------------------------------------------------
$script:NetTestHosts = @('www.google.com', 'www.microsoft.com', 'de.wikipedia.org', 'www.amazon.de', 'www.heise.de', 'www.t-online.de')
# Netzwerk-Filtertreiber von Virenschutzprogrammen (Dienstname -> Hersteller). Reihenfolge wichtig: Avira (avgntflt) vor AVG.
$script:NetFilterDriverVendors = @(
    @('^(avnetflt|avipbb|avgntflt|avkmgr)$', 'Avira'),
    @('^asw', 'Avast'),
    @('^avg', 'AVG'),
    @('^(mfe|mfen)', 'McAfee'),
    @('^(SymNetS|SymEvnt|SymEvent|BHDrvx64|IDSVia64|eeCtrl|SRTSP|SRTSPX)', 'Norton'),
    @('^(kl(if|wfp|wtp|tdi|im6|flt|hk|backupflt|dsk|pd)|kneps)$', 'Kaspersky'),
    @('^(bdfwfpf|bdfndisf|gzflt|trufos|bdvedisk|bdsandbox|bddci|atc)$', 'Bitdefender'),
    @('^(epfw|epfwwfp|eamonm|ehdrv|edevmon|ekbdflt)', 'ESET'),
    @('^(gdwfp|GDBehave|HookCentre|MiniIcpt|PktIcpt|GDMnIcpt|GDPkIcpt)', 'G DATA'),
    @('^tm(wfp|eevw|comm|actmon|evtmgr|ebc|usa|nciesc|lwf|tdi)', 'Trend Micro'),
    @('^fs(ni|bts|dfw|elam|ulnet|ulprot|ulgk)', 'F-Secure'),
    @('^(SophosNtpUrlFilter|sntp|savonaccess|hmpalert)', 'Sophos'),
    @('^(PSINAflt|PSINProt|PSINFile|PSKMAD)', 'Panda'),
    @('^(mbae|mbam(chameleon|swissarmy|elam)|mwac|farflt|ESProtectionDriver)', 'Malwarebytes'),
    @('^(cmdguard|cmdhlp|inspect)$', 'Comodo'),
    @('^(WRkrn|WRCore|wrUrlFlt)', 'Webroot'),
    @('^(vsdatant|ISWKL)$', 'ZoneAlarm')
)

function Get-NetInstalledNames {
    # Anzeigenamen aller installierten Programme (Uninstall 64/32 Bit + Virenschutz laut Sicherheitscenter), für den Herstellerabgleich.
    $names = New-Object 'System.Collections.Generic.List[string]'
    foreach ($path in 'SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall', 'SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall') {
        $key = $null; try { $key = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($path) } catch {}
        if (-not $key) { continue }
        try { foreach ($sub in $key.GetSubKeyNames()) { try { $k = $key.OpenSubKey($sub); $n = [string]$k.GetValue('DisplayName'); $k.Close(); if ($n) { [void]$names.Add($n) } } catch {} } } finally { $key.Close() }
    }
    try { foreach ($av in @(Get-CimInstance -Namespace 'root/SecurityCenter2' -ClassName AntiVirusProduct -ErrorAction Stop)) { [void]$names.Add([string]$av.displayName) } } catch {}
    return $names.ToArray()
}

function Get-NetActiveInterface {
    # Adapter der Standardroute mit der kleinsten Metrik (IPv4). $null = keine Standardroute.
    $best = $null; $bestMetric = [int]::MaxValue
    foreach ($r in @(Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue | Where-Object { $_.NextHop -and $_.NextHop -ne '0.0.0.0' })) {
        $ifMetric = 0; try { $ifMetric = [int](Get-NetIPInterface -InterfaceIndex $r.InterfaceIndex -AddressFamily IPv4 -ErrorAction Stop).InterfaceMetric } catch {}
        $metric = [int]$r.RouteMetric + $ifMetric
        if ($metric -lt $bestMetric) { $bestMetric = $metric; $best = $r }
    }
    if (-not $best) { return $null }
    $adapter = Get-NetAdapter -InterfaceIndex $best.InterfaceIndex -ErrorAction SilentlyContinue
    $ipIf = Get-NetIPInterface -InterfaceIndex $best.InterfaceIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue
    $ip = @(Get-NetIPAddress -InterfaceIndex $best.InterfaceIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue | Select-Object -First 1)
    $dns = @(); try { $dns = @((Get-DnsClientServerAddress -InterfaceIndex $best.InterfaceIndex -AddressFamily IPv4 -ErrorAction Stop).ServerAddresses) } catch {}
    return [pscustomobject]@{
        Index = [int]$best.InterfaceIndex; Alias = [string]$best.InterfaceAlias
        Description = $(if ($adapter) { [string]$adapter.InterfaceDescription } else { '' }); Speed = $(if ($adapter) { [string]$adapter.LinkSpeed } else { '' })
        Gateway = [string]$best.NextHop; Mtu = $(if ($ipIf) { [int]$ipIf.NlMtu } else { 0 }); Dhcp = $(if ($ipIf) { [string]$ipIf.Dhcp } else { '' })
        IPv4 = $(if ($ip.Count) { '{0}/{1}' -f $ip[0].IPAddress, $ip[0].PrefixLength } else { '' }); Dns = $dns
    }
}

function Resolve-NetHost {
    param([string]$HostName, [string]$Server)
    $sw = [Diagnostics.Stopwatch]::StartNew()
    try {
        $p = @{ Name = $HostName; Type = 'A'; DnsOnly = $true; QuickTimeout = $true; ErrorAction = 'Stop' }
        if ($Server) { $p.Server = $Server }
        $ips = @(Resolve-DnsName @p | Where-Object { $_.Type -eq 'A' } | ForEach-Object { [string]$_.IPAddress })
        return [pscustomobject]@{ Ok = ($ips.Count -gt 0); Ips = $ips; Ms = [int]$sw.ElapsedMilliseconds; Error = $(if ($ips.Count) { '' } else { 'keine IPv4-Adresse' }) }
    } catch { return [pscustomobject]@{ Ok = $false; Ips = @(); Ms = [int]$sw.ElapsedMilliseconds; Error = $_.Exception.Message } }
}

function Test-NetTcp {
    param([string]$Address, [int]$Port = 443, [int]$TimeoutMs = 4000)
    $family = if ($Address -match ':') { [Net.Sockets.AddressFamily]::InterNetworkV6 } else { [Net.Sockets.AddressFamily]::InterNetwork }
    $client = [Net.Sockets.TcpClient]::new($family)
    try {
        $ar = $client.BeginConnect($Address, $Port, $null, $null)
        if (-not $ar.AsyncWaitHandle.WaitOne($TimeoutMs)) { return $false }
        $client.EndConnect($ar); return $true
    } catch { return $false } finally { $client.Close() }
}

function Test-NetHttps {
    # Ruft https://<Host>/ ab und liest bis 64 KB (große Pakete -> zeigt MTU-Probleme). Ohne -UseProxy direkt (ohne Proxy).
    param([string]$HostName, [int]$TimeoutMs = 9000, [switch]$UseProxy)
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 -bor [Net.SecurityProtocolType]12288 } catch { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 }
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $res = [pscustomobject]@{ Host = $HostName; Ok = $false; Kind = ''; Ms = 0; Text = ''; Date = $null }
    $resp = $null
    try {
        $req = [Net.HttpWebRequest]::Create("https://$HostName/")
        $req.Method = 'GET'; $req.Timeout = $TimeoutMs; $req.ReadWriteTimeout = $TimeoutMs; $req.KeepAlive = $false; $req.AllowAutoRedirect = $false
        $req.UserAgent = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) System-Service-Kit'; $req.ConnectionGroupName = [guid]::NewGuid().ToString('N')
        if (-not $UseProxy) { $req.Proxy = $null }
        try { $resp = $req.GetResponse() } catch [Net.WebException] { if ($_.Exception.Response) { $resp = $_.Exception.Response } else { throw } }
        $stream = $resp.GetResponseStream(); $buffer = [byte[]]::new(16384); $total = 0
        while ($total -lt 65536) { $n = $stream.Read($buffer, 0, $buffer.Length); if ($n -le 0) { break }; $total += $n }
        $res.Ok = $true; $res.Kind = 'OK'; $res.Text = ('HTTP {0}, {1} KB' -f [int]$resp.StatusCode, [Math]::Round($total / 1KB))
        try { $d = [string]$resp.Headers['Date']; if ($d) { $res.Date = [datetime]::Parse($d, [Globalization.CultureInfo]::InvariantCulture).ToUniversalTime() } } catch {}
    } catch {
        $err = $_; $we = $null
        if ($err.Exception -is [Net.WebException]) { $we = $err.Exception } elseif ($err.Exception.InnerException -is [Net.WebException]) { $we = $err.Exception.InnerException }
        $status = if ($we) { [string]$we.Status } else { '' }
        $message = [string]$err.Exception.Message; if ($err.Exception.InnerException) { $message = [string]$err.Exception.InnerException.Message }
        $res.Kind = if ($status -match 'Timeout' -or $message -match 'Zeitlimit|Zeitüberschreitung|timed out|time ?out') { 'Zeitüberschreitung' }
                    elseif ($status -match 'NameResolution') { 'DNS-Fehler' }
                    elseif ($status -match 'ProxyNameResolution|RequestProhibitedByProxy') { 'Proxy-Fehler' }
                    elseif ($status -match 'TrustFailure|SecureChannelFailure') { 'TLS/Zertifikat' }
                    elseif ($status -match 'ConnectFailure') { 'Verbindung abgelehnt' }
                    elseif ($status -match 'ReceiveFailure|KeepAliveFailure|ConnectionClosed') { 'Verbindung abgebrochen' }
                    else { 'Fehler' }
        $res.Text = $message
    } finally { if ($resp) { try { $resp.Close() } catch {} } }
    $res.Ms = [int]$sw.ElapsedMilliseconds
    return $res
}

function Get-NetPathMtu {
    # Größtes Paket, das mit "nicht fragmentieren" ans Ziel kommt (+28 Byte IP/ICMP-Kopf). $null = Ziel antwortet nicht auf Ping.
    param([string]$Target = '8.8.8.8')
    $ping = [Net.NetworkInformation.Ping]::new(); $options = [Net.NetworkInformation.PingOptions]::new(64, $true)
    $send = { param($size) for ($try = 1; $try -le 2; $try++) { try { if ($ping.Send($Target, 1200, [byte[]]::new($size), $options).Status -eq 'Success') { return $true } } catch {} }; return $false }
    try {
        if (-not (& $send 32)) { return $null }
        if (& $send 1472) { return 1500 }
        $lo = 32; $hi = 1472
        while ($hi - $lo -gt 1) { $mid = [int][Math]::Floor(($lo + $hi) / 2); if (& $send $mid) { $lo = $mid } else { $hi = $mid } }
        return ($lo + 28)
    } finally { $ping.Dispose() }
}

function Get-NetProxyState {
    # Proxy des angemeldeten Benutzers (Internetoptionen) und des Systems (WinHTTP).
    param([string]$UserSid)
    $state = [pscustomobject]@{ UserProxy = ''; UserProxyEnabled = $false; AutoConfigUrl = ''; WinHttp = ''; EnvProxy = '' }
    if ($UserSid) {
        $key = $null; try { $key = [Microsoft.Win32.Registry]::Users.OpenSubKey("$UserSid\Software\Microsoft\Windows\CurrentVersion\Internet Settings") } catch {}
        if ($key) { try { $state.UserProxyEnabled = ([int]$key.GetValue('ProxyEnable', 0) -eq 1); $state.UserProxy = [string]$key.GetValue('ProxyServer', ''); $state.AutoConfigUrl = [string]$key.GetValue('AutoConfigURL', '') } finally { $key.Close() } }
    }
    try {
        $lines = @(& (Join-Path $env:WINDIR 'System32\netsh.exe') winhttp show proxy 2>$null)
        $text = ($lines -join ' ')
        $blob = $null; try { $blob = [byte[]](Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Internet Settings\Connections' -Name WinHttpSettings -ErrorAction Stop).WinHttpSettings } catch {}
        if ((Test-WinHttpProxySet $blob) -and $text -notmatch 'Direct ?access|Direkter Zugriff|Direktzugriff|kein Proxyserver|no proxy server') { $state.WinHttp = (($lines | Where-Object { $_ -match '(Proxy-?Server|Proxy Server)' }) -join ' ').Trim(); if (-not $state.WinHttp) { $state.WinHttp = $text.Trim() } }
    } catch {}
    foreach ($n in 'HTTPS_PROXY', 'HTTP_PROXY', 'ALL_PROXY') { $v = [Environment]::GetEnvironmentVariable($n, 'Machine'); if ($v) { $state.EnvProxy = "$n=$v"; break } }
    return $state
}

function Get-NetHostsEntries {
    $file = Join-Path $env:WINDIR 'System32\drivers\etc\hosts'
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { return @() }
    try { $lines = [IO.File]::ReadAllLines($file) } catch { return @() }
    return @($lines | ForEach-Object { ($_ -replace '#.*$', '').Trim() } | Where-Object { $_ -and $_ -notmatch '^(127\.0\.0\.1|::1|0\.0\.0\.0)\s+localhost\s*$' })
}

function Get-NetWinsockProviders {
    # Winsock-Katalog (Protokoll- und Namensraum-Anbieter). Fremd = nicht von Microsoft oder Datei fehlt (dann ist der Katalog defekt).
    $paths = @{}
    foreach ($cat in 'Catalog_Entries64', 'Catalog_Entries') {
        foreach ($entry in @(Get-ChildItem -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Services\WinSock2\Parameters\Protocol_Catalog9\$cat" -ErrorAction SilentlyContinue)) {
            try { $bytes = [byte[]](Get-ItemProperty -LiteralPath $entry.PSPath -Name PackedCatalogItem -ErrorAction Stop).PackedCatalogItem; $end = [Array]::IndexOf($bytes, [byte]0); if ($end -lt 0) { $end = [Math]::Min($bytes.Length, 260) }; $p = [Text.Encoding]::Default.GetString($bytes, 0, $end).Trim(); if ($p) { $paths[$p.ToLowerInvariant()] = $p } } catch {}
        }
        foreach ($entry in @(Get-ChildItem -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Services\WinSock2\Parameters\NameSpace_Catalog5\$cat" -ErrorAction SilentlyContinue)) {
            try { $p = [string](Get-ItemProperty -LiteralPath $entry.PSPath -Name LibraryPath -ErrorAction Stop).LibraryPath; if ($p) { $paths[$p.ToLowerInvariant()] = $p } } catch {}
        }
    }
    return @(foreach ($p in $paths.Values) {
        $full = [Environment]::ExpandEnvironmentVariables($p); $exists = Test-Path -LiteralPath $full -PathType Leaf; $company = ''
        if ($exists) { try { $company = [string][Diagnostics.FileVersionInfo]::GetVersionInfo($full).CompanyName } catch {} }
        [pscustomobject]@{ Path = $p; Exists = $exists; Company = $company; Foreign = ((-not $exists) -or $company -notmatch 'Microsoft') }
    })
}

function Get-NetFilterDrivers {
    # Netzwerk-/Webfilter-Treiber von Virenschutzprogrammen; Leftover = Hersteller nicht (mehr) installiert.
    $installed = @(Get-NetInstalledNames)
    $result = @()
    foreach ($driver in @(Get-CimInstance -ClassName Win32_SystemDriver -ErrorAction SilentlyContinue)) {
        if ($driver.StartMode -eq 'Disabled') { continue }
        foreach ($entry in $script:NetFilterDriverVendors) {
            if ([string]$driver.Name -notmatch $entry[0]) { continue }
            $vendor = $entry[1]
            $vendorPattern = switch ($vendor) { 'Norton' { 'Norton|Symantec' } 'ZoneAlarm' { 'ZoneAlarm|Check Point' } default { [regex]::Escape($vendor) } }
            $present = @($installed | Where-Object { $_ -match $vendorPattern -and $_ -notmatch 'TuneUp|Cleanup|Driver Updater|Secure Browser|WebAdvisor|Safe Web|Browser' }).Count -gt 0
            $result += [pscustomobject]@{ Name = [string]$driver.Name; Vendor = $vendor; State = [string]$driver.State; Installed = $present; Path = [string]$driver.PathName }
            break
        }
    }
    return $result
}

function Get-NetForeignBindings {
    param([string]$Alias)
    if (-not $Alias) { return @() }
    return @(Get-NetAdapterBinding -Name $Alias -ErrorAction SilentlyContinue | Where-Object { $_.Enabled -and [string]$_.ComponentID -notmatch '^ms_' } | ForEach-Object { [pscustomobject]@{ Id = [string]$_.ComponentID; Name = [string]$_.DisplayName } })
}

function Get-NetQuickState {
    # Schnelle Vorprüfung (Sekunden, ändert nichts) – für die Auswahlseite der Behebung und als Teil der Prüfung.
    param([string]$UserSid)
    $active = Get-NetActiveInterface
    $autotuning = ''; try { $autotuning = [string](Get-NetTCPSetting -SettingName Internet -ErrorAction Stop).AutoTuningLevelLocal } catch {}
    $vpn = @(Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Up' -and ([string]$_.InterfaceDescription + ' ' + [string]$_.Name) -match 'VPN|TAP-|WireGuard|Wintun|OpenVPN|Fortinet|AnyConnect|NordLynx|ZeroTier|Hamachi|Tunnel|Proton|Surfshark|Cyberghost|hide\.me|Secure ?Line' } | ForEach-Object { [string]$_.InterfaceDescription })
    $outBlock = @(); try { $outBlock = @(Get-NetFirewallProfile -ErrorAction Stop | Where-Object { $_.Enabled -and [string]$_.DefaultOutboundAction -eq 'Block' } | ForEach-Object { [string]$_.Name }) } catch {}
    return [pscustomobject]@{
        Active = $active; Proxy = (Get-NetProxyState -UserSid $UserSid); Hosts = @(Get-NetHostsEntries)
        Winsock = @(Get-NetWinsockProviders | Where-Object { $_.Foreign }); Drivers = @(Get-NetFilterDrivers)
        Bindings = @(Get-NetForeignBindings -Alias $(if ($active) { $active.Alias } else { '' })); AutoTuning = $autotuning; Vpn = $vpn; OutboundBlock = $outBlock
    }
}

function Get-NetWheaDevices {
    # Korrigierte PCIe-Hardwarefehler (WHEA-Logger 17) dem Gerät zuordnen und prüfen, ob ein Netzwerkadapter betroffen ist –
    # direkt oder über seinen PCIe-Anschluss (übergeordnetes Gerät). Gleiche Anschluss-IDs gibt es mehrfach (z. B. AMD-Switchports)
    # -> Bus:Gerät:Funktion aus dem Ereignis eingrenzen; hängen am Anschluss weitere Geräte, gilt die Zuordnung als nicht eindeutig
    # (Relation 'Gemeinsam', keine Empfehlung). -TestRecords nur für Tests (Time, Text, Data).
    param([int]$Days = 30, [object[]]$TestRecords)
    $records = @()
    if ($TestRecords) { $records = @($TestRecords) }
    else {
        $events = @(); try { $events = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WHEA-Logger'; Id = 17; StartTime = (Get-Date).AddDays(-$Days) } -ErrorAction Stop) } catch {}
        foreach ($ev in $events) {
            $text = ''; $data = @{}
            try { $x = [xml]$ev.ToXml(); $text = $x.OuterXml; foreach ($d in @($x.Event.EventData.Data)) { if ($d.Name) { $data[[string]$d.Name] = [string]$d.'#text' } } } catch {}
            try { $text += ' ' + [string]$ev.Message } catch {}
            $records += [pscustomobject]@{ Time = $ev.TimeCreated; Text = $text; Data = $data }
        }
    }
    if (-not $records.Count) { return @() }
    $hex = { param($v) try { [Convert]::ToInt32(([string]$v -replace '^0x', ''), 16) } catch { $null } }
    $groups = @{}
    foreach ($r in $records) {
        $ids = @(); $d = $r.Data
        foreach ($m in [regex]::Matches([string]$r.Text, '(?i)VEN_([0-9a-f]{4})&DEV_([0-9a-f]{4})')) { $ids += ('{0}&{1}' -f $m.Groups[1].Value, $m.Groups[2].Value).ToUpper() }
        if ($d -and $d['VendorID'] -and $d['DeviceID']) { $vv = & $hex $d['VendorID']; $dd = & $hex $d['DeviceID']; if ($null -ne $vv -and $null -ne $dd) { $ids += ('{0:X4}&{1:X4}' -f $vv, $dd) } }
        $m = [regex]::Match([string]$r.Text, '(?i)\b0x([0-9a-f]{4}):0x([0-9a-f]{4})\b')   # neueres Format 'Vendor ID:Device ID: 0x8086:0x43BC'
        if ($m.Success) { $ids += ('{0}&{1}' -f $m.Groups[1].Value, $m.Groups[2].Value).ToUpper() }
        $ids = @($ids | Select-Object -Unique); if (-not $ids.Count) { $ids = @('unbekannt') }
        # Bus:Gerät:Funktion des primären Geräts
        $bdf = $null
        if ($d -and $null -ne $d['PrimaryBusNumber'] -and $null -ne $d['PrimaryDeviceNumber'] -and $null -ne $d['PrimaryFunctionNumber']) { $bdf = '{0}:{1}:{2}' -f (& $hex $d['PrimaryBusNumber']), (& $hex $d['PrimaryDeviceNumber']), (& $hex $d['PrimaryFunctionNumber']) }
        else { $mb = [regex]::Match([string]$r.Text, '(?i)\b0x([0-9a-f]+):0x([0-9a-f]+):0x([0-9a-f]+)'); if ($mb.Success) { $bdf = '{0}:{1}:{2}' -f (& $hex $mb.Groups[1].Value), (& $hex $mb.Groups[2].Value), (& $hex $mb.Groups[3].Value) } }
        $first = $true
        foreach ($id in $ids) {
            if (-not $groups.ContainsKey($id)) { $groups[$id] = [pscustomobject]@{ Key = $id; Count = 0; Last = $null; Bdf = @() } }
            $g = $groups[$id]; $g.Count++; if (-not $g.Last -or $r.Time -gt $g.Last) { $g.Last = $r.Time }
            if ($first -and $bdf -and $g.Bdf -notcontains $bdf) { $g.Bdf += $bdf }; $first = $false
        }
    }
    $pci = @(); try { $pci = @(Get-CimInstance Win32_PnPEntity -Filter "DeviceID LIKE 'PCI\\%'" -ErrorAction Stop) } catch {}
    $nameOf = { param($inst) $p = @($pci | Where-Object { $_.DeviceID -eq $inst } | Select-Object -First 1); if ($p.Count -and $p[0].Name) { [string]$p[0].Name } else { [string]$inst } }
    $idOf = { param($inst) $mm = [regex]::Match([string]$inst, '(?i)VEN_([0-9a-f]{4})&DEV_([0-9a-f]{4})'); if ($mm.Success) { ('{0}&{1}' -f $mm.Groups[1].Value, $mm.Groups[2].Value).ToUpper() } else { '' } }
    $prop = { param($inst, $key) try { (Get-PnpDeviceProperty -InstanceId $inst -KeyName $key -ErrorAction Stop).Data } catch { $null } }
    $bdfOf = { param($inst) $b = & $prop $inst 'DEVPKEY_Device_BusNumber'; $a = & $prop $inst 'DEVPKEY_Device_Address'; if ($null -ne $b -and $null -ne $a) { '{0}:{1}:{2}' -f [int]$b, ([int64]$a -shr 16), ([int64]$a -band 0xFFFF) } else { $null } }
    $activeIndex = $null; try { $activeIndex = (Get-NetActiveInterface).Index } catch {}
    $nics = @()
    try {
        foreach ($n in @(Get-NetAdapter -Physical -ErrorAction Stop | Where-Object { $_.PnPDeviceID -like 'PCI\*' })) {
            $nics += [pscustomobject]@{ Desc = $n.InterfaceDescription; Alias = $n.Name; Inst = [string]$n.PnPDeviceID; Id = (& $idOf $n.PnPDeviceID); Parent = [string](& $prop $n.PnPDeviceID 'DEVPKEY_Device_Parent'); Active = ($null -ne $activeIndex -and $n.ifIndex -eq $activeIndex) }
        }
    } catch {}
    $pick = { param($list) $act = @($list | Where-Object { $_.Active }); if ($act.Count) { $act[0] } else { @($list)[0] } }
    $result = @()
    foreach ($g in @($groups.Values | Sort-Object Count -Descending)) {
        $devs = @(); if ($g.Key -ne 'unbekannt') { $devs = @($pci | Where-Object { (& $idOf $_.DeviceID) -eq $g.Key }) }
        $exact = $false
        if ($devs.Count -gt 1 -and $g.Bdf.Count) { $hit = @($devs | Where-Object { $g.Bdf -contains (& $bdfOf $_.DeviceID) }); if ($hit.Count) { $devs = $hit; $exact = ($hit.Count -eq 1) } }
        elseif ($devs.Count -eq 1) { $exact = $true }
        $devName = if ($devs.Count) { (@($devs | ForEach-Object { [string]$_.Name } | Select-Object -Unique) -join ' / ') + $(if ($devs.Count -gt 1) { " ({0} gleiche Anschlüsse)" -f $devs.Count } else { '' }) } elseif ($g.Key -eq 'unbekannt') { 'Gerät nicht angegeben' } else { 'PCI ' + $g.Key + ' (nicht mehr vorhanden)' }
        if ($g.Bdf.Count) { $devName += ' [Bus:Gerät:Funktion ' + ($g.Bdf -join ', ') + ']' }
        $children = @(); foreach ($dv in $devs) { foreach ($c in @(& $prop $dv.DeviceID 'DEVPKEY_Device_Children')) { if ($c) { $children += [string]$c } } }
        $nic = $null; $relation = ''
        $direct = @($nics | Where-Object { $_.Id -and $_.Id -eq $g.Key })
        $devIds = @($devs | ForEach-Object { [string]$_.DeviceID })
        $viaPort = @($nics | Where-Object { $_.Parent -and ($devIds -contains $_.Parent) })
        if ($direct.Count) { $nic = & $pick $direct; $relation = 'Adapter' }
        elseif ($viaPort.Count) {
            $nic = & $pick $viaPort
            $nicInst = @($nics | ForEach-Object { $_.Inst })
            $others = @($children | Where-Object { $nicInst -notcontains $_ })
            $relation = if ($exact -and $viaPort.Count -eq 1 -and -not $others.Count) { 'Anschluss' } else { 'Gemeinsam' }
        }
        $result += [pscustomobject]@{ Key = $g.Key; Count = $g.Count; Last = $g.Last; DeviceName = $devName; Behind = @($children | ForEach-Object { & $nameOf $_ } | Select-Object -Unique); Nic = $(if ($nic) { $nic.Desc } else { $null }); NicAlias = $(if ($nic) { $nic.Alias } else { $null }); NicActive = [bool]($nic -and $nic.Active); Relation = $relation }
    }
    return $result
}
function Invoke-NetDiagnosis {
    # Vollständige Prüfung mit Protokoll. Rückgabe: Objekt mit allen Ergebnissen (für Empfehlungen und Vorher-nachher).
    param([string]$UserSid, [string]$Heading = 'Netzwerkprüfung')
    Write-TaskLog ("==================== {0} ====================" -f $Heading.ToUpperInvariant())
    $q = Get-NetQuickState -UserSid $UserSid
    $a = $q.Active
    if ($a) {
        Write-TaskLog ("Netzwerk: Adapter {0} ({1}, {2}); IPv4 {3}, Gateway {4}, DHCP {5}, MTU {6}" -f $a.Alias, $a.Description, $a.Speed, $a.IPv4, $a.Gateway, $a.Dhcp, $a.Mtu)
        Write-TaskLog ("Netzwerk: DNS-Server {0}" -f $(if (@($a.Dns).Count) { @($a.Dns) -join ', ' } else { 'keine' }))
    } else { Write-TaskLog 'BEFUND: Netzwerk: kein Adapter mit Standardgateway (keine Verbindung zum Router/Internet).' }
    $gatewayOk = $false
    if ($a) { try { $gatewayOk = [bool](Test-Connection -ComputerName $a.Gateway -Count 2 -Quiet -ErrorAction Stop) } catch {}; Write-TaskLog ("Netzwerk: Router/Gateway {0} per Ping {1}" -f $a.Gateway, $(if ($gatewayOk) { 'erreichbar' } else { 'nicht erreichbar (manche Router antworten nicht auf Ping)' })) }
    # Webseiten: DNS, TCP-Verbindung, HTTPS-Abruf (direkt, ohne Proxy)
    $sites = @()
    foreach ($h in $script:NetTestHosts) {
        $dns = Resolve-NetHost -HostName $h
        $tcp = $false; $https = $null
        if ($dns.Ok) { $tcp = Test-NetTcp -Address $dns.Ips[0] -Port 443; $https = Test-NetHttps -HostName $h }
        $site = [pscustomobject]@{ Host = $h; Dns = $dns; Tcp = $tcp; Https = $https; Ok = ($https -and $https.Ok) }
        $sites += $site
        $httpsText = if (-not $dns.Ok) { 'nicht geprüft' } elseif ($https.Ok) { '{0} ({1} ms)' -f $https.Text, $https.Ms } else { '{0} nach {1} ms – {2}' -f $https.Kind, $https.Ms, $https.Text }
        Write-TaskLog ("Netzwerk-Test {0}: DNS {1}, TCP 443 {2}, HTTPS {3}" -f $h, $(if ($dns.Ok) { '{0} ({1} ms)' -f $dns.Ips[0], $dns.Ms } else { 'FEHLER: ' + $dns.Error }), $(if (-not $dns.Ok) { '-' } elseif ($tcp) { 'ok' } else { 'keine Verbindung' }), $httpsText)
    }
    $okCount = @($sites | Where-Object { $_.Ok }).Count
    Write-TaskLog ("Netzwerk-Ergebnis: {0} von {1} Webseiten erreichbar." -f $okCount, $sites.Count)
    # DNS-Gegenprobe über einen öffentlichen DNS-Server, wenn der eigene versagt
    $dnsFails = @($sites | Where-Object { -not $_.Dns.Ok })
    $publicDnsOk = $null
    if ($dnsFails.Count) { $alt = Resolve-NetHost -HostName $dnsFails[0].Host -Server '1.1.1.1'; $publicDnsOk = $alt.Ok; Write-TaskLog ("Netzwerk: Gegenprobe DNS über 1.1.1.1 für {0}: {1}" -f $dnsFails[0].Host, $(if ($alt.Ok) { 'ok' } else { 'ebenfalls Fehler' })) }
    # Pfad-MTU (Ping mit "nicht fragmentieren")
    $pathMtu = Get-NetPathMtu -Target '8.8.8.8'; if ($null -eq $pathMtu) { $pathMtu = Get-NetPathMtu -Target '1.1.1.1' }
    if ($null -eq $pathMtu) { Write-TaskLog 'Netzwerk: Pfad-MTU nicht messbar (Ping ins Internet wird nicht beantwortet).' }
    else { Write-TaskLog ("Netzwerk: Pfad-MTU ins Internet {0} Byte, Adapter-MTU {1} Byte." -f $pathMtu, $(if ($a) { $a.Mtu } else { '?' })) }
    # IPv6
    $ipv6Route = @(Get-NetRoute -DestinationPrefix '::/0' -ErrorAction SilentlyContinue | Where-Object { $_.NextHop -and $_.NextHop -ne '::' }).Count -gt 0
    $ipv6Ok = $null
    if ($ipv6Route) {
        try { $aaaa = @(Resolve-DnsName -Name 'www.google.com' -Type AAAA -DnsOnly -QuickTimeout -ErrorAction Stop | Where-Object { $_.Type -eq 'AAAA' } | Select-Object -First 1); if ($aaaa.Count) { $ipv6Ok = Test-NetTcp -Address ([string]$aaaa[0].IPAddress) -Port 443 } } catch {}
        Write-TaskLog ("Netzwerk: IPv6 eingerichtet, Verbindung {0}" -f $(if ($ipv6Ok) { 'ok' } elseif ($null -eq $ipv6Ok) { 'nicht prüfbar' } else { 'FEHLGESCHLAGEN' }))
    }
    # Uhrzeit gegen den Date-Kopf einer erreichbaren Seite
    $clockSkewMin = $null
    $dated = @($sites | Where-Object { $_.Https -and $_.Https.Ok -and $_.Https.Date } | Select-Object -First 1)
    if ($dated.Count) { $clockSkewMin = [int][Math]::Round(((Get-Date).ToUniversalTime() - $dated[0].Https.Date).TotalMinutes); if ([Math]::Abs($clockSkewMin) -ge 5) { Write-TaskLog ("BEFUND: Netzwerk: Uhrzeit weicht um {0} Minuten von der Internetzeit ab." -f $clockSkewMin) } }
    # Proxy, hosts, Winsock, Filter, VPN, Firewall, TCP
    $p = $q.Proxy
    if ($p.UserProxyEnabled -and $p.UserProxy) { Write-TaskLog ("Netzwerk: Proxy (Benutzer) aktiv: {0}" -f $p.UserProxy) }
    if ($p.AutoConfigUrl) { Write-TaskLog ("Netzwerk: Proxy-Skript (PAC) eingetragen: {0}" -f $p.AutoConfigUrl) }
    if ($p.WinHttp) { Write-TaskLog ("Netzwerk: WinHTTP-Proxy: {0}" -f $p.WinHttp) }
    if ($p.EnvProxy) { Write-TaskLog ("Netzwerk: Proxy per Umgebungsvariable: {0}" -f $p.EnvProxy) }
    if (-not ($p.UserProxyEnabled -or $p.AutoConfigUrl -or $p.WinHttp -or $p.EnvProxy)) { Write-TaskLog 'Netzwerk: kein Proxy eingetragen.' }
    if (@($q.Hosts).Count) { Write-TaskLog ("Netzwerk: hosts-Datei enthält {0} Eintrag/Einträge: {1}" -f @($q.Hosts).Count, ((@($q.Hosts) | Select-Object -First 8) -join ' | ')) } else { Write-TaskLog 'Netzwerk: hosts-Datei ohne Umleitungen.' }
    foreach ($w in @($q.Winsock)) { Write-TaskLog ("Netzwerk: Winsock-Eintrag {0} – {1}" -f $w.Path, $(if (-not $w.Exists) { 'DATEI FEHLT' } else { 'Hersteller ' + $(if ($w.Company) { $w.Company } else { 'unbekannt' }) })) }
    if (-not @($q.Winsock).Count) { Write-TaskLog 'Netzwerk: Winsock-Katalog nur mit Microsoft-Einträgen.' }
    foreach ($d in @($q.Drivers)) { Write-TaskLog ("Netzwerk: Filtertreiber {0} ({1}, {2}) – {3}" -f $d.Name, $d.Vendor, $d.State, $(if ($d.Installed) { 'Programm installiert' } else { 'PROGRAMM NICHT MEHR INSTALLIERT (Rest)' })) }
    foreach ($b in @($q.Bindings)) { Write-TaskLog ("Netzwerk: Fremde Komponente am Adapter: {0} ({1})" -f $b.Name, $b.Id) }
    foreach ($v in @($q.Vpn)) { Write-TaskLog ("Netzwerk: VPN-/Tunneladapter aktiv: {0}" -f $v) }
    foreach ($o in @($q.OutboundBlock)) { Write-TaskLog ("Netzwerk: Firewall-Profil {0} blockiert ausgehende Verbindungen standardmäßig." -f $o) }
    if ($q.AutoTuning) { Write-TaskLog ("Netzwerk: TCP-Autotuning {0}" -f $q.AutoTuning) }
    $avNames = @(); try { $avNames = @(Get-CimInstance -Namespace 'root/SecurityCenter2' -ClassName AntiVirusProduct -ErrorAction Stop | ForEach-Object { [string]$_.displayName } | Where-Object { $_ -notmatch 'Windows Defender|Microsoft Defender' }) } catch {}
    if ($avNames.Count) { Write-TaskLog ("Netzwerk: Virenschutz laut Windows-Sicherheitscenter: {0}" -f ($avNames -join ', ')) }
    $whea = @(); try { $whea = @(Get-NetWheaDevices -Days 30) } catch {}
    if (-not $whea.Count) { Write-TaskLog 'Netzwerk: Keine PCIe-Hardwarefehler (WHEA 17) in den letzten 30 Tagen.' }
    foreach ($w in $whea) {
        $line = "Netzwerk: PCIe-Hardwarefehler (WHEA 17, 30 Tage): {0}x, zuletzt {1:dd.MM.yyyy HH:mm} – {2}" -f $w.Count, $w.Last, $w.DeviceName
        if (@($w.Behind).Count) { $line += ' (dahinter: ' + (@($w.Behind) -join ', ') + ')' }
        if ($w.Nic -and $w.Relation -eq 'Gemeinsam') { $line += " -> Anschluss wird mit anderen Geräten geteilt (u. a. Netzwerkadapter {0}) – Zuordnung nicht eindeutig" -f $w.Nic }
        elseif ($w.Nic) { $line += " -> betrifft den Netzwerkadapter {0}{1}" -f $w.Nic, $(if ($w.NicActive) { ' (aktive Verbindung)' } else { '' }) }
        Write-TaskLog $line
        if ($w.Nic -and $w.Relation -ne 'Gemeinsam' -and $w.Count -ge 5) { Write-TaskLog ("BEFUND: Netzwerk: {0}x korrigierte Hardwarefehler am {1} des Netzwerkadapters {2}" -f $w.Count, $(if ($w.Relation -eq 'Adapter') { 'Gerät' } else { 'PCIe-Anschluss' }), $w.Nic) }
    }
    return [pscustomobject]@{ Quick = $q; Sites = $sites; OkCount = $okCount; GatewayOk = $gatewayOk; PathMtu = $pathMtu; PublicDnsOk = $publicDnsOk; Ipv6Route = $ipv6Route; Ipv6Ok = $ipv6Ok; ClockSkewMin = $clockSkewMin; AvNames = $avNames; Whea = $whea }
}

function Get-NetRecommendations {
    # Empfehlungen aus der Prüfung (Texte beginnen mit 'Netzwerk:'; Kundentexte/Schritte über ConvertTo-KitCustomer*/Get-KitSteps).
    param($Diag)
    $recs = @(); $add = { param($prio, $text) $script:NetRecs += [pscustomobject]@{ Priority = $prio; Text = $text } }
    $script:NetRecs = @()
    $q = $Diag.Quick; $a = $q.Active; $kit = "'Netzwerk prüfen und zurücksetzen'"
    # Ohne fehlgeschlagene Tests sind Proxy/hosts/VPN nur Hinweise (eigene Vorsilbe -> kein Kundenbefund im Bericht).
    $failed = @($Diag.Sites | Where-Object { -not $_.Ok }); $timeouts = @($failed | Where-Object { $_.Dns.Ok -and $_.Https -and $_.Https.Kind -eq 'Zeitüberschreitung' })
    $tcpButTimeout = @($timeouts | Where-Object { $_.Tcp })
    if (-not $a) { & $add 1 'Netzwerk: Keine aktive Netzwerkverbindung (kein Standardgateway) – Kabel/WLAN, Router und Netzwerktreiber prüfen' }
    if ($a -and @($Diag.Sites | Where-Object { $_.Dns.Ok }).Count -eq 0) {
        if ($Diag.PublicDnsOk) { & $add 1 'Netzwerk: Namensauflösung (DNS) über den eingestellten DNS-Server funktioniert nicht, über einen öffentlichen DNS-Server schon – DNS-Einstellung von PC/Router prüfen' }
        else { & $add 1 'Netzwerk: Namensauflösung (DNS) funktioniert nicht – keine Internetadresse auflösbar' }
    } elseif (@($failed | Where-Object { -not $_.Dns.Ok }).Count -and $Diag.PublicDnsOk) { & $add 3 'Netzwerk: DNS-Server antwortet unvollständig (öffentlicher DNS-Server löst auf) – DNS-Einstellung von PC/Router prüfen' }
    $mtuProblem = ($a -and $Diag.PathMtu -and $Diag.PathMtu -lt $a.Mtu)
    if ($mtuProblem -and $failed.Count) { & $add 1 ("Netzwerk: MTU zu groß – große Datenpakete gehen verloren (Pfad-MTU {0}, Adapter {1}); MTU mit {2} anpassen" -f $Diag.PathMtu, $a.Mtu, $kit) }
    if ($tcpButTimeout.Count -and -not $mtuProblem) { & $add 1 ("Netzwerk: Webseiten laufen in Zeitüberschreitung, obwohl die Verbindung aufgebaut wird ({0}) – Netzwerkfilter, Proxy oder Router prüfen, mit {1} zurücksetzen" -f (($tcpButTimeout | ForEach-Object { $_.Host }) -join ', '), $kit) }
    elseif ($timeouts.Count -and -not $tcpButTimeout.Count -and -not $mtuProblem) { & $add 2 ("Netzwerk: Webseiten nicht erreichbar, Verbindungsaufbau scheitert ({0}) – Firewall/Router prüfen" -f (($timeouts | ForEach-Object { $_.Host }) -join ', ')) }
    foreach ($w in @($Diag.Whea | Where-Object { $_.Nic -and $_.Relation -ne 'Gemeinsam' -and $_.Count -ge 5 })) { & $add $(if ($failed.Count -and $w.NicActive) { 1 } else { 2 }) ("Netzwerk: Hardwarefehler am Netzwerkadapter {0} ({1}x WHEA 17{2}) – Netzwerktreiber und BIOS aktualisieren, PCIe-Energiesparen abschalten, andere Verbindung testen" -f $w.Nic, $w.Count, $(if ($w.Relation -eq 'Anschluss') { ' am PCIe-Anschluss' } else { '' })) }    $leftovers = @($q.Drivers | Where-Object { -not $_.Installed })
    if ($leftovers.Count) { & $add 2 ("Netzwerk: Reste eines deinstallierten Virenschutzes filtern den Netzwerkverkehr ({0}) – mit dem Entfernungstool des Herstellers entfernen" -f ((@($leftovers | Group-Object Vendor | ForEach-Object { '{0}: {1}' -f $_.Name, (($_.Group | ForEach-Object { $_.Name }) -join '/') })) -join '; ')) }
    $activeAv = @($q.Drivers | Where-Object { $_.Installed } | ForEach-Object { $_.Vendor } | Select-Object -Unique)
    if ($activeAv.Count -and $failed.Count) { & $add 3 ("Netzwerk: Virenschutz mit Web-/Netzwerkfilter aktiv ({0}) – Webschutz testweise abschalten bzw. Programm aktualisieren" -f ($activeAv -join ', ')) }
    $missing = @($q.Winsock | Where-Object { -not $_.Exists })
    if ($missing.Count) { & $add 1 ("Netzwerk: Winsock-Katalog beschädigt (fehlende Datei {0}) – Winsock mit {1} zurücksetzen" -f (($missing | ForEach-Object { $_.Path }) -join ', '), $kit) }
    elseif (@($q.Winsock).Count) { & $add 2 ("Netzwerk: Fremde Winsock-Einträge (LSP) gefunden ({0}) – Winsock mit {1} zurücksetzen" -f ((@($q.Winsock) | ForEach-Object { Split-Path -Leaf ([Environment]::ExpandEnvironmentVariables($_.Path)) }) -join ', '), $kit) }
    $proxyText = @(); if ($q.Proxy.UserProxyEnabled -and $q.Proxy.UserProxy) { $proxyText += $q.Proxy.UserProxy }; if ($q.Proxy.AutoConfigUrl) { $proxyText += $q.Proxy.AutoConfigUrl }; if ($q.Proxy.WinHttp) { $proxyText += 'WinHTTP' }; if ($q.Proxy.EnvProxy) { $proxyText += $q.Proxy.EnvProxy }
    if ($proxyText.Count) { & $add $(if ($failed.Count) { 2 } else { 5 }) ("Netzwerk$(if ($failed.Count) { '' } else { ' (Hinweis)' }): Proxy eingetragen ({0}) – falls nicht gewollt mit {1} entfernen" -f ($proxyText -join '; '), $kit) }
    if (@($q.Hosts).Count) {
        $hit = @($q.Hosts | Where-Object { $h = $_; @($script:NetTestHosts | Where-Object { $h -match [regex]::Escape(($_ -replace '^www\.', '')) }).Count })
        & $add $(if ($hit.Count) { 2 } elseif ($failed.Count) { 3 } else { 5 }) ("Netzwerk$(if ($hit.Count -or $failed.Count) { '' } else { ' (Hinweis)' }): hosts-Datei enthält Umleitungen ({0} Einträge) – falls nicht gewollt mit {1} zurücksetzen" -f @($q.Hosts).Count, $kit)
    }
    if (@($q.Bindings).Count -and $failed.Count) { & $add 3 ("Netzwerk: Fremde Netzwerkfilter am Adapter aktiv ({0}) – testweise mit {1} deaktivieren" -f ((@($q.Bindings) | ForEach-Object { $_.Name }) -join ', '), $kit) }
    if (@($q.Vpn).Count) { & $add $(if ($failed.Count) { 2 } else { 5 }) ("Netzwerk$(if ($failed.Count) { '' } else { ' (Hinweis)' }): VPN-/Tunneladapter aktiv ({0}) – VPN testweise trennen" -f (@($q.Vpn) -join ', ')) }
    if (@($q.OutboundBlock).Count) { & $add 2 ("Netzwerk: Firewall blockiert ausgehende Verbindungen (Profil {0}) – Firewall-Regeln prüfen" -f (@($q.OutboundBlock) -join ', ')) }
    if ($q.AutoTuning -and $q.AutoTuning -notmatch '^Normal$') { & $add 4 ("Netzwerk: TCP-Autotuning ist eingeschränkt ({0}) – mit {1} auf Standard setzen" -f $q.AutoTuning, $kit) }
    if ($Diag.Ipv6Route -and $Diag.Ipv6Ok -eq $false) { & $add 4 'Netzwerk: IPv6 ist eingerichtet, funktioniert aber nicht – Router (IPv6) prüfen; Windows nutzt dann IPv4, Seiten laden aber oft verzögert' }
    if ($null -ne $Diag.ClockSkewMin -and [Math]::Abs($Diag.ClockSkewMin) -ge 5) { & $add 2 ("Netzwerk: Uhrzeit weicht um {0} Minuten ab – Datum/Uhrzeit und Zeitzone korrigieren (sichere Webseiten scheitern sonst)" -f $Diag.ClockSkewMin) }
    $recs = $script:NetRecs
    return $recs
}

function Invoke-NetworkCheck {
    # Option: 'check' bzw. leer = nur prüfen; 'fix,<teile>' = prüfen, gewählte Teile beheben, erneut prüfen.
    param([string]$Options)
    $parts = @($Options -split ',' | ForEach-Object { $_.Trim().ToLowerInvariant() } | Where-Object { $_ })
    $fix = $parts -contains 'fix'
    $user = $null; try { $user = Get-TaskUser } catch {}
    $sid = if ($user) { [string]$user.Sid } else { '' }
    Write-TaskLog ("Netzwerk prüfen{0} gestartet{1}." -f $(if ($fix) { ' und zurücksetzen' } else { '' }), $(if ($user) { " (Benutzer $($user.Name))" } else { '' }))
    $before = Invoke-NetDiagnosis -UserSid $sid -Heading 'Netzwerkprüfung'
    if (-not $fix) {
        Complete-Recommendations -List @(Get-NetRecommendations $before) -NoneText 'Netzwerk ohne Auffälligkeiten: alle Testseiten erreichbar, keine störenden Einstellungen gefunden.'
        return
    }
    $parts = @($parts | Where-Object { $_ -ne 'fix' })
    if (-not $parts.Count) { Write-TaskLog 'Keine Behebung ausgewählt.'; Complete-Recommendations -List @(Get-NetRecommendations $before) -NoneText 'Netzwerk ohne Auffälligkeiten.'; return }
    Write-TaskLog ('==================== BEHEBUNG ({0}) ====================' -f ($parts -join ', '))
    New-SafetyRestorePoint -Description 'System-Service-Kit: vor Netzwerk-Zurücksetzung' -EnableProtection:$EnableSystemProtection
    $netsh = Join-Path $env:WINDIR 'System32\netsh.exe'; $q = $before.Quick; $a = $q.Active; $reboot = $false; $done = @()
    if ($parts -contains 'proxy') {
        $p = $q.Proxy
        if ($sid -and ($p.UserProxyEnabled -or $p.AutoConfigUrl)) {
            try {
                $key = [Microsoft.Win32.Registry]::Users.OpenSubKey("$sid\Software\Microsoft\Windows\CurrentVersion\Internet Settings", $true)
                Write-TaskLog ("Netzwerk: Proxy vorher: ProxyEnable={0}, ProxyServer={1}, AutoConfigURL={2}" -f [int]$p.UserProxyEnabled, $p.UserProxy, $p.AutoConfigUrl)
                $key.SetValue('ProxyEnable', 0, [Microsoft.Win32.RegistryValueKind]::DWord)
                if ($p.AutoConfigUrl) { $key.DeleteValue('AutoConfigURL', $false) }
                $key.Close(); $done += 'Proxy-Eintrag entfernt'; Write-TaskLog 'NETZWERK BEHOBEN: Proxy-Eintrag in den Internetoptionen entfernt.'
            } catch { Add-TaskIssue ("Proxy konnte nicht entfernt werden: {0}" -f $_.Exception.Message) }
        }
        if ($p.WinHttp) { $code = Invoke-NativeCommand $netsh @('winhttp', 'reset', 'proxy') 'WinHTTP-Proxy zurücksetzen' -NoIssue; if ($code -eq 0) { $done += 'WinHTTP-Proxy zurückgesetzt'; Write-TaskLog 'NETZWERK BEHOBEN: WinHTTP-Proxy zurückgesetzt.' } }
        if (-not ($p.UserProxyEnabled -or $p.AutoConfigUrl -or $p.WinHttp)) { Write-TaskLog 'Netzwerk: kein Proxy eingetragen – nichts zu ändern.' }
        if ($p.EnvProxy) { Write-TaskLog ("Netzwerk: Proxy-Umgebungsvariable bleibt unverändert (bitte von Hand prüfen): {0}" -f $p.EnvProxy) }
    }
    if ($parts -contains 'hosts') {
        if (@($q.Hosts).Count) {
            $hostsFile = Join-Path $env:WINDIR 'System32\drivers\etc\hosts'
            try {
                $backup = '{0}.bak_{1}' -f $hostsFile, (Get-Date -Format 'yyyyMMdd_HHmmss'); Copy-Item -LiteralPath $hostsFile -Destination $backup -Force -ErrorAction Stop
                try { (Get-Item -LiteralPath $hostsFile -Force).Attributes = 'Normal' } catch {}
                $default = "# hosts-Datei – vom System-Service-Kit auf den Windows-Standard zurückgesetzt.`r`n# Sicherung der alten Datei: $backup`r`n#`r`n# localhost wird von Windows selbst aufgelöst:`r`n#`t127.0.0.1       localhost`r`n#`t::1             localhost`r`n"
                [IO.File]::WriteAllText($hostsFile, $default, [Text.Encoding]::ASCII)
                $done += 'hosts-Datei zurückgesetzt'; Write-TaskLog ("NETZWERK BEHOBEN: hosts-Datei auf Standard zurückgesetzt ({0} Umleitungen entfernt; Sicherung {1})." -f @($q.Hosts).Count, $backup)
            } catch { Add-TaskIssue ("hosts-Datei konnte nicht zurückgesetzt werden (Virenschutz sperrt sie evtl.): {0}" -f $_.Exception.Message) }
        } else { Write-TaskLog 'Netzwerk: hosts-Datei ohne Umleitungen – nichts zu ändern.' }
    }
    if ($parts -contains 'filters' -and $a) {
        foreach ($b in @($q.Bindings)) {
            try { Disable-NetAdapterBinding -Name $a.Alias -ComponentID $b.Id -Confirm:$false -ErrorAction Stop; $done += ('Netzwerkfilter {0} deaktiviert' -f $b.Name); Write-TaskLog ("NETZWERK BEHOBEN: Netzwerkfilter '{0}' am Adapter deaktiviert (rückgängig: Enable-NetAdapterBinding -Name '{1}' -ComponentID {2})." -f $b.Name, $a.Alias, $b.Id) }
            catch { Add-TaskIssue ("Netzwerkfilter {0} konnte nicht deaktiviert werden: {1}" -f $b.Name, $_.Exception.Message) }
        }
        if (-not @($q.Bindings).Count) { Write-TaskLog 'Netzwerk: keine fremden Netzwerkfilter am Adapter – nichts zu ändern.' }
    }
    if ($parts -contains 'mtu' -and $a) {
        if ($before.PathMtu -and $before.PathMtu -lt $a.Mtu -and $before.PathMtu -ge 576) {
            $mtu = [int]$before.PathMtu
            $code = Invoke-NativeCommand $netsh @('interface', 'ipv4', 'set', 'subinterface', $a.Alias, "mtu=$mtu", 'store=persistent') ('MTU auf {0} setzen' -f $mtu) -NoIssue
            if ($code -eq 0) { $done += ('MTU {0} -> {1}' -f $a.Mtu, $mtu); Write-TaskLog ("NETZWERK BEHOBEN: MTU des Adapters {0} von {1} auf {2} gesetzt (rückgängig: netsh interface ipv4 set subinterface `"{0}`" mtu={1} store=persistent)." -f $a.Alias, $a.Mtu, $mtu) }
            else { Add-TaskIssue ("MTU konnte nicht gesetzt werden (Code {0})." -f $code) }
        } else { Write-TaskLog ("Netzwerk: MTU passt ({0}) – nicht geändert." -f $(if ($before.PathMtu) { "Pfad $($before.PathMtu), Adapter $($a.Mtu)" } else { 'nicht messbar' })) }
    }
    if ($parts -contains 'tcpglobal') {
        if ($q.AutoTuning -and $q.AutoTuning -notmatch '^Normal$') { $code = Invoke-NativeCommand $netsh @('interface', 'tcp', 'set', 'global', 'autotuninglevel=normal') 'TCP-Autotuning auf Standard' -NoIssue; if ($code -eq 0) { $done += 'TCP-Autotuning auf Standard'; Write-TaskLog ("NETZWERK BEHOBEN: TCP-Autotuning von {0} auf Normal (Standard) gesetzt." -f $q.AutoTuning) } }
        else { Write-TaskLog 'Netzwerk: TCP-Autotuning steht auf Standard – nichts zu ändern.' }
    }
    if ($parts -contains 'dns') {
        try { Clear-DnsClientCache -ErrorAction Stop; $done += 'DNS-Cache geleert'; Write-TaskLog 'NETZWERK BEHOBEN: DNS-Zwischenspeicher geleert.' } catch { [void](Invoke-NativeCommand (Join-Path $env:WINDIR 'System32\ipconfig.exe') @('/flushdns') 'DNS-Cache leeren' -NoIssue) }
    }
    if ($parts -contains 'adapter' -and $a) {
        try {
            Write-TaskLog ("Netzwerk: Adapter {0} wird neu gestartet …" -f $a.Alias)
            Restart-NetAdapter -Name $a.Alias -Confirm:$false -ErrorAction Stop
            for ($i = 0; $i -lt 30; $i++) { Start-Sleep -Seconds 1; if (@(Get-NetRoute -DestinationPrefix '0.0.0.0/0' -InterfaceIndex $a.Index -ErrorAction SilentlyContinue).Count -and (Get-NetAdapter -InterfaceIndex $a.Index -ErrorAction SilentlyContinue).Status -eq 'Up') { break } }
            if ($a.Dhcp -match 'Enabled') { [void](Invoke-NativeCommand (Join-Path $env:WINDIR 'System32\ipconfig.exe') @('/renew', $a.Alias) 'IP-Adresse erneuern' -NoIssue) }
            $done += 'Netzwerkadapter neu gestartet'; Write-TaskLog 'NETZWERK BEHOBEN: Netzwerkadapter neu gestartet, IP-Adresse erneuert.'
        } catch { Add-TaskIssue ("Adapter konnte nicht neu gestartet werden: {0}" -f $_.Exception.Message) }
    }
    if ($parts -contains 'winsock') {
        $code = Invoke-NativeCommand $netsh @('winsock', 'reset') 'Winsock zurücksetzen' -NoIssue
        if ($code -eq 0) { $reboot = $true; $done += 'Winsock zurückgesetzt'; Write-TaskLog 'NETZWERK BEHOBEN: Winsock-Katalog zurückgesetzt (fremde Einträge entfernt) – wirksam nach dem Neustart.' } else { Add-TaskIssue ("Winsock-Zurücksetzung meldet Code {0}." -f $code) }
    }
    if ($parts -contains 'tcpip') {
        if ($a -and $a.Dhcp -notmatch 'Enabled') { Write-TaskLog ("HINWEIS: Feste IP-Einstellung vor dem Zurücksetzen: Adapter {0}, IPv4 {1}, Gateway {2}, DNS {3} – nach dem Neustart ggf. neu eintragen." -f $a.Alias, $a.IPv4, $a.Gateway, (@($a.Dns) -join ', ')) }
        $resetLog = if ($script:LogPath) { [IO.Path]::ChangeExtension($script:LogPath, '.tcpip-reset.txt') } else { Join-Path $env:TEMP 'tcpip-reset.txt' }
        $code = Invoke-NativeCommand $netsh @('int', 'ip', 'reset', $resetLog) 'TCP/IP zurücksetzen' -NoIssue
        [void](Invoke-NativeCommand $netsh @('int', 'ipv6', 'reset') 'IPv6 zurücksetzen' -NoIssue)
        if ($code -in 0, 1) { $reboot = $true; $done += 'TCP/IP zurückgesetzt'; Write-TaskLog 'NETZWERK BEHOBEN: TCP/IP-Einstellungen auf Standard zurückgesetzt – wirksam nach dem Neustart.' } else { Add-TaskIssue ("TCP/IP-Zurücksetzung meldet Code {0}." -f $code) }
    }
    Start-Sleep -Seconds 3
    $after = Invoke-NetDiagnosis -UserSid $sid -Heading 'Kontrolle nach der Behebung'
    Write-TaskLog ("Netzwerk-Kontrolle: vorher {0} von {1}, jetzt {2} von {3} Webseiten erreichbar." -f $before.OkCount, @($before.Sites).Count, $after.OkCount, @($after.Sites).Count)
    $recs = @(Get-NetRecommendations $after)
    if ($reboot) {
        # Winsock/TCP/IP wirken erst nach dem Neustart -> diese Empfehlungen durch den Neustart-Hinweis ersetzen.
        $recs = @($recs | Where-Object { $_.Text -notmatch 'Winsock' })
        $recs += [pscustomobject]@{ Priority = 1; Text = "Netzwerk: Neustart erforderlich – Winsock bzw. TCP/IP wurden zurückgesetzt; danach erneut 'Netzwerk prüfen und zurücksetzen' (nur prüfen)" }
    }
    Complete-Recommendations -List $recs -NoneText ('Netzwerk nach der Behebung ohne Auffälligkeiten ({0}).' -f ($done -join ', '))
}

function Invoke-WorkerTask {
    Write-TaskLog ("System-Service-Kit v{0} – Aufgabe {1}" -f $script:KitVersion, $TaskId)
    try {
        switch ($TaskId) {
            'system_diagnosis' { Invoke-SystemDiagnosis }
            'performance_summary' { Invoke-PerformanceSummary }
            'cleanup_user_temp' {
                $user = Get-TaskUser
                Write-TaskLog "Benutzerkonto: $($user.Name)"
                Invoke-UserTempCleanup -User $user
            }
            'cleanup_windows_temp' { Invoke-WindowsTempCleanup -Options $Option }
            'cleanup' { Invoke-CombinedCleanup -Options $Option }
            'optimize_volumes' { Invoke-OptimizeInternalVolumes }
            'repair_windows' { Invoke-SystemRepair }
            'repair_update' { Invoke-WindowsUpdateRepair }
            'backup_data' { Invoke-BackupUserData -SourceRoot $SourcePath -DestinationRoot $FolderPath -Customer $CustomerName -Profiles ([bool]$IncludeProfiles) -OneDrive ([bool]$IncludeOneDrive) -Drivers ([bool]$IncludeDrivers) }
            'restore_data' { Invoke-RestoreUserData -BackupRoot $FolderPath -Profiles ([bool]$IncludeProfiles) -OneDrive ([bool]$IncludeOneDrive) }
            'bitlocker_disable' { Invoke-DisableBitLocker }
            'startup_analysis' { Invoke-StartupAnalysis }
            'recent_changes' { Invoke-RecentChanges }
            'launch_record' { Invoke-LaunchRecord }
            'remove_update' { Invoke-RemoveCumulativeUpdate -PackageName $Option }
            'pause_updates' { Invoke-PauseWindowsUpdate -Days ([int]$Option) }
            'safemode_exit' { Invoke-ExitSafeMode -BootLog $Option }
            'driver_check' { Invoke-DriverCheck }
            'driver_install' { Invoke-DriverInstall -IdList $Option }
            'program_updates' { Invoke-ProgramUpdates -IdList $Option }
            'system_protection' { Invoke-SystemProtectionSetup -Options $Option }
            'wlan_profiles' { Invoke-WlanProfiles -Folder $FolderPath -Options $Option }
            'network_check' { Invoke-NetworkCheck -Options $Option }
            default { throw "Unbekannte Aufgabe: $TaskId" }
        }
        if ($script:TaskIssues.Count) { Write-TaskLog ("Aufgabe beendet mit {0} Warnung(en)." -f $script:TaskIssues.Count); return 2 }
        Write-TaskLog 'Aufgabe beendet.'
        return 0
    } catch {
        Write-TaskLog ("FEHLER: {0}" -f $_.Exception.Message)
        return 1
    }
}

# ---------------------------------------------------------------------------
# Darstellung: scharfe Schrift (DPI-bewusst) und Anpassung an die Bildschirmauflösung
# Alle Fenster sind in 96-dpi-Pixeln entworfen und werden vor dem Anzeigen einheitlich skaliert.
# ---------------------------------------------------------------------------

function Enable-DpiAwareness {
    # Ohne diesen Aufruf rechnet Windows das Fenster bei 125/150 % Skalierung als Bitmap hoch -> unscharf.
    if (-not ('SskDpi' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class SskDpi {
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
}
'@
    }
    try { [void][SskDpi]::SetProcessDPIAware() } catch {}
}

function Get-DisplayScale {
    # Windows-Skalierung als Faktor (100 % = 1.0, 125 % = 1.25 …).
    $graphics = [Drawing.Graphics]::FromHwnd([IntPtr]::Zero)
    try { return [double]($graphics.DpiX / 96.0) } finally { $graphics.Dispose() }
}

function Get-FitScale {
    # Größter Faktor, bei dem ein Fenster der Entwurfsgröße samt Rahmen in den Arbeitsbereich des aktuellen Bildschirms passt.
    param([int]$DesignWidth,[int]$DesignHeight,[double]$MaxScale,[double]$Fill=0.94)
    $workingArea = [Windows.Forms.Screen]::FromPoint([Windows.Forms.Cursor]::Position).WorkingArea
    $border = [Windows.Forms.SystemInformation]::FrameBorderSize
    $frameWidth = $border.Width * 2 + 4
    $frameHeight = [Windows.Forms.SystemInformation]::CaptionHeight + $border.Height * 2 + 4
    $scale = [Math]::Min(($workingArea.Width * $Fill - $frameWidth) / $DesignWidth, ($workingArea.Height * $Fill - $frameHeight) / $DesignHeight)
    if ($MaxScale -gt 0) { $scale = [Math]::Min($scale, $MaxScale) }
    return [Math]::Max(0.5, $scale)
}

function Set-FormScale {
    # Skaliert Positionen, Größen und Schriften eines Fensters samt aller Steuerelemente um denselben Faktor.
    param([Parameter(Mandatory=$true)][Windows.Forms.Form]$Form,[double]$Factor = 1.0)
    if ($Factor -le 0) { $Factor = 1.0 }
    $Form.AutoScaleMode = [Windows.Forms.AutoScaleMode]::None
    $Form.MinimumSize = [Drawing.Size]::Empty
    $controls = New-Object 'System.Collections.Generic.List[System.Windows.Forms.Control]'
    $pending = New-Object 'System.Collections.Generic.Queue[System.Windows.Forms.Control]'
    $pending.Enqueue($Form)
    while ($pending.Count) { $control = $pending.Dequeue(); [void]$controls.Add($control); foreach ($child in $control.Controls) { $pending.Enqueue($child) } }
    # Schriften zuerst alle merken (geerbte Schriften ändern sich sonst beim Setzen des Elternelements mit).
    $fonts = @($controls | ForEach-Object { $_.Font })
    for ($index = 0; $index -lt $controls.Count; $index++) {
        $font = $fonts[$index]
        $pixelSize = [float]([Math]::Max(6.0, $font.SizeInPoints * 96.0 / 72.0 * $Factor))
        $controls[$index].Font = [Drawing.Font]::new($font.FontFamily, $pixelSize, $font.Style, [Drawing.GraphicsUnit]::Pixel)
    }
    $Form.Scale([Drawing.SizeF]::new([float]$Factor, [float]$Factor))
}

function Set-StageScale {
    # Hauptfenster: Bühne (Entwurf 1280x860) mit allen Steuerelementen auf den Faktor setzen – aus den gemerkten Entwurfswerten.
    param([double]$Factor)
    $st = $script:Stage
    if (-not $st -or $Factor -le 0) { return }
    $panel = $st.Panel
    $panel.SuspendLayout()
    try {
        foreach ($item in $st.Layout) {
            $b = $item.Bounds; $c = $item.Control
            $c.Bounds = [Drawing.Rectangle]::new([int][Math]::Round($b.X * $Factor), [int][Math]::Round($b.Y * $Factor), [int][Math]::Max(1, [Math]::Round($b.Width * $Factor)), [int][Math]::Max(1, [Math]::Round($b.Height * $Factor)))
            $f = $item.Font
            $c.Font = [Drawing.Font]::new($f.FontFamily, [float]([Math]::Max(6.0, $f.SizeInPoints * 96.0 / 72.0 * $Factor)), $f.Style, [Drawing.GraphicsUnit]::Pixel)
        }
        $panel.Size = [Drawing.Size]::new([int][Math]::Round(1280 * $Factor), [int][Math]::Round(860 * $Factor))
        # Hintergrund einmal in Bühnengröße vorberechnen (schnelles Neuzeichnen der transparenten Menüpunkte beim Überfahren).
        if ($script:ThemeImage) {
            $scaled = [Drawing.Bitmap]::new($panel.Width, $panel.Height, [Drawing.Imaging.PixelFormat]::Format32bppPArgb)
            $g = [Drawing.Graphics]::FromImage($scaled)
            try { $g.InterpolationMode = [Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic; $g.PixelOffsetMode = [Drawing.Drawing2D.PixelOffsetMode]::HighQuality; $g.DrawImage($script:ThemeImage, 0, 0, $panel.Width, $panel.Height) } finally { $g.Dispose() }
            $old = $st.Image
            $panel.BackgroundImageLayout = 'None'; $panel.BackgroundImage = $scaled; $st.Image = $scaled
            if ($old) { $old.Dispose() }
        }
        $st.Scale = $Factor
    } finally { $panel.ResumeLayout() }
}

function Set-StagePosition {
    # Bühne mittig im Fenster (Ränder in Hintergrundfarbe).
    $st = $script:Stage; if (-not $st) { return }
    $form = $st.Panel.Parent; if (-not $form) { return }
    $cs = $form.ClientSize
    $st.Panel.Location = [Drawing.Point]::new([int][Math]::Max(0, ($cs.Width - $st.Panel.Width) / 2), [int][Math]::Max(0, ($cs.Height - $st.Panel.Height) / 2))
}

function Update-StageLayout {
    # Nach Größenänderung (Ziehen, Maximieren, Snap Layouts/Andocken): größter Faktor, der ins Fenster passt.
    $st = $script:Stage; if (-not $st) { return }
    $form = $st.Panel.Parent; if (-not $form -or $form.WindowState -eq [Windows.Forms.FormWindowState]::Minimized) { return }
    $cs = $form.ClientSize
    if ($cs.Width -lt 50 -or $cs.Height -lt 50) { return }
    $factor = [Math]::Min($cs.Width / 1280.0, $cs.Height / 860.0)
    if ([Math]::Abs($factor - $st.Scale) -gt 0.004) { Set-StageScale -Factor $factor }
    Set-StagePosition
}

function Show-TextPrompt {
    param([string]$Title,[string]$Prompt,[string]$DefaultValue='')
    $dialog = [Windows.Forms.Form]::new()
    $dialog.Text = $Title; $dialog.StartPosition = 'CenterParent'; $dialog.FormBorderStyle = 'FixedDialog'
    $dialog.MaximizeBox = $false; $dialog.MinimizeBox = $false; $dialog.ClientSize = [Drawing.Size]::new(430,145)
    $label = [Windows.Forms.Label]::new(); $label.Text = $Prompt; $label.Location = [Drawing.Point]::new(14,14); $label.Size = [Drawing.Size]::new(400,38)
    $box = [Windows.Forms.TextBox]::new(); $box.Location = [Drawing.Point]::new(14,58); $box.Size = [Drawing.Size]::new(400,24); $box.Text = $DefaultValue
    $ok = [Windows.Forms.Button]::new(); $ok.Text = 'OK'; $ok.DialogResult = [Windows.Forms.DialogResult]::OK; $ok.Location = [Drawing.Point]::new(230,98); $ok.Size = [Drawing.Size]::new(85,30)
    $cancel = [Windows.Forms.Button]::new(); $cancel.Text = 'Abbrechen'; $cancel.DialogResult = [Windows.Forms.DialogResult]::Cancel; $cancel.Location = [Drawing.Point]::new(325,98); $cancel.Size = [Drawing.Size]::new(90,30)
    $dialog.Controls.AddRange(@($label,$box,$ok,$cancel)); $dialog.AcceptButton = $ok; $dialog.CancelButton = $cancel
    Set-FormScale -Form $dialog -Factor $script:DialogScale
    $result = $dialog.ShowDialog($script:MainForm)
    $value = if ($result -eq [Windows.Forms.DialogResult]::OK) { $box.Text } else { $null }
    $dialog.Dispose()
    return $value
}

function Show-FolderPicker {
    param([string]$Description,[string]$SelectedPath,[bool]$CreateNewFolder=$true)
    $dialog = [Windows.Forms.FolderBrowserDialog]::new()
    $dialog.Description = $Description; $dialog.ShowNewFolderButton = $CreateNewFolder
    if ($SelectedPath -and (Test-Path -LiteralPath $SelectedPath -PathType Container)) { $dialog.SelectedPath = $SelectedPath }
    $owner = if ($script:Tw -and $script:Tw.Form -and -not $script:Tw.Form.IsDisposed -and $script:Tw.Form.Visible) { $script:Tw.Form } else { $script:MainForm }
    $result = $dialog.ShowDialog($owner)
    $path = if ($result -eq [Windows.Forms.DialogResult]::OK) { $dialog.SelectedPath } else { $null }
    $dialog.Dispose()
    return $path
}

# ---------------------------------------------------------------------------
# Ablage wie beim WinLiveStick: <Stick-Datenpartition>\Berichte-Logs\<Kunde>\<Datum_Uhrzeit Gerät>\{Abschlussbericht_*, Logs_*}
# Ohne Stick: Dokumente\System-Service-Kit\Berichte-Logs. Kundenname wird geprüft (übernehmen oder neuer Name).
# ---------------------------------------------------------------------------

function Get-KitReportsBase {
    $root = Get-RegistryBackupRoot
    if ($root.TrimEnd('\') -ieq $env:SystemDrive) { return (Join-Path ([Environment]::GetFolderPath([Environment+SpecialFolder]::MyDocuments)) 'System-Service-Kit\Berichte-Logs') }
    return (Join-Path $root 'Berichte-Logs')
}

function ConvertTo-KitLatinName {
    # Gemischte Schreibweise (lateinisch + kyrillisch, z. B. "Аndrey" mit russischer Tastatur): kyrillische Doppelgänger durch
    # lateinische Buchstaben ersetzen, damit derselbe Kunde nicht zwei Ordner bekommt. Rein kyrillische Namen bleiben.
    param([string]$Name)
    if ($Name -cmatch '[A-Za-z]' -and $Name -match '[Ѐ-ӿ]') {
        $from = 'АВЕКМНОРСТУХаеорсухіјѕІЈЅ'; $to = 'ABEKMHOPCTYXaeopcyxijsIJS'
        $sb = New-Object System.Text.StringBuilder
        foreach ($ch in $Name.ToCharArray()) { $i = $from.IndexOf($ch); [void]$sb.Append($(if ($i -ge 0) { $to[$i] } else { $ch })) }
        return $sb.ToString()
    }
    return $Name
}

function ConvertTo-KitFolderName {
    param([string]$Name)
    $n = ((ConvertTo-KitLatinName ([string]$Name)) -replace '[\\/:*?"<>|\x00-\x1F]+','_').Trim().Trim('.')
    if ($n.Length -gt 60) { $n = $n.Substring(0,60).Trim() }
    return $n
}

function Get-KitStateSnapshot {
    # Messwerte für den Vorher-nachher-Vergleich im Sitzungsbericht: freier Speicher auf dem Systemlaufwerk, aktive Autostart-Einträge.
    $free = $null; $autostart = $null
    try { $free = [int64]([IO.DriveInfo]::new($env:SystemDrive)).AvailableFreeSpace } catch {}
    try {
        $sid = if ($script:InteractiveUser) { $script:InteractiveUser.Sid } else { $null }
        $userProfile = if ($script:InteractiveUser -and $script:InteractiveUser.PSObject.Properties['ProfilePath']) { $script:InteractiveUser.ProfilePath } else { $env:USERPROFILE }
        $autostart = @(Get-AutostartEntries -UserSid $sid -UserProfile $userProfile | Where-Object { $_.Enabled }).Count
    } catch {}
    return [pscustomobject]@{ Time = Get-Date; FreeBytes = $free; Autostart = $autostart }
}

function Get-KitBeforeAfterRows {
    # Zeilen "Vorher / jetzt" für den Bericht; nur deutliche Änderungen (Speicher >= 0,5 GB, Autostart anders).
    $rows = @()
    if (-not $script:Baseline) { return $rows }
    $now = Get-KitStateSnapshot
    if ($null -ne $script:Baseline.FreeBytes -and $null -ne $now.FreeBytes) {
        $diff = $now.FreeBytes - $script:Baseline.FreeBytes
        if ([Math]::Abs($diff) -ge 512MB) { $rows += ,@(('Freier Speicher auf {0}' -f $env:SystemDrive), ('vorher {0:N1} GB – jetzt {1:N1} GB ({2}{3:N1} GB)' -f ($script:Baseline.FreeBytes / 1GB), ($now.FreeBytes / 1GB), $(if ($diff -ge 0) { '+' } else { '' }), ($diff / 1GB))) }
    }
    if ($null -ne $script:Baseline.Autostart -and $null -ne $now.Autostart -and $now.Autostart -ne $script:Baseline.Autostart) {
        $rows += ,@('Programme im Autostart', ('vorher {0} – jetzt {1}' -f $script:Baseline.Autostart, $now.Autostart))
    }
    return $rows
}

function New-KitVisit {
    param([string]$Customer,[string]$Folder)
    $base = Get-KitReportsBase; $stamp = Get-Date -Format 'yyyy-MM-dd_HH-mm'; $device = ConvertTo-KitFolderName $env:COMPUTERNAME
    $visitDir = Join-Path (Join-Path $base $Folder) ("$stamp $device").Trim()
    if (Test-Path -LiteralPath $visitDir) { $stamp = Get-Date -Format 'yyyy-MM-dd_HH-mm-ss'; $visitDir = Join-Path (Join-Path $base $Folder) ("$stamp $device").Trim() }
    $script:Visit = [pscustomobject]@{ Customer = $Customer; Device = $env:COMPUTERNAME; VisitDir = $visitDir; ReportDir = (Join-Path $visitDir "Abschlussbericht_$stamp"); LogDir = (Join-Path $visitDir "Logs_$stamp") }
    New-Item -ItemType Directory -Path $script:Visit.ReportDir, $script:Visit.LogDir -Force | Out-Null
    $script:ReportCustomer = $Customer
}

function Select-KitCustomerVisit {
    # Kundenauswahl wie beim WinLiveStick (Liste bekannter Kunden). Jede Sitzung bekommt ihren eigenen Ordner im Kundenordner.
    $choice = Show-KitCustomerDialog
    New-KitVisit -Customer $choice.Name -Folder $choice.Folder
}
function Get-SessionReportDirectory {
    if ($script:Visit) { return $script:Visit.ReportDir }
    return (Get-KitReportsBase)
}

function Register-SessionTask {
    param([string]$Task,[string]$Status,[string]$LogPath,[Nullable[int]]$ExitCode)
    $record = [pscustomobject]@{
        Task = $Task
        StartedAt = Get-Date
        FinishedAt = $null
        Status = $Status
        ExitCode = $ExitCode
        LogPath = $LogPath
    }
    [void]$script:SessionTasks.Add($record)
    Save-KitSessionState
    return $record
}

# ---------------------------------------------------------------------------
# Sitzungsstand laufend sichern (AdwCleaner hat das Kit geschlossen – erledigte Aufgaben,
# empfohlene Schritte und Haken waren weg). Gespeichert wird bei jeder Änderung (Aufgabe gestartet/beendet, Haken,
# Bericht, Kundenwechsel; zusätzlich Prüfung jede Sekunde):
#   <Sitzungsordner>\Kit-Sitzung.json  und  <Berichte-Logs>\_Kit-Sitzung_<Computer>.json (zum Fortsetzen beim nächsten Start).
# Pfade relativ: der Laufwerksbuchstabe des Sticks kann sich nach einem Neustart ändern.
# ---------------------------------------------------------------------------
function ConvertTo-KitRelPath {
    param([string]$Path, [string]$Base)
    if ($Path -and $Base -and $Path.StartsWith($Base.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase)) { return $Path.Substring($Base.TrimEnd('\').Length + 1) }
    return $Path
}

function ConvertFrom-KitRelPath {
    param([string]$Path, [string]$Base)
    if (-not $Path) { return '' }
    if ([IO.Path]::IsPathRooted($Path)) { return $Path }
    return (Join-Path $Base $Path)
}

function ConvertFrom-KitIsoDate {
    param($Value)
    if (-not $Value) { return $null }
    if ($Value -is [datetime]) { return $Value }
    try { return [datetime]::Parse([string]$Value, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind) } catch { return $null }
}

function Write-KitFileSafe {
    # Erst in eine Hilfsdatei schreiben, dann austauschen – ein Abbruch mitten im Schreiben zerstört nie den letzten Stand.
    param([string]$Path, [string]$Text)
    $tmp = $Path + '.tmp'
    [IO.File]::WriteAllText($tmp, $Text, [Text.UTF8Encoding]::new($false))
    if (-not (Test-Path -LiteralPath $Path)) { [IO.File]::Move($tmp, $Path); return }
    try { [IO.File]::Replace($tmp, $Path, $null) } catch { [IO.File]::Copy($tmp, $Path, $true); [IO.File]::Delete($tmp) }
}

function Get-KitSessionPointerFile {
    return (Join-Path (Get-KitReportsBase) ('_Kit-Sitzung_{0}.json' -f (ConvertTo-KitFolderName $env:COMPUTERNAME)))
}

function Get-KitStateSignature {
    $tasks = if ($script:SessionTasks) { @($script:SessionTasks.ToArray() | ForEach-Object { '{0}|{1}|{2}|{3}' -f $_.Task, $_.Status, $_.FinishedAt, $_.ExitCode }) -join ';' } else { '' }
    $manual = if ($script:StepManual) { @($script:StepManual.Keys | Sort-Object | ForEach-Object { '{0}={1}' -f $_, $script:StepManual[$_] }) -join ';' } else { '' }
    $visit = if ($script:Visit) { [string]$script:Visit.VisitDir } else { '' }
    return ('{0}#{1}#{2}#{3}' -f $visit, $tasks, $manual, $script:ReportSavedCount)
}

function Save-KitSessionState {
    # -Closed = Kit regulär beendet bzw. Kunde gewechselt. Darf nie stören.
    param([switch]$Closed)
    try {
        $script:KitStateSignature = Get-KitStateSignature
        if (-not $script:Visit -or -not $script:Visit.VisitDir -or -not (Test-Path -LiteralPath $script:Visit.VisitDir)) { return }
        $base = Get-KitReportsBase; $vd = $script:Visit.VisitDir; $inv = [Globalization.CultureInfo]::InvariantCulture
        $iso = { param($d) if ($d) { ([datetime]$d).ToString('o', [Globalization.CultureInfo]::InvariantCulture) } else { $null } }
        $tasks = @(if ($script:SessionTasks) { foreach ($r in $script:SessionTasks.ToArray()) {
            [pscustomobject]@{ Task = [string]$r.Task; StartedAt = (& $iso $r.StartedAt); FinishedAt = (& $iso $r.FinishedAt); Status = [string]$r.Status; ExitCode = $r.ExitCode; LogPath = (ConvertTo-KitRelPath ([string]$r.LogPath) $vd) }
        } })
        $manual = @(if ($script:StepManual) { foreach ($k in @($script:StepManual.Keys)) { [pscustomobject]@{ Text = [string]$k; Done = [bool]$script:StepManual[$k] } } })
        $baseline = if ($script:Baseline) { [pscustomobject]@{ Time = (& $iso $script:Baseline.Time); FreeBytes = $script:Baseline.FreeBytes; Autostart = $script:Baseline.Autostart } } else { $null }
        $state = [pscustomobject]@{
            Kit = $script:KitVersion; Device = $env:COMPUTERNAME; Customer = [string]$script:Visit.Customer
            VisitRel = (ConvertTo-KitRelPath $vd $base); ReportSub = (Split-Path -Leaf $script:Visit.ReportDir); LogSub = (Split-Path -Leaf $script:Visit.LogDir)
            SessionStartedAt = (& $iso $script:SessionStartedAt); Updated = (Get-Date).ToString('o', $inv); Closed = [bool]$Closed
            ReportSavedCount = [int]$script:ReportSavedCount; Baseline = $baseline; DriverFile = (ConvertTo-KitRelPath ([string]$script:LastDriverUpdatesFile) $vd)
            Tasks = $tasks; StepManual = $manual
        }
        $json = $state | ConvertTo-Json -Depth 5
        Write-KitFileSafe (Join-Path $vd 'Kit-Sitzung.json') $json
        Write-KitFileSafe (Get-KitSessionPointerFile) $json
    } catch {}
}

function Remove-KitEmptyVisit {
    # Sitzung ohne Aufgaben/Haken beim Schließen wieder entfernen (sonst bleiben leere Ordner auf dem Stick, Andrey 18.12.2026).
    # Nur wenn im Sitzungsordner außer Kit-Sitzung.json nichts liegt (leere Unterordner); Kundenordner nur, wenn er danach leer ist.
    try {
        if (-not $script:Visit -or -not $script:Visit.VisitDir) { return $false }
        if ($script:SessionTasks -and $script:SessionTasks.Count) { return $false }
        if ($script:StepManual -and @($script:StepManual.Values | Where-Object { $_ }).Count) { return $false }
        $vd = [string]$script:Visit.VisitDir
        if (-not (Test-Path -LiteralPath $vd -PathType Container)) { return $false }
        $files = @(Get-ChildItem -LiteralPath $vd -File -Force | Where-Object { $_.Name -notin 'Kit-Sitzung.json', 'Kit-Sitzung.json.tmp' }) +
                 @(Get-ChildItem -LiteralPath $vd -Directory -Force | ForEach-Object { Get-ChildItem -LiteralPath $_.FullName -Recurse -File -Force })
        if ($files.Count) { return $false }
        Remove-Item -LiteralPath $vd -Recurse -Force -ErrorAction Stop
        $ptr = Get-KitSessionPointerFile
        if (Test-Path -LiteralPath $ptr) {
            try { $s = [IO.File]::ReadAllText($ptr, [Text.Encoding]::UTF8) | ConvertFrom-Json; if (([string]$s.VisitRel).TrimEnd('\') -eq ((Split-Path -Leaf (Split-Path -Parent $vd)) + '\' + (Split-Path -Leaf $vd))) { Remove-Item -LiteralPath $ptr -Force } } catch {}
        }
        $folder = Split-Path -Parent $vd; $base = (Get-KitReportsBase).TrimEnd('\')
        if ((Split-Path -Parent $folder) -eq $base -and -not @(Get-ChildItem -LiteralPath $folder -Force).Count) { Remove-Item -LiteralPath $folder -Force }
        return $true
    } catch { return $false }
}

function Get-KitSessionOffer {
    # Beim Start: Sitzung auf DIESEM PC, die nicht regulär beendet wurde oder noch keinen Bericht hat (letzte 48 h)? Sonst $null.
    try {
        $file = Get-KitSessionPointerFile
        if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { return $null }
        $s = [IO.File]::ReadAllText($file, [Text.Encoding]::UTF8) | ConvertFrom-Json
        if ([string]$s.Device -ine $env:COMPUTERNAME) { return $null }
        $updated = ConvertFrom-KitIsoDate $s.Updated
        if (-not $updated -or ((Get-Date) - $updated).TotalHours -gt 48) { return $null }
        $tasks = @($s.Tasks | Where-Object { $_ -and $_.Task })
        if (-not $tasks.Count -and -not @($s.StepManual | Where-Object { $_ }).Count) { return $null }
        if ($s.Closed -and $tasks.Count -le [int]$s.ReportSavedCount) { return $null }
        $visitDir = ConvertFrom-KitRelPath ([string]$s.VisitRel) (Get-KitReportsBase)
        if (-not $visitDir -or -not (Test-Path -LiteralPath $visitDir -PathType Container)) { return $null }
        return [pscustomobject]@{ File = $file; State = $s; VisitDir = $visitDir; Updated = $updated; Tasks = $tasks; Crashed = (-not $s.Closed) }
    } catch { return $null }
}

function Restore-KitSession {
    # Übernimmt Kunde, Sitzungsordner, Aufgaben, Haken der empfohlenen Schritte und Vorher-Werte.
    param($Offer)
    $s = $Offer.State; $vd = $Offer.VisitDir
    $script:Visit = [pscustomobject]@{ Customer = [string]$s.Customer; Device = $env:COMPUTERNAME; VisitDir = $vd; ReportDir = (Join-Path $vd ([string]$s.ReportSub)); LogDir = (Join-Path $vd ([string]$s.LogSub)) }
    try { New-Item -ItemType Directory -Path $script:Visit.ReportDir, $script:Visit.LogDir -Force | Out-Null } catch {}
    $script:ReportCustomer = $script:Visit.Customer
    $script:SessionTasks.Clear()
    foreach ($t in $Offer.Tasks) {
        $rec = [pscustomobject]@{ Task = [string]$t.Task; StartedAt = (ConvertFrom-KitIsoDate $t.StartedAt); FinishedAt = (ConvertFrom-KitIsoDate $t.FinishedAt); Status = [string]$t.Status
            ExitCode = $(if ($null -ne $t.ExitCode) { [int]$t.ExitCode } else { $null }); LogPath = (ConvertFrom-KitRelPath ([string]$t.LogPath) $vd) }
        # Lief beim Beenden noch eine Aufgabe, ist ihr Ergebnis unbekannt -> als abgebrochen führen (Protokoll bleibt erhalten).
        if ($rec.Status -eq 'Läuft') { $rec.Status = 'Abgebrochen – Service-Kit wurde während der Aufgabe beendet'; $rec.FinishedAt = $Offer.Updated; $rec.ExitCode = $null }
        [void]$script:SessionTasks.Add($rec)
    }
    $script:StepManual = @{}
    foreach ($m in @($s.StepManual | Where-Object { $_ -and $_.Text })) { $script:StepManual[[string]$m.Text] = [bool]$m.Done }
    $script:ReportSavedCount = [int]$s.ReportSavedCount
    $started = ConvertFrom-KitIsoDate $s.SessionStartedAt; if ($started) { $script:SessionStartedAt = $started }
    if ($s.Baseline) {
        $script:Baseline = [pscustomobject]@{ Time = (ConvertFrom-KitIsoDate $s.Baseline.Time)
            FreeBytes = $(if ($null -ne $s.Baseline.FreeBytes) { [int64]$s.Baseline.FreeBytes } else { $null })
            Autostart = $(if ($null -ne $s.Baseline.Autostart) { [int]$s.Baseline.Autostart } else { $null }) }
    }
    $driverFile = ConvertFrom-KitRelPath ([string]$s.DriverFile) $vd
    if ($driverFile -and (Test-Path -LiteralPath $driverFile -PathType Leaf)) { $script:LastDriverUpdatesFile = $driverFile }
    Sync-KitTaskRecords; Save-KitSessionState
}

function Confirm-KitSessionResume {
    # Rückfrage beim Start. $true = Sitzung übernommen.
    param([Windows.Forms.Form]$Owner)
    $offer = Get-KitSessionOffer
    if (-not $offer) { return $false }
    $s = $offer.State; $count = @($offer.Tasks).Count
    $manual = @($s.StepManual | Where-Object { $_ -and $_.Done }).Count
    $head = if ($offer.Crashed) { 'Das Service-Kit wurde zuletzt nicht regulär beendet (z. B. von AdwCleaner oder durch einen Neustart).' } else { 'Für die letzte Sitzung auf diesem PC wurde noch kein Bericht erstellt.' }
    $started = ConvertFrom-KitIsoDate $s.SessionStartedAt
    $text = ("{0}`r`n`r`nKunde: {1}`r`nSitzung seit: {2}`r`nZuletzt gespeichert: {3:dd.MM. HH:mm} Uhr`r`nErledigte Aufgaben: {4}{5}`r`n`r`nDiese Sitzung fortsetzen?`r`n(Nein = neue Sitzung; die alte bleibt im Kundenordner erhalten.)" -f $head, $s.Customer, $(if ($started) { $started.ToString('dd.MM. HH:mm') + ' Uhr' } else { '?' }), $offer.Updated, $count, $(if ($manual) { "`r`nVon Hand abgehakte Schritte: $manual" } else { '' }))
    $answer = [Windows.Forms.MessageBox]::Show($Owner, $text, 'Sitzung fortsetzen', 'YesNo', 'Question', 'Button1')
    if ($answer -eq [Windows.Forms.DialogResult]::Yes) {
        try { Restore-KitSession $offer; return $true } catch { [Windows.Forms.MessageBox]::Show($Owner, ('Die Sitzung konnte nicht übernommen werden: {0}' -f $_.Exception.Message), 'Sitzung fortsetzen', 'OK', 'Warning') | Out-Null }
    }
    try { Remove-Item -LiteralPath $offer.File -Force -ErrorAction Stop } catch {}
    return $false
}

function ConvertTo-ReportHtmlText {
    param([AllowNull()][object]$Value)
    if ($null -eq $Value) { return '' }
    return [System.Net.WebUtility]::HtmlEncode([string]$Value)
}

# Protokollzeilen, die in die Zusammenfassung des Berichts übernommen werden (deutsches und englisches Windows).
$script:ReportLinePatterns = @(
    '^Ereignisse .+ \(7 Tage\): .+$',
    '^Diagnose beendet\.',
    '^(DISM|SFC|CHKDSK)\b.* beendet mit Code \d+\.',
    '^(Windows Resource Protection|Der Windows-Ressourcenschutz)\b',
    '^(Windows has scanned the file system|Windows hat das Dateisystem)',
    '^BEFUND: CHKDSK hat Dateisystemfehler',
    '^(No component store corruption detected|Es wurde keine Komponentenspeicherbeschädigung)',
    '^(The component store is repairable|Der Komponentenspeicher kann repariert werden)',
    '^(The component store cannot be repaired|Der Komponentenspeicher kann nicht repariert werden)',
    '^(The restore operation completed successfully|Der Wiederherstellungsvorgang wurde erfolgreich)',
    '^SMART:',
    '^HINWEIS (Abo-Software|Zusatzsoftware):',
    '^HINWEIS Problemtreiber:',
    '^Bekannte Problemtreiber ',
    '^Problemtreiber \S+: ',
    '^HINWEIS Intel-Prozessor:',
    '^HINWEIS Intel-Prozessor Verdacht Schaden:',
    '^TRIM-Anforderung für Laufwerk .+ abgeschlossen\.',
    '^Defragmentierung für Laufwerk .+ abgeschlossen\.',
    '^Optimierung für Laufwerk .+ fehlgeschlagen',
    '^Bereinigung abgeschlossen',
    '^Browser-Cache',
    '^Miniaturansichten-Cache',
    '^Komponentenspeicher bereinigt',
    '^Setup-Reste',
    '^Windows\.old (entfernt|übersprungen)',
    '^Speicherabbilder',
    '^Ruhezustand ausgeschaltet',
    '^.+ ist geöffnet .+ Cache übersprungen',
    '^Update-Download-Cache',
    '^Übermittlungsoptimierung',
    '^CPU-Verbraucher',
    '^Autostart aktiv',
    '^Prozess .+ MB RAM',
    '^TRIM für Laufwerk .+ nicht unterstützt oder fehlgeschlagen:',
    '^CPU .+: Auslastung',
    '^Arbeitsspeicher frei:',
    '^Laufwerk [A-Z]: .*GB frei',
    '^Datenträger .+: .*Zustand',
    '^Ereignisprotokoll .+ nicht lesbar/keine Treffer:',
    '^Wiederherstellungspunkt',
    '^Computerschutz',
    '^WLAN-Profile (gesichert|importiert|: Sicherung gelöscht)',
    '^Unerwartete Abschaltungen ohne Bluescreen:',
    '^Hardwarefehler (WHEA|\(WHEA\))',
    '^Grafiktreiber-Abstürze',
    '^NVIDIA-Grafikfehler',
    "^Warnungen 'Arbeitsspeicher knapp'",
    '^CPU-Drosselung durch die Firmware',
    '^Zeitüberschreitungen/Resets interner',
    '^Programme ohne Reaktion',
    '^Cache gesichert:',
    '^Windows-Reparatur abgeschlossen\.',
    '^Windows-Update-Reparatur abgeschlossen\.',
    '^Benutzerkonto:',
    '^Quelllaufwerk:',
    '^Gefundene Benutzerprofile:',
    '^Gesicherte Datenmenge:',
    '^Zielkonto:',
    '^Wiederhergestellt:',
    '^Fehlerliste:',
    '^BitLocker .+: Status',
    '^Laufwerk .+ (ist bereits|wird bereits)',
    '^Windows setzt die vollständige Entschlüsselung',
    '^BEFUND:',
    '^EMPFEHLUNG',
    '^Registry-Sicherungspunkt angelegt',
    '^Update entfernt\.',
    '^Windows Update pausiert',
    '^Pause für Windows Update',
    '^Abgesicherter Modus',
    '^Startprotokollierung',
    '^Netzwerk(-Test|-Ergebnis|-Kontrolle)?:',
    '^NETZWERK BEHOBEN:',
    '^DISM RestoreHealth im 2\. Versuch',
    '^Treiber-Installation:',
    '^Neustart erforderlich',
    '^Kein Wiederherstellungspunkt angelegt',
    '^Treiberquelle des Herstellers',
    '^(WARNUNG|FEHLER|Startfehler):',
    '^Akku .+: \d+ % der ursprünglichen Kapazität',
    '^Akku: vorhanden, Zustand nicht lesbar',
    '^Ohne Fehler, aber nur \d+ min',
    '^Erfolgreich: \d+ min ohne Rechenfehler',
    '^Windows-Speicherdiagnose:',
    '^Treiberpakete der Xbox-App'
)

function Get-ReportResultLines {
    param([AllowEmptyString()][string]$LogText)
    $resultLines = New-Object 'System.Collections.Generic.List[string]'
    $robocopyCodes = New-Object 'System.Collections.Generic.List[int]'
    foreach ($line in ($LogText -split "`r?`n")) {
        $result = [regex]::Replace($line,'^\[\d{2}:\d{2}:\d{2}\]\s*','').Trim()
        if ([string]::IsNullOrWhiteSpace($result)) { continue }
        if ($result -match '(?i)^(fortschritt|starte):\s' -or $result -match '(?i)^aufgabe\s+(gestartet|beendet)\b') { continue }
        if ($result -match '(?i)\b(Warnung|Fehler|Information)\s+Microsoft-Windows-[^:]+\s+ID\s+\d+:') { continue }

        if ($result -match '^Robocopy beendet mit Code (\d+)\.') { [void]$robocopyCodes.Add([int]$Matches[1]); continue }
        if ($result -match '^Robocopy meldete Rückgabecode \d+\.') { continue }
        if ($result -like 'Bereinigt: *') { continue }
        if ($result -match '^(.+?): (\d+) Dateien \((.+?)\) entfernt, ([\d.,]+) MB frei geworden; (\d+) übersprungen') {
            if ($Matches[2] -eq '0') { continue }
            $result = "$($Matches[1]): $($Matches[2]) Dateien entfernt, $($Matches[4]) MB frei; übersprungen: $($Matches[5])."
            [void]$resultLines.Add($result); continue
        }
        foreach ($pattern in $script:ReportLinePatterns) {
            if ($result -match $pattern) { [void]$resultLines.Add($result); break }
        }
    }
    if ($robocopyCodes.Count) {
        $failedCount = @($robocopyCodes | Where-Object { $_ -ge 8 }).Count
        if ($failedCount) { [void]$resultLines.Add("Robocopy: $($robocopyCodes.Count) Kopiervorgänge; $failedCount mit Fehlercode.") }
        else { [void]$resultLines.Add("Robocopy: $($robocopyCodes.Count) Kopiervorgänge ohne Fehlercode.") }
    }
    return @($resultLines | Select-Object -Unique)
}
function Resolve-HardwareVendor {
    # RAM-Module melden den Hersteller oft nur als JEDEC-Code (z. B. 80CE000080CE = Samsung).
    param([string]$Value)
    if (-not $Value) { return $Value }
    $codes = [ordered]@{ '80CE'='Samsung'; 'CE00'='Samsung'; '80AD'='SK hynix'; 'AD00'='SK hynix'; '802C'='Micron'; '2C00'='Micron'; '859B'='Crucial'; '9B05'='Crucial'; '0198'='Kingston'; '9801'='Kingston'; '04CB'='ADATA'; 'CB04'='ADATA'; '029E'='Corsair'; '9E02'='Corsair'; '04CD'='G.Skill'; 'CD04'='G.Skill'; '0443'='Ramaxel'; '4304'='Ramaxel'; '8551'='Qimonda'; '80A6'='Transcend'; '014F'='Transcend' }
    $compact = ($Value -replace '\s','').ToUpperInvariant()
    if ($compact -match '^[0-9A-F]{4,}$') { foreach ($code in $codes.Keys) { if ($compact.StartsWith($code)) { return $codes[$code] } } }
    return $Value
}

function Get-VendorFromModel {
    # Datenträger melden den Hersteller selten; aus dem Modellnamen ableiten.
    param([string]$Model)
    $patterns = [ordered]@{ 'Samsung'='(?i)samsung|^MZ'; 'SK hynix'='(?i)hynix|^HF[MS]|^BC\d{3}'; 'SanDisk'='(?i)sandisk|^SD[SA]'; 'Western Digital'='(?i)^WDC|^WD[ \d]|western digital'; 'Seagate'='(?i)seagate|^ST\d'; 'Crucial'='(?i)crucial|^CT\d'; 'Micron'='(?i)micron|^MTFD'; 'Kingston'='(?i)kingston|^SA400|^SKC|^SNV'; 'Toshiba/Kioxia'='(?i)toshiba|kioxia|^KBG|^THNSN'; 'Intel'='(?i)intel|^SSDPE|^SSDSC'; 'Hitachi/HGST'='(?i)hitachi|hgst|^HTS|^HDS'; 'ADATA'='(?i)adata|^ASU|^SX\d'; 'Transcend'='(?i)transcend|^TS\d'; 'Lexar'='(?i)lexar'; 'Intenso'='(?i)intenso'; 'Verbatim'='(?i)verbatim'; 'Corsair'='(?i)corsair'; 'PNY'='(?i)^PNY' }
    foreach ($vendor in $patterns.Keys) { if ($Model -match $patterns[$vendor]) { return $vendor } }
    return 'Hersteller nicht ermittelt'
}

function Get-SystemReportInfo {
    $computer = $null; $os = $null; $cpu = @(); $board = $null; $memory = @(); $physicalDisks = @(); $legacyDisks = @(); $video = @()
    try { $computer = Get-CimInstance -ClassName Win32_ComputerSystem -ErrorAction Stop } catch {}
    try { $os = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop } catch {}
    try { $cpu = @(Get-CimInstance -ClassName Win32_Processor -ErrorAction Stop | ForEach-Object { [string]$_.Name } | Where-Object { $_ } | Select-Object -Unique) } catch {}
    try { $board = Get-CimInstance -ClassName Win32_BaseBoard -ErrorAction Stop | Select-Object -First 1 } catch {}
    try { $memory = @(Get-CimInstance -ClassName Win32_PhysicalMemory -ErrorAction Stop) } catch {}
    # Nur im Gerät verbaute Datenträger: USB-Sticks/-Platten (auch der Service-Stick), Speicherkarten und virtuelle Platten weglassen.
    try { $physicalDisks = @(Get-PhysicalDisk -ErrorAction Stop | Where-Object { [string]$_.BusType -notin $script:ExternalBusTypes }) } catch {}
    if (-not $physicalDisks.Count) { try { $legacyDisks = @(Get-CimInstance -ClassName Win32_DiskDrive -ErrorAction Stop | Where-Object { [string]$_.InterfaceType -ne 'USB' -and [string]$_.PNPDeviceID -notmatch '(?i)^USBSTOR' -and [string]$_.MediaType -notmatch '(?i)removable|external' }) } catch {} }
    try { $video = @(Get-CimInstance -ClassName Win32_VideoController -ErrorAction Stop | ForEach-Object { [string]$_.Name } | Where-Object { $_ } | Select-Object -Unique) } catch {}

    $edition = if ($os -and $os.Caption) { ([string]$os.Caption -replace '^Microsoft\s+','').Trim() } else { 'Nicht ermittelbar' }
    $displayVersion = ''; $numericBuild = if ($os -and $os.BuildNumber) { [string]$os.BuildNumber } else { '' }
    try {
        $windowsVersion = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction Stop
        if ($windowsVersion.DisplayVersion) { $displayVersion = [string]$windowsVersion.DisplayVersion }
        elseif ($windowsVersion.ReleaseId) { $displayVersion = [string]$windowsVersion.ReleaseId }
        if ($windowsVersion.CurrentBuild) { $numericBuild = [string]$windowsVersion.CurrentBuild }
    } catch {}
    $windowsText = $edition
    if ($displayVersion) { $windowsText += " – Version $displayVersion" }
    if ($numericBuild) { $windowsText += " (Build $numericBuild)" }

    $chassis = @()
    try { $chassis = @(Get-CimInstance -ClassName Win32_SystemEnclosure -ErrorAction Stop | ForEach-Object { $_.ChassisTypes } | ForEach-Object { [int]$_ }) } catch {}
    $isNotebook = ($computer -and [int]$computer.PCSystemType -eq 2) -or (@($chassis | Where-Object { $_ -in @(8,9,10,14,30,31,32) }).Count -gt 0)
    $manufacturer = if ($computer -and $computer.Manufacturer) { [string]$computer.Manufacturer } else { 'Hersteller nicht ermittelt' }
    $model = if ($computer -and $computer.Model) { [string]$computer.Model } else { 'Modell nicht ermittelt' }
    # Eigenbau-PCs melden Platzhalter ("System manufacturer", "To be filled by O.E.M.") -> Mainboard nennen.
    $placeholder = '(?i)^(system manufacturer|system product name|to be filled by o\.?e\.?m\.?|default string|o\.?e\.?m\.?|not applicable|none|x\.x|.*serial number.*)$'
    if (($manufacturer -match $placeholder -or $model -match $placeholder) -and $board -and $board.Product) {
        $boardMaker = ([string]$board.Manufacturer -replace '(?i)ASUSTeK COMPUTER INC\.?','ASUS' -replace '(?i)Micro-Star International Co\.?,? ?Ltd\.?','MSI' -replace '(?i)Gigabyte Technology Co\.?,? ?Ltd\.?','Gigabyte' -replace '(?i)ASRock.*','ASRock').Trim()
        $deviceText = if ($isNotebook) { "Notebook – $boardMaker $([string]$board.Product)" } else { "Eigenbau-PC – Mainboard $boardMaker $([string]$board.Product)" }
    } else {
        $deviceText = if ($isNotebook) { "Notebook – $manufacturer $model" } else { "Desktop/Workstation – $manufacturer $model" }
    }

    $cpuText = if ($cpu.Count) { $cpu -join '; ' } else { 'Nicht ermittelt' }
    $boardParts = @(); if ($board -and $board.Manufacturer) { $boardParts += [string]$board.Manufacturer }; if ($board -and $board.Product) { $boardParts += [string]$board.Product }
    $boardText = if ($boardParts.Count) { $boardParts -join ' – ' } else { 'Nicht ermittelt' }

    $ramManufacturers = @($memory | ForEach-Object { Resolve-HardwareVendor ([string]$_.Manufacturer) } | Where-Object { $_ -and $_ -notmatch '^(Unknown|Not Specified|Unbekannt)$' } | Select-Object -Unique)
    $ramCapacity = 0.0; foreach ($module in $memory) { if ($module.Capacity) { $ramCapacity += [double]$module.Capacity } }
    $ramSpeeds = @($memory | ForEach-Object { if ($_.ConfiguredClockSpeed) { [string]$_.ConfiguredClockSpeed } elseif ($_.Speed) { [string]$_.Speed } } | Where-Object { $_ } | Select-Object -Unique)
    $ramTextParts = @(); if ($ramManufacturers.Count) { $ramTextParts += ($ramManufacturers -join ', ') } else { $ramTextParts += 'Hersteller nicht ermittelt' }
    if ($ramCapacity -gt 0) { $ramTextParts += ('{0:N0} GB gesamt' -f ($ramCapacity / 1GB)) } else { $ramTextParts += 'Größe nicht ermittelt' }
    if ($ramSpeeds.Count) { $ramTextParts += (($ramSpeeds | ForEach-Object { "$_ MHz" }) -join ', ') } else { $ramTextParts += 'Taktung nicht ermittelt' }
    $ramText = $ramTextParts -join ' · '

    $diskLines = New-Object 'System.Collections.Generic.List[string]'
    foreach ($disk in $physicalDisks) {
        $diskModel = if ($disk.FriendlyName) { [string]$disk.FriendlyName } elseif ($disk.Model) { [string]$disk.Model } else { 'Modell nicht ermittelt' }
        $diskMaker = if ($disk.Manufacturer -and [string]$disk.Manufacturer -notmatch '^(Unknown|Not Specified|Unbekannt|\(Standard.*)$') { Resolve-HardwareVendor ([string]$disk.Manufacturer) } else { Get-VendorFromModel $diskModel }
        $media = [string]$disk.MediaType
        if ($media -eq 'Unspecified' -or -not $media) { if ($diskModel -match '(?i)NVMe' -or [string]$disk.BusType -eq 'NVMe') { $media='SSD (NVMe)' } elseif ($diskModel -match '(?i)\bSSD\b') { $media='SSD' } elseif ($diskModel -match '(?i)\bHDD\b|Hard Disk') { $media='HDD' } else { $media='Art nicht ermittelt' } }
        elseif ($media -eq 'SSD' -and [string]$disk.BusType -eq 'NVMe') { $media='SSD (NVMe)' }
        $diskSize = if ($disk.Size -and [double]$disk.Size -gt 0) { '{0:N0} GB' -f ([double]$disk.Size / 1GB) } else { 'Größe nicht ermittelt' }
        [void]$diskLines.Add("$diskSize · $media · $diskMaker · $diskModel")
    }
    foreach ($disk in $legacyDisks) {
        $diskModel = if ($disk.Model) { [string]$disk.Model } else { 'Modell nicht ermittelt' }; $diskMaker = if ($disk.Manufacturer -and [string]$disk.Manufacturer -notmatch '^\(Standard') { [string]$disk.Manufacturer } else { Get-VendorFromModel $diskModel }
        $media = if ($diskModel -match '(?i)NVMe') { 'SSD (NVMe)' } elseif ($diskModel -match '(?i)\bSSD\b') { 'SSD' } elseif ($diskModel -match '(?i)\bHDD\b|Hard Disk') { 'HDD' } else { 'Art nicht ermittelt' }
        $diskSize = if ($disk.Size -and [double]$disk.Size -gt 0) { '{0:N0} GB' -f ([double]$disk.Size / 1GB) } else { 'Größe nicht ermittelt' }
        [void]$diskLines.Add("$diskSize · $media · $diskMaker · $diskModel")
    }
    # Zeilenumbruch je Datenträger/Grafikkarte (im Bericht als <br> dargestellt).
    $diskText = if ($diskLines.Count) { $diskLines -join "`n" } else { 'Nicht ermittelt' }
    $gpuText = if ($video.Count) { $video -join "`n" } else { 'Nicht ermittelt' }
    return [pscustomobject]@{Device=$deviceText;Windows=$windowsText;CPU=$cpuText;Mainboard=$boardText;RAM=$ramText;Drives=$diskText;Graphics=$gpuText}
}

function Get-SubscriptionCustomerNotes {
    # Kundentexte zu "HINWEIS Zusatzsoftware: <Name> [Kategorie]" (gleiche Funktion in WinLiveStick und System-Service-Kit;
    # alte Protokolle mit "HINWEIS Abo-Software:" werden ebenso gelesen).
    param([AllowEmptyString()][string]$LogText)
    if (-not $LogText) { return @() }
    $found = @([regex]::Matches($LogText, 'HINWEIS (?:Abo-Software|Zusatzsoftware): ([^\r\n]+?) \[(Sicherheit|Optimierung|PUP|Veraltet|Werbe-App|Herstellerbeigabe|Testversion)\]') | ForEach-Object { [pscustomobject]@{ Name = $_.Groups[1].Value.Trim(); Category = $_.Groups[2].Value } })
    $byCat = { param($c) @($found | Where-Object { $_.Category -eq $c } | ForEach-Object { $_.Name } | Select-Object -Unique) }
    $notes = @()
    $security = @(& $byCat 'Sicherheit')
    if ($security.Count) {
        $text = 'Auf dem PC ist zusätzliche Sicherheitssoftware installiert ({0}). Solche Programme werden meist als Abo mit automatischer Verlängerung verkauft. Windows enthält mit Microsoft Defender bereits einen guten, kostenlosen Virenschutz. Bitte prüfen Sie Ihre Abbuchungen (Konto/Kreditkarte) und kündigen Sie nicht benötigte Abos beim Anbieter – das Deinstallieren allein beendet ein Abo nicht. Auf Wunsch entfernen wir das Programm.' -f ($security -join ', ')
        if (@($security | Where-Object { $_ -match '(?i)Kaspersky' }).Count) { $text += ' Für Kaspersky-Produkte besteht seit 2022 eine Warnung des Bundesamts für Sicherheit in der Informationstechnik (BSI).' }
        if (@($security | ForEach-Object { ($_ -split '\s+')[0].ToLowerInvariant() } | Select-Object -Unique).Count -gt 1) { $text += ' Mehrere Sicherheitsprogramme gleichzeitig bremsen den PC und können sich gegenseitig stören.' }
        $notes += $text
    }
    $tuning = @(& $byCat 'Optimierung')
    if ($tuning.Count) { $notes += ('Es sind Optimierungs- bzw. Treiber-Update-Programme installiert ({0}). Sie bringen in der Regel keinen spürbaren Nutzen, melden oft übertrieben viele Probleme und werden meist als Abo verkauft. Windows erledigt Pflege und Treiber-Updates selbst.' -f ($tuning -join ', ')) }
    $pup = @(& $byCat 'PUP')
    if ($pup.Count) { $notes += ('Es sind Programme installiert, die häufig unbemerkt zusammen mit Gratis-Software auf den PC gelangen ({0}). Sie zeigen oft Werbung, verändern Browser-Einstellungen oder bremsen den PC. Wenn Sie sie nicht bewusst nutzen, sollten sie entfernt werden.' -f ($pup -join ', ')) }
    $trial = @(& $byCat 'Testversion')
    if ($trial.Count) { $notes += ('Es sind vorinstallierte Testversionen bzw. Angebote installiert ({0}). Sie laufen nach einiger Zeit ab oder gehen in ein kostenpflichtiges Abo über. Wenn Sie sie nicht bewusst nutzen, entfernen wir sie gern.' -f ($trial -join ', ')) }
    $bloat = @(@(& $byCat 'Werbe-App') + @(& $byCat 'Herstellerbeigabe'))
    if ($bloat.Count) { $notes += ('Auf dem PC sind vorinstallierte Werbe-Apps bzw. Beigaben des Herstellers ({0}). Sie belegen Speicherplatz, zeigen teils Werbung und starten zum Teil im Hintergrund. Wenn Sie sie nicht nutzen, können sie gefahrlos entfernt werden – Apps aus dem Microsoft Store lassen sich bei Bedarf jederzeit wieder installieren.' -f ($bloat -join ', ')) }
    $old = @(& $byCat 'Veraltet')
    if ($old.Count) { $notes += ('Es sind veraltete Programme installiert, für die es keine Sicherheitsupdates mehr gibt ({0}). Sie werden heute nicht mehr benötigt und sollten entfernt werden.' -f ($old -join ', ')) }
    return $notes
}

function Get-CustomerNotesFromLog {
    # Übersetzt bekannte Protokollzeilen in Kundensätze (SFC-Reparatur, Norton-Blockade und
    # GOG-Abstürze standen nur im Technikerteil). Kind 'Befund' -> "Was wir festgestellt haben", 'Hinweis' -> "Weitere Hinweise".
    param([AllowEmptyString()][string]$LogText)
    $notes = New-Object 'System.Collections.Generic.List[object]'
    $add = { param($kind,$text) if (-not @($notes | Where-Object { $_.Text -eq $text }).Count) { [void]$notes.Add([pscustomobject]@{Kind=$kind;Text=$text}) } }
    if (-not $LogText) { return @() }
    $repaired = $LogText -match '(beschädigte Dateien gefunden und erfolgreich repariert|found corrupt files and successfully repaired)'
    $swGone = [regex]::Match($LogText, 'Zusatzsoftware seit der Prüfung vom .+? entfernt: ([^\r\n]+)')
    if ($swGone.Success) { & $add 'Befund' ('Folgende Zusatzsoftware wurde entfernt: {0}.' -f $swGone.Groups[1].Value.Trim().TrimEnd('.')) }
    if ($repaired) { & $add 'Befund' 'Beschädigte Windows-Systemdateien wurden gefunden und repariert.' }
    elseif ($LogText -match '(?<!keine )Integritätsverletzungen gefunden|(?<!did not find any )(?<!not )found integrity violations') { & $add 'Befund' 'Einige Windows-Systemdateien sind beschädigt.' }
    if ($LogText -match '(beschädigte Dateien gefunden, konnte .* nicht reparieren|found corrupt files but was unable to fix)') { & $add 'Befund' 'Einige beschädigte Windows-Systemdateien ließen sich nicht reparieren.' }
    if ($LogText -match 'Dateisystemfehler gefunden|found problems with the file system|Fehler im Dateisystem gefunden') { & $add 'Befund' 'Auf der Festplatte wurden Fehler im Dateisystem gefunden.' }
    elseif ($LogText -match 'CHKDSK hat Dateisystemfehler auf .+ im laufenden Betrieb behoben') { & $add 'Befund' 'Kleinere Fehler im Dateisystem der Festplatte wurden während der Prüfung automatisch behoben.' }
    # Virenschutz blockiert Wartungsschritte (z. B. "Der Dienst Norton Tools auf dem Computer. kann nicht beendet werden")
    $avPattern = '(Norton|McAfee|Avast|AVG|Kaspersky|Bitdefender|ESET|Avira|G DATA|G-DATA|F-Secure|Trend Micro|Sophos|Panda|Webroot|Malwarebytes|WISO)'
    foreach ($m in [regex]::Matches($LogText, "konnte nicht gestoppt werden:[^\r\n]*?\b$avPattern")) {
        & $add 'Hinweis' ("Das Virenschutzprogramm ({0}) hat einzelne Wartungsschritte blockiert. Das ist nicht schlimm, kann aber Windows-Updates und Reparaturen verlangsamen oder stören." -f $m.Groups[1].Value)
    }
    # Wiederholt abstürzende Programme (Ereignis Application Error 1000, mindestens 3x)
    $crashes = Get-CrashedPrograms $LogText
    foreach ($n in @($crashes.Keys | Sort-Object { -$crashes[$_] })) {
        if ($crashes[$n] -ge 3) { & $add 'Hinweis' ("Das Programm {0} ist wiederholt abgestürzt ({1}x). Es sollte neu installiert oder, falls nicht benötigt, entfernt werden." -f $n, $crashes[$n]) }
    }
    if ($LogText -match 'automatische Laufwerksoptimierung von Windows ist deaktiviert') { & $add 'Hinweis' 'Die automatische Laufwerkspflege von Windows war ausgeschaltet und sollte wieder eingeschaltet werden.' }
    if ($LogText -match 'ist geöffnet .*Cache übersprungen') { & $add 'Hinweis' 'Der Zwischenspeicher eines geöffneten Browsers wurde nicht bereinigt (Browser war geöffnet).' }
    # Cloud-Speicher bei der Datensicherung (nicht komplett gesichert, Anmeldung auf dem neuen System nötig)
    $services = @([regex]::Matches($LogText, 'HINWEIS Cloud-Speicher: ([^(\r\n]+?) \(') | ForEach-Object { $_.Groups[1].Value.Trim() } | Select-Object -Unique)
    if ($services.Count) { & $add 'Hinweis' ("Auf dem PC wird Cloud-Speicher genutzt ({0}). Diese Daten liegen beim Cloud-Dienst: Auf dem neuen bzw. neu eingerichteten System bitte beim Dienst wieder anmelden. Nur lokal gespeicherte Dateien wurden zusätzlich gesichert." -f ($services -join ', ')) }
    foreach ($note in @(Get-SubscriptionCustomerNotes $LogText)) { & $add 'Hinweis' $note }
    if ($LogText -match 'BEFUND: WlanExt\.exe belegt') { & $add 'Hinweis' 'Der WLAN-Treiber belegt mit der Zeit immer mehr Arbeitsspeicher (bekanntes Problem einiger Intel-WLAN-Treiber). Ein Neustart behebt das vorübergehend; wir empfehlen den WLAN-Treiber des Geräteherstellers.' }
    if ($LogText -match 'HINWEIS Intel-Prozessor Verdacht Schaden:') { & $add 'Befund' 'Der Prozessor gehört zu einer Intel-Serie mit bekanntem, vom Hersteller bestätigtem Stabilitätsfehler, und Windows zeigt bereits passende Abstürze bzw. Hardwarefehler. Der Prozessor kann geschädigt sein; ein Belastungstest klärt das, ein Austausch erfolgt dann über die Herstellergarantie.' }
    elseif ($LogText -match 'HINWEIS Intel-Prozessor:') { & $add 'Befund' 'Der Prozessor gehört zu einer Intel-Serie mit bekanntem, vom Hersteller bestätigtem Stabilitätsfehler. Ein BIOS-Update schützt ihn vor Schäden; wir empfehlen es zeitnah.' }
    if ($LogText -match 'HINWEIS Problemtreiber:') { & $add 'Befund' 'Auf dem Computer ist ein veralteter Treiber eines älteren Brenn- bzw. Bildbearbeitungsprogramms installiert. Mit den aktuellen Windows-Updates kann er verhindern, dass Windows startet (von Microsoft bestätigter Fehler).' }
    # Hardwaretest (CPU/RAM) und Akku in Kundensprache (stand nur im Protokoll)
    $st = [regex]::Match($LogText, 'FEHLER: Rechenfehler bzw\. Absturz im Belastungstest \((\d+) min')
    if ($st.Success) { & $add 'Befund' ('Im Belastungstest ({0} Minuten) hat der Prozessor falsch gerechnet bzw. der Computer ist abgestürzt. Das deutet auf instabile oder beschädigte Hardware hin (Prozessor, Arbeitsspeicher, Kühlung).' -f $st.Groups[1].Value) }
    else {
        $st = [regex]::Match($LogText, 'Erfolgreich: (\d+) min ohne Rechenfehler')
        if ($st.Success) { & $add 'Befund' ('Belastungstest von Prozessor und Arbeitsspeicher: {0} Minuten ohne Fehler.' -f $st.Groups[1].Value) }
        else {
            $st = [regex]::Match($LogText, 'Ohne Fehler, aber nur (\d+) min')
            if ($st.Success) { & $add 'Hinweis' ('Ein kurzer Belastungstest ({0} Minuten) lief ohne Fehler. Für eine sichere Aussage zur Stabilität ist ein längerer Test (30–60 Minuten) nötig.' -f $st.Groups[1].Value) }
        }
    }
    $bat = [regex]::Match($LogText, 'Akku [^\r\n:]*: (\d+) % der ursprünglichen Kapazität')
    # unter 70 % kommt der Kundentext über die Empfehlung "Akku verschlissen"
    if ($bat.Success -and [int]$bat.Groups[1].Value -ge 70 -and [int]$bat.Groups[1].Value -lt 85) { & $add 'Hinweis' ('Der Akku hat noch {0} % seiner ursprünglichen Kapazität (normale Alterung, ein Austausch ist noch nicht nötig).' -f $bat.Groups[1].Value) }
    $netFixes = @([regex]::Matches($LogText, 'NETZWERK BEHOBEN: ([^\r\n(]+)') | ForEach-Object { $_.Groups[1].Value.Trim().TrimEnd('.', ' ', '–') } | Select-Object -Unique)
    if ($netFixes.Count) { & $add 'Befund' ('Netzwerkeinstellungen wurden bereinigt: {0}.' -f ($netFixes -join '; ')) }
    $netCheck = [regex]::Match($LogText, 'Netzwerk-Kontrolle: vorher (\d+) von (\d+), jetzt (\d+) von (\d+)')
    if ($netCheck.Success) { & $add 'Befund' ('Test-Webseiten erreichbar: vorher {0} von {1}, nach der Behebung {2} von {3}.' -f $netCheck.Groups[1].Value, $netCheck.Groups[2].Value, $netCheck.Groups[3].Value, $netCheck.Groups[4].Value) }
    elseif ($LogText -match 'Netzwerk-Ergebnis: (\d+) von (\d+) Webseiten erreichbar') { $r = [regex]::Match($LogText, 'Netzwerk-Ergebnis: (\d+) von (\d+)'); if ($r.Groups[1].Value -ne $r.Groups[2].Value) { & $add 'Befund' ('Bei der Netzwerkprüfung waren {0} von {1} Test-Webseiten erreichbar.' -f $r.Groups[1].Value, $r.Groups[2].Value) } }
    if ($LogText -match 'OST-Datei\(en\) nicht gesichert') { & $add 'Hinweis' 'Outlook-Postfächer werden nach der Anmeldung in Outlook automatisch neu geladen; dafür werden die Zugangsdaten der E-Mail-Konten benötigt.' }
    return $notes.ToArray()
}

function Get-KitRecentCustomers {
    # Kundenordner unter Berichte-Logs, neuester Termin zuerst (wie die Kundenabfrage des WinLiveStick).
    $base = Get-KitReportsBase
    if (-not (Test-Path -LiteralPath $base -PathType Container)) { return @() }
    $list = New-Object 'System.Collections.Generic.List[object]'
    foreach ($dir in @(Get-ChildItem -LiteralPath $base -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -notlike '_*' -and $_.Name -ne 'Ohne_Termin' })) {
        $visits = @(Get-ChildItem -LiteralPath $dir.FullName -Directory -ErrorAction SilentlyContinue | Sort-Object Name)
        $last = if ($visits.Count) { $visits[-1].Name } else { '' }
        $sort = if ($last -match '^\d{4}-\d{2}-\d{2}_\d{2}-\d{2}') { $last } else { $dir.LastWriteTime.ToString('yyyy-MM-dd_HH-mm') }
        [void]$list.Add([pscustomobject]@{ Name = $dir.Name; Count = $visits.Count; Last = $last; Sort = $sort })
    }
    return @($list.ToArray() | Sort-Object Sort -Descending)
}

function Format-KitVisitName {
    param([string]$Name)
    if ($Name -match '^(\d{4})-(\d{2})-(\d{2})_(\d{2})-(\d{2})(?:-\d{2})?\s*(.*)$') { return ('{2}.{1}.{0} {3}:{4} Uhr{5}' -f $Matches[1], $Matches[2], $Matches[3], $Matches[4], $Matches[5], $(if ($Matches[6]) { ' · ' + $Matches[6] } else { '' })) }
    return $Name
}

function Show-KitCustomerDialog {
    # Kundenauswahl wie beim WinLiveStick: Name eingeben oder bekannten Kunden anklicken (Doppelklick übernimmt);
    # Rückgabe @{Mode='new';Name;Folder}.
    $scale = 1.0; try { $g = [Drawing.Graphics]::FromHwnd([IntPtr]::Zero); $scale = $g.DpiX / 96.0; $g.Dispose() } catch {}
    $px = { param($v) [int][Math]::Round($v * $scale) }
    $customers = @(); try { $customers = @(Get-KitRecentCustomers | Select-Object -First 12) } catch {}
    $form = [Windows.Forms.Form]::new(); $form.Text = 'Kunde'; $form.StartPosition = 'CenterParent'; $form.FormBorderStyle = 'FixedDialog'; $form.MaximizeBox = $false; $form.MinimizeBox = $false; $form.ShowInTaskbar = $false
    $form.AutoScaleMode = [Windows.Forms.AutoScaleMode]::None; $form.ClientSize = [Drawing.Size]::new((& $px 720), (& $px 520)); $form.BackColor = [Drawing.Color]::FromArgb(230, 238, 247); $form.Font = [Drawing.Font]::new('Segoe UI', 10)
    try { $iconPath = Join-Path $PSScriptRoot 'GUI-Assets\system-service-kit.exe.ico'; if (Test-Path -LiteralPath $iconPath) { $form.Icon = [Drawing.Icon]::new($iconPath) } } catch {}
    $head = [Windows.Forms.Label]::new(); $head.Location = [Drawing.Point]::new(0, 0); $head.Size = [Drawing.Size]::new($form.ClientSize.Width, (& $px 62)); $head.Padding = [Windows.Forms.Padding]::new((& $px 16), (& $px 8), (& $px 16), 0)
    $head.BackColor = [Drawing.Color]::FromArgb(31, 116, 218); $head.ForeColor = [Drawing.Color]::White; $head.Font = [Drawing.Font]::new('Segoe UI Semibold', 13)
    $head.Text = 'Kunde für dieses Gerät'; $head.Font = [Drawing.Font]::new('Segoe UI Semibold', 12); $head.Padding = [Windows.Forms.Padding]::new((& $px 16), (& $px 6), (& $px 16), 0); $head.Text += "`r`n"; $head.Text += 'Ablage: Berichte-Logs\<Kunde>\<Datum Uhrzeit Computer>'
    $label = [Windows.Forms.Label]::new(); $label.Text = 'Name oder Auftragsnummer:'; $label.Location = [Drawing.Point]::new((& $px 18), (& $px 76)); $label.AutoSize = $true; $label.ForeColor = [Drawing.Color]::FromArgb(18, 50, 79)
    $box = [Windows.Forms.TextBox]::new(); $box.Location = [Drawing.Point]::new((& $px 18), (& $px 100)); $box.Size = [Drawing.Size]::new((& $px 684), (& $px 30)); $box.Font = [Drawing.Font]::new('Segoe UI', 12); $box.MaxLength = 80
    $hint = [Windows.Forms.Label]::new(); $hint.Location = [Drawing.Point]::new((& $px 18), (& $px 138)); $hint.Size = [Drawing.Size]::new((& $px 684), (& $px 20)); $hint.ForeColor = [Drawing.Color]::FromArgb(91, 112, 137); $hint.Font = [Drawing.Font]::new('Segoe UI', 9)
    $hint.Text = if ($customers.Count) { 'Unten anklicken übernimmt den Namen, Doppelklick übernimmt sofort. Leer lassen = "Ohne Kundenname".' } else { 'Leer lassen = "Ohne Kundenname".' }
    $list = [Windows.Forms.ListView]::new(); $list.Location = [Drawing.Point]::new((& $px 18), (& $px 162)); $list.Size = [Drawing.Size]::new((& $px 684), (& $px 296)); $list.View = 'Details'; $list.FullRowSelect = $true; $list.MultiSelect = $false; $list.HideSelection = $false
    $list.HeaderStyle = 'Nonclickable'; $list.Font = [Drawing.Font]::new('Segoe UI', 10)
    [void]$list.Columns.Add('Kunde', (& $px 210)); [void]$list.Columns.Add('Zuletzt', (& $px 285)); [void]$list.Columns.Add('', (& $px 165)); $list.ShowItemToolTips = $true
    foreach ($c in $customers) {
        $item = [Windows.Forms.ListViewItem]::new([string]$c.Name)
        [void]$item.SubItems.Add($(if ($c.Last) { 'zuletzt ' + (Format-KitVisitName $c.Last) } else { 'noch nichts abgelegt' })); [void]$item.SubItems.Add(('{0}x bearbeitet' -f $c.Count))
        $item.Tag = @{ Kind = 'known'; Name = [string]$c.Name }; $item.ForeColor = [Drawing.Color]::FromArgb(18, 50, 79)
        [void]$list.Items.Add($item)
    }
    $ok = [Windows.Forms.Button]::new(); $ok.Text = 'Übernehmen'; $ok.Location = [Drawing.Point]::new((& $px 452), (& $px 472)); $ok.Size = [Drawing.Size]::new((& $px 250), (& $px 36))
    $ok.BackColor = [Drawing.Color]::FromArgb(26, 143, 76); $ok.ForeColor = [Drawing.Color]::White; $ok.FlatStyle = 'Flat'; $ok.FlatAppearance.BorderSize = 0; $ok.Font = [Drawing.Font]::new('Segoe UI Semibold', 10.5)
    $none = [Windows.Forms.Button]::new(); $none.Text = 'Ohne Kundenname'; $none.Location = [Drawing.Point]::new((& $px 18), (& $px 472)); $none.Size = [Drawing.Size]::new((& $px 170), (& $px 36))
    $form.Controls.AddRange(@($head, $label, $box, $hint, $list, $ok, $none)); $form.AcceptButton = $ok
    $script:CustDlg = @{ Form = $form; Box = $box; List = $list; Ok = $ok; Hint = $hint; Result = $null }
    $ok.Add_Click({ Complete-KitCustomerDialog })
    $none.Add_Click({ $d = $script:CustDlg; $d.Box.Text = ''; if ($d.List.SelectedItems.Count) { $d.List.SelectedItems[0].Selected = $false }; Complete-KitCustomerDialog })
    $list.Add_SelectedIndexChanged({ $d = $script:CustDlg; if ($d.List.SelectedItems.Count) { $tag = $d.List.SelectedItems[0].Tag; $d.Box.Text = [string]$tag.Name; } })
    $list.Add_DoubleClick({ if ($script:CustDlg.List.SelectedItems.Count) { Complete-KitCustomerDialog } })
    $box.Add_TextChanged({ $d = $script:CustDlg; if ($d.List.SelectedItems.Count -and [string]$d.List.SelectedItems[0].Tag.Name -ne $d.Box.Text.Trim()) { $d.List.SelectedItems[0].Selected = $false } })
    $form.Add_Shown({ [void]$script:CustDlg.Box.Focus() })
    [void]$form.ShowDialog($script:MainForm); $form.Dispose()
    $result = $script:CustDlg.Result; $script:CustDlg = $null
    if ($result) { return $result }
    return @{ Mode = 'new'; Name = 'Ohne Kundenname'; Folder = (ConvertTo-KitFolderName 'Ohne Kundenname') }
}

function Complete-KitCustomerDialog {
    $d = $script:CustDlg; if (-not $d) { return }
    $name = ConvertTo-KitLatinName $d.Box.Text.Trim()
    $sel = if ($d.List.SelectedItems.Count) { $d.List.SelectedItems[0].Tag } else { $null }
    if (-not $name) { $name = 'Ohne Kundenname' }
    $folder = ConvertTo-KitFolderName $name
    if (-not $folder) { $d.Hint.Text = 'Bitte einen gültigen Namen eingeben (Buchstaben/Zahlen).'; $d.Hint.ForeColor = [Drawing.Color]::FromArgb(200, 55, 45); return }
    # Aus der Liste gewählt = bewusst übernommen; getippter Name eines vorhandenen Ordners -> nachfragen (gleichnamiger anderer Kunde?).
    $picked = ($sel -and $sel.Name -eq $name)
    $customerDir = Join-Path (Get-KitReportsBase) $folder
    if (-not $picked -and $name -ne 'Ohne Kundenname' -and (Test-Path -LiteralPath $customerDir -PathType Container)) {
        $visits = @(Get-ChildItem -LiteralPath $customerDir -Directory -ErrorAction SilentlyContinue | Sort-Object Name)
        $last = if ($visits.Count) { Format-KitVisitName $visits[-1].Name } else { '–' }
        $answer = [Windows.Forms.MessageBox]::Show($d.Form, ("Den Kunden '{0}' gibt es bereits ({1}x bearbeitet, zuletzt: {2}).`r`n`r`nJa = übernehmen (neue Ablage im vorhandenen Kundenordner)`r`nNein = anderen Namen eingeben (z. B. gleichnamiger anderer Kunde)" -f $folder, $visits.Count, $last), 'Kunde bereits vorhanden', 'YesNo', 'Question')
        if ($answer -ne [Windows.Forms.DialogResult]::Yes) { [void]$d.Box.Focus(); $d.Box.SelectAll(); return }
    }
    $d.Result = @{ Mode = 'new'; Name = $name; Folder = $folder }; $d.Form.Close()
}

# ===================== Abschlussbericht – GLEICHER Block in WinLiveStick.ps1 und System-Service-Kit.ps1 (bei Änderungen beide anpassen) =====================
# Jede Sitzung (Sitzungsordner Berichte-Logs\<Kunde>\<Datum_Uhrzeit Computer>) hat ihren Einzelbericht und speichert ihre Aufgaben:
#   Stick-Aufgaben.jsonl (WinLiveStick, Rohformat; ältere Stick-Termine: Berichte-Logs\_Sitzung\…aufgaben.jsonl)
#   Kit-Aufgaben.jsonl   (System-Service-Kit, bereits kundentauglich aufbereitet)
# Der Abschlussbericht fasst die Sitzungen eines Falls chronologisch zusammen (ein Bericht für den Kunden):
#   Berichte-Logs\<Kunde>\Abschlussbericht_<Kunde>_<Datum der ersten Sitzung>.html – gleicher Fall = dieselbe Datei wird fortgeschrieben.

function ConvertTo-FinalHtml { param([AllowNull()][object]$Text) if ($null -eq $Text) { return '' }; return [Net.WebUtility]::HtmlEncode([string]$Text) }

function ConvertFrom-FinalDate {
    param([AllowNull()][object]$Value)
    if ($Value -is [datetime]) { return $Value }
    $d = [datetime]::MinValue
    if ([datetime]::TryParseExact([string]$Value, 'yyyy-MM-dd HH:mm:ss', [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$d)) { return $d }
    return $null
}

function ConvertFrom-StickTaskRecord {
    # Stick-Rohdatensatz -> einheitlicher Datensatz (Kundensätze wie im Einzelbericht des Sticks).
    param($Raw)
    $start = ConvertFrom-FinalDate $Raw.Start; if (-not $start) { return $null }
    $details = @($Raw.Details | Where-Object { $_ -and $_.Name })
    $status = [string]$Raw.Status
    if ($status -eq 'Erfolgreich' -and @($details | Where-Object { [string]$_.Value -cmatch '^Hinweis' }).Count) { $status = 'Hinweis' }
    $plain = New-Object 'System.Collections.Generic.List[string]'; $warnings = New-Object 'System.Collections.Generic.List[string]'; $abo = @()
    foreach ($p in @($Raw.Plain)) { if ($p) { [void]$plain.Add([string]$p) } }
    foreach ($d in $details) {
        $v = [string]$d.Value
        switch ([string]$d.Name) {
            'Festplattenzustand (SMART)' { if ($v -match '^Schlecht') { [void]$plain.Add('Die Festplatte meldet einen drohenden Ausfall. Ihre Daten sind gefährdet.') } elseif ($v -match '^Vorsicht') { [void]$plain.Add('Die Festplatte zeigt erste Verschleißerscheinungen.') } }
            'Befund beim Start' { if ($v -match 'lief Windows ohne Neustart bis (\d{2}\.\d{2}\.\d{4})') { [void]$plain.Add(('Windows lief zuletzt am {0} und startet seitdem nicht mehr normal.' -f $Matches[1])) } elseif ($v -match 'letzter erfolgreicher Start:\s*(\d{2}\.\d{2}\.\d{4})') { [void]$plain.Add(('Windows startet seit dem {0} nicht mehr normal.' -f $Matches[1])) } }
            'Ermittelte Fehlerursache' { if ($v -match 'kumulatives Windows-Update') { [void]$plain.Add('Ein fehlerhaftes Windows-Update verhindert den normalen Start.') } }
            'Bluescreens' { if ($v -match '^(\d+)\s' -and [int]$Matches[1] -gt 1) { [void]$plain.Add('Windows ist mehrfach mit einem Bluescreen abgestürzt.') } else { [void]$plain.Add('Windows ist mit einem Bluescreen abgestürzt.') } }
            'Unvollständiger Update-Vorgang' { [void]$plain.Add('Ein Windows-Update wurde nicht vollständig installiert.') }
            'Vollständigkeit' { if ($v -match '^Achtung') { [void]$plain.Add('Einige Dateien konnten nicht gesichert werden (Liste liegt vor).') } }
            'Dateisystemprüfung (CHKDSK)' { if ($v -match '^Behoben') { [void]$plain.Add('Auf der Festplatte wurden Fehler im Dateisystem gefunden und behoben (häufige Ursache: PC ausgeschaltet, ohne Windows herunterzufahren).') } }
            'Treiber deaktiviert' { if ($v -match '(?i)PxHlpa64') { [void]$plain.Add('Ein veralteter Treiber einer älteren Brenn- bzw. Bildbearbeitungssoftware hat den Start von Windows verhindert (von Microsoft bestätigter Fehler). Der Treiber wurde abgeschaltet.') } }
            'Zusatzsoftware' { foreach ($part in ($v -split ';\s*')) { if ($part) { $abo += ('HINWEIS Zusatzsoftware: ' + $part) } } }
            'Abo-Software' { foreach ($part in ($v -split ';\s*')) { if ($part) { $abo += ('HINWEIS Zusatzsoftware: ' + $part) } } }
            'Empfehlung' { if ($v) { [void]$warnings.Add($v) } }
        }
    }
    $notes = @(); if ($abo.Count) { $notes = @(Get-SubscriptionCustomerNotes ($abo -join "`r`n")) }
    $plan = @(foreach ($p in @($Raw.Plan)) { if ($p -and $p.Title) { [pscustomobject]@{ TaskId = [string]$p.TaskId; Title = [string]$p.Title; Reason = [string]$p.Reason; Plain = [string]$p.Plain; Steps = @($p.Steps | Where-Object { $_ }) } } })
    return [pscustomobject]@{
        Source = 'Stick'; TaskId = [string]$Raw.TaskId; Title = $(if ($Raw.TaskId -eq 'Diagnose') { 'Fehleranalyse (Startproblem)' } else { [string]$Raw.Title })
        Status = $status; Message = [string]$Raw.Message; Start = $start; End = (ConvertFrom-FinalDate $Raw.End); Version = [string]$Raw.Version
        Plain = $plain.ToArray(); Notes = $notes; Warnings = $warnings.ToArray(); Details = $details; Tech = @($Raw.Tech | Where-Object { $_ }); Plan = $plan; LogName = ''
    }
}

function ConvertFrom-KitTaskJson {
    param($Raw)
    $start = ConvertFrom-FinalDate $Raw.Start; if (-not $start) { return $null }
    $plan = @(foreach ($p in @($Raw.Plan)) { if ($p -and $p.Title) { [pscustomobject]@{ TaskId = ''; Title = [string]$p.Title; Reason = ''; Plain = ''; Steps = @($p.Steps | Where-Object { $_ }) } } })
    return [pscustomobject]@{
        Source = 'Kit'; TaskId = [string]$Raw.TaskId; Title = [string]$Raw.Title; Status = [string]$Raw.Status; Message = [string]$Raw.Message
        Start = $start; End = (ConvertFrom-FinalDate $Raw.End); Version = [string]$Raw.Version
        Plain = @($Raw.Plain | Where-Object { $_ }); Notes = @($Raw.Notes | Where-Object { $_ }); Warnings = @($Raw.Repairs | Where-Object { $_ })
        Details = @($Raw.Details | Where-Object { $_ -and $_.Name }); Tech = @($Raw.Tech | Where-Object { $_ }); Plan = $plan; LogName = [string]$Raw.LogName
    }
}

function Get-FinalSessions {
    # Alle Sitzungen eines Kundenordners mit ihren Aufgaben, älteste zuerst.
    param([string]$CustomerDir)
    $list = New-Object 'System.Collections.Generic.List[object]'
    if (-not $CustomerDir -or -not (Test-Path -LiteralPath $CustomerDir -PathType Container)) { return @() }
    $base = Split-Path -Parent $CustomerDir; $customerFolder = Split-Path -Leaf $CustomerDir
    $legacy = $null   # ältere Stick-Sitzungen ohne Stick-Aufgaben.jsonl: Zeilen aus _Sitzung (einmal gelesen)
    foreach ($dir in @(Get-ChildItem -LiteralPath $CustomerDir -Directory -ErrorAction SilentlyContinue)) {
        if ($dir.Name -notmatch '^(\d{4}-\d{2}-\d{2}_\d{2}-\d{2})(?:-\d{2})?\s*(.*)$') { continue }
        $started = [datetime]::ParseExact($Matches[1], 'yyyy-MM-dd_HH-mm', [Globalization.CultureInfo]::InvariantCulture); $device = $Matches[2].Trim()
        $records = New-Object 'System.Collections.Generic.List[object]'; $seen = @{}
        $sources = New-Object 'System.Collections.Generic.List[object]'
        $stickFile = Join-Path $dir.FullName 'Stick-Aufgaben.jsonl'
        if (Test-Path -LiteralPath $stickFile -PathType Leaf) { foreach ($l in [IO.File]::ReadAllLines($stickFile, [Text.Encoding]::UTF8)) { [void]$sources.Add(@('Stick', $l)) } }
        elseif (@(Get-ChildItem -LiteralPath $dir.FullName -Directory -Filter 'Logs_*' -ErrorAction SilentlyContinue).Count) {
            if ($null -eq $legacy) {
                $legacy = New-Object 'System.Collections.Generic.List[string]'; $session = Join-Path $base '_Sitzung'
                $files = @(); if (Test-Path -LiteralPath (Join-Path $session 'aufgaben.jsonl') -PathType Leaf) { $files += (Join-Path $session 'aufgaben.jsonl') }
                $files += @(Get-ChildItem -LiteralPath (Join-Path $session 'Erledigt') -Filter '*aufgaben.jsonl' -File -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })
                foreach ($f in $files) { try { foreach ($l in [IO.File]::ReadAllLines($f, [Text.Encoding]::UTF8)) { [void]$legacy.Add($l) } } catch {} }
            }
            $needle = '\' + $customerFolder + '\' + $dir.Name + '\'
            foreach ($l in $legacy) { if ($l.IndexOf($needle.Replace('\', '\\'), [StringComparison]::OrdinalIgnoreCase) -ge 0) { [void]$sources.Add(@('Stick', $l)) } }
        }
        $kitFile = Join-Path $dir.FullName 'Kit-Aufgaben.jsonl'
        if (Test-Path -LiteralPath $kitFile -PathType Leaf) { foreach ($l in [IO.File]::ReadAllLines($kitFile, [Text.Encoding]::UTF8)) { [void]$sources.Add(@('Kit', $l)) } }
        foreach ($src in $sources) {
            $line = [string]$src[1]; if (-not $line.Trim()) { continue }
            try { $raw = $line | ConvertFrom-Json } catch { continue }
            $key = '{0}|{1}|{2}' -f $src[0], $raw.Title, $raw.Start; if ($seen.ContainsKey($key)) { continue }; $seen[$key] = $true
            $rec = if ($src[0] -eq 'Stick') { ConvertFrom-StickTaskRecord $raw } else { ConvertFrom-KitTaskJson $raw }
            if ($rec) { [void]$records.Add($rec) }
        }
        if (-not $records.Count) { continue }
        $sorted = @($records.ToArray() | Sort-Object Start)
        $hasStick = @($sorted | Where-Object { $_.Source -eq 'Stick' }).Count -gt 0; $hasKit = @($sorted | Where-Object { $_.Source -eq 'Kit' }).Count -gt 0
        $label = if ($hasStick -and $hasKit) { 'Service-Stick + System-Service-Kit' } elseif ($hasKit) { 'System-Service-Kit (im laufenden Windows)' } else { 'Service-Stick (ohne Windows-Start)' }
        [void]$list.Add([pscustomobject]@{ Name = $dir.Name; Dir = $dir.FullName; Started = $started; Device = $device; Label = $label; Records = $sorted })
    }
    return @($list.ToArray() | Sort-Object Started)
}

function Get-FinalCaseSessions {
    # Aktueller Fall: neueste Sitzung und davor alle, solange zwischen zwei Sitzungen höchstens 14 Tage liegen.
    param([object[]]$Sessions)
    $s = @($Sessions | Sort-Object Started); if (-not $s.Count) { return @() }
    $i = $s.Count - 1
    while ($i -gt 0) {
        $prevEnd = @($s[$i - 1].Records)[-1].Start
        if (($s[$i].Started - $prevEnd).TotalDays -gt 14) { break }
        $i--
    }
    return @($s[$i..($s.Count - 1)])
}

function Get-FinalReportPath {
    param([string]$CustomerDir, [string]$Customer, [object[]]$Sessions)
    $safe = (($Customer -replace '[^\p{L}\p{N}.-]+', '_').Trim('_', '.')); if (-not $safe) { $safe = 'Kunde' }
    $first = @($Sessions | Sort-Object Started)[0].Started
    return (Join-Path $CustomerDir ('Abschlussbericht_{0}_{1:yyyy-MM-dd}.html' -f $safe, $first))
}

function Get-FinalMainCause {
    # Hauptursache (bekannter Problemtreiber, z. B. PxHlpa64.sys) und ihr aktueller Stand für die Kundenberichte.
    # Records: Datensätze in zeitlicher Reihenfolge (Source Stick/Kit, Details Name/Value, Tech-Zeilen). Rückgabe $null oder File/Cause/State/Fixed.
    param([object[]]$Records)
    $known = @($script:KnownProblemDrivers | ForEach-Object { [string]$_.File })
    $file = $null; $state = $null; $byStick = $false; $kitAfter = $false
    foreach ($r in @($Records)) {
        if (-not $r) { continue }
        $isKit = [string]$r.Source -eq 'Kit'
        foreach ($d in @($r.Details)) {
            if (-not $d) { continue }; $v = [string]$d.Value
            if ([string]$d.Name -eq 'Bekannter Problemtreiber' -and $v -match '^(\S+\.sys)') { $file = $Matches[1]; $state = 'vorhanden'; $byStick = $true; $kitAfter = $false }
            elseif ([string]$d.Name -eq 'Treiber deaktiviert' -and $v -match '^(\S+\.sys)' -and ($known -contains $Matches[1] -or $file -eq $Matches[1])) { $file = $Matches[1]; $state = 'abgeschaltet'; $byStick = $true; $kitAfter = $false }
        }
        $tech = @($r.Tech | ForEach-Object { [string]$_ })
        foreach ($t in $tech) {
            if ($t -match '^HINWEIS Problemtreiber: .*?([^\\\s]+\.sys) Version') { $file = $Matches[1]; $state = 'vorhanden' }
            elseif ($t -match '^Problemtreiber (\S+\.sys): abgeschaltet') { $file = $Matches[1]; $state = 'abgeschaltet' }
            elseif ($t -match '^Problemtreiber (\S+\.sys): Datei entfernt') { $file = $Matches[1]; $state = 'entfernt' }
        }
        # Spätere Prüfung findet den Treiber gar nicht mehr (auch nicht umbenannt) -> vollständig entfernt.
        if ($isKit -and $file -and $state -eq 'abgeschaltet' -and @($tech | Where-Object { $_ -match '^Bekannte Problemtreiber .*keine gefunden' }).Count -and -not @($tech | Where-Object { $_ -match '^Problemtreiber \S+: abgeschaltet' }).Count) { $state = 'entfernt' }
        if ($isKit -and $file) { $kitAfter = $true }
    }
    if (-not $file) { return $null }
    $verb = if ($byStick) { 'hat den Start von Windows verhindert' } else { 'kann den Start von Windows verhindern' }
    $cause = if ($file -match '(?i)^PxHlpa64') { "Der Treiber PxHlpa64.sys einer älteren Brenn- bzw. Bildbearbeitungssoftware (z. B. Roxio, Sonic, Corel oder ältere Photoshop Elements) verträgt sich nicht mit den aktuellen Windows-Updates und $verb (von Microsoft bestätigter Fehler)." } else { "Der Treiber $file ist als Ursache für Startprobleme bekannt und $verb." }
    $text = switch ($state) {
        'entfernt' { 'Behoben: Der Treiber wurde vollständig entfernt.' }
        'abgeschaltet' { if ($kitAfter) { 'Behoben: Der Treiber wurde abgeschaltet – Windows startet wieder normal.' } else { 'Behoben: Der Treiber wurde abgeschaltet.' } }
        default { 'Noch nicht behoben: Der Treiber ist weiterhin vorhanden und kann den Start von Windows jederzeit wieder verhindern.' }
    }
    return [pscustomobject]@{ File = $file; Cause = $cause; State = $text; Fixed = ($state -ne 'vorhanden') }
}

function ConvertTo-FinalMainCauseHtml {
    param($Main)
    if (-not $Main) { return '' }
    $color = if ($Main.Fixed) { '#0a7a2f' } else { '#b00020' }
    return ('<h2>Hauptursache</h2><p style="margin:1mm 0">{0}</p><p style="margin:1mm 0;font-weight:600;color:{1}">{2}</p>' -f (ConvertTo-FinalHtml $Main.Cause), $color, (ConvertTo-FinalHtml $Main.State))
}

$script:FilesDamaged = @('Windows-Systemdateien sind beschädigt.', 'Einige Windows-Systemdateien sind beschädigt.')
$script:FilesRepaired = 'Windows-Systemdateien waren beschädigt und wurden repariert.'
$script:FilesRepairRec = 'Reparatur der Windows-Systemdateien'
function Test-SystemFilesRepaired {
    # Nachweislich erfolgreiche Reparatur (gleich im Python-Kit): DISM RestoreHealth ohne Fehler und SFC sauber bzw. repariert.
    param([string]$Text)
    return ($Text -match '(?im)^(\[\d{2}:\d{2}:\d{2}\]\s*)?DISM RestoreHealth\b.* beendet mit Code (0|3010)\.' -and
        $Text -match '(?i)keine Integritätsverletzungen|did not find any integrity violations|beschädigte Dateien gefunden und erfolgreich repariert|found corrupt files and successfully repaired' -and
        $Text -notmatch '(?i)beschädigte Dateien gefunden, konnte .* nicht reparieren|found corrupt files but was unable to fix')
}

function New-FinalReportHtml {    # Nur der Kundenteil: alle Sitzungen chronologisch in einem Bericht (Technikerteil steht in den Einzelberichten).
    param([string]$Customer, [object[]]$Sessions, $Hardware, [string]$ComputerName, [string]$LogoBase64, [string[]]$HeaderLines, [string]$MadeWith, [string]$Remark)
    $h = { param($v) ConvertTo-FinalHtml $v }
    $hw = { param($v) (ConvertTo-FinalHtml $v) -replace "`r?`n", '<br>' }
    $sessions = @($Sessions | Sort-Object Started)
    $all = @($sessions | ForEach-Object { $_.Records } | Sort-Object Start)
    $now = Get-Date
    $lastKit = @($all | Where-Object { $_.Source -eq 'Kit' } | ForEach-Object { $_.Start } | Sort-Object) | Select-Object -Last 1
    # Startet Windows inzwischen wieder (spätere Arbeiten im laufenden Windows), gelten Startbefunde/-empfehlungen als Vergangenheit.
    $runsLater = { param($r) ($r.Source -eq 'Stick' -and $lastKit -and $lastKit -gt $r.Start) }
    # Überholte Ergebnisse : Lief dieselbe Kit-Prüfung später erneut (abgeschlossen), gelten nur deren Befunde und
    # Empfehlungen; Sätze über Erledigtes (wurde/behoben/repariert/entfernt/abgeschaltet) bleiben. Zusatzsoftware: Stand der letzten Prüfung,
    # zwischenzeitlich entfernte Programme als Befund.
    $swTitles = @('Windows-Systemdiagnose', 'Leistungsanalyse', 'Fehleranalyse (Startproblem)')
    $finished = { param($r) [string]$r.Status -in 'Erfolgreich', 'Hinweis' }
    $supersededBy = { param($r, [switch]$Software) @($all | Where-Object { $_.Start -gt $r.Start -and (& $finished $_) -and $(if ($Software) { $swTitles -contains [string]$_.Title } else { $_.Source -eq 'Kit' -and [string]$_.Title -eq [string]$r.Title }) }).Count -gt 0 }
    $historic = '(?i)\b(wurden?|behoben|repariert|entfernt|abgeschaltet)\b'
    $swOf = { param($r) $names = @(); foreach ($t in @($r.Tech)) { if ([string]$t -match '^HINWEIS (?:Zusatzsoftware|Abo-Software): (.+?)\s*(\[[^\]]*\])?\s*$') { $names += $Matches[1].Trim() } }; foreach ($d in @($r.Details)) { if ($d -and [string]$d.Name -in 'Zusatzsoftware', 'Abo-Software') { foreach ($part in ([string]$d.Value -split ';\s*')) { if ($part -match '^(.+?)\s*(\[[^\]]*\])?\s*$' -and $Matches[1].Trim()) { $names += $Matches[1].Trim() } } } }; $names | Select-Object -Unique }
    $swChecks = @($all | Where-Object { $swTitles -contains [string]$_.Title -and (& $finished $_) })
    $swRemoved = @()
    if ($swChecks.Count -gt 1) { $nowSw = @(& $swOf $swChecks[-1]); $before = @($swChecks[0..($swChecks.Count - 2)] | ForEach-Object { & $swOf $_ } | Select-Object -Unique); $swRemoved = @($before | Where-Object { $nowSw -notcontains $_ }) }
    # ---- Befunde
    $plain = New-Object 'System.Collections.Generic.List[string]'
    $add = { param($t) if (-not $t) { return }; $k = $t.TrimEnd('.'); if (@($plain | Where-Object { $_.StartsWith($k) -or $t.StartsWith($_.TrimEnd('.')) }).Count) { return }; [void]$plain.Add($t) }
    # Schaden an den Systemdateien später erfolgreich repariert -> als erledigt nennen, keine Empfehlung mehr.
    $repaired = @($all | Where-Object { $_.Source -eq 'Kit' -and (& $finished $_) -and (Test-SystemFilesRepaired (@($_.Tech) -join "`n")) } | ForEach-Object { $_.Start } | Sort-Object) | Select-Object -Last 1
    $hasLastRun = @($all | ForEach-Object { $_.Plain } | Where-Object { [string]$_ -match '^Windows lief zuletzt am' }).Count -gt 0
    foreach ($r in $all) {
        foreach ($p in @($r.Plain)) {
            $p = [string]$p
            if ($hasLastRun -and $p -match '^Windows startet seit dem') { continue }
            if ($p -like 'Folgende Zusatzsoftware wurde entfernt*') { continue }
            if ($repaired -and $r.Start -lt $repaired -and $script:FilesDamaged -contains $p) { $p = $script:FilesRepaired }
            if ($r.Source -eq 'Kit' -and $p -notmatch $historic -and (& $supersededBy $r)) { continue }            if (& $runsLater $r) { $p = $p -replace 'und startet seitdem nicht mehr normal', 'und startete danach nicht mehr normal' -replace '^Windows startet seit dem (\S+) nicht mehr normal', 'Windows startete ab dem $1 nicht mehr normal' -replace 'verhindert den normalen Start', 'verhinderte den normalen Start' }
            & $add $p
        }
    }
    if ($swRemoved.Count) { & $add ('Folgende Zusatzsoftware wurde entfernt: {0}.' -f ($swRemoved -join ', ')) }
    if ($plain.Contains('Beschädigte Windows-Systemdateien wurden gefunden und repariert.')) { [void]$plain.Remove('Einige Windows-Systemdateien sind beschädigt.') }
    if (@($plain | Where-Object { $script:FilesDamaged -contains $_ -or $_ -eq 'Beschädigte Windows-Systemdateien wurden gefunden und repariert.' }).Count) { [void]$plain.Remove($script:FilesRepaired) }
    # Treiber später abgeschaltet: nur den Satz mit dem Ergebnis zeigen.
    if (@($plain | Where-Object { $_ -match 'Treiber wurde abgeschaltet' }).Count) { foreach ($p in @($plain | Where-Object { $_ -match '^Ein veralteter Treiber' -and $_ -notmatch 'abgeschaltet' })) { [void]$plain.Remove($p) } }
    $notes = New-Object 'System.Collections.Generic.List[string]'
    # Gleicher Hinweis mit unterschiedlicher Programmliste (Stick + Kit): den mit der längsten Liste behalten.
    $noteByKey = [ordered]@{}
    foreach ($r in $all) { if ($swTitles -contains [string]$r.Title -and (& $supersededBy $r -Software)) { continue }; foreach ($n in @($r.Notes)) { if (-not $n) { continue }; $n = [string]$n; $key = $n -replace '\([^)]*\)', '()'; if (-not $noteByKey.Contains($key) -or $n.Length -gt ([string]$noteByKey[$key]).Length) { $noteByKey[$key] = $n } } }
    foreach ($n in $noteByKey.Values) { [void]$notes.Add([string]$n) }
    # ---- Empfehlungen (erledigte bzw. überholte weglassen, Technikbefehle kundentauglich)
    $recs = New-Object 'System.Collections.Generic.List[string]'
    $lastDiag = @($all | Where-Object { $_.Source -eq 'Stick' -and $_.TaskId -eq 'Diagnose' }) | Select-Object -Last 1
    if ($lastDiag -and -not (& $runsLater $lastDiag)) {
        $done = @($all | Where-Object { $_.Status -eq 'Erfolgreich' -and $_.TaskId -and $_.Start -ge $lastDiag.Start } | ForEach-Object { $_.TaskId })
        foreach ($p in @($lastDiag.Plan | Select-Object -First 2)) { if ($p.Plain -and -not ($p.TaskId -and $done -contains $p.TaskId) -and -not $recs.Contains($p.Plain)) { [void]$recs.Add($p.Plain) } }
    }
    foreach ($r in $all) {
        if ($r.Source -eq 'Kit' -and (& $supersededBy $r)) { continue }
        foreach ($w in @($r.Warnings)) {            $w = [string]$w; if (-not $w) { continue }
            if ($repaired -and $r.Start -lt $repaired -and $w -eq $script:FilesRepairRec) { continue }
            if (& $runsLater $r) {
                # Windows lief danach wieder: "PC normal starten" ist erledigt.
                if ($w -match '^PC normal starten' -and $w -notmatch 'Programm') { continue }
                if ($w -match '^PC normal starten; danach das zugehörige Programm') {
                    # Spätere Kit-Prüfung findet den Problemtreiber gar nicht mehr (Datei gelöscht, nicht nur umbenannt) -> erledigt.
                    $drvCheck = @($all | Where-Object { $_.Source -eq 'Kit' -and $_.Start -gt $r.Start -and @($_.Tech | Where-Object { [string]$_ -match '^Bekannte Problemtreiber .*keine gefunden' }).Count }) | Select-Object -Last 1
                    if ($drvCheck -and -not @($drvCheck.Tech | Where-Object { [string]$_ -match '^Problemtreiber \S+: abgeschaltet' }).Count) { continue }
                    $w = if (@($all | ForEach-Object { $_.Details } | Where-Object { [string]$_.Name -eq 'Treiber deaktiviert' -and [string]$_.Value -match '(?i)PxHlpa64' }).Count) { 'Ältere Brennsoftware (z. B. Roxio, Sonic, Corel) bzw. Photoshop Elements aktualisieren oder deinstallieren, falls nicht benötigt. Der abgeschaltete Treiber wird für Windows nicht gebraucht.' } else { 'Das Programm, zu dem der abgeschaltete Treiber gehört, aktualisieren oder deinstallieren.' }
                }
            }
            # Komponentenspeicher später im laufenden Windows erfolgreich repariert -> Empfehlung erledigt.
            if ($w -match 'Komponentenspeicher' -and @($all | Where-Object { $_.Source -eq 'Kit' -and $_.Start -gt $r.Start -and $_.Status -eq 'Erfolgreich' -and $_.Title -match '(?i)DISM|Komponentenspeicher|Windows reparieren|Systemdateien' }).Count) { continue }
            if ($w -match 'Komponentenspeicher' -and $w -match 'DISM') { $w = 'Im Windows-Komponentenspeicher (Reserve für Updates) sind ältere Dateien beschädigt. Start und Betrieb von Windows sind dadurch nicht beeinträchtigt; die Bereinigung erfolgt im laufenden Windows mit Internetverbindung.' }
            if (-not $recs.Contains($w)) { [void]$recs.Add($w) }
        }
    }

    $b = [Text.StringBuilder]::new()
    [void]$b.AppendLine('<!doctype html><html lang="de"><head><meta charset="utf-8"><title>Abschlussbericht</title><style>')
    [void]$b.AppendLine('@page{size:A4;margin:16mm} body{font-family:"Segoe UI",Arial,sans-serif;font-size:10.5pt;color:#172333;max-width:180mm;margin:auto} h1{font-size:17pt;margin:0 0 2mm 0;color:#0047ab} h2{font-size:12pt;color:#0047ab;margin:4mm 0 1.5mm 0;border-bottom:1px solid #9bb3d6;padding-bottom:1mm} h3{font-size:11pt;margin:4mm 0 1mm 0;color:#0047ab}')
    [void]$b.AppendLine('table{border-collapse:collapse;width:100%} td{padding:1.2mm 2mm;vertical-align:top;border-bottom:1px solid #e3e8ef;text-align:left} .meta td{border:none;padding:0.5mm 2mm} td.n{width:40mm;color:#555} .letterhead{display:block;width:140mm;max-width:100%;height:auto;margin:0 0 3mm}')
    [void]$b.AppendLine('table.hw{font-size:9.5pt;line-height:1.3} table.hw th,table.hw td{padding:0.9mm 1.8mm;border:1px solid #ccd5df;text-align:left;vertical-align:top} table.hw th{background:#edf3fa;width:24mm;white-space:nowrap}')
    [void]$b.AppendLine('ul.kunde{margin:1mm 0 0 5mm;padding:0} ul.kunde li{margin:1mm 0;font-size:11pt} .ok{color:#0a7a2f;font-weight:600} .warn{color:#a15c00;font-weight:600} .err{color:#b00020;font-weight:600} .zeit{color:#666;font-size:9pt;font-weight:normal} tr.sitzung td{background:#edf3fa;font-weight:600;color:#0047ab;font-size:9.5pt}')
    [void]$b.AppendLine('.fuss{margin-top:5mm;font-size:8.5pt;color:#777} .tech{page-break-before:always;break-before:page} ul.mono{font-family:Consolas,monospace;font-size:8.3pt;color:#333;margin:1.5mm 0 0 5mm;padding:0} table.det td{font-size:9.5pt} ol.plan>li{margin:2mm 0} .grund{color:#444;font-size:9.5pt} @media print{.noprint{display:none}}')
    [void]$b.AppendLine('</style></head><body><p class="noprint" style="background:#fff7d6;padding:2mm 3mm;border:1px solid #e0c96a">Zum Drucken: Strg+P (A4).</p>')
    if ($LogoBase64) { [void]$b.AppendLine(('<img class="letterhead" alt="Briefkopf" src="data:image/png;base64,{0}">' -f $LogoBase64)) }
    $head = @($HeaderLines | Where-Object { $_ -and $_.Trim() }); if ($head.Count) { [void]$b.AppendLine(('<p style="font-size:9.5pt;color:#444">{0}</p>' -f (($head | ForEach-Object { & $h $_ }) -join '<br>'))) }
    # ==================== Seite 1: Kunde ====================
    [void]$b.AppendLine('<h1>Abschlussbericht Computer-Service</h1>' + '<table class="meta">')
    [void]$b.AppendLine(('<tr><td class="n">Kunde / Auftrag</td><td><b>{0}</b></td></tr>' -f (& $h $Customer)))
    $first = $all[0].Start; $lastEnd = @($all | ForEach-Object { if ($_.End) { $_.End } else { $_.Start } } | Sort-Object) | Select-Object -Last 1
    $period = if ($first.Date -eq $lastEnd.Date) { '{0:dd.MM.yyyy}, {0:HH:mm} – {1:HH:mm} Uhr' -f $first, $lastEnd } else { '{0:dd.MM.yyyy HH:mm} – {1:dd.MM.yyyy HH:mm} Uhr' -f $first, $lastEnd }
    [void]$b.AppendLine(('<tr><td class="n">Bearbeitung</td><td>{0} · {1} Sitzung(en)</td></tr>' -f $period, $sessions.Count))
    [void]$b.AppendLine(('<tr><td class="n">Bericht erstellt</td><td>{0:dd.MM.yyyy}</td></tr>' -f $now))
    if ($ComputerName) { [void]$b.AppendLine(('<tr><td class="n">Computer</td><td>{0}</td></tr>' -f (& $h $ComputerName))) }
    [void]$b.AppendLine('</table>')
    if ($Hardware) {
        [void]$b.AppendLine('<h2>System- und Hardwareausstattung</h2><table class="hw"><tbody>')
        foreach ($pair in @(@('Gerät', $Hardware.Device, 'Windows', $Hardware.Windows), @('CPU', $Hardware.CPU, 'Mainboard', $Hardware.Mainboard), @('RAM', $Hardware.RAM, 'Grafikkarte(n)', $Hardware.Graphics))) { [void]$b.AppendLine(('<tr><th>{0}</th><td>{1}</td><th>{2}</th><td>{3}</td></tr>' -f (& $hw $pair[0]), (& $hw $pair[1]), (& $hw $pair[2]), (& $hw $pair[3]))) }
        [void]$b.AppendLine(('<tr><th>Festplatte(n)</th><td colspan="3">{0}</td></tr></tbody></table>' -f (& $hw $Hardware.Drives)))
    }
    $main = Get-FinalMainCause -Records $all
    if ($main) { foreach ($p in @($plain | Where-Object { $_ -match '^Ein veralteter Treiber' })) { [void]$plain.Remove($p) }; [void]$b.AppendLine((ConvertTo-FinalMainCauseHtml $main)) }
    [void]$b.AppendLine('<h2>Was wir festgestellt haben</h2>')
    if ($plain.Count) { [void]$b.AppendLine('<ul class="kunde">'); foreach ($p in $plain) { [void]$b.AppendLine(('<li>{0}</li>' -f (& $h $p))) }; [void]$b.AppendLine('</ul>') }
    else { [void]$b.AppendLine('<p>Es wurden keine eindeutigen Fehler festgestellt.</p>') }
    [void]$b.AppendLine('<h2>Was wir gemacht haben</h2><table>')
    foreach ($s in $sessions) {
        [void]$b.AppendLine(('<tr class="sitzung"><td colspan="2">{0:dd.MM.yyyy HH:mm} Uhr – {1}</td></tr>' -f $s.Started, (& $h $s.Label)))
        foreach ($r in @($s.Records)) {
            $cls = 'ok'; $text = 'Erfolgreich abgeschlossen'
            switch ([string]$r.Status) { 'Hinweis' { $cls = 'warn'; $text = 'Abgeschlossen mit Hinweis' } 'Abgebrochen' { $cls = 'warn'; $text = 'Abgebrochen – keine Änderungen' } 'Fehler' { $cls = 'err'; $text = 'Nicht erfolgreich' } 'Erfolgreich' {} default { $text = [string]$r.Status } }
            # Sicherung, die vor dem Kopieren endete (Abbruch, ungültige Eingabe, kein Ziel): keine Fehlermeldung für den Kunden.
            if ([string]$r.TaskId -match '^(Backup|backup_data)$' -and [string]$r.Status -in 'Fehler', 'Abgebrochen' -and -not @($r.Tech | Where-Object { $_ }).Count -and -not @($r.Details | Where-Object { $_ }).Count) { $cls = 'neutral'; $text = 'Keine Sicherung angelegt' }
            [void]$b.AppendLine(('<tr><td>{0} <span class="zeit">({1:HH:mm} Uhr)</span></td><td class="{2}">{3}</td></tr>' -f (& $h $r.Title), $r.Start, $cls, (& $h $text)))
        }
    }
    [void]$b.AppendLine('</table>')
    if ($recs.Count) { [void]$b.AppendLine('<h2>Unsere Empfehlung</h2><ul class="kunde">'); foreach ($r in ($recs | Select-Object -First 6)) { [void]$b.AppendLine(('<li>{0}</li>' -f (& $h $r))) }; [void]$b.AppendLine('</ul>') }
    if ($notes.Count) { [void]$b.AppendLine('<h2>Weitere Hinweise (nicht kritisch)</h2><ul class="kunde">'); foreach ($n in $notes) { [void]$b.AppendLine(('<li>{0}</li>' -f (& $h $n))) }; [void]$b.AppendLine('</ul>') }
    if ($Remark) { [void]$b.AppendLine(('<h2>Bemerkung</h2><p>{0}</p>' -f ((& $h $Remark) -replace "`r?`n", '<br>'))) }
    # Nur Kundenteil (Abschluss der Reparatur); Technikdetails stehen in den Einzelberichten der Sitzungen (bewusst kein Hinweis darauf im Kundenbericht).
    [void]$b.AppendLine(('<p class="fuss">{0} · erstellt {1:dd.MM.yyyy HH:mm}</p></body></html>' -f (& $h $MadeWith), $now))
    return $b.ToString()
}

function Complete-StickOpenSession {
    # Nach einem Abschlussbericht: offene Stick-Sitzung (Berichte-Logs\_Sitzung) dieses Kunden ablegen, damit der Stick sie nicht erneut anbietet.
    param([string]$CustomerDir)
    try {
        $base = Split-Path -Parent $CustomerDir; $session = Join-Path $base '_Sitzung'; $kunde = Join-Path $session 'kunde.json'
        if (-not (Test-Path -LiteralPath $kunde -PathType Leaf)) { return }
        $v = [IO.File]::ReadAllText($kunde, [Text.Encoding]::UTF8) | ConvertFrom-Json
        $folder = Split-Path -Leaf (Split-Path -Parent ([string]$v.VisitRel))
        if ($folder -ine (Split-Path -Leaf $CustomerDir)) { return }
        $archive = Join-Path $session 'Erledigt'; New-Item -ItemType Directory -Path $archive -Force | Out-Null
        $stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
        foreach ($n in 'aufgaben.jsonl', 'kunde.json') { $f = Join-Path $session $n; if (Test-Path -LiteralPath $f -PathType Leaf) { Move-Item -LiteralPath $f -Destination (Join-Path $archive ('{0}_abschlussbericht_{1}' -f $stamp, $n)) -Force } }
    } catch {}
}
# ===================== Ende Abschlussbericht-Block =====================

function ConvertTo-KitTaskJson {
    # Kit-Aufgabe -> aufbereiteter Datensatz für den Abschlussbericht (Kit-Aufgaben.jsonl im Sitzungsordner).
    param($Record)
    $status = if ($null -eq $Record.ExitCode) { if ([string]$Record.Status -match '(?i)abgebrochen') { 'Abgebrochen' } elseif ([string]$Record.Status -match '(?i)^FEHLER|fehlgeschlagen') { 'Fehler' } else { 'Erfolgreich' } }
              elseif ([string]$Record.Status -match '(?i)abgebrochen') { 'Abgebrochen' }
              else { switch ([int]$Record.ExitCode) { 0 { 'Erfolgreich' } 2 { 'Hinweis' } default { 'Fehler' } } }
    $plain = New-Object 'System.Collections.Generic.List[string]'; $notes = New-Object 'System.Collections.Generic.List[string]'; $repairs = New-Object 'System.Collections.Generic.List[string]'; $plan = @(); $tech = @()
    if ($Record.LogPath -and (Test-Path -LiteralPath $Record.LogPath -PathType Leaf)) {
        $logText = ''; try { $logText = [IO.File]::ReadAllText($Record.LogPath, [Text.Encoding]::UTF8) } catch {}
        foreach ($n in @(Get-CustomerNotesFromLog $logText)) { if ($n.Kind -eq 'Befund') { if (-not $plain.Contains($n.Text)) { [void]$plain.Add($n.Text) } } elseif (-not $notes.Contains($n.Text)) { [void]$notes.Add($n.Text) } }
        try { $tech = @(Get-ReportResultLines -LogText $logText | Select-Object -First 40) } catch {}
        $recFile = [IO.Path]::ChangeExtension($Record.LogPath, '.empfehlungen.json')
        if (Test-Path -LiteralPath $recFile -PathType Leaf) {
            try {
                $data = [IO.File]::ReadAllText($recFile, [Text.Encoding]::UTF8) | ConvertFrom-Json
                foreach ($r in @($data.Recs)) {
                    if (-not $r -or -not $r.Text) { continue }
                    if ($r.Plain -and -not $plain.Contains([string]$r.Plain)) { [void]$plain.Add([string]$r.Plain) }
                    if ($r.Repair -and [int]$r.Priority -le 4 -and -not $repairs.Contains([string]$r.Repair)) { [void]$repairs.Add([string]$r.Repair) }
                    $plan += [pscustomobject]@{ Title = [string]$r.Text; Steps = @($r.Steps | Where-Object { $_ }) }
                }
            } catch {}
        }
    } elseif ($Record.Status) {
        $tech = @([string]$Record.Status)
        # z. B. CPU-Belastungstest (Ergebnis nur als Status, ohne Protokolldatei) -> Kundensatz
        foreach ($n in @(Get-CustomerNotesFromLog ([string]$Record.Status))) { if ($n.Kind -eq 'Befund') { if (-not $plain.Contains($n.Text)) { [void]$plain.Add($n.Text) } } elseif (-not $notes.Contains($n.Text)) { [void]$notes.Add($n.Text) } }
    }
    $fmt = 'yyyy-MM-dd HH:mm:ss'; $inv = [Globalization.CultureInfo]::InvariantCulture
    $start = if ($Record.StartedAt) { $Record.StartedAt } else { Get-Date }; $end = if ($Record.FinishedAt) { $Record.FinishedAt } else { $start }
    return [pscustomobject]@{ TaskId = [string]$Record.Task; Title = [string]$Record.Task; Status = $status; Message = [string]$Record.Status; Start = $start.ToString($fmt, $inv); End = $end.ToString($fmt, $inv); Version = $script:KitVersion
        Plain = $plain.ToArray(); Notes = $notes.ToArray(); Repairs = $repairs.ToArray(); Details = @(); Tech = $tech; Plan = $plan; LogName = $(if ($Record.LogPath) { Split-Path -Leaf $Record.LogPath } else { '' }) }
}

function Sync-KitTaskRecords {
    # Schreibt die erledigten Aufgaben dieser Sitzung nach <Sitzungsordner>\Kit-Aufgaben.jsonl (komplett neu, darf nie stören).
    try {
        if (-not $script:Visit -or -not $script:Visit.VisitDir -or -not (Test-Path -LiteralPath $script:Visit.VisitDir)) { return }
        $done = @($script:SessionTasks.ToArray() | Where-Object { $_.FinishedAt -or $_.Status -ne 'Läuft' })
        $lines = @(foreach ($r in $done) { (ConvertTo-KitTaskJson $r) | ConvertTo-Json -Compress -Depth 6 })
        $file = Join-Path $script:Visit.VisitDir 'Kit-Aufgaben.jsonl'
        if ($lines.Count) { [IO.File]::WriteAllText($file, (($lines -join "`r`n") + "`r`n"), [Text.UTF8Encoding]::new($false)) }
    } catch {}
}

function Show-FinalReportDialog {
    # Abschlussbericht: Umfang (aktueller Fall / alle Sitzungen) und Bemerkung. Rückgabe @{Sessions;Remark} oder $null.
    param([object]$Owner, [object[]]$Case, [object[]]$All)
    $dialog = [Windows.Forms.Form]::new(); $dialog.Text = 'Abschlussbericht'; $dialog.StartPosition = 'CenterParent'; $dialog.FormBorderStyle = 'FixedDialog'; $dialog.MaximizeBox = $false; $dialog.MinimizeBox = $false; $dialog.ClientSize = [Drawing.Size]::new(560, 330)
    $label = [Windows.Forms.Label]::new(); $label.Location = [Drawing.Point]::new(16, 12); $label.Size = [Drawing.Size]::new(530, 40)
    $label.Text = ('Ein Bericht für den Kunden {0}: alle Sitzungen chronologisch, nur der Kundenteil. Gleicher Fall = derselbe Bericht wird fortgeschrieben.' -f $script:Visit.Customer)
    $desc = { param($s) @($s | ForEach-Object { '{0:dd.MM. HH:mm} {1}' -f $_.Started, $(if ($_.Label -like 'Service-Stick*') { 'Stick' } elseif ($_.Label -like 'System*') { 'Kit' } else { 'Stick+Kit' }) }) -join ' · ' }
    $r1 = [Windows.Forms.RadioButton]::new(); $r1.Location = [Drawing.Point]::new(18, 58); $r1.Size = [Drawing.Size]::new(525, 44); $r1.Checked = $true
    $r1.Text = ('Aktueller Fall ({0} Sitzung(en)): {1}' -f $Case.Count, (& $desc $Case))
    $r2 = [Windows.Forms.RadioButton]::new(); $r2.Location = [Drawing.Point]::new(18, 106); $r2.Size = [Drawing.Size]::new(525, 44); $r2.Enabled = ($All.Count -gt $Case.Count)
    $r2.Text = ('Alle Sitzungen des Kunden ({0}, ab {1:dd.MM.yyyy})' -f $All.Count, @($All)[0].Started)
    $rl = [Windows.Forms.Label]::new(); $rl.Location = [Drawing.Point]::new(16, 160); $rl.AutoSize = $true; $rl.Text = 'Bemerkung für den Kunden (optional):'
    $box = [Windows.Forms.TextBox]::new(); $box.Location = [Drawing.Point]::new(18, 182); $box.Size = [Drawing.Size]::new(525, 90); $box.Multiline = $true; $box.ScrollBars = 'Vertical'
    $ok = [Windows.Forms.Button]::new(); $ok.Text = 'Abschlussbericht erstellen'; $ok.Location = [Drawing.Point]::new(250, 284); $ok.Size = [Drawing.Size]::new(185, 32); $ok.DialogResult = [Windows.Forms.DialogResult]::OK
    $cancel = [Windows.Forms.Button]::new(); $cancel.Text = 'Abbrechen'; $cancel.Location = [Drawing.Point]::new(443, 284); $cancel.Size = [Drawing.Size]::new(100, 32); $cancel.DialogResult = [Windows.Forms.DialogResult]::Cancel
    $dialog.Controls.AddRange(@($label, $r1, $r2, $rl, $box, $ok, $cancel)); $dialog.AcceptButton = $ok; $dialog.CancelButton = $cancel
    Set-FormScale -Form $dialog -Factor $script:DialogScale
    $result = $null
    if ($dialog.ShowDialog($Owner) -eq [Windows.Forms.DialogResult]::OK) { $result = @{ Sessions = $(if ($r2.Checked) { $All } else { $Case }); Remark = $box.Text.Trim() } }
    $dialog.Dispose(); return $result
}

function Save-FinalReport {
    param([object]$Owner)
    if (-not $script:Visit) { [Windows.Forms.MessageBox]::Show($Owner, 'Für einen Abschlussbericht zuerst den Kunden festlegen (Kunde wechseln).', 'Abschlussbericht', 'OK', 'Information') | Out-Null; return }
    Sync-KitTaskRecords
    $customerDir = Split-Path -Parent $script:Visit.VisitDir
    $all = @(Get-FinalSessions $customerDir)
    if (-not $all.Count) { [Windows.Forms.MessageBox]::Show($Owner, 'Für diesen Kunden gibt es noch keine abgeschlossenen Aufgaben (weder vom Service-Stick noch vom Service-Kit).', 'Abschlussbericht', 'OK', 'Information') | Out-Null; return }
    $case = @(Get-FinalCaseSessions $all)
    $choice = Show-FinalReportDialog -Owner $Owner -Case $case -All $all; if (-not $choice) { return }
    try {
        $logo = ''; $logoPath = Join-Path $PSScriptRoot 'GUI-Assets\Briefkopf_neu.png'; if (Test-Path -LiteralPath $logoPath -PathType Leaf) { $logo = [Convert]::ToBase64String([IO.File]::ReadAllBytes($logoPath)) }
        $headerPath = Join-Path $PSScriptRoot 'Bericht-Kopf.txt'; $header = @(); if (Test-Path -LiteralPath $headerPath -PathType Leaf) { $header = @([IO.File]::ReadAllLines($headerPath, [Text.Encoding]::UTF8)) }
        $sessions = @($choice.Sessions)
        $html = New-FinalReportHtml -Customer $script:Visit.Customer -Sessions $sessions -Hardware (Get-SystemReportInfo) -ComputerName $env:COMPUTERNAME -LogoBase64 $logo -HeaderLines $header -MadeWith ('System-Service-Kit v{0}' -f $script:KitVersion) -Remark $choice.Remark
        $file = Get-FinalReportPath -CustomerDir $customerDir -Customer $script:Visit.Customer -Sessions $sessions
        $existed = Test-Path -LiteralPath $file
        [IO.File]::WriteAllText($file, $html, [Text.UTF8Encoding]::new($true))
        Complete-StickOpenSession $customerDir
        $script:StatusLabel.Text = 'Abschlussbericht gespeichert'; $script:ReportSavedCount = $script:SessionTasks.Count
        $open = [Windows.Forms.MessageBox]::Show($Owner, ("Abschlussbericht {0}:`r`n{1}`r`n`r`n{2} Sitzung(en) · jetzt öffnen?" -f $(if ($existed) { 'fortgeschrieben' } else { 'gespeichert' }), $file, $sessions.Count), 'Abschlussbericht', 'YesNo', 'Information')
        if ($open -eq [Windows.Forms.DialogResult]::Yes) { Start-Process -FilePath $file }
    } catch { [Windows.Forms.MessageBox]::Show($Owner, $_.Exception.Message, 'Abschlussbericht konnte nicht erstellt werden', 'OK', 'Error') | Out-Null }
}
function New-SessionReportHtml {
    # Seite 1 für den Kunden (kurz, verständlich, nur eindeutige Befunde, empfohlene Reparatur);
    # ab neuer A4-Seite der Technikerteil (alle Ergebnisse, Ausstattung, Schritt-für-Schritt-Plan).
    $now=Get-Date; $completedTasks=@($script:SessionTasks | Where-Object {$_.FinishedAt -or $_.Status -ne 'Läuft'}); $systemInfo=Get-SystemReportInfo
    $h={param($v) ConvertTo-ReportHtmlText $v}
    $logoPath=Join-Path $PSScriptRoot 'GUI-Assets\Briefkopf_neu.png'; $logoData=''
    if(Test-Path -LiteralPath $logoPath -PathType Leaf){$logoData=[Convert]::ToBase64String([IO.File]::ReadAllBytes($logoPath))}
    # Empfehlungen der Analysen (je Aufgabe <Protokoll>.empfehlungen.json)
    $plainList=New-Object 'System.Collections.Generic.List[string]'; $repairs=New-Object 'System.Collections.Generic.List[string]'; $planRecs=New-Object 'System.Collections.Generic.List[object]'
    # Letzte nachweislich erfolgreiche Reparatur der Systemdateien (Position in der Aufgabenliste); Befunde davor sind erledigt.
    $repairIndex=-1; $taskIndex=-1
    foreach($record in $completedTasks){ $taskIndex++; if($record.LogPath -and (Test-Path -LiteralPath $record.LogPath)){ try{ if(Test-SystemFilesRepaired ([IO.File]::ReadAllText($record.LogPath,[Text.Encoding]::UTF8))){$repairIndex=$taskIndex} }catch{} } }
    $taskIndex=-1
    foreach($record in $completedTasks){
        $taskIndex++
        if(-not $record.LogPath){continue}
        $recFile=[IO.Path]::ChangeExtension($record.LogPath,'.empfehlungen.json'); if(-not (Test-Path -LiteralPath $recFile)){continue}
        try{$data=[IO.File]::ReadAllText($recFile,[Text.Encoding]::UTF8) | ConvertFrom-Json}catch{continue}
        foreach($r in @($data.Recs)){
            if(-not $r -or -not $r.Text){continue}
            if($taskIndex -lt $repairIndex -and $script:FilesDamaged -contains [string]$r.Plain){ if(-not $plainList.Contains($script:FilesRepaired)){[void]$plainList.Add($script:FilesRepaired)}; continue }
            $p=[string]$r.Plain; if($p){$k2=$p.TrimEnd('.'); if(-not @($plainList | Where-Object {$_.StartsWith($k2) -or $p.StartsWith($_.TrimEnd('.'))}).Count){[void]$plainList.Add($p)}}
            if($r.Repair -and -not $repairs.Contains([string]$r.Repair) -and [int]$r.Priority -le 4){[void]$repairs.Add([string]$r.Repair)}
            if(-not @($planRecs | Where-Object {$_.Text -eq $r.Text}).Count){[void]$planRecs.Add([pscustomobject]@{Task=$record.Task;Priority=[int]$r.Priority;Text=[string]$r.Text;Steps=@($r.Steps)})}
        }
    }
    # Befunde/Hinweise aus den Protokollen aller erledigten Aufgaben (auch kleinere, z. B. Virenschutz blockiert Wartung)
    $customerNotes=New-Object 'System.Collections.Generic.List[string]'
    $taskIndex=-1
    foreach($record in $completedTasks){
        $taskIndex++
        if(-not $record.LogPath -or -not (Test-Path -LiteralPath $record.LogPath)){continue}
        $logText='';try{$logText=[IO.File]::ReadAllText($record.LogPath,[Text.Encoding]::UTF8)}catch{continue}
        foreach($note in @(Get-CustomerNotesFromLog $logText)){
            if($taskIndex -lt $repairIndex -and $script:FilesDamaged -contains [string]$note.Text){ if(-not $plainList.Contains($script:FilesRepaired)){[void]$plainList.Add($script:FilesRepaired)}; continue }
            if($note.Kind -eq 'Befund'){$k2=$note.Text.TrimEnd('.'); if(-not @($plainList | Where-Object {$_.StartsWith($k2) -or $note.Text.StartsWith($_.TrimEnd('.'))}).Count){[void]$plainList.Add($note.Text)}}
            elseif(-not $customerNotes.Contains($note.Text)){[void]$customerNotes.Add($note.Text)}
        }
    }
    # "beschädigt" + später "repariert" in derselben Sitzung -> nur "repariert" zeigen
    if($plainList.Contains('Beschädigte Windows-Systemdateien wurden gefunden und repariert.')){[void]$plainList.Remove('Einige Windows-Systemdateien sind beschädigt.')}
    if(@($plainList | Where-Object {$script:FilesDamaged -contains $_ -or $_ -eq 'Beschädigte Windows-Systemdateien wurden gefunden und repariert.'}).Count){[void]$plainList.Remove($script:FilesRepaired)}
    $builder=[Text.StringBuilder]::new()
    [void]$builder.AppendLine('<!doctype html><html lang="de"><head><meta charset="utf-8"><title>Sitzungsbericht</title><style>')
    [void]$builder.AppendLine('@page{size:A4;margin:16mm} body{font-family:"Segoe UI",Arial,sans-serif;font-size:10.5pt;color:#172333;max-width:180mm;margin:auto} h1{font-size:17pt;margin:0 0 2mm 0;color:#0047ab} h2{font-size:12pt;color:#0047ab;margin:4mm 0 1.5mm 0;border-bottom:1px solid #9bb3d6;padding-bottom:1mm} h3{font-size:11pt;margin:4mm 0 1mm 0;color:#0047ab}')
    [void]$builder.AppendLine('table{border-collapse:collapse;width:100%} th,td{border:1px solid #ccd5df;padding:1.2mm 2mm;text-align:left;vertical-align:top} th{background:#edf3fa} .meta td{border:none;padding:0.5mm 2mm} .meta td.n{width:38mm;color:#555} .letterhead{display:block;width:140mm;max-width:100%;height:auto;margin:0 0 3mm}')
    [void]$builder.AppendLine('table.hw{font-size:9.5pt;line-height:1.3} table.hw th,table.hw td{padding:0.9mm 1.8mm} table.hw th{width:24mm;white-space:nowrap} ul.kunde{margin:1mm 0 0 5mm;padding:0} ul.kunde li{margin:1mm 0;font-size:11pt} .ok{color:#0a7a2f;font-weight:600} .warn{color:#a15c00;font-weight:600} .err{color:#b00020;font-weight:600}')
    [void]$builder.AppendLine('.fuss{margin-top:5mm;font-size:8.5pt;color:#777} .tech{page-break-before:always;break-before:page} ul.results{font-size:9.5pt;line-height:1.45;margin:1mm 0 0 5mm;padding:0} ol.plan>li{margin:2mm 0} .grund{color:#444;font-size:9.5pt} @media print{.noprint{display:none}}')
    [void]$builder.AppendLine('</style></head><body><p class="noprint" style="background:#fff7d6;padding:2mm 3mm;border:1px solid #e0c96a">Zum Drucken: Strg+P (A4). Der Technikerteil beginnt auf einer neuen Seite.</p>')
    if($logoData){[void]$builder.AppendLine(('<img class="letterhead" alt="Briefkopf" src="data:image/png;base64,{0}">' -f $logoData))}
    $headerPath=Join-Path $PSScriptRoot 'Bericht-Kopf.txt'
    if(Test-Path -LiteralPath $headerPath -PathType Leaf){$headerLines=@([IO.File]::ReadAllLines($headerPath,[Text.Encoding]::UTF8) | Where-Object {$_.Trim()}); if($headerLines.Count){[void]$builder.AppendLine(('<p style="font-size:9.5pt;color:#444">{0}</p>' -f (($headerLines | ForEach-Object {& $h $_}) -join '<br>')))}}
    # ==================== Seite 1: Kunde ====================
    [void]$builder.AppendLine('<h1>Einzelbericht Computer-Service</h1>'+'<table class="meta">')
    $customer=if($script:Visit){$script:Visit.Customer}else{$script:ReportCustomer}
    if($customer){[void]$builder.AppendLine(('<tr><td class="n">Kunde / Auftrag</td><td><b>{0}</b></td></tr>' -f (& $h $customer)))}
    [void]$builder.AppendLine(('<tr><td class="n">Datum</td><td>{0}</td></tr><tr><td class="n">Gerät</td><td>{1} ({2})</td></tr>' -f $now.ToString('dd.MM.yyyy'),(& $h $systemInfo.Device),(& $h $env:COMPUTERNAME)))
    if($script:SessionStartedAt){[void]$builder.AppendLine(('<tr><td class="n">Bearbeitungszeit</td><td>{0:HH:mm} – {1:HH:mm} Uhr</td></tr>' -f $script:SessionStartedAt,$now))}
    [void]$builder.AppendLine('</table>')
    $hw={param($v) (ConvertTo-ReportHtmlText $v) -replace "`r?`n",'<br>'}
    [void]$builder.AppendLine('<h2>System- und Hardwareausstattung</h2><table class="hw"><tbody>')
    foreach($pair in @(@('Gerät',$systemInfo.Device,'Windows',$systemInfo.Windows),@('CPU',$systemInfo.CPU,'Mainboard',$systemInfo.Mainboard),@('RAM',$systemInfo.RAM,'Grafikkarte(n)',$systemInfo.Graphics))){[void]$builder.AppendLine(('<tr><th>{0}</th><td>{1}</td><th>{2}</th><td>{3}</td></tr>' -f (& $hw $pair[0]),(& $hw $pair[1]),(& $hw $pair[2]),(& $hw $pair[3])))}
    [void]$builder.AppendLine(('<tr><th>Festplatte(n)</th><td colspan="3">{0}</td></tr></tbody></table>' -f (& $hw $systemInfo.Drives)))
    $mainRecs = @(foreach ($t in $completedTasks) { try { $j = ConvertTo-KitTaskJson $t; $j | Add-Member -NotePropertyName Source -NotePropertyValue 'Kit' -Force; $j } catch {} })
    $main = Get-FinalMainCause -Records $mainRecs
    if ($main) { [void]$builder.AppendLine((ConvertTo-FinalMainCauseHtml $main)) }
    [void]$builder.AppendLine('<h2>Was wir festgestellt haben</h2>')
    if($plainList.Count){[void]$builder.AppendLine('<ul class="kunde">');foreach($p in $plainList){[void]$builder.AppendLine(('<li>{0}</li>' -f (& $h $p)))};[void]$builder.AppendLine('</ul>')}
    else{[void]$builder.AppendLine('<p>Es wurden keine eindeutigen Fehler festgestellt.</p>')}
    [void]$builder.AppendLine('<h2>Was wir gemacht haben</h2><table>')
    if(-not $completedTasks.Count){[void]$builder.AppendLine('<tr><td>Noch keine abgeschlossenen Arbeiten.</td></tr>')}
    foreach($record in $completedTasks){
        # Tools/Einstellungsseiten haben keinen Exitcode ([int]$null wäre 0 = "erfolgreich").
        if($null -eq $record.ExitCode){$cls='ok';$text=[string]$record.Status}
        else{$cls=switch([int]$record.ExitCode){0{'ok'}2{'warn'}default{'err'}};$text=switch([int]$record.ExitCode){0{'Erfolgreich abgeschlossen'}2{'Abgeschlossen mit Hinweisen'}default{'Nicht erfolgreich'}}}
        [void]$builder.AppendLine(('<tr><td>{0}</td><td class="{1}">{2}</td></tr>' -f (& $h $record.Task),$cls,(& $h $text)))
    }
    # Vorher/nachher (nur wenn in der Sitzung etwas erledigt wurde)
    if($completedTasks.Count){try{foreach($row in @(Get-KitBeforeAfterRows)){[void]$builder.AppendLine(('<tr><td>{0}</td><td class="ok">{1}</td></tr>' -f (& $h $row[0]),(& $h $row[1])))}}catch{}}
    [void]$builder.AppendLine('</table>')
    if($repairs.Count){[void]$builder.AppendLine('<h2>Unsere Empfehlung</h2><ul class="kunde">');foreach($r in ($repairs | Select-Object -First 3)){[void]$builder.AppendLine(('<li><b>{0}</b></li>' -f (& $h $r)))};[void]$builder.AppendLine('</ul>')}
    if($customerNotes.Count){[void]$builder.AppendLine('<h2>Weitere Hinweise (nicht kritisch)</h2><ul class="kunde">');foreach($n in $customerNotes){[void]$builder.AppendLine(('<li>{0}</li>' -f (& $h $n)))};[void]$builder.AppendLine('</ul>')}
    [void]$builder.AppendLine('<p class="fuss">Technische Einzelheiten stehen im Technikerteil auf der folgenden Seite.</p>')
    # ==================== Ab neuer A4-Seite: Technikerteil ====================
    [void]$builder.AppendLine('<div class="tech"><h1>Technikerteil</h1><table class="meta">')
    [void]$builder.AppendLine(('<tr><td class="n">Computer / Konto</td><td>{0} · {1}</td></tr>' -f (& $h $env:COMPUTERNAME),(& $h $(if($script:InteractiveUser){$script:InteractiveUser.Name}else{''}))))
    if($script:Visit){[void]$builder.AppendLine(('<tr><td class="n">Ablageordner</td><td>{0}</td></tr><tr><td class="n">Protokolle</td><td>{1}</td></tr>' -f (& $h $script:Visit.VisitDir),(& $h $script:Visit.LogDir)))}
    [void]$builder.AppendLine(('<tr><td class="n">Bericht erstellt</td><td>{0}</td></tr></table>' -f $now.ToString('dd.MM.yyyy HH:mm')))
    [void]$builder.AppendLine('<h2>Detaillierte Ergebnisse</h2>')
    foreach($record in $completedTasks){
        $status=[string]$record.Status;if($null -ne $record.ExitCode){$status+=(' (Code {0})' -f $record.ExitCode)}
        $started=if($record.StartedAt){$record.StartedAt.ToString('dd.MM. HH:mm')}else{''}; $finished=if($record.FinishedAt){$record.FinishedAt.ToString('HH:mm')}else{''}
        [void]$builder.AppendLine(('<h3>{0} <span style="font-weight:normal;color:#666;font-size:9pt">({1}–{2} Uhr, {3})</span></h3>' -f (& $h $record.Task),$started,$finished,(& $h $status)))
        $resultLines=@(); if($record.LogPath -and (Test-Path -LiteralPath $record.LogPath -PathType Leaf)){$resultLines=@(Get-ReportResultLines -LogText ([IO.File]::ReadAllText($record.LogPath)))}
        if($resultLines.Count){[void]$builder.AppendLine('<ul class="results">');foreach($line in $resultLines){[void]$builder.AppendLine(('<li>{0}</li>' -f (& $h $line)))};[void]$builder.AppendLine('</ul>')}
        if($record.LogPath){[void]$builder.AppendLine(('<p class="grund">Protokoll: {0}</p>' -f (& $h (Split-Path -Leaf $record.LogPath))))}
    }
    [void]$builder.AppendLine('<h2>Schritt-für-Schritt-Plan</h2>')
    $plan=@($planRecs | Sort-Object Priority)
    if($plan.Count){
        [void]$builder.AppendLine('<ol class="plan">')
        foreach($p in $plan){
            [void]$builder.AppendLine(('<li><b>{0}</b> <span class="grund">(aus: {1})</span>' -f (& $h $p.Text),(& $h $p.Task)))
            $steps=@($p.Steps | Where-Object {$_}); if($steps.Count){[void]$builder.AppendLine('<ol type="a">');foreach($s in $steps){[void]$builder.AppendLine(('<li>{0}</li>' -f (& $h $s)))};[void]$builder.AppendLine('</ol>')}
            [void]$builder.AppendLine('</li>')
        }
        [void]$builder.AppendLine('</ol>')
    } else {[void]$builder.AppendLine('<p>Keine offenen Schritte. Für gezielte Empfehlungen vorher Systemdiagnose, Leistungsanalyse oder Startprobleme analysieren ausführen.</p>')}
    [void]$builder.AppendLine(('<p class="fuss">Erstellt mit System-Service-Kit v{0}</p></div>' -f $script:KitVersion))
    [void]$builder.AppendLine('</body></html>'); return $builder.ToString()
}
function Save-SessionReport {
    param([object]$Owner)
    if (-not $script:SessionTasks.Count) {
        [Windows.Forms.MessageBox]::Show($Owner,'In dieser Sitzung wurde noch keine Aufgabe gestartet.','Kein Sitzungsbericht','OK','Information') | Out-Null
        return
    }
    $directory = Get-SessionReportDirectory
    New-Item -ItemType Directory -Path $directory -Force | Out-Null
    $dialog = [Windows.Forms.SaveFileDialog]::new()
    $dialog.Title = 'Einzelbericht (diese Sitzung) speichern'
    $dialog.InitialDirectory = $directory
    $who = if ($script:Visit) { ConvertTo-KitFolderName $script:Visit.Customer } else { $env:COMPUTERNAME }
    $dialog.FileName = 'Bericht_{0}_{1}_{2}.html' -f $who,$env:COMPUTERNAME,(Get-Date -Format 'yyyy-MM-dd_HHmm')
    $dialog.Filter = 'HTML-Bericht (*.html)|*.html'
    $dialog.DefaultExt = 'html'
    $dialog.AddExtension = $true
    try {
        if ($dialog.ShowDialog($Owner) -ne [Windows.Forms.DialogResult]::OK) { return }
        [IO.File]::WriteAllText($dialog.FileName,(New-SessionReportHtml),[Text.UTF8Encoding]::new($true))
        $script:StatusLabel.Text = 'Einzelbericht gespeichert'; $script:ReportSavedCount = $script:SessionTasks.Count; Sync-KitTaskRecords
        $open = [Windows.Forms.MessageBox]::Show($Owner,"Bericht gespeichert:`r`n$($dialog.FileName)`r`n`r`nJetzt öffnen?",'Bericht gespeichert','YesNo','Information')
        if ($open -eq [Windows.Forms.DialogResult]::Yes) { Start-Process -FilePath $dialog.FileName }
    } catch {
        [Windows.Forms.MessageBox]::Show($Owner,$_.Exception.Message,'Bericht konnte nicht gespeichert werden','OK','Error') | Out-Null
    } finally { $dialog.Dispose() }
}

function Open-SavedReport {
    param([object]$Owner)
    $directory = Get-KitReportsBase
    New-Item -ItemType Directory -Path $directory -Force | Out-Null
    $dialog = [Windows.Forms.OpenFileDialog]::new()
    $dialog.Title = 'Gespeicherten Sitzungsbericht öffnen'
    $dialog.InitialDirectory = $directory
    $dialog.Filter = 'HTML-Berichte (*.html;*.htm)|*.html;*.htm|Alle Dateien (*.*)|*.*'
    $dialog.Multiselect = $false
    $dialog.CheckFileExists = $true
    try {
        if ($dialog.ShowDialog($Owner) -eq [Windows.Forms.DialogResult]::OK) { Start-Process -FilePath $dialog.FileName }
    } catch {
        [Windows.Forms.MessageBox]::Show($Owner,$_.Exception.Message,'Bericht konnte nicht geöffnet werden','OK','Error') | Out-Null
    } finally { $dialog.Dispose() }
}

function Show-ReportChoiceDialog {
    param([object]$Owner)
    $dialog=[Windows.Forms.Form]::new(); $dialog.Text='Berichte'; $dialog.StartPosition='CenterParent'; $dialog.FormBorderStyle='FixedDialog'; $dialog.MaximizeBox=$false; $dialog.MinimizeBox=$false; $dialog.ClientSize=[Drawing.Size]::new(560,250)
    $label=[Windows.Forms.Label]::new(); $label.Text='Welcher Bericht soll erstellt werden?'; $label.Location=[Drawing.Point]::new(18,14); $label.AutoSize=$true; $dialog.Controls.Add($label)
    $defs=@(
        @('Create','Einzelbericht (diese Sitzung)','Kundenseite + Technikerteil dieser Sitzung, im Sitzungsordner.'),
        @('Final','Abschlussbericht für den Kunden','Alle Sitzungen (Service-Stick und Service-Kit) chronologisch, nur Kundenteil – zum Ausdrucken.'),
        @('Open','Gespeicherten Bericht aufrufen','')
    )
    $y=44
    foreach($d in $defs){
        $b=[Windows.Forms.Button]::new(); $b.Text=$d[1]; $b.Location=[Drawing.Point]::new(18,$y); $b.Size=[Drawing.Size]::new(230,46); $b.Tag=$d[0]
        $b.Add_Click({$this.FindForm().Tag=$this.Tag;$this.FindForm().DialogResult=[Windows.Forms.DialogResult]::OK;$this.FindForm().Close()})
        if($d[0] -eq 'Final' -and -not $script:Visit){$b.Enabled=$false}
        $l=[Windows.Forms.Label]::new(); $l.Text=$d[2]; $l.Location=[Drawing.Point]::new(258,($y+6)); $l.Size=[Drawing.Size]::new(285,40); $l.ForeColor=[Drawing.Color]::FromArgb(80,95,115)
        $dialog.Controls.AddRange(@($b,$l)); $y+=54
    }
    $cancel=[Windows.Forms.Button]::new(); $cancel.Text='Abbrechen'; $cancel.Location=[Drawing.Point]::new(443,208); $cancel.Size=[Drawing.Size]::new(100,32); $cancel.DialogResult=[Windows.Forms.DialogResult]::Cancel; $dialog.CancelButton=$cancel; $dialog.Controls.Add($cancel)
    Set-FormScale -Form $dialog -Factor $script:DialogScale
    $result=$dialog.ShowDialog($Owner); $choice=if($result -eq [Windows.Forms.DialogResult]::OK){[string]$dialog.Tag}else{''}; $dialog.Dispose(); return $choice
}

function Show-RunningTaskWindow {
    # Holt ein ausgeblendetes Fortschrittsfenster wieder nach vorn.
    if($script:ProgressForm -and -not $script:ProgressForm.IsDisposed){
        if(-not $script:ProgressForm.Visible){if($script:ProgressForm.Owner){$script:ProgressForm.Show()}else{$script:ProgressForm.Show($script:MainForm)}}
        if($script:ProgressForm.WindowState -eq 'Minimized'){$script:ProgressForm.WindowState='Normal'}
        $script:ProgressForm.Activate()
        return $true
    }
    return $false
}

function Read-LogIncrement {
    # Liest nur den neu hinzugekommenen Teil des Protokolls (UTF-8), bis zum letzten vollständigen Zeilenumbruch.
    if(-not $script:CurrentLogPath -or -not (Test-Path -LiteralPath $script:CurrentLogPath -PathType Leaf)){return ''}
    try{
        $stream=[IO.FileStream]::new($script:CurrentLogPath,[IO.FileMode]::Open,[IO.FileAccess]::Read,([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
        try{
            $available=$stream.Length-$script:LogReadOffset
            if($available -le 0){return ''}
            [void]$stream.Seek($script:LogReadOffset,[IO.SeekOrigin]::Begin)
            $buffer=New-Object byte[] $available
            $read=$stream.Read($buffer,0,$buffer.Length)
            if($read -le 0){return ''}
            $lastNewLine=[Array]::LastIndexOf($buffer,[byte]10,$read-1)
            if($lastNewLine -lt 0){return ''}
            $script:LogReadOffset+=($lastNewLine+1)
            return $script:Utf8NoBom.GetString($buffer,0,$lastNewLine+1)
        }finally{$stream.Dispose()}
    }catch{return ''}
}

function Add-ProgressText {
    param([string]$Text)
    if(-not $Text){return}
    if($script:Tw -and $script:Tw.Log -and -not $script:Tw.Log.IsDisposed){Add-TwLogText $Text; return}
    if($script:ProgressLogBox -and -not $script:ProgressLogBox.IsDisposed){
        $script:ProgressLogBox.AppendText($Text)
        $script:ProgressLogBox.SelectionStart=$script:ProgressLogBox.TextLength; $script:ProgressLogBox.ScrollToCaret()
    }
}

function New-RoundedPath {
    # Abgerundetes Rechteck (Radius = halbe Höhe ergibt eine Pille).
    param([Drawing.RectangleF]$Rect,[float]$Radius)
    $path=[Drawing.Drawing2D.GraphicsPath]::new()
    $diameter=[float][Math]::Min($Radius*2,[Math]::Min($Rect.Width,$Rect.Height))
    if($diameter -lt 1){$path.AddRectangle($Rect);return $path}
    $path.AddArc($Rect.X,$Rect.Y,$diameter,$diameter,180,90)
    $path.AddArc($Rect.Right-$diameter,$Rect.Y,$diameter,$diameter,270,90)
    $path.AddArc($Rect.Right-$diameter,$Rect.Bottom-$diameter,$diameter,$diameter,0,90)
    $path.AddArc($Rect.X,$Rect.Bottom-$diameter,$diameter,$diameter,90,90)
    $path.CloseFigure()
    return $path
}

function Invoke-PillPaint {
    # Zeichnet eine gewölbte "Glas"- bzw. Glanzleiste (Menü-Hervorhebung, Knöpfe) in die Steuerelementfläche.
    param([Drawing.Graphics]$Graphics,[int]$Width,[int]$Height,[string]$Style,[bool]$Hover)
    $Graphics.SmoothingMode=[Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $rect=[Drawing.RectangleF]::new(1,1,[float]($Width-3),[float]($Height-3))
    if($rect.Width -lt 4 -or $rect.Height -lt 4){return}
    $path=New-RoundedPath -Rect $rect -Radius ($rect.Height/2)
    $brushRect=[Drawing.RectangleF]::new($rect.X,$rect.Y-1,$rect.Width,$rect.Height+2)
    if($Style -eq 'glass'){
        $top=if($Hover){105}else{66};$bottom=if($Hover){45}else{23}
        $brush=[Drawing.Drawing2D.LinearGradientBrush]::new($brushRect,[Drawing.Color]::FromArgb($top,255,255,255),[Drawing.Color]::FromArgb($bottom,255,255,255),[float]90)
    }else{
        $hex=switch($Style){'green'{@('#7EF0A8','#2FC46E','#1FA85A','#27B965')}'grey'{@('#E9F1FB','#BCCBDD','#A9BAD0','#B8C7DA')}default{@('#6CC4FF','#2F8FF0','#1F74DA','#2A86EE')}}
        $colors=[Drawing.Color[]]@($hex | ForEach-Object {
            $c=[Drawing.ColorTranslator]::FromHtml($_)
            if($Hover){[Drawing.Color]::FromArgb(255,[int]($c.R+(255-$c.R)*0.18),[int]($c.G+(255-$c.G)*0.18),[int]($c.B+(255-$c.B)*0.18))}else{$c}
        })
        $brush=[Drawing.Drawing2D.LinearGradientBrush]::new($brushRect,$colors[0],$colors[3],[float]90)
        $blend=[Drawing.Drawing2D.ColorBlend]::new(4); $blend.Colors=$colors; $blend.Positions=[single[]]@(0,0.48,0.52,1); $brush.InterpolationColors=$blend
    }
    $border=[Drawing.Pen]::new([Drawing.Color]::FromArgb(120,255,255,255),[float]1)
    $shine=[Drawing.Pen]::new([Drawing.Color]::FromArgb(175,255,255,255),[float]1)
    try{
        $Graphics.FillPath($brush,$path)
        $Graphics.DrawPath($border,$path)
        $Graphics.DrawLine($shine,[float]($rect.X+$rect.Height/2),[float]($rect.Y+1.5),[float]($rect.Right-$rect.Height/2),[float]($rect.Y+1.5))
    }finally{$brush.Dispose();$border.Dispose();$shine.Dispose();$path.Dispose()}
}

function Write-ShadowText {
    # Text mit leichtem Schatten (bleibt auf hellem und dunklem Hintergrund lesbar).
    param([Drawing.Graphics]$Graphics,[string]$Text,[Drawing.Font]$Font,[Drawing.RectangleF]$Rect,[Drawing.Color]$Color,[string]$Align='Near',[int]$ShadowAlpha=110)
    $format=[Drawing.StringFormat]::new(); $format.LineAlignment=[Drawing.StringAlignment]::Center; $format.Alignment=[Drawing.StringAlignment]$Align
    $format.Trimming=[Drawing.StringTrimming]::EllipsisCharacter; $format.FormatFlags=[Drawing.StringFormatFlags]::NoWrap
    $Graphics.TextRenderingHint=[Drawing.Text.TextRenderingHint]::AntiAlias
    $shadow=[Drawing.SolidBrush]::new([Drawing.Color]::FromArgb($ShadowAlpha,0,20,60)); $brush=[Drawing.SolidBrush]::new($Color)
    try{
        if($ShadowAlpha -gt 0){$Graphics.DrawString($Text,$Font,$shadow,[Drawing.RectangleF]::new($Rect.X,$Rect.Y+1,$Rect.Width,$Rect.Height),$format)}
        $Graphics.DrawString($Text,$Font,$brush,$Rect,$format)
    }finally{$shadow.Dispose();$brush.Dispose();$format.Dispose()}
}

function Set-ControlDoubleBuffered {
    param([Windows.Forms.Control]$Control)
    try{[Windows.Forms.Control].GetProperty('DoubleBuffered',[Reflection.BindingFlags]'NonPublic,Instance').SetValue($Control,$true,$null)}catch{}
}

function Invoke-MenuItemPaint {
    # Menüpunkt: farbiger Leuchtpunkt (blau = prüfen/Programm, grün = bereinigen, orange = ändert das System), Text, Pfeil.
    param([Windows.Forms.Control]$Control,[Drawing.Graphics]$Graphics)
    $task=$Control.Tag; $state=$script:MenuItemState[$task.Id]
    $w=$Control.ClientSize.Width; $h=$Control.ClientSize.Height
    $Graphics.SmoothingMode=[Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $hover=$state.Hover -and $Control.Enabled
    if($hover){Invoke-PillPaint -Graphics $Graphics -Width $w -Height $h -Style 'blue' -Hover $false}
    elseif($state.Selected){
        $path=New-RoundedPath -Rect ([Drawing.RectangleF]::new(1,1,[float]($w-3),[float]($h-3))) -Radius ([float](($h-3)/2))
        $fill=[Drawing.SolidBrush]::new([Drawing.Color]::FromArgb(40,255,255,255)); $pen=[Drawing.Pen]::new([Drawing.Color]::FromArgb(85,255,255,255),[float]1)
        try{$Graphics.FillPath($fill,$path);$Graphics.DrawPath($pen,$path)}finally{$fill.Dispose();$pen.Dispose();$path.Dispose()}
    }
    $dotColor,$glowColor=switch($state.Kind){'green'{'#22C46A','#3DF08F'}'orange'{'#F0A020','#FFC040'}default{'#25A8E8','#4FD2FF'}}
    $dot=[float]($h*0.33); $dx=[float]($h*0.36); $dy=[float](($h-$dot)/2)
    $glow=[Drawing.SolidBrush]::new([Drawing.Color]::FromArgb(85,[Drawing.ColorTranslator]::FromHtml($glowColor)))
    $ball=[Drawing.Drawing2D.LinearGradientBrush]::new([Drawing.RectangleF]::new($dx,$dy,$dot,$dot),[Drawing.Color]::White,[Drawing.ColorTranslator]::FromHtml($dotColor),[float]55)
    try{
        $Graphics.FillEllipse($glow,[float]($dx-$dot*0.3),[float]($dy-$dot*0.3),[float]($dot*1.6),[float]($dot*1.6))
        $Graphics.FillEllipse($ball,$dx,$dy,$dot,$dot)
    }finally{$glow.Dispose();$ball.Dispose()}
    $textX=[float]($dx+$dot+$h*0.42)
    $textColor=if($Control.Enabled){[Drawing.Color]::White}else{[Drawing.Color]::FromArgb(150,255,255,255)}
    Write-ShadowText -Graphics $Graphics -Text $task.Label -Font $Control.Font -Rect ([Drawing.RectangleF]::new($textX,0,[float]($w-$textX-$h*0.9),[float]$h)) -Color $textColor
    $arrowAlpha=if($hover){235}else{115}
    Write-ShadowText -Graphics $Graphics -Text ([string][char]0x203A) -Font $Control.Font -Rect ([Drawing.RectangleF]::new([float]($w-$h*0.95),0,[float]($h*0.6),[float]$h)) -Color ([Drawing.Color]::FromArgb($arrowAlpha,255,255,255)) -Align 'Center' -ShadowAlpha 0
}

function Invoke-PillButtonPaint {
    # Runde Knöpfe der Fußleiste (Glas, Grün, Grau) mit kleinem Symbol.
    param([Windows.Forms.Control]$Control,[Drawing.Graphics]$Graphics)
    $state=$script:PillButtonState[$Control.Name]
    $w=$Control.ClientSize.Width; $h=$Control.ClientSize.Height
    Invoke-PillPaint -Graphics $Graphics -Width $w -Height $h -Style $state.Style -Hover ($state.Hover -and $Control.Enabled)
    $font=$Control.Font
    $Graphics.TextRenderingHint=[Drawing.Text.TextRenderingHint]::AntiAlias; $textSize=$Graphics.MeasureString($state.Text,$font,[Drawing.PointF]::Empty,[Drawing.StringFormat]::GenericTypographic)
    $icon=[float]($h*0.46); $gap=[float]($h*0.22)
    $total=[float]($textSize.Width+$(if($state.Icon){$icon+$gap}else{0}))
    $x=[float][Math]::Max($h*0.4,($w-$total)/2)
    if($state.Icon){
        $iy=[float](($h-$icon)/2)
        $pen=[Drawing.Pen]::new([Drawing.Color]::White,[float][Math]::Max(1.5,$h*0.05)); $pen.StartCap='Round'; $pen.EndCap='Round'; $pen.LineJoin='Round'
        $green=[Drawing.SolidBrush]::new([Drawing.ColorTranslator]::FromHtml('#7DFFB0')); $white=[Drawing.SolidBrush]::new([Drawing.Color]::White)
        try{
            # Koordinaten relativ zum Symbolquadrat (0..1) -> Pixel als [float] (eindeutige GDI+-Überladung).
            $px={param([double]$a)[float]($x+$icon*$a)}; $py={param([double]$a)[float]($iy+$icon*$a)}
            switch($state.Icon){
                'shield'{
                    $p=[Drawing.Drawing2D.GraphicsPath]::new()
                    $p.AddLines([Drawing.PointF[]]@([Drawing.PointF]::new((& $px 0.5),(& $py 0)),[Drawing.PointF]::new((& $px 0.9),(& $py 0.15)),[Drawing.PointF]::new((& $px 0.9),(& $py 0.5))))
                    $p.AddBezier((& $px 0.9),(& $py 0.5),(& $px 0.9),(& $py 0.78),(& $px 0.7),(& $py 0.92),(& $px 0.5),(& $py 1))
                    $p.AddBezier((& $px 0.5),(& $py 1),(& $px 0.3),(& $py 0.92),(& $px 0.1),(& $py 0.78),(& $px 0.1),(& $py 0.5))
                    $p.AddLine((& $px 0.1),(& $py 0.5),(& $px 0.1),(& $py 0.15)); $p.CloseFigure()
                    $Graphics.FillPath($green,$p); $pen.Width=[float]1.2; $Graphics.DrawPath($pen,$p); $p.Dispose()
                }
                'restore'{
                    $Graphics.DrawArc($pen,(& $px 0.08),(& $py 0.08),[float]($icon*0.84),[float]($icon*0.84),[float]150,[float]300)
                    $Graphics.DrawLines($pen,[Drawing.PointF[]]@([Drawing.PointF]::new((& $px 0),(& $py 0.42)),[Drawing.PointF]::new((& $px 0.14),(& $py 0.66)),[Drawing.PointF]::new((& $px 0.36),(& $py 0.5))))
                    $pen.Color=[Drawing.ColorTranslator]::FromHtml('#7DFFB0')
                    $Graphics.DrawLines($pen,[Drawing.PointF[]]@([Drawing.PointF]::new((& $px 0.5),(& $py 0.28)),[Drawing.PointF]::new((& $px 0.5),(& $py 0.52)),[Drawing.PointF]::new((& $px 0.68),(& $py 0.64))))
                }
                'play'{
                    $Graphics.DrawEllipse($pen,(& $px 0.02),(& $py 0.02),[float]($icon*0.96),[float]($icon*0.96))
                    $Graphics.FillPolygon($white,[Drawing.PointF[]]@([Drawing.PointF]::new((& $px 0.4),(& $py 0.28)),[Drawing.PointF]::new((& $px 0.75),(& $py 0.5)),[Drawing.PointF]::new((& $px 0.4),(& $py 0.72))))
                }
                'report'{
                    $Graphics.FillRectangle($white,(& $px 0.12),(& $py 0),[float]($icon*0.76),[float]$icon)
                    $pen.Color=[Drawing.ColorTranslator]::FromHtml('#1FA85A'); $pen.Width=[float][Math]::Max(1.2,$h*0.035)
                    foreach($line in 0.32,0.54,0.76){$Graphics.DrawLine($pen,(& $px 0.28),(& $py $line),(& $px 0.72),(& $py $line))}
                }
            }
        }finally{$pen.Dispose();$green.Dispose();$white.Dispose()}
        $x+=$icon+$gap
    }
    $color=if($state.Style -eq 'grey'){[Drawing.ColorTranslator]::FromHtml('#12324F')}else{[Drawing.Color]::White}
    $shadow=if($state.Style -eq 'grey'){0}else{110}
    Write-ShadowText -Graphics $Graphics -Text $state.Text -Font $font -Rect ([Drawing.RectangleF]::new($x,0,[float]($w-$x),[float]$h)) -Color $color -ShadowAlpha $shadow
}

function New-PillButton {
    param([Windows.Forms.Control]$Parent,[string]$Name,[string]$Text,[string]$Style,[string]$Icon,[int]$X,[int]$Y,[int]$Width,[int]$Height=44)
    $button=[Windows.Forms.Label]::new(); $button.Name=$Name; $button.Text=''; $button.Location=[Drawing.Point]::new($X,$Y); $button.Size=[Drawing.Size]::new($Width,$Height)
    $button.BackColor=[Drawing.Color]::Transparent; $button.Cursor=[Windows.Forms.Cursors]::Hand; $button.Font=[Drawing.Font]::new('Segoe UI Semibold',11)
    $script:PillButtonState[$Name]=@{Style=$Style;Icon=$Icon;Text=$Text;Hover=$false}
    Set-ControlDoubleBuffered $button
    $button.Add_Paint({param($sender,$e) Invoke-PillButtonPaint -Control $sender -Graphics $e.Graphics})
    $button.Add_MouseEnter({$script:PillButtonState[$this.Name].Hover=$true;$this.Invalidate()})
    $button.Add_MouseLeave({$script:PillButtonState[$this.Name].Hover=$false;$this.Invalidate()})
    $Parent.Controls.Add($button)
    return $button
}

function Get-WlanBackupBase {
    # Seit 1.24: WLAN-Sicherungen liegen im Kunden-Termin (<Termin>\WLAN-Profile); ohne Termin die alte Ablage.
    if ($script:Visit -and $script:Visit.VisitDir) { return (Join-Path $script:Visit.VisitDir 'WLAN-Profile') }
    return (Get-WlanLegacyBase)
}

function Get-WlanRestoreSources {
    # Ordner mit WLAN-Sicherungen für das Zurückspielen: alle Termine des aktuellen Kunden, danach die alte Ablage.
    $sources = @()
    if ($script:Visit -and $script:Visit.VisitDir) {
        $customerDir = Split-Path -Parent $script:Visit.VisitDir
        foreach ($visitDir in @(Get-ChildItem -LiteralPath $customerDir -Directory -ErrorAction SilentlyContinue)) {
            $candidate = Join-Path $visitDir.FullName 'WLAN-Profile'
            if (Test-Path -LiteralPath $candidate -PathType Container) { $sources += [pscustomobject]@{ Path = $candidate; Customer = $true; Visit = $visitDir.Name } }
        }
    }
    $legacy = Get-WlanLegacyBase
    if (Test-Path -LiteralPath $legacy -PathType Container) { $sources += [pscustomobject]@{ Path = $legacy; Customer = $false; Visit = '' } }
    return $sources
}

function Get-WlanLegacyBase {
    # Alte Ablage wie der WLAN-Profil-Manager (.bat/.exe): <Laufwerk, von dem das Kit läuft>\Datensicherung\WLAN-Profile.
    # Läuft das Kit vom Windows-Laufwerk, wird die Datenpartition des WinLiveStick bevorzugt (falls angesteckt).
    $root = [IO.Path]::GetPathRoot($PSScriptRoot)
    if ($root.TrimEnd('\') -ieq $env:SystemDrive) { $root = Get-RegistryBackupRoot }
    return (Join-Path $root 'Datensicherung\WLAN-Profile')
}

# =====================================================================================
# Aufgabenfenster (Stil wie das Datenumzug-Werkzeug): JEDE Kit-Aufgabe läuft in EINEM Fenster –
# links der Ablauf, rechts Seiten für die Rückfragen (Auswahlzeilen, Häkchen, Texteingabe), danach
# Ablauf mit Live-Protokoll und Ergebnis im selben Fenster. Keine MessageBox-Ketten mehr.
# Neue Aufgaben (auch künftig integrierte Werkzeuge): in Get-TaskWizard Seiten + Build (Worker-Parameter)
# bzw. Launch (öffnet ein Windows-Programm) festlegen.
# Seite = Hashtable: Nav, Title, Text (String oder {param($ctx)}), Kind info|choice|check|text, Key,
#   Items (@{Title;Sub;Short;Badge;BadgeKind green|orange|grey;Value;Checked;Disabled;Browse=<Beschreibung>}),
#   Default (Index), Init {param($ctx,$page)} (füllt Items/Text; $page.Error = Abbruchgrund), Skip {param($ctx)},
#   Validate {param($ctx)} -> Fehlertext, MustEqual (Bestätigungswort), Value (Vorgabe Text), AllowEmpty, NextText.
# Skriptblöcke arbeiten nur mit $ctx, $page und $script:-Werten (keine Closures: GetNewClosure verbiegt $script:).
# =====================================================================================
$script:Tw = $null
$script:TwFonts = @{}
$script:TwButtons = @{}
$script:TwCol = @{Text='#12324F';Muted='#5B7089';Blue='#1F74DA';Green='#1A8F4C';Red='#C8372D';Orange='#B86A00';Line='#D6E1EE';Soft='#F4F8FC';Hover='#EAF3FE';Sel='#E1EEFF'}

function Get-TwColor {
    param([string]$Name,[int]$Alpha=255)
    $hex=if($script:TwCol.ContainsKey($Name)){$script:TwCol[$Name]}else{$Name}
    $c=[Drawing.ColorTranslator]::FromHtml($hex); if($Alpha -lt 255){[Drawing.Color]::FromArgb($Alpha,$c)}else{$c}
}
function Get-TwPx { param([double]$Value) [int][Math]::Round($Value*$script:Tw.Scale) }
function Get-TwPf { param([double]$Value) [float]($Value*$script:Tw.Scale) }
function Get-TwFont {
    # Schriftgröße in Punkt bei 100 %, umgerechnet in Pixel des skalierten Fensters.
    param([double]$Size=10,[string]$Style='Regular',[string]$Name='Segoe UI')
    $key='{0}|{1}|{2}|{3}' -f $Name,$Size,$Style,$script:Tw.Scale
    if(-not $script:TwFonts.ContainsKey($key)){$script:TwFonts[$key]=[Drawing.Font]::new($Name,[float]($Size*96/72*$script:Tw.Scale),[Drawing.FontStyle]$Style,[Drawing.GraphicsUnit]::Pixel)}
    return $script:TwFonts[$key]
}
function Write-TwText {
    param([Drawing.Graphics]$Graphics,[string]$Text,[Drawing.Font]$Font,[Drawing.Color]$Color,[float]$X,[float]$Y,[float]$Width,[float]$Height,[string]$Align='Near',[string]$VAlign='Center',[switch]$Wrap)
    $format=[Drawing.StringFormat]::new(); $format.Alignment=[Drawing.StringAlignment]$Align; $format.LineAlignment=[Drawing.StringAlignment]$VAlign
    # Umbrochen: nur ganze Zeilen zeichnen (LineLimit), Rest mit "…" kürzen.
    $format.Trimming=[Drawing.StringTrimming]::EllipsisWord; $format.FormatFlags=if($Wrap){[Drawing.StringFormatFlags]::LineLimit}else{[Drawing.StringFormatFlags]::NoWrap}
    if(-not $Wrap){$format.Trimming=[Drawing.StringTrimming]::EllipsisCharacter}
    $Graphics.TextRenderingHint=[Drawing.Text.TextRenderingHint]::AntiAlias
    $brush=[Drawing.SolidBrush]::new($Color)
    try{$Graphics.DrawString($Text,$Font,$brush,[Drawing.RectangleF]::new($X,$Y,$Width,$Height),$format)}finally{$brush.Dispose();$format.Dispose()}
}
function Measure-TwText {
    # Höhe eines umbrochenen Textes in Pixeln (gleiche Messung wie beim Zeichnen).
    param([string]$Text,[Drawing.Font]$Font,[int]$Width)
    if(-not $Text){return 0}
    if(-not $script:TwMeasure){$script:TwMeasureBitmap=[Drawing.Bitmap]::new(4,4); $script:TwMeasure=[Drawing.Graphics]::FromImage($script:TwMeasureBitmap)}
    $script:TwMeasure.TextRenderingHint=[Drawing.Text.TextRenderingHint]::AntiAlias
    return [int][Math]::Ceiling($script:TwMeasure.MeasureString($Text,$Font,[Math]::Max(20,$Width)).Height)
}

function New-TwLabel {
    param([Windows.Forms.Control]$Parent,[double]$X,[double]$Y,[double]$Width,[double]$Height,[double]$Size=10,[string]$Style='Regular',[string]$Color='Text',[string]$Font='Segoe UI')
    $label=[Windows.Forms.Label]::new(); $label.UseMnemonic=$false; $label.AutoSize=$false
    $label.Location=[Drawing.Point]::new((Get-TwPx $X),(Get-TwPx $Y)); $label.Size=[Drawing.Size]::new((Get-TwPx $Width),(Get-TwPx $Height))
    $label.Font=Get-TwFont $Size $Style $Font; $label.ForeColor=Get-TwColor $Color; $label.BackColor=[Drawing.Color]::White
    $Parent.Controls.Add($label); return $label
}

function New-TwButton {
    # Pillen-Knopf (blau/grün/grau) wie im Datenumzug; deaktiviert = grau mit blasser Schrift.
    param([Windows.Forms.Control]$Parent,[string]$Name,[string]$Text,[string]$Style,[double]$X,[double]$Y,[double]$Width,[double]$Height=42,[double]$FontSize=10.5)
    $button=[Windows.Forms.Label]::new(); $button.Name=$Name; $button.Text=''; $button.Location=[Drawing.Point]::new((Get-TwPx $X),(Get-TwPx $Y)); $button.Size=[Drawing.Size]::new((Get-TwPx $Width),(Get-TwPx $Height))
    $button.BackColor=[Drawing.Color]::White; $button.Cursor=[Windows.Forms.Cursors]::Hand; $button.Font=Get-TwFont $FontSize 'Regular' 'Segoe UI Semibold'
    $script:TwButtons[$Name]=@{Text=$Text;Style=$Style;Hover=$false}
    Set-ControlDoubleBuffered $button
    $button.Add_Paint({
        param($sender,$e)
        $state=$script:TwButtons[$sender.Name]; $on=$sender.Enabled
        Invoke-PillPaint -Graphics $e.Graphics -Width $sender.ClientSize.Width -Height $sender.ClientSize.Height -Style $(if($on){$state.Style}else{'grey'}) -Hover ($state.Hover -and $on)
        $ink=if(-not $on){Get-TwColor '#8A9BB0'}elseif($state.Style -eq 'grey'){Get-TwColor 'Text'}else{[Drawing.Color]::White}
        Write-TwText -Graphics $e.Graphics -Text $state.Text -Font $sender.Font -Color $ink -X 0 -Y 0 -Width ([float]$sender.ClientSize.Width) -Height ([float]$sender.ClientSize.Height) -Align 'Center'
    })
    $button.Add_MouseEnter({$script:TwButtons[$this.Name].Hover=$true;$this.Invalidate()})
    $button.Add_MouseLeave({$script:TwButtons[$this.Name].Hover=$false;$this.Invalidate()})
    $button.Add_EnabledChanged({$this.Cursor=if($this.Enabled){[Windows.Forms.Cursors]::Hand}else{[Windows.Forms.Cursors]::Default};$this.Invalidate()})
    $Parent.Controls.Add($button); return $button
}
function Set-TwButton {
    param([Windows.Forms.Control]$Button,[string]$Text,[string]$Style,$Enabled,$Visible)
    $state=$script:TwButtons[$Button.Name]
    if($PSBoundParameters.ContainsKey('Text')){$state.Text=$Text}
    if($PSBoundParameters.ContainsKey('Style')){$state.Style=$Style}
    if($null -ne $Enabled){$Button.Enabled=[bool]$Enabled}
    if($null -ne $Visible){$Button.Visible=[bool]$Visible}
    $Button.Invalidate()
}

function Add-TwCard {
    param([Drawing.Graphics]$Graphics,[double]$X,[double]$Y,[double]$Width,[double]$Height)
    $radius=Get-TwPf 16
    for($i=8;$i -ge 1;$i--){
        $rect=[Drawing.RectangleF]::new((Get-TwPf ($X-$i*0.6)),(Get-TwPf ($Y+$i*0.7)),(Get-TwPf ($Width+$i*1.2)),(Get-TwPf ($Height+$i*0.6)))
        $path=New-RoundedPath -Rect $rect -Radius ([float]($radius+$i)); $brush=[Drawing.SolidBrush]::new([Drawing.Color]::FromArgb(7,20,50,90))
        try{$Graphics.FillPath($brush,$path)}finally{$brush.Dispose();$path.Dispose()}
    }
    $rect=[Drawing.RectangleF]::new((Get-TwPf $X),(Get-TwPf $Y),(Get-TwPf $Width),(Get-TwPf $Height))
    $path=New-RoundedPath -Rect $rect -Radius $radius
    $brush=[Drawing.SolidBrush]::new([Drawing.Color]::White); $pen=[Drawing.Pen]::new((Get-TwColor '#D3DEEA'),[float]1)
    try{$Graphics.FillPath($brush,$path);$Graphics.DrawPath($pen,$path)}finally{$brush.Dispose();$pen.Dispose();$path.Dispose()}
}

function New-TwBackground {
    # Kopfband (Aufgabe + Beschreibung), heller Körper, Karte "Ablauf" links und Inhaltskarte rechts.
    param([int]$Width,[int]$Height,[string]$Title,[string]$Subtitle)
    $bitmap=[Drawing.Bitmap]::new($Width,$Height,[Drawing.Imaging.PixelFormat]::Format32bppPArgb)
    $g=[Drawing.Graphics]::FromImage($bitmap)
    try{
        $g.SmoothingMode=[Drawing.Drawing2D.SmoothingMode]::AntiAlias; $g.PixelOffsetMode=[Drawing.Drawing2D.PixelOffsetMode]::HighQuality
        $w=[float]$Width; $h=[float]$Height; $hh=Get-TwPf 92
        $body=[Drawing.Drawing2D.LinearGradientBrush]::new([Drawing.RectangleF]::new(0,0,$w,$h),(Get-TwColor '#F1F6FC'),(Get-TwColor '#D5E2F0'),[float]90); $g.FillRectangle($body,[float]0,[float]0,$w,$h); $body.Dispose()
        $head=[Drawing.Drawing2D.LinearGradientBrush]::new([Drawing.RectangleF]::new(0,0,$w,$hh),(Get-TwColor '#0D3770'),(Get-TwColor '#2E86DF'),[float]0); $g.FillRectangle($head,[float]0,[float]0,$w,$hh); $head.Dispose()
        $glow=[Drawing.SolidBrush]::new([Drawing.Color]::FromArgb(16,255,255,255))
        $g.FillEllipse($glow,[float]($w*0.55),[float](-$hh*1.1),[float]($hh*2.6),[float]($hh*2.6)); $g.FillEllipse($glow,[float]($w*0.82),[float](-$hh*0.5),[float]($hh*1.7),[float]($hh*1.7)); $glow.Dispose()
        $gloss=[Drawing.Drawing2D.LinearGradientBrush]::new([Drawing.RectangleF]::new(0,0,$w,[float]($hh/2+1)),[Drawing.Color]::FromArgb(38,255,255,255),[Drawing.Color]::FromArgb(0,255,255,255),[float]90); $g.FillRectangle($gloss,[float]0,[float]0,$w,[float]($hh/2)); $gloss.Dispose()
        $shade=[Drawing.Drawing2D.LinearGradientBrush]::new([Drawing.RectangleF]::new(0,$hh,$w,(Get-TwPf 10)),[Drawing.Color]::FromArgb(45,10,40,80),[Drawing.Color]::FromArgb(0,10,40,80),[float]90); $g.FillRectangle($shade,[float]0,$hh,$w,(Get-TwPf 9)); $shade.Dispose()
        Write-TwText -Graphics $g -Text $Title -Font (Get-TwFont 21 'Regular' 'Segoe UI Light') -Color ([Drawing.Color]::White) -X (Get-TwPf 28) -Y (Get-TwPf 6) -Width (Get-TwPf 940) -Height (Get-TwPf 44)
        Write-TwText -Graphics $g -Text $Subtitle -Font (Get-TwFont 9.5) -Color ([Drawing.Color]::FromArgb(228,255,255,255)) -X (Get-TwPf 31) -Y (Get-TwPf 48) -Width (Get-TwPf 940) -Height (Get-TwPf 40) -VAlign 'Near' -Wrap
        Add-TwCard -Graphics $g -X 24 -Y 112 -Width 240 -Height 548
        Add-TwCard -Graphics $g -X 284 -Y 112 -Width 692 -Height 548
        Write-TwText -Graphics $g -Text 'ABLAUF' -Font (Get-TwFont 9 'Regular' 'Segoe UI Semibold') -Color (Get-TwColor 'Muted') -X (Get-TwPf 46) -Y (Get-TwPf 124) -Width (Get-TwPf 200) -Height (Get-TwPf 22)
    }finally{$g.Dispose()}
    return $bitmap
}

# ---- Ablauf links ------------------------------------------------------------------
function Get-TwVisiblePages {
    $tw=$script:Tw
    return @(for($i=0;$i -lt $tw.Pages.Count;$i++){$page=$tw.Pages[$i]; if(-not $page.Skip -or -not (& $page.Skip $tw.Ctx)){$i}})
}
function Get-TwPageSummary {
    param($Page)
    $ctx=$script:Tw.Ctx
    switch($Page.Kind){
        'choice'{if($null -ne $Page.Selected -and $Page.Selected -ge 0 -and $Page.Selected -lt @($Page.Items).Count){$item=$Page.Items[$Page.Selected]; if($item.Short){return [string]$item.Short}; return [string]$item.Title}; return ''}
        'check'{if(-not $Page.Initialized -and $Page.Init){return ''}; $all=@($Page.Items | Where-Object {$null -ne $_ -and -not $_.Disabled}); if(-not $all.Count){return ''}; return ('{0} von {1} gewählt' -f @($all | Where-Object {$_.Checked}).Count,$all.Count)}
        'text'{$value=[string]$ctx[$Page.Key]; if($Page.MustEqual){if($value -ceq $Page.MustEqual){return 'bestätigt'}else{return ''}}; return $value}
        default{return ''}
    }
}
function Invoke-TwNavPaint {
    param([Windows.Forms.Control]$Control,[Drawing.Graphics]$Graphics)
    $entry=$Control.Tag; $w=[float]$Control.ClientSize.Width; $h=[float]$Control.ClientSize.Height
    $Graphics.SmoothingMode=[Drawing.Drawing2D.SmoothingMode]::AntiAlias
    if($entry.Active -or ($entry.Hover -and $entry.Clickable)){
        $path=New-RoundedPath -Rect ([Drawing.RectangleF]::new(0.5,0.5,[float]($w-1),[float]($h-1))) -Radius (Get-TwPf 12)
        $fill=[Drawing.SolidBrush]::new($(if($entry.Active){Get-TwColor 'Sel'}else{Get-TwColor 'Hover'}))
        try{$Graphics.FillPath($fill,$path)}finally{$fill.Dispose();$path.Dispose()}
        if($entry.Active){
            $bar=New-RoundedPath -Rect ([Drawing.RectangleF]::new(0,[float]($h*0.22),(Get-TwPf 4),[float]($h*0.56))) -Radius (Get-TwPf 2)
            $barBrush=[Drawing.SolidBrush]::new((Get-TwColor 'Blue')); try{$Graphics.FillPath($barBrush,$bar)}finally{$barBrush.Dispose();$bar.Dispose()}
        }
    }
    $d=Get-TwPf 28; $cx=Get-TwPf 12; $cy=[float](($h-$d)/2)
    $circle=[Drawing.RectangleF]::new($cx,$cy,$d,$d)
    $c1,$c2=if($entry.Failed){'#FF9C8F','#C8372D'}elseif($entry.Done){'#8DF5B4','#1FA85A'}elseif($entry.Active){'#6CC4FF','#1F74DA'}else{'#F2F6FA','#C9D6E5'}
    $ball=[Drawing.Drawing2D.LinearGradientBrush]::new($circle,(Get-TwColor $c1),(Get-TwColor $c2),[float]90)
    $ring=[Drawing.Pen]::new([Drawing.Color]::FromArgb(190,255,255,255),(Get-TwPf 1.2))
    try{$Graphics.FillEllipse($ball,$circle);$Graphics.DrawEllipse($ring,$circle)}finally{$ball.Dispose();$ring.Dispose()}
    if($entry.Done -and -not $entry.Failed){
        $pen=[Drawing.Pen]::new([Drawing.Color]::White,(Get-TwPf 2.4)); $pen.StartCap='Round'; $pen.EndCap='Round'; $pen.LineJoin='Round'
        try{$Graphics.DrawLines($pen,[Drawing.PointF[]]@([Drawing.PointF]::new([float]($cx+$d*0.28),[float]($cy+$d*0.52)),[Drawing.PointF]::new([float]($cx+$d*0.44),[float]($cy+$d*0.68)),[Drawing.PointF]::new([float]($cx+$d*0.73),[float]($cy+$d*0.34))))}finally{$pen.Dispose()}
    } else {
        $numberColor=if($entry.Active -or $entry.Failed){[Drawing.Color]::White}else{Get-TwColor 'Muted'}
        Write-TwText -Graphics $Graphics -Text $(if($entry.Failed){'!'}else{[string]$entry.Number}) -Font (Get-TwFont 10.5 'Regular' 'Segoe UI Semibold') -Color $numberColor -X $cx -Y $cy -Width $d -Height $d -Align 'Center'
    }
    $tx=[float]($cx+$d+(Get-TwPf 11)); $tw=[float]($w-$tx-(Get-TwPf 6))
    $titleColor=if($entry.Active -or $entry.Done -or $entry.Clickable){Get-TwColor 'Text'}else{Get-TwColor 'Muted'}
    if($entry.Sub){
        Write-TwText -Graphics $Graphics -Text $entry.Title -Font (Get-TwFont 11 'Regular' 'Segoe UI Semibold') -Color $titleColor -X $tx -Y ([float]($h*0.1)) -Width $tw -Height ([float]($h*0.46))
        Write-TwText -Graphics $Graphics -Text $entry.Sub -Font (Get-TwFont 8.5) -Color (Get-TwColor 'Muted') -X $tx -Y ([float]($h*0.52)) -Width $tw -Height ([float]($h*0.36))
    } else {
        Write-TwText -Graphics $Graphics -Text $entry.Title -Font (Get-TwFont 11 'Regular' 'Segoe UI Semibold') -Color $titleColor -X $tx -Y 0 -Width $tw -Height $h
    }
}
function Update-TwNav {
    $tw=$script:Tw
    if(-not $tw -or $tw.Form.IsDisposed){return}
    $entries=New-Object 'System.Collections.Generic.List[object]'
    foreach($i in (Get-TwVisiblePages)){
        $page=$tw.Pages[$i]
        $isActive=($tw.State -eq 'wizard' -and $tw.Cur -eq $i)
        [void]$entries.Add(@{Title=[string]$page.Nav;Sub=$(if($isActive){''}else{Get-TwPageSummary $page});Page=$i;Active=$isActive;Done=($tw.State -ne 'wizard' -or $i -lt $tw.Cur);Clickable=($tw.State -eq 'wizard' -and $i -lt $tw.Cur);Failed=$false})
    }
    $runTitle=if($tw.Def.Launch){'Öffnen'}else{'Ausführen'}
    [void]$entries.Add(@{Title=$runTitle;Sub=[string]$tw.RunSub;Page=-1;Active=($tw.State -eq 'run');Done=($tw.State -eq 'done');Clickable=$false;Failed=$false})
    [void]$entries.Add(@{Title='Ergebnis';Sub=[string]$tw.DoneSub;Page=-2;Active=($tw.State -eq 'done' -and -not $tw.Failed);Done=$false;Clickable=$false;Failed=($tw.State -eq 'done' -and $tw.Failed)})
    $panel=$tw.NavPanel
    if($tw.NavLabels.Count -ne $entries.Count){
        foreach($old in $tw.NavLabels){$panel.Controls.Remove($old);$old.Dispose()}
        $tw.NavLabels=New-Object 'System.Collections.Generic.List[object]'
        for($i=0;$i -lt $entries.Count;$i++){
            $navItem=[Windows.Forms.Label]::new(); $navItem.Text=''; $navItem.BackColor=[Drawing.Color]::White
            $navItem.Location=[Drawing.Point]::new(0,(Get-TwPx ($i*56))); $navItem.Size=[Drawing.Size]::new($panel.ClientSize.Width,(Get-TwPx 52))
            Set-ControlDoubleBuffered $navItem
            $navItem.Add_Paint({param($sender,$e) Invoke-TwNavPaint -Control $sender -Graphics $e.Graphics})
            $navItem.Add_MouseEnter({$this.Tag.Hover=$true;$this.Invalidate()})
            $navItem.Add_MouseLeave({$this.Tag.Hover=$false;$this.Invalidate()})
            $navItem.Add_Click({if($this.Tag.Clickable -and -not $script:Tw.Busy){Show-TwPage -Index $this.Tag.Page}})
            $panel.Controls.Add($navItem); [void]$tw.NavLabels.Add($navItem)
        }
    }
    for($i=0;$i -lt $entries.Count;$i++){
        $entry=$entries[$i]; $entry.Number=$i+1
        $entry.Hover=($tw.NavLabels[$i].Tag -and $tw.NavLabels[$i].Tag.Hover)
        $tw.NavLabels[$i].Tag=$entry
        $tw.NavLabels[$i].Cursor=if($entry.Clickable){[Windows.Forms.Cursors]::Hand}else{[Windows.Forms.Cursors]::Default}
        $tw.NavLabels[$i].Invalidate()
    }
}

# ---- Auswahlzeilen -----------------------------------------------------------------
function Invoke-TwRowPaint {
    param([Windows.Forms.Control]$Control,[Drawing.Graphics]$Graphics)
    $tw=$script:Tw; $tag=$Control.Tag; $page=$tag.Page
    if(-not $page -or $tag.Index -ge @($page.Items).Count){return}
    $item=$page.Items[$tag.Index]
    $marker=($page.Kind -in @('choice','check')) -and -not $item.Disabled
    $selected=(($page.Kind -eq 'choice') -and $page.Selected -eq $tag.Index) -or (($page.Kind -eq 'check') -and $item.Checked)
    $w=[float]$Control.ClientSize.Width; $h=[float]($Control.ClientSize.Height-(Get-TwPf 8))
    $Graphics.SmoothingMode=[Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $path=New-RoundedPath -Rect ([Drawing.RectangleF]::new(1,1,[float]($w-3),[float]($h-2))) -Radius (Get-TwPf 12)
    $back=if($selected){Get-TwColor 'Sel'}elseif($tag.Hover -and $marker){Get-TwColor 'Hover'}elseif($item.Tone -eq 'warn'){Get-TwColor '#FFF6E8'}else{Get-TwColor 'Soft'}
    $fill=[Drawing.SolidBrush]::new($back)
    $pen=if($selected){[Drawing.Pen]::new((Get-TwColor 'Blue'),(Get-TwPf 1.8))}elseif($item.Tone -eq 'warn'){[Drawing.Pen]::new((Get-TwColor '#F0C98A'),[float]1)}else{[Drawing.Pen]::new((Get-TwColor 'Line'),[float]1)}
    try{$Graphics.FillPath($fill,$path);$Graphics.DrawPath($pen,$path)}finally{$fill.Dispose();$pen.Dispose();$path.Dispose()}
    if($marker){
        $d=Get-TwPf 18; $rx=Get-TwPf 18; $ry=if($item.Sub){Get-TwPf 14}else{[float](($h-$d)/2)}
        $ringColor=if($selected){Get-TwColor 'Blue'}else{Get-TwColor '#9FB2C8'}
        if($page.Kind -eq 'choice'){
            $ring=[Drawing.Pen]::new($ringColor,(Get-TwPf 1.6)); try{$Graphics.DrawEllipse($ring,$rx,$ry,$d,$d)}finally{$ring.Dispose()}
            if($selected){$dot=[Drawing.SolidBrush]::new((Get-TwColor 'Blue')); try{$Graphics.FillEllipse($dot,[float]($rx+$d*0.25),[float]($ry+$d*0.25),[float]($d*0.5),[float]($d*0.5))}finally{$dot.Dispose()}}
        } else {
            $box=New-RoundedPath -Rect ([Drawing.RectangleF]::new($rx,$ry,$d,$d)) -Radius (Get-TwPf 4)
            if($selected){$boxFill=[Drawing.SolidBrush]::new((Get-TwColor 'Blue')); try{$Graphics.FillPath($boxFill,$box)}finally{$boxFill.Dispose()}}
            else{$ring=[Drawing.Pen]::new($ringColor,(Get-TwPf 1.6)); try{$Graphics.DrawPath($ring,$box)}finally{$ring.Dispose()}}
            $box.Dispose()
            if($selected){
                $tick=[Drawing.Pen]::new([Drawing.Color]::White,(Get-TwPf 2.2)); $tick.StartCap='Round'; $tick.EndCap='Round'; $tick.LineJoin='Round'
                try{$Graphics.DrawLines($tick,[Drawing.PointF[]]@([Drawing.PointF]::new([float]($rx+$d*0.22),[float]($ry+$d*0.52)),[Drawing.PointF]::new([float]($rx+$d*0.43),[float]($ry+$d*0.72)),[Drawing.PointF]::new([float]($rx+$d*0.78),[float]($ry+$d*0.3))))}finally{$tick.Dispose()}
            }
        }
    }
    if($item.Badge){
        $font=Get-TwFont 8.5 'Regular' 'Segoe UI Semibold'
        $badgeWidth=[float]$tag.BadgeWidth; $bh=Get-TwPf 24; $bx=[float]($w-$badgeWidth-(Get-TwPf 16)); $by=if($item.Sub){Get-TwPf 11}else{[float](($h-$bh)/2)}
        $colors=switch($item.BadgeKind){'green'{'#DDF5E6','#17703C'}'orange'{'#FFEED6','#9A5A00'}'red'{'#FDE3E0','#A52A21'}default{'#E8EEF5','#4F647C'}}
        $bp=New-RoundedPath -Rect ([Drawing.RectangleF]::new($bx,$by,$badgeWidth,$bh)) -Radius ([float]($bh/2))
        $bb=[Drawing.SolidBrush]::new((Get-TwColor $colors[0])); try{$Graphics.FillPath($bb,$bp)}finally{$bb.Dispose();$bp.Dispose()}
        Write-TwText -Graphics $Graphics -Text $item.Badge -Font $font -Color (Get-TwColor $colors[1]) -X $bx -Y $by -Width $badgeWidth -Height $bh -Align 'Center'
    }
    $textX=[float]$tag.TextX; $textW=[float]$tag.TextWidth
    if($item.Sub){
        Write-TwText -Graphics $Graphics -Text $item.Title -Font (Get-TwFont 11.5 'Regular' 'Segoe UI Semibold') -Color (Get-TwColor 'Text') -X $textX -Y (Get-TwPf 9) -Width $textW -Height (Get-TwPf 26)
        Write-TwText -Graphics $Graphics -Text $item.Sub -Font (Get-TwFont 9.5) -Color (Get-TwColor 'Muted') -X $textX -Y (Get-TwPf 35) -Width $textW -Height ([float]($h-(Get-TwPf 38))) -VAlign 'Near' -Wrap
    } else {
        Write-TwText -Graphics $Graphics -Text $item.Title -Font (Get-TwFont 11.5 'Regular' 'Segoe UI Semibold') -Color (Get-TwColor 'Text') -X $textX -Y 0 -Width $textW -Height $h
    }
}
function Select-TwRow {
    param([int]$Index)
    $tw=$script:Tw; if($tw.Busy){return}; $page=$tw.Pages[$tw.Cur]
    if($Index -lt 0 -or $Index -ge @($page.Items | Where-Object {$null -ne $_}).Count){return}
    $item=$page.Items[$Index]
    if($item.Disabled -or $page.Kind -notin @('choice','check')){return}
    if($page.Kind -eq 'check'){
        $item.Checked=-not $item.Checked
        $tw.Ctx[$page.Key]=@($page.Items | Where-Object {$_.Checked -and -not $_.Disabled} | ForEach-Object {$_.Value})
    } else {
        if($item.Browse){
            $path=Show-FolderPicker -Description ([string]$item.Browse) -SelectedPath ([string]$item.Value) -CreateNewFolder $true
            if(-not $path){return}
            $item.Value=$path; $item.Sub=$path; $item.Short=$path
        }
        $page.Selected=$Index; $tw.Ctx[$page.Key]=$item.Value
    }
    $tw.ErrorLabel.Text=''
    foreach($row in $tw.Content.Controls){$row.Invalidate()}
    Update-TwNav; Update-TwButtons
}
function Add-TwRows {
    param($Page)
    $tw=$script:Tw; $panel=$tw.Content
    $items=@($Page.Items | Where-Object {$null -ne $_}); if(-not $items.Count){return}
    $width=$panel.ClientSize.Width-(Get-TwPx 2)
    $subFont=Get-TwFont 9.5; $badgeFont=Get-TwFont 8.5 'Regular' 'Segoe UI Semibold'
    $layouts=@()
    foreach($pass in 1,2){
        $layouts=@(); $total=0
        foreach($item in $items){
            $marker=($Page.Kind -in @('choice','check')) -and -not $item.Disabled
            $textX=if($marker){Get-TwPx 50}else{Get-TwPx 18}
            $badgeWidth=0; if($item.Badge){$badgeWidth=[int]($tw.Measure.MeasureString([string]$item.Badge,$badgeFont).Width+(Get-TwPx 18))}
            $textWidth=$width-$textX-$(if($badgeWidth){$badgeWidth+(Get-TwPx 28)}else{Get-TwPx 14})
            $height=Get-TwPx 62
            if($item.Sub){$height=[Math]::Max($height,(Get-TwPx 46)+(Measure-TwText -Text ([string]$item.Sub) -Font $subFont -Width $textWidth))}
            $height+=Get-TwPx 8
            $layouts+=@{TextX=$textX;TextWidth=$textWidth;BadgeWidth=$badgeWidth;Height=$height}; $total+=$height
        }
        if($pass -eq 1 -and $total -gt $panel.ClientSize.Height){$width-=[Windows.Forms.SystemInformation]::VerticalScrollBarWidth+(Get-TwPx 2)}else{break}
    }
    $y=0
    for($i=0;$i -lt $items.Count;$i++){
        $layout=$layouts[$i]
        $row=[Windows.Forms.Label]::new(); $row.Text=''; $row.BackColor=[Drawing.Color]::White
        $row.Location=[Drawing.Point]::new(0,$y); $row.Size=[Drawing.Size]::new($width,$layout.Height); $y+=$layout.Height
        $row.Tag=@{Page=$Page;Index=$i;Hover=$false;TextX=$layout.TextX;TextWidth=$layout.TextWidth;BadgeWidth=$layout.BadgeWidth}
        if(($Page.Kind -in @('choice','check')) -and -not $items[$i].Disabled){$row.Cursor=[Windows.Forms.Cursors]::Hand}
        Set-ControlDoubleBuffered $row
        $row.Add_Paint({param($sender,$e) Invoke-TwRowPaint -Control $sender -Graphics $e.Graphics})
        $row.Add_MouseEnter({$this.Tag.Hover=$true;$this.Invalidate()})
        $row.Add_MouseLeave({$this.Tag.Hover=$false;$this.Invalidate()})
        $row.Add_Click({Select-TwRow -Index $this.Tag.Index})
        $row.Add_DoubleClick({
            $page=$script:Tw.Pages[$script:Tw.Cur]
            if($page.Kind -eq 'choice' -and -not $page.Items[$this.Tag.Index].Browse -and $script:Tw.Next.Enabled){Invoke-TwNext}
        })
        $panel.Controls.Add($row)
    }
}

# ---- Seiten ------------------------------------------------------------------------
function Set-TwPageText {
    # Erklärungstext oben; der Inhaltsbereich beginnt direkt darunter.
    param([string]$Text)
    $tw=$script:Tw
    $tw.TextLabel.Text=$Text
    $height=[Math]::Min((Get-TwPx 250),(Measure-TwText -Text $Text -Font $tw.TextLabel.Font -Width $tw.TextLabel.Width)+(Get-TwPx 6))
    $tw.TextLabel.Height=[Math]::Max(0,$height)
    $top=$tw.TextLabel.Top+$tw.TextLabel.Height+$(if($Text){Get-TwPx 12}else{0})
    $tw.Content.Top=$top; $tw.Content.Height=[Math]::Max((Get-TwPx 60),(Get-TwPx 556)-$top)
}
function Clear-TwContent {
    $panel=$script:Tw.Content
    $panel.AutoScrollPosition=[Drawing.Point]::new(0,0)
    foreach($old in @($panel.Controls)){$panel.Controls.Remove($old);$old.Dispose()}
}
function Show-TwPage {
    param([int]$Index)
    $tw=$script:Tw; $page=$tw.Pages[$Index]; $tw.Cur=$Index; $tw.State='wizard'
    $tw.ErrorLabel.Text=''; $tw.TitleLabel.ForeColor=Get-TwColor 'Text'
    if(-not $page.Initialized){
        $page.Error=$null
        if($page.Init){
            $tw.TitleLabel.Text=[string]$page.Title; Set-TwPageText 'Bitte warten – die Angaben werden ermittelt …'; Clear-TwContent
            foreach($button in $tw.Back,$tw.Next){$button.Enabled=$false}
            Update-TwNav; $tw.Form.Cursor=[Windows.Forms.Cursors]::WaitCursor; $tw.Form.Refresh(); [Windows.Forms.Application]::DoEvents()
            # Während der Ermittlung keine weiteren Klicks verarbeiten (DoEvents würde sie sonst mitten hinein ausführen).
            $tw.Busy=$true
            try{& $page.Init $tw.Ctx $page | Out-Null}catch{$page.Error=$_.Exception.Message}
            finally{$tw.Busy=$false; if(-not $tw.Form.IsDisposed){$tw.Form.Cursor=[Windows.Forms.Cursors]::Default}}
            if($tw.Form.IsDisposed){return}
        }
        $page.Initialized=$true
        if($page.Kind -eq 'choice'){
            # Auswahl wiederherstellen (gleicher Wert wie zuvor) oder Vorgabe übernehmen.
            $page.Selected=-1; $items=@($page.Items | Where-Object {$null -ne $_})
            if($tw.Ctx.ContainsKey($page.Key) -and $null -ne $tw.Ctx[$page.Key]){for($i=0;$i -lt $items.Count;$i++){if(-not $items[$i].Browse -and -not $items[$i].Disabled -and [string]$items[$i].Value -eq [string]$tw.Ctx[$page.Key]){$page.Selected=$i;break}}}
            if($page.Selected -lt 0 -and $null -ne $page.Default -and $page.Default -ge 0 -and $page.Default -lt $items.Count -and -not $items[$page.Default].Disabled){$page.Selected=[int]$page.Default}
            $tw.Ctx[$page.Key]=if($page.Selected -ge 0){$items[$page.Selected].Value}else{$null}
        }
        if($page.Kind -eq 'check'){$tw.Ctx[$page.Key]=@($page.Items | Where-Object {$_.Checked -and -not $_.Disabled} | ForEach-Object {$_.Value})}
        if($page.Kind -eq 'text' -and -not $tw.Ctx.ContainsKey($page.Key)){$tw.Ctx[$page.Key]=[string]$page.Value}
    }
    $tw.TitleLabel.Text=[string]$page.Title
    $text=if($page.Text -is [scriptblock]){[string](& $page.Text $tw.Ctx)}else{[string]$page.Text}
    Set-TwPageText $text
    Clear-TwContent
    if($page.Kind -eq 'text'){
        $box=[Windows.Forms.TextBox]::new(); $box.Font=Get-TwFont 13; $box.Location=[Drawing.Point]::new((Get-TwPx 2),(Get-TwPx 4)); $box.Width=$tw.Content.ClientSize.Width-(Get-TwPx 8)
        $box.Text=[string]$tw.Ctx[$page.Key]
        $box.Add_TextChanged({$page=$script:Tw.Pages[$script:Tw.Cur]; $script:Tw.Ctx[$page.Key]=$this.Text; $script:Tw.ErrorLabel.Text=''; Update-TwButtons})
        $box.Add_KeyDown({param($sender,$e) if($e.KeyCode -eq 'Return'){$e.SuppressKeyPress=$true; if($script:Tw.Next.Enabled){Invoke-TwNext}}})
        $tw.Content.Controls.Add($box)
        if($page.Hint){$hint=[Windows.Forms.Label]::new(); $hint.UseMnemonic=$false; $hint.Font=Get-TwFont 9.5; $hint.ForeColor=Get-TwColor 'Muted'; $hint.BackColor=[Drawing.Color]::White; $hint.Location=[Drawing.Point]::new((Get-TwPx 2),$box.Bottom+(Get-TwPx 8)); $hint.Size=[Drawing.Size]::new($box.Width,(Get-TwPx 60)); $hint.Text=[string]$page.Hint; $tw.Content.Controls.Add($hint)}
        $box.Select(); $box.SelectionStart=$box.TextLength
    } else {
        Add-TwRows $page
    }
    if($page.Error){$tw.ErrorLabel.Text=[string]$page.Error}
    Update-TwNav; Update-TwButtons
}
function Test-TwPageReady {
    param($Page)
    $ctx=$script:Tw.Ctx
    switch($Page.Kind){
        'choice'{return ($null -ne $Page.Selected -and $Page.Selected -ge 0)}
        'check'{return ([bool]$Page.AllowEmpty -or @($ctx[$Page.Key]).Count -gt 0)}
        'text'{$value=[string]$ctx[$Page.Key]; if($Page.MustEqual){return ($value -ceq $Page.MustEqual)}; return ([bool]$Page.AllowEmpty -or $value.Trim().Length -gt 0)}
        default{return $true}
    }
}
function Update-TwButtons {
    $tw=$script:Tw
    if(-not $tw -or $tw.Form.IsDisposed){return}
    switch($tw.State){
        'wizard'{
            $page=$tw.Pages[$tw.Cur]; $visible=Get-TwVisiblePages
            $later=@($visible | Where-Object {$_ -gt $tw.Cur}); $earlier=@($visible | Where-Object {$_ -lt $tw.Cur})
            $nextText=if($later.Count){'Weiter'}elseif($page.NextText){[string]$page.NextText}elseif($tw.Def.Launch){'Öffnen'}else{'Starten'}
            Set-TwButton $tw.Cancel -Text 'Abbrechen' -Style 'grey' -Enabled $true -Visible $true
            Set-TwButton $tw.Back -Text 'Zurück' -Style 'grey' -Enabled $true -Visible ($earlier.Count -gt 0)
            Set-TwButton $tw.Next -Text $nextText -Style $(if($later.Count){'blue'}else{'green'}) -Enabled ((-not $page.Error) -and (Test-TwPageReady $page)) -Visible $true
        }
        'run'{
            Set-TwButton $tw.Cancel -Text 'Ausblenden' -Style 'grey' -Enabled $true -Visible $true
            Set-TwButton $tw.Back -Visible $false
            Set-TwButton $tw.Next -Text 'Läuft …' -Style 'blue' -Enabled $false -Visible $true
        }
        'done'{
            Set-TwButton $tw.Cancel -Text 'Protokoll öffnen' -Style 'grey' -Enabled $true -Visible ([bool]$tw.LogPath)
            Set-TwButton $tw.Back -Visible $false
            Set-TwButton $tw.Next -Text 'Fertig' -Style 'green' -Enabled $true -Visible $true
        }
    }
}
function Invoke-TwNext {
    $tw=$script:Tw
    if(-not $tw -or $tw.Form.IsDisposed -or $tw.Busy){return}
    if($tw.State -eq 'done'){$tw.Form.Close(); return}
    if($tw.State -ne 'wizard' -or -not $tw.Next.Enabled){return}
    $page=$tw.Pages[$tw.Cur]
    if($page.Validate){
        $message=$null; try{$message=& $page.Validate $tw.Ctx}catch{$message=$_.Exception.Message}
        if($message){$tw.ErrorLabel.Text=[string]$message; return}
    }
    # Spätere Seiten neu ermitteln (Angaben können von dieser Seite abhängen).
    for($j=$tw.Cur+1;$j -lt $tw.Pages.Count;$j++){$tw.Pages[$j].Initialized=$false}
    $later=@(Get-TwVisiblePages | Where-Object {$_ -gt $tw.Cur})
    if($later.Count){Show-TwPage -Index $later[0]}else{Start-TwRun}
}
function Invoke-TwBack {
    $tw=$script:Tw
    if($tw.State -ne 'wizard' -or $tw.Busy){return}
    $earlier=@(Get-TwVisiblePages | Where-Object {$_ -lt $tw.Cur})
    if($earlier.Count){Show-TwPage -Index $earlier[-1]}
}

# ---- Ablauf und Ergebnis -----------------------------------------------------------
function Invoke-TwBarPaint {
    param([Windows.Forms.Control]$Control,[Drawing.Graphics]$Graphics)
    $w=[float]$Control.ClientSize.Width; $h=[float]$Control.ClientSize.Height
    $Graphics.SmoothingMode=[Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $trackPath=New-RoundedPath -Rect ([Drawing.RectangleF]::new(0.5,0.5,[float]($w-1),[float]($h-1))) -Radius ([float](($h-1)/2))
    $track=[Drawing.SolidBrush]::new((Get-TwColor '#E2EAF3')); try{$Graphics.FillPath($track,$trackPath)}finally{$track.Dispose()}
    $tw=$script:Tw
    if($tw.State -eq 'run' -and $null -ne $tw.Percent -and $tw.Percent -ge 0){$x=[float]0; $fillWidth=[float][Math]::Max($h,$w*$tw.Percent/100); $hex=@('#7DCBFF','#2F8FF0','#1F74DA','#3A92F0')}
    elseif($tw.State -eq 'run'){$segment=$w*0.28; $x=[float](($w+$segment)*$tw.Phase-$segment); $fillWidth=[float]$segment; $hex=@('#7DCBFF','#2F8FF0','#1F74DA','#3A92F0')}
    else{$x=[float]0; $fillWidth=$w; $hex=if($tw.Failed){@('#FF9C8F','#E0574B','#C8372D','#D9483D')}else{@('#8DF5B4','#2FC46E','#1FA85A','#2BBB68')}}
    if($fillWidth -ge $h){
        $rect=[Drawing.RectangleF]::new([float]($x+0.5),0.5,[float]($fillWidth-1),[float]($h-1))
        $path=New-RoundedPath -Rect $rect -Radius ([float](($h-1)/2))
        $colors=[Drawing.Color[]]@($hex | ForEach-Object {Get-TwColor $_})
        $brush=[Drawing.Drawing2D.LinearGradientBrush]::new([Drawing.RectangleF]::new($rect.X,-1,[Math]::Max(1,$rect.Width),[float]($h+2)),$colors[0],$colors[3],[float]90)
        $blend=[Drawing.Drawing2D.ColorBlend]::new(4); $blend.Colors=$colors; $blend.Positions=[single[]]@(0,0.48,0.52,1); $brush.InterpolationColors=$blend
        try{$Graphics.SetClip($trackPath);$Graphics.FillPath($brush,$path);$Graphics.ResetClip()}finally{$brush.Dispose();$path.Dispose()}
    }
    $trackPath.Dispose()
}
function Update-TwProgress {
    # Fortschritt des Workers (Datensicherung, Wiederherstellung) in Balken und Statuszeile übernehmen
    $tw=$script:Tw
    if(-not $tw -or $tw.State -ne 'run' -or $tw.Sequence -or -not $tw.RunStatus -or $tw.RunStatus.IsDisposed){return}
    $file=Get-TaskProgressFile $script:CurrentLogPath
    if(-not $file -or -not [IO.File]::Exists($file)){return}
    try{$parts=[IO.File]::ReadAllText($file,[Text.Encoding]::UTF8) -split '\|',2}catch{return}   # wird gerade geschrieben
    $percent=0
    if($parts.Count -ne 2 -or -not [int]::TryParse($parts[0],[ref]$percent)){return}
    $tw.Percent=if($percent -ge 0){[Math]::Min(100,$percent)}else{$null}
    $text=if($percent -ge 0){'{0} %  ·  {1}' -f $percent,$parts[1]}else{$parts[1]}
    if($tw.RunStatus.Text -ne $text){$tw.RunStatus.Text=$text; $tw.Bar.Invalidate()}
}
function Get-TwLineColor {
    param([string]$Line)
    if($Line -cmatch '\bFEHLER\b|Fehler:|fehlgeschlagen|Startfehler'){return Get-TwColor 'Red'}
    if($Line -cmatch 'WARNUNG|Warnung|ACHTUNG'){return Get-TwColor 'Orange'}
    if($Line -cmatch 'HINWEIS|BEFUND|EMPFEHLUNG|Empfehlung'){return Get-TwColor 'Blue'}
    if($Line -match 'erfolgreich|abgeschlossen|\bOK\b'){return Get-TwColor 'Green'}
    return Get-TwColor 'Text'
}
function Add-TwLogText {
    # Neue Protokollzeilen farbig anhängen (große Blöcke ungefärbt, damit Robocopy-Ausgaben das Fenster nicht bremsen).
    param([string]$Text)
    $tw=$script:Tw
    if(-not $Text -or -not $tw -or -not $tw.Log -or $tw.Log.IsDisposed){return}
    $box=$tw.Log
    if($box.TextLength -gt 400000){$box.Select(0,150000); $box.ReadOnly=$false; $box.SelectedText=''; $box.ReadOnly=$true}
    $lines=$Text -split "`r?`n"; if($lines.Count -and $lines[-1] -eq ''){$lines=$lines[0..($lines.Count-2)]}
    if($lines.Count -gt 150){$box.SelectionStart=$box.TextLength; $box.SelectionLength=0; $box.SelectionColor=Get-TwColor 'Text'; $box.AppendText(($lines -join "`n")+"`n")}
    else{foreach($line in $lines){$box.SelectionStart=$box.TextLength; $box.SelectionLength=0; $box.SelectionColor=Get-TwLineColor $line; $box.AppendText($line+"`n")}}
    $box.SelectionStart=$box.TextLength; $box.ScrollToCaret()
}
function Show-TwRunView {
    param([string]$Status)
    $tw=$script:Tw
    Clear-TwContent; $panel=$tw.Content; $width=$panel.ClientSize.Width-(Get-TwPx 2)
    $tw.RunStatus=[Windows.Forms.Label]::new(); $tw.RunStatus.UseMnemonic=$false; $tw.RunStatus.Font=Get-TwFont 11 'Regular' 'Segoe UI Semibold'; $tw.RunStatus.ForeColor=Get-TwColor 'Text'; $tw.RunStatus.BackColor=[Drawing.Color]::White
    $tw.RunStatus.Location=[Drawing.Point]::new(0,0); $tw.RunStatus.Size=[Drawing.Size]::new($width,(Get-TwPx 26)); $tw.RunStatus.Text=$Status; $panel.Controls.Add($tw.RunStatus)
    $tw.Bar=[Windows.Forms.Label]::new(); $tw.Bar.Text=''; $tw.Bar.BackColor=[Drawing.Color]::White; $tw.Bar.Location=[Drawing.Point]::new(0,(Get-TwPx 30)); $tw.Bar.Size=[Drawing.Size]::new($width,(Get-TwPx 14))
    Set-ControlDoubleBuffered $tw.Bar; $tw.Bar.Add_Paint({param($sender,$e) Invoke-TwBarPaint -Control $sender -Graphics $e.Graphics}); $panel.Controls.Add($tw.Bar)
    $tw.Log=[Windows.Forms.RichTextBox]::new(); $tw.Log.ReadOnly=$true; $tw.Log.BorderStyle='None'; $tw.Log.BackColor=Get-TwColor '#F6F9FD'; $tw.Log.ForeColor=Get-TwColor 'Text'
    $tw.Log.Font=Get-TwFont 9 'Regular' 'Consolas'; $tw.Log.WordWrap=$true; $tw.Log.ScrollBars='Vertical'; $tw.Log.DetectUrls=$false
    $tw.Log.Location=[Drawing.Point]::new(0,(Get-TwPx 54)); $tw.Log.Size=[Drawing.Size]::new($width,$panel.ClientSize.Height-(Get-TwPx 56)); $panel.Controls.Add($tw.Log)
}
function Start-TwRun {
    $tw=$script:Tw
    $tw.State='run'; $tw.RunStarted=Get-Date; $tw.RunSub='läuft'; $tw.Failed=$false; $tw.Percent=$null
    $tw.TitleLabel.Text=if($tw.Def.Launch){'Wird geöffnet …'}else{'Aufgabe läuft'}; $tw.TitleLabel.ForeColor=Get-TwColor 'Text'; $tw.ErrorLabel.Text=''
    Set-TwPageText $(if($tw.Def.Launch){''}else{'Das Fenster darf ausgeblendet werden – die Aufgabe läuft weiter. Ein Klick auf die Statuszeile im Hauptfenster holt es zurück.'})
    Show-TwRunView -Status ('Läuft: {0}' -f $tw.Task.Label)
    Update-TwNav; Update-TwButtons; $tw.Form.Refresh()
    if($tw.Def.Launch){
        try{$message=[string](& $tw.Def.Launch $tw.Ctx | Select-Object -Last 1); Complete-TwLaunch -Text $message -Failed $false}
        catch{Complete-TwLaunch -Text $_.Exception.Message -Failed $true}
        return
    }
    $run=@{}
    try{$built=& $tw.Def.Build $tw.Ctx; if($built -is [hashtable]){$run=$built}}catch{Complete-TwLaunch -Text $_.Exception.Message -Failed $true; return}
    $script:ProgressForm=$tw.Form
    if($run.Sequence){
        # Mehrere Aufgaben nacheinander (Routine-Wartung): alle Fragen sind beantwortet, die Schritte laufen ohne Rückfrage.
        $tw.Sequence=@($run.Sequence); $tw.SeqIndex=0; $tw.SeqResults=New-Object 'System.Collections.Generic.List[object]'
        if(-not $tw.Sequence.Count){Complete-TwLaunch -Text 'Es wurde keine Aufgabe gewählt.' -Failed $true; return}
        $tw.TitleLabel.Text='Aufgaben laufen nacheinander'
        Start-TwSequenceStep; return
    }
    $failure=Start-KitTaskWorker -Task $tw.Task -Run $run
    if($failure){[void](Complete-TaskWindowRun -ExitCode 1 -StatusText 'Start fehlgeschlagen' -Extra $failure)}
}
function Complete-TwLaunch {
    # Ergebnis für Aufgaben, die nur ein Windows-Programm öffnen (bzw. für Fehler vor dem Start).
    param([string]$Text,[bool]$Failed)
    $tw=$script:Tw
    if(-not $tw -or $tw.Form.IsDisposed){return}
    $tw.State='done'; $tw.Failed=$Failed; $tw.RunSub=if($Failed){'nicht gestartet'}else{'erledigt'}; $tw.DoneSub=if($Failed){'Fehler'}else{'geöffnet'}
    $tw.TitleLabel.Text=if($Failed){'Nicht gestartet'}else{'Geöffnet'}; $tw.TitleLabel.ForeColor=if($Failed){Get-TwColor 'Red'}else{Get-TwColor 'Green'}
    Set-TwPageText $Text; Clear-TwContent
    Update-TwNav; Update-TwButtons
}
function Format-TwDuration {
    param([TimeSpan]$Duration)
    if($Duration.TotalHours -ge 1){return ('{0} h {1:00} min' -f [int][Math]::Floor($Duration.TotalHours),$Duration.Minutes)}
    if($Duration.TotalMinutes -ge 1){return ('{0} min {1:00} s' -f [int][Math]::Floor($Duration.TotalMinutes),$Duration.Seconds)}
    return ('{0} s' -f [int]$Duration.TotalSeconds)
}

# Kurznamen für die Folge-Knöpfe auf der Ergebnisseite.
$script:TaskShortLabels=@{
    system_diagnosis='Systemdiagnose'; startup_analysis='Startanalyse'; driver_check='Treiber prüfen'; performance_summary='Leistungsanalyse'
    cleanup='Bereinigung'; optimize_volumes='Laufwerke optimieren'; repair_windows='Windows reparieren'; repair_update='Update reparieren'
    driver_install='Treiber installieren'; program_updates='Programme aktualisieren'; remove_update='Update entfernen'; pause_updates='Updates pausieren'; safemode_exit='Abges. Modus beenden'
    system_protection='Computerschutz'; system_restore_ui='Wiederherstellung'; backup_data='Daten sichern'; restore_data='Daten zurückspielen'; wlan_profiles='WLAN-Profile'; network_check='Netzwerk prüfen'
    recent_changes='Letzte Änderungen'; launch_record='Programmstart aufzeichnen'
}

function Get-RecommendationTaskIds {
    # Ordnet eine Empfehlung (Text der Analysen) den Kit-Aufgaben zu, die sie umsetzen.
    param([string]$Text)
    $ids=@()
    switch -Regex ($Text){
        'Abgesicherten Modus beenden'{$ids+='safemode_exit'}
        'Kumulatives Update entfernen'{$ids+='remove_update'}
        'Windows Update pausieren'{$ids+='pause_updates'}
        'Windows reparieren|Komponentenspeicher|Integritätsverletzungen'{$ids+='repair_windows'}
        'Treiber installieren \(Windows Update\)|Treiber-Update\(s\) bei Windows Update'{$ids+='driver_install'}
        'Temp bereinigen|Bereinigung \(Temp|Speicher freigeben|fast voll|temporäre Dateien'{$ids+='cleanup'}
        'Computerschutz ist aus'{$ids+='system_protection'}
        'Systemwiederherstellung \(rstrui'{$ids+='system_restore_ui'}
        'Daten sichern'{$ids+='backup_data'}
        'Startprobleme analysieren'{$ids+='startup_analysis'}
        "'Leistungsanalyse'"{$ids+='performance_summary'}
        '\(Systemdiagnose\)'{$ids+='system_diagnosis'}
        'Gerät\(e\) mit Fehler im Geräte-Manager'{$ids+='driver_check'}
        'Programme aktualisieren|veraltete Programme|Programm-Updates'{$ids+='program_updates'}
        'Netzwerk prüfen und zurücksetzen'{$ids+='network_check'}
        "'Was wurde zuletzt geändert\?'"{$ids+='recent_changes'}
        'erneut aufzeichnen|Aufzeichnung wiederholen'{$ids+='launch_record'}
    }
    return $ids
}

function Test-TwDriverOffers {
    # $true, wenn die letzte Treiberprüfung Treiber bei Windows Update gefunden hat.
    $jsonFile=$script:LastDriverUpdatesFile
    if(-not $jsonFile -or -not (Test-Path -LiteralPath $jsonFile)){return $false}
    try{return (@(ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($jsonFile,[Text.Encoding]::UTF8)) | ForEach-Object {$_} | Where-Object {$_.Id}).Count -gt 0)}catch{return $false}
}

function Get-TaskFollowUps {
    # Sinnvolle nächste Aufgaben nach einer Aufgabe: feste Paare plus Zuordnung der Empfehlungen (höchstens 3).
    param([string]$TaskId,[int]$ExitCode,[string[]]$Recommendations,[string[]]$Exclude=@())
    $ids=New-Object 'System.Collections.Generic.List[string]'
    if($ExitCode -eq 0 -or $ExitCode -eq 2){
        switch($TaskId){
            'driver_check'{if(Test-TwDriverOffers){$ids.Add('driver_install')}}
            'remove_update'{$ids.Add('pause_updates')}
            'backup_data'{$ids.Add('wlan_profiles')}
            'restore_data'{$ids.Add('wlan_profiles')}
        }
    }
    foreach($text in @($Recommendations)){foreach($id in @(Get-RecommendationTaskIds $text)){if(-not $ids.Contains($id)){$ids.Add($id)}}}
    $result=@($ids | Where-Object {$_ -ne $TaskId -and @($Exclude) -notcontains $_ -and $script:TaskShortLabels.ContainsKey($_)})
    if($result -contains 'driver_install' -and -not (Test-TwDriverOffers)){$result=@($result | Where-Object {$_ -ne 'driver_install'})}
    return @($result | Select-Object -First 3)
}

function Invoke-TwFollowUp {
    # Folge-Knopf: nächstes Aufgabenfenster an derselben Stelle öffnen (ersetzt das fertige Fenster).
    param([string]$TaskId)
    $task=$script:TaskCatalog | Where-Object {$_.Id -eq $TaskId} | Select-Object -First 1
    if(-not $task){return}
    if($script:CurrentWorker -and -not $script:CurrentWorker.HasExited){& $script:ShowBusyMessage; return}
    $location=$null
    if($script:Tw -and $script:Tw.Form -and -not $script:Tw.Form.IsDisposed){$location=$script:Tw.Form.Location}
    $script:SourceDrivePath=''; $script:OperationBox.SelectedItem=$task.Label
    Open-TaskWindow -Task $task -Location $location
}

function New-TwResultBox {
    # Ergebnisfläche (RichTextBox) im Inhaltsbereich; mit Folge-Knöpfen bleibt unten eine Leiste frei.
    param([string[]]$FollowUps)
    $tw=$script:Tw
    Clear-TwContent
    # Ohne AutoScroll: die Knopfleiste sitzt fest am unteren Rand (sonst erscheinen Rollbalken über den Knöpfen).
    $panel=$tw.Content; $panel.AutoScroll=$false; $panel.AutoScrollPosition=[Drawing.Point]::new(0,0)
    $width=$panel.ClientSize.Width-(Get-TwPx 2)
    $reserve=if(@($FollowUps).Count){Get-TwPx 54}else{0}
    $rowY=[double]($panel.ClientSize.Height/$tw.Scale)-42
    $box=[Windows.Forms.RichTextBox]::new(); $box.ReadOnly=$true; $box.BorderStyle='None'; $box.BackColor=[Drawing.Color]::White; $box.ForeColor=Get-TwColor 'Text'
    $box.Font=Get-TwFont 10; $box.ScrollBars='Vertical'; $box.DetectUrls=$false; $box.Location=[Drawing.Point]::new(0,0); $box.Size=[Drawing.Size]::new($width,$panel.ClientSize.Height-(Get-TwPx 2)-$reserve)
    $panel.Controls.Add($box); $tw.Log=$null
    if(@($FollowUps).Count){
        $caption=New-TwLabel -Parent $panel -X 0 -Y $rowY -Width 112 -Height 40 -Size 9.5 -Color 'Muted'
        $caption.Text='Als Nächstes:'; $caption.TextAlign='MiddleLeft'
        $x=112
        for($i=0;$i -lt @($FollowUps).Count;$i++){
            $id=@($FollowUps)[$i]
            $button=New-TwButton -Parent $panel -Name ('tw_follow'+$i) -Text ([string]$script:TaskShortLabels[$id]) -Style 'blue' -X $x -Y $rowY -Width 172 -Height 40 -FontSize 9.5
            $script:TwButtons[$button.Name].TaskId=$id
            $button.Add_Click({
                # Erst nach dem Klick-Ereignis wechseln (das Fenster mit diesem Knopf wird dabei geschlossen).
                $timer=[Windows.Forms.Timer]::new(); $timer.Interval=30; $timer.Tag=[string]$script:TwButtons[$this.Name].TaskId
                $timer.Add_Tick({$this.Stop(); $id=[string]$this.Tag; $this.Dispose(); Invoke-TwFollowUp -TaskId $id})
                $timer.Start()
            })
            $x+=178
        }
    }
    return $box
}

function Add-TwResultLine {
    param([Windows.Forms.RichTextBox]$Box,[string]$Text,[string]$Color='Text',[bool]$Bold=$false)
    $Box.SelectionStart=$Box.TextLength; $Box.SelectionLength=0; $Box.SelectionColor=Get-TwColor $Color
    $Box.SelectionFont=if($Bold){Get-TwFont 11 'Regular' 'Segoe UI Semibold'}else{Get-TwFont 10}
    $Box.AppendText($Text+"`n")
}

function Get-TwLogResultLines {
    param([string]$LogPath)
    if(-not $LogPath -or -not (Test-Path -LiteralPath $LogPath -PathType Leaf)){return @()}
    try{return @(Get-ReportResultLines -LogText ([IO.File]::ReadAllText($LogPath,[Text.Encoding]::UTF8)))}catch{return @()}
}

function Show-TwWindowFront {
    $tw=$script:Tw
    if(-not $tw.Form.Visible){$tw.Form.Show()}
    if($tw.Form.WindowState -eq 'Minimized'){$tw.Form.WindowState='Normal'}
    $tw.Form.Activate()
}

function Start-TwSequenceStep {
    # Nächsten Schritt der Routine-Wartung starten (Protokoll läuft im selben Fenster weiter).
    $tw=$script:Tw
    $step=$tw.Sequence[$tw.SeqIndex]; $count=$tw.Sequence.Count
    $tw.StepStarted=Get-Date
    $tw.RunSub=('{0} von {1}: {2}' -f ($tw.SeqIndex+1),$count,[string]$script:TaskShortLabels[$step.Task.Id])
    if($tw.RunStatus -and -not $tw.RunStatus.IsDisposed){$tw.RunStatus.Text=('Läuft ({0}/{1}): {2}' -f ($tw.SeqIndex+1),$count,$step.Task.Label)}
    Add-TwLogText ("{0}===== {1}/{2}: {3} =====" -f $(if($tw.SeqIndex){"`n"}else{''}),($tw.SeqIndex+1),$count,$step.Task.Label)
    Update-TwNav
    $run=if($step.Run -is [hashtable]){$step.Run}else{@{}}
    $failure=Start-KitTaskWorker -Task $step.Task -Run $run
    if($failure){[void](Complete-TaskWindowRun -ExitCode 1 -StatusText 'Start fehlgeschlagen' -Extra $failure)}
}

function Complete-TwSequence {
    # Gemeinsames Ergebnis der Routine-Wartung: Überblick, offene Empfehlungen, Ergebnis je Aufgabe.
    $tw=$script:Tw
    $results=$tw.SeqResults.ToArray()
    $failed=@($results | Where-Object {$_.ExitCode -ne 0 -and $_.ExitCode -ne 2})
    $warned=@($results | Where-Object {$_.ExitCode -eq 2})
    $overall=if($failed.Count){1}elseif($warned.Count){2}else{0}
    $tw.State='done'; $tw.Failed=($overall -eq 1)
    $logDir=if($script:Visit){$script:Visit.LogDir}elseif(@($results | Where-Object {$_.LogPath}).Count){Split-Path -Parent (@($results | Where-Object {$_.LogPath})[0].LogPath)}else{$null}
    $tw.LogPath=$logDir
    $statusText=switch($overall){0{'Routine-Wartung abgeschlossen'}2{'Abgeschlossen mit Hinweisen'}default{'Abgeschlossen – mit Fehlern'}}
    $tw.RunSub=('{0} Aufgaben erledigt' -f $results.Count); $tw.DoneSub=switch($overall){0{'ohne Befund'}2{'mit Hinweisen'}default{('{0} mit Fehler' -f $failed.Count)}}
    $tw.TitleLabel.Text=$statusText
    $tw.TitleLabel.ForeColor=switch($overall){0{Get-TwColor 'Green'}2{Get-TwColor 'Orange'}default{Get-TwColor 'Red'}}
    Set-TwPageText ('Dauer {0}, {1} Aufgaben{2}.' -f (Format-TwDuration ((Get-Date)-$tw.RunStarted)),$results.Count,$(if($logDir){" – Protokolle: $logDir"}else{''}))
    # Empfehlungen zusammenführen; was in diesem Durchgang schon erledigt wurde (z. B. Bereinigung), entfällt.
    $doneIds=@($results | Where-Object {$_.ExitCode -eq 0 -or $_.ExitCode -eq 2} | ForEach-Object {$_.Task.Id})
    $recs=New-Object 'System.Collections.Generic.List[string]'
    foreach($result in $results){
        foreach($text in @($result.Recs)){
            if(-not $text -or $recs.Contains([string]$text)){continue}
            $mapped=@(Get-RecommendationTaskIds $text)
            if($mapped.Count -and -not @($mapped | Where-Object {$doneIds -notcontains $_}).Count){continue}
            $recs.Add([string]$text)
        }
    }
    $follow=New-Object 'System.Collections.Generic.List[string]'
    foreach($result in $results){foreach($id in @(Get-TaskFollowUps -TaskId $result.Task.Id -ExitCode $result.ExitCode -Recommendations $recs.ToArray() -Exclude $doneIds)){if(-not $follow.Contains($id)){$follow.Add($id)}}}
    $box=New-TwResultBox -FollowUps ($follow.ToArray() | Select-Object -First 3)
    Add-TwResultLine $box 'Überblick' 'Text' $true
    foreach($result in $results){
        $mark,$color=switch($result.ExitCode){0{[string][char]0x2713,'Green'}2{'!','Orange'}default{[string][char]0x2717,'Red'}}
        Add-TwResultLine $box ('{0}  {1} – {2} ({3})' -f $mark,$result.Task.Label,$result.Status,(Format-TwDuration $result.Duration)) $color
        if($result.Extra){Add-TwResultLine $box ('     '+$result.Extra) 'Red'}
    }
    Add-TwResultLine $box ''
    if($recs.Count){
        Add-TwResultLine $box 'Empfohlene nächste Schritte' 'Text' $true
        for($i=0;$i -lt [Math]::Min(8,$recs.Count);$i++){Add-TwResultLine $box ('{0}. {1}' -f ($i+1),$recs[$i]) 'Blue'}
    } else {Add-TwResultLine $box 'Keine weiteren Schritte nötig.' 'Green'}
    foreach($result in $results){
        Add-TwResultLine $box ''
        Add-TwResultLine $box ('Ergebnis: {0}' -f $result.Task.Label) 'Text' $true
        $lines=@(Get-TwLogResultLines $result.LogPath)
        if($lines.Count){foreach($line in ($lines | Select-Object -First 25)){Add-TwResultLine $box ('• '+$line) $(if($line -cmatch '^(FEHLER|Startfehler)'){'Red'}elseif($line -cmatch '^WARNUNG'){'Orange'}else{'Text'})}}
        else{Add-TwResultLine $box $(if($result.ExitCode -eq 0){'Keine Auffälligkeiten.'}else{'Details im Protokoll.'}) 'Muted'}
    }
    $box.SelectionStart=0; $box.ScrollToCaret()
    $script:StatusLabel.Text=('{0} ({1} Aufgaben)' -f $statusText,$results.Count)
    Update-TwNav; Update-TwButtons
    Show-TwWindowFront
    return $true
}

function Complete-TaskWindowRun {
    # Vom Protokoll-Timer aufgerufen, wenn der Worker fertig ist. Rückgabe $true, wenn das Aufgabenfenster das Ergebnis zeigt.
    param([int]$ExitCode,[string]$StatusText,[string[]]$Recommendations,[string]$NoneText,[string]$Extra)
    $tw=$script:Tw
    if(-not $tw -or -not $tw.Form -or $tw.Form.IsDisposed -or $tw.State -ne 'run'){return $false}
    if($tw.Sequence){
        $step=$tw.Sequence[$tw.SeqIndex]
        $tw.SeqResults.Add([pscustomobject]@{Task=$step.Task;ExitCode=$ExitCode;Status=$StatusText;Recs=@($Recommendations);NoneText=$NoneText;Extra=$Extra;LogPath=$script:CurrentLogPath;Duration=((Get-Date)-$tw.StepStarted)})
        Add-TwLogText ('-> {0}: {1}' -f $step.Task.Label,$StatusText)
        $tw.SeqIndex++
        if($tw.SeqIndex -lt $tw.Sequence.Count){Start-TwSequenceStep; return $true}
        return (Complete-TwSequence)
    }
    $tw.State='done'; $tw.Failed=($ExitCode -ne 0 -and $ExitCode -ne 2); $tw.LogPath=$script:CurrentLogPath
    $tw.RunSub='erledigt'; $tw.DoneSub=$StatusText
    $tw.TitleLabel.Text=$StatusText
    $tw.TitleLabel.ForeColor=switch($ExitCode){0{Get-TwColor 'Green'}2{Get-TwColor 'Orange'}default{Get-TwColor 'Red'}}
    Set-TwPageText ('Dauer {0}{1}.' -f (Format-TwDuration ((Get-Date)-$tw.RunStarted)),$(if($tw.LogPath){" – Protokoll: $($tw.LogPath)"}else{''}))
    if($tw.RunStatus -and -not $tw.RunStatus.IsDisposed){$tw.RunStatus.Text=$StatusText}
    $follow=@(Get-TaskFollowUps -TaskId $tw.Task.Id -ExitCode $ExitCode -Recommendations @($Recommendations))
    $box=New-TwResultBox -FollowUps $follow
    if($Extra){Add-TwResultLine $box $Extra 'Red'; Add-TwResultLine $box ''}
    if($Recommendations -and $Recommendations.Count){
        Add-TwResultLine $box 'Empfohlene nächste Schritte' 'Text' $true
        for($i=0;$i -lt [Math]::Min(6,$Recommendations.Count);$i++){Add-TwResultLine $box ('{0}. {1}' -f ($i+1),$Recommendations[$i]) 'Blue'}
        Add-TwResultLine $box ''
    } elseif($NoneText){Add-TwResultLine $box $NoneText 'Green'; Add-TwResultLine $box ''}
    $lines=@(Get-TwLogResultLines $tw.LogPath)
    Add-TwResultLine $box 'Ergebnis laut Protokoll' 'Text' $true
    if($lines.Count){foreach($line in ($lines | Select-Object -First 80)){Add-TwResultLine $box ('• '+$line) $(if($line -cmatch '^(FEHLER|Startfehler)'){'Red'}elseif($line -cmatch '^WARNUNG'){'Orange'}else{'Text'})}}
    else{Add-TwResultLine $box $(if($ExitCode -eq 0){'Keine Auffälligkeiten.'}else{'Details im Protokoll (Knopf "Protokoll öffnen").'}) 'Muted'}
    $box.SelectionStart=0; $box.ScrollToCaret()
    Update-TwNav; Update-TwButtons
    Show-TwWindowFront
    return $true
}

function Open-TaskWindow {
    # Öffnet das Aufgabenfenster für eine Kit-Aufgabe (ersetzt ein noch offenes, nicht laufendes).
    param([Parameter(Mandatory=$true)]$Task,$Location)
    if($script:Tw -and $script:Tw.Form -and -not $script:Tw.Form.IsDisposed){
        if($script:Tw.Busy){$script:Tw.Form.Activate(); return}
        if($script:Tw.State -eq 'run'){[void](Show-RunningTaskWindow); return}
        $script:Tw.Form.Close()
    }
    $script:MainForm.Cursor=[Windows.Forms.Cursors]::WaitCursor
    try{$definition=Get-TaskWizard -Task $Task}finally{$script:MainForm.Cursor=[Windows.Forms.Cursors]::Default}
    if(-not $definition){return}
    $scale=Get-FitScale -DesignWidth 1000 -DesignHeight 680 -MaxScale $script:DialogScale -Fill 0.92
    $script:Tw=@{Task=$Task;Def=$definition;Ctx=$definition.Ctx;Pages=@($definition.Pages);Cur=-1;State='wizard';Scale=$scale;NavLabels=(New-Object 'System.Collections.Generic.List[object]');Phase=0.0;RunSub='';DoneSub='';Failed=$false;LogPath=$null}
    if(-not $script:Tw.Ctx){$script:Tw.Ctx=@{}}
    $tw=$script:Tw
    if(-not $script:TwMeasure){$script:TwMeasureBitmap=[Drawing.Bitmap]::new(4,4); $script:TwMeasure=[Drawing.Graphics]::FromImage($script:TwMeasureBitmap)}
    $tw.Measure=$script:TwMeasure
    $form=[Windows.Forms.Form]::new(); $tw.Form=$form
    $form.Text=('System-Service-Kit – {0}' -f $Task.Label); $form.FormBorderStyle='FixedSingle'; $form.MaximizeBox=$false; $form.ShowInTaskbar=$false
    $form.AutoScaleMode=[Windows.Forms.AutoScaleMode]::None; $form.ClientSize=[Drawing.Size]::new((Get-TwPx 1000),(Get-TwPx 680)); $form.BackColor=Get-TwColor '#E6EEF7'
    if($script:AppIcon){$form.Icon=$script:AppIcon}
    $tw.Background=New-TwBackground -Width $form.ClientSize.Width -Height $form.ClientSize.Height -Title $Task.Label -Subtitle ([string]$Task.Description)
    $form.BackgroundImageLayout='None'; $form.BackgroundImage=$tw.Background
    $tw.NavPanel=[Windows.Forms.Panel]::new(); $tw.NavPanel.BackColor=[Drawing.Color]::White; $tw.NavPanel.Location=[Drawing.Point]::new((Get-TwPx 34),(Get-TwPx 150)); $tw.NavPanel.Size=[Drawing.Size]::new((Get-TwPx 222),(Get-TwPx 500)); $form.Controls.Add($tw.NavPanel)
    $tw.TitleLabel=New-TwLabel -Parent $form -X 308 -Y 126 -Width 644 -Height 34 -Size 15 -Font 'Segoe UI Semibold'
    $tw.TextLabel=New-TwLabel -Parent $form -X 308 -Y 164 -Width 644 -Height 40 -Size 10
    $tw.Content=[Windows.Forms.Panel]::new(); $tw.Content.BackColor=[Drawing.Color]::White; $tw.Content.AutoScroll=$true; $tw.Content.Location=[Drawing.Point]::new((Get-TwPx 308),(Get-TwPx 214)); $tw.Content.Size=[Drawing.Size]::new((Get-TwPx 646),(Get-TwPx 340)); $form.Controls.Add($tw.Content)
    $tw.ErrorLabel=New-TwLabel -Parent $form -X 308 -Y 558 -Width 644 -Height 40 -Size 9.5 -Color 'Red'
    $tw.Cancel=New-TwButton -Parent $form -Name 'tw_cancel' -Text 'Abbrechen' -Style 'grey' -X 308 -Y 604 -Width 170
    $tw.Back=New-TwButton -Parent $form -Name 'tw_back' -Text 'Zurück' -Style 'grey' -X 640 -Y 604 -Width 144
    $tw.Next=New-TwButton -Parent $form -Name 'tw_next' -Text 'Weiter' -Style 'blue' -X 796 -Y 604 -Width 156
    $tw.Cancel.Add_Click({
        $tw=$script:Tw
        switch($tw.State){
            'wizard'{$tw.Form.Close()}
            'run'{$tw.Form.Hide()}
            'done'{if($tw.LogPath -and (Test-Path -LiteralPath $tw.LogPath)){try{$viewer=if(Test-Path -LiteralPath $tw.LogPath -PathType Container){Join-Path $env:WINDIR 'explorer.exe'}else{Get-WindowsToolPath 'notepad.exe'}; Start-Process -FilePath $viewer -ArgumentList ('"{0}"' -f $tw.LogPath) -ErrorAction Stop | Out-Null}catch{$tw.ErrorLabel.Text=$_.Exception.Message}}}
        }
    })
    $tw.Back.Add_Click({Invoke-TwBack})
    $tw.Next.Add_Click({Invoke-TwNext})
    $tw.Timer=[Windows.Forms.Timer]::new(); $tw.Timer.Interval=45
    $tw.Timer.Add_Tick({$tw=$script:Tw; if($tw -and $tw.State -eq 'run' -and $tw.Bar -and -not $tw.Bar.IsDisposed -and $tw.Form.Visible){$tw.Phase=($tw.Phase+0.012)%1.0; $tw.Bar.Invalidate()}})
    $form.Add_FormClosing({
        param($sender,$eventArgs)
        # Läuft die Aufgabe noch, wird das Fenster nur ausgeblendet.
        if($script:Tw -and $script:Tw.Form -eq $sender -and $script:Tw.State -eq 'run' -and $script:CurrentWorker -and -not $script:CurrentWorker.HasExited){$eventArgs.Cancel=$true; $sender.Hide()}
    })
    $form.Add_FormClosed({
        param($sender,$eventArgs)
        $tw=$script:Tw
        if($tw -and $tw.Form -eq $sender){
            $tw.Timer.Stop(); $tw.Timer.Dispose()
            if($tw.Background){$tw.Background.Dispose()}
            if($script:ProgressForm -eq $sender){$script:ProgressForm=$null}
            $script:Tw.Log=$null
        }
    })
    $owner=$script:MainForm
    $form.StartPosition='Manual'
    $form.Location=[Drawing.Point]::new([int]($owner.Left+[Math]::Max(0,($owner.Width-$form.Width)/2)),[int]($owner.Top+[Math]::Max(0,($owner.Height-$form.Height)/2)))
    if($Location -is [Drawing.Point]){$form.Location=$Location}
    $area=[Windows.Forms.Screen]::FromControl($owner).WorkingArea
    $form.Location=[Drawing.Point]::new([int][Math]::Max($area.Left,[Math]::Min($form.Left,$area.Right-$form.Width)),[int][Math]::Max($area.Top,[Math]::Min($form.Top,$area.Bottom-$form.Height)))
    $tw.Timer.Start()
    $form.Show($owner)
    $first=@(Get-TwVisiblePages)
    if($first.Count){Show-TwPage -Index $first[0]}else{Start-TwRun}
}

function Start-KitTaskWorker {
    # Startet den Worker-Prozess einer Kit-Aufgabe. $Run: Folder, Source, Customer, IncludeProfiles, IncludeOneDrive, Option, EnableProtection.
    # Rückgabe: Fehlertext oder $null.
    param([Parameter(Mandatory=$true)]$Task,[hashtable]$Run=@{})
    $reportDirectory=if($script:Visit){$script:Visit.LogDir}else{Join-Path ([Environment]::GetFolderPath([Environment+SpecialFolder]::MyDocuments)) 'System-Service-Kit\Berichte'}
    New-Item -ItemType Directory -Path $reportDirectory -Force | Out-Null
    $script:CurrentLogPath=Join-Path $reportDirectory ('{0}_{1}.log' -f $Task.Id,(Get-Date -Format 'yyyyMMdd_HHmmss'))
    [IO.File]::WriteAllText($script:CurrentLogPath,'',$script:Utf8NoBom)
    $script:LogReadOffset=0
    $script:CurrentSessionTask=Register-SessionTask -Task $Task.Label -Status 'Läuft' -LogPath $script:CurrentLogPath -ExitCode $null; $script:CurrentTaskId=$Task.Id
    $script:RunButton.Enabled=$false; $script:OperationBox.Enabled=$false; $script:FolderBox.Enabled=$false; $script:BrowseButton.Enabled=$false
    $psExe=Join-Path $PSHOME 'powershell.exe'
    $workerArgs=@('-NoLogo','-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',$PSCommandPath,'-Worker','-TaskId',$Task.Id,'-LogPath',$script:CurrentLogPath)
    if($Run.Folder){$workerArgs+=@('-FolderPath',[string]$Run.Folder)}
    if($Run.Source){$workerArgs+=@('-SourcePath',[string]$Run.Source)}
    if($Run.Customer){$workerArgs+=@('-CustomerName',[string]$Run.Customer)}
    if($Task.Id -in @('cleanup_user_temp','cleanup','restore_data','network_check') -and $script:InteractiveUser.Sid){$workerArgs+=@('-TargetUserSid',$script:InteractiveUser.Sid)}
    if($Run.IncludeProfiles){$workerArgs+=@('-IncludeProfiles')}
    if($Run.IncludeOneDrive){$workerArgs+=@('-IncludeOneDrive')}
    if($Run.IncludeDrivers){$workerArgs+=@('-IncludeDrivers')}
    if($Run.Option){$workerArgs+=@('-Option',[string]$Run.Option)}
    # Termin an jede Aufgabe weitergeben (Sicherungspunkte im Kunden-Termin, Kundenname in info.txt).
    if($script:Visit){$workerArgs+=@('-VisitDir',$script:Visit.VisitDir); if(-not $Run.Customer){$workerArgs+=@('-CustomerName',$script:Visit.Customer)}}
    if($Run.EnableProtection){$workerArgs+=@('-EnableSystemProtection')}
    try{
        Add-ProgressText ("Protokoll: $script:CurrentLogPath`r`n")
        $script:CurrentWorker=Start-Process -FilePath $psExe -ArgumentList (Join-ProcessArguments $workerArgs) -WindowStyle Hidden -PassThru -ErrorAction Stop
        $script:StatusLabel.Text="Läuft: $($Task.Label) – Klick zeigt den Fortschritt"; $script:LogTimer.Start()
        return $null
    }catch{
        $message=$_.Exception.Message
        if($script:CurrentSessionTask){$script:CurrentSessionTask.Status='Start fehlgeschlagen';$script:CurrentSessionTask.FinishedAt=Get-Date;$script:CurrentSessionTask.ExitCode=1;$script:CurrentSessionTask=$null}
        $script:StatusLabel.Text='Start fehlgeschlagen'; $script:RunButton.Enabled=$true; $script:OperationBox.Enabled=$true; $script:FolderBox.Enabled=$true; $script:BrowseButton.Enabled=$true
        foreach($taskLink in $script:TaskLinks.Values){$taskLink.Enabled=$true}
        [IO.File]::AppendAllText($script:CurrentLogPath,("Startfehler: {0}" -f $message)+[Environment]::NewLine,$script:Utf8NoBom)
        return ("Startfehler: $message")
    }
}

function Format-KitSize {
    param([int64]$Bytes)
    if($Bytes -ge 1GB){'{0:N1} GB' -f ($Bytes/1GB)}else{'{0:N0} MB' -f ($Bytes/1MB)}
}

function Get-TwFolderSize {
    # Größe für die Anzeige; gesperrte Ordner zählen als 0 statt die Seite abzubrechen.
    param([string]$Path)
    try{return [int64](Get-FolderSizeBytes $Path)}catch{return [int64]0}
}

function New-TwProtectionPage {
    # Gemeinsame Seite vor Reparaturen: Wiederherstellungspunkt bzw. Registry-Sicherung (abgesicherter Modus).
    # Erwartet $ctx.SafeMode und $ctx.Protection (Get-SystemProtectionState); Ergebnis $ctx.protect = 'enable' | 'none' | $null (aktiv).
    return @{Nav='Absicherung';Title='Wiederherstellungspunkt';Kind='choice';Key='protect';Default=0
        Skip={param($ctx) $ctx.Protection -and $ctx.Protection.Enabled -and -not $ctx.SafeMode}
        Init={param($ctx,$page)
            if($ctx.SafeMode){
                $page.Kind='info'; $page.Items=@(); $ctx.protect='none'
                $page.Text=("Windows läuft im abgesicherten Modus ({0}). Hier kann Windows keine Wiederherstellungspunkte anlegen.`r`n`r`nStattdessen wird vorher die Registry gesichert (mit dem WinLiveStick über 'Sicherungspunkt zurückspielen' wiederherstellbar)." -f $env:SAFEBOOT_OPTION)
                return
            }
            $state=$ctx.Protection
            if($state.BlockedByPolicy){
                $page.Text=("Der Computerschutz für {0} ist per Gruppenrichtlinie gesperrt. Ein Wiederherstellungspunkt kann nicht angelegt werden." -f $state.Drive)
                $page.Items=@(@{Title='Ohne Wiederherstellungspunkt fortfahren';Sub='Vorher wird die Registry gesichert.';Short='ohne Punkt';Value='none'})
                return
            }
            $page.Text=("Der Computerschutz (Systemwiederherstellung) ist für {0} nicht aktiv. Ohne Wiederherstellungspunkt lassen sich Änderungen nicht rückgängig machen." -f $state.Drive)
            $page.Items=@(
                @{Title='Computerschutz aktivieren und Punkt anlegen';Sub='Speicher max. 5 % des Laufwerks; der Punkt wird direkt vor dem Start angelegt.';Short='Punkt wird angelegt';Value='enable';Badge='Empfohlen';BadgeKind='green'},
                @{Title='Ohne Wiederherstellungspunkt';Sub='Stattdessen wird die Registry gesichert.';Short='ohne Punkt';Value='none'}
            )
        }
    }
}

function Get-TwProtectionNote {
    param($ctx)
    if($ctx.SafeMode){return 'Abgesicherter Modus: Vorher wird die Registry gesichert (Wiederherstellungspunkte sind hier nicht möglich).'}
    if($ctx.Protection -and $ctx.Protection.Enabled){return 'Computerschutz aktiv – vorher wird ein Wiederherstellungspunkt angelegt.'}
    return ''
}

function Get-TaskWizard {
    # Seiten je Aufgabe für das Aufgabenfenster (Open-TaskWindow). Rückgabe @{Ctx;Pages;Build|Launch}.
    param([Parameter(Mandatory=$true)]$Task)
    $ctx=@{TaskId=$Task.Id;Label=$Task.Label}
    $intro=@{Nav='Überblick';Title=$Task.Label;Kind='info';Text=[string]$Task.Description}
    switch($Task.Id){
        'recent_changes'{
            $intro.Text=('{0}{1}Die Liste steht danach im Protokoll.' -f $Task.Description,"`r`n`r`n")
            return @{Ctx=$ctx;Pages=@($intro);Build={param($ctx) @{}}}
        }
        'launch_record'{
            $intro.Text=('{0}{1}1. Das Problemprogramm ganz schließen (auch im Task-Manager).{1}2. Hier starten und warten, bis im Protokoll „JETZT das Programm starten“ steht.{1}3. Das Programm oder Spiel wie gewohnt starten. Das Kit misst 60 Sekunden lang mit.' -f $Task.Description,"`r`n`r`n")
            return @{Ctx=$ctx;Pages=@($intro);Build={param($ctx) @{}}}
        }
        {$_ -in @('system_diagnosis','startup_analysis','driver_check','performance_summary')}{
            $intro.Text=('{0}{1}Das Ergebnis und die empfohlenen nächsten Schritte erscheinen am Ende in diesem Fenster.' -f $Task.Description,"`r`n`r`n")
            return @{Ctx=$ctx;Pages=@($intro);Build={param($ctx) @{}}}
        }
        'routine_maintenance'{
            $choices=@(
                @('system_diagnosis',$true,'SMART-Werte, Ereignisprotokolle, Updates, Systemdateien, Computerschutz – nur lesend.'),
                @('startup_analysis',$false,'Nur bei Startproblemen, Bluescreens oder Neustart-Schleifen nötig – nur lesend.'),
                @('driver_check',$true,'Fehlende/fehlerhafte Treiber, Bluescreen-Treiber, Treiber bei Windows Update (ca. 30 s) – nur lesend.'),
                @('performance_summary',$true,'Bremsen: HDD statt SSD, RAM, Autostart, Startdauer, Energieplan, Virenscanner – nur lesend.'),
                @('cleanup',$true,'Temp-Dateien und Caches – was genau, wird auf der nächsten Seite gewählt.'),
                @('optimize_volumes',$true,'SSD = TRIM (Sekunden), Festplatte = Defragmentierung (kann lange dauern).')
            )
            $items=@(foreach($choice in $choices){
                $catalogTask=$script:TaskCatalog | Where-Object {$_.Id -eq $choice[0]} | Select-Object -First 1
                if($catalogTask){@{Title=$catalogTask.Label;Sub=$choice[2];Value=$choice[0];Checked=$choice[1];Badge=$(if($choice[0] -in @('cleanup','optimize_volumes')){'ändert'}else{'prüft'});BadgeKind=$(if($choice[0] -in @('cleanup','optimize_volumes')){'green'}else{'grey'})}}
            })
            $pickTasks=@{Nav='Aufgaben';Title='Was soll in diesem Durchgang laufen?';Kind='check';Key='tasks';Items=$items
                Text='Analysen laufen zuerst. Reparaturen und Update-Entfernung gehören bewusst nicht dazu – das Ergebnis bietet sie bei Bedarf an.'
            }
            $cleanTask=$script:TaskCatalog | Where-Object {$_.Id -eq 'cleanup'} | Select-Object -First 1
            $cleanPick=(Get-TaskWizard -Task $cleanTask).Pages[0]
            $cleanPick.Nav='Bereinigung'
            $cleanPick.Skip={param($ctx) @($ctx.tasks) -notcontains 'cleanup'}
            $summary=@{Nav='Zusammenfassung';Title='Routine-Wartung starten';Kind='info';NextText='Starten'
                Text={param($ctx)
                    $order=@('system_diagnosis','startup_analysis','driver_check','performance_summary','cleanup','optimize_volumes')
                    $lines=@(); $n=0
                    foreach($id in $order){
                        if(@($ctx.tasks) -notcontains $id){continue}
                        $n++; $label=($script:TaskCatalog | Where-Object {$_.Id -eq $id} | Select-Object -First 1).Label
                        if($id -eq 'cleanup'){
                            $partPage=$script:Tw.Pages | Where-Object {$_.Key -eq 'parts'} | Select-Object -First 1
                            $parts=@($partPage.Items | Where-Object {$_.Checked} | ForEach-Object {$_.Title})
                            $label+=(': '+($parts -join ', '))
                        }
                        $lines+=('{0}.  {1}' -f $n,$label)
                    }
                    ("Diese Aufgaben laufen jetzt nacheinander ohne weitere Rückfrage:`r`n`r`n{0}`r`n`r`nDas Fenster darf währenddessen ausgeblendet werden. Am Ende erscheint ein gemeinsames Ergebnis mit den empfohlenen nächsten Schritten." -f ($lines -join "`r`n"))
                }
            }
            return @{Ctx=$ctx;Pages=@($pickTasks,$cleanPick,$summary);Build={param($ctx)
                $order=@('system_diagnosis','startup_analysis','driver_check','performance_summary','cleanup','optimize_volumes')
                $sequence=@(foreach($id in $order){
                    if(@($ctx.tasks) -notcontains $id){continue}
                    $stepTask=$script:TaskCatalog | Where-Object {$_.Id -eq $id} | Select-Object -First 1
                    if(-not $stepTask){continue}
                    $stepRun=if($id -eq 'cleanup'){@{Option=(@($ctx.parts) -join ',')}}else{@{}}
                    @{Task=$stepTask;Run=$stepRun}
                })
                @{Sequence=$sequence}
            }}
        }
        'network_check'{
            $ctx.SafeMode=Test-SafeMode; $ctx.Protection=if($ctx.SafeMode){$null}else{Get-SystemProtectionState}
            $mode=@{Nav='Art';Title='Netzwerk prüfen oder auch beheben?';Kind='choice';Key='mode';Default=0
                Text="Die Prüfung ruft mehrere Webseiten ab (DNS, Verbindungsaufbau, HTTPS mit größeren Datenmengen), misst die Paketgröße (MTU) und sucht Proxy, hosts-Umleitungen, fremde Winsock-Einträge, Filtertreiber (auch Reste alter Virenscanner), VPN und Firewall-Sperren. Dauer etwa 1–2 Minuten.`r`n`r`nTypisch: Google geht, andere Seiten laufen in eine Zeitüberschreitung -> meist MTU, Filtertreiber oder Proxy."
                Items=@(
                    @{Title='Nur prüfen';Sub='Ändert nichts. Ergebnis und Empfehlungen erscheinen am Ende und im Bericht.';Short='nur prüfen';Value='check'},
                    @{Title='Prüfen und Probleme beheben';Sub='Auf der nächsten Seite wählen, was zurückgesetzt wird; danach wird erneut geprüft (vorher Wiederherstellungspunkt).';Short='prüfen + beheben';Value='fix';Badge='Problembehandlung';BadgeKind='orange'}
                )
            }
            $partsPage=@{Nav='Behebung';Title='Was soll behoben bzw. zurückgesetzt werden?';Kind='check';Key='parts'
                Skip={param($ctx) $ctx.mode -ne 'fix'}
                Text='Vorgewählt ist, was die Schnellprüfung auffällig findet. Teile ohne Befund ändern nichts. Winsock/TCP/IP wirken erst nach einem Neustart.'
                Init={param($ctx,$page)
                    $q=$null; try{$q=Get-NetQuickState -UserSid $script:InteractiveUser.Sid}catch{}
                    $ctx.Quick=$q
                    $proxy=$q -and ($q.Proxy.UserProxyEnabled -or $q.Proxy.AutoConfigUrl -or $q.Proxy.WinHttp)
                    $hosts=$q -and @($q.Hosts).Count; $wins=$q -and @($q.Winsock).Count; $binds=$q -and @($q.Bindings).Count
                    $tune=$q -and $q.AutoTuning -and $q.AutoTuning -notmatch '^Normal$'
                    $left=@(); if($q){$left=@($q.Drivers | Where-Object {-not $_.Installed} | ForEach-Object {$_.Vendor} | Select-Object -Unique)}
                    $found={param($b,$t) if($b){@{Badge=$t;BadgeKind='orange'}}else{@{Badge='unauffällig';BadgeKind='green'}}}
                    $mk={param($title,$value,$checked,$sub,$flag,$flagText,$tone) $i=@{Title=$title;Value=$value;Checked=[bool]$checked;Sub=$sub}; if($flagText){$b=& $found $flag $flagText; $i.Badge=$b.Badge; $i.BadgeKind=$b.BadgeKind}; if($tone){$i.Tone=$tone}; $i}
                    $items=@(
                        (& $mk 'DNS-Zwischenspeicher leeren' 'dns' $true 'Harmlos; alte bzw. falsche Namensauflösungen werden verworfen.' $false ''),
                        (& $mk 'Paketgröße (MTU) anpassen' 'mtu' $true 'Nur wenn die Messung eine zu große MTU ergibt (typisch: Google geht, andere Seiten nicht). Sonst bleibt alles, wie es ist.' $false ''),
                        (& $mk 'Proxy entfernen' 'proxy' $proxy $(if($proxy){'Eingetragen: '+((@($q.Proxy.UserProxy,$q.Proxy.AutoConfigUrl,$q.Proxy.WinHttp) | Where-Object {$_}) -join '; ')+' – nur entfernen, wenn der Kunde keinen Proxy braucht (Firmennetz).'}else{'Internetoptionen und WinHTTP; alte Werte stehen im Protokoll.'}) $proxy 'eingetragen'),
                        (& $mk 'hosts-Datei auf Standard zurücksetzen' 'hosts' $hosts $(if($hosts){'{0} Umleitung(en), z. B. {1} – die alte Datei wird gesichert.' -f @($q.Hosts).Count,@($q.Hosts)[0]}else{'Die alte Datei wird gesichert.'}) $hosts 'Umleitungen'),
                        (& $mk 'Winsock zurücksetzen' 'winsock' $wins $(if($wins){'Fremde Einträge: '+((@($q.Winsock) | ForEach-Object {Split-Path -Leaf ([Environment]::ExpandEnvironmentVariables($_.Path))}) -join ', ')+'. Neustart nötig.'}else{'Entfernt fremde Einträge (z. B. von Werbe-/Schutzprogrammen). Neustart nötig.'}) $wins 'fremde Einträge'),
                        (& $mk 'Fremde Netzwerkfilter am Adapter deaktivieren' 'filters' $false $(if($binds){((@($q.Bindings) | ForEach-Object {$_.Name}) -join ', ')+' – umkehrbar (Befehl steht im Protokoll). VPN-/Virtualisierungsfilter nur bewusst abschalten.'}else{'Keine gefunden.'}) $binds 'vorhanden' 'warn'),
                        (& $mk 'TCP-Autotuning auf Standard' 'tcpglobal' $tune $(if($q -and $q.AutoTuning){'Aktuell: '+$q.AutoTuning}else{'Fensterskalierung auf Windows-Standard (Normal).'}) $tune 'eingeschränkt'),
                        (& $mk 'Netzwerkadapter neu starten' 'adapter' $true 'Verbindung ist einige Sekunden unterbrochen, IP-Adresse wird erneuert.' $false ''),
                        (& $mk 'TCP/IP komplett zurücksetzen' 'tcpip' $false 'Letztes Mittel. Feste IP-Einstellungen gehen verloren (stehen vorher im Protokoll). Neustart nötig.' $false '' 'warn')
                    )
                    $page.Items=$items
                    if($left.Count){$page.Text=('Vorgewählt ist, was die Schnellprüfung auffällig findet. ACHTUNG: Reste von {0} (Filtertreiber, Programm nicht mehr installiert) – die entfernt das Kit nicht; dafür das Entfernungstool des Herstellers nutzen (steht danach in den Empfehlungen).' -f ($left -join ', '))}
                }
                Validate={param($ctx) if(-not @($ctx.parts).Count){return 'Bitte mindestens einen Teil wählen oder auf der ersten Seite "Nur prüfen" nehmen.'}; return $null}
            }
            $prot=New-TwProtectionPage
            $prot.Skip={param($ctx) $ctx.mode -ne 'fix' -or ($ctx.Protection -and $ctx.Protection.Enabled -and -not $ctx.SafeMode)}
            return @{Ctx=$ctx;Pages=@($mode,$partsPage,$prot);Build={param($ctx)
                if($ctx.mode -eq 'fix'){@{Option=('fix,'+(@($ctx.parts) -join ','));EnableProtection=($ctx.protect -eq 'enable')}}else{@{Option='check'}}
            }}
        }
        'optimize_volumes'{
            $intro.Text="Interne Laufwerke werden passend zum Typ optimiert:`r`n`r`n•  SSD = TRIM (Sekunden)`r`n•  Festplatte (HDD) = Defragmentierung (kann je nach Füllstand eine Stunde und länger dauern; der PC bleibt benutzbar, ist aber langsamer)`r`n`r`nExterne Laufwerke werden nicht angefasst. Außerdem wird geprüft, ob die automatische Optimierung von Windows aktiv ist."
            return @{Ctx=$ctx;Pages=@($intro);Build={param($ctx) @{}}}
        }
        {$_ -in @('repair_windows','repair_update')}{
            $ctx.SafeMode=Test-SafeMode; $ctx.Protection=if($ctx.SafeMode){$null}else{Get-SystemProtectionState}
            $intro.Text={param($ctx) $note=Get-TwProtectionNote $ctx; ('{0}{1}Die Reparatur kann längere Zeit dauern. Offene Arbeiten vorher speichern.{2}' -f $ctx.Description,"`r`n`r`n",$(if($note){"`r`n`r`n$note"}else{''}))}
            $ctx.Description=$Task.Description
            return @{Ctx=$ctx;Pages=@($intro,(New-TwProtectionPage));Build={param($ctx) @{EnableProtection=($ctx.protect -eq 'enable')}}}
        }
        'driver_install'{
            $ctx.SafeMode=Test-SafeMode; $ctx.Protection=if($ctx.SafeMode){$null}else{Get-SystemProtectionState}
            $pick=@{Nav='Treiber wählen';Title='Welche Treiber sollen installiert werden?';Kind='check';Key='drivers'
                Text='Angeboten werden die Treiber, die Windows Update bei "Treiber prüfen" gefunden hat. Grafiktreiber sind beim Hersteller (NVIDIA/AMD/Intel bzw. Gerätehersteller) meist aktueller – dann hier abwählen.'
                Init={param($ctx,$page)
                    if($ctx.SafeMode){$page.Error='Im abgesicherten Modus kann Windows Update keine Treiber installieren. Bitte Windows normal starten.'; return}
                    $jsonFile=$script:LastDriverUpdatesFile
                    if(-not $jsonFile -or -not (Test-Path -LiteralPath $jsonFile)){$page.Error="Bitte zuerst 'Treiber prüfen' ausführen – dabei wird Windows Update nach Treibern durchsucht."; return}
                    $list=@(); try{$parsed=ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($jsonFile,[Text.Encoding]::UTF8)); $list=@($parsed | ForEach-Object {$_} | Where-Object {$_.Id})}catch{}
                    if(-not $list.Count){$page.Error='Windows Update bietet für diesen PC laut der letzten Prüfung keine Treiber an.'; return}
                    $page.Items=@($list | ForEach-Object {@{Title=[string]$_.Title;Sub=('{0}{1}' -f $_.Class,$(if($_.Date){", Version vom $($_.Date)"}else{''}));Badge=('{0} MB' -f $_.SizeMB);Value=[string]$_.Id;Checked=$true}})
                }
            }
            return @{Ctx=$ctx;Pages=@($pick,(New-TwProtectionPage));Build={param($ctx) @{Option=(@($ctx.drivers) -join ',');EnableProtection=($ctx.protect -eq 'enable')}}}
        }
        'program_updates'{
            $ctx.SafeMode=Test-SafeMode; $ctx.Protection=if($ctx.SafeMode){$null}else{Get-SystemProtectionState}
            $pick=@{Nav='Programme wählen';Title='Welche Programme sollen aktualisiert werden?';Kind='check';Key='programs'
                Text='Installierte Programme, für die winget (Windows-Paketmanager) eine neuere Version kennt. Neue Hauptversionen sind abgewählt – sie können kostenpflichtig sein oder sich anders bedienen; mit dem Kunden klären. „Version unbekannt“: winget erkennt die installierte Version nicht; das Update installiert die aktuelle Version darüber (abgewählt, bei Bedarf anhaken). Programme, die winget nicht kennt, stehen danach im Protokoll. (Die Suche dauert bis zu einer Minute.)'
                Init={param($ctx,$page)
                    if($ctx.SafeMode){$page.Error='Im abgesicherten Modus funktioniert winget nicht zuverlässig. Bitte Windows normal starten.'; return}
                    $list=@(); try{$list=@(Get-WingetUpgrades)}catch{$page.Error=$_.Exception.Message; return}
                    if(-not $list.Count){$page.Error='Alle Programme, die winget kennt, sind aktuell.'; return}
                    $page.Items=@($list | ForEach-Object {
                        $major={param($v) if([string]$v -match '^\D*(\d+)'){[int]$Matches[1]}else{-1}}
                        $unknown=([string]$_.Version -match $script:WingetUnknownVersion)
                        $newMajor=(-not $unknown -and (& $major $_.Version) -ge 0 -and (& $major $_.Available) -gt (& $major $_.Version))
                        $badge=if($unknown){'Version unbekannt'}elseif($newMajor){'Neue Hauptversion'}else{'Update'}
                        @{Title=[string]$_.Name;Sub=('{0}  ·  {1} → {2}' -f $_.Id,$(if($unknown){'?'}else{$_.Version}),$_.Available);Badge=$badge;BadgeKind=$(if($badge -eq 'Update'){'green'}else{'orange'});Value=[string]$_.Id;Checked=($badge -eq 'Update')}
                    })
                }
            }
            return @{Ctx=$ctx;Pages=@($pick,(New-TwProtectionPage));Build={param($ctx) @{Option=(@($ctx.programs) -join ',');EnableProtection=($ctx.protect -eq 'enable')}}}
        }
        'remove_update'{
            $ctx.SafeMode=Test-SafeMode; $ctx.Protection=if($ctx.SafeMode){$null}else{Get-SystemProtectionState}
            $pick=@{Nav='Update wählen';Title='Welches kumulative Update soll entfernt werden?';Kind='choice';Key='package';Default=0
                Text='Vorausgewählt ist das zuletzt installierte. Das Installationsdatum mit dem Beginn des Problems vergleichen. (Das Auslesen kann bis zu einer Minute dauern.)'
                Init={param($ctx,$page)
                    $packages=@(Get-RollupPackages)
                    if(-not $packages.Count){$page.Error='Es wurden keine installierten kumulativen Updates gefunden.'; return}
                    $page.Items=@($packages | ForEach-Object {@{Title=('Build {0}' -f $_.Version);Sub=('installiert {0:dd.MM.yyyy HH:mm}  ·  {1}' -f $_.InstallTime,$_.PackageName);Short=('Build {0}' -f $_.Version);Value=$_}})
                }
            }
            $confirm=@{Nav='Bestätigen';Title='Entfernen bestätigen';Kind='text';Key='confirm';MustEqual='ENTFERNEN';Value='';NextText='Entfernen'
                Text={param($ctx) $p=$ctx.package; ("Build {0} (installiert {1:dd.MM.yyyy}) wird entfernt; danach ist ein Neustart nötig.`r`n`r`nZur Bestätigung exakt ENTFERNEN eingeben:" -f $p.Version,$p.InstallTime)}
            }
            return @{Ctx=$ctx;Pages=@($pick,(New-TwProtectionPage),$confirm);Build={param($ctx) @{Option=[string]$ctx.package.PackageName;EnableProtection=($ctx.protect -eq 'enable')}}}
        }
        'pause_updates'{
            $page=@{Nav='Dauer';Title='Wie lange soll Windows Update pausieren?';Kind='choice';Key='days';Default=1
                Text='Z. B. nach dem Entfernen eines fehlerhaften Updates, bis Microsoft eine korrigierte Fassung liefert. Höchstens 35 Tage.'
                Items=@(
                    @{Title='7 Tage';Sub=('bis {0:dd.MM.yyyy}' -f (Get-Date).AddDays(7));Value='7'},
                    @{Title='14 Tage';Sub=('bis {0:dd.MM.yyyy}' -f (Get-Date).AddDays(14));Value='14';Badge='Üblich';BadgeKind='green'},
                    @{Title='21 Tage';Sub=('bis {0:dd.MM.yyyy}' -f (Get-Date).AddDays(21));Value='21'},
                    @{Title='35 Tage (Maximum)';Sub=('bis {0:dd.MM.yyyy}' -f (Get-Date).AddDays(35));Value='35'},
                    @{Title='Pause aufheben';Sub='Eine bestehende Pause beenden – Windows Update sucht wieder normal.';Value='0'}
                )
            }
            return @{Ctx=$ctx;Pages=@($page);Build={param($ctx) @{Option=[string]$ctx.days}}}
        }
        'safemode_exit'{
            $page=@{Nav='Startprotokoll';Title='Abgesicherten Modus beenden';Kind='choice';Key='bootlog';Default=0
                Text="Ein dauerhaft eingestellter abgesicherter Modus wird aus der Startkonfiguration entfernt; beim nächsten Neustart startet Windows normal.`r`n`r`nStartprotokollierung (ntbtlog.txt) für die Fehlersuche:"
                Items=@(
                    @{Title='Startprotokollierung einschalten';Sub='Windows schreibt beim nächsten Start die geladenen Treiber nach C:\Windows\ntbtlog.txt.';Short='einschalten';Value='on'},
                    @{Title='Startprotokollierung ausschalten';Sub='Keine Startprotokollierung.';Short='ausschalten';Value='off'}
                )
            }
            return @{Ctx=$ctx;Pages=@($page);Build={param($ctx) @{Option=[string]$ctx.bootlog}}}
        }
        'cleanup'{
            $pick=@{Nav='Auswahl';Title='Was soll bereinigt werden?';Kind='check';Key='parts'
                Text='Per Klick an- bzw. abwählen. Die unteren, orange markierten Teile sind standardmäßig aus – nur bewusst wählen.'
                Init={param($ctx,$page)
                    $local=Join-Path $script:InteractiveUser.ProfilePath 'AppData\Local'
                    $userBytes=Get-TwFolderSize (Join-Path $local 'Temp'); foreach($cache in 'Microsoft\Windows\INetCache','D3DSCache','NVIDIA\DXCache','NVIDIA\GLCache','AMD\DxCache','AMD\DxcCache','AMD\GLCache','AMD\VkCache'){$userBytes+=Get-TwFolderSize (Join-Path $local $cache)}
                    $winBytes=Get-TwFolderSize (Join-Path $env:WINDIR 'Temp'); $werLimit=(Get-Date).AddDays(-30); $werBytes=[int64](@(Get-ChildItem -LiteralPath (Join-Path $env:ProgramData 'Microsoft\Windows\WER') -Recurse -File -Force -ErrorAction SilentlyContinue | Where-Object {$_.LastWriteTime -lt $werLimit}) | Measure-Object Length -Sum).Sum
                    $updBytes=(Get-TwFolderSize (Join-Path $env:WINDIR 'SoftwareDistribution\Download'))+(Get-TwFolderSize (Join-Path $env:WINDIR 'ServiceProfiles\NetworkService\AppData\Local\Microsoft\Windows\DeliveryOptimization\Cache'))
                    $windowsOld=Join-Path $env:SystemDrive 'Windows.old'; $oldBytes=if(Test-Path -LiteralPath $windowsOld){Get-TwFolderSize $windowsOld}else{0}
                    $dumpBytes=0; $fullDump=Join-Path $env:WINDIR 'MEMORY.DMP'; try{if(Test-Path -LiteralPath $fullDump){$dumpBytes+=(Get-Item -LiteralPath $fullDump -Force -ErrorAction Stop).Length}}catch{}; $dumpBytes+=Get-TwFolderSize (Join-Path $env:WINDIR 'Minidump'); $dumpBytes+=Get-TwFolderSize (Join-Path $env:WINDIR 'LiveKernelReports'); try{$dumpBytes+=Get-TwFolderSize (Join-Path $local 'CrashDumps')}catch{}
                    $hiberBytes=0; try{$hiberBytes=(Get-Item -LiteralPath (Join-Path $env:SystemDrive 'hiberfil.sys') -Force -ErrorAction Stop).Length}catch{}
                    $browserNames=@{chrome='Chrome';msedge='Edge';firefox='Firefox';brave='Brave';vivaldi='Vivaldi';opera='Opera'}; $openBrowsers=@(Get-Process -Name chrome,msedge,firefox,brave,vivaldi,opera -ErrorAction SilentlyContinue | Select-Object -ExpandProperty ProcessName -Unique | ForEach-Object {$browserNames[$_.ToLowerInvariant()]})
                    $items=@(
                        @{Title='Benutzer-Temp und Programm-Caches';Value='user';Checked=$true;Badge=(Format-KitSize $userBytes);Sub=('Konto {0}: Temp-Dateien älter als sieben Tage, Internet-Cache, Grafik-Shader-Caches und Miniaturansichten – Windows bzw. die Programme bauen sie bei Bedarf neu auf.' -f $script:InteractiveUser.Name)},
                        @{Title='Browser-Caches';Value='browser';Checked=$true;Sub=('Cache-Ordner von Chrome, Edge, Firefox, Brave, Vivaldi und Opera. Anmeldungen, Cookies, Passwörter und Lesezeichen bleiben erhalten.{0}' -f $(if($openBrowsers.Count){" Geöffnet: $($openBrowsers -join ', ') – bitte vorher schließen, sonst wird dieser Browser übersprungen."}else{''}));Badge=$(if($openBrowsers.Count){'Browser offen'}else{$null});BadgeKind='orange'},
                        @{Title='Windows-Temp und alte Fehlerberichte';Value='wintemp';Checked=$true;Badge=(Format-KitSize ($winBytes+$werBytes));Sub=('Windows-Temp älter als sieben Tage ({0}), Windows-Fehlerberichte älter als 30 Tage ({1}) sowie Reste abgebrochener Windows-Upgrades, sofern sie seit 30 Tagen unbenutzt sind, kein Neustart aussteht und keine Rückkehr zur alten Version möglich ist. Jüngere Fehlerberichte bleiben für die Fehlersuche erhalten.' -f (Format-KitSize $winBytes),(Format-KitSize $werBytes))},
                        @{Title='Update-Caches';Value='updatecache';Checked=$true;Badge=(Format-KitSize $updBytes);Sub='Update-Download-Cache und Cache der Übermittlungsoptimierung. Windows Update wird dafür kurz angehalten; benötigte Updates lädt Windows bei Bedarf neu.'},
                        @{Title='Komponentenspeicher';Value='components';Checked=$true;Sub='Ersetzte Update-Altstände entfernen (DISM StartComponentCleanup, kann einige Minuten dauern). Das zuletzt installierte Update bleibt deinstallierbar.'}
                    )
                    if($oldBytes -gt 0){$items+=@{Title='Windows.old';Value='windowsold';Checked=$false;Tone='warn';Badge=(Format-KitSize $oldBytes);BadgeKind='orange';Sub='Danach ist KEINE Rückkehr zur vorherigen Windows-Version mehr möglich. (Windows löscht den Ordner sonst nach etwa 10 Tagen selbst.)'}}
                    if($dumpBytes -gt 0){$items+=@{Title='Speicherabbilder (Diagnosedaten)';Value='dumps';Checked=$false;Tone='warn';Badge=(Format-KitSize $dumpBytes);BadgeKind='orange';Sub="Bluescreen-Speicherabbilder, Kernel-Berichte (z. B. Grafiktreiber-Hänger) und Programm-Absturzabbilder. Werden für die Fehlersuche gebraucht – bei einem aktuellen Problem NICHT löschen; vorher 'Startprobleme analysieren' bzw. 'Treiber prüfen' ausführen."}}
                    if($hiberBytes -gt 0){$items+=@{Title='Ruhezustand ausschalten (hiberfil.sys)';Value='hiberfil';Checked=$false;Tone='warn';Badge=(Format-KitSize $hiberBytes);BadgeKind='orange';Sub='Ruhezustand und Schnellstart fallen weg (Windows startet etwas langsamer, dafür immer frisch). Bei Notebooks, die oft zugeklappt werden, meist NICHT empfehlenswert.'}}
                    $page.Items=$items
                }
            }
            $summary=@{Nav='Zusammenfassung';Title='Bereinigung starten';Kind='info'
                Text={param($ctx) $titles=@($script:Tw.Pages[0].Items | Where-Object {$_.Checked} | ForEach-Object {'•  '+$_.Title}); ("Folgendes wird jetzt bereinigt:`r`n`r`n{0}`r`n`r`nAm Ende zeigt das Ergebnis, wie viel Speicher frei geworden ist." -f ($titles -join "`r`n"))}
            }
            return @{Ctx=$ctx;Pages=@($pick,$summary);Build={param($ctx) @{Option=(@($ctx.parts) -join ',')}}}
        }
        'backup_data'{
            $source=@{Nav='Kundenlaufwerk';Title='Von welchem Laufwerk sichern?';Kind='choice';Key='source';Default=0
                Text='Das Windows-Laufwerk des Kunden – auch eine Kundenplatte per USB-Adapter ist möglich. Gesichert werden die persönlichen (auch verschobenen) Ordner aller Benutzerprofile, im selben Format wie WinLiveStick.'
                Init={param($ctx,$page)
                    $volumes=@(Get-CimInstance Win32_LogicalDisk -ErrorAction Stop | Where-Object {$_.DriveType -in 2,3} | Sort-Object DeviceID)
                    if(-not $volumes.Count){$page.Error='Es wurden keine lokalen oder USB-Laufwerke gefunden.'; return}
                    $page.Items=@($volumes | ForEach-Object {
                        $root=[string]$_.DeviceID+'\'; $isSystem=([string]$_.DeviceID -ieq $env:SystemDrive)
                        $hasUsers=Test-Path -LiteralPath (Join-Path $root 'Users') -PathType Container
                        @{Title=$(if($_.VolumeName){'{0}  {1}' -f $root,$_.VolumeName}else{$root});Sub=('{0} gesamt, {1} frei{2}' -f (Format-KitSize ([int64]$_.Size)),(Format-KitSize ([int64]$_.FreeSpace)),$(if($hasUsers){'  ·  enthält Benutzerprofile (Users)'}else{''}));Short=$root;Value=$root
                          Badge=$(if($isSystem){'laufendes Windows'}elseif($hasUsers){'Windows'}else{$null});BadgeKind=$(if($isSystem){'grey'}else{'green'})}
                    })
                    $withUsers=@(for($i=0;$i -lt $page.Items.Count;$i++){if($page.Items[$i].Badge -eq 'Windows'){$i}})
                    if($withUsers.Count){$page.Default=$withUsers[0]}
                }
            }
            $target=@{Nav='Sicherungsziel';Title='Wohin soll gesichert werden?';Kind='choice';Key='target';Default=0
                Text='Ein anderes Laufwerk als das Kundenlaufwerk, z. B. der Stick oder eine externe Platte. Der Ordner wird bei Bedarf angelegt; darin entsteht <Name>_<Datum>.'
                Init={param($ctx,$page)
                    $sourceRoot=[IO.Path]::GetPathRoot([string]$ctx.source)
                    $items=@(); $stick=(Get-RegistryBackupRoot).TrimEnd('\')
                    foreach($drive in [IO.DriveInfo]::GetDrives()){
                        try{
                            if(-not $drive.IsReady -or $drive.DriveType -notin @([IO.DriveType]::Fixed,[IO.DriveType]::Removable)){continue}
                            $root=$drive.RootDirectory.FullName; if($root.TrimEnd('\') -ieq $sourceRoot.TrimEnd('\')){continue}
                            $label=if($drive.VolumeLabel){'  '+$drive.VolumeLabel}else{''}
                            $items+=@{Title=(Join-Path $root 'Datensicherung');Sub=('Laufwerk {0}{1}  ·  {2} frei' -f $root,$label,(Format-KitSize $drive.AvailableFreeSpace));Value=(Join-Path $root 'Datensicherung');Badge=$(if($root.TrimEnd('\') -ieq $stick -and $stick -ine $env:SystemDrive){'Stick'}else{$null});BadgeKind='green';Free=$drive.AvailableFreeSpace}
                        }catch{}
                    }
                    $items=@($items | Sort-Object @{Expression={if($_.Badge){0}else{1}}},@{Expression={$_.Free};Descending=$true})
                    $items+=@{Title='Anderen Ordner wählen …';Sub='Ordner im Explorer-Dialog auswählen';Short='anderer Ordner';Value=$script:FolderBox.Text;Browse='Zielordner für die Sicherung auswählen (anderes Laufwerk als die Kundenplatte)'}
                    $page.Items=$items
                }
                Validate={param($ctx)
                    $folder=[string]$ctx.target
                    if(-not $folder){return 'Bitte ein Ziel wählen.'}
                    if([IO.Path]::GetPathRoot([IO.Path]::GetFullPath($folder)).TrimEnd('\') -ieq [IO.Path]::GetPathRoot([string]$ctx.source).TrimEnd('\')){return 'Kundenlaufwerk und Sicherungsziel müssen unterschiedliche Laufwerke sein.'}
                    try{New-Item -ItemType Directory -Path $folder -Force -ErrorAction Stop | Out-Null}catch{return ('Der Ordner kann nicht angelegt werden: {0}' -f $_.Exception.Message)}
                    return $null
                }
            }
            $name=@{Nav='Name';Title='Sicherung benennen';Kind='text';Key='name';Value=$(if($script:Visit){ConvertTo-KitFolderName $script:Visit.Customer}else{''})
                Text='Kundenname oder Auftragsnummer für den Sicherungsordner:'
                Hint='Nicht erlaubt sind nur \ / : * ? " < > | (in Ordnernamen verboten). Datum und Uhrzeit werden automatisch angehängt.'
                Validate={param($ctx) $value=([string]$ctx.name).Trim().TrimEnd('.'); if(-not $value -or $value -match '[\\/:*?"<>|\x00-\x1f]' -or $value -match '^[._ ]+$'){return 'Bitte einen Namen ohne \ / : * ? " < > | eingeben.'}; $ctx.name=$value; return $null}
            }
            $profiles=@{Nav='Browser & Mail';Title='Browser- und Mailprofile mitsichern?';Kind='choice';Key='profiles';Default=0
                Text='Lesezeichen, Verlauf, Erweiterungen, Thunderbird- und Outlook-Daten der Kundenprofile.'
                Items=@(@{Title='Ja, mitsichern';Sub='Empfohlen bei Neuinstallation oder neuem PC.';Short='ja';Value=$true},@{Title='Nein, nur persönliche Ordner';Sub='Desktop, Dokumente, Bilder, Musik, Videos, Downloads und eigene Ordner.';Short='nein';Value=$false})
            }
            $drivers=@{Nav='Treiber';Title='Treiber mitsichern?';Kind='choice';Key='drivers';Default=0
                Text='Treiber von Drittherstellern (Grafik, Chipsatz, WLAN, Drucker …) in den Unterordner _Treiber der Sicherung – hilfreich bei einer Neuinstallation auf DEMSELBEN Gerät, besonders wenn der Hersteller ältere Treiber nicht mehr anbietet.'
                Items=@(@{Title='Ja, Treiber mitsichern';Sub='Meist 0,5–3 GB, dauert 1–3 Minuten.';Short='ja';Value=$true},@{Title='Nein';Sub='Bei Umzug auf einen neuen PC nicht nötig.';Short='nein';Value=$false})
            }
            $summary=@{Nav='Zusammenfassung';Title='Sicherung starten';Kind='info'
                Text={param($ctx)
                    $running=if([IO.Path]::GetPathRoot([string]$ctx.source).TrimEnd('\') -ieq $env:SystemDrive){"`r`n`r`nDas ist das laufende Windows: Browser, Outlook, Thunderbird und andere Programme vorher schließen, sonst werden geöffnete Dateien übersprungen."}else{''}
                    ("Kundenlaufwerk:`t{0}`r`nSicherungsziel:`t{1}\{2}_<Datum>`r`nBrowser/Mail:`t{3}`r`nTreiber:`t{5}`r`n`r`nEs werden die persönlichen Ordner aller gefundenen Windows-Benutzerprofile getrennt gesichert.{4}" -f $ctx.source,([string]$ctx.target).TrimEnd('\'),$ctx.name,$(if($ctx.profiles){'ja'}else{'nein'}),$running,$(if($ctx.drivers){'ja'}else{'nein'}))
                }
            }
            return @{Ctx=$ctx;Pages=@($source,$target,$name,$profiles,$drivers,$summary);Build={param($ctx)
                $script:FolderBox.Text=[string]$ctx.target
                if(-not $script:Visit){$script:ReportCustomer=[string]$ctx.name}
                @{Folder=[string]$ctx.target;Source=[string]$ctx.source;Customer=[string]$ctx.name;IncludeProfiles=[bool]$ctx.profiles;IncludeDrivers=[bool]$ctx.drivers}
            }}
        }
        'restore_data'{
            $backup=@{Nav='Sicherung';Title='Welche Sicherung soll zurückgespielt werden?';Kind='choice';Key='backup';Default=0
                Text='Gefunden in <Laufwerk>\Datensicherung (neueste zuerst). Sicherungen von System-Service-Kit und WinLiveStick werden erkannt.'
                Init={param($ctx,$page)
                    $found=@()
                    foreach($drive in [IO.DriveInfo]::GetDrives()){
                        try{
                            if(-not $drive.IsReady -or $drive.DriveType -notin @([IO.DriveType]::Fixed,[IO.DriveType]::Removable)){continue}
                            $base=Join-Path $drive.RootDirectory.FullName 'Datensicherung'
                            if(-not (Test-Path -LiteralPath $base -PathType Container)){continue}
                            foreach($dir in @(Get-ChildItem -LiteralPath $base -Directory -Force -ErrorAction SilentlyContinue)){
                                if($dir.Name -eq 'WLAN-Profile'){continue}
                                $profileCount=@(Get-BackupProfileFolders -BackupRoot $dir.FullName).Count
                                if($profileCount){$found+=[pscustomobject]@{Dir=$dir;Profiles=$profileCount}}
                            }
                        }catch{}
                    }
                    $items=@($found | Sort-Object {$_.Dir.LastWriteTime} -Descending | Select-Object -First 30 | ForEach-Object {@{Title=$_.Dir.Name;Sub=('{0}  ·  {1:dd.MM.yyyy HH:mm}  ·  {2} Profilordner' -f $_.Dir.FullName,$_.Dir.LastWriteTime,$_.Profiles);Short=$_.Dir.Name;Value=$_.Dir.FullName}})
                    $items+=@{Title='Anderen Ordner wählen …';Sub='Ordner Datensicherung\<Kunde>_<Datum> oder einen Profilordner darin';Short='anderer Ordner';Value=$script:FolderBox.Text;Browse='Sicherungsordner auswählen'}
                    $page.Items=$items
                    if($items.Count -eq 1){$page.Default=-1}
                }
                Validate={param($ctx) if(-not @(Get-BackupProfileFolders -BackupRoot ([string]$ctx.backup)).Count){return ("Im gewählten Ordner wurde keine Benutzerdatensicherung gefunden: {0}. Bitte den Ordner Datensicherung\<Kunde>_<Datum> oder einen Profilordner darin wählen." -f $ctx.backup)}; return $null}
            }
            $profile=@{Nav='Profil';Title='Welches Kundenprofil soll zurückgespielt werden?';Kind='choice';Key='profile';Default=0
                Text={param($ctx) ('Ziel ist das angemeldete Konto {0} ({1}). Vorgeschlagen ist das größte Profil.' -f $script:InteractiveUser.Name,$script:InteractiveUser.ProfilePath)}
                Init={param($ctx,$page)
                    $root=[string]$ctx.backup; $profiles=@(Get-BackupProfileFolders -BackupRoot $root); $rootFull=(Get-Item -LiteralPath $root -Force).FullName.TrimEnd('\')
                    $rows=@()
                    foreach($folder in $profiles){
                        $bytes=[long]0; $count=0
                        $sub=@(Get-ChildItem -LiteralPath $folder.FullName -Directory -Force -ErrorAction SilentlyContinue)
                        if($folder.FullName.TrimEnd('\') -ieq $rootFull){$sub=@($sub | Where-Object {-not (Test-IsProfileBackupFolder $_.FullName) -and $_.Name -ne 'Benutzer'})}
                        foreach($dir in $sub){try{foreach($file in [IO.Directory]::EnumerateFiles($dir.FullName,'*',[IO.SearchOption]::AllDirectories)){$count++;try{$bytes+=([IO.FileInfo]::new($file)).Length}catch{}}}catch{}}
                        $isRoot=($folder.FullName.TrimEnd('\') -ieq $rootFull)
                        $rows+=@{Title=$(if($isRoot){'(lose Ordner im Hauptordner der Sicherung)'}else{$folder.Name});Sub=('{0:N0} Dateien  ·  {1}' -f $count,$folder.FullName);Badge=(Format-KitSize $bytes);Short=$(if($isRoot){'Hauptordner'}else{$folder.Name});Value=$folder.FullName;Bytes=$bytes}
                    }
                    $page.Items=@($rows | Sort-Object @{Expression={$_.Bytes};Descending=$true})
                }
            }
            $profiles=@{Nav='Browser & Mail';Title='Browser- und Mailprofile zurückspielen?';Kind='choice';Key='profiles';Default=0
                Text='Lesezeichen, Verlauf und Erweiterungen werden übernommen. In Chrome, Edge, Brave, Vivaldi und Opera gespeicherte Passwörter sind an das alte Windows gebunden und nach einer Neuinstallation meist nicht lesbar – vorher per Browser-Sync oder Export sichern.'
                Items=@(@{Title='Ja, zurückspielen';Sub='Browser und Mailprogramme vorher schließen.';Short='ja';Value=$true},@{Title='Nein';Sub='Nur persönliche Ordner zurückspielen.';Short='nein';Value=$false})
            }
            $cloud=@{Nav='Cloud-Daten';Title='Cloud-Daten zurückspielen?';Kind='choice';Key='cloud';Default=1
                Text='Lokal gesicherte Dateien aus OneDrive, Dropbox u. a. Nur sinnvoll, wenn der Cloud-Dienst auf diesem PC schon angemeldet ist – die Dateien werden dann hochgeladen; neuere Dateien in der Cloud werden nicht überschrieben.'
                Items=@(@{Title='Ja, in den vorhandenen Cloud-Ordner';Sub='Nur wenn der Dienst hier schon angemeldet ist.';Short='ja';Value=$true},@{Title='Nein';Sub='Der Kunde meldet sich beim Dienst an; die Dateien kommen dann aus der Cloud.';Short='nein';Value=$false})
            }
            $summary=@{Nav='Zusammenfassung';Title='Wiederherstellung starten';Kind='info'
                Text={param($ctx) ("Sicherung:`t{0}`r`nZielkonto:`t{1} ({2})`r`nBrowser/Mail:`t{3}`r`nCloud-Daten:`t{4}`r`n`r`nGleichnamige Dateien können überschrieben werden. Zusätzliche Dateien im Ziel werden nicht gelöscht. Browser und Mailprogramme schließen." -f $ctx.profile,$script:InteractiveUser.Name,$script:InteractiveUser.ProfilePath,$(if($ctx.profiles){'ja'}else{'nein'}),$(if($ctx.cloud){'ja'}else{'nein'}))}
            }
            return @{Ctx=$ctx;Pages=@($backup,$profile,$profiles,$cloud,$summary);Build={param($ctx)
                $script:FolderBox.Text=[string]$ctx.profile
                @{Folder=[string]$ctx.profile;IncludeProfiles=[bool]$ctx.profiles;IncludeOneDrive=[bool]$ctx.cloud}
            }}
        }
        'wlan_profiles'{
            $ctx.Base=Get-WlanBackupBase
            $mode=@{Nav='Aktion';Title='WLAN-Profile sichern oder zurückspielen?';Kind='choice';Key='mode';Default=0
                Text={param($ctx) if($script:Visit){("Sicherungen liegen im Kundenordner ({0}):`r`n{1}" -f $script:Visit.Customer,$ctx.Base)}else{("Kein Kunde festgelegt – Ablage: {0}" -f $ctx.Base)}}
                Items=@(
                    @{Title='Sichern';Sub='Alle gespeicherten WLAN-Netze dieses PCs (mit Kennwort) in einen neuen Ordner <Computername>_<Datum>.';Short='sichern';Value='backup'},
                    @{Title='Zurückspielen';Sub='Eine Sicherung für alle Benutzer importieren (vorher den WLAN-Treiber installieren).';Short='zurückspielen';Value='restore'}
                )
            }
            $backupInfo=@{Nav='Sichern';Title='WLAN-Profile sichern';Kind='info';NextText='Sichern'
                Skip={param($ctx) $ctx.mode -ne 'backup'}
                Text={param($ctx) ("Alle WLAN-Profile dieses PCs werden gesichert nach:`r`n{0}\{1}_<Datum>`r`n`r`nDie Dateien enthalten die WLAN-Kennwörter im Klartext. Nach dem Zurückspielen beim Kunden bitte löschen (das Zurückspielen bietet es an)." -f $ctx.Base,$env:COMPUTERNAME)}
                Validate={param($ctx) try{New-Item -ItemType Directory -Path $ctx.Base -Force -ErrorAction Stop | Out-Null; return $null}catch{return ('Der Ordner kann nicht angelegt werden (Stick schreibgeschützt?): {0} – {1}' -f $ctx.Base,$_.Exception.Message)}}
            }
            $pick=@{Nav='Sicherung wählen';Title='Welche WLAN-Sicherung soll zurückgespielt werden?';Kind='choice';Key='folder';Default=0
                Skip={param($ctx) $ctx.mode -ne 'restore'}
                Text='Neueste zuerst. Vorgeschlagen ist die neueste Sicherung aus dem Kundenordner, sonst die dieses PCs.'
                Init={param($ctx,$page)
                    $found=@()
                    foreach($source in @(Get-WlanRestoreSources)){
                        foreach($dir in @(Get-ChildItem -LiteralPath $source.Path -Directory -ErrorAction SilentlyContinue)){
                            $count=@(Get-ChildItem -LiteralPath $dir.FullName -Filter '*.xml' -File -ErrorAction SilentlyContinue).Count
                            if($count){$found+=[pscustomobject]@{Dir=$dir;Count=$count;Source=$source}}
                        }
                        $loose=@(Get-ChildItem -LiteralPath $source.Path -Filter '*.xml' -File -ErrorAction SilentlyContinue)
                        if($loose.Count){$found+=[pscustomobject]@{Dir=(Get-Item -LiteralPath $source.Path);Count=$loose.Count;Source=$source;Loose=$true}}
                    }
                    $items=@(); $suggestCustomer=-1; $suggestPc=-1
                    foreach($entry in @($found | Sort-Object {$_.Dir.LastWriteTime} -Descending)){
                        $thisPc=($entry.Dir.Name -like ($env:COMPUTERNAME+'_*'))
                        if($entry.Source.Customer -and $suggestCustomer -lt 0){$suggestCustomer=$items.Count}
                        if($thisPc -and $suggestPc -lt 0){$suggestPc=$items.Count}
                        $where=if($entry.Source.Customer){'Kundenordner, {0}' -f $entry.Source.Visit}else{'alte Ablage {0}' -f $entry.Source.Path}
                        $title=if($entry.Loose){'XML-Dateien direkt in der Ablage'}else{$entry.Dir.Name}
                        $items+=@{Title=$title;Sub=('{0} Profil(e)  ·  {1:dd.MM.yyyy HH:mm}  ·  {2}' -f $entry.Count,$entry.Dir.LastWriteTime,$where);Short=$title;Value=$entry.Dir.FullName;Badge=$(if($entry.Source.Customer){'Kunde'}elseif($thisPc){'dieser PC'}else{$null});BadgeKind='green'}
                    }
                    $items+=@{Title='Anderen Ordner wählen …';Sub='Ordner mit den XML-Dateien auswählen';Short='anderer Ordner';Value=$ctx.Base;Browse='Ordner mit den WLAN-Profilen (*.xml) auswählen'}
                    $page.Items=$items
                    $page.Default=if($items.Count -eq 1){-1}elseif($suggestCustomer -ge 0){$suggestCustomer}elseif($suggestPc -ge 0){$suggestPc}else{0}
                }
                Validate={param($ctx) if(-not @(Get-ChildItem -LiteralPath ([string]$ctx.folder) -Filter '*.xml' -File -ErrorAction SilentlyContinue).Count){return ('Im Ordner liegen keine WLAN-Profile (*.xml): {0}' -f $ctx.folder)}; return $null}
            }
            $after=@{Nav='Danach';Title='Sicherung nach dem Import löschen?';Kind='choice';Key='after';Default=0;NextText='Zurückspielen'
                Skip={param($ctx) $ctx.mode -ne 'restore'}
                Text={param($ctx) ("Sicherung: {0}`r`n`r`nDie WLAN-Profile werden für alle Benutzer importiert. Die Sicherung enthält die Kennwörter im Klartext." -f $ctx.folder)}
                Items=@(
                    @{Title='Sicherung behalten';Sub='z. B. wenn der WLAN-Treiber noch fehlt oder später ein weiterer PC folgt.';Short='behalten';Value='restore'},
                    @{Title='Sicherung danach löschen';Sub='Nur wenn alle Profile fehlerfrei importiert wurden.';Short='löschen';Value='restore,delete';Badge='Kennwörter';BadgeKind='orange'}
                )
            }
            return @{Ctx=$ctx;Pages=@($mode,$backupInfo,$pick,$after);Build={param($ctx)
                if($ctx.mode -eq 'backup'){@{Folder=[string]$ctx.Base;Option='backup'}}else{@{Folder=[string]$ctx.folder;Option=[string]$ctx.after}}
            }}
        }
        'bitlocker_disable'{
            $page=@{Nav='Bestätigen';Title='BitLocker vollständig entschlüsseln';Kind='text';Key='confirm';MustEqual='DEAKTIVIEREN';Value='';NextText='Entschlüsseln'
                Text=('Das startet die vollständige Entschlüsselung von {0}. Der Wiederherstellungsschlüssel wird vorher ins Protokoll geschrieben.{1}Zur Bestätigung exakt DEAKTIVIEREN eingeben:' -f $env:SystemDrive,"`r`n`r`n")}
            return @{Ctx=$ctx;Pages=@($page);Build={param($ctx) @{}}}
        }
        'system_protection'{
            $ctx.SafeMode=Test-SafeMode; $ctx.Protection=if($ctx.SafeMode){$null}else{Get-SystemProtectionState}
            $enable=@{Nav='Computerschutz';Title='Computerschutz aktivieren?';Kind='choice';Key='enable';Default=0
                Skip={param($ctx) -not $ctx.SafeMode -and $ctx.Protection -and $ctx.Protection.Enabled}
                Init={param($ctx,$page)
                    if($ctx.SafeMode){$page.Error='Im abgesicherten Modus kann Windows keine Wiederherstellungspunkte anlegen. Bitte Windows normal starten.'; return}
                    if($ctx.Protection.BlockedByPolicy){$page.Error=('Der Computerschutz für {0} ist per Gruppenrichtlinie gesperrt und kann hier nicht eingeschaltet werden.' -f $ctx.Protection.Drive); return}
                    $page.Text=('Der Computerschutz (Systemwiederherstellung) ist für {0} NICHT aktiviert – Windows legt keine Wiederherstellungspunkte an.' -f $ctx.Protection.Drive)
                }
                Items=@(@{Title='Jetzt aktivieren';Sub='Der Speicher für Wiederherstellungspunkte wird auf maximal 2 % des Laufwerks begrenzt.';Short='aktivieren';Value='enable';Badge='Empfohlen';BadgeKind='green'},@{Title='Nicht aktivieren';Sub='Es bleibt bei der Prüfung.';Short='nein';Value='none'})
            }
            $point=@{Nav='Punkt anlegen';Title='Wiederherstellungspunkt anlegen?';Kind='choice';Key='point';Default=0
                Skip={param($ctx) $ctx.SafeMode -or -not ($ctx.Protection.Enabled -or $ctx.enable -eq 'enable')}
                Text={param($ctx) if($ctx.Protection.Enabled){'Der Computerschutz für {0} ist aktiv.' -f $ctx.Protection.Drive}else{'Der Computerschutz wird aktiviert (max. 2 %).'}}
                Items=@(@{Title='Punkt RECOVERY anlegen';Sub='Ausgangszustand vor weiteren Arbeiten.';Short='anlegen';Value='point'},@{Title='Keinen Punkt anlegen';Sub='';Short='nein';Value='none'})
            }
            return @{Ctx=$ctx;Pages=@($enable,$point);Build={param($ctx)
                $steps=@(); if($ctx.enable -eq 'enable'){$steps+='enable'}; if($ctx.point -eq 'point' -and -not $ctx.SafeMode -and ($ctx.Protection.Enabled -or $ctx.enable -eq 'enable')){$steps+='point'}
                @{Option=($steps -join ',')}
            }}
        }
        'account_settings'{
            $intro.Text="Windows Einstellungen > Konten > Ihre Infos wird geöffnet.`r`n`r`nDort auf 'Stattdessen mit einem lokalen Konto anmelden' klicken, die Identität bestätigen und Benutzername sowie Passwort festlegen. Windows meldet danach ab; anschließend mit dem neuen lokalen Konto wieder anmelden."
            return @{Ctx=$ctx;Pages=@($intro);Launch={param($ctx)
                Start-Process -FilePath 'ms-settings:yourinfo' -ErrorAction Stop
                [void](Register-SessionTask -Task $ctx.Label -Status 'Einstellungsseite geöffnet; Kontowechsel muss in Windows abgeschlossen werden.' -LogPath '' -ExitCode $null)
                if($script:UpdateSessionInfo){& $script:UpdateSessionInfo}
                'Die Einstellungsseite wurde geöffnet. Den Kontowechsel dort abschließen.'
            }}
        }
        'system_restore_ui'{
            $intro.Init={param($ctx,$page)
                $points=@(); try{$points=@(Get-ComputerRestorePoint -ErrorAction Stop)}catch{}
                if(-not $points.Count){$page.Error="Es sind keine Wiederherstellungspunkte vorhanden (bzw. sie sind nicht lesbar). Über 'Computerschutz / Wiederherstellungspunkt' den Computerschutz einschalten und einen Punkt anlegen."; return}
                $newest=([Management.ManagementDateTimeConverter]::ToDateTime(($points | Sort-Object SequenceNumber | Select-Object -Last 1).CreationTime)).ToString('dd.MM.yyyy HH:mm')
                $page.Text=("Die Windows-Systemwiederherstellung wird geöffnet ({0} Wiederherstellungspunkt(e), neuester {1}).`r`n`r`nDort einen Punkt VOR Beginn des Problems wählen. Windows startet danach neu – offene Arbeiten vorher speichern. Eigene Dateien bleiben erhalten; danach installierte Programme und Treiber werden entfernt." -f $points.Count,$newest)
            }
            return @{Ctx=$ctx;Pages=@($intro);Launch={param($ctx)
                Start-Process -FilePath (Get-WindowsToolPath 'rstrui.exe') -ErrorAction Stop
                [void](Register-SessionTask -Task $ctx.Label -Status 'Systemwiederherstellung geöffnet; Ergebnis nach dem Neustart prüfen.' -LogPath '' -ExitCode $null)
                if($script:UpdateSessionInfo){& $script:UpdateSessionInfo}
                'Die Windows-Systemwiederherstellung wurde geöffnet. Das Ergebnis nach dem Neustart prüfen.'
            }}
        }
        default{
            return @{Ctx=$ctx;Pages=@($intro);Build={param($ctx) @{}}}
        }
    }
}

# ---------------------------------------------------------------------------
# Fenster "Empfohlene Schritte" : Empfehlungen aller Analysen dieser Sitzung als Checkliste.
# Automatisch abgehakt, sobald die zugeordnete Kit-Aufgabe NACH der Empfehlung erfolgreich lief; Haken auch von Hand.
# ---------------------------------------------------------------------------
$script:StepManual = @{}
$script:StepsForm = $null

function Get-SessionStepList {
    $steps = New-Object System.Collections.ArrayList; $seen = @{}
    if (-not $script:SessionTasks) { return @() }
    foreach ($record in $script:SessionTasks.ToArray()) {   # nicht @(List) – PS 5.1: "Die Argumenttypen stimmen nicht überein"
        if (-not $record.LogPath) { continue }
        $file = [IO.Path]::ChangeExtension($record.LogPath, '.empfehlungen.json')
        if (-not (Test-Path -LiteralPath $file)) { continue }
        try { $data = [IO.File]::ReadAllText($file, [Text.Encoding]::UTF8) | ConvertFrom-Json } catch { continue }
        $since = if ($record.FinishedAt) { $record.FinishedAt } else { $record.StartedAt }
        foreach ($r in @($data.Recs)) {
            $text = [string]$r.Text
            if (-not $text -or $text -match '^Keine (Fehler|Auffälligkeiten)' -or $seen.ContainsKey($text)) { continue }
            $seen[$text] = $true
            $ids = @(Get-RecommendationTaskIds $text | Where-Object { $script:TaskShortLabels.ContainsKey($_) })
            $auto = $false; $doneBy = ''
            foreach ($id in $ids) {
                $label = [string](($script:TaskCatalog | Where-Object { $_.Id -eq $id } | Select-Object -First 1).Label)
                $hit = @($script:SessionTasks | Where-Object { $_.Task -eq $label -and $_.FinishedAt -and $_.FinishedAt -gt $since -and [string]$_.Status -like 'Abgeschlossen*' } | Select-Object -Last 1)
                if ($hit.Count) { $auto = $true; $doneBy = ('{0} ({1:HH:mm})' -f $label, $hit[0].FinishedAt) }
            }
            $done = $auto; if ($script:StepManual.ContainsKey($text)) { $done = [bool]$script:StepManual[$text] }
            [void]$steps.Add([pscustomobject]@{ Text = $text; Priority = [int]$r.Priority; TaskIds = $ids; Done = $done; Auto = $auto; DoneBy = $doneBy; Source = [string]$record.Task })
        }
    }
    return @($steps | Sort-Object @{ Expression = { [int]$_.Done } }, Priority)
}

function Update-StepsButton {
    if (-not $script:StepsButton) { return }
    $list = @(Get-SessionStepList); $open = @($list | Where-Object { -not $_.Done }).Count
    $text = if (-not $list.Count) { 'Empfohlene Schritte' } elseif ($open) { 'Empfohlene Schritte ({0} offen)' -f $open } else { 'Empfohlene Schritte (alle erledigt)' }
    if ($script:PillButtonState.ContainsKey($script:StepsButton.Name)) { $script:PillButtonState[$script:StepsButton.Name].Text = $text }
    $script:StepsButton.Invalidate()
}

function Show-NextStepsWindow {
    param([Windows.Forms.Form]$Owner)
    if ($script:StepsForm -and -not $script:StepsForm.IsDisposed) { $script:StepsForm.Activate(); & $script:StepsRefresh; return }
    $scale = 1.0; try { $g = [Drawing.Graphics]::FromHwnd([IntPtr]::Zero); $scale = $g.DpiX / 96.0; $g.Dispose() } catch {}
    $px = { param($v) [int][Math]::Round($v * $scale) }
    $form = [Windows.Forms.Form]::new(); $script:StepsForm = $form
    $form.Text = 'Empfohlene Schritte'; $form.StartPosition = 'CenterParent'; $form.FormBorderStyle = 'Sizable'; $form.MinimizeBox = $false; $form.ShowInTaskbar = $false
    $form.AutoScaleMode = [Windows.Forms.AutoScaleMode]::None; $form.ClientSize = [Drawing.Size]::new((& $px 860), (& $px 520)); $form.MinimumSize = [Drawing.Size]::new((& $px 600), (& $px 360))
    $form.BackColor = [Drawing.Color]::FromArgb(230, 238, 247); $form.Font = [Drawing.Font]::new('Segoe UI', 9.5)
    try { $iconPath = Join-Path $PSScriptRoot 'GUI-Assets\system-service-kit.exe.ico'; if (Test-Path -LiteralPath $iconPath) { $form.Icon = [Drawing.Icon]::new($iconPath) } } catch {}
    $head = [Windows.Forms.Label]::new(); $head.Dock = 'Top'; $head.Height = (& $px 64); $head.Padding = [Windows.Forms.Padding]::new((& $px 14), (& $px 8), (& $px 14), 0)
    $head.BackColor = [Drawing.Color]::FromArgb(31, 116, 218); $head.ForeColor = [Drawing.Color]::White; $head.Font = [Drawing.Font]::new('Segoe UI Semibold', 10)
    $head.Text = "Empfehlungen aller Analysen dieser Sitzung.`r`nErledigt = Haken: automatisch, sobald die passende Aufgabe erfolgreich lief, oder von Hand. Doppelklick startet die Aufgabe."
    $list = [Windows.Forms.ListView]::new(); $list.Dock = 'Fill'; $list.View = 'Details'; $list.CheckBoxes = $true; $list.FullRowSelect = $true; $list.HideSelection = $false; $list.BorderStyle = 'None'
    $list.Font = [Drawing.Font]::new('Segoe UI', 10); $list.ShowItemToolTips = $true
    [void]$list.Columns.Add('Schritt', (& $px 520)); [void]$list.Columns.Add('Kit-Aufgabe', (& $px 170)); [void]$list.Columns.Add('Status', (& $px 140))
    $bottom = [Windows.Forms.Panel]::new(); $bottom.Dock = 'Bottom'; $bottom.Height = (& $px 52); $bottom.BackColor = [Drawing.Color]::FromArgb(244, 248, 252)
    $startButton = [Windows.Forms.Button]::new(); $startButton.Text = 'Aufgabe starten'; $startButton.Size = [Drawing.Size]::new((& $px 150), (& $px 32)); $startButton.Location = [Drawing.Point]::new((& $px 12), (& $px 10)); $startButton.Enabled = $false
    $closeButton = [Windows.Forms.Button]::new(); $closeButton.Text = 'Schließen'; $closeButton.Size = [Drawing.Size]::new((& $px 110), (& $px 32)); $closeButton.Anchor = 'Top,Right'; $closeButton.Location = [Drawing.Point]::new($bottom.Width - (& $px 122), (& $px 10))
    $countLabel = [Windows.Forms.Label]::new(); $countLabel.AutoSize = $false; $countLabel.Size = [Drawing.Size]::new((& $px 360), (& $px 32)); $countLabel.Location = [Drawing.Point]::new((& $px 176), (& $px 10)); $countLabel.TextAlign = 'MiddleLeft'; $countLabel.ForeColor = [Drawing.Color]::FromArgb(91, 112, 137)
    $bottom.Controls.AddRange(@($startButton, $countLabel, $closeButton)); $closeButton.Location = [Drawing.Point]::new($form.ClientSize.Width - (& $px 122), (& $px 10))
    $form.Controls.Add($list); $form.Controls.Add($bottom); $form.Controls.Add($head)
    $form.CancelButton = $closeButton; $closeButton.Add_Click({ $script:StepsForm.Close() })
    $script:StepsState = @{ Filling = $false; Signature = '' }
    $script:StepsRefresh = {
        $form = $script:StepsForm; if (-not $form -or $form.IsDisposed) { return }
        $lv = $form.Controls | Where-Object { $_ -is [Windows.Forms.ListView] } | Select-Object -First 1
        $steps = @(Get-SessionStepList)
        $script:StepsState.Filling = $true; $lv.BeginUpdate(); $lv.Items.Clear()
        foreach ($s in $steps) {
            $taskText = @($s.TaskIds | ForEach-Object { $script:TaskShortLabels[$_] }) -join ', '
            $status = if ($s.Done -and $s.Auto -and -not $script:StepManual.ContainsKey($s.Text)) { 'erledigt (Aufgabe lief)' } elseif ($s.Done) { 'erledigt (von Hand)' } elseif ($s.Priority -le 2) { 'offen – wichtig' } else { 'offen' }
            $item = [Windows.Forms.ListViewItem]::new($s.Text); [void]$item.SubItems.Add($(if ($taskText) { $taskText } else { 'von Hand' })); [void]$item.SubItems.Add($status)
            $item.Checked = [bool]$s.Done; $item.Tag = $s; $item.UseItemStyleForSubItems = $true
            $item.ToolTipText = ('{0}{1}Aus: {2}{3}' -f $s.Text, "`r`n", $s.Source, $(if ($s.DoneBy) { "`r`nErledigt durch: $($s.DoneBy)" } else { '' }))
            if ($s.Done) { $item.ForeColor = [Drawing.Color]::FromArgb(26, 143, 76); $item.Font = [Drawing.Font]::new('Segoe UI', 10, [Drawing.FontStyle]::Strikeout) }
            elseif ($s.Priority -le 2) { $item.ForeColor = [Drawing.Color]::FromArgb(200, 55, 45) }
            else { $item.ForeColor = [Drawing.Color]::FromArgb(18, 50, 79) }
            [void]$lv.Items.Add($item)
        }
        if (-not $steps.Count) { $empty = [Windows.Forms.ListViewItem]::new('Noch keine Empfehlungen – zuerst eine Analyse ausführen (z. B. Windows-Systemdiagnose oder Routine-Wartung).'); $empty.ForeColor = [Drawing.Color]::Gray; [void]$lv.Items.Add($empty) }
        $lv.EndUpdate(); $script:StepsState.Filling = $false
        $open = @($steps | Where-Object { -not $_.Done }).Count
        $lbl = $form.Controls | Where-Object { $_ -is [Windows.Forms.Panel] } | ForEach-Object { $_.Controls } | Where-Object { $_ -is [Windows.Forms.Label] } | Select-Object -First 1
        if ($lbl) { $lbl.Text = if ($steps.Count) { '{0} von {1} erledigt' -f ($steps.Count - $open), $steps.Count } else { '' } }
        Update-StepsButton
    }
    $list.Add_ItemChecked({ param($sender, $e)
        if ($script:StepsState.Filling -or -not $e.Item.Tag) { return }
        $s = $e.Item.Tag
        if ([bool]$e.Item.Checked -eq [bool]$s.Auto) { $script:StepManual.Remove($s.Text) } else { $script:StepManual[$s.Text] = [bool]$e.Item.Checked }
        $script:StepsForm.BeginInvoke([Action]{ & $script:StepsRefresh }) | Out-Null
    })
    $runStep = {
        $lv = $script:StepsForm.Controls | Where-Object { $_ -is [Windows.Forms.ListView] } | Select-Object -First 1
        if (-not $lv.SelectedItems.Count -or -not $lv.SelectedItems[0].Tag) { return }
        $s = $lv.SelectedItems[0].Tag; if (-not @($s.TaskIds).Count) { return }
        if ($script:CurrentWorker -and -not $script:CurrentWorker.HasExited) { & $script:ShowBusyMessage; return }
        $task = $script:TaskCatalog | Where-Object { $_.Id -eq $s.TaskIds[0] } | Select-Object -First 1
        if (-not $task) { return }
        $script:SourceDrivePath = ''; $script:OperationBox.SelectedItem = $task.Label
        & $script:RunSelectedTask
    }
    $list.Add_DoubleClick($runStep); $startButton.Add_Click($runStep)
    $list.Add_SelectedIndexChanged({ param($sender, $e) $ok = ($sender.SelectedItems.Count -and $sender.SelectedItems[0].Tag -and @($sender.SelectedItems[0].Tag.TaskIds).Count); ($sender.Parent.Controls | Where-Object { $_ -is [Windows.Forms.Panel] } | ForEach-Object { $_.Controls } | Where-Object { $_ -is [Windows.Forms.Button] -and $_.Text -eq 'Aufgabe starten' } | Select-Object -First 1).Enabled = [bool]$ok })
    $list.Add_Resize({ param($sender, $e) $w = $sender.ClientSize.Width - $sender.Columns[1].Width - $sender.Columns[2].Width - 4; if ($w -gt 200) { $sender.Columns[0].Width = $w } })
    # Automatisch aktualisieren, sobald eine Aufgabe fertig wird.
    $script:StepsTimer = [Windows.Forms.Timer]::new(); $script:StepsTimer.Interval = 1500
    $script:StepsTimer.Add_Tick({ $sig = (@($script:SessionTasks | ForEach-Object { '{0}|{1}' -f $_.Task, $_.FinishedAt }) -join ';'); if ($sig -ne $script:StepsState.Signature) { $script:StepsState.Signature = $sig; & $script:StepsRefresh } })
    $form.Add_FormClosed({ $script:StepsTimer.Stop(); $script:StepsTimer.Dispose(); $script:StepsForm = $null })
    & $script:StepsRefresh
    $script:StepsState.Signature = (@($script:SessionTasks | ForEach-Object { '{0}|{1}' -f $_.Task, $_.FinishedAt }) -join ';')
    $script:StepsTimer.Start()
    if ($Owner) { $form.Show($Owner) } else { $form.Show() }
}

function Show-Manager {
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    Enable-DpiAwareness
    [Windows.Forms.Application]::EnableVisualStyles()
    $script:DialogScale=Get-DisplayScale
    # Georgia gehört zum Lieferumfang von Windows 10 und 11 (anders als Bookman Old Style, das nur mit Office kommt).
    $script:MenuFontFamily='Georgia'
    if(-not ([Drawing.Text.InstalledFontCollection]::new().Families | Where-Object {$_.Name -eq 'Georgia'})){$script:MenuFontFamily='Segoe UI'}

    $extraToolCount=0; try{$extraToolCount=@(Get-ExtraTools).Count}catch{}
    $script:TaskCatalog = @(
        [pscustomobject]@{Id='routine_maintenance';Label='Routine-Wartung';Description='Analysen und Pflege in einem Durchgang: alle Fragen vorab, danach laufen die Aufgaben ohne Rückfrage nacheinander; am Ende ein gemeinsames Ergebnis mit den nächsten Schritten.'},
        [pscustomobject]@{Id='system_diagnosis';Label='Windows-Systemdiagnose';Description='Liest Systemdaten, Ereignisse, Updates und SMART-Werte (CrystalDiskInfo) und führt DISM/SFC/CHKDSK im Prüfmodus aus.'},
        [pscustomobject]@{Id='startup_analysis';Label='Startprobleme analysieren';Description='Wertet Startreparatur-Protokoll, ausstehende Updates, Update-Verlauf, Bluescreens, Ereignisse, Geräte mit Fehler und den Startmodus aus und nennt Empfehlungen. Ändert nichts.'},
        [pscustomobject]@{Id='driver_check';Label='Treiber prüfen';Description='Sucht Geräte ohne bzw. mit fehlerhaftem Treiber, Treiber hinter Bluescreens (BlueScreenView), fehlgeschlagene Treiberinstallationen, nicht signierte und sehr alte Treiber und fragt Windows Update nach neueren Treibern. Nennt das Treiberwerkzeug des Herstellers. Ändert nichts.'},
        [pscustomobject]@{Id='recent_changes';Label='Was wurde zuletzt geändert?';Description='Zeigt nach Tagen geordnet, was in den letzten 7 Tagen installiert, aktualisiert oder entfernt wurde: Programme, Windows-Updates, Treiber, Dienste, Neustarts. Ändert nichts.'},
        [pscustomobject]@{Id='performance_summary';Label='Leistungsanalyse';Description='Sucht die typischen Bremsen: HDD statt SSD, zu wenig RAM, Startdauer und Startbremsen laut Windows, Autostart, CPU-Last/-Drosselung, Energieplan, doppelter Virenschutz, voller Speicher, fehlender Neustart. Ändert nichts.'},
        [pscustomobject]@{Id='cleanup';Label='Bereinigung (Temp & Caches)';Description='Zeigt alle Teile mit Größe zum An- und Abwählen: Benutzer-Temp und Programm-Caches, Browser-Caches, Windows-Temp und Fehlerberichte (älter als 30 Tage), Update-Caches, Komponentenspeicher und – falls vorhanden – Windows.old, Speicherabbilder, Ruhezustandsdatei. Danach werden die gewählten Teile in einem Durchgang bereinigt.'},
        [pscustomobject]@{Id='optimize_volumes';Label='Interne Laufwerke optimieren';Description='Passend zum Laufwerkstyp: SSD = TRIM, Festplatte (HDD) = Defragmentierung. Externe Laufwerke werden nicht angefasst. Prüft, ob die automatische Optimierung von Windows aktiv ist.'},
        [pscustomobject]@{Id='network_check';Label='Netzwerk prüfen und zurücksetzen';Description='Prüft Adapter, Router, DNS, Verbindungsaufbau und Abruf mehrerer Webseiten, Paketgröße (MTU), Proxy, hosts-Datei, Winsock-Einträge, Filtertreiber (auch Reste alter Virenscanner), VPN und Firewall. Auf Wunsch werden die gewählten Teile behoben und danach erneut geprüft.'},
        [pscustomobject]@{Id='repair_windows';Label='Windows reparieren';Description='Legt einen Wiederherstellungspunkt an und führt DISM CheckHealth, ScanHealth und RestoreHealth, SFC /scannow und CHKDSK /scan aus.'},
        [pscustomobject]@{Id='repair_update';Label='Windows-Update reparieren';Description='Legt einen Wiederherstellungspunkt an, sichert Update-Caches durch Umbenennen, startet Dienste neu und führt DISM/SFC aus.'},
        [pscustomobject]@{Id='driver_install';Label='Treiber installieren (Windows Update)';Description='Installiert die bei ''Treiber prüfen'' von Windows Update angebotenen Treiber nach Auswahl. Vorher Wiederherstellungspunkt.'},
        [pscustomobject]@{Id='program_updates';Label='Programme aktualisieren (winget)';Description='Sucht mit winget (Windows-Paketmanager) installierte Programme mit neuerer Version und aktualisiert die ausgewählten still im Hintergrund. Vorher Wiederherstellungspunkt.'},
    [pscustomobject]@{Id='remove_update';Label='Kumulatives Update entfernen';Description='Zeigt die installierten kumulativen Updates; entfernt das gewählte nach Eingabe von ENTFERNEN. Vorher Wiederherstellungspunkt bzw. Registry-Sicherung.'},
        [pscustomobject]@{Id='pause_updates';Label='Windows Update pausieren';Description='Pausiert Windows Update für 1 bis 35 Tage (0 = Pause aufheben), z. B. nach dem Entfernen eines fehlerhaften Updates.'},
        [pscustomobject]@{Id='safemode_exit';Label='Abgesicherten Modus beenden';Description='Entfernt den dauerhaften abgesicherten Modus aus der Startkonfiguration; optional Startprotokollierung (ntbtlog.txt) ein- oder ausschalten.'},
        [pscustomobject]@{Id='system_protection';Label='Computerschutz / Wiederherstellungspunkt';Description='Prüft, ob der Computerschutz (Systemwiederherstellung) aktiv ist, aktiviert ihn auf Wunsch (max. 2 % des Laufwerks) und legt auf Wunsch den Wiederherstellungspunkt RECOVERY an.'},
        [pscustomobject]@{Id='system_restore_ui';Label='Systemwiederherstellung (Windows)';Description='Öffnet die Windows-Systemwiederherstellung (rstrui.exe), um Windows auf einen früheren Wiederherstellungspunkt zurückzusetzen.'},
        [pscustomobject]@{Id='backup_data';Label='Benutzerdaten sichern';Description='Wähle zuerst ein Windows-Quelllaufwerk, auch eine Kundenplatte per USB, danach ein Ziel. Gesichert werden persönliche (auch verschobene) Ordner aller Benutzerprofile – im selben Format wie WinLiveStick.'},
        [pscustomobject]@{Id='restore_data';Label='Benutzerdaten wiederherstellen';Description='Kopiert Sicherungsdaten (System-Service-Kit oder WinLiveStick) in das angemeldete Benutzerkonto zurück. Zusätzliche Zieldateien werden nicht gelöscht.'},
        [pscustomobject]@{Id='data_transfer';Label='Datenumzug (alte Platte am USB)';Description='Neuer PC: Daten vom alten Benutzerprofil einer per USB angeschlossenen Platte direkt in das angemeldete Konto übernehmen (eigenes Fenster mit Ablauf, Programmliste auf den Desktop).'},
        [pscustomobject]@{Id='wlan_profiles';Label='WLAN-Profile sichern / zurückspielen';Description='Sichert alle gespeicherten WLAN-Netze (mit Kennwort) bzw. spielt eine Sicherung für alle Benutzer zurück. Ablage im Kundenordner: <Kunde>\<Datum Uhrzeit>\WLAN-Profile\<Computername>_<Datum>; beim Zurückspielen werden alle Sicherungen des Kunden durchsucht.'},
        [pscustomobject]@{Id='bitlocker_disable';Label=('BitLocker {0} vollständig entschlüsseln' -f $env:SystemDrive);Description=('Protokolliert den Wiederherstellungsschlüssel und startet nach ausdrücklicher Texteingabe die vollständige Entschlüsselung von {0}.' -f $env:SystemDrive)},
        [pscustomobject]@{Id='account_settings';Label='Zu lokalem Konto wechseln';Description='Öffnet Windows Einstellungen > Konten > Ihre Infos und zeigt die nötigen Schritte. Windows verlangt deine interaktive Bestätigung.'},
        [pscustomobject]@{Id='tool_adwcleaner';Label='AdwCleaner';Description='Startet AdwCleaner aus dem mitgelieferten Tools-Ordner.'},
        [pscustomobject]@{Id='tool_hwmonitor';Label='HWMonitor';Description='Startet HWMonitor aus dem mitgelieferten Tools-Ordner.'},
        [pscustomobject]@{Id='tool_emsisoft';Label='Emsisoft Emergency Kit';Description='Startet den Scanner aus dem mitgelieferten Emsisoft Emergency Kit.'},
        [pscustomobject]@{Id='tool_heavyload';Label='HeavyLoad';Description='Startet HeavyLoad aus dem mitgelieferten Tools-Ordner.'},
        [pscustomobject]@{Id='tool_crystaldiskinfo';Label='CrystalDiskInfo';Description='Zeigt SMART- und Zustandsdaten der erkannten Laufwerke mit CrystalDiskInfo.'},
        [pscustomobject]@{Id='cpu_stress';Label='Hardwaretest (CPU/RAM)';Description='CPU: y-cruncher bzw. Prime95 prüfen, ob der Prozessor unter Last falsch rechnet (z. B. Intel 13./14. Gen). RAM: Windows-Speicherdiagnose beim Neustart. Ergebnis kommt in den Bericht.'},
        [pscustomobject]@{Id='launch_record';Label='Programmstart aufzeichnen';Description='Für Programme und Spiele, die nicht oder sehr langsam starten: misst eine Minute mit, was startet, was hängt oder abstürzt und was die Festplatte auslastet. Ändert nichts.'},
        [pscustomobject]@{Id='extra_tools';Label=$(if($extraToolCount){"Weitere Tools ($extraToolCount) …"}else{'Weitere Tools …'});Description='Programme, die zusätzlich in den Tools-Ordner gelegt wurden (eine exe oder ein Ordner je Programm). Das Kit erkennt sie beim Start selbst.'}
    )

    $form = [Windows.Forms.Form]::new()
    $script:MainForm = $form
    $form.Text = "System-Service-Kit v$($script:KitVersion)"
    # Entwurfsgröße 1280x860 (96 dpi). Vor dem Anzeigen wird alles einheitlich auf den Bildschirm skaliert (Set-FormScale).
    $form.StartPosition = 'Manual'
    $form.FormBorderStyle = 'FixedSingle'
    $form.MaximizeBox = $false
    $form.ClientSize = [Drawing.Size]::new(1280,860)
    $form.Font = [Drawing.Font]::new('Segoe UI',9)
    $form.BackColor = [Drawing.Color]::FromArgb(0,31,75)
    $form.BackgroundImageLayout = 'Zoom'
    $script:UiImages = New-Object 'System.Collections.Generic.List[System.Drawing.Image]'
    $iconPath = Join-Path $PSScriptRoot 'GUI-Assets\system-service-kit.exe.ico'
    if (Test-Path -LiteralPath $iconPath -PathType Leaf) {
        $script:AppIcon = [Drawing.Icon]::new($iconPath)
        $form.Icon = $script:AppIcon
    }
    # Hintergrund (Kit 1.17): Bild mit Titel, PC-Motiv, Karten, Gruppensymbolen und -überschriften (doppelte Auflösung, wird nach
    # dem Skalieren einmal passend vorberechnet). Menüpunkte, Kunde/Sitzung und Knöpfe werden darüber gezeichnet.
    # Kartenmaße müssen zum Bild passen: Karte (Links, Oben, Breite); Einträge ab Oben+69, Höhe 31, Abstand 33, links +15.
    $themePath = Join-Path $PSScriptRoot 'GUI-Assets\Theme Service.png'
    $script:ThemeImage=$null
    if (Test-Path -LiteralPath $themePath -PathType Leaf) {
        $script:ThemeImage = [Drawing.Image]::FromFile($themePath)
        [void]$script:UiImages.Add($script:ThemeImage)
        $form.BackgroundImage = $script:ThemeImage
    }
    Set-ControlDoubleBuffered $form
    $rightPanel=$form
    $script:MenuItemState=@{}; $script:PillButtonState=@{}

    $versionLabel=[Windows.Forms.Label]::new(); $versionLabel.Name='version'; $versionLabel.Text=''; $versionLabel.Location=[Drawing.Point]::new(40,108); $versionLabel.Size=[Drawing.Size]::new(108,24); $versionLabel.BackColor=[Drawing.Color]::Transparent; $versionLabel.Font=[Drawing.Font]::new('Segoe UI Semibold',9)
    $script:PillButtonState['version']=@{Style='glass';Icon='';Text=('Version {0}' -f $script:KitVersion);Hover=$false}
    $versionLabel.Add_Paint({param($sender,$e) Invoke-PillButtonPaint -Control $sender -Graphics $e.Graphics}); $form.Controls.Add($versionLabel)

    $script:OperationBox=[Windows.Forms.ComboBox]::new(); $script:OperationBox.DropDownStyle='DropDownList'
    foreach($task in $script:TaskCatalog){[void]$script:OperationBox.Items.Add($task.Label)}
    $script:TaskLinks=@{}
    $menuGroups=@(
        [pscustomobject]@{Left=416;Top=40;Width=414;Room=305;Ids=@('system_diagnosis','startup_analysis','driver_check','recent_changes','performance_summary','cleanup','optimize_volumes','network_check')},
        [pscustomobject]@{Left=416;Top=372;Width=414;Ids=@('backup_data','restore_data','data_transfer','wlan_profiles')},
        [pscustomobject]@{Left=850;Top=40;Width=400;Ids=@('repair_windows','repair_update','driver_install','program_updates','remove_update','pause_updates','safemode_exit')},
        # Room: Höhe der Karte im Hintergrundbild; passen nicht alle Einträge mit 33 px, rücken sie enger zusammen (Kit 2.05).
        [pscustomobject]@{Left=850;Top=372;Width=400;Room=357;Ids=@('bitlocker_disable','account_settings','tool_adwcleaner','tool_hwmonitor','tool_emsisoft','tool_heavyload','cpu_stress','launch_record','tool_crystaldiskinfo','extra_tools')}
    )
    # Farbpunkt: grün = bereinigen/optimieren, orange = ändert das System, blau = nur prüfen bzw. Programm starten.
    $greenIds=@('cleanup','optimize_volumes')
    $orangeIds=@('network_check','repair_windows','repair_update','driver_install','program_updates','remove_update','pause_updates','safemode_exit','bitlocker_disable','account_settings')
    foreach($group in $menuGroups){
        $menuY=$group.Top+69
        $menuStep=33; if($group.PSObject.Properties['Room']){$menuStep=[int][Math]::Min(33,[Math]::Floor(($group.Room-69)/[Math]::Max(1,$group.Ids.Count)))}
        foreach($id in $group.Ids){
            $task=$script:TaskCatalog | Where-Object {$_.Id -eq $id} | Select-Object -First 1
            if(-not $task){continue}
            $kind=if($greenIds -contains $id){'green'}elseif($orangeIds -contains $id){'orange'}else{'blue'}
            $script:MenuItemState[$id]=@{Kind=$kind;Hover=$false;Selected=$false}
            $link=[Windows.Forms.Label]::new(); $link.Text=''; $link.Tag=$task; $link.Location=[Drawing.Point]::new($group.Left+15,$menuY); $link.Size=[Drawing.Size]::new($group.Width-30,$menuStep-2)
            $link.BackColor=[Drawing.Color]::Transparent; $link.Cursor=[Windows.Forms.Cursors]::Hand; $link.Font=[Drawing.Font]::new('Segoe UI Semibold',$(if($menuStep -ge 31){11}else{10.5}))
            Set-ControlDoubleBuffered $link
            $link.Add_Paint({param($sender,$e) Invoke-MenuItemPaint -Control $sender -Graphics $e.Graphics})
            $link.Add_MouseEnter({$script:MenuItemState[$this.Tag.Id].Hover=$true;$this.Invalidate()})
            $link.Add_MouseLeave({$script:MenuItemState[$this.Tag.Id].Hover=$false;$this.Invalidate()})
            $link.Add_EnabledChanged({$script:MenuItemState[$this.Tag.Id].Hover=$false;$this.Invalidate()})
            $link.Add_Click({
                $task=$this.Tag
                # Während eine Aufgabe läuft, sind nur externe Tools und die Kontoeinstellungen startbar.
                if($script:CurrentWorker -and -not $script:CurrentWorker.HasExited -and $task.Id -notlike 'tool_*' -and $task.Id -notin 'data_transfer','cpu_stress','extra_tools'){& $script:ShowBusyMessage; return}
                $script:SourceDrivePath=''
                $script:OperationBox.SelectedItem=$task.Label
                & $script:RunSelectedTask
            })
            $form.Controls.Add($link); $script:TaskLinks[$id]=$link
            $menuY += $menuStep
        }
    }
    $script:OperationBox.SelectedIndex=-1
    # Links oben: Routine-Wartung (mehrere Analysen und Pflegeaufgaben in einem Durchgang).
    $routineTask=$script:TaskCatalog | Where-Object {$_.Id -eq 'routine_maintenance'} | Select-Object -First 1
    $routineButton=New-PillButton -Parent $form -Name 'btn_routine_maintenance' -Text $routineTask.Label -Style 'green' -Icon 'play' -X 40 -Y 166 -Width 330 -Height 52
    $routineButton.Font=[Drawing.Font]::new('Segoe UI Semibold',12.5)
    $routineButton.Tag=$routineTask
    $routineButton.Add_Click({
        if($script:CurrentWorker -and -not $script:CurrentWorker.HasExited){& $script:ShowBusyMessage; return}
        $script:SourceDrivePath=''; $script:OperationBox.SelectedItem=$this.Tag.Label
        & $script:RunSelectedTask
    })
    $script:TaskLinks['routine_maintenance']=$routineButton
    $routineHint=[Windows.Forms.Label]::new(); $routineHint.UseMnemonic=$false; $routineHint.Text='Analysen + Bereinigung in einem Durchgang'; $routineHint.Location=[Drawing.Point]::new(48,224); $routineHint.Size=[Drawing.Size]::new(330,22)
    $routineHint.BackColor=[Drawing.Color]::Transparent; $routineHint.ForeColor=[Drawing.Color]::FromArgb(225,236,248); $routineHint.Font=[Drawing.Font]::new('Segoe UI',9.5); $form.Controls.Add($routineHint)
    # Checkliste der empfohlenen Schritte (Fenster "Empfohlene Schritte").
    $script:StepsButton=New-PillButton -Parent $form -Name 'btn_next_steps' -Text 'Empfohlene Schritte' -Style 'glass' -Icon 'report' -X 40 -Y 258 -Width 330
    $script:StepsButton.Add_Click({Show-NextStepsWindow -Owner $script:MainForm})
    # Unten links (wie beim WinLiveStick): Computerschutz und Systemwiederherstellung als runde Knöpfe.
    foreach($footer in @(@('system_protection',40,372,'shield'),@('system_restore_ui',424,312,'restore'))){
        $task=$script:TaskCatalog | Where-Object {$_.Id -eq $footer[0]} | Select-Object -First 1
        $link=New-PillButton -Parent $form -Name ('btn_'+$footer[0]) -Text $task.Label -Style 'glass' -Icon $footer[3] -X $footer[1] -Y 784 -Width $footer[2]
        $link.Tag=$task
        $link.Add_Click({
            $task=$this.Tag
            if($script:CurrentWorker -and -not $script:CurrentWorker.HasExited -and $task.Id -ne 'system_restore_ui'){& $script:ShowBusyMessage; return}
            $script:SourceDrivePath=''; $script:OperationBox.SelectedItem=$task.Label
            & $script:RunSelectedTask
        })
        $script:TaskLinks[$footer[0]]=$link
    }

    $script:DescriptionLabel=[Windows.Forms.Label]::new(); $script:DescriptionLabel.Visible=$false; $form.Controls.Add($script:DescriptionLabel)
    $script:FolderLabel=[Windows.Forms.Label]::new(); $script:FolderLabel.Text='Ordner'; $script:FolderLabel.Visible=$false; $form.Controls.Add($script:FolderLabel)
    $script:FolderBox=[Windows.Forms.TextBox]::new(); $script:FolderBox.Visible=$false; $form.Controls.Add($script:FolderBox)
    $script:BrowseButton=[Windows.Forms.Button]::new(); $script:BrowseButton.Text='Durchsuchen…'; $script:BrowseButton.Visible=$false; $form.Controls.Add($script:BrowseButton)

    $script:RunButton=[Windows.Forms.Button]::new(); $script:RunButton.Text=''; $script:RunButton.Visible=$false; $form.Controls.Add($script:RunButton)
    $script:SaveReportButton=New-PillButton -Parent $form -Name 'btn_report' -Text 'Bericht erstellen / aufrufen' -Style 'green' -Icon 'report' -X 850 -Y 784 -Width 250
    $script:OpenReportButton=$null
    $script:ExitButton=New-PillButton -Parent $form -Name 'btn_exit' -Text 'Beenden' -Style 'grey' -Icon '' -X 1114 -Y 784 -Width 136
    $script:ExitButton.Add_Click({$form.Close()})
    $script:StatusLabel=[Windows.Forms.Label]::new(); $script:StatusLabel.Text=''; $script:StatusLabel.Location=[Drawing.Point]::new(40,742); $script:StatusLabel.Size=[Drawing.Size]::new(1210,26); $script:StatusLabel.BackColor=[Drawing.Color]::Transparent; $script:StatusLabel.ForeColor=[Drawing.Color]::White; $script:StatusLabel.Font=[Drawing.Font]::new('Segoe UI Semibold',10); $script:StatusLabel.TextAlign='MiddleLeft'; $form.Controls.Add($script:StatusLabel)
    # Klick auf die Statuszeile zeigt ein ausgeblendetes Fortschrittsfenster wieder an.
    $script:StatusLabel.Cursor=[Windows.Forms.Cursors]::Hand; $script:StatusLabel.Add_Click({[void](Show-RunningTaskWindow)})
    $script:ShowBusyMessage={
        # Kein Extrafenster: das laufende Aufgabenfenster nach vorn holen, Hinweis in der Statuszeile.
        [void](Show-RunningTaskWindow)
        $script:StatusLabel.Text='Es läuft bereits eine Aufgabe – bitte den Abschluss abwarten. Externe Tools und der Datenumzug gehen nebenbei.'
    }
    try{$script:InteractiveUser=Get-InteractiveUser}catch{$script:InteractiveUser=[pscustomobject]@{Sid=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value;Name=[Security.Principal.WindowsIdentity]::GetCurrent().Name;ProfilePath=$env:USERPROFILE;IsCurrent=$true;OneDrive=@{}}}
    $script:ReportCustomer=$null; $script:Visit=$null; $script:ReportSavedCount=0; $script:CurrentTaskId=$null; $script:LastDriverUpdatesFile=$null
    # Karte "Kunde / Sitzung" (Überschriften KUNDE und SITZUNG stehen im Hintergrundbild).
    $script:CustomerValueLabel=[Windows.Forms.Label]::new(); $script:CustomerValueLabel.UseMnemonic=$false; $script:CustomerValueLabel.Location=[Drawing.Point]::new(434,644); $script:CustomerValueLabel.Size=[Drawing.Size]::new(380,24); $script:CustomerValueLabel.BackColor=[Drawing.Color]::Transparent; $script:CustomerValueLabel.ForeColor=[Drawing.Color]::White; $script:CustomerValueLabel.Font=[Drawing.Font]::new('Segoe UI Semibold',11); $script:CustomerValueLabel.AutoEllipsis=$true; $form.Controls.Add($script:CustomerValueLabel)
    $script:SessionValueLabel=[Windows.Forms.Label]::new(); $script:SessionValueLabel.Location=[Drawing.Point]::new(434,688); $script:SessionValueLabel.Size=[Drawing.Size]::new(380,24); $script:SessionValueLabel.BackColor=[Drawing.Color]::Transparent; $script:SessionValueLabel.ForeColor=[Drawing.Color]::White; $script:SessionValueLabel.Font=[Drawing.Font]::new('Segoe UI Semibold',11); $form.Controls.Add($script:SessionValueLabel)
    $script:CustomerLink=[Windows.Forms.LinkLabel]::new(); $script:CustomerLink.Location=[Drawing.Point]::new(612,627); $script:CustomerLink.Size=[Drawing.Size]::new(200,20); $script:CustomerLink.TextAlign='TopRight'; $script:CustomerLink.LinkColor=[Drawing.Color]::FromArgb(159,240,196); $script:CustomerLink.ActiveLinkColor=[Drawing.Color]::White; $script:CustomerLink.VisitedLinkColor=[Drawing.Color]::FromArgb(159,240,196); $script:CustomerLink.LinkBehavior='AlwaysUnderline'; $script:CustomerLink.BackColor=[Drawing.Color]::Transparent; $script:CustomerLink.Font=[Drawing.Font]::new('Segoe UI Semibold',9.5); $script:CustomerLink.Text='Kunde festlegen'; $form.Controls.Add($script:CustomerLink)
    $script:UpdateSessionInfo={
        $done=@($script:SessionTasks | Where-Object {$_.Status -ne 'Läuft'}).Count
        $script:SessionValueLabel.Text=('{0} {1} erledigt  ·  seit {2:HH:mm} Uhr' -f $done,$(if($done -eq 1){'Aufgabe'}else{'Aufgaben'}),$script:SessionStartedAt)
    }
    $script:UpdateCustomerLink={
        if($script:Visit){$script:CustomerValueLabel.Text=('{0}  ·  {1}' -f $script:Visit.Customer,$script:Visit.Device); $script:CustomerLink.Text='Kunde wechseln'}
        else{$script:CustomerValueLabel.Text='noch nicht festgelegt'; $script:CustomerLink.Text='Kunde festlegen'}
        & $script:UpdateSessionInfo
    }
    $script:CustomerLink.Add_LinkClicked({
        if($script:CurrentWorker -and -not $script:CurrentWorker.HasExited){& $script:ShowBusyMessage; return}
        if($script:Visit -and $script:SessionTasks.Count -gt $script:ReportSavedCount){
            $answer=[Windows.Forms.MessageBox]::Show($form,("Für {0} wurde noch kein Einzelbericht dieser Sitzung gespeichert.`r`n`r`nJetzt erstellen?" -f $script:Visit.Customer),'Kunde wechseln','YesNoCancel','Question')
            if($answer -eq [Windows.Forms.DialogResult]::Cancel){return}
            if($answer -eq [Windows.Forms.DialogResult]::Yes){Save-SessionReport -Owner $form}
        }
        if(-not (Remove-KitEmptyVisit)){Sync-KitTaskRecords; Save-KitSessionState -Closed}; $script:SessionTasks.Clear(); $script:ReportSavedCount=0; $script:SessionStartedAt=Get-Date; $script:Baseline=Get-KitStateSnapshot; $script:StepManual=@{}; $script:LastDriverUpdatesFile=$null
        Select-KitCustomerVisit; Save-KitSessionState; & $script:UpdateCustomerLink; Update-StepsButton; if($script:StepsForm -and -not $script:StepsForm.IsDisposed){& $script:StepsRefresh}
    })
    # Beim Start: nicht regulär beendete (z. B. von AdwCleaner geschlossene) oder noch nicht berichtete Sitzung fortsetzen.
    $form.Add_Shown({
        & $script:UpdateCustomerLink
        if(-not (Confirm-KitSessionResume -Owner $form)){Select-KitCustomerVisit; Save-KitSessionState}
        & $script:UpdateCustomerLink; Update-StepsButton
        $script:AutoSaveTimer.Start()
    })
    if(Test-SafeMode){$script:StatusLabel.Text=('Abgesicherter Modus ({0}): Wiederherstellungspunkte nicht möglich – vor Änderungen wird die Registry gesichert.' -f $env:SAFEBOOT_OPTION)}

    $script:CurrentWorker=$null; $script:CurrentLogPath=$null; $script:LogReadOffset=0
    $script:ProgressForm=$null; $script:ProgressLogBox=$null; $script:ProgressStatusLabel=$null; $script:ProgressCloseButton=$null
    $script:SessionStartedAt=Get-Date; $script:Baseline=Get-KitStateSnapshot
    $script:SessionTasks=New-Object 'System.Collections.Generic.List[object]'
    $script:CurrentSessionTask=$null
    # Sicherung des Sitzungsstands: jede Sekunde prüfen, bei Änderung sofort speichern (Kit-Sitzung.json + Kit-Aufgaben.jsonl).
    $script:KitStateSignature=''
    $script:AutoSaveTimer=[Windows.Forms.Timer]::new(); $script:AutoSaveTimer.Interval=1000
    $script:AutoSaveTimer.Add_Tick({ if((Get-KitStateSignature) -ne $script:KitStateSignature){ Sync-KitTaskRecords; Save-KitSessionState } })
    $script:SaveReportButton.Add_Click({
        $choice=Show-ReportChoiceDialog -Owner $form
        if($choice -eq 'Create'){Save-SessionReport -Owner $form}elseif($choice -eq 'Final'){Save-FinalReport -Owner $form}
        elseif($choice -eq 'Open'){Open-SavedReport -Owner $form}
    })
    $script:LogTimer=[Windows.Forms.Timer]::new(); $script:LogTimer.Interval=500
    $script:LogTimer.Add_Tick({
        Add-ProgressText (Read-LogIncrement); Update-TwProgress
        if ($script:CurrentWorker -and $script:CurrentWorker.HasExited) {
            try{[IO.File]::Delete((Get-TaskProgressFile $script:CurrentLogPath))}catch{}
            Add-ProgressText (Read-LogIncrement)
            $exitCode=$script:CurrentWorker.ExitCode
            # 0 = ohne Befund, 2 = abgeschlossen mit Warnungen (z. B. Robocopy-, DISM- oder SMART-Befunde), sonst Fehler.
            $statusText=switch([int]$exitCode){0{'Abgeschlossen'}2{'Abgeschlossen mit Warnungen'}default{'Mit Fehler beendet'}}
            if($script:CurrentSessionTask){$script:CurrentSessionTask.ExitCode=[int]$exitCode;$script:CurrentSessionTask.FinishedAt=Get-Date;$script:CurrentSessionTask.Status=$statusText;$script:CurrentSessionTask=$null}; Sync-KitTaskRecords
            $script:StatusLabel.Text=if($exitCode -eq 0){$statusText}else{"$statusText (Code $exitCode) – Details im Protokoll"}

            $script:RunButton.Enabled=$true; $script:OperationBox.Enabled=$true; $script:FolderBox.Enabled=$true; $script:BrowseButton.Enabled=$true
            foreach($taskLink in $script:TaskLinks.Values){$taskLink.Enabled=$true}
            $script:CurrentWorker.Dispose(); $script:CurrentWorker=$null; $script:LogTimer.Stop()
            & $script:UpdateSessionInfo
            Update-StepsButton
            # Treiberliste für "Treiber installieren" merken.
            if($script:CurrentTaskId -eq 'driver_check' -and $script:CurrentLogPath){$driverFile=[IO.Path]::ChangeExtension($script:CurrentLogPath,'.treiber.json'); if(Test-Path -LiteralPath $driverFile){$script:LastDriverUpdatesFile=$driverFile}}
            # Ergebnis im Aufgabenfenster zeigen; nach den Analysen mit den empfohlenen nächsten Schritten.
            $recItems=@(); $noneText=''
            if($script:CurrentTaskId -in @('system_diagnosis','startup_analysis','driver_check','performance_summary','network_check','launch_record') -and $script:CurrentLogPath){
                $recFile=[IO.Path]::ChangeExtension($script:CurrentLogPath,'.empfehlungen.json')
                if(Test-Path -LiteralPath $recFile){
                    try{
                        $data=[IO.File]::ReadAllText($recFile,[Text.Encoding]::UTF8) | ConvertFrom-Json
                        $recItems=@($data.Recs | Where-Object {$_.Text} | ForEach-Object {[string]$_.Text})
                        if(-not $recItems.Count){$noneText='Keine Auffälligkeiten. '+[string]$data.None}
                    }catch{}
                }
            }
            if(-not (Complete-TaskWindowRun -ExitCode ([int]$exitCode) -StatusText $statusText -Recommendations $recItems -NoneText $noneText) -and ($recItems.Count -or $noneText)){
                $text=if($recItems.Count){"Empfohlene nächste Schritte:`r`n`r`n"+((@(for($i=0;$i -lt [Math]::Min(6,$recItems.Count);$i++){'{0}. {1}' -f ($i+1),$recItems[$i]})) -join "`r`n`r`n")}else{$noneText}
                [Windows.Forms.MessageBox]::Show($script:MainForm,$text,'Ergebnis der Analyse','OK','Information') | Out-Null
            }
        }
    })

    $script:OperationBox.Add_SelectedIndexChanged({
        $selected=$script:TaskCatalog | Where-Object { $_.Label -eq [string]$script:OperationBox.SelectedItem } | Select-Object -First 1
        if (-not $selected) { return }
        $script:DescriptionLabel.Text=$selected.Description
        $needsFolder=$selected.Id -in @('backup_data','restore_data')
        $script:FolderLabel.Visible=$false; $script:FolderBox.Visible=$false; $script:BrowseButton.Visible=$false
        $script:FolderLabel.Text=if($selected.Id -eq 'backup_data'){'Zielordner für Sicherung'}else{'Ordner der Sicherung'}
        foreach($taskId in @($script:MenuItemState.Keys)){$isSelected=($taskId -eq $selected.Id); if($script:MenuItemState[$taskId].Selected -ne $isSelected){$script:MenuItemState[$taskId].Selected=$isSelected; $script:TaskLinks[$taskId].Invalidate()}}
    })
    $script:OperationBox.SelectedIndex=0
    $script:BrowseButton.Add_Click({
        $selected=$script:TaskCatalog | Where-Object { $_.Label -eq [string]$script:OperationBox.SelectedItem } | Select-Object -First 1
        $description=if($selected.Id -eq 'backup_data'){'Zielordner für die Sicherung auswählen'}else{'Sicherungsordner auswählen'}
        $path=Show-FolderPicker -Description $description -SelectedPath $script:FolderBox.Text -CreateNewFolder $true
        if($path){$script:FolderBox.Text=$path}
    })

    $script:RunSelectedTask = {
        # Jede Aufgabe läuft in ihrem Aufgabenfenster (Open-TaskWindow): Rückfragen, Ablauf und Ergebnis in EINEM Fenster.
        # Ausnahmen: Datenumzug (eigenes Fenster im gleichen Stil) und externe Programme (Tools-Ordner).
        $selected=$script:TaskCatalog | Where-Object { $_.Label -eq [string]$script:OperationBox.SelectedItem } | Select-Object -First 1
        if(-not $selected){return}
        if($selected.Id -eq 'data_transfer'){
            # Datenumzug (Tools\Datenumzug, auch als eigenständiges Werkzeug nutzbar): Zielkonto = angemeldeter Benutzer, Protokolle im Kundenordner.
            $tool=Join-Path $PSScriptRoot 'Tools\Datenumzug\Datenumzug.ps1'
            if(-not (Test-Path -LiteralPath $tool -PathType Leaf)){Show-MissingToolDialog -Owner $form -Title 'Datenumzug fehlt' -ToolPath $tool -Url '';return}
            $transferUser=$script:InteractiveUser
            $transferProfile=if($transferUser -and $transferUser.ProfilePath){[string]$transferUser.ProfilePath}else{$env:USERPROFILE}
            $transferSid=if($transferUser -and $transferUser.Sid){[string]$transferUser.Sid}else{[Security.Principal.WindowsIdentity]::GetCurrent().User.Value}
            $transferArgs='-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{0}" -TargetProfile "{1}" -TargetSid {2}' -f $tool,$transferProfile.TrimEnd('\'),$transferSid
            $transferLogs=if($script:Visit){Join-Path $script:Visit.VisitDir 'Datenumzug'}else{''}
            if($transferLogs){$transferArgs+=(' -LogRoot "{0}"' -f $transferLogs.TrimEnd('\'))}
            try{Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -ArgumentList $transferArgs -WindowStyle Hidden -ErrorAction Stop | Out-Null;[void](Register-SessionTask -Task $selected.Label -Status ('Datenumzug gestartet (Zielkonto {0}); Ergebnis im Datenumzug-Fenster{1}.' -f (Split-Path -Leaf $transferProfile),$(if($transferLogs){", Protokolle in $transferLogs"}else{''})) -LogPath '' -ExitCode $null)}catch{[Windows.Forms.MessageBox]::Show($form,$_.Exception.Message,'Datenumzug konnte nicht gestartet werden','OK','Error')|Out-Null}
            return
        }
        if($selected.Id -eq 'cpu_stress'){Show-CpuStressDialog -Owner $form; return}
        if($selected.Id -eq 'extra_tools'){
            $started=Show-ExtraToolsDialog -Owner $form
            if($started){[void](Register-SessionTask -Task ('Weitere Tools: {0}' -f $started.Name) -Status 'Programm gestartet; Abschlussstatus wird vom Tool selbst angezeigt.' -LogPath '' -ExitCode $null)}
            return
        }
        if($selected.Id -like 'tool_*'){
            if(-not $script:ToolPaths[$selected.Id]){[Windows.Forms.MessageBox]::Show($form,("{0} ist für diese Windows-Variante ({1}) nicht verfügbar." -f $selected.Label,$script:OsArchitecture),'Tool nicht verfügbar','OK','Information')|Out-Null;return}
            $tool=Join-Path $PSScriptRoot $script:ToolPaths[$selected.Id]
            if(-not (Test-Path -LiteralPath $tool -PathType Leaf)){Show-MissingToolDialog -Owner $form -Title ('{0} fehlt' -f $selected.Label) -ToolPath $tool -Url $script:ToolDownloads[$selected.Id];return}
            try{Start-Process -FilePath $tool -WorkingDirectory (Split-Path -Parent $tool) -ErrorAction Stop | Out-Null;[void](Register-SessionTask -Task $selected.Label -Status 'Programm gestartet; Abschlussstatus wird vom Tool selbst angezeigt.' -LogPath '' -ExitCode $null); if($selected.Id -eq 'tool_adwcleaner'){$script:StatusLabel.Text='AdwCleaner schließt beim Bereinigen alle Programme – der Sitzungsstand ist gespeichert. Danach das Kit neu starten und „Fortsetzen“ wählen.'}}catch{[Windows.Forms.MessageBox]::Show($form,$_.Exception.Message,'Tool konnte nicht gestartet werden','OK','Error')|Out-Null}
            return
        }
        # Interne Aufgaben laufen nacheinander (externe Tools oben dürfen parallel starten).
        if($script:CurrentWorker -and -not $script:CurrentWorker.HasExited){& $script:ShowBusyMessage; return}
        Open-TaskWindow -Task $selected
    }
    $script:RunButton.Add_Click({ & $script:RunSelectedTask })

    $form.Add_FormClosing({
        param($sender,$eventArgs)
        if($script:CurrentWorker -and -not $script:CurrentWorker.HasExited){
            $answer=[Windows.Forms.MessageBox]::Show($sender,'Eine Aufgabe läuft noch. Wenn du jetzt beendest, wird die Aufgabe abgebrochen. Wirklich beenden?','Aufgabe abbrechen und beenden','YesNo','Warning')
            if($answer -ne [Windows.Forms.DialogResult]::Yes){$eventArgs.Cancel=$true;return}
            try{
                $taskkill=Join-Path $env:WINDIR 'System32\taskkill.exe'
                Start-Process -FilePath $taskkill -ArgumentList @('/PID',[string]$script:CurrentWorker.Id,'/T','/F') -WindowStyle Hidden -Wait -ErrorAction Stop | Out-Null
            }catch{try{Stop-Process -Id $script:CurrentWorker.Id -Force -ErrorAction SilentlyContinue}catch{}}
            if($script:CurrentSessionTask){$script:CurrentSessionTask.Status='Abgebrochen durch Benutzer';$script:CurrentSessionTask.FinishedAt=Get-Date;$script:CurrentSessionTask.ExitCode=1}
            $script:CurrentWorker=$null
        }
    })
    $form.Add_FormClosed({
        if($script:AutoSaveTimer){$script:AutoSaveTimer.Stop()}
        if(-not (Remove-KitEmptyVisit)){Sync-KitTaskRecords; Save-KitSessionState -Closed}
        if($script:UiImages){foreach($image in $script:UiImages){$image.Dispose()};$script:UiImages.Clear()}
        if($script:AppIcon){$script:AppIcon.Dispose();$script:AppIcon=$null}
    })
    # An Bildschirmauflösung und Windows-Skalierung anpassen: so groß wie möglich, ohne Scrollen, mittig auf dem aktuellen Bildschirm.
    $mainScale=Get-FitScale -DesignWidth 1280 -DesignHeight 860 -MaxScale ($script:DialogScale*1.35) -Fill 0.94
    # Snap Layouts / Andocken (Kit 1.35): Fenster in der Größe veränderbar und maximierbar. Alle Steuerelemente liegen auf
    # einer "Bühne" in Entwurfsgröße 1280x860, die bei jeder Größenänderung einheitlich skaliert und mittig gesetzt wird
    # (Seitenverhältnis bleibt, Ränder in Hintergrundfarbe). Positionen/Größen/Schriften werden aus den Entwurfswerten neu
    # berechnet, damit sich beim häufigen Andocken keine Rundungsfehler aufsummieren.
    $form.AutoScaleMode=[Windows.Forms.AutoScaleMode]::None
    $stage=[Windows.Forms.Panel]::new(); $stage.Location=[Drawing.Point]::new(0,0); $stage.Size=[Drawing.Size]::new(1280,860); $stage.BackColor=$form.BackColor
    Set-ControlDoubleBuffered $stage
    $children=@($form.Controls | ForEach-Object { $_ }); $form.Controls.Clear(); $stage.Controls.AddRange([Windows.Forms.Control[]]$children); $form.Controls.Add($stage); $form.BackgroundImage=$null
    $layout=New-Object 'System.Collections.Generic.List[object]'
    $pending=New-Object 'System.Collections.Generic.Queue[System.Windows.Forms.Control]'; foreach($c in $stage.Controls){$pending.Enqueue($c)}
    while($pending.Count){$c=$pending.Dequeue(); [void]$layout.Add([pscustomobject]@{Control=$c;Bounds=$c.Bounds;Font=$c.Font}); foreach($child in $c.Controls){$pending.Enqueue($child)}}
    $script:Stage=[pscustomobject]@{Panel=$stage;Layout=$layout.ToArray();Scale=0.0;Image=$null;InSizeMove=$false}
    if($script:ThemeImage){ try{ $form.BackColor=$script:ThemeImage.GetPixel(4,$script:ThemeImage.Height-4) }catch{} }
    $stage.BackColor=$form.BackColor
    Set-StageScale -Factor $mainScale
    $form.ClientSize=$stage.Size
    $form.FormBorderStyle='Sizable'; $form.MaximizeBox=$true
    $form.MinimumSize=[Drawing.Size]::new([int](640+$form.Width-$form.ClientSize.Width),[int](430+$form.Height-$form.ClientSize.Height))
    $form.Add_ResizeBegin({$script:Stage.InSizeMove=$true})
    $form.Add_ResizeEnd({$script:Stage.InSizeMove=$false; Update-StageLayout})
    # Maximieren, Snap Layouts und Andocken lösen nur Resize aus (kein ResizeEnd); beim Ziehen erst am Ende neu berechnen.
    $form.Add_Resize({if(-not $script:Stage.InSizeMove){Update-StageLayout}else{Set-StagePosition}})
    $workingArea=[Windows.Forms.Screen]::FromPoint([Windows.Forms.Cursor]::Position).WorkingArea
    $form.Location=[Drawing.Point]::new([int]($workingArea.Left+[Math]::Max(0,($workingArea.Width-$form.Width)/2)),[int]($workingArea.Top+[Math]::Max(0,($workingArea.Height-$form.Height)/2)))
    [void]$form.ShowDialog()
}

if ($Worker) {
    if (-not $LogPath) { exit 2 }
    exit (Invoke-WorkerTask)
}

# Wurde das Kit aus einem 32-Bit-Prozess gestartet (z. B. 32-Bit-Dateimanager), laufen DISM/SFC aus SysWOW64
# auf einem 64-Bit-Windows nicht. Dann mit der 64-Bit-PowerShell (Sysnative) neu starten.
if([Environment]::Is64BitOperatingSystem -and -not [Environment]::Is64BitProcess){
    $nativePowerShell=Join-Path $env:WINDIR 'Sysnative\WindowsPowerShell\v1.0\powershell.exe'
    if(Test-Path -LiteralPath $nativePowerShell -PathType Leaf){
        Start-Process -FilePath $nativePowerShell -ArgumentList (Join-ProcessArguments @('-NoLogo','-NoProfile','-ExecutionPolicy','Bypass','-STA','-WindowStyle','Hidden','-File',$PSCommandPath)) -WindowStyle Hidden | Out-Null
        exit
    }
}

$principal=[Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
if(-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){
    try{
        $powershell=Join-Path $PSHOME 'powershell.exe'
        $arguments=@('-NoLogo','-NoProfile','-ExecutionPolicy','Bypass','-STA','-File',$PSCommandPath)
        Start-Process -FilePath $powershell -ArgumentList (Join-ProcessArguments $arguments) -Verb RunAs -WindowStyle Normal -ErrorAction Stop | Out-Null
    }catch{
        Add-Type -AssemblyName System.Windows.Forms
        [Windows.Forms.MessageBox]::Show("Administratorrechte wurden nicht erteilt:`r`n$($_.Exception.Message)",'Start fehlgeschlagen','OK','Error')|Out-Null
    }
    exit
}

if(-not ('SskConsoleWindow' -as [type])){
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class SskConsoleWindow {
    [DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow();
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
}
'@
}
$consoleWindow=[SskConsoleWindow]::GetConsoleWindow()
if($consoleWindow -ne [IntPtr]::Zero){[void][SskConsoleWindow]::ShowWindow($consoleWindow,0)}

if (-not (Confirm-ToolkitIntegrity -Name 'System-Service-Kit')) { exit 1 }
Show-Manager
