param(
    [switch]$Worker,
    [string]$TaskId,
    [string]$ProgressLogPath,
    [string]$QuestionDir,
    [int]$GuiPid
)

$ErrorActionPreference='Stop'
$script:ToolkitRoot=$PSScriptRoot
$script:ProgressLogPath=$ProgressLogPath
# Rückfragen des Workers erscheinen im Aufgabenfenster der Oberfläche (frage.json -> antwort.json in diesem Ordner).
$script:QuestionDir=$QuestionDir
$script:GuiPid=$GuiPid
$script:QuestionCounter=0
$script:ToolkitVersion='1.18 Beta'
$script:SelectedWimRevision='';$script:SelectedWimLanguages=@();$script:OfflineLanguageCache=$null;$script:DiskCrcErrors=@()
$script:RobocopyFailures=$null
# Sitzungsdaten fuer den Abschlussbericht: im RAM (X:), gelten fuer den ganzen PE-Start (auch nach Neustart des Toolkits).
$script:SessionDir=Join-Path ([IO.Path]::GetTempPath()) 'WinLiveSession'
$script:SessionFile=Join-Path $script:SessionDir 'aufgaben.jsonl'
$script:TaskTitles=@{Diagnose='Startproblem analysieren';Backup='Kundendaten sichern';RemoveUpdate='Kumulatives Update entfernen';BootRepair='Bootreparatur (Startdateien)';OfflineRepair='Offline-Windows reparieren';RestorePoint='Sicherungspunkt zurückspielen';SystemRestore='Systemwiederherstellung (Windows)';DisableDriver='Problemtreiber deaktivieren'}
$script:ReportDetails=New-Object 'System.Collections.Generic.List[object]'
# Für den zweiteiligen Bericht: Kundenbefunde (verständlich), Technikzeilen, Schritt-für-Schritt-Plan.
$script:ReportPlain=New-Object 'System.Collections.Generic.List[string]'
$script:ReportTech=New-Object 'System.Collections.Generic.List[string]'
$script:ReportPlan=New-Object 'System.Collections.Generic.List[object]'
$script:CurrentTaskLog=$null
$script:ReportCustomer=''
$script:LastDiskModel=''

function Write-Host {
    [CmdletBinding()]
    param(
        [Parameter(Position=0,ValueFromPipeline=$true)][AllowNull()][object]$Object,
        [ConsoleColor]$ForegroundColor,
        [ConsoleColor]$BackgroundColor,
        [switch]$NoNewline,
        [object]$Separator=' '
    )
    process {
        $text=if($null -eq $Object){''}elseif($Object -is [array]){($Object -join [string]$Separator)}else{[string]$Object}
        $writeParams=@{Object=$Object}
        if($PSBoundParameters.ContainsKey('ForegroundColor')){$writeParams.ForegroundColor=$ForegroundColor}
        if($PSBoundParameters.ContainsKey('BackgroundColor')){$writeParams.BackgroundColor=$BackgroundColor}
        if($NoNewline){$writeParams.NoNewline=$true}
        if($PSBoundParameters.ContainsKey('Separator')){$writeParams.Separator=$Separator}
        Microsoft.PowerShell.Utility\Write-Host @writeParams
        if($script:ProgressLogPath){[IO.File]::AppendAllText($script:ProgressLogPath,$text+[Environment]::NewLine,[Text.UTF8Encoding]::new($false))}
    }
}

function Invoke-GuiQuestion {
    # Stellt eine Rückfrage im Aufgabenfenster (frage.json, atomar per Umbenennen) und wartet auf antwort.json.
    # Rückgabe: Antwort (Id, Cancelled, Value) oder $null, wenn kein Aufgabenfenster da ist (dann eigene Dialoge).
    param([Parameter(Mandatory=$true)][hashtable]$Question)
    if(-not $script:QuestionDir -or -not (Test-Path -LiteralPath $script:QuestionDir -PathType Container)){return $null}
    $script:QuestionCounter++
    $id='{0}_{1}' -f $script:QuestionCounter,([guid]::NewGuid().ToString('N').Substring(0,8))
    $Question.Id=$id
    $questionFile=Join-Path $script:QuestionDir 'frage.json';$answerFile=Join-Path $script:QuestionDir 'antwort.json'
    if(Test-Path -LiteralPath $answerFile){Remove-Item -LiteralPath $answerFile -Force -ErrorAction SilentlyContinue}
    $tmp=$questionFile+'.tmp'
    [IO.File]::WriteAllText($tmp,(ConvertTo-Json -InputObject $Question -Depth 6),[Text.UTF8Encoding]::new($false))
    if(Test-Path -LiteralPath $questionFile){Remove-Item -LiteralPath $questionFile -Force}
    [IO.File]::Move($tmp,$questionFile)
    while($true){
        Start-Sleep -Milliseconds 250
        if(Test-Path -LiteralPath $answerFile -PathType Leaf){
            $answer=$null;try{$answer=[IO.File]::ReadAllText($answerFile,[Text.Encoding]::UTF8) | ConvertFrom-Json}catch{continue}
            if([string]$answer.Id -ne $id){continue}
            Remove-Item -LiteralPath $answerFile -Force -ErrorAction SilentlyContinue
            return $answer
        }
        # Oberfläche beendet (z. B. abgestürzt): nicht endlos warten, sondern wie "Abbrechen" behandeln.
        if($script:GuiPid -and -not (Get-Process -Id $script:GuiPid -ErrorAction SilentlyContinue)){return [pscustomobject]@{Id=$id;Cancelled=$true;Value=$null}}
    }
}

function Read-TaskChoice {
    # Auswahl per Klick im Aufgabenfenster. Items: @{Title;Sub;Short;Badge;BadgeKind green|orange|red|grey;Tone}.
    # Rückgabe: Index (0-basiert) oder -1 = abgebrochen. Ohne Aufgabenfenster: Nummer eintippen.
    param([Parameter(Mandatory=$true)][string]$Prompt,[string]$Title='Bitte auswählen',[Parameter(Mandatory=$true)][object[]]$Items,[int]$Default=0,[string]$Nav)
    if($script:ProgressLogPath){[IO.File]::AppendAllText($script:ProgressLogPath,('? '+$Prompt+[Environment]::NewLine),[Text.UTF8Encoding]::new($false))}
    $answer=Invoke-GuiQuestion @{Kind='choice';Title=$Title;Nav=$(if($Nav){$Nav}else{$Title});Prompt=$Prompt;Items=@($Items);Default=$Default}
    if($answer){if($answer.Cancelled){return -1};return [int]$answer.Value}
    for($i=0;$i -lt $Items.Count;$i++){Write-Host ('  [{0}] {1}{2}' -f ($i+1),$Items[$i].Title,$(if($Items[$i].Sub){' – '+$Items[$i].Sub}else{''}))}
    for($attempt=1;$attempt -le 5;$attempt++){
        $entry=Read-TaskInput -Prompt ('{0} Nummer eingeben (1–{1}).' -f $Prompt,$Items.Count) -Title $Title -Default ([string]($Default+1))
        if($null -eq $entry){return -1}
        $n=0;if([int]::TryParse(($entry -replace '[\[\]\s]',''),[ref]$n) -and $n -ge 1 -and $n -le $Items.Count){return ($n-1)}
        Write-Host 'Ungültige Nummer.' -ForegroundColor Yellow
    }
    return -1
}

function Read-TaskInput {
    param([Parameter(Mandatory=$true)][string]$Prompt,[string]$Title='Eingabe erforderlich',[string]$Default='',[string]$MustEqual,[string]$Nav,[switch]$Secret)
    if($script:ProgressLogPath){[IO.File]::AppendAllText($script:ProgressLogPath,('? '+$Prompt+[Environment]::NewLine),[Text.UTF8Encoding]::new($false))}
    $answer=Invoke-GuiQuestion @{Kind='text';Title=$Title;Nav=$(if($Nav){$Nav}else{$Title});Prompt=$Prompt;Default=$Default;MustEqual=$MustEqual;Secret=[bool]$Secret}
    if($answer){if($answer.Cancelled){return $null};return [string]$answer.Value}
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    if(-not ('WinLiveInputFocus' -as [type])){Add-Type -TypeDefinition 'using System; using System.Runtime.InteropServices; public static class WinLiveInputFocus { [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd); [DllImport("user32.dll")] public static extern bool ShowWindowAsync(IntPtr hWnd,int nCmdShow); [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr hWnd,IntPtr hWndInsertAfter,int X,int Y,int cx,int cy,uint uFlags); }'}
    $dialog=[Windows.Forms.Form]::new();$dialog.Text=$Title;$dialog.StartPosition='CenterScreen';$dialog.FormBorderStyle='FixedDialog';$dialog.MaximizeBox=$false;$dialog.MinimizeBox=$false;$dialog.ShowInTaskbar=$true;$dialog.TopMost=$true;$dialog.ClientSize=[Drawing.Size]::new(500,150);$dialog.Font=[Drawing.Font]::new('Segoe UI',9);$dialog.Add_Shown({param($sender,$eventArgs)$h=$sender.Handle;[void][WinLiveInputFocus]::ShowWindowAsync($h,9);[void][WinLiveInputFocus]::SetWindowPos($h,[IntPtr](-1),0,0,0,0,0x0043);[void][WinLiveInputFocus]::SetForegroundWindow($h);$sender.Activate();$sender.BringToFront()})
    $label=[Windows.Forms.Label]::new();$label.Text=$Prompt;$label.Location=[Drawing.Point]::new(14,12);$label.Size=[Drawing.Size]::new(472,48);$dialog.Controls.Add($label)
    $box=[Windows.Forms.TextBox]::new();$box.Location=[Drawing.Point]::new(14,64);$box.Size=[Drawing.Size]::new(472,24);if($Default){$box.Text=$Default;$box.SelectAll()};$dialog.Controls.Add($box)
    $ok=[Windows.Forms.Button]::new();$ok.Text='OK';$ok.DialogResult=[Windows.Forms.DialogResult]::OK;$ok.Location=[Drawing.Point]::new(306,104);$ok.Size=[Drawing.Size]::new(86,30);$dialog.Controls.Add($ok)
    $cancel=[Windows.Forms.Button]::new();$cancel.Text='Abbrechen';$cancel.DialogResult=[Windows.Forms.DialogResult]::Cancel;$cancel.Location=[Drawing.Point]::new(400,104);$cancel.Size=[Drawing.Size]::new(86,30);$dialog.Controls.Add($cancel);$dialog.AcceptButton=$ok;$dialog.CancelButton=$cancel
    try{if($dialog.ShowDialog() -eq [Windows.Forms.DialogResult]::OK){return $box.Text};return $null}finally{$dialog.Dispose()}
}

function Confirm-TaskAction {
    param([Parameter(Mandatory=$true)][string]$Prompt,[string]$Title='Bitte bestätigen',[ValidateSet('Question','Warning')][string]$Icon='Question',[switch]$DefaultNo,[string]$Nav)
    if($script:ProgressLogPath){[IO.File]::AppendAllText($script:ProgressLogPath,('? '+$Prompt+[Environment]::NewLine),[Text.UTF8Encoding]::new($false))}
    $answer=Invoke-GuiQuestion @{Kind='confirm';Title=$Title;Nav=$(if($Nav){$Nav}else{$Title});Prompt=$Prompt;Icon=$Icon;DefaultNo=[bool]$DefaultNo}
    if($answer){if($answer.Cancelled){return $false};return [bool]$answer.Value}
    Add-Type -AssemblyName System.Windows.Forms
    $defaultButton='Button1';if($DefaultNo){$defaultButton='Button2'}   # Button2 = "Nein" vorausgewählt
    return ([Windows.Forms.MessageBox]::Show($Prompt,$Title,'YesNo',$Icon,$defaultButton) -eq [Windows.Forms.DialogResult]::Yes)
}

function ConvertTo-ProcessArgument {
    param([AllowEmptyString()][string]$Value)
    if($null -eq $Value){$Value=''}
    if($Value.Length -gt 0 -and $Value -notmatch '[\s"]'){return $Value}
    $builder=[Text.StringBuilder]::new(); [void]$builder.Append('"'); $slashes=0
    foreach($character in $Value.ToCharArray()){
        if($character -eq '\'){$slashes++;continue}
        if($character -eq '"'){if($slashes -gt 0){[void]$builder.Append(('\'*(2*$slashes)))};[void]$builder.Append('\"')}
        else{if($slashes -gt 0){[void]$builder.Append(('\'*$slashes))};[void]$builder.Append($character)}
        $slashes=0
    }
    if($slashes -gt 0){[void]$builder.Append(('\'*(2*$slashes)))}
    [void]$builder.Append('"'); return $builder.ToString()
}

function Join-ProcessArguments {
    param([string[]]$Arguments)
    return (($Arguments | ForEach-Object {ConvertTo-ProcessArgument ([string]$_)}) -join ' ')
}

function Get-WindowsExe {
    param([Parameter(Mandatory=$true)][string]$Name)
    $path=Join-Path $env:WINDIR (Join-Path 'System32' $Name)
    if(Test-Path -LiteralPath $path -PathType Leaf){return $path}
    $cmd=Get-Command $Name -ErrorAction SilentlyContinue
    if($cmd){return $cmd.Source}
    throw "Windows-Werkzeug nicht gefunden: $Name"
}

function Add-ToolkitLog {
    param([Parameter(Mandatory=$true)][string]$Path,[Parameter(Mandatory=$true)][string]$Message)
    $line='[{0}] {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'),$Message
    Write-Host $line
    Write-LogLine $Path $line
}

function Invoke-NativeLogged {
    param([Parameter(Mandatory=$true)][string]$FilePath,[Parameter(Mandatory=$true)][string[]]$Arguments,[Parameter(Mandatory=$true)][string]$Label,[Parameter(Mandatory=$true)][string]$LogPath)
    $ErrorActionPreference='Continue'   # PS 5.1: stderr + 'Stop' wuerde sonst terminierende Fehler ausloesen
    Add-ToolkitLog $LogPath ("Starte {0}: {1} {2}" -f $Label,$FilePath,($Arguments -join ' '))
    try{
        # Fortschrittszeilen (DISM/CHKDSK "[====  39.0%  ]") nur in 10-%-Schritten ausgeben, Leerzeilen danach verwerfen.
        $lastStep=-1;$afterProgress=$false
        & $FilePath @Arguments 2>&1 | ForEach-Object {
            $line=[string]$_
            if($line -match '^\s*\[?[=\s]*(\d{1,3})(?:[.,]\d+)?\s?%[=\s]*\]?\s*$'){
                $step=[int][Math]::Floor([int]$Matches[1]/10);$afterProgress=$true
                if($step -eq $lastStep){return}
                $lastStep=$step;$line=$line.Trim()
            }elseif($afterProgress -and -not $line.Trim()){return}
            else{$afterProgress=$false}
            Write-Host $line
            Write-LogLine $LogPath $line
        }
        $code=[int]$LASTEXITCODE
        Add-ToolkitLog $LogPath ("{0}: Rueckgabecode {1}" -f $Label,$code)
        return $code
    }catch{
        Add-ToolkitLog $LogPath ("FEHLER bei {0}: {1}" -f $Label,$_.Exception.Message)
        return -1   # eigener Wert: 1 ist bei einigen Programmen (z. B. CHKDSK) ein gueltiger Erfolgscode
    }
}

function Invoke-NativeCapture {
    # -Quiet: lange Listen (z. B. DISM /Get-Packages, ~1000 Zeilen) nur bei Fehler ins Protokoll schreiben.
    param([Parameter(Mandatory=$true)][string]$FilePath,[Parameter(Mandatory=$true)][string[]]$Arguments,[Parameter(Mandatory=$true)][string]$Label,[string]$LogPath,[switch]$Quiet)
    $ErrorActionPreference='Continue'   # PS 5.1: stderr + 'Stop' wuerde sonst terminierende Fehler ausloesen
    Write-Host "`n$Label"
    try{$lines=@(& $FilePath @Arguments 2>&1 | ForEach-Object {[string]$_});$code=[int]$LASTEXITCODE}
    catch{throw "$Label konnte nicht gestartet werden: $($_.Exception.Message)"}
    if($Quiet -and $code -eq 0){if($LogPath){Add-ToolkitLog $LogPath ("{0}: {1} Zeilen gelesen (Ausgabe nicht protokolliert)" -f $Label,$lines.Count)}}
    else{foreach($line in $lines){Write-Host $line;Write-LogLine $LogPath $line}}
    if($LogPath){Add-ToolkitLog $LogPath ("{0}: Rueckgabecode {1}" -f $Label,$code)}
    if($code -ne 0){throw "$Label ist mit Rueckgabecode $code fehlgeschlagen."}
    return ,$lines
}

function Add-ReportDetail {
    # Kundentaugliche Eckdaten der laufenden Aufgabe fuer den Abschlussbericht (keine Technikdetails).
    param([Parameter(Mandatory=$true)][string]$Name,[AllowEmptyString()][string]$Value)
    [void]$script:ReportDetails.Add([pscustomobject]@{Name=$Name;Value=$Value})
}

function Save-SessionRecord {
    # Haengt das Ergebnis einer Aufgabe an die Sitzungsdatei an. Darf eine Aufgabe nie scheitern lassen.
    param([string]$TaskId,[string]$Status,[string]$Message,[datetime]$Start)
    try{
        if(-not (Test-Path -LiteralPath $script:SessionDir)){New-Item -ItemType Directory -Path $script:SessionDir -Force | Out-Null}
        $title=$TaskId;if($script:TaskTitles.ContainsKey($TaskId)){$title=$script:TaskTitles[$TaskId]}
        # Technikzeilen: wichtige Zeilen aus dem Aufgabenprotokoll (ohne Zeitstempel), falls die Aufgabe keine eigenen gesammelt hat.
        $tech=@($script:ReportTech.ToArray())
        if(-not $tech.Count -and $script:CurrentTaskLog -and (Test-Path -LiteralPath $script:CurrentTaskLog -PathType Leaf)){
            $tech=@(Get-SharedLogLines $script:CurrentTaskLog | ForEach-Object {[regex]::Replace([string]$_,'^\[\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\]\s*','')} | Where-Object {$_ -match '(?i)REPARATURSTATUS|WARNUNG|FEHLER|Rueckgabecode|SMART: (Gesamtzustand|CrystalDiskInfo)|Sicherungspunkt angelegt|Paketauswahl|Startreparatur \(SrtTrail\)|Wartungszustand|ExecuteState|Robocopy-Codes|Ersatzkopie|Cloud|Betroffene|BCDBoot|Systempartition|zurückgespielt|Zurückgenommen|Registry|Sprachdateien|BOOTREPARATUR|SYSTEMWIEDERHERSTELLUNG|Systemwiederherstellung beendet|Wiederherstellungspunkte' -and $_ -notmatch 'WIM-Index \d+: Rueckgabecode|WIM-Uebersicht|Offline-(Sprache|Edition)|^\s*(Insgesamt|Verzeich\.|Dateien|Bytes|Zeiten|Geschwindigkeit|Total|Dirs|Files|Times|Speed)\s*[: ]|^\s*(Volume|Datenträger|Disk|Partition) +(\d+|###)|Fehlerfre|Healthy|DISKPART'} | Select-Object -First 40)
        }
        $logRel='';$visit=Get-CurrentVisit;if($visit){$logRel=$visit.LogDir}
        $record=[pscustomobject]@{TaskId=$TaskId;Title=$title;Status=$Status;Message=$Message;Start=$Start.ToString('yyyy-MM-dd HH:mm:ss',[Globalization.CultureInfo]::InvariantCulture);End=(Get-Date).ToString('yyyy-MM-dd HH:mm:ss',[Globalization.CultureInfo]::InvariantCulture);Customer=$script:ReportCustomer;Version=$script:ToolkitVersion;Details=@($script:ReportDetails.ToArray());Plain=@($script:ReportPlain.ToArray());Tech=$tech;Plan=@($script:ReportPlan.ToArray());LogDir=$logRel}
        $json=($record | ConvertTo-Json -Compress -Depth 6)+[Environment]::NewLine
        [IO.File]::AppendAllText($script:SessionFile,$json,[Text.UTF8Encoding]::new($false))
        # Zusaetzlich auf der Datenpartition ablegen: nach einem Neustart (z. B. nach der Update-Entfernung) ist X: leer.
        $persist=Get-PersistentSessionFile -Create
        if($persist){[IO.File]::AppendAllText($persist,$json,[Text.UTF8Encoding]::new($false))}
        # Und im Kundenordner: das System-Service-Kit übernimmt die Stick-Aufgaben in seinen Bericht (ein gemeinsamer Bericht, 09.12.2026).
        if($visit -and $visit.VisitDir){try{[IO.File]::AppendAllText((Join-Path $visit.VisitDir 'Stick-Aufgaben.jsonl'),$json,[Text.UTF8Encoding]::new($false))}catch{}}
    }catch{}
}

# ===================== Ablage: <Datenpartition>\Berichte-Logs\<Kunde>\<Termin Datum Uhrzeit Gerät>\{Abschlussbericht_*, Logs_*} =====================
# Pfade werden RELATIV zur Datenpartition gespeichert: im PE können sich Laufwerksbuchstaben von Start zu Start ändern.

function Get-ReportsBase {
    $root=Find-DataDrive
    if(-not $root){$root=Get-ReadyDriveRoots | Where-Object {(Test-BackupTargetRoot $_)} | Select-Object -First 1}
    if(-not $root){$root=[IO.Path]::GetTempPath()}
    return [pscustomobject]@{Root=$root;Base=(Join-Path $root 'Berichte-Logs')}
}

function ConvertTo-FolderName {
    param([string]$Name)
    $n=(([string]$Name) -replace '[\\/:*?"<>|\x00-\x1F]+','_').Trim().Trim('.')
    if($n.Length -gt 60){$n=$n.Substring(0,60).Trim()}
    return $n
}

function Get-OfflineComputerName {
    # Computername des Kunden-Windows (offline aus dessen SYSTEM-Hive), sonst ''.
    # blieb leer -> alle Windows-Kandidaten, eindeutiger Hive-Name, 2 Versuche; Rückfall: Computername aus System.evtx.
    $ErrorActionPreference='Continue'
    foreach($winRoot in @(Get-WindowsDriveCandidates)){
        for($attempt=1;$attempt -le 2;$attempt++){
            $hive='WinLiveCn_'+$PID+'_'+([guid]::NewGuid().ToString('N').Substring(0,6));$loaded=$false;$name=''
            try{
                & (Get-WindowsExe 'reg.exe') load "HKLM\$hive" (Join-Path $winRoot 'Windows\System32\Config\SYSTEM') 2>&1 | Out-Null
                if($LASTEXITCODE -eq 0){
                    $loaded=$true
                    $cs='ControlSet{0:D3}' -f [int](Get-ItemProperty -LiteralPath "HKLM:\$hive\Select" -ErrorAction Stop).Current
                    $name=[string](Get-ItemProperty -LiteralPath "HKLM:\$hive\$cs\Control\ComputerName\ComputerName" -ErrorAction Stop).ComputerName
                }
            }catch{}
            finally{if($loaded){[gc]::Collect();[gc]::WaitForPendingFinalizers();& (Get-WindowsExe 'reg.exe') unload "HKLM\$hive" 2>&1 | Out-Null}}
            if($name){return $name}
            Start-Sleep -Milliseconds 500
        }
        try{$evtx=Join-Path $winRoot 'Windows\System32\winevt\Logs\System.evtx';if(Test-Path -LiteralPath $evtx){$m=[string](@(Get-WinEvent -Path $evtx -MaxEvents 1 -ErrorAction Stop)[0].MachineName);if($m){return ($m -split '\.')[0]}}}catch{}
    }
    return ''
}

function Get-PersistentSessionDir {
    param([switch]$Create)
    try{$dir=Join-Path (Get-ReportsBase).Base '_Sitzung';if($Create -and -not (Test-Path -LiteralPath $dir)){New-Item -ItemType Directory -Path $dir -Force | Out-Null};return $dir}catch{return $null}
}

function Get-PersistentSessionFile {
    # <Datenpartition>\Berichte-Logs\_Sitzung\aufgaben.jsonl (Aufgaben des laufenden Termins, überlebt einen Neustart).
    param([switch]$Create)
    $dir=Get-PersistentSessionDir -Create:$Create;if(-not $dir){return $null}
    return (Join-Path $dir 'aufgaben.jsonl')
}

function Move-PersistentSessionToArchive {
    # Offene Aufgaben (und bei -Visit auch den Termin) nach _Sitzung\Erledigt verschieben.
    param([string]$Suffix='berichtet',[switch]$Visit)
    try{
        $dir=Get-PersistentSessionDir;if(-not $dir -or -not (Test-Path -LiteralPath $dir)){return}
        $archive=Join-Path $dir 'Erledigt';$stamp=Get-Date -Format 'yyyyMMdd_HHmmss'
        $names=@('aufgaben.jsonl');if($Visit){$names+='kunde.json';$names+='empfehlung.json'}
        foreach($n in $names){
            $f=Join-Path $dir $n;if(-not (Test-Path -LiteralPath $f -PathType Leaf)){continue}
            if(-not (Test-Path -LiteralPath $archive)){New-Item -ItemType Directory -Path $archive -Force | Out-Null}
            Move-Item -LiteralPath $f -Destination (Join-Path $archive ('{0}_{1}_{2}' -f $stamp,$Suffix,$n)) -Force
        }
    }catch{}
}

function Save-CurrentVisit {
    param($Visit)
    if(-not (Test-Path -LiteralPath $script:SessionDir)){New-Item -ItemType Directory -Path $script:SessionDir -Force | Out-Null}
    $json=$Visit | ConvertTo-Json -Compress
    [IO.File]::WriteAllText((Join-Path $script:SessionDir 'kunde.json'),$json,[Text.UTF8Encoding]::new($false))
    $dir=Get-PersistentSessionDir -Create;if($dir){[IO.File]::WriteAllText((Join-Path $dir 'kunde.json'),$json,[Text.UTF8Encoding]::new($false))}
}

function Get-CurrentVisit {
    # Laufender Termin mit aktuell aufgelösten Pfaden oder $null.
    try{
        $f=Join-Path $script:SessionDir 'kunde.json';if(-not (Test-Path -LiteralPath $f -PathType Leaf)){return $null}
        $v=[IO.File]::ReadAllText($f,[Text.Encoding]::UTF8) | ConvertFrom-Json
        # Computername beim Anlegen nicht ermittelbar? Einmal je Prozess nachholen und im Termin speichern (Ordnername bleibt).
        if(-not $v.Device -and -not $script:DeviceRetried){$script:DeviceRetried=$true;$n=ConvertTo-FolderName (Get-OfflineComputerName);if($n){$v.Device=$n;Save-CurrentVisit $v}}
        $root=(Get-ReportsBase).Root
        $visitDir=Join-Path $root $v.VisitRel
        foreach($sub in @($v.ReportSub,$v.LogSub)){$p=Join-Path $visitDir $sub;if(-not (Test-Path -LiteralPath $p)){New-Item -ItemType Directory -Path $p -Force | Out-Null}}
        return [pscustomobject]@{Customer=$v.Customer;Device=$v.Device;Started=$v.Started;VisitRel=$v.VisitRel;VisitDir=$visitDir;ReportDir=(Join-Path $visitDir $v.ReportSub);LogDir=(Join-Path $visitDir $v.LogSub)}
    }catch{return $null}
}

function New-CustomerVisit {
    # Legt <Berichte-Logs>\<Kunde>\<Datum_Uhrzeit Gerät>\{Abschlussbericht_<Datum_Uhrzeit>, Logs_<Datum_Uhrzeit>} an.
    param([string]$Customer,[string]$Folder)
    $rb=Get-ReportsBase;$stamp=Get-Date -Format 'yyyy-MM-dd_HH-mm'
    $device=ConvertTo-FolderName (Get-OfflineComputerName)
    $visitName=("$stamp $device").Trim();$visitRel=Join-Path (Join-Path 'Berichte-Logs' $Folder) $visitName
    if(Test-Path -LiteralPath (Join-Path $rb.Root $visitRel)){$stamp=Get-Date -Format 'yyyy-MM-dd_HH-mm-ss';$visitName=("$stamp $device").Trim();$visitRel=Join-Path (Join-Path 'Berichte-Logs' $Folder) $visitName}
    $v=[pscustomobject]@{Customer=$Customer;Device=$device;Started=(Get-Date -Format 'yyyy-MM-dd HH:mm:ss');VisitRel=$visitRel;ReportSub="Abschlussbericht_$stamp";LogSub="Logs_$stamp"}
    foreach($sub in @($v.ReportSub,$v.LogSub)){New-Item -ItemType Directory -Path (Join-Path (Join-Path $rb.Root $visitRel) $sub) -Force | Out-Null}
    Save-CurrentVisit $v
    $script:ReportCustomer=$Customer
    return (Get-CurrentVisit)
}

function Reset-SessionForNewCustomer {
    # Laufenden Termin abschließen (RAM + Stick), damit der nächste Kunde sauber beginnt.
    foreach($n in 'aufgaben.jsonl','bericht_erstellt.txt','kunde.json','empfehlung.json'){$f=Join-Path $script:SessionDir $n;if(Test-Path -LiteralPath $f){Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue}}
    Move-PersistentSessionToArchive 'kunde_gewechselt' -Visit
    $script:ReportCustomer=''
}

function Get-RecentCustomers {
    # Kundenordner unter Berichte-Logs, neuester Termin zuerst (für die Vorschläge in der Kundenabfrage).
    $base=$null;try{$base=(Get-ReportsBase).Base}catch{}
    if(-not $base -or -not (Test-Path -LiteralPath $base -PathType Container)){return @()}
    $list=New-Object 'System.Collections.Generic.List[object]'
    foreach($dir in @(Get-ChildItem -LiteralPath $base -Directory -ErrorAction SilentlyContinue | Where-Object {$_.Name -notlike '_*' -and $_.Name -ne 'Ohne_Termin'})){
        $visits=@(Get-ChildItem -LiteralPath $dir.FullName -Directory -ErrorAction SilentlyContinue | Sort-Object Name)
        $last=if($visits.Count){$visits[-1].Name}else{''}
        $sort=if($last -match '^\d{4}-\d{2}-\d{2}_\d{2}-\d{2}'){$last}else{$dir.LastWriteTime.ToString('yyyy-MM-dd_HH-mm')}
        [void]$list.Add([pscustomobject]@{Name=$dir.Name;Count=$visits.Count;Last=$last;Sort=$sort})
    }
    return @($list.ToArray() | Sort-Object Sort -Descending)
}

function Get-PersistentSessionOffer {
    # Beim Menüstart: offener Termin aus einem früheren PE-Start?
    # Rückgabe: 'ram' (Toolkit nur neu gestartet, Termin läuft), $null (nichts offen) oder Angebot (Visit, Lines, Records).
    try{
        if(Test-Path -LiteralPath (Join-Path $script:SessionDir 'kunde.json') -PathType Leaf){return 'ram'}
        $dir=Get-PersistentSessionDir;if(-not $dir){return $null}
        $visitFile=Join-Path $dir 'kunde.json';$tasksFile=Join-Path $dir 'aufgaben.jsonl'
        $hasVisit=Test-Path -LiteralPath $visitFile -PathType Leaf;$hasTasks=Test-Path -LiteralPath $tasksFile -PathType Leaf
        if(-not $hasVisit -and -not $hasTasks){return $null}
        $v=$null;if($hasVisit){try{$v=[IO.File]::ReadAllText($visitFile,[Text.Encoding]::UTF8) | ConvertFrom-Json}catch{}}
        $lines=@();if($hasTasks){$lines=@([IO.File]::ReadAllLines($tasksFile,[Text.Encoding]::UTF8) | Where-Object {$_.Trim()})}
        $records=@($lines | ForEach-Object {try{$_ | ConvertFrom-Json}catch{}} | Where-Object {$_})
        return [pscustomobject]@{VisitFile=$visitFile;Visit=$v;Lines=$lines;Records=$records}
    }catch{return $null}
}

function Resume-PersistentSession {
    # Offenen Termin übernehmen (Aufgaben + Kunde in den RAM). $true = Kunde/Termin übernommen.
    param($Offer)
    try{
        if(-not (Test-Path -LiteralPath $script:SessionDir)){New-Item -ItemType Directory -Path $script:SessionDir -Force | Out-Null}
        if(@($Offer.Lines).Count){[IO.File]::WriteAllLines($script:SessionFile,[string[]]@($Offer.Lines),[Text.UTF8Encoding]::new($false))}
        # Empfehlung der letzten Analyse (Karte "Empfehlung", Folge-Knöpfe) wiederherstellen.
        $pRec=Join-Path (Split-Path -Parent $Offer.VisitFile) 'empfehlung.json';if(Test-Path -LiteralPath $pRec -PathType Leaf){Copy-Item -LiteralPath $pRec -Destination (Join-Path $script:SessionDir 'empfehlung.json') -Force}
        if($Offer.Visit){Copy-Item -LiteralPath $Offer.VisitFile -Destination (Join-Path $script:SessionDir 'kunde.json') -Force;$script:ReportCustomer=$Offer.Visit.Customer;return $true}
    }catch{}
    return $false
}
function Get-ClockWarning {
    # Im PE gilt die Uhr des Kunden-PCs (BIOS/RTC). Ist sie älter als die neueste Programmdatei des Sticks, geht sie nach
    # (vermutlich leere BIOS-Batterie). Rückgabe: Hinweistext oder $null.
    try{
        $newest=(Get-ChildItem -LiteralPath $script:ToolkitRoot -File -ErrorAction Stop | Measure-Object LastWriteTime -Maximum).Maximum
        $now=Get-Date
        if($newest -and $now -lt $newest.AddDays(-1)){
            return ("Die Uhr dieses PCs steht auf {0:dd.MM.yyyy HH:mm}, der Service-Stick ist aber vom {1:dd.MM.yyyy} – die Uhr geht mindestens {2} Tag(e) nach. Datum/Uhrzeit im BIOS stellen und die BIOS-Batterie (meist CR2032) prüfen/tauschen. Alle Zeitangaben dieses Berichts und der Windows-Protokolle beziehen sich auf die falsche Uhr." -f $now,$newest,[int][Math]::Round(($newest-$now).TotalDays))
        }
    }catch{}
    return $null
}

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

function Get-OfflineSubscriptionSoftware {
    # Offline: SOFTWARE-Hive des Kunden-Windows kurz laden und Zusatzsoftware suchen (nur maschinenweit installierte Programme).
    param([string]$WindowsRoot)
    $hivePath=Join-Path $WindowsRoot 'Windows\System32\config\SOFTWARE'
    if(-not (Test-Path -LiteralPath $hivePath)){return @()}
    $hive='WLS_ABO_'+[guid]::NewGuid().ToString('N').Substring(0,8);$reg=Get-WindowsExe 'reg.exe'
    & $reg load "HKLM\$hive" $hivePath 2>&1 | Out-Null
    if($LASTEXITCODE -ne 0){throw "SOFTWARE-Hive nicht ladbar (reg load Code $LASTEXITCODE)"}
    try{
        $m=[Microsoft.Win32.Registry]::LocalMachine
        $list=@(Get-SubscriptionSoftware -Roots @(@($m,"$hive\Microsoft\Windows\CurrentVersion\Uninstall"),@($m,"$hive\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall")))
        # Vorinstallierte Store-Apps: Paketordner in Program Files\WindowsApps (installierte und für neue Konten bereitgestellte Apps)
        $apps=@();try{$appDir=Join-Path $WindowsRoot 'Program Files\WindowsApps';if([IO.Directory]::Exists($appDir)){$apps=@(Get-StoreAppBloatware -PackageNames @([IO.Directory]::GetDirectories($appDir) | ForEach-Object {[IO.Path]::GetFileName($_)}))}}catch{}
        return @($list+$apps)
    }finally{
        for($i=0;$i -lt 6;$i++){[gc]::Collect();[gc]::WaitForPendingFinalizers();& $reg unload "HKLM\$hive" 2>&1 | Out-Null;if($LASTEXITCODE -eq 0){break};Start-Sleep -Milliseconds 500}
    }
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

function ConvertTo-CustomerFinding {
    # Eindeutiger Befund in verständlichen Worten (für Kunden ohne Technikwissen) zu einer Empfehlung der Analyse, sonst ''.
    param($Rec)
    $t=[string]$Rec.Title;$r=[string]$Rec.Reason
    if($t -match 'Registry zerstört'){return 'Eine zentrale Systemdatei von Windows (die Registrierung) ist stark beschädigt. Windows kann deshalb nicht mehr normal starten.'}
    if($t -match 'Registry' -or $r -match '^Die Windows-Registry'){return ''}
    if($t -match 'SATA-Kabel'){return 'Zwischen Festplatte und Computer sind Übertragungsfehler aufgetreten. Häufig ist ein Kabel oder eine Steckverbindung die Ursache.'}
    if($t -match 'Windows-Umstieg'){if($r -match '^(Windows [^ ]+(?: \d\.\d)?) erhält seit (\S+)'){return ('Auf dem PC läuft {0}. Es erhält seit {1} keine Sicherheitsupdates mehr – für Internet, E-Mail und Online-Banking ist das ein Risiko. Das ist nicht die Ursache des Startproblems.' -f $Matches[1],$Matches[2])};return ''}
    if($t -match 'Windows-Funktionsupdate'){if($r -match 'nicht mehr unterstützt'){return 'Die installierte Windows-11-Version erhält keine Sicherheitsupdates mehr. Das ist nicht die Ursache des Startproblems.'};return ''}
    if($t -match 'Secure-Boot-Zertifikate'){return 'Die Sicherheitszertifikate für den Windows-Start (Secure Boot) sind veraltet. Das verhindert den Start nicht, neue Sicherheitsupdates für den Startvorgang kommen so aber nicht an.'}
    if($t -match 'geschädigte CPU'){return 'Die Abstürze passen zu einem bekannten, vom Hersteller bestätigten Schaden dieser Intel-Prozessorserie. Ob der Prozessor bereits geschädigt ist, klärt ein Belastungstest.'}
    if($t -match 'Intel-Prozessor 13'){return 'Der Prozessor gehört zu einer Intel-Serie mit bekanntem, vom Hersteller bestätigtem Stabilitätsfehler. Ein BIOS-Update schützt ihn vor Schäden.'}
    if($t -match 'bekanntes Startproblem' -and $r -match 'Windows lief zuletzt noch'){return 'Auf dem PC ist ein veralteter Treiber eines älteren Brenn- bzw. Bildbearbeitungsprogramms, der mit den aktuellen Windows-Updates den Start verhindern kann (von Microsoft bestätigter Fehler).'}
    if($t -match 'bekanntes Startproblem'){return 'Ein veralteter Treiber eines älteren Brenn- bzw. Bildbearbeitungsprogramms verhindert mit den aktuellen Windows-Updates den Start (von Microsoft bestätigter Fehler).'}
    if($r -match 'drohenden Ausfall'){return 'Die Festplatte meldet einen drohenden Ausfall. Ihre Daten sind gefährdet.'}
    if($r -match 'SMART: Vorsicht|Auffälligkeiten'){return 'Die Festplatte zeigt erste Verschleißerscheinungen.'}
    if($t -match 'Speicherplatz'){if($r -match 'kann so weder'){return 'Die Festplatte ist fast voll. Windows kann dadurch nicht mehr richtig arbeiten.'};return 'Auf der Festplatte ist nur noch wenig Speicherplatz frei. Das macht Windows und Updates langsamer und unzuverlässiger.'}
    if($r -match 'unvollständiger Update-Vorgang|Update-Vorgang hängt'){return 'Ein Windows-Update wurde nicht vollständig installiert und blockiert den Start.'}
    # Nur die Windows-Startreparatur selbst (FaultyLCU) belegt die Ursache; ein zeitlicher Zusammenhang ist nur ein Verdacht.
    if($r -match 'FaultyLCU|fehlerhaftes kumulatives Update|fehlerhaften kumulativen Update'){return 'Ein fehlerhaftes Windows-Update verhindert den normalen Start.'}
    if($t -match 'Kumulatives Update'){if($r -match 'nur möglich, nicht wahrscheinlich'){return ''};return 'Vermutlich verhindert ein fehlerhaftes Windows-Update den normalen Start.'}
    if($t -match 'Bootreparatur' -or $r -match 'Start-Manager|Startdateien|Startbinär'){return 'Dateien, die Windows zum Starten braucht, sind beschädigt.'}
    if($t -match 'BIOS'){return 'Der Computer findet das Laufwerk mit Windows nicht.'}
    if($t -match 'Hardware prüfen'){return 'Die Abstürze deuten auf ein Hardwareproblem hin (Arbeitsspeicher oder Festplatte).'}
    if($t -match 'Kürzlich installierte Treiber'){return 'Kurz vor dem Problem wurden Gerätetreiber installiert; sie kommen als Ursache in Frage.'}
    if($t -match 'Beschädigte Treiberdateien'){return 'Einzelne Gerätetreiber-Dateien sind beschädigt.'}
    if($t -match 'Treiber'){return 'Ein Gerätetreiber (z. B. Grafik oder Virenschutz) verursacht Abstürze.'}
    if($t -match 'CHKDSK'){return 'Auf der Festplatte wurden Fehler im Dateisystem gefunden.'}
    return ''
}

function ConvertTo-CustomerRepair {
    # Empfohlene Reparatur in verständlichen Worten.
    param($Rec)
    if([string]$Rec.Title -match '^Alternative'){return ''}
    switch([string]$Rec.TaskId){
        'OfflineRepair' {return 'Reparatur der Windows-Systemdateien und der Startdateien'}
        'RemoveUpdate'  {return 'Entfernen des fehlerhaften Windows-Updates'}
        'BootRepair'    {return 'Neuerstellung der Windows-Startdateien'}
        'Backup'        {return 'Sofortige Sicherung Ihrer Daten'}
        'SystemRestore' {return 'Zurücksetzen von Windows auf einen früheren, funktionierenden Stand (Ihre persönlichen Dateien bleiben erhalten)'}
        'DisableDriver' {return 'Deaktivieren des veralteten Treibers; das zugehörige Programm aktualisieren oder deinstallieren'}
    }
    $t=[string]$Rec.Title
    if($t -match '^Alternative|^Kein Startproblem'){return ''}
    if($t -match 'Registry zerstört'){return 'Prüfung von Arbeitsspeicher und Kabeln, danach Neuinstallation von Windows, falls sich die Registrierung nicht wiederherstellen lässt'}
    if($t -match 'SATA-Kabel'){return 'Prüfen bzw. Tauschen des Festplattenkabels'}
    if($t -match 'Secure-Boot-Zertifikate'){return 'Aktualisieren der Secure-Boot-Zertifikate (Windows-Update bzw. BIOS-Update)'}
    if($t -match 'Windows-Umstieg'){return 'Umstieg auf ein aktuelles Windows planen (Windows 11 setzt meist neuere Hardware voraus); bis dahin Daten regelmäßig sichern'}
    if($t -match 'Windows-Funktionsupdate'){return 'Installation des aktuellen Windows-Funktionsupdates, sobald Windows wieder startet'}
    if($t -match 'geschädigte CPU'){return 'BIOS-Update und Belastungstest des Prozessors; bei Bestätigung Austausch über die Herstellergarantie'}
    if($t -match 'Intel-Prozessor 13'){return 'BIOS-Update mit dem Stabilitätsupdate von Intel für den Prozessor'}
    if($t -match 'bekanntes Startproblem'){return 'Deaktivieren des veralteten Treibers; das zugehörige Programm aktualisieren oder deinstallieren'}
    if($t -match '^(Abo-Software|Zusatzsoftware)'){return 'Prüfen, ob die gefundene Zusatzsoftware (Abo-Programme, Werbeprogramme, veraltete Programme) benötigt wird, und Nicht-Benötigtes entfernen'}
    if($t -match 'Systemwiederherstellung'){return 'Zurücksetzen von Windows auf einen früheren, funktionierenden Stand (Ihre persönlichen Dateien bleiben erhalten)'}
    if($t -match 'BIOS'){return 'Prüfung der BIOS-Einstellungen und der Festplatte'}
    if($t -match 'Treiber'){return 'Aktualisieren bzw. Entfernen des fehlerhaften Treibers'}
    if($t -match 'Speicherplatz'){return 'Speicherplatz auf der Festplatte freigeben'}
    if($t -match 'neu starten'){return 'Neustart und Funktionsprüfung'}
    return $t
}

function Get-TaskSteps {
    # Schritt-für-Schritt-Anleitung für den Techniker je Menüaufgabe.
    param([string]$TaskId)
    switch($TaskId){
        'Backup'        {return @('WinLiveStick: „Kundendaten sichern“ – Windows-Laufwerk und ein ANDERES Ziellaufwerk wählen.','Ergebnis prüfen: „Erfolgreich“ bzw. Backup_Fehlerliste.txt im Sicherungsordner.','Bei drohendem Festplattenausfall: KEIN CHKDSK, Festplatte nach der Sicherung tauschen.')}
        'RemoveUpdate'  {return @('Vorher „Kundendaten sichern“.','WinLiveStick: „Kumulatives Update entfernen“ – Sicherungspunkt wird angelegt, offene Update-Vorgänge werden geprüft.','Vorgeschlagenes Paket mit der Install Time abgleichen, ENTFERNEN eingeben.','PC normal von der Festplatte starten, nicht ausschalten.','Startet Windows: System-Service-Kit „Windows Update pausieren“, dann „Windows reparieren“.')}
        'BootRepair'    {return @('WinLiveStick: „Bootreparatur (Startdateien)“ – Sicherungspunkt wird angelegt.','Angezeigte Systempartition und Modus (UEFI/BIOS) prüfen und bestätigen.','PC normal starten und prüfen.')}
        'OfflineRepair' {return @('Vorher „Kundendaten sichern“.','WinLiveStick: „Offline-Windows reparieren“ – Sicherungspunkt; bietet ggf. das Zurücknehmen offener Update-Vorgänge an (danach neu starten).','CHKDSK nur bei gutem SMART-Zustand.','DISM und SFC laufen lassen (30–60 Minuten, nicht abbrechen).','Bootdateien nur neu erstellen, wenn Windows weiterhin nicht startet.','PC normal starten; startet Windows: System-Service-Kit „Windows reparieren“ (DISM online).')}
        'DisableDriver' {return @('WinLiveStick: „Problemtreiber deaktivieren“ (Karte Reparatur) – den angebotenen Treiber wählen; er wird umbenannt (Endung .WinLiveStick-aus), dieselbe Aufgabe macht das auch rückgängig.','PC normal neu starten – Windows sollte wieder starten (der fehlende Treiber wird nur im Ereignisprotokoll vermerkt).','Im laufenden Windows das zugehörige Programm deinstallieren oder aktualisieren (bei PxHlpa64.sys: Roxio/Sonic/Corel-Brennsoftware bzw. alte Photoshop Elements, Treiber ab 3.1.17) und Windows Update vollständig ausführen (ab KB5135566 vom 08.12.2026 behoben).','Danach System-Service-Kit „Treiber prüfen“ bzw. „Programme aktualisieren“.')}
        'RestorePoint'  {return @('WinLiveStick: „Sicherungspunkt zurückspielen“ (Karte Wiederherstellung), passenden Punkt wählen, ZURUECKSPIELEN eingeben.','PC normal starten und prüfen.')}
        'SystemRestore' {return @('Vorher „Kundendaten sichern“.','WinLiveStick: „Systemwiederherstellung (Windows)“ (Karte Wiederherstellung) – Sicherungspunkt wird angelegt, die Windows-Systemwiederherstellung startet offline.','„Anderen Wiederherstellungspunkt auswählen“, Punkt VOR dem letzten erfolgreichen Start wählen (Datum steht im Fenster), optional „Nach betroffenen Programmen suchen“.','„Fertig stellen“ und abwarten (15–30 Minuten), nicht abbrechen; Ergebnis im Toolkit bestätigen.','PC normal starten; startet Windows: System-Service-Kit „Windows Update pausieren“, dann „Windows reparieren“.','Scheitert sie: älteren Punkt wählen, über WinRE des Kunden-PCs versuchen oder Virenschutz im abgesicherten Modus deinstallieren.')}
    }
    return @()
}

function Get-ManualSteps {
    # Schritte für Empfehlungen ohne eigene Menüaufgabe.
    param([string]$Title)
    if($Title -match 'Registry zerstört'){return @('Zuerst „Kundendaten sichern“ (auch weitere Laufwerke, Ziel nicht auf den eingebauten Datenträgern).','Rückkehrwege prüfen: Wiederherstellungspunkte, vollständige SYSTEM-Datei in Windows\System32\config\RegBack, älterer Sicherungspunkt des WinLiveStick. Ein heute angelegter Sicherungspunkt enthält den Schaden bereits.','Arbeitsspeicher testen (MemTest86, mindestens 1 Durchlauf), SATA-Kabel tauschen, SMART prüfen – vor der Neuinstallation.','Lizenz klären, Windows neu installieren, Daten zurückspielen.')}
    if($Title -match 'SATA-Kabel'){return @('PC ausschalten, SATA-Kabel tauschen (Notebook: Steckverbindung bzw. Flachkabel prüfen), möglichst anderen Anschluss verwenden.','CRC-Wert notieren (CrystalDiskInfo, Zeile C7) und nach einigen Tagen vergleichen: steigt er nicht weiter, ist das Problem behoben.')}
    if($Title -match 'Systemwiederherstellung'){return @('Vorher „Kundendaten sichern“.','Startet Windows abgesichert: Win+R → rstrui → „Anderen Wiederherstellungspunkt auswählen“. Sonst: WinRE → Problembehandlung → Erweiterte Optionen → Systemwiederherstellung.','Punkt VOR dem genannten Datum wählen, optional „Nach betroffenen Programmen suchen“.','„Fertig stellen“, Neustart abwarten (15–30 Minuten), nicht ausschalten.','Scheitert es: Virenschutz (z. B. Bitdefender) im abgesicherten Modus deinstallieren und erneut versuchen.')}
    if($Title -match '^Kein Startproblem'){return @('PC normal von der Festplatte starten und prüfen.','Startet Windows: System-Service-Kit „Systemdiagnose“ bzw. „Routine-Wartung“.','Startet Windows doch nicht: WinLiveStick „Offline-Windows reparieren“ bzw. „Bootreparatur“.')}
    if($Title -match '^(Abo-Software|Zusatzsoftware)'){return @('Mit dem Kunden klären, was davon gewollt ist. Abo-Programme: Abbuchungen (Konto/Kreditkarte) prüfen – Deinstallieren kündigt das Abo NICHT, Kündigung im Kundenkonto des Anbieters.','Nicht Gewolltes entfernen: Virenschutz mit dem Herstellertool (MCPR für McAfee, Norton Remove and Reinstall, Avast Clear/AVG Clear, ESET Uninstaller, kavremover, G DATA AV-Cleaner, Bitdefender Uninstall Tool), sonst Einstellungen > Apps; danach Neustart.','Sobald Windows läuft: AdwCleaner ausführen (Reste von Werbeprogrammen, Browser-Einstellungen, geplante Aufgaben); Browser-Erweiterungen und Startseite/Suchmaschine prüfen.','Windows-Sicherheit öffnen: Viren- & Bedrohungsschutz, Echtzeit- und Manipulationsschutz aktiv.','Bloatware/Testversionen (Werbe-Apps, Herstellerbeigaben): im laufenden Windows unter Einstellungen > Apps entfernen bzw. mit dem System-Service-Kit prüfen; Treiber-/Support-Werkzeuge des Herstellers (Vantage, HP Support Assistant, MyASUS, SupportAssist) behalten.')}
    if($Title -match 'Secure-Boot-Zertifikate'){return @('Erst das Startproblem lösen; danach im laufenden Windows Windows Update vollständig ausführen und zweimal neu starten (Microsoft verteilt die Zertifikate schrittweise).','Kontrolle mit dem System-Service-Kit: „Windows-Systemdiagnose“ (Zeile Secure Boot) bzw. Registry SecureBoot\Servicing\UEFICA2023Status = Updated.','Von Hand anstoßen laut Microsoft-Anleitung (Wert dort prüfen): AvailableUpdates = 0x5944 unter HKLM\SYSTEM\CurrentControlSet\Control\SecureBoot, Aufgabe \Microsoft\Windows\PI\Secure-Boot-Update starten, zweimal neu starten. BitLocker-Wiederherstellungsschlüssel bereithalten.','Lehnt die Firmware das Update ab: BIOS des Herstellers aktualisieren.')}
    if($Title -match 'Windows-Umstieg'){return @('Erst das Startproblem lösen und Daten sichern („Kundendaten sichern“).','Mit dem Kunden klären: neuer PC oder Neuinstallation von Windows 11 auf diesem Gerät (Prozessor/TPM 2.0/UEFI prüfen; nicht unterstützte Hardware nur mit Einschränkungen).','Lizenz klären (Windows 7/8 berechtigt nicht zu Windows 11), Programme und Zugangsdaten vorher erfassen.','Bis zum Umstieg: kein Online-Banking auf dem Gerät, Browser mit eigener Update-Versorgung nutzen, Daten regelmäßig sichern.')}
    if($Title -match 'Windows-Funktionsupdate'){return @('Erst das Startproblem lösen.','Im laufenden Windows: Einstellungen > Windows Update – Funktionsupdate auf die aktuelle Version (25H2 oder neuer) installieren; von 24H2 aus genügt ein kleines Aktivierungspaket mit einem Neustart.','Wird nichts angeboten bzw. älter als 24H2: vorher Daten sichern, dann Windows-11-Installationsassistent bzw. aktuelle ISO (setup.exe, „Dateien und Apps behalten“).','Kontrolle: System-Service-Kit „Systemdiagnose“ – Zeile „Windows-Version … Sicherheitsupdates bis …“.')}
    if($Title -match 'geschädigte CPU'){return @('Gerät/Mainboard ermitteln (Berichtskopf), BIOS mit Intel-Mikrocode 0x12F (oder neuer) einspielen, danach „Intel Default Settings“, XMP testweise aus.','Arbeitsspeicher ausschließen: MemTest86 (mindestens 1 Durchlauf).','Startet Windows: Belastungstest mit Fehlererkennung 30–60 min (y-cruncher, zusätzlich Prime95 Small FFTs; HeavyLoad genügt nicht). Startet es nicht: zuerst Windows reparieren bzw. die CPU in einem Testsystem prüfen.','Rechenfehler, neue WHEA-Ereignisse oder weitere Abstürze -> CPU geschädigt: Garantie über Händler bzw. Intel (um 2 Jahre verlängert; Kaufbeleg und CPU-Seriennummer bereithalten).')}
    if($Title -match 'Intel-Prozessor 13'){return @('Mainboard/Gerät ermitteln (Berichtskopf), aktuelles BIOS beim Hersteller laden – in den Versionshinweisen nach Intel-Mikrocode 0x12F (bzw. 0x3A) suchen.','BIOS aktualisieren (Netzteil/Akku angeschlossen, nicht unterbrechen), danach im BIOS „Intel Default Settings“ bzw. das Standardprofil wählen, nicht übertakten.','Kontrolle in Windows: System-Service-Kit „Windows-Systemdiagnose“ zeigt den Mikrocode.','Bleiben Abstürze/WHEA-Fehler danach bestehen: CPU kann bereits geschädigt sein -> Garantie über Händler/Intel (um 2 Jahre verlängert).')}
    if($Title -match 'bekanntes Startproblem'){return @('WinLiveStick: „Problemtreiber deaktivieren“ (Karte Reparatur) – benennt den Treiber um (rückgängig machbar über dieselbe Aufgabe). Von Hand: ren <Windows-Laufwerk>:\Windows\System32\drivers\PxHlpa64.sys PxHlpa64.sys.old (BitLocker: vorher entsperren).','PC normal neu starten – Windows sollte wieder starten (der fehlende Treiber wird nur im Ereignisprotokoll vermerkt).','Im laufenden Windows das zugehörige Programm (Roxio/Sonic/Corel-Brennsoftware, alte Photoshop Elements) deinstallieren oder auf eine Version mit PxHlpa64.sys ab 3.1.17 aktualisieren und Windows Update vollständig ausführen (ab KB5135566 vom 08.12.2026 hat Microsoft den Fehler behoben).','Danach System-Service-Kit „Startprobleme analysieren“ bzw. „Treiber prüfen“: kein Treiber unter 3.1.17 mehr vorhanden.')}
    if($Title -match 'BIOS'){return @('BIOS/UEFI öffnen: SATA-/NVMe-Modus (AHCI/RAID/Intel VMD) prüfen – wurde er geändert oder ein BIOS-Update eingespielt?','Datenträger im BIOS sichtbar? Sonst Kabel/Steckplatz bzw. Datenträger prüfen.','Danach „Bootreparatur“ bzw. „Offline-Windows reparieren“.')}
    if($Title -match 'als Absturzursache'){return @('Treiberdatei und Zuordnung im Befund ablesen (Details: BlueScreenView im Programmordner).','Windows abgesichert starten (WinRE > Problembehandlung > Starteinstellungen > 4).','Grafik: DDU; Virenschutz: Entfernungstool des Herstellers; sonst Geräte-Manager > Treiber zurücksetzen bzw. Gerät inkl. Treiber deinstallieren.','Normal starten; danach System-Service-Kit „Treiber prüfen“.')}
    if($Title -match 'Kürzlich installierte Treiber'){return @('Windows abgesichert starten.','Geräte-Manager: betroffenes Gerät > Treiber > „Vorheriger Treiber“ bzw. Gerät inkl. Treiber deinstallieren.','Alternativ „Systemwiederherstellung (Windows)“ auf einen Punkt vor der Installation.','Normal starten; danach System-Service-Kit „Treiber prüfen“.')}
    if($Title -match 'Beschädigte Treiberdateien'){return @('Kundendaten sichern; SMART prüfen (beschädigte Dateien können auf einen Datenträgerdefekt hindeuten).','Windows abgesichert starten, zugehöriges Programm bzw. Treiber deinstallieren und neu installieren.','Danach System-Service-Kit „Treiber prüfen“ und „Windows reparieren“.')}
    if($Title -match 'Treiber'){return @('Windows abgesichert starten.','Zuletzt installierte Treiber/Programme (Grafik, Virenschutz, WLAN) deinstallieren bzw. zurücksetzen.','Normal starten; Bluescreen-Code und „Fehlerhafte Komponente (….sys)“ notieren, falls er wieder auftritt.')}
    if($Title -match 'Hardware'){return @('Kundendaten sichern.','Speichertest (z. B. MemTest86) und Datenträgertest (SMART/CrystalDiskInfo).','Defekte Komponente tauschen, danach „Offline-Windows reparieren“.')}
    if($Title -match 'Speicherplatz'){return @('Daten sichern und große Dateien auslagern.','Startet Windows: System-Service-Kit „Bereinigung (Temp & Caches)“ (Komponentenspeicher, Update-Cache, Browser-Caches).')}
    if($Title -match 'neu starten'){return @('PC normal von der Festplatte starten, laufende Update-Vorgänge abschließen lassen (nicht ausschalten).','Startet Windows nicht: erneut „Startproblem analysieren“.')}
    return @()
}

function Get-SessionRecords {
    # Aufrufer immer mit @(...) umschliessen; KEIN ",$array" zurueckgeben (sonst wird @ zu einem Array im Array).
    if(-not (Test-Path -LiteralPath $script:SessionFile -PathType Leaf)){return}
    $list=New-Object 'System.Collections.Generic.List[object]'
    foreach($line in [IO.File]::ReadAllLines($script:SessionFile,[Text.Encoding]::UTF8)){if($line.Trim()){try{[void]$list.Add(($line | ConvertFrom-Json))}catch{}}}
    return $list.ToArray()
}

function ConvertTo-HtmlText {param([AllowNull()][object]$Text) return [System.Net.WebUtility]::HtmlEncode([string]$Text)}

function ConvertTo-ReportDate {
    # Zeitstempel aus der Sitzungsdatei sprachunabhaengig lesen.
    param([AllowNull()][object]$Value)
    if($Value -is [datetime]){return $Value}
    $parsed=[datetime]::MinValue
    if([datetime]::TryParseExact([string]$Value,'yyyy-MM-dd HH:mm:ss',[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::None,[ref]$parsed)){return $parsed}
    if([datetime]::TryParse([string]$Value,[ref]$parsed)){return $parsed}
    return (Get-Date)
}

function Get-ReportHardwareInfo {
    # Ausstattung für den Berichtskopf – ohne WMI-Abhängigkeit (im PE unzuverlässig):
    # Gerät/Mainboard/CPU aus HKLM\HARDWARE (vom PE für die echte Hardware angelegt), RAM per kernel32,
    # Datenträger per IOCTL, Windows/Computername/Grafikkarte aus der Registry des Kunden-Windows.
    $ErrorActionPreference='Continue'
    $info=[ordered]@{Computer='';Device='Nicht ermittelt';Windows='Nicht ermittelt';CPU='Nicht ermittelt';Mainboard='Nicht ermittelt';RAM='Nicht ermittelt';Graphics='Nicht ermittelt';Drives='Nicht ermittelt'}
    try{
        $bios=Get-ItemProperty -LiteralPath 'HKLM:\HARDWARE\DESCRIPTION\System\BIOS' -ErrorAction Stop
        $vendor=([string]$bios.SystemManufacturer).Trim();$product=([string]$bios.SystemProductName).Trim();$family=([string]$bios.SystemFamily).Trim()
        $isNotebook=[bool](Get-ChildItem -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Enum\ACPI' -ErrorAction SilentlyContinue | Where-Object {$_.PSChildName -like 'PNP0C0A*'})   # Akku vorhanden
        $name=@($vendor,$(if($family -and $family -notmatch '(?i)to be filled|default'){$family}),$product) | Where-Object {$_} | Select-Object -Unique
        $info.Device=('{0} – {1}' -f $(if($isNotebook){'Notebook'}else{'Desktop/Workstation'}),($name -join ' '))
        $board=@(([string]$bios.BaseBoardManufacturer).Trim(),([string]$bios.BaseBoardProduct).Trim()) | Where-Object {$_}
        $info.Mainboard=('{0}{1}' -f ($board -join ' – '),$(if($bios.BIOSVersion){' · BIOS '+([string]$bios.BIOSVersion).Trim()+$(if($bios.BIOSReleaseDate){' ('+$bios.BIOSReleaseDate+')'})}))
    }catch{}
    try{
        $cpuKeys=@(Get-ChildItem -LiteralPath 'HKLM:\HARDWARE\DESCRIPTION\System\CentralProcessor' -ErrorAction Stop)
        $cpuName=([string](Get-ItemProperty -LiteralPath $cpuKeys[0].PSPath -ErrorAction Stop).ProcessorNameString) -replace '\s+',' '
        $info.CPU=('{0} ({1} Threads)' -f $cpuName.Trim(),$cpuKeys.Count)
    }catch{}
    try{
        if(-not ('WinLiveMemory' -as [type])){Add-Type -TypeDefinition 'using System; using System.Runtime.InteropServices; public static class WinLiveMemory { [DllImport("kernel32.dll")] public static extern bool GetPhysicallyInstalledSystemMemory(out ulong kb); }'}
        $kb=[uint64]0;if([WinLiveMemory]::GetPhysicallyInstalledSystemMemory([ref]$kb)){$info.RAM=('{0:N0} GB' -f ($kb/1MB))}
        try{   # Hersteller/Takt nur, wenn WMI im PE antwortet
            $mem=@(Get-CimInstance Win32_PhysicalMemory -OperationTimeoutSec 5 -ErrorAction Stop)
            $makers=@($mem | ForEach-Object {([string]$_.Manufacturer).Trim()} | Where-Object {$_ -and $_ -notmatch '^(Unknown|Not Specified|0+)$'} | Select-Object -Unique)
            $speed=@($mem | ForEach-Object {if($_.ConfiguredClockSpeed){$_.ConfiguredClockSpeed}else{$_.Speed}} | Where-Object {$_} | Select-Object -Unique)
            $info.RAM=(@($info.RAM)+@($(if($makers.Count){$makers -join ', '}))+@($(if($speed.Count){($speed -join '/')+' MHz'})) | Where-Object {$_}) -join ' · '
        }catch{}
    }catch{}
    try{
        Initialize-WinLiveDisk
        # Nur im Gerät verbaute Datenträger: Service-Stick, USB-Sticks/-Platten, Speicherkarten und RAM-Disk/virtuelle Platten weglassen.
        # Ausnahme: Liegt das Kunden-Windows selbst auf einer USB-Platte (Adapter), wird diese aufgeführt.
        $stickDisk=-1;$data=Find-DataDrive;if($data){$loc=[WinLiveDisk]::GetVolumeLocation($data.Substring(0,1));if($loc -and $loc.Split('|')[1] -ne '-1'){$stickDisk=[int]$loc.Split('|')[0]}}
        $pmDisk=-1;if($script:ToolkitRoot){$loc=[WinLiveDisk]::GetVolumeLocation($script:ToolkitRoot.Substring(0,1));if($loc -and $loc.Split('|')[1] -ne '-1'){$pmDisk=[int]$loc.Split('|')[0]}}
        $winDisk=-1;$firstWin=@(Get-WindowsDriveCandidates) | Select-Object -First 1;if($firstWin){$loc=[WinLiveDisk]::GetVolumeLocation(([string]$firstWin).Substring(0,1));if($loc -and $loc.Split('|')[1] -ne '-1'){$winDisk=[int]$loc.Split('|')[0]}}
        $ramDisk=-1;foreach($rd in [IO.DriveInfo]::GetDrives()){try{if($rd.IsReady -and $rd.VolumeLabel -match '(?i)^ramdisk$'){$loc=[WinLiveDisk]::GetVolumeLocation($rd.Name.Substring(0,1));if($loc -and $loc.Split('|')[1] -ne '-1'){$ramDisk=[int]$loc.Split('|')[0]}}}catch{}}
        $lines=New-Object 'System.Collections.Generic.List[string]'
        for($d=0;$d -lt 16;$d++){
            $model=[WinLiveDisk]::GetModel($d);if(-not $model){continue}
            $parts=$model.Split('|');$bus=$parts[1]
            # PhoenixPE-RAM-Disk (Arsenal Image Mounter) meldet z. B. Bustyp 6 (Fibre Channel) -> auch über Bustyp/Modell ausschließen.
            if($d -ne $winDisk -and ($bus -like 'Virtuell*' -or $bus -in 'USB','SD','MMC','1394','Fibre Channel','iSCSI' -or $parts[0] -match '(?i)virtual|ramdisk|arsenal|imdisk' -or $d -eq $stickDisk -or $d -eq $pmDisk -or $d -eq $ramDisk)){continue}
            $size=[WinLiveDisk]::GetSizeBytes($d)
            $kind=if($bus -eq 'NVMe'){'SSD (NVMe)'}elseif($parts[0] -match '(?i)\bSSD\b'){'SSD'}elseif($parts[0] -match '(?i)\bHDD\b|Hard Disk'){'HDD'}else{$bus}
            [void]$lines.Add(('{0} · {1} · {2}{3}' -f $(if($size -gt 0){'{0:N0} GB' -f ($size/1GB)}else{'Größe ?'}),$kind,$parts[0],$(if($bus -in 'USB','SD'){' (extern angeschlossen, Windows-Laufwerk)'})))
        }
        if($lines.Count){$info.Drives=$lines -join "`n"}
    }catch{}
    # Kunden-Windows: Version, Computername, Grafikkarte(n)
    $winRoot=@(Get-WindowsDriveCandidates) | Select-Object -First 1
    if($winRoot){
        try{$t=Get-OfflineWindowsMetadata -WindowsRoot $winRoot -LogPath $null;$en=switch($t.Edition){'Core'{'Home'}'CoreN'{'Home N'}'Professional'{'Pro'}'ProfessionalN'{'Pro N'}default{[string]$t.Edition}};$info.Windows=('{0} {1}{2} (Build {3}.{4})' -f $t.Family,$en,$(if($t.Version){' – Version '+$t.Version}),$t.Build,$t.Revision)}catch{}
        $hive='WinLiveRep_'+$PID;$loaded=$false
        try{
            & (Get-WindowsExe 'reg.exe') load "HKLM\$hive" (Join-Path $winRoot 'Windows\System32\Config\SYSTEM') 2>&1 | Out-Null
            if($LASTEXITCODE -eq 0){
                $loaded=$true
                $current=[int](Get-ItemProperty -LiteralPath "HKLM:\$hive\Select" -ErrorAction Stop).Current;$cs='ControlSet{0:D3}' -f $current
                try{$info.Computer=[string](Get-ItemProperty -LiteralPath "HKLM:\$hive\$cs\Control\ComputerName\ComputerName" -ErrorAction Stop).ComputerName}catch{}
                $gpus=@(Get-ChildItem -LiteralPath "HKLM:\$hive\$cs\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}" -ErrorAction SilentlyContinue | Where-Object {$_.PSChildName -match '^\d{4}$'} | ForEach-Object {$dd=(Get-ItemProperty -LiteralPath $_.PSPath -ErrorAction SilentlyContinue).DriverDesc;if($dd -is [byte[]]){$dd=[Text.Encoding]::Unicode.GetString($dd)};([string]$dd).Trim([char]0).Trim()} | Where-Object {$_ -and $_ -notmatch '(?i)Basic Display|Standard-VGA|Remote Display|Mirage|Parsec|Virtual Display|Indirect Display|Virtual Monitor|TeamViewer|AnyDesk|RustDesk|Splashtop|Chrome Remote'} | Select-Object -Unique)
                if($gpus.Count){$info.Graphics=$gpus -join "`n"}
            }
        }catch{}
        finally{if($loaded){[gc]::Collect();[gc]::WaitForPendingFinalizers();& (Get-WindowsExe 'reg.exe') unload "HKLM\$hive" 2>&1 | Out-Null}}
    }
    return [pscustomobject]$info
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
    $hasLastRun = @($all | ForEach-Object { $_.Plain } | Where-Object { [string]$_ -match '^Windows lief zuletzt am' }).Count -gt 0
    foreach ($r in $all) {
        foreach ($p in @($r.Plain)) {
            $p = [string]$p
            if ($hasLastRun -and $p -match '^Windows startet seit dem') { continue }
            if ($p -like 'Folgende Zusatzsoftware wurde entfernt*') { continue }
            if ($r.Source -eq 'Kit' -and $p -notmatch $historic -and (& $supersededBy $r)) { continue }            if (& $runsLater $r) { $p = $p -replace 'und startet seitdem nicht mehr normal', 'und startete danach nicht mehr normal' -replace '^Windows startet seit dem (\S+) nicht mehr normal', 'Windows startete ab dem $1 nicht mehr normal' -replace 'verhindert den normalen Start', 'verhinderte den normalen Start' }
            & $add $p
        }
    }
    if ($swRemoved.Count) { & $add ('Folgende Zusatzsoftware wurde entfernt: {0}.' -f ($swRemoved -join ', ')) }
    if ($plain.Contains('Beschädigte Windows-Systemdateien wurden gefunden und repariert.')) { [void]$plain.Remove('Einige Windows-Systemdateien sind beschädigt.') }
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
    [void]$b.AppendLine('<h1>Abschlussbericht Computer-Service</h1><table class="meta">')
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

function ConvertTo-CustomerWarning {
    # Technische Empfehlungen (DISM-Befehle) auf Seite 1 kundentauglich; der Technikerteil zeigt den Originaltext.
    param([string]$Text)
    if($Text -match 'Komponentenspeicher' -and $Text -match 'DISM'){return 'Im Windows-Komponentenspeicher (Reserve für Updates) sind ältere Dateien beschädigt. Start und Betrieb von Windows sind dadurch nicht beeinträchtigt; wir bereinigen das im laufenden Windows mit Internetverbindung.'}
    return $Text
}

function New-SessionReport {
    # Erstellt den kundentauglichen Abschlussbericht (HTML, druckfertig) im Ordner <Datenpartition>\Berichte.
    # Rueckgabe: Pfad der Datei oder $null.
    param([string]$Customer,[string]$Remark)
    $records=@(Get-SessionRecords)
    if(-not $records.Count){return $null}
    $visit=Get-CurrentVisit
    if($visit){$dir=$visit.ReportDir}else{$dir=Join-Path (Get-ReportsBase).Base 'Ohne_Termin'}
    if(-not (Test-Path -LiteralPath $dir)){New-Item -ItemType Directory -Path $dir -Force | Out-Null}
    $safe=(($Customer -replace '[^\p{L}\p{N}.-]+','_').Trim('_','.'));if(-not $safe){$safe='Kunde'}   # z. B. "Müller <4711>" -> "Müller_4711"
    $file=Join-Path $dir ('Bericht_{0}_{1}.html' -f $safe,(Get-Date -Format 'yyyy-MM-dd_HHmm'))
    $h={param($t) ConvertTo-HtmlText $t}
    $head=''
    $headFile=Join-Path $script:ToolkitRoot 'Bericht-Kopf.txt'
    if(Test-Path -LiteralPath $headFile -PathType Leaf){$head=((Get-Content -LiteralPath $headFile -Encoding UTF8 | ForEach-Object {& $h $_}) -join '<br>')}
    $sb=New-Object Text.StringBuilder
    [void]$sb.Append(@'
<!DOCTYPE html><html lang="de"><head><meta charset="utf-8"><title>Einzelbericht</title>
<style>
 @page{size:A4;margin:16mm}
 body{font-family:"Segoe UI",Arial,sans-serif;font-size:10.5pt;color:#1a1a1a;max-width:180mm;margin:auto}
 h1{font-size:18pt;margin:0 0 2mm 0;color:#0047ab} h2{font-size:12pt;margin:4mm 0 1.5mm 0;border-bottom:1px solid #9bb3d6;padding-bottom:1mm}
 .kopf{font-size:9.5pt;color:#444;margin-bottom:4mm} table{border-collapse:collapse;width:100%} td{padding:1.2mm 2mm;vertical-align:top;border-bottom:1px solid #e3e8ef}
 td.n{width:45mm;color:#555} .ok{color:#0a7a2f;font-weight:600} .warn{color:#a15c00;font-weight:600} .err{color:#b00020;font-weight:600}
 .meta td{border:none;padding:0.6mm 2mm} .hinweis{background:#f4f7fb;border-left:3px solid #0047ab;padding:2mm 3mm;margin-top:2mm}

 .fuss{margin-top:5mm;font-size:8.5pt;color:#777} @media print{.noprint{display:none}}
 .letterhead{display:block;width:140mm;max-width:100%;height:auto;margin:0 0 3mm}
 ul.kunde{margin:1mm 0 0 5mm;padding:0} ul.kunde li{margin:1mm 0;font-size:11pt} table.arbeit td{padding:1.2mm 2mm} .zeit{color:#666;font-size:9pt;font-weight:normal}
 .tech{page-break-before:always;break-before:page} h3{font-size:11pt;margin:4mm 0 1mm 0;color:#0047ab} table.det td{font-size:9.5pt} ul.mono{font-family:Consolas,monospace;font-size:8.3pt;color:#333;margin:1.5mm 0 0 5mm;padding:0} ol.plan>li{margin:2mm 0} .grund{color:#444;font-size:9.5pt}
 table.hw{font-size:9.5pt;line-height:1.3} table.hw th,table.hw td{padding:0.9mm 1.8mm;border:1px solid #ccd5df;text-align:left;vertical-align:top} table.hw th{background:#edf3fa;width:24mm;white-space:nowrap;font-weight:600}
</style></head><body>
<p class="noprint" style="background:#fff7d6;padding:2mm 3mm;border:1px solid #e0c96a">Zum Drucken: Strg+P (oder als PDF speichern).</p>
'@)
    # Briefkopf (gleiches Bild wie im System-Service-Kit), darunter optional Bericht-Kopf.txt
    $logo=Join-Path $script:ToolkitRoot 'Briefkopf.png'
    if(Test-Path -LiteralPath $logo -PathType Leaf){try{[void]$sb.Append(('<img class="letterhead" alt="Briefkopf" src="data:image/png;base64,{0}">' -f [Convert]::ToBase64String([IO.File]::ReadAllBytes($logo))))}catch{}}
    if($head){[void]$sb.Append("<div class=`"kopf`">$head</div>")}
    [void]$sb.Append('<h1>Einzelbericht Computer-Service</h1><table class="meta">')
    [void]$sb.Append(("<tr><td class=`"n`">Kunde / Auftrag</td><td><b>{0}</b></td></tr>" -f (& $h $Customer)))
    [void]$sb.Append(("<tr><td class=`"n`">Datum</td><td>{0}</td></tr>" -f (Get-Date -Format 'dd.MM.yyyy')))
    $first=ConvertTo-ReportDate $records[0].Start;$last=ConvertTo-ReportDate $records[-1].End
    # Über mehrere Tage (z. B. 02.12. 16:36 – 03.12. 09:41) mit Datum, sonst nur Uhrzeiten.
    $timeText=if($first.Date -ne $last.Date){'{0:dd.MM.} {0:HH:mm} Uhr – {1:dd.MM.} {1:HH:mm} Uhr' -f $first,$last}else{'{0:HH:mm} – {1:HH:mm} Uhr' -f $first,$last}
    [void]$sb.Append(("<tr><td class=`"n`">Bearbeitungszeit</td><td>{0}</td></tr>" -f $timeText))
    $hwInfo=$null;try{$hwInfo=Get-ReportHardwareInfo}catch{}
    if($hwInfo -and $hwInfo.Computer){[void]$sb.Append(("<tr><td class=`"n`">Computer</td><td>{0}</td></tr>" -f (& $h $hwInfo.Computer)))}
    [void]$sb.Append('</table>')
    if($hwInfo){
        # Kompakt: zwei Angaben pro Zeile, Festplatten über die volle Breite (ein Datenträger pro Zeile) – wie im System-Service-Kit.
        $hw={param($v) (ConvertTo-HtmlText $v) -replace "`r?`n",'<br>'}
        [void]$sb.Append('<h2>System- und Hardwareausstattung</h2><table class="hw"><tbody>')
        foreach($pair in @(@('Gerät',$hwInfo.Device,'Windows',$hwInfo.Windows),@('CPU',$hwInfo.CPU,'Mainboard',$hwInfo.Mainboard),@('RAM',$hwInfo.RAM,'Grafikkarte(n)',$hwInfo.Graphics))){
            [void]$sb.Append(('<tr><th>{0}</th><td>{1}</td><th>{2}</th><td>{3}</td></tr>' -f (& $hw $pair[0]),(& $hw $pair[1]),(& $hw $pair[2]),(& $hw $pair[3])))
        }
        [void]$sb.Append(('<tr><th>Festplatte(n)</th><td colspan="3">{0}</td></tr></tbody></table>' -f (& $hw $hwInfo.Drives)))
    }
    # ==================== Seite 1: für den Kunden – kurz, verständlich, nur eindeutige Befunde ====================
    $plainList=New-Object 'System.Collections.Generic.List[string]'
    # Fast gleiche Sätze nur einmal (z. B. aus Analyse und Reparatur): Satzanfang vergleichen.
    $addPlain={param($t) if(-not $t){return};$k=$t.TrimEnd('.');if(@($plainList | Where-Object {$_.StartsWith($k) -or $t.StartsWith($_.TrimEnd('.'))}).Count){return};[void]$plainList.Add($t)}
    # Startbefund nur einmal: "lief zuletzt am … ohne Neustart" (genauer) schlägt "startet seit dem letzten erfolgreichen Start" (beide Sätze standen untereinander).
    $lastRunText=$null
    foreach($r in $records){foreach($d in @($r.Details)){if($d -and [string]$d.Name -eq 'Befund beim Start' -and [string]$d.Value -match 'lief Windows ohne Neustart bis (\d{2}\.\d{2}\.\d{4})'){$lastRunText='Windows lief zuletzt am {0} und startet seitdem nicht mehr normal.' -f $Matches[1]}}}
    if($lastRunText){& $addPlain $lastRunText}
    foreach($r in $records){
        foreach($p in @($r.Plain)){if($lastRunText -and [string]$p -match '^Windows (startet seit dem|lief zuletzt am)'){continue};& $addPlain ([string]$p)}
        foreach($d in @($r.Details)){
            if(-not $d -or -not $d.Name){continue};$v=[string]$d.Value
            switch([string]$d.Name){
                'Festplattenzustand (SMART)' {if($v -match '^Schlecht'){& $addPlain 'Die Festplatte meldet einen drohenden Ausfall. Ihre Daten sind gefährdet.'}elseif($v -match '^Vorsicht'){& $addPlain 'Die Festplatte zeigt erste Verschleißerscheinungen.'}}
                'Befund beim Start' {if($lastRunText){}elseif($v -match 'letzter erfolgreicher Start:\s*(\d{2}\.\d{2}\.\d{4})'){& $addPlain ("Windows startet seit dem {0} nicht mehr normal." -f $Matches[1])}}
                'Ermittelte Fehlerursache' {if($v -match 'kumulatives Windows-Update'){& $addPlain 'Ein fehlerhaftes Windows-Update verhindert den normalen Start.'}}
                'Bluescreens' {if($v -match '^(\d+)\s' -and [int]$Matches[1] -gt 1){& $addPlain 'Windows ist mehrfach mit einem Bluescreen abgestürzt.'}else{& $addPlain 'Windows ist mit einem Bluescreen abgestürzt.'}}
                'Unvollständiger Update-Vorgang' {& $addPlain 'Ein Windows-Update wurde nicht vollständig installiert.'}
                'Dateisystemprüfung (CHKDSK)' {if($v -match '^Behoben'){& $addPlain 'Auf der Festplatte wurden Fehler im Dateisystem gefunden und behoben (häufige Ursache: PC ausgeschaltet, ohne Windows herunterzufahren).'}}
                'Vollständigkeit' {if($v -match '^Achtung'){& $addPlain 'Einige Dateien konnten nicht gesichert werden (Liste liegt vor).'}}
            }
        }
    }
    if(Get-ClockWarning){& $addPlain 'Die eingebaute Uhr des Computers geht falsch – vermutlich ist die Batterie auf der Hauptplatine leer.'}
    $main=Get-FinalMainCause -Records $records
    if($main){foreach($p in @($plainList | Where-Object {$_ -match '^Ein veralteter Treiber'})){[void]$plainList.Remove($p)};[void]$sb.Append((ConvertTo-FinalMainCauseHtml $main))}
    [void]$sb.Append('<h2>Was wir festgestellt haben</h2>')
    if($plainList.Count){[void]$sb.Append('<ul class="kunde">');foreach($p in $plainList){[void]$sb.Append(("<li>{0}</li>" -f (& $h $p)))};[void]$sb.Append('</ul>')}
    else{[void]$sb.Append('<p>Es wurden keine eindeutigen Fehler festgestellt.</p>')}
    # Weitere Hinweise (nicht kritisch): Zusatzsoftware (Abo, Optimierer, PUP, veraltet) (gleiche Texte wie im System-Service-Kit)
    $aboLog=@(foreach($r in $records){foreach($d in @($r.Details)){if($d -and [string]$d.Name -in 'Zusatzsoftware','Abo-Software'){foreach($part in ([string]$d.Value -split ';\s*')){if($part){'HINWEIS Zusatzsoftware: '+$part}}}}}) -join "`r`n"
    $extraNotes=@(Get-SubscriptionCustomerNotes $aboLog)
    if($extraNotes.Count){[void]$sb.Append('<h2>Weitere Hinweise (nicht kritisch)</h2><ul class="kunde">');foreach($p in $extraNotes){[void]$sb.Append(("<li>{0}</li>" -f (& $h $p)))};[void]$sb.Append('</ul>')}
    [void]$sb.Append('<h2>Was wir gemacht haben</h2><table class="arbeit">')
    $warnings=New-Object 'System.Collections.Generic.List[string]'
    foreach($r in $records){
        $cls='ok';$text='Erfolgreich abgeschlossen'
        if($r.Status -eq 'Abgebrochen'){$cls='warn';$text='Abgebrochen – keine Änderungen'}elseif($r.Status -eq 'Fehler'){$cls='err';$text='Nicht erfolgreich'}
        if([string]$r.TaskId -eq 'Backup' -and [string]$r.Status -in 'Fehler','Abgebrochen' -and -not @($r.Tech|Where-Object{$_}).Count -and -not @($r.Details|Where-Object{$_}).Count){$cls='neutral';$text='Keine Sicherung angelegt'}
        elseif([string]$r.Status -notin 'Fehler','Abgebrochen' -and @($r.Details | Where-Object {$_ -and [string]$_.Value -cmatch '^Hinweis'}).Count){$cls='warn';$text='Abgeschlossen mit Hinweis'}
        $title=if($r.TaskId -eq 'Diagnose'){'Fehleranalyse (Startproblem)'}else{[string]$r.Title}
        [void]$sb.Append(("<tr><td>{0} <span class=`"zeit`">({1:dd.MM. HH:mm} Uhr)</span></td><td class=`"{2}`">{3}</td></tr>" -f (& $h $title),(ConvertTo-ReportDate $r.Start),$cls,$text))
        foreach($d in @($r.Details)){if($d -and $d.Name -eq 'Empfehlung'){$w=ConvertTo-CustomerWarning ([string]$d.Value);if($w -and -not $warnings.Contains($w)){[void]$warnings.Add($w)}}}
    }
    [void]$sb.Append('</table>')
    $clockWarning=Get-ClockWarning
    if($clockWarning){[void]$warnings.Add($clockWarning)}
    $diag=@($records | Where-Object {@($_.Plan).Count}) | Select-Object -Last 1
    # Was nach der Analyse in dieser Sitzung schon erfolgreich erledigt wurde, nicht noch einmal empfehlen (
    # "Entfernen des fehlerhaften Windows-Updates" stand als Empfehlung, obwohl es 3 Minuten später erledigt war).
    $doneTasks=@();if($diag){$diagEnd=ConvertTo-ReportDate $diag.End;$doneTasks=@($records | Where-Object {$_.Status -eq 'Erfolgreich' -and $_.TaskId -and $_.TaskId -ne 'Diagnose' -and (ConvertTo-ReportDate $_.Start) -ge $diagEnd} | ForEach-Object {[string]$_.TaskId} | Select-Object -Unique)}
    $repairs=@();if($diag){$repairs=@(@($diag.Plan) | Where-Object {-not ($_.TaskId -and $doneTasks -contains [string]$_.TaskId)} | ForEach-Object {[string]$_.Plain} | Where-Object {$_} | Select-Object -Unique | Select-Object -First 2)}
    if($repairs.Count -or $warnings.Count){
        [void]$sb.Append('<h2>Unsere Empfehlung</h2>')
        if($repairs.Count){[void]$sb.Append('<ul class="kunde">');foreach($p in $repairs){[void]$sb.Append(("<li><b>{0}</b></li>" -f (& $h $p)))};[void]$sb.Append('</ul>')}
        foreach($w2 in $warnings){[void]$sb.Append(("<div class=`"hinweis`">{0}</div>" -f (& $h $w2)))}
    }
    if($Remark){[void]$sb.Append(("<h2>Bemerkung</h2><p>{0}</p>" -f ((& $h $Remark) -replace "`r?`n",'<br>')))}
    [void]$sb.Append('<p class="fuss">Technische Einzelheiten stehen im Technikerteil auf der folgenden Seite.</p>')

    # ==================== Ab neuer A4-Seite: Technikerteil – Detailbefunde und Schritt-für-Schritt-Plan ====================
    $visitInfo=Get-CurrentVisit
    [void]$sb.Append('<div class="tech"><h1>Technikerteil</h1><table class="meta">')
    [void]$sb.Append(("<tr><td class=`"n`">Kunde / Gerät</td><td>{0}{1}</td></tr>" -f (& $h $Customer),$(if($hwInfo -and $hwInfo.Computer){' · '+(& $h $hwInfo.Computer)})))
    if($visitInfo){[void]$sb.Append(("<tr><td class=`"n`">Ablageordner</td><td>{0}</td></tr><tr><td class=`"n`">Protokolle</td><td>{1}</td></tr>" -f (& $h $visitInfo.VisitDir),(& $h $visitInfo.LogDir)))}
    [void]$sb.Append('</table><h2>Detaillierte Befunde</h2>')
    foreach($r in $records){
        $statusText=switch([string]$r.Status){'Erfolgreich'{'Erfolgreich'}'Abgebrochen'{'Abgebrochen'}'Fehler'{'FEHLER'}default{[string]$r.Status}}
        [void]$sb.Append(("<h3>{0} <span class=`"zeit`">({1:dd.MM. HH:mm}–{2:HH:mm} Uhr, {3})</span></h3>" -f (& $h $r.Title),(ConvertTo-ReportDate $r.Start),(ConvertTo-ReportDate $r.End),(& $h $statusText)))
        $rows=@($r.Details | Where-Object {$_ -and $_.Name -and ($_.Name -ne 'Empfehlung' -or (ConvertTo-CustomerWarning ([string]$_.Value)) -ne [string]$_.Value)})
        if($rows.Count){[void]$sb.Append('<table class="det">');foreach($d in $rows){$vcls='';if($d.Value -cmatch '^(FEHLER|Schlecht|Nicht erfolgreich)'){$vcls=' class="err"'}elseif($d.Value -cmatch '^(Vorsicht|Achtung|Hinweis)'){$vcls=' class="warn"'};[void]$sb.Append(("<tr><td class=`"n`">{0}</td><td{1}>{2}</td></tr>" -f (& $h $d.Name),$vcls,(& $h $d.Value)))};[void]$sb.Append('</table>')}
        if($r.Status -eq 'Fehler' -and $r.Message){[void]$sb.Append(("<p class=`"err`">Fehlermeldung: {0}</p>" -f (& $h $r.Message)))}
        $tech=@($r.Tech | Where-Object {$_})
        if($tech.Count){[void]$sb.Append('<ul class="mono">');foreach($l in $tech){[void]$sb.Append(("<li>{0}</li>" -f (& $h $l)))};[void]$sb.Append('</ul>')}
    }
    [void]$sb.Append('<h2>Schritt-für-Schritt-Plan</h2>')
    if($diag){
        [void]$sb.Append('<ol class="plan">')
        foreach($p in @($diag.Plan)){
            $doneMark=if($p.TaskId -and $doneTasks -contains [string]$p.TaskId){' <span class="ok">– in dieser Sitzung erledigt</span>'}else{''}
            [void]$sb.Append(("<li><b>{0}</b>{2}<br><span class=`"grund`">{1}</span>" -f (& $h $p.Title),((& $h $p.Reason) -replace "`r?`n",'<br>'),$doneMark))
            $steps=@($p.Steps | Where-Object {$_});if($steps.Count){[void]$sb.Append('<ol type="a">');foreach($st in $steps){[void]$sb.Append(("<li>{0}</li>" -f (& $h $st)))};[void]$sb.Append('</ol>')}
            [void]$sb.Append('</li>')
        }
        [void]$sb.Append('</ol>')
        $after=@($records | Where-Object {(ConvertTo-ReportDate $_.Start) -gt (ConvertTo-ReportDate $diag.End)})
        if($after.Count){[void]$sb.Append(("<p class=`"grund`">Nach der Analyse bereits ausgeführt: {0}.</p>" -f (& $h ((@($after | ForEach-Object {'{0} ({1})' -f $_.Title,$_.Status})) -join ', '))))}
    }elseif($warnings.Count){[void]$sb.Append('<ol class="plan">');foreach($w2 in $warnings){[void]$sb.Append(("<li>{0}</li>" -f (& $h $w2)))};[void]$sb.Append('</ol>')}
    else{[void]$sb.Append('<p>Keine weiteren Schritte erforderlich. Für eine gezielte Empfehlung vorher „Startproblem analysieren“ ausführen.</p>')}
    [void]$sb.Append(("<p class=`"fuss`">Erstellt mit WinLiveStick v{0}.</p></div></body></html>" -f $script:ToolkitVersion))
    [IO.File]::WriteAllText($file,$sb.ToString(),[Text.UTF8Encoding]::new($true))
    try{[IO.File]::WriteAllText((Join-Path $script:SessionDir 'bericht_erstellt.txt'),[string]$records.Count)}catch{}
    Move-PersistentSessionToArchive 'berichtet'
    return $file
}

function Test-SessionReportPending {
    # $true, wenn seit dem letzten Bericht neue Aufgaben gelaufen sind.
    $count=@(Get-SessionRecords).Count
    if(-not $count){return $false}
    $done=0;$marker=Join-Path $script:SessionDir 'bericht_erstellt.txt'
    if(Test-Path -LiteralPath $marker){[void][int]::TryParse(([IO.File]::ReadAllText($marker)).Trim(),[ref]$done)}
    return ($count -gt $done)
}

function Open-ReportFile {
    param([string]$Path)
    # Zuerst Firefox direkt (PhoenixPE), erst danach die Dateizuordnung.
    $candidates=@()
    # PhoenixPE: X:\Program Files\Firefox\firefox.exe (die.html-Zuordnung zeigt dort ins Leere; im VM-Test belegt).
    foreach($pf in @($env:ProgramFiles,${env:ProgramFiles(x86)},'X:\Program Files')){if($pf){$candidates+=(Join-Path $pf 'Firefox\firefox.exe');$candidates+=(Join-Path $pf 'Mozilla Firefox\firefox.exe')}}
    foreach($c in $candidates){if($c -and (Test-Path -LiteralPath $c -PathType Leaf)){try{Start-Process -FilePath $c -ArgumentList ('"{0}"' -f $Path) -ErrorAction Stop;return $true}catch{}}}
    try{Start-Process -FilePath $Path -ErrorAction Stop;return $true}catch{}
    return $false
}

function Invoke-WithOemConsole {
    # Der Worker steht auf UTF-8. diskpart schreibt in der OEM-Codepage (de-DE: 850),
    # chkdsk bei umgeleiteter Ausgabe dagegen in der ANSI-Codepage (de-DE: 1252; im VM-Test belegt: ä = 0xE4).
    # Fuer diese Aufrufe voruebergehend umstellen, sonst erscheinen Umlaute als Ersatzzeichen.
    param([Parameter(Mandatory=$true)][scriptblock]$Script,[switch]$Ansi)
    $old=[Console]::OutputEncoding
    $textInfo=[Globalization.CultureInfo]::CurrentCulture.TextInfo
    $codePage=$textInfo.OEMCodePage;if($Ansi){$codePage=$textInfo.ANSICodePage}
    try{[Console]::OutputEncoding=[Text.Encoding]::GetEncoding($codePage)}catch{}
    try{& $Script}finally{try{[Console]::OutputEncoding=$old}catch{}}
}

function Write-LogLine {
    param([string]$Path,[string]$Text)
    if(-not $Path){return}
    # Neue Protokolle mit UTF-8-BOM beginnen, damit auch aeltere Editoren die Umlaute richtig anzeigen.
    try{if(-not [IO.File]::Exists($Path)){[IO.File]::WriteAllBytes($Path,[byte[]](0xEF,0xBB,0xBF))}}catch{}
    try{[IO.File]::AppendAllText($Path,$Text+[Environment]::NewLine,[Text.UTF8Encoding]::new($false))}catch{}
}

function New-WorkLogDir {
    # Arbeitsprotokolle liegen im RAM (X:), damit CHKDSK /F auf dem Kundenlaufwerk sie nicht stoert.
    param([Parameter(Mandatory=$true)][string]$Name)
    $dir=Join-Path (Join-Path ([IO.Path]::GetTempPath()) 'WinLiveLogs') ('{0}_{1}' -f $Name,(Get-Date -Format 'yyyyMMdd_HHmmss'))
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    return $dir
}

function Find-DataDrive {
    $names=@('install_win10.esd','install_win10.wim','install_win11.wim','install_win11.esd','install.esd','install.wim')
    foreach($driveRoot in (Get-ReadyDriveRoots)){
        foreach($n in $names){if(Test-Path -LiteralPath (Join-Path $driveRoot (Join-Path 'sources' $n)) -PathType Leaf){return $driveRoot}}
    }
    return $null
}

function Save-LogsToDataDrive {
    # Protokolle in den Logs-Ordner des laufenden Termins (Berichte-Logs\<Kunde>\<Termin>\Logs_*), sonst wie früher nach WinRE_Logs.
    param([string]$LogDir,[string]$DataRoot)
    if(-not $LogDir){return $null}
    try{
        $visit=Get-CurrentVisit
        if($visit){$dest=Join-Path $visit.LogDir (Split-Path -Leaf $LogDir)}
        elseif($DataRoot){$dest=Join-Path (Join-Path $DataRoot 'WinRE_Logs') (Split-Path -Leaf $LogDir)}
        else{return $null}
        New-Item -ItemType Directory -Path $dest -Force -ErrorAction Stop | Out-Null
        Copy-Item -Path (Join-Path $LogDir '*') -Destination $dest -Recurse -Force -ErrorAction Stop
        return $dest
    }catch{
        Write-Host ('WARNUNG: Protokolle konnten nicht auf den Stick kopiert werden: {0}' -f $_.Exception.Message) -ForegroundColor Yellow
        return $null
    }
}

function Test-IsWinPE {
    return (Test-Path -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\MiniNT')
}

function Get-ReadyDriveRoots {
    $roots=@()
    try{foreach($drive in [IO.DriveInfo]::GetDrives()){if($drive.IsReady -and $drive.Name -match '^[A-Z]:\\$'){$roots+=([string]$drive.Name)}}}catch{}
    if(-not $roots.Count){foreach($letter in [char[]]([char]'C'..[char]'Z')){$root="$letter`:\";if(Test-Path -LiteralPath $root -PathType Container){$roots+=$root}}}
    if(Test-IsWinPE){$roots=@($roots | Where-Object {$_.TrimEnd('\') -ine $env:SystemDrive})}   # PE-RAM-Disk (X:) nie anbieten
    return @($roots | Sort-Object -Unique)
}

function Format-DriveList {
    param([string[]]$Roots)
    foreach($root in $Roots){
        $label='';$size='';$type=''
        try{
            $drive=New-Object -TypeName IO.DriveInfo -ArgumentList $root
            $label=$drive.VolumeLabel;$type=[string]$drive.DriveType
            if($drive.IsReady){$size='{0:N1} GB frei von {1:N1} GB' -f ($drive.AvailableFreeSpace/1GB),($drive.TotalSize/1GB)}
        }catch{}
        $text=('  {0} {1}' -f $root,$label).TrimEnd()
        Write-Host ('{0} [{1}] - {2}' -f $text,$type,$size)
    }
}

function Get-DriveChoiceItem {
    # Auswahlzeile für ein Laufwerk: Buchstabe + Bezeichnung, Größe/Typ, bei Windows-Laufwerken letzte Nutzung und Benutzerprofile.
    param([string]$Root,$DataRoot)
    $letter=$Root.TrimEnd('\');$label='';$size='';$type=''
    try{
        $drive=New-Object -TypeName IO.DriveInfo -ArgumentList $Root
        $label=$drive.VolumeLabel
        $type=switch([string]$drive.DriveType){'Fixed'{'Festplatte/SSD'}'Removable'{'Wechseldatenträger'}'Network'{'Netzlaufwerk'}'CDRom'{'CD/DVD'}default{[string]$drive.DriveType}}
        if($drive.IsReady){$size='{0:N1} GB frei von {1:N1} GB' -f ($drive.AvailableFreeSpace/1GB),($drive.TotalSize/1GB);$type=('{0}, {1}' -f $type,$drive.DriveFormat)}
    }catch{}
    $parts=@($size,$type | Where-Object {$_})
    $badge='';$badgeKind='grey'
    $hive=Join-Path $Root 'Windows\System32\Config\SYSTEM'
    # Nur lesen, nie scheitern (gesperrte/verweigerte Ordner liefern sonst eine Ausnahme und brechen die Aufgabe ab).
    $isWindows=$false;try{$isWindows=[IO.File]::Exists($hive)}catch{}
    if($isWindows){
        $badge='Windows';$badgeKind='green'
        try{$parts+=('Windows zuletzt benutzt {0:dd.MM.yyyy HH:mm}' -f [IO.File]::GetLastWriteTime($hive))}catch{}
    }
    $users=@();try{$users=@(Get-ChildItem -LiteralPath (Join-Path $Root 'Users') -Directory -Force -ErrorAction SilentlyContinue | Where-Object {$_.Name -notin @('Public','Default','Default User','All Users','defaultuser0','Öffentlich') -and -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint)} | ForEach-Object Name)}catch{}
    if($users.Count){$parts+=('Benutzer: {0}' -f (($users | Select-Object -First 5) -join ', '))}
    if($DataRoot -and $Root.TrimEnd('\') -ieq ([string]$DataRoot).TrimEnd('\')){$badge='Stick';$badgeKind='grey'}
    return @{Title=('{0}  {1}' -f $letter,$label).Trim();Sub=($parts -join ' · ');Short=('{0} {1}' -f $letter,$label).Trim();Badge=$badge;BadgeKind=$badgeKind}
}

function Read-DriveLetter {
    # Laufwerksauswahl per Klick im Aufgabenfenster (früher Buchstabe eintippen). Rückgabe "X:\".
    param([string]$Prompt,[string[]]$AllowedRoots,[string]$Default='',[string]$Nav='Laufwerk')
    $roots=@($AllowedRoots | Where-Object {$_} | ForEach-Object {$_.TrimEnd('\').Substring(0,1).ToUpperInvariant()+':\'})
    if(-not $roots.Count){throw 'Laufwerksauswahl abgebrochen.'}
    $dataRoot=$null;try{$dataRoot=Find-DataDrive}catch{}
    $items=@($roots | ForEach-Object {Get-DriveChoiceItem -Root $_ -DataRoot $dataRoot})
    $suggest=0
    if($Default){for($i=0;$i -lt $roots.Count;$i++){if($roots[$i].Substring(0,1) -ieq $Default.Substring(0,1)){$suggest=$i}}}
    $index=Read-TaskChoice -Prompt $Prompt -Title 'Laufwerk auswählen' -Items $items -Default $suggest -Nav $Nav
    if($index -lt 0 -or $index -ge $roots.Count){throw 'Laufwerksauswahl abgebrochen.'}
    Write-Host ('Gewählt: {0}' -f $items[$index].Title)
    return $roots[$index]
}

function Get-WindowsDriveCandidates {
    # [IO.File]::Exists statt Test-Path: gesperrte Hive-Dateien (laufendes Windows) werfen sonst "Zugriff verweigert".
    return @(Get-ReadyDriveRoots | Where-Object {try{[IO.File]::Exists((Join-Path $_ 'Windows\System32\Config\SYSTEM'))}catch{$false}})
}

function Get-WindowsFamily {
    param([string]$Build)
    $number=0
    if([int]::TryParse($Build,[ref]$number)){
        if($number -ge 22000){return 'Windows 11'}
        if($number -ge 10240 -and $number -le 19045){return 'Windows 10'}
        # Ältere Windows-Versionen (Windows 7 Pro, Build 7601)
        if($number -eq 9600){return 'Windows 8.1'}
        if($number -eq 9200){return 'Windows 8'}
        if($number -ge 7600 -and $number -le 7601){return 'Windows 7'}
        if($number -ge 6000 -and $number -le 6003){return 'Windows Vista'}
    }
    return 'Windows (Version nicht sicher erkannt)'
}

function Get-BackupProfileCandidates {
    return @(Get-ReadyDriveRoots | Where-Object {try{[IO.Directory]::Exists((Join-Path $_ 'Users'))}catch{$false}})
}

function Test-BackupTargetRoot {
    # Keine CD/DVD (schreibgeschuetzt, z.B. gebootete ISO) und keine RAM-Disk (Daten weg nach Neustart).
    param([string]$Root)
    try{
        $drive=New-Object -TypeName IO.DriveInfo -ArgumentList $Root
        if($drive.DriveType -eq [IO.DriveType]::CDRom -or $drive.DriveType -eq [IO.DriveType]::Ram){return $false}
        if([string]$drive.VolumeLabel -match '(?i)^ram ?(disk|drive)$'){return $false}
    }catch{}
    return $true
}

function Get-LockedBitLockerVolumes {
    # Durch BitLocker gesperrte Laufwerke laut manage-bde (de/en): Buchstabe und ID des Wiederherstellungskennworts.
    $exe=Join-Path $env:WINDIR 'System32\manage-bde.exe'
    if(-not (Test-Path -LiteralPath $exe -PathType Leaf)){return @()}
    $ErrorActionPreference='Continue'
    $out=@(Invoke-WithOemConsole {& $exe -status 2>&1 | ForEach-Object {[string]$_}})
    $result=@();$current=''
    foreach($line in $out){
        if($line -match '^\s*(Volume|Volumen)\s+([A-Z]):'){$current=$Matches[2];continue}
        if($current -and $line -match '(?i)(Lock Status|Sperrstatus)\s*:\s*(Locked|Gesperrt)'){
            $keyId='';$prot=@(Invoke-WithOemConsole {& $exe -protectors -get ($current+':') -Type RecoveryPassword 2>&1 | ForEach-Object {[string]$_}})
            foreach($p in $prot){if($p -match '\{([0-9A-Fa-f]{8})-[0-9A-Fa-f-]{27}\}'){$keyId=$Matches[1].ToUpperInvariant();break}}
            $result+=[pscustomobject]@{Letter=$current;KeyId=$keyId};$current=''
        }
    }
    return $result
}

function Invoke-BitLockerUnlock {
    # Bietet für jedes gesperrte Laufwerk die Eingabe des Wiederherstellungsschlüssels an (48 Ziffern) und entsperrt es.
    # Der Schlüssel wird NICHT protokolliert. Rückgabe: $true, wenn mindestens ein Laufwerk entsperrt wurde.
    $locked=@(Get-LockedBitLockerVolumes)
    if(-not $locked.Count){return $false}
    $exe=Join-Path $env:WINDIR 'System32\manage-bde.exe';$unlocked=$false
    $note={param($text) Write-Host $text -ForegroundColor Yellow;if($script:CurrentTaskLog){try{Add-ToolkitLog $script:CurrentTaskLog $text}catch{}}}
    foreach($v in $locked){
        & $note ("BitLocker: Laufwerk {0}: ist gesperrt{1}." -f $v.Letter,$(if($v.KeyId){' (Schlüssel-ID beginnt mit '+$v.KeyId+')'}else{''}))
        for($attempt=1;$attempt -le 3;$attempt++){
            $prompt=("Laufwerk {0}: ist mit BitLocker gesperrt. Wiederherstellungsschlüssel eingeben (48 Ziffern){1}. Zu finden im Microsoft-Konto des Kunden (aka.ms/myrecoverykey), auf dem Ausdruck oder beim Administrator der Firma. Abbrechen = Laufwerk überspringen." -f $v.Letter,$(if($v.KeyId){'; Schlüssel-ID beginnt mit '+$v.KeyId}else{''}))
            $entry=Read-TaskInput -Prompt $prompt -Title 'BitLocker entsperren' -Nav 'BitLocker' -Secret
            if($null -eq $entry -or -not $entry.Trim()){& $note ("BitLocker: Laufwerk {0}: nicht entsperrt (übersprungen)." -f $v.Letter);break}
            $digits=($entry -replace '\D','')
            if($digits.Length -ne 48){Write-Host ('Der Schlüssel hat {0} statt 48 Ziffern.' -f $digits.Length) -ForegroundColor Yellow;continue}
            $key=(0..7 | ForEach-Object {$digits.Substring($_*6,6)}) -join '-'
            $ErrorActionPreference='Continue'
            [void](Invoke-WithOemConsole {& $exe -unlock ($v.Letter+':') -RecoveryPassword $key 2>&1 | ForEach-Object {[string]$_}})
            $code=$LASTEXITCODE;$key=$null;$digits=$null;$entry=$null
            if($code -eq 0 -and -not @(Get-LockedBitLockerVolumes | Where-Object {$_.Letter -eq $v.Letter}).Count){& $note ("BitLocker: Laufwerk {0}: entsperrt." -f $v.Letter);$unlocked=$true;break}
            & $note ("BitLocker: Laufwerk {0}: Schlüssel abgelehnt (Versuch {1} von 3)." -f $v.Letter,$attempt)
        }
    }
    return $unlocked
}

function Add-BitLockerHint {
    param([string]$Message)
    $ErrorActionPreference='Continue'
    try{
        $exe=Join-Path $env:WINDIR 'System32\manage-bde.exe'
        if(Test-Path -LiteralPath $exe -PathType Leaf){
            $out=@(& $exe -status 2>&1 | ForEach-Object {[string]$_})
            if(@($out | Where-Object {[regex]::IsMatch($_,'(?i)(Lock Status|Sperrstatus)\s*:\s*(Locked|Gesperrt)')}).Count -gt 0){
                return ($Message+' Mindestens ein Laufwerk ist durch BitLocker gesperrt. Entsperren mit: manage-bde -unlock <Laufwerk>: -RecoveryPassword <Wiederherstellungsschluessel>')
            }
        }
    }catch{}
    return $Message
}

function Initialize-Log {
    param([string]$Path,[string]$Description)
    $script:CurrentTaskLog=$Path
    $parent=Split-Path -Parent $Path
    if(-not (Test-Path -LiteralPath $parent -PathType Container)){New-Item -ItemType Directory -Path $parent -Force | Out-Null}
    if(Test-Path -LiteralPath $Path -PathType Leaf){[IO.File]::AppendAllText($Path,([Environment]::NewLine+'==================== neuer Lauf ===================='+[Environment]::NewLine),[Text.UTF8Encoding]::new($false))}
    Add-ToolkitLog $Path ("{0} [WinLiveStick v{1}]" -f $Description,$script:ToolkitVersion)
}

function Invoke-RobocopyTree {
    param([string]$Source,[string]$Destination,[string]$LogPath,[string[]]$FileMasks,[string[]]$ExcludeDirs)
    $ErrorActionPreference='Continue'
    if(-not (Test-Path -LiteralPath $Source -PathType Container)){Add-ToolkitLog $LogPath "Ordner fehlt; uebersprungen: $Source";return $true}
    if(-not (Test-Path -LiteralPath $Destination -PathType Container)){New-Item -ItemType Directory -Path $Destination -Force | Out-Null}
    $robocopy=Get-WindowsExe 'robocopy.exe'
    $argList=@($Source,$Destination)
    if($FileMasks -and $FileMasks.Count){$argList+=$FileMasks}else{$argList+='*'}
    $excludeList=@('$RECYCLE.BIN','System Volume Information')
    if($ExcludeDirs){$excludeList+=$ExcludeDirs}
    $argList+=@('/E','/ZB','/R:1','/W:2','/MT:8','/XJ','/XD')
    $argList+=$excludeList
    # Kein /LOG+: Robocopy schreibt dort in der ANSI/OEM-Codepage (Umlaute kaputt). Die Ausgabe wird selbst als UTF-8 protokolliert.
    $argList+=@('/XF','desktop.ini','thumbs.db','NTUSER.DAT*','ntuser.ini','/NP','/NFL')
    Add-ToolkitLog $LogPath "Kopiere: $Source -> $Destination"
    # Ausgabe ins Fortschrittsfenster und Protokoll leiten (nicht in den Rueckgabewert) und fehlgeschlagene Dateien merken.
    # Robocopy schreibt bei umgeleiteter Ausgabe in der OEM-Codepage (am PC belegt) -> sonst werden Umlaute in Dateinamen zu U+FFFD.
    Invoke-WithOemConsole {
        & $robocopy @argList 2>&1 | ForEach-Object {
            $text=[string]$_
            Write-Host $text
            Write-LogLine $LogPath $text
            # Achtung: eine LEERE ArrayList ist in PowerShell $false -> ausdruecklich auf $null pruefen.
            if($null -ne $script:RobocopyFailures){
                $fm=[regex]::Match($text,'(\d+) \(0x[0-9A-Fa-f]{8}\)\s+.*?([A-Za-z]:\\.+?)\s*$')
                if($fm.Success){[void]$script:RobocopyFailures.Add([pscustomobject]@{Code=$fm.Groups[1].Value;Path=$fm.Groups[2].Value;SourceRoot=$Source;DestRoot=$Destination})}
            }
        }
    }
    $code=[int]$LASTEXITCODE
    Add-ToolkitLog $LogPath "Robocopy-Code $code fuer $Source (Codes 0-7 gelten als erfolgreich)."
    if($code -ge 8 -and $null -ne $script:RobocopyFailedRuns){[void]$script:RobocopyFailedRuns.Add([pscustomobject]@{Source=$Source;Code=$code})}
    return ($code -lt 8)
}

function Initialize-WinLiveFileType {
    if('WinLiveFile' -as [type]){return}
    Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.IO;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;
public static class WinLiveFile
{
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern SafeFileHandle CreateFile(string lpFileName, uint dwDesiredAccess, uint dwShareMode, IntPtr lpSecurityAttributes, uint dwCreationDisposition, uint dwFlagsAndAttributes, IntPtr hTemplateFile);
    // Oeffnet die Datei selbst statt ihres Reparse-Ziels (FILE_FLAG_OPEN_REPARSE_POINT | FILE_FLAG_BACKUP_SEMANTICS).
    // Im PE fehlt der Cloud-Filter (cldflt.sys); lokal vorhandene Cloud-Dateien (OneDrive, HiDrive Next u. a.) sind so trotzdem lesbar.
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

# Cloud-Ordner direkt im Benutzerverzeichnis (gleiche Liste wie im System-Service-Kit): Muster -> Dienst.
$script:CloudFolderPatterns=@(
    @('OneDrive*','OneDrive'),@('Dropbox*','Dropbox'),@('Google Drive*','Google Drive'),@('GoogleDrive*','Google Drive'),@('My Drive','Google Drive'),
    @('iCloudDrive','iCloud'),@('iCloud Drive','iCloud'),@('iCloudPhotos','iCloud'),@('iCloud Photos','iCloud'),@('MEGA','MEGA'),@('MEGAsync*','MEGA'),
    @('Nextcloud*','Nextcloud'),@('ownCloud*','ownCloud'),@('pCloud*','pCloud'),@('Box','Box'),@('Box Sync','Box'),@('HiDrive*','HiDrive'),
    @('MagentaCLOUD*','MagentaCLOUD'),@('Tresorit*','Tresorit'),@('Creative Cloud Files*','Adobe Creative Cloud'),@('SynologyDrive*','Synology Drive'),
    @('Proton Drive*','Proton Drive'),@('Seafile*','Seafile'),@('Sync','Sync.com'),@('WEB.DE*','WEB.DE Online-Speicher'),@('GMX*','GMX Cloud')
)
# Von Windows angelegte Ordner im Benutzerverzeichnis (keine "eigenen Ordner"; die Standardordner laufen separat).
$script:ProfileSystemFolders=@('AppData','Application Data','Anwendungsdaten','Contacts','Kontakte','Cookies','Desktop','Documents','Eigene Dateien','My Documents',
    'Downloads','Favorites','Favoriten','Links','Local Settings','Lokale Einstellungen','Music','Pictures','Videos','NetHood','Netzwerkumgebung','PrintHood',
    'Druckumgebung','Recent','Zuletzt verwendet','Saved Games','Gespeicherte Spiele','Searches','Suchvorgänge','SendTo','Start Menu','Startmenü','Templates',
    'Vorlagen','3D Objects','3D-Objekte','IntelGraphicsProfiles','MicrosoftEdgeBackups','Tracing','ansel')

function Get-ProfileCloudFolders {
    param([string]$ProfilePath)
    $result=@()
    foreach($dir in @(Get-ChildItem -LiteralPath $ProfilePath -Directory -Force -ErrorAction SilentlyContinue)){
        if($dir.Name -like '.*'){continue}
        foreach($pattern in $script:CloudFolderPatterns){if($dir.Name -like $pattern[0]){$result+=[pscustomobject]@{Name=$dir.Name;Path=$dir.FullName.TrimEnd('\');Service=$pattern[1]};break}}
    }
    return $result
}

function Get-ProfileExtraItems {
    # Vom Nutzer angelegte Ordner und lose Dateien direkt im Benutzerverzeichnis. Nie: versteckt/System, Name beginnt mit "."
    # (.cache,.claude,.codex …), Junctions/Verknuepfungen, Windows-Ordner, Cloud-Ordner, bereits gesicherte verschobene Ordner.
    param([string]$ProfilePath,[string[]]$SkipPaths=@())
    $folders=@();$files=@();$ignored=@()
    foreach($entry in @(Get-ChildItem -LiteralPath $ProfilePath -Force -ErrorAction SilentlyContinue)){
        $hiddenOrSystem=[bool]($entry.Attributes -band ([IO.FileAttributes]::Hidden -bor [IO.FileAttributes]::System))
        if($entry.PSIsContainer){
            if($entry.Name -in $script:ProfileSystemFolders){continue}
            if(@($script:CloudFolderPatterns | Where-Object {$entry.Name -like $_[0]}).Count){continue}
            if(@($SkipPaths | Where-Object {$_ -and $_.TrimEnd('\') -ieq $entry.FullName.TrimEnd('\')}).Count){continue}
            if($entry.Name -like '.*' -or $hiddenOrSystem -or ($entry.Attributes -band [IO.FileAttributes]::ReparsePoint)){$ignored+=$entry.Name;continue}
            $folders+=$entry
        }else{
            if($entry.Name -like 'ntuser*' -or $entry.Name -like 'UsrClass*' -or $entry.Name -in 'desktop.ini','thumbs.db'){continue}
            if($entry.Name -like '.*' -or $hiddenOrSystem){$ignored+=$entry.Name;continue}
            $files+=$entry
        }
    }
    return [pscustomobject]@{Folders=$folders;Files=$files;Ignored=$ignored}
}

function Restore-CloudPlaceholderFiles {
    # Robocopy-Fehler 1920 bei Cloud-Platzhaltern (Reparse-Tag 0x9000?01A; Windows-Cloud-Files-API, genutzt von OneDrive,
    # IONOS HiDrive Next, Dropbox, iCloud u. a. - auch fuer Desktop/Dokumente): Im PE fehlt der Cloud-Filter.
    # Lokal vorhandene Dateien werden direkt (Reparse-Punkt geoeffnet) kopiert; reine Online-Dateien bleiben als Fehler stehen.
    param([string]$LogPath)
    $ErrorActionPreference='Continue'
    $result=[pscustomobject]@{Recovered=0;OnlineOnly=0;CloudSkipped=0}
    if($null -eq $script:RobocopyFailures -or -not $script:RobocopyFailures.Count){return $result}
    $unique=@($script:RobocopyFailures | Group-Object Path | ForEach-Object {$_.Group[0]})
    $remaining=New-Object System.Collections.ArrayList
    $typeOk=$true;try{Initialize-WinLiveFileType}catch{$typeOk=$false;Add-ToolkitLog $LogPath "WARNUNG: Ersatzkopie fuer Cloud-Dateien nicht verfuegbar: $($_.Exception.Message)"}
    foreach($f in $unique){
        if(-not $typeOk -or $f.Code -ne '1920' -or -not $f.SourceRoot){[void]$remaining.Add($f);continue}
        $dest=$null
        try{
            # Zeichen, die in der OEM-Codepage fehlen, kommen von Robocopy als '?' bzw. U+FFFD -> Pfad per Platzhaltersuche aufloesen.
            if(-not (Test-Path -LiteralPath $f.Path -PathType Leaf)){
                $pattern=([Management.Automation.WildcardPattern]::Escape($f.Path) -replace '`\?','?').Replace([string][char]0xFFFD,'?')
                $hits=@(Get-Item -Path $pattern -Force -ErrorAction SilentlyContinue | Where-Object {-not $_.PSIsContainer})
                if($hits.Count -eq 1){$f.Path=$hits[0].FullName}
            }
            $attr=[int][IO.File]::GetAttributes($f.Path)
            if(-not ($attr -band 0x400)){[void]$remaining.Add($f);continue}   # kein Reparse-Punkt -> anderer Grund
            if($attr -band (0x1000 -bor 0x40000 -bor 0x400000)){            # Offline / RecallOnOpen / RecallOnDataAccess
                # In einem Cloud-Ordner (OneDrive, Dropbox …) liegen reine Online-Dateien beim Dienst -> kein Fehler.
                $root=[string]$f.SourceRoot
                if($null -ne $script:CloudSourceRoots -and @($script:CloudSourceRoots | Where-Object {$root -ieq $_ -or $root.StartsWith($_+'\',[StringComparison]::OrdinalIgnoreCase)}).Count){$result.CloudSkipped++;continue}
                $f.Code='1920 (nur online beim Cloud-Dienst, keine lokale Kopie)';[void]$remaining.Add($f);$result.OnlineOnly++;continue
            }
            $rel=$f.Path.Substring($f.SourceRoot.TrimEnd('\').Length).TrimStart('\')
            $dest=Join-Path $f.DestRoot $rel
            $destDir=Split-Path -Parent $dest
            if(-not (Test-Path -LiteralPath $destDir -PathType Container)){New-Item -ItemType Directory -Path $destDir -Force -ErrorAction Stop | Out-Null}
            $length=([IO.FileInfo]::new($f.Path)).Length
            # Robocopy legt die Zieldatei teils schon an (mit Hidden/ReadOnly der Quelle) -> File.Create wuerde "Zugriff verweigert" melden.
            if(Test-Path -LiteralPath $dest -PathType Leaf){[IO.File]::SetAttributes($dest,[IO.FileAttributes]::Normal)}
            $in=[WinLiveFile]::OpenReparsePoint($f.Path)
            try{$out=[IO.File]::Create($dest);try{$in.CopyTo($out,1MB)}finally{$out.Dispose()}}finally{$in.Dispose()}
            $copied=([IO.FileInfo]::new($dest)).Length
            if($copied -ne $length){throw ("Groesse abweichend ({0} statt {1} Bytes)" -f $copied,$length)}
            [IO.File]::SetCreationTimeUtc($dest,[IO.File]::GetCreationTimeUtc($f.Path))
            [IO.File]::SetLastWriteTimeUtc($dest,[IO.File]::GetLastWriteTimeUtc($f.Path))
            $keep=$attr -band 0x27   # ReadOnly, Hidden, System, Archive uebernehmen (ohne ReparsePoint)
            if($keep){[IO.File]::SetAttributes($dest,[IO.FileAttributes]$keep)}
            $result.Recovered++
        }catch{
            $f.Code=('1920 (Ersatzkopie fehlgeschlagen: {0})' -f $_.Exception.Message);[void]$remaining.Add($f)
            if($dest -and (Test-Path -LiteralPath $dest -PathType Leaf)){Remove-Item -LiteralPath $dest -Force -ErrorAction SilentlyContinue}
        }
    }
    $script:RobocopyFailures=$remaining
    if($result.Recovered -or $result.OnlineOnly -or $result.CloudSkipped){Add-ToolkitLog $LogPath ("Cloud-Platzhalter (OneDrive/HiDrive u. a., Fehler 1920): {0} Datei(en) per Ersatzkopie gesichert, {1} nur online vorhanden (nicht sicherbar), {2} nur online in Cloud-Ordnern (liegen beim Dienst, kein Fehler)." -f $result.Recovered,$result.OnlineOnly,$result.CloudSkipped)}
    return $result
}

function Get-OfflineShellFolders {
    param([string]$ProfilePath,[string]$ProfileName,[string]$LogPath)
    $ErrorActionPreference='Continue'
    $hivePath=Join-Path $ProfilePath 'NTUSER.DAT'
    if(-not (Test-Path -LiteralPath $hivePath -PathType Leaf)){Add-ToolkitLog $LogPath "Offline-Registry fehlt: $hivePath";return @()}
    $hive='WinLiveUser_'+$PID+'_'+([guid]::NewGuid().ToString('N').Substring(0,8))
    $loaded=$false
    try{
        & (Get-WindowsExe 'reg.exe') load "HKU\$hive" $hivePath 2>&1 | Out-Null
        if($LASTEXITCODE -ne 0){Add-ToolkitLog $LogPath "Offline-Registry fuer $ProfileName konnte nicht geladen werden.";return @()}
        $loaded=$true
        $key=[Microsoft.Win32.Registry]::Users.OpenSubKey("$hive\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders")
        if(-not $key){return @()}
        $values=@()
        $known=@(
            @{Name='Desktop';Value='Desktop';Guid=''},
            @{Name='Dokumente';Value='Personal';Guid=''},
            @{Name='Bilder';Value='My Pictures';Guid=''},
            @{Name='Musik';Value='My Music';Guid=''},
            @{Name='Videos';Value='My Video';Guid=''},
            @{Name='Downloads';Value='';Guid='{374DE290-123F-4565-9164-39C4925E467B}'}
        )
        foreach($item in $known){
            $valueName=if($item.Guid){$item.Guid}else{$item.Value}
            $value=[string]$key.GetValue($valueName,$null,[Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
            if($value){$values+=[pscustomobject]@{Name=$item.Name;Path=$value}}
        }
        $key.Close(); return $values
    }catch{Add-ToolkitLog $LogPath "Offline-Shellordner fuer $ProfileName nicht lesbar: $($_.Exception.Message)";return @()}
    finally{if($loaded){[gc]::Collect();[gc]::WaitForPendingFinalizers();& (Get-WindowsExe 'reg.exe') unload "HKU\$hive" 2>&1 | Out-Null;if($LASTEXITCODE -ne 0){Add-ToolkitLog $LogPath "WARNUNG: Offline-Registry-Hive $hive konnte nicht entladen werden."}}}
}

function Resolve-OfflineUserPath {
    param([string]$RawPath,[string]$ProfilePath,[string]$ProfileName,[string]$WindowsRoot)
    if([string]::IsNullOrWhiteSpace($RawPath)){return $null}
    $path=$RawPath.Trim().Trim('"')
    # Pfade aus der Offline-Registry beziehen sich auf die Laufwerksbuchstaben des Kunden-Windows (Systemlaufwerk = C:).
    # Im PE hat das Kunden-Windows meist einen anderen Buchstaben -> C:\ bzw. %SystemDrive% auf $WindowsRoot umbiegen.
    # Reihenfolge wichtig: erst den Rohpfad umbiegen, dann Variablen einsetzen (sonst werden PE-Pfade doppelt umgebogen).
    if($WindowsRoot){
        $root=$WindowsRoot.TrimEnd('\')
        if($path -match '(?i)^C:(\\.*)?$'){$path=$root+$Matches[1]}
        $path=[regex]::Replace($path,'%SystemDrive%',$root.Replace('$','$$'),[Text.RegularExpressions.RegexOptions]::IgnoreCase)
    }
    $path=[regex]::Replace($path,'%USERPROFILE%',$ProfilePath.Replace('$','$$'),[Text.RegularExpressions.RegexOptions]::IgnoreCase)
    $path=$path -replace '(?<!^)\\{2,}','\'
    if($path -match '(?i)^[A-Z]:\\Users\\'+[regex]::Escape($ProfileName)+'(?:\\(.*))?$'){
        $suffix=$Matches[1]
        if($suffix){return (Join-Path $ProfilePath $suffix)}
        return $ProfilePath
    }
    if(Test-Path -LiteralPath $path -PathType Container){return $path}
    return $null
}

function Get-FileReparseDiagnostics {
    # Hilft bei "Fehler 1920": Ist die Datei ein Cloud-Platzhalter (OneDrive, HiDrive u. a.), komprimiert (WOF) oder ein Link?
    param([string]$Path)
    $ErrorActionPreference='Continue'
    $parts=@()
    try{$parts+=("Attribute: {0}" -f [IO.File]::GetAttributes($Path))}catch{$parts+=("Attribute nicht lesbar: {0}" -f $_.Exception.Message)}
    try{
        $fsutil=Join-Path $env:WINDIR 'System32\fsutil.exe'
        if(Test-Path -LiteralPath $fsutil -PathType Leaf){
            $tag=$null
            foreach($l in @(& $fsutil reparsepoint query $Path 2>&1 | ForEach-Object {[string]$_})){
                $m=[regex]::Match($l,'0x[0-9A-Fa-f]{8}')
                if($m.Success){$tag=$m.Value.ToLowerInvariant();break}
            }
            if($tag){
                $meaning='unbekannt'
                if($tag -match '^0x9000[0-9a-f]01a$'){$meaning='Cloud-Platzhalter (OneDrive, HiDrive u. a.)'}
                elseif($tag -eq '0x80000017'){$meaning='WOF (komprimierte Datei)'}
                elseif($tag -eq '0xa000000c'){$meaning='Symbolischer Link'}
                elseif($tag -eq '0xa0000003'){$meaning='Junction/Mountpoint'}
                $parts+=("Reparse-Tag: {0} ({1})" -f $tag,$meaning)
            }else{$parts+='kein Reparse-Punkt'}
        }
    }catch{}
    return ($parts -join ' | ')
}

function Save-BackupFailureReport {
    param([string]$BackupBase,[string]$LogPath)
    $all=@($script:RobocopyFailures)
    if(-not $all.Count){return 0}
    $unique=@($all | Group-Object Path | ForEach-Object {$_.Group[0]})
    $lines=New-Object 'System.Collections.Generic.List[string]'
    foreach($f in $unique){[void]$lines.Add(('{0} | Fehlercode {1}' -f $f.Path,$f.Code))}
    $file=Join-Path $BackupBase 'Backup_Fehlerliste.txt'
    try{[IO.File]::WriteAllLines($file,$lines,[Text.UTF8Encoding]::new($true))}catch{Add-ToolkitLog $LogPath ("WARNUNG: Fehlerliste konnte nicht geschrieben werden: {0}" -f $_.Exception.Message)}
    Write-Host ("`n{0} Datei(en) konnten NICHT gesichert werden. Liste: {1}" -f $unique.Count,$file) -ForegroundColor Red
    foreach($g in ($unique | Group-Object Code)){Write-Host ('  Fehlercode {0}: {1} Datei(en)' -f $g.Name,$g.Count) -ForegroundColor Yellow}
    foreach($sample in ($unique | Select-Object -First 3)){
        Add-ToolkitLog $LogPath ("Diagnose {0}: {1}" -f $sample.Path,(Get-FileReparseDiagnostics $sample.Path))
    }
    return $unique.Count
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
function Invoke-CustomerBackup {
    $roots=Get-BackupProfileCandidates
    if(-not $roots.Count -and (Invoke-BitLockerUnlock)){$roots=Get-BackupProfileCandidates}
    if(-not $roots.Count){throw (Add-BitLockerHint 'Kein Laufwerk mit einem Users-Ordner gefunden.')}
    Write-Host 'Kunden-Windows-Laufwerke:' -ForegroundColor Cyan; Format-DriveList $roots
    $source=Read-DriveLetter 'Welches Laufwerk enthält das Kunden-Windows mit den Benutzerprofilen?' $roots -Nav 'Quelle'
    # Profile sofort pruefen: keine weiteren Rueckfragen und kein leerer Sicherungsordner, wenn nichts zu sichern ist.
    $profiles=@(Get-ChildItem -LiteralPath (Join-Path $source 'Users') -Directory -Force | Where-Object {$_.Name -notin @('Public','Default','Default User','All Users','defaultuser0') -and -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint)})
    if(-not $profiles.Count){throw "Auf $source`Users wurden keine Benutzerprofile gefunden."}
    $targetRoots=@(Get-ReadyDriveRoots | Where-Object {($_.TrimEnd('\').Substring(0,1)) -ne $source.TrimEnd('\').Substring(0,1) -and (Test-BackupTargetRoot $_)})
    if(-not $targetRoots.Count){throw 'Kein separates Ziellaufwerk verfuegbar. Das Backup darf nicht auf demselben Laufwerk liegen.'}
    Write-Host "`nExterne / andere Ziellaufwerke:" -ForegroundColor Cyan; Format-DriveList $targetRoots
    $target=Read-DriveLetter 'Wohin soll gesichert werden? Nur Laufwerke außer dem Kunden-Windows (externe Platte oder Stick).' $targetRoots -Nav 'Ziel'
    $customer=Read-TaskInput -Prompt 'Kundenname / Auftragsnummer fuer den Sicherungsordner' -Title 'Sicherung benennen' -Default $script:ReportCustomer
    if($null -eq $customer){throw 'Sicherung abgebrochen.'}
    # Nur in Ordnernamen verbotene Zeichen ersetzen ('Nachname, Vorname' wurde wegen des Kommas abgelehnt)
    $customer=(($customer -replace '[\\/:*?"<>|\x00-\x1f]','_').Trim()).TrimEnd('.',' ')
    if(-not $customer -or $customer -match '^[._ ]+$'){throw 'Bitte einen Kundennamen bzw. eine Auftragsnummer eingeben.'}
    if(-not (Get-CurrentVisit)){$script:ReportCustomer=$customer}
    $exportDrivers=Confirm-TaskAction -Prompt 'Treiber des Kunden-Windows mitsichern? Treiber von Drittherstellern (Grafik, Chipsatz, WLAN, Drucker …) kommen in den Unterordner _Treiber – hilfreich bei einer Neuinstallation auf DEMSELBEN Gerät, besonders wenn der Hersteller ältere Treiber nicht mehr anbietet (meist 0,5–3 GB, 1–5 Minuten).' -Title 'Treiber mitsichern?' -Nav 'Treiber'
    $backupBase=Join-Path $target (Join-Path 'Datensicherung' ('{0}_{1}' -f $customer,(Get-Date -Format 'yyyy-MM-dd_HHmmss')))
    New-Item -ItemType Directory -Path $backupBase -Force | Out-Null
    $log=Join-Path $backupBase 'Backup_Gesamtprotokoll.log'; Initialize-Log $log "WinRE Offline-Sicherung gestartet. Quelle $source; Ziel $backupBase"
    Add-ToolkitLog $log ("Profile: {0}" -f (($profiles | ForEach-Object Name)-join ', '))
    $copyCount=0; $failed=$false; $looseFailed=$false; $cloudServices=@(); $script:RobocopyFailures=New-Object System.Collections.ArrayList; $script:RobocopyFailedRuns=New-Object System.Collections.ArrayList
    $script:CloudSourceRoots=New-Object System.Collections.ArrayList
    $known=@(
        [pscustomobject]@{Source='Desktop';Destination='Desktop'},
        [pscustomobject]@{Source='Documents';Destination='Dokumente'},
        [pscustomobject]@{Source='Pictures';Destination='Bilder'},
        [pscustomobject]@{Source='Music';Destination='Musik'},
        [pscustomobject]@{Source='Videos';Destination='Videos'},
        [pscustomobject]@{Source='Downloads';Destination='Downloads'}
    )
    foreach($userProfile in $profiles){
        Write-Host "`n>>> Benutzerprofil: $($userProfile.Name) <<<" -ForegroundColor Cyan
        $profileDest=Join-Path $backupBase $userProfile.Name
        New-Item -ItemType Directory -Path $profileDest -Force | Out-Null
        # Verschobene Shell-Ordner VOR den Standardordnern ermitteln: Liegt einer IN einem Standardordner (z. B. Musik in
        # Downloads\Music), wird er dort ausgeklammert und nur einmal als <Name>_Extern gesichert (sonst doppelt in Sicherung
        # und beim Zurückspielen zusätzlich als Unterordner, z. B. Downloads\Music).
        $shellFolders=Get-OfflineShellFolders -ProfilePath $userProfile.FullName -ProfileName $userProfile.Name -LogPath $log
        $standard=@($userProfile.FullName,(Join-Path $userProfile.FullName 'Desktop'),(Join-Path $userProfile.FullName 'Documents'),(Join-Path $userProfile.FullName 'Pictures'),(Join-Path $userProfile.FullName 'Music'),(Join-Path $userProfile.FullName 'Videos'),(Join-Path $userProfile.FullName 'Downloads'))
        $redirected=@()
        foreach($shell in $shellFolders){
            $resolved=Resolve-OfflineUserPath -RawPath $shell.Path -ProfilePath $userProfile.FullName -ProfileName $userProfile.Name -WindowsRoot $source
            if($resolved -and (Test-Path -LiteralPath $resolved -PathType Container) -and -not ($standard | Where-Object {$_.TrimEnd('\') -ieq $resolved.TrimEnd('\')})){$redirected+=[pscustomobject]@{Name=$shell.Name;Path=$resolved.TrimEnd('\')}}
        }
        foreach($mapping in $known){
            $src=Join-Path $userProfile.FullName $mapping.Source
            if(Test-Path -LiteralPath $src -PathType Container){
                $nested=@($redirected | Where-Object {$_.Name -ne $mapping.Destination -and $_.Path.StartsWith($src.TrimEnd('\')+'\',[StringComparison]::OrdinalIgnoreCase)} | ForEach-Object {$_.Path})
                foreach($n in $nested){Add-ToolkitLog $log "In $($mapping.Destination) liegt ein verschobener Benutzerordner ($n) - er wird nur einmal (als _Extern) gesichert."}
                if(-not (Invoke-RobocopyTree $src (Join-Path $profileDest $mapping.Destination) $log -ExcludeDirs $nested)){$failed=$true};$copyCount++
            }
        }
        $cloudFolders=@(Get-ProfileCloudFolders -ProfilePath $userProfile.FullName)
        foreach($entry in $redirected){
            $dest=Join-Path $profileDest ($entry.Name+'_Extern')
            Add-ToolkitLog $log "Verschobener Shell-Ordner $($entry.Name): $($entry.Path)"
            # Liegt der Ordner in einem Cloud-Ordner (z. B. OneDrive\Bilder): nur lokal vorhandene Dateien, reine Online-Dateien sind kein Fehler.
            if(@($cloudFolders | Where-Object {$entry.Path -ieq $_.Path -or $entry.Path.StartsWith($_.Path+'\',[StringComparison]::OrdinalIgnoreCase)}).Count){[void]$script:CloudSourceRoots.Add($entry.Path)}
            if(-not (Invoke-RobocopyTree $entry.Path $dest $log)){$failed=$true};$copyCount++
        }
        # Cloud-Ordner : nicht mehr abgefragt/komplett gesichert. Hinweis "beim Dienst neu anmelden";
        # lokal vorhandene Dateien kommen nach <Profil>\Cloud\<Ordner> (reine Online-Dateien liegen beim Dienst und zaehlen nicht als Fehler).
        foreach($cloudFolder in $cloudFolders){
            $inner=@($redirected | Where-Object {$_.Path.StartsWith($cloudFolder.Path+'\',[StringComparison]::OrdinalIgnoreCase)} | ForEach-Object {$_.Path})
            [void]$script:CloudSourceRoots.Add($cloudFolder.Path)
            Add-ToolkitLog $log ("HINWEIS Cloud-Speicher: {0} ({1}) bei {2}. Auf dem neuen System beim Dienst wieder anmelden bzw. bei Bedarf manuell sichern. Nur lokal vorhandene Dateien werden nach Cloud\{3} gesichert." -f $cloudFolder.Service,$cloudFolder.Path,$userProfile.Name,$cloudFolder.Name)
            Write-Host ("HINWEIS: Cloud-Speicher {0} gefunden ({1}) - auf dem neuen System beim Dienst anmelden. Nur lokal vorhandene Dateien werden gesichert." -f $cloudFolder.Service,$cloudFolder.Path) -ForegroundColor Yellow
            if(-not (Invoke-RobocopyTree $cloudFolder.Path (Join-Path $profileDest (Join-Path 'Cloud' $cloudFolder.Name)) $log -ExcludeDirs (@('.*')+$inner))){$failed=$true};$copyCount++
            $cloudServices+=$cloudFolder.Service
        }
        # Selbst angelegte Ordner und lose Dateien im Benutzerverzeichnis (nie versteckte, System- oder "."-Eintraege wie.cache/.codex).
        $extra=Get-ProfileExtraItems -ProfilePath $userProfile.FullName -SkipPaths (@($redirected | ForEach-Object {$_.Path})+@($cloudFolders | ForEach-Object {$_.Path}))
        foreach($dir in $extra.Folders){
            Add-ToolkitLog $log "Eigener Ordner im Benutzerverzeichnis: $($dir.Name)"
            if(-not (Invoke-RobocopyTree $dir.FullName (Join-Path $profileDest (Join-Path '_Weitere_Ordner' $dir.Name)) $log)){$failed=$true};$copyCount++
        }
        if($extra.Files.Count){
            $looseDest=Join-Path $profileDest '_Weitere_Dateien'
            New-Item -ItemType Directory -Path $looseDest -Force | Out-Null
            foreach($file in $extra.Files){try{Copy-Item -LiteralPath $file.FullName -Destination $looseDest -Force -ErrorAction Stop}catch{$failed=$true;$looseFailed=$true;[void]$script:RobocopyFailures.Add([pscustomobject]@{Code='Kopie';Path=$file.FullName;SourceRoot=$null;DestRoot=$looseDest})}}
            Add-ToolkitLog $log ("Lose Dateien im Benutzerverzeichnis: {0} ({1})" -f $extra.Files.Count,(($extra.Files | Select-Object -First 10 | ForEach-Object Name) -join ', '));$copyCount++
        }
        if($extra.Ignored.Count){Add-ToolkitLog $log ("Nicht gesichert (versteckt, System oder beginnt mit '.'): {0}" -f ($extra.Ignored -join ', '))}
        # Liste der installierten Programme auf den gesicherten Desktop (kommt beim Zurueckspielen auf den Desktop des neuen Kontos).
        try{
            $programList=Get-InstalledProgramsText -WindowsRoot $source -ProfilePath $userProfile.FullName -ToolName ('WinLiveStick v'+$script:ToolkitVersion)
            if($programList){
                $listDir=Join-Path $profileDest 'Desktop';New-Item -ItemType Directory -Path $listDir -Force | Out-Null
                [IO.File]::WriteAllText((Join-Path $listDir 'Installierte Programme (alter PC).txt'),$programList,(New-Object Text.UTF8Encoding($true)))
                Add-ToolkitLog $log 'Liste der installierten Programme gespeichert: Desktop\Installierte Programme (alter PC).txt'
            }else{Add-ToolkitLog $log 'WARNUNG: Liste der installierten Programme nicht erstellt (Registry des Kunden-Windows nicht ladbar).'}
        }catch{Add-ToolkitLog $log ("WARNUNG: Liste der installierten Programme nicht erstellt: {0}" -f $_.Exception.Message)}
        $browserCacheDirs=@('Cache','Code Cache','GPUCache','Service Worker','GrShaderCache','ShaderCache','DawnCache','cache2')
        $browser=@(
            [pscustomobject]@{Source='AppData\Local\Google\Chrome\User Data';Destination='_Browser_Profile\Google Chrome'},
            [pscustomobject]@{Source='AppData\Local\Microsoft\Edge\User Data';Destination='_Browser_Profile\Microsoft Edge'},
            [pscustomobject]@{Source='AppData\Local\BraveSoftware\Brave-Browser\User Data';Destination='_Browser_Profile\Brave'},
            [pscustomobject]@{Source='AppData\Local\Vivaldi\User Data';Destination='_Browser_Profile\Vivaldi'},
            [pscustomobject]@{Source='AppData\Roaming\Opera Software\Opera Stable';Destination='_Browser_Profile\Opera'},
            [pscustomobject]@{Source='AppData\Roaming\Opera Software\Opera GX Stable';Destination='_Browser_Profile\Opera GX'},
            [pscustomobject]@{Source='AppData\Roaming\Mozilla\Firefox';Destination='_Browser_Profile\Mozilla Firefox'}
        )
        foreach($map in $browser){$src=Join-Path $userProfile.FullName $map.Source;if(Test-Path -LiteralPath $src -PathType Container){if(-not (Invoke-RobocopyTree $src (Join-Path $profileDest $map.Destination) $log -ExcludeDirs $browserCacheDirs)){$failed=$true};$copyCount++}}
        $thunderbird=Join-Path $userProfile.FullName 'AppData\Roaming\Thunderbird\Profiles'
        if(Test-Path -LiteralPath $thunderbird -PathType Container){if(-not (Invoke-RobocopyTree $thunderbird (Join-Path $profileDest '_Mail_Profile\Thunderbird') $log)){$failed=$true};$copyCount++}
        $outlook=Join-Path $userProfile.FullName 'AppData\Local\Microsoft\Outlook'
        # Outlook: nur PST. OST = Zwischenspeicher des Postfachs (kommt nach der Anmeldung neu); PST in Dokumente sind ueber "Dokumente" dabei.
        if(Test-Path -LiteralPath $outlook -PathType Container){
            if(@(Get-ChildItem -LiteralPath $outlook -Filter '*.pst' -Recurse -File -Force -ErrorAction SilentlyContinue).Count){if(-not (Invoke-RobocopyTree $outlook (Join-Path $profileDest '_Mail_Profile\Outlook') $log @('*.pst'))){$failed=$true};$copyCount++}
            $ost=@(Get-ChildItem -LiteralPath $outlook -Filter '*.ost' -Recurse -File -Force -ErrorAction SilentlyContinue)
            if($ost.Count){Add-ToolkitLog $log ("Outlook: {0} OST-Datei(en) nicht gesichert (Zwischenspeicher des Postfachs, wird nach der Anmeldung neu geladen)." -f $ost.Count)}
        }
    }
    $cloud=Restore-CloudPlaceholderFiles -LogPath $log
    if(($cloud.Recovered -or $cloud.CloudSkipped) -and $failed -and -not $looseFailed){
        # Ein Lauf gilt als gerettet, wenn Robocopy nur Einzeldateien verfehlt hat (kein Code 16) und unter seiner Quelle keine Fehler uebrig sind.
        $open=@($script:RobocopyFailedRuns | Where-Object {$run=$_;($run.Code -band 16) -or @($script:RobocopyFailures | Where-Object {$_.SourceRoot -eq $run.Source}).Count -gt 0})
        if(-not $open.Count){$failed=$false;Add-ToolkitLog $log 'Alle Robocopy-Fehler wurden durch die Ersatzkopie behoben.'}
    }
    if($cloud.Recovered){Add-ReportDetail 'Cloud-synchronisierte Dateien' ('{0} Datei(en) ersatzweise direkt kopiert (OneDrive/HiDrive o. ä.)' -f $cloud.Recovered)}
    if($copyCount -eq 0){$failed=$true;Add-ToolkitLog $log 'FEHLER: Es wurden keine bekannten Benutzerordner zum Sichern gefunden.'}
    if($exportDrivers){
        # Nur Treiber von Drittherstellern; ein Fehler macht die Datensicherung nicht unvollständig (nur Hinweis).
        $driverDir=Join-Path $backupBase '_Treiber'
        try{
            New-Item -ItemType Directory -Path $driverDir -Force | Out-Null
            [void](Invoke-NativeCapture (Get-WindowsExe 'dism.exe') @('/English',("/Image:{0}" -f $source),'/Export-Driver',("/Destination:{0}" -f $driverDir)) 'Treiber sichern (DISM /Export-Driver)' $log -Quiet)
            $pkgs=@(Get-ChildItem -LiteralPath $driverDir -Directory -ErrorAction SilentlyContinue).Count
            $bytes=[int64](Get-ChildItem -LiteralPath $driverDir -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
            $readme="Treiber von Drittherstellern, gesichert am {0:dd.MM.yyyy HH:mm} mit WinLiveStick {1}.`r`n`r`nNur auf DEMSELBEN Gerät nach einer Neuinstallation verwenden – auf anderer Hardware nicht installieren.`r`n`r`nAlle installieren (Eingabeaufforderung als Administrator, im Ordner _Treiber):`r`n    pnputil /add-driver *.inf /subdirs /install`r`n`r`nOder im Geräte-Manager: Gerät > Treiber aktualisieren > Auf meinem Computer suchen > diesen Ordner (mit Unterordnern).`r`n" -f (Get-Date),$script:ToolkitVersion
            [IO.File]::WriteAllText((Join-Path $driverDir 'LIESMICH.txt'),$readme,[Text.UTF8Encoding]::new($true))
            Add-ToolkitLog $log ("Treiber gesichert: {0} Treiberpakete, {1:N0} MB in {2}" -f $pkgs,($bytes/1MB),$driverDir)
            Add-ReportDetail 'Treiber gesichert' ('{0} Treiberpakete im Ordner _Treiber der Sicherung (nur für dieses Gerät)' -f $pkgs)
        }catch{Add-ToolkitLog $log ("WARNUNG: Treiber konnten nicht gesichert werden: {0}" -f $_.Exception.Message);Add-ReportDetail 'Treiber gesichert' 'nicht möglich (siehe Protokoll)'}
    }
    $failureCount=[int](Save-BackupFailureReport -BackupBase $backupBase -LogPath $log)
    $result=if($failed){'FEHLER / unvollstaendig'+$(if($failureCount -gt 0){" ($failureCount Dateien nicht gesichert)"})}else{'Erfolgreich; Robocopy-Codes 0-7'}
    Add-ToolkitLog $log "Sicherung beendet: $result. Kopierlaeufe: $copyCount."
    # Eckdaten fuer den Abschlussbericht
    Add-ReportDetail 'Gesicherte Benutzerkonten' (($profiles | ForEach-Object Name) -join ', ')
    try{$files=@(Get-ChildItem -LiteralPath $backupBase -Recurse -File -Force -ErrorAction SilentlyContinue | Where-Object {$_.Name -notmatch '^Backup_(Gesamtprotokoll\.log|Fehlerliste\.txt)$'});Add-ReportDetail 'Gesicherte Datenmenge' ('{0:N0} Dateien, {1:N2} GB' -f $files.Count,(($files | Measure-Object Length -Sum).Sum/1GB))}catch{}
    Add-ReportDetail 'Ablageort der Sicherung' $backupBase
    if($cloudServices.Count){Add-ReportDetail 'Cloud-Speicher' ('{0} vorhanden - auf dem neuen System beim Dienst wieder anmelden; nur lokal vorhandene Dateien gesichert{1}.' -f (($cloudServices | Select-Object -Unique) -join ', '),$(if($cloud.CloudSkipped){", $($cloud.CloudSkipped) Datei(en) nur online beim Dienst"}))}
    if($failed){
        Add-ReportDetail 'Vollständigkeit' $(if($failureCount -gt 0){"Achtung: $failureCount Datei(en) konnten nicht gesichert werden"}else{'Achtung: Sicherung unvollständig'})
        Add-ReportDetail 'Empfehlung' 'Nicht gesicherte Dateien prüfen (Liste Backup_Fehlerliste.txt im Sicherungsordner) und ggf. auf anderem Weg retten.'
    }else{Add-ReportDetail 'Vollständigkeit' 'Alle gefundenen Dateien wurden gesichert'}
    # Kopie der Sicherungsprotokolle zusaetzlich auf den Stick (WinRE_Logs), damit sie nicht nur beim Kunden liegen.
    $stickCopy=$null
    try{
        $dataRoot=Find-DataDrive;$visit=Get-CurrentVisit
        if($dataRoot -and ($dataRoot.TrimEnd('\').Substring(0,1)) -ne ($target.TrimEnd('\').Substring(0,1))){
            $stickCopy=if($visit){Join-Path $visit.LogDir ('Sicherung_'+(Split-Path -Leaf $backupBase))}else{Join-Path (Join-Path $dataRoot 'WinRE_Logs') ('Sicherung_'+(Split-Path -Leaf $backupBase))}
            New-Item -ItemType Directory -Path $stickCopy -Force -ErrorAction Stop | Out-Null
            foreach($n in 'Backup_Gesamtprotokoll.log','Backup_Fehlerliste.txt'){$f=Join-Path $backupBase $n;if(Test-Path -LiteralPath $f -PathType Leaf){Copy-Item -LiteralPath $f -Destination $stickCopy -Force -ErrorAction Stop}}
        }
    }catch{Write-Host ("WARNUNG: Sicherungsprotokoll konnte nicht auf den Stick kopiert werden: {0}" -f $_.Exception.Message) -ForegroundColor Yellow;$stickCopy=$null}
    Write-Host ("`nSicherung: $result`nZiel: $backupBase`nProtokoll: $log"+$(if($stickCopy){"`nKopie: $stickCopy"})) -ForegroundColor $(if($failed){'Red'}else{'Green'})
    if($failed){throw 'Mindestens ein Kopiervorgang ist fehlgeschlagen. Pruefe das Gesamtprotokoll.'}
}

function Get-InstalledRollupPackages {
    param([string]$WindowsRoot,[string]$LogPath)
    $dism=Get-WindowsExe 'dism.exe'
    $lines=Invoke-NativeCapture $dism @('/English',"/Image:$WindowsRoot",'/Get-Packages') 'Offline-Paketliste' $LogPath -Quiet
    $result=New-Object 'System.Collections.Generic.List[object]'
    $block=@{}
    foreach($line in (@($lines)+'')){
        $m=[regex]::Match([string]$line,'^\s*([^:]+?)\s*:\s*(.*?)\s*$')
        if($m.Success){$block[$m.Groups[1].Value]=$m.Groups[2].Value}
        elseif([string]::IsNullOrWhiteSpace([string]$line) -and $block.Count -gt 0){
            $id=[string]$block['Package Identity']
            if($id -like 'Package_for_RollupFix~*' -and [string]$block['State'] -eq 'Installed'){
                [void]$result.Add([pscustomobject]@{Identity=$id;State=[string]$block['State'];InstallTime=[string]$block['Install Time']})
            }
            $block=@{}
        }
    }
    # PS 5.1: @($result) auf List[object] wirft "Die Argumenttypen stimmen nicht ueberein" -> als Array zurueckgeben.
    return $result.ToArray()
}

function Invoke-RemoveLatestCumulativeUpdate {
    $windows=@(Get-WindowsDriveCandidates)
    if(-not $windows.Count -and (Invoke-BitLockerUnlock)){$windows=@(Get-WindowsDriveCandidates)}
    if(-not $windows.Count){throw (Add-BitLockerHint 'Kein Windows-System auf einem Laufwerk gefunden.')}
    Write-Host 'Gefundene Windows-Installationen:' -ForegroundColor Cyan;Format-DriveList $windows
    $drive=Read-DriveLetter 'Welches Windows soll bearbeitet werden?' $windows -Nav 'Windows-Laufwerk'
    $root=$drive.TrimEnd('\')+'\'
    $logDir=New-WorkLogDir 'UpdateEntfernung'
    $log=Join-Path $logDir 'WinRE_UpdateEntfernung.log';Initialize-Log $log "Offline-Updateentfernung fuer $root"
    try{
        # Vor jeder Aenderung: Computerschutz pruefen + Offline-Sicherungspunkt (Registry) auf den Stick
        if(-not (Invoke-BeforeChangeProtection -WindowsRoot $root -DataRoot (Find-DataDrive) -Reason 'vor_Update-Entfernung' -LogPath $log)){return $false}
        # Befund der Windows-Startreparatur (z. B. "FaultyLCUInstalled") und unvollstaendige Update-Vorgaenge zuerst pruefen.
        try{$srt=Get-StartupRepairInfo -WindowsRoot $root -LogPath $log;Add-StartupRepairReport $srt;if($srt -and $srt.FaultyLcu){Write-Host 'Die Windows-Startreparatur meldet ein fehlerhaftes kumulatives Update (FaultyLCUInstalled).' -ForegroundColor Yellow}}catch{Add-ToolkitLog $log "WARNUNG: SrtTrail konnte nicht ausgewertet werden: $($_.Exception.Message)"}
        $pendingStatus=Invoke-PendingActionsCheck -WindowsRoot $root -LogPath $log -DismLog (Join-Path $logDir 'WinRE_DISM_UpdateEntfernung.log')
        if($pendingStatus -eq 'Zurueckgenommen'){
            Add-ReportDetail 'Unvollständiger Update-Vorgang' 'Gefunden und zurückgenommen'
            Add-ReportDetail 'Empfehlung' 'PC normal starten: Windows schließt das Zurücknehmen beim ersten Start ab (kann einige Minuten dauern, nicht ausschalten). Danach Windows Update erneut ausführen.'
            if(-not (Confirm-TaskAction -Prompt "Der unvollständige Update-Vorgang wurde zurückgenommen.`r`n`r`nEmpfohlen: jetzt KEIN weiteres Update entfernen, sondern den PC neu starten und prüfen, ob Windows wieder startet.`r`n`r`nTrotzdem jetzt ein kumulatives Update entfernen?" -Title 'Weiter?' -DefaultNo)){
                Add-ToolkitLog $log 'Update-Vorgang zurückgenommen; Update-Entfernung auf Wunsch übersprungen (Neustart empfohlen).'
                Write-Host "`nUnvollständiger Update-Vorgang zurückgenommen. Jetzt den PC neu starten und Windows prüfen." -ForegroundColor Green
                return $true
            }
        }elseif($pendingStatus -eq 'Abgelehnt'){Add-ReportDetail 'Unvollständiger Update-Vorgang' 'Hinweis: gefunden, auf Wunsch nicht zurückgenommen'}
        elseif($pendingStatus -clike 'FEHLER*'){Add-ReportDetail 'Unvollständiger Update-Vorgang' ("FEHLER: Zurücknehmen nicht erfolgreich "+($pendingStatus -replace '^FEHLER\s*',''))}
        # Solange ein Wartungsvorgang offen ist, verweigert DISM jede Paketänderung (0x800F082F) – gar nicht erst versuchen.
        if($pendingStatus -ne 'Keine'){
            $still=Get-OfflineServicingState -WindowsRoot $root -LogPath $log
            if($still.Pending){
                Add-ToolkitLog $log ('Update-Entfernung nicht möglich: Wartungsvorgang offen ('+($still.Reasons -join '; ')+'). Windows muss ihn erst beim nächsten Start abschließen.')
                Add-ReportDetail 'Update-Entfernung' 'Nicht durchgeführt: Windows muss zuerst einen offenen Update-Vorgang beim Start abschließen'
                Add-ReportDetail 'Empfehlung' 'PC normal von der Festplatte starten und den Update-Vorgang abschließen lassen (nicht ausschalten). Erst danach weitere Schritte.'
                Write-Host "`nEin Update-Vorgang ist noch offen. Solange lässt Windows keine Update-Entfernung zu (DISM-Fehler 0x800F082F).`r`nJetzt den PC normal starten und den Vorgang abschließen lassen – nicht ausschalten." -ForegroundColor Yellow
                return $false
            }
        }
        $packageFile=Join-Path $logDir 'WinRE_UpdatePakete.txt'
        $packages=@(Get-InstalledRollupPackages -WindowsRoot $root -LogPath $log)
        if(-not $packages.Count){throw 'Keine installierten Package_for_RollupFix-Pakete gefunden. Es wurde nichts entfernt.'}
        $text=New-Object 'System.Collections.Generic.List[string]'
        Write-Host "`nInstallierte kumulative Updates (RollupFix):" -ForegroundColor Cyan
        for($i=0;$i -lt $packages.Count;$i++){
            $line='[{0}] {1} | {2}' -f ($i+1),$packages[$i].Identity,$packages[$i].InstallTime
            Write-Host $line;[void]$text.Add($line)
        }
        [IO.File]::WriteAllLines($packageFile,$text,[Text.UTF8Encoding]::new($true))
        # Vorschlag: zuletzt installiertes Paket. Eingaben wie "1", " 1 " oder "[1]" gelten; bei Fehleingabe erneut fragen statt abbrechen.
        $suggest=1;$newest=[datetime]::MinValue
        for($i=0;$i -lt $packages.Count;$i++){$d=[datetime]::MinValue;if([datetime]::TryParse([string]$packages[$i].InstallTime,[Globalization.CultureInfo]::GetCultureInfo('de-DE'),[Globalization.DateTimeStyles]::None,[ref]$d) -and $d -gt $newest){$newest=$d;$suggest=$i+1}}
        # Auswahl per Klick (2.28); das zuletzt installierte Paket ist vorausgewählt.
        $items=@(for($i=0;$i -lt $packages.Count;$i++){
            $short=$packages[$i].Identity -replace '^Package_for_RollupFix~[^~]*~[^~]*~~','RollupFix '
            $build=if($packages[$i].Identity -match '~~(\d+\.\d+)\.'){"Build $($Matches[1])"}else{$short}
            @{Title=('Kumulatives Update {0}' -f $build);Sub=('installiert {0} · {1}' -f $packages[$i].InstallTime,$packages[$i].Identity);Short=$build;Badge=$(if($i -eq $suggest-1){'zuletzt installiert'}else{''});BadgeKind='orange'}
        })
        $index=Read-TaskChoice -Prompt 'Welches kumulative Update soll entfernt werden? Vorgeschlagen ist das zuletzt installierte – Datum mit dem Beginn des Problems abgleichen.' -Title 'Update auswählen' -Items $items -Default ($suggest-1) -Nav 'Update'
        if($index -lt 0){Add-ToolkitLog $log 'Abgebrochen bei der Paketauswahl; nichts wurde entfernt.';return $false}
        $n=$index+1;$selected=$packages[$index]
        Add-ToolkitLog $log ("Paketauswahl: [{0}] {1}" -f $n,$selected.Identity)
        $dism=Get-WindowsExe 'dism.exe'
        $details=Invoke-NativeCapture $dism @('/English',"/Image:$root",'/Get-PackageInfo',("/PackageName:{0}" -f $selected.Identity)) 'Paketdetails' $log
        $stateLine=$details | Where-Object {[regex]::IsMatch([string]$_,'^\s*State\s*:')} | Select-Object -First 1
        if(-not $stateLine -or $stateLine -notmatch 'Installed'){throw 'Das ausgewaehlte Paket ist nicht als Installed bestaetigt; Abbruch.'}
        Write-Host "`nAuswahl: $($selected.Identity)`nInstall Time: $($selected.InstallTime)`nState: Installed" -ForegroundColor Yellow
        if((Read-TaskInput -Prompt ("Gewählt: {0}, installiert {1}.`r`n`r`nNur fortfahren, wenn dies das problemverursachende kumulative Update ist. Zum Entfernen genau ENTFERNEN eingeben." -f $items[$index].Short,$selected.InstallTime) -Title 'Update entfernen' -MustEqual 'ENTFERNEN' -Nav 'Bestätigung') -cne 'ENTFERNEN'){Add-ToolkitLog $log 'Abgebrochen: Bestaetigung ENTFERNEN nicht eingegeben; kein Paket entfernt.';return $false}
        $dismLog=Join-Path $logDir 'WinRE_DISM_UpdateEntfernung.log'
        $code=Invoke-NativeLogged $dism @('/English',"/Image:$root",'/Remove-Package',("/PackageName:{0}" -f $selected.Identity),'/NoRestart',("/LogPath:{0}" -f $dismLog)) 'Update entfernen' $log
        if($code -eq -2146498513){throw 'DISM konnte das Update nicht entfernen: 0x800F082F – ein Update-Vorgang wartet auf den Neustart. Erst Windows normal starten und den Vorgang abschließen lassen.'}
        if($code -notin 0,3010){throw "DISM konnte das Update nicht entfernen (Code $code)."}
        Add-ToolkitLog $log "DISM meldet: Paketentfernung erfolgreich (Code $code). Starte den PC neu und pruefe Windows, bevor weitere Reparaturen ausgefuehrt werden."
        Write-Host "`nUpdate entfernt (Code $code). Starte den PC neu und pruefe Windows, bevor du eine weitere Reparatur ausfuehrst." -ForegroundColor Green
        $buildText=$selected.Identity;if($selected.Identity -match '~~(\d+\.\d+)\.'){$buildText="Build $($Matches[1])"}
        Add-ReportDetail 'Entferntes Update' ("Kumulatives Windows-Update ({0}, installiert am {1})" -f $buildText,$selected.InstallTime)
        Add-ReportDetail 'Empfehlung' 'PC neu starten und Funktion prüfen. Windows Update kann das Update erneut installieren – ggf. Updates vorübergehend pausieren.'
        return $true
    }catch{
        # Fehler ins Protokoll schreiben, BEVOR es im finally auf den Stick kopiert wird.
        Add-ToolkitLog $log ("FEHLER: {0}" -f $_.Exception.Message);throw
    }finally{
        # Datenpartition des Sticks bevorzugen; sonst auf das Windows-Laufwerk (hier laeuft kein CHKDSK).
        $dataRoot=Find-DataDrive;if(-not $dataRoot){$dataRoot=$root}
        $saved=Save-LogsToDataDrive -LogDir $logDir -DataRoot $dataRoot
        if($saved){Write-Host ("`nProtokolle gespeichert in: {0}" -f $saved) -ForegroundColor Cyan}else{Write-Host ("`nProtokolle liegen nur im RAM-Laufwerk: {0}" -f $logDir) -ForegroundColor Yellow}
    }
}

function Get-OfflineWindowsMetadata {
    param([string]$WindowsRoot,[string]$LogPath)
    $ErrorActionPreference='Continue'
    $hivePath=Join-Path $WindowsRoot 'Windows\System32\Config\SOFTWARE'
    if(-not (Test-Path -LiteralPath $hivePath -PathType Leaf)){throw "Offline-SOFTWARE-Hive fehlt: $hivePath"}
    $hive='WinLiveTarget_'+$PID+'_'+([guid]::NewGuid().ToString('N').Substring(0,8));$loaded=$false
    try{
        $reg=Get-WindowsExe 'reg.exe';& $reg load "HKLM\$hive" $hivePath 2>&1 | Out-Null
        if($LASTEXITCODE -ne 0){throw 'Offline-Registrierung konnte nicht geladen werden.'};$loaded=$true
        $key=[Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("$hive\Microsoft\Windows NT\CurrentVersion")
        if(-not $key){throw 'Offline-Windows-Versionsdaten fehlen.'}
        $edition=[string]$key.GetValue('EditionID');$build=[string]$key.GetValue('CurrentBuildNumber');if(-not $build){$build=[string]$key.GetValue('CurrentBuild')}
        $version=[string]$key.GetValue('DisplayVersion');$product=[string]$key.GetValue('ProductName');$buildLab=[string]$key.GetValue('BuildLabEx');$languageValue=$key.GetValue('InstallLanguage');$ubr=[string]$key.GetValue('UBR');$key.Close()
        $arch=switch -Regex ($buildLab){'\.amd64fre\.'{'x64';break}'\.arm64fre\.'{'ARM64';break}'\.x86fre\.'{'x86';break}default{''}}
        if(-not $edition -or -not $build -or -not $arch){throw "Edition, Build oder Architektur fehlen/unklar: $edition / $build / $buildLab"}
        $language=''
        try{if($languageValue -is [int] -or $languageValue -is [long]){$language=[Globalization.CultureInfo]::GetCultureInfo([int]$languageValue).Name}elseif([string]$languageValue -match '^[0-9A-Fa-f]{4,8}$'){$language=[Globalization.CultureInfo]::GetCultureInfo([Convert]::ToInt32([string]$languageValue,16)).Name}}catch{}
        return [pscustomobject]@{Edition=$edition;Build=$build;Family=(Get-WindowsFamily $build);Version=$version;Product=$product;Arch=$arch;Language=$language;BuildLab=$buildLab;Revision=$ubr}
    }finally{if($loaded){[gc]::Collect();[gc]::WaitForPendingFinalizers();& (Get-WindowsExe 'reg.exe') unload "HKLM\$hive" 2>&1 | Out-Null;if($LASTEXITCODE -ne 0){Add-ToolkitLog $LogPath "WARNUNG: Registry-Hive $hive nicht entladen."}}}
}

function Get-OfflineServicingState {
    # Prueft, ob im Offline-Windows ein unvollstaendiger Update-/Wartungsvorgang gespeichert ist
    # (typisch fuer Startschleifen "Updates werden rueckgaengig gemacht"). Rueckgabe: Pending + Gruende.
    param([string]$WindowsRoot,[string]$LogPath)
    $ErrorActionPreference='Continue'
    $reasons=New-Object 'System.Collections.Generic.List[string]';$info=New-Object 'System.Collections.Generic.List[string]'
    if(Test-Path -LiteralPath (Join-Path $WindowsRoot 'Windows\WinSxS\pending.xml') -PathType Leaf){[void]$reasons.Add('Windows\WinSxS\pending.xml vorhanden (ausstehende Dateioperationen)')}
    $hivePath=Join-Path $WindowsRoot 'Windows\System32\Config\SOFTWARE'
    $hive='WinLiveCbs_'+$PID+'_'+([guid]::NewGuid().ToString('N').Substring(0,8));$loaded=$false
    try{
        if(Test-Path -LiteralPath $hivePath -PathType Leaf){
            & (Get-WindowsExe 'reg.exe') load "HKLM\$hive" $hivePath 2>&1 | Out-Null
            if($LASTEXITCODE -eq 0){
                $loaded=$true
                $key=[Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("$hive\Microsoft\Windows\CurrentVersion\Component Based Servicing")
                if($key){
                    try{
                        $state=$key.GetValue('ExecuteState')
                        if($null -ne $state){
                            $u=[BitConverter]::ToUInt32([BitConverter]::GetBytes([int]$state),0)
                            if($u -ne [uint32]::MaxValue){[void]$reasons.Add(('ExecuteState = 0x{0:X8} (Wartungsvorgang nicht abgeschlossen; normal: 0xFFFFFFFF)' -f $u))}
                        }
                        $subs=@($key.GetSubKeyNames())
                        if($subs -contains 'RebootPending'){[void]$reasons.Add('RebootPending (Neustart zum Abschluss eines Updates ausstehend)')}
                        if($subs -contains 'PackagesPending'){[void]$reasons.Add('PackagesPending (Pakete warten auf Abschluss)')}
                        if($subs -contains 'SessionsPending'){
                            $sp=$key.OpenSubKey('SessionsPending')
                            if($sp){try{$ex=$sp.GetValue('Exclusive');if($null -ne $ex -and [int]$ex -ne 0){[void]$reasons.Add("SessionsPending\Exclusive = $ex (exklusive Wartungssitzung offen)")}}finally{$sp.Close()}}
                        }
                        $corrupt=$key.GetValue('Corrupt');if($null -ne $corrupt -and [int]$corrupt -ne 0){[void]$info.Add('Komponentenspeicher als beschädigt markiert (Corrupt=1)')}
                    }finally{$key.Close()}
                }
            }else{[void]$info.Add('SOFTWARE-Hive konnte nicht geladen werden; nur pending.xml geprüft')}
        }
    }catch{[void]$info.Add("Prüfung unvollständig: $($_.Exception.Message)")}
    finally{if($loaded){[gc]::Collect();[gc]::WaitForPendingFinalizers();& (Get-WindowsExe 'reg.exe') unload "HKLM\$hive" 2>&1 | Out-Null;if($LASTEXITCODE -ne 0){Add-ToolkitLog $LogPath "WARNUNG: Registry-Hive $hive nicht entladen."}}}
    return [pscustomobject]@{Pending=($reasons.Count -gt 0);Reasons=$reasons.ToArray();Info=$info.ToArray()}
}

function Invoke-PendingActionsCheck {
    # Gefundenen unvollstaendigen Wartungsvorgang anzeigen und auf Wunsch mit DISM /RevertPendingActions zuruecknehmen.
    # Rueckgabe: 'Keine' | 'Zurueckgenommen' | 'Abgelehnt' | 'FEHLER...'
    param([string]$WindowsRoot,[string]$LogPath,[string]$DismLog,[string]$Scratch)
    $state=Get-OfflineServicingState -WindowsRoot $WindowsRoot -LogPath $LogPath
    foreach($i in $state.Info){Add-ToolkitLog $LogPath "Wartungszustand: $i"}
    if(-not $state.Pending){Add-ToolkitLog $LogPath 'Wartungszustand: kein unvollständiger Update-Vorgang gespeichert.';return 'Keine'}
    Add-ToolkitLog $LogPath 'WARNUNG: Unvollständiger Update-/Wartungsvorgang gefunden:'
    foreach($r in $state.Reasons){Add-ToolkitLog $LogPath "  - $r"}
    Write-Host 'Unvollständiger Update-Vorgang gefunden (siehe oben).' -ForegroundColor Yellow
    $prompt="Im Windows ist ein unvollständiger Update-/Wartungsvorgang gespeichert:`r`n`r`n- "+($state.Reasons -join "`r`n- ")+"`r`n`r`nDas ist eine häufige Ursache für Startschleifen (""Änderungen werden rückgängig gemacht"") und lässt DISM-Reparaturen scheitern (0x800F082F).`r`n`r`nJetzt mit DISM /RevertPendingActions zurücknehmen?"
    if(-not (Confirm-TaskAction -Prompt $prompt -Title 'Unvollständiger Update-Vorgang' -Icon Warning)){Add-ToolkitLog $LogPath 'RevertPendingActions vom Benutzer abgelehnt.';return 'Abgelehnt'}
    $dismArgs=@('/English',("/Image:{0}" -f $WindowsRoot))
    if($Scratch){$dismArgs+=("/ScratchDir:{0}" -f $Scratch)}
    $dismArgs+=@('/Cleanup-Image','/RevertPendingActions',("/LogPath:{0}" -f $DismLog))
    $code=Invoke-NativeLogged (Get-WindowsExe 'dism.exe') $dismArgs 'DISM RevertPendingActions' $LogPath
    if($code -notin 0,3010){return ('FEHLER (0x{0:X8})' -f $code)}
    $after=Get-OfflineServicingState -WindowsRoot $WindowsRoot -LogPath $LogPath
    if($after.Pending){Add-ToolkitLog $LogPath ('Nach RevertPendingActions noch gemeldet (wird beim nächsten Windows-Start abgeschlossen): '+($after.Reasons -join '; '))}
    else{Add-ToolkitLog $LogPath 'Nach RevertPendingActions: kein unvollständiger Vorgang mehr gespeichert.'}
    return 'Zurueckgenommen'
}

# ===================== Registry-Dateien und Sprache des Offline-Windows (1.17) =====================
# Anlass 22.12.2026: SYSTEM-Registry zerstört (Services, Session Manager, SafeBoot nicht mehr erreichbar), CHKDSK sauber,
# DISM/SFC/BCDBoot wirkungslos – die Analyse zeigte "kein eindeutiger Befund". Die Dateien werden direkt gelesen (nur lesend, ohne
# reg load): "reg load" repariert beschädigte Hives stillschweigend und verändert dabei die Kundendatei.
function Initialize-WinLiveHive {
    if('WinLiveHive' -as [type]){return}
    Add-Type -TypeDefinition @'
using System; using System.Collections.Generic; using System.IO; using System.Text;
public sealed class WinLiveHive : IDisposable {
    FileStream fs; uint root; public bool Valid; public bool Dirty; public string Error="";
    public WinLiveHive(string path){
        fs=new FileStream(path,FileMode.Open,FileAccess.Read,FileShare.ReadWrite|FileShare.Delete,65536);
        if(fs.Length<8192){Error="Datei leer oder zu klein";return;}
        byte[] h=At(0,48);
        if(Encoding.ASCII.GetString(h,0,4)!="regf"){Error="keine gültige Registry-Datei";return;}
        Dirty=BitConverter.ToUInt32(h,4)!=BitConverter.ToUInt32(h,8); root=BitConverter.ToUInt32(h,36);
        try{Valid=Sig(root)=="nk";}catch(InvalidDataException){}
        if(!Valid)Error="Hauptschlüssel nicht lesbar";
    }
    public void Dispose(){if(fs!=null){fs.Dispose();fs=null;}}
    byte[] At(long pos,int n){
        if(n<0||pos<0||pos+n>fs.Length)throw new InvalidDataException("Zeiger außerhalb der Datei");
        byte[] b=new byte[n];fs.Seek(pos,SeekOrigin.Begin);int r=0;while(r<n){int k=fs.Read(b,r,n-r);if(k<=0)throw new InvalidDataException("Dateiende");r+=k;}return b;
    }
    byte[] Cell(uint off,int n){return At(4096L+off+4,n);}
    string Sig(uint off){return Encoding.ASCII.GetString(Cell(off,2));}
    string KeyName(uint off,byte[] k){int n=BitConverter.ToUInt16(k,72);byte[] s=At(4096L+off+4+76,n);return (BitConverter.ToUInt16(k,2)&0x20)!=0?Encoding.GetEncoding(28591).GetString(s):Encoding.Unicode.GetString(s);}
    byte[] Key(uint off){byte[] k=Cell(off,76);if(k[0]!='n'||k[1]!='k')throw new InvalidDataException("Schlüssel beschädigt");return k;}
    void Kids(uint list,List<uint> res,int depth){
        if(depth>4)throw new InvalidDataException("Schlüsselliste beschädigt");
        byte[] h=Cell(list,4);string s=Encoding.ASCII.GetString(h,0,2);int n=BitConverter.ToUInt16(h,2);
        int w=(s=="lf"||s=="lh")?8:(s=="li"||s=="ri")?4:0;if(w==0)throw new InvalidDataException("Schlüsselliste beschädigt");
        byte[] d=At(4096L+list+8,n*w);
        for(int i=0;i<n;i++){uint o=BitConverter.ToUInt32(d,i*w);if(s=="ri")Kids(o,res,depth+1);else res.Add(o);}
    }
    List<uint> Children(uint off){var r=new List<uint>();byte[] k=Key(off);if(BitConverter.ToUInt32(k,20)>0)Kids(BitConverter.ToUInt32(k,28),r,0);return r;}
    bool Find(string path,out uint off){
        off=root;
        foreach(string part in path.Split(new[]{'\\'},StringSplitOptions.RemoveEmptyEntries)){
            bool hit=false;foreach(uint c in Children(off)){if(string.Equals(KeyName(c,Key(c)),part,StringComparison.OrdinalIgnoreCase)){off=c;hit=true;break;}}
            if(!hit)return false;
        }
        return true;
    }
    public bool Exists(string path){try{uint o;return Find(path,out o);}catch(InvalidDataException){return false;}}
    // Namen der Unterschlüssel; null = Schlüssel fehlt oder Liste beschädigt
    public string[] SubKeys(string path){
        try{uint o;if(!Find(path,out o))return null;var r=new List<string>();foreach(uint c in Children(o)){try{r.Add(KeyName(c,Key(c)));}catch(InvalidDataException){}}return r.ToArray();}catch(InvalidDataException){return null;}
    }
    // REG_SZ/EXPAND/MULTI als Text, REG_DWORD als Zahl; null = nicht vorhanden
    public object Value(string path,string name){
        try{
            uint o;if(!Find(path,out o))return null;byte[] k=Key(o);int n=(int)BitConverter.ToUInt32(k,36);if(n<=0||n>65535)return null;
            byte[] l=Cell(BitConverter.ToUInt32(k,40),n*4);
            for(int i=0;i<n;i++){
                uint v=BitConverter.ToUInt32(l,i*4);byte[] h=Cell(v,20);if(h[0]!='v'||h[1]!='k')continue;
                int nl=BitConverter.ToUInt16(h,2);byte[] nb=At(4096L+v+24,nl);string vn=(BitConverter.ToUInt16(h,16)&1)!=0?Encoding.GetEncoding(28591).GetString(nb):Encoding.Unicode.GetString(nb);
                if(!string.Equals(vn,name,StringComparison.OrdinalIgnoreCase))continue;
                uint len=BitConverter.ToUInt32(h,4);uint type=BitConverter.ToUInt32(h,12);byte[] d;
                if((len&0x80000000)!=0){d=new byte[4];Array.Copy(h,8,d,0,4);len&=0x7fffffff;}else{if(len>16344)return null;d=Cell(BitConverter.ToUInt32(h,8),(int)len);}
                if(type==4)return (int)BitConverter.ToUInt32(d,0);
                if(type==1||type==2||type==7)return Encoding.Unicode.GetString(d,0,(int)Math.Min(len,(uint)d.Length)).TrimEnd('\0').Replace('\0',';');
                return null;
            }
        }catch(InvalidDataException){}
        return null;
    }
}
'@
}

function Get-HiveProblems {
    # Fehlende Kernbereiche einer Registry-Datei. Rückgabe: Texte (leer = vollständig); $script:HiveDirty = nicht sauber geschlossen.
    param([string]$Path,[ValidateSet('SYSTEM','SOFTWARE')][string]$Kind)
    $script:HiveDirty=$false;$problems=@();$hive=$null
    Initialize-WinLiveHive
    if(-not [IO.File]::Exists($Path)){return @("$Kind`: Datei fehlt")}
    try{
        $hive=New-Object WinLiveHive $Path;$script:HiveDirty=$hive.Dirty
        if(-not $hive.Valid){return @("$Kind`: $($hive.Error)")}
        if($Kind -eq 'SYSTEM'){
            $current=$hive.Value('Select','Current')
            if($null -eq $current){return @('SYSTEM: Auswahl des Steuersatzes (Select\Current) fehlt')}
            $cs='ControlSet{0:D3}' -f [int]$current
            if(-not $hive.Exists($cs)){return @("SYSTEM: aktiver Steuersatz $cs fehlt")}
            $services=$hive.SubKeys("$cs\Services");$control=$hive.SubKeys("$cs\Control")
            if($null -eq $services){$problems+='SYSTEM: Dienste und Treiber (Services) fehlen'}elseif($services.Count -lt 100){$problems+="SYSTEM: nur $($services.Count) Dienste/Treiber (Services) vorhanden"}
            elseif(-not @($services | Where-Object {$_ -eq 'disk'}).Count){$problems+='SYSTEM: Festplattentreiber (Services\disk) fehlt'}
            if($null -eq $control){$problems+='SYSTEM: Systemeinstellungen (Control) fehlen'}else{
                foreach($need in 'Session Manager','SafeBoot','Class'){if($control -notcontains $need){$problems+="SYSTEM: Control\$need fehlt"}}
            }
        }else{
            foreach($need in 'Classes','Microsoft\Windows\CurrentVersion','Microsoft\Windows NT\CurrentVersion'){if(-not $hive.Exists($need)){$problems+="SOFTWARE: $need fehlt"}}
        }
    }finally{if($hive){$hive.Dispose()}}
    return $problems
}

function Test-OfflineRegistry {
    # Prüft SYSTEM und SOFTWARE des Offline-Windows auf Vollständigkeit (nur lesend). Rückgabe: Damaged, Problems, RegBack, RegBackUsable.
    param([string]$WindowsRoot,[string]$LogPath)
    $config=Join-Path $WindowsRoot 'Windows\System32\config';$all=@()
    foreach($kind in 'SYSTEM','SOFTWARE'){
        $path=Join-Path $config $kind;$found=@()
        try{
            $found=@(Get-HiveProblems -Path $path -Kind $kind)
            if($found.Count -and $script:HiveDirty){
                # Nicht sauber geschlossen: Änderungen stehen evtl. noch in.LOG1/.LOG2. An einer KOPIE einspielen lassen und erneut prüfen.
                Add-ToolkitLog $LogPath "Registry $kind nicht sauber geschlossen: Prüfung an einer Kopie mit eingespieltem Änderungsprotokoll."
                $tmp=Join-Path ([IO.Path]::GetTempPath()) ('wl_hive_'+[guid]::NewGuid().ToString('N'));New-Item -ItemType Directory -Path $tmp -Force | Out-Null
                try{
                    foreach($s in '','.LOG1','.LOG2'){if([IO.File]::Exists($path+$s)){[IO.File]::Copy($path+$s,(Join-Path $tmp ($kind+$s)));[IO.File]::SetAttributes((Join-Path $tmp ($kind+$s)),'Normal')}}
                    $name='WinLiveChk_'+[guid]::NewGuid().ToString('N').Substring(0,8);$eap=$ErrorActionPreference;$ErrorActionPreference='Continue'
                    try{& (Get-WindowsExe 'reg.exe') load "HKLM\$name" (Join-Path $tmp $kind) 2>&1 | Out-Null;$ok=($LASTEXITCODE -eq 0);if($ok){& (Get-WindowsExe 'reg.exe') unload "HKLM\$name" 2>&1 | Out-Null}}finally{$ErrorActionPreference=$eap}
                    if($ok){$found=@(Get-HiveProblems -Path (Join-Path $tmp $kind) -Kind $kind)}
                }finally{Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue}
            }
        }catch{Add-ToolkitLog $LogPath "WARNUNG: Registry $kind nicht prüfbar: $($_.Exception.Message)";$found=@()}
        $all+=$found
    }
    # RegBack: Windows 10/11 legt dort normalerweise nichts mehr ab (0 Byte); eine vollständige ältere Kopie wäre ein Rettungsweg.
    $usable=$false;$backText=''
    if($all.Count){
        $back=Join-Path $config 'RegBack\SYSTEM'
        try{
            if([IO.File]::Exists($back) -and ([IO.FileInfo]$back).Length -gt 1MB -and -not @(Get-HiveProblems -Path $back -Kind SYSTEM).Count){$usable=$true;$backText=('vollständige Kopie der SYSTEM-Registry vom {0:dd.MM.yyyy HH:mm} in config\RegBack' -f ([IO.FileInfo]$back).LastWriteTime)}
            else{$backText='keine brauchbare Kopie in config\RegBack'}
        }catch{$backText='config\RegBack nicht prüfbar'}
    }
    foreach($p in $all){Add-ToolkitLog $LogPath "WARNUNG: Registry beschädigt – $p"}
    if(-not $all.Count){Add-ToolkitLog $LogPath 'Registry (SYSTEM, SOFTWARE): Kernbereiche vollständig.'}
    return [pscustomobject]@{Damaged=($all.Count -gt 0);Problems=$all;RegBack=$backText;RegBackUsable=$usable}
}

function ConvertTo-LanguageName {
    # 'nl-nl' -> 'nl-NL'; unbekannt -> ''
    param([string]$Text)
    if($Text -notmatch '^(?i)[a-z]{2,3}(-[a-z0-9]{2,8})+$'){return ''}
    try{return [Globalization.CultureInfo]::GetCultureInfo($Text).Name}catch{return ''}
}

function Get-OfflineLanguageInfo {
    # Sprachen des Offline-Windows ohne DISM (beliebige Sprachpakete): Default + Installed. Quellen: SYSTEM (InstallLanguage), sonst Sprachpakete in SOFTWARE.
    param([string]$WindowsRoot)
    if($script:OfflineLanguageCache -and $script:OfflineLanguageCache.Root -eq $WindowsRoot){return $script:OfflineLanguageCache}
    $default='';$installed=@();$config=Join-Path $WindowsRoot 'Windows\System32\config';Initialize-WinLiveHive
    $hive=$null
    try{$hive=New-Object WinLiveHive (Join-Path $config 'SYSTEM')
        if($hive.Valid){$cs='ControlSet{0:D3}' -f [int]$hive.Value('Select','Current');$id=[string]$hive.Value("$cs\Control\Nls\Language",'InstallLanguage')
            if($id -match '^[0-9A-Fa-f]{4}$'){$default=[Globalization.CultureInfo]::GetCultureInfo([Convert]::ToInt32($id,16)).Name}
            $installed+=@($hive.SubKeys("$cs\Control\MUI\UILanguages") | ForEach-Object {ConvertTo-LanguageName $_})}
    }catch{}finally{if($hive){$hive.Dispose();$hive=$null}}
    try{$hive=New-Object WinLiveHive (Join-Path $config 'SOFTWARE')
        if($hive.Valid){$base='Microsoft\Windows\CurrentVersion\Component Based Servicing\Packages'
            foreach($n in @($hive.SubKeys($base) | Where-Object {$_ -match '^Microsoft-Windows-(Client|Server)[^~]*LanguagePack-Package~'})){
                $lang=ConvertTo-LanguageName ($n.Split('~')[3])
                if($lang -and $installed -notcontains $lang -and [string]$hive.Value("$base\$n",'CurrentState') -eq '112'){$installed+=$lang}}}
    }catch{}finally{if($hive){$hive.Dispose()}}
    $installed=@($installed | Where-Object {$_} | Sort-Object -Unique)
    $certain=[bool]$default -or @($installed | Where-Object {$_ -ne 'en-US'}).Count -le 1   # mehrere Sprachpakete und SYSTEM nicht lesbar -> Hauptsprache unsicher
    if(-not $default -and $installed.Count){$default=@(@($installed | Where-Object {$_ -ne 'en-US'})+$installed)[0]}
    $script:OfflineLanguageCache=[pscustomobject]@{Root=$WindowsRoot;Default=$default;Installed=$installed;Certain=$certain}
    return $script:OfflineLanguageCache
}

function Get-BootLocale {
    # Sprache der Startmeldungen für BCDBoot: Sprache des Kunden-Windows, falls dort Startdateien dafür liegen; sonst Deutsch bzw. Englisch.
    param([string]$WindowsRoot,[string]$Firmware)
    $dir=Join-Path $WindowsRoot $(if($Firmware -eq 'UEFI'){'Windows\Boot\EFI'}else{'Windows\Boot\PCAT'})
    $lang='';try{$lang=(Get-OfflineLanguageInfo -WindowsRoot $WindowsRoot).Default}catch{}
    foreach($l in $lang,'de-DE','en-US'){if($l -and (Test-Path -LiteralPath (Join-Path $dir $l) -PathType Container)){return $l}}
    return 'de-DE'
}

# ---- Beschädigte Systemdateien nach Sprache
$script:CriticalLanguageFiles='(?i)^(winload|winresume|bootmgr|bootmgfw|memtest|ntoskrnl|hal|ntdll|kernel32|kernelbase|user32|win32k\w*|winlogon|logonui|smss|csrss|services|lsass|authui)\.'

function Get-ComponentLanguage {
    # Sprache einer WinSxS-Komponente: Kulturfeld im Namen, bei Sprachfunktionen (OCR, Sprachausgabe, Handschrift) aus dem Namen. '' = sprachneutral.
    param([string]$Component)
    $m=[regex]::Match($Component,'(?i)_\d+\.\d+\.\d+\.\d+_([a-z]{2,3}(?:-[a-z0-9]{2,8})+)_[0-9a-f]{16}')
    if(-not $m.Success){$m=[regex]::Match($Component,'(?i)-(?:ocr|speech|texttospeech|handwriting|hwr)(?:-[a-z]+)?-([a-z]{2,3}-[a-z]{2})(?:-|_|\.|$)')}
    if($m.Success){return (ConvertTo-LanguageName $m.Groups[1].Value)}
    return ''
}

function Format-LanguageCounts {
    # 'nl-NL 9, en-US 1'
    param([object[]]$Items)
    return (@($Items | Where-Object {$_ -and $_.Language} | Group-Object Language | Sort-Object @{e='Count';Descending=$true},Name | ForEach-Object {'{0} {1}' -f $_.Name,$_.Count}) -join ', ')
}

function Test-OnlyLanguageFiles {
    # Betrifft der Rest nur Sprachdateien, die für den Start unwichtig sind?
    param([object[]]$Items)
    $list=@($Items | Where-Object {$_})
    return ($list.Count -gt 0 -and -not @($list | Where-Object {-not $_.Language -or $_.File -match $script:CriticalLanguageFiles}).Count)
}

# ---- Windows-Startreparatur (SrtTrail.txt) in jeder Windows-Sprache
# Wortstämme für "beschädigt" (Ursachentext ist übersetzt): de en nl fr es pt it pl cs sk ru uk tr sv da nb hu ro fi hr
$script:SrtCorruptPattern='(?i)Startbinär|boot binary|beschädigt|corrupt|beschadigd|corrompu|endommag|dañad|danificad|corromp|danneggiat|uszkodz|poškozen|poškoden|повреж|пошкодж|bozuk|bozul|skadad|skadet|beskadiget|sérült|deteriorat|vioittun|oštećen'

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

function Get-StartupRepairInfo {
    # Wertet das Protokoll der Windows-Startreparatur (WinRE) aus: Windows\System32\LogFiles\Srt\SrtTrail.txt (+ SrtTrail.log), Windows-Sprache beliebig.
    param([string]$WindowsRoot,[string]$LogPath)
    $dir=Join-Path $WindowsRoot 'Windows\System32\LogFiles\Srt'
    $txt=Join-Path $dir 'SrtTrail.txt'
    if(-not (Test-Path -LiteralPath $txt -PathType Leaf)){return $null}
    $language='';try{$language=(Get-OfflineLanguageInfo -WindowsRoot $WindowsRoot).Default}catch{}
    $parsed=ConvertFrom-SrtTrail -Lines @(Get-SharedLogLines $txt) -Language $language
    $lastBoot=$parsed.LastBoot;$attempts=$parsed.Attempts;$causes=$parsed.Causes
    $tokens=@()
    $bin=Join-Path $dir 'SrtTrail.log'
    if(Test-Path -LiteralPath $bin -PathType Leaf){
        try{
            $stream=[IO.FileStream]::new($bin,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]'ReadWrite,Delete')
            try{$buf=New-Object byte[] $stream.Length;[void]$stream.Read($buf,0,$buf.Length)}finally{$stream.Dispose()}
            $tokens=@([regex]::Matches([Text.Encoding]::Unicode.GetString($buf),'\b(Faulty\w+|\w+Corrupt\w*|Bad\w+Driver\w*)\b') | ForEach-Object Value | Select-Object -Unique)
        }catch{}
    }
    $lastBootDate=$parsed.LastBootDate
    if($lastBootDate){$lastBoot=$lastBootDate.ToString('dd.MM.yyyy HH:mm')+' Uhr'}
    $attemptCount=0;[void][int]::TryParse($attempts,[ref]$attemptCount)
    $info=[pscustomobject]@{LastBoot=$lastBoot;LastBootDate=$lastBootDate;Attempts=$attempts;AttemptCount=$attemptCount;Causes=@($causes);Recognised=$parsed.Recognised;Language=$language;Tokens=$tokens;FaultyLcu=($tokens -contains 'FaultyLCUInstalled');FileTime=(Get-Item -LiteralPath $txt -Force).LastWriteTime}
    Add-ToolkitLog $LogPath ("Windows-Startreparatur (SrtTrail): letzter erfolgreicher Start {0}; Reparaturversuche {1}; Ursache: {2}{3}" -f $(if($lastBoot){$lastBoot}else{'unbekannt'}),$(if($attempts){$attempts}else{'?'}),$(if($causes.Count){$causes -join ' | '}elseif(-not $parsed.Recognised){'Protokoll nicht auswertbar'}else{'keine angegeben'}),$(if($tokens.Count){' ['+($tokens -join ', ')+']'}else{''}))
    return $info
}

function Add-StartupRepairReport {
    # Befund der Windows-Startreparatur kundentauglich in den Bericht.
    param($Info)
    if(-not $Info){return}
    $text='Startreparatur von Windows'
    if($Info.Attempts){$text+=" $($Info.Attempts)x erfolglos"}
    if($Info.LastBoot){$text+=", letzter erfolgreicher Start: $($Info.LastBoot)"}
    if($Info.PSObject.Properties['LastRun'] -and $Info.LastRun){$text+=(", danach lief Windows ohne Neustart bis {0:dd.MM.yyyy HH:mm} Uhr" -f $Info.LastRun)}
    Add-ReportDetail 'Befund beim Start' $text
    if($Info.Causes.Count){Add-ReportDetail 'Ermittelte Fehlerursache' (($Info.Causes -join '; ')+$(if($Info.FaultyLcu){' (fehlerhaftes kumulatives Windows-Update)'}else{''}))}
}

function Get-WimField {
    param([string[]]$Lines,[string]$Name)
    # Erst ab der Zeile "Index :" lesen; davor steht der DISM-Kopf mit "Version: 10.0.xxxxx" (Version des DISM-Programms).
    $rx='^\s*'+[regex]::Escape($Name)+'\s*:\s*(.*?)\s*$'
    $started=$false
    foreach($line in $Lines){
        if(-not $started){if([regex]::IsMatch([string]$line,'^\s*Index\s*:')){$started=$true}else{continue}}
        $m=[regex]::Match([string]$line,$rx)
        if($m.Success){return $m.Groups[1].Value}
    }
    return ''
}

function Get-WimLanguages {
    # "Languages :" steht allein in der Zeile, die Sprachen folgen eingerueckt in den naechsten Zeilen.
    param([string[]]$Lines)
    $result=@();$inBlock=$false
    foreach($line in $Lines){
        $m=[regex]::Match([string]$line,'^\s*Languages\s*:\s*(.*?)\s*$')
        if($m.Success){
            $inBlock=$true
            foreach($x in [regex]::Matches($m.Groups[1].Value,'(?i)\b[a-z]{2,3}(?:-[a-z0-9]{2,8})+\b')){$result+=$x.Value}
            continue
        }
        if($inBlock){
            $l=[regex]::Match([string]$line,'^\s+([A-Za-z]{2,3}(?:-[A-Za-z0-9]{2,8})+)')
            if($l.Success){$result+=$l.Groups[1].Value}else{break}
        }
    }
    return @($result)
}

function Get-OfflineLanguage {
    param([string]$WindowsRoot,[string]$LogPath)
    try{
        $lines=Invoke-NativeCapture (Get-WindowsExe 'dism.exe') @('/English',"/Image:$WindowsRoot",'/Get-Intl') 'Offline-Sprache' $LogPath
        foreach($line in $lines){
            $m=[regex]::Match([string]$line,'^\s*Default system UI language\s*:\s*([A-Za-z]{2,3}(?:-[A-Za-z0-9]{2,8})+)')
            if($m.Success){return $m.Groups[1].Value}
        }
    }catch{Add-ToolkitLog $LogPath "Sprache per DISM nicht ermittelbar: $($_.Exception.Message)"}
    try{$info=Get-OfflineLanguageInfo -WindowsRoot $WindowsRoot;if($info.Default){Add-ToolkitLog $LogPath ("Sprache laut Registry: {0} (installierte Sprachpakete: {1})" -f $info.Default,$(if($info.Installed.Count){$info.Installed -join ', '}else{'unbekannt'}));return $info.Default}}catch{}
    return ''
}

function Get-OfflineCurrentEdition {
    param([string]$WindowsRoot,[string]$LogPath)
    try{
        $lines=Invoke-NativeCapture (Get-WindowsExe 'dism.exe') @('/English',"/Image:$WindowsRoot",'/Get-CurrentEdition') 'Offline-Edition (DISM)' $LogPath
        foreach($line in $lines){
            $m=[regex]::Match([string]$line,'^\s*Current Edition\s*:\s*(\S+)')
            if($m.Success){return $m.Groups[1].Value}
        }
    }catch{Add-ToolkitLog $LogPath "Edition (DISM) konnte nicht ermittelt werden: $($_.Exception.Message)"}
    return ''
}

function Select-MatchingWimIndex {
    param([string]$WindowsRoot,[string]$WimFile,[string]$LogPath)
    $target=Get-OfflineWindowsMetadata -WindowsRoot $WindowsRoot -LogPath $LogPath
    $targetLanguage=Get-OfflineLanguage -WindowsRoot $WindowsRoot -LogPath $LogPath
    if($targetLanguage){$target.Language=$targetLanguage}
    else{Add-ToolkitLog $LogPath 'WARNUNG: Sprache des Zielsystems nicht ermittelt; die Sprachpruefung des Abbilds ist deaktiviert.'}
    $dismEdition=Get-OfflineCurrentEdition -WindowsRoot $WindowsRoot -LogPath $LogPath
    if($dismEdition -and $dismEdition -ine $target.Edition){
        Add-ToolkitLog $LogPath ("WARNUNG: Edition laut Registry ({0}) und laut DISM ({1}) weichen ab." -f $target.Edition,$dismEdition)
        Write-Host ("WARNUNG: Edition laut Registry: {0}, laut DISM: {1}. Bitte pruefen." -f $target.Edition,$dismEdition) -ForegroundColor Yellow
    }
    Add-ToolkitLog $LogPath ("Erkanntes Zielsystem: {0} | Edition {1} | Build {2} | Architektur {3} | Sprache {4} (Registry ProductName: {5})" -f $target.Family,$target.Edition,$target.Build,$target.Arch,$target.Language,$target.Product)
    $expected=@($target.Build)
    if($target.Version -eq '23H2' -and $target.Build -eq '22631'){$expected+='22621'}
    if($target.Version -eq '22H2' -and $target.Build -eq '19045'){$expected+='19041'}
    if($target.Version -eq '25H2' -and $target.Build -eq '26200'){$expected+='26100'}
    $dism=Get-WindowsExe 'dism.exe'
    $overview=Invoke-NativeCapture $dism @('/English','/Get-WimInfo',("/WimFile:{0}" -f $WimFile)) 'WIM-Uebersicht' $LogPath
    $indexes=@()
    foreach($line in $overview){$m=[regex]::Match([string]$line,'^\s*Index\s*:\s*(\d+)\s*$');if($m.Success){$indexes+=[int]$m.Groups[1].Value}}
    if(-not $indexes.Count){throw "In $(Split-Path -Leaf $WimFile) wurden keine Image-Indizes gefunden."}
    $candidates=New-Object 'System.Collections.Generic.List[object]';$imageSummaries=New-Object 'System.Collections.Generic.List[string]'
    foreach($index in $indexes){
        $lines=Invoke-NativeCapture $dism @('/English','/Get-WimInfo',("/WimFile:{0}" -f $WimFile),("/Index:{0}" -f $index)) "WIM-Index $index" $LogPath
        $edition=Get-WimField $lines 'Edition';$version=Get-WimField $lines 'Version';$archText=Get-WimField $lines 'Architecture';$name=Get-WimField $lines 'Name';$spBuild=Get-WimField $lines 'ServicePack Build'
        $imageLanguages=@(Get-WimLanguages $lines);$languageText=($imageLanguages -join ', ')
        $vm=[regex]::Match($version,'^\d+\.\d+\.(\d+)');$build=if($vm.Success){$vm.Groups[1].Value}else{''}
        $arch=switch($archText.Trim().ToLowerInvariant()){'x64'{'x64'}'amd64'{'x64'}'arm64'{'ARM64'}'x86'{'x86'}default{''}}
        $languageOK=$true
        if($target.Language){$languageOK=($target.Language -in $imageLanguages)}
        $imageFamily=Get-WindowsFamily $build
        $summary="Index $index | $imageFamily | $edition | Build $build | $archText | $languageText"
        [void]$imageSummaries.Add($summary)
        Write-Host ("Index {0}: {1} | {2} | Build {3} | {4} | {5}" -f $index,$name,$edition,$build,$archText,$languageText)
        if($imageFamily -eq $target.Family -and $edition -ieq $target.Edition -and $build -in $expected -and $arch -ieq $target.Arch){[void]$candidates.Add([pscustomobject]@{Index=$index;Name=$name;Family=$imageFamily;Edition=$edition;Build=$build;Arch=$arch;Language=$languageText;Languages=$imageLanguages;LanguageOK=$languageOK;Revision=$spBuild})}
    }
    if(-not $candidates.Count){
        Add-ToolkitLog $LogPath ("Kein kompatibles Abbild für {0} Build {1}, Edition {2}, Architektur {3}, Sprache {4}. Verfügbare Abbildindizes: {5}" -f $target.Family,$target.Build,$target.Edition,$target.Arch,$target.Language,($imageSummaries -join ' || '))
        throw ("Kein passendes Windows-Image in {0} gefunden. Ziel ist {1} Build {2}, Edition {3}; es werden nur Images derselben Windows-Generation, Edition und Architektur akzeptiert. Verfügbare Indizes stehen im Protokoll." -f (Split-Path -Leaf $WimFile),$target.Family,$target.Build,$target.Edition)
    }
    # Andere Sprache (22.12.2026: Windows mit niederländischem Sprachpaket, deutsches Abbild): sprachneutrale Dateien lassen sich trotzdem reparieren.
    $candidates=@(@($candidates.ToArray() | Where-Object {$_.LanguageOK})+@($candidates.ToArray() | Where-Object {-not $_.LanguageOK}))
    # Auswahl per Klick (2.28): passende Abbilder als Zeilen; die Wahl ist zugleich die Bestätigung.
    $items=@($candidates | ForEach-Object {@{Title=('Index {0}: {1}' -f $_.Index,$_.Name);Sub=('Edition {0} · Build {1}{2} · {3} · {4} · {5}' -f $_.Edition,$_.Build,$(if($_.Revision){'.'+$_.Revision}else{''}),$_.Arch,$_.Language,(Split-Path -Leaf $WimFile))+$(if($_.LanguageOK){''}else{' · repariert nur sprachneutrale Dateien'});Short=('Index {0}' -f $_.Index);Badge=$(if($_.LanguageOK){'passt'}else{'andere Sprache'});BadgeKind=$(if($_.LanguageOK){'green'}else{'orange'})}})
    $prompt=('Kunden-Windows: {0} {1}, Build {2}, {3}, {4}. Dieses Abbild wird als Reparaturquelle für DISM verwendet:' -f $target.Family,$target.Edition,$target.Build,$target.Arch,$target.Language)
    $index=Read-TaskChoice -Prompt $prompt -Title 'Windows-Abbild bestätigen' -Items $items -Default 0 -Nav 'Abbild'
    if($index -lt 0){throw 'WIM-Index nicht bestaetigt; Reparatur abgebrochen.'}
    $selected=$candidates[$index]
    $selectedText=("Index {0}: {1} | Edition {2} | Build {3} | {4} | {5}" -f $selected.Index,$selected.Name,$selected.Edition,$selected.Build,$selected.Arch,$selected.Language)
    Write-Host "`nPassender Index: $selectedText" -ForegroundColor Green
    $script:SelectedWimRevision=[string]$selected.Revision;$script:SelectedWimLanguages=@($selected.Languages)
    if(-not $selected.LanguageOK){Add-ToolkitLog $LogPath ("WARNUNG: Windows-Abbild in anderer Sprache ({0}) als das Kunden-Windows ({1}): Sprachdateien lassen sich daraus nicht reparieren, sprachneutrale Dateien schon." -f $selected.Language,$target.Language)}
    $selectedIndex=[int]$selected.Index
    if($selectedIndex -lt 1){throw 'Ungültiger WIM-Index ausgewählt; Abbruch.'}
    return $selectedIndex
}

function Get-PeFirmwareMode {
    $ErrorActionPreference='Continue'
    try{& (Get-WindowsExe 'wpeutil.exe') UpdateBootInfo 2>&1 | Out-Null}catch{}
    try{$value=(Get-ItemProperty -Path 'Registry::HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Control' -Name PEFirmwareType -ErrorAction Stop).PEFirmwareType;if($value -eq 2){return 'UEFI'}elseif($value -eq 1){return 'BIOS'}}catch{}
    return ''
}

function Initialize-WinLiveDisk {
    # Laedt die P/Invoke-Klasse WinLiveDisk (IOCTL-Zugriff auf Datentraeger, ohne WMI) einmalig.
    if(-not ('WinLiveDisk' -as [type])){
        $source=@'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

public static class WinLiveDisk
{
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern SafeFileHandle CreateFile(string lpFileName, uint dwDesiredAccess, uint dwShareMode, IntPtr lpSecurityAttributes, uint dwCreationDisposition, uint dwFlagsAndAttributes, IntPtr hTemplateFile);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool DeviceIoControl(SafeFileHandle hDevice, uint dwIoControlCode, IntPtr lpInBuffer, uint nInBufferSize, IntPtr lpOutBuffer, uint nOutBufferSize, out uint lpBytesReturned, IntPtr lpOverlapped);

    private const uint IOCTL_STORAGE_GET_DEVICE_NUMBER = 0x002D1080;
    private const uint IOCTL_DISK_GET_DRIVE_LAYOUT_EX = 0x00070050;
    private const uint IOCTL_STORAGE_PREDICT_FAILURE = 0x002D1100;
    private const uint IOCTL_STORAGE_QUERY_PROPERTY = 0x002D1400;

    // SMART-Ausfallvorhersage des Datentraegers: "OK", "FAIL" oder "ERR|Win32-Fehler" (z. B. nicht unterstuetzt).
    public static string PredictFailure(int disk)
    {
        IntPtr buf = Marshal.AllocHGlobal(516);
        try
        {
            int error;
            if (!Query("\\\\.\\PhysicalDrive" + disk.ToString(), IOCTL_STORAGE_PREDICT_FAILURE, buf, 516u, out error)) return "ERR|" + error.ToString();
            return Marshal.ReadInt32(buf, 0) != 0 ? "FAIL" : "OK";
        }
        finally { Marshal.FreeHGlobal(buf); }
    }

    // "Hersteller Modell|Bustyp" oder "" (StorageDeviceProperty).
    public static string GetModel(int disk)
    {
        IntPtr inBuf = Marshal.AllocHGlobal(12);
        IntPtr outBuf = Marshal.AllocHGlobal(1024);
        try
        {
            for (int i = 0; i < 12; i++) Marshal.WriteByte(inBuf, i, 0);
            uint[] accesses = new uint[] { 0u, 0x80000000u };
            for (int a = 0; a < accesses.Length; a++)
            {
                using (SafeFileHandle h = CreateFile("\\\\.\\PhysicalDrive" + disk.ToString(), accesses[a], 3u, IntPtr.Zero, 3u, 0u, IntPtr.Zero))
                {
                    if (h.IsInvalid) continue;
                    uint ret;
                    if (!DeviceIoControl(h, IOCTL_STORAGE_QUERY_PROPERTY, inBuf, 12u, outBuf, 1024u, out ret, IntPtr.Zero)) continue;
                    string vendor = ReadAnsi(outBuf, Marshal.ReadInt32(outBuf, 12), ret);
                    string product = ReadAnsi(outBuf, Marshal.ReadInt32(outBuf, 16), ret);
                    return (vendor + " " + product).Trim() + "|" + BusName(Marshal.ReadInt32(outBuf, 28));
                }
            }
            return "";
        }
        finally { Marshal.FreeHGlobal(inBuf); Marshal.FreeHGlobal(outBuf); }
    }

    private static string ReadAnsi(IntPtr buf, int offset, uint length)
    {
        if (offset <= 0 || offset >= length) return "";
        string s = Marshal.PtrToStringAnsi(new IntPtr(buf.ToInt64() + offset));
        return s == null ? "" : s.Trim();
    }

    private static string BusName(int type)
    {
        switch (type)
        {
            case 1: return "SCSI";
            case 3: return "ATA";
            case 4: return "1394";
            case 6: return "Fibre Channel";
            case 7: return "USB";
            case 8: return "RAID";
            case 9: return "iSCSI";
            case 10: return "SAS";
            case 11: return "SATA";
            case 12: return "SD";
            case 13: return "MMC";
            case 14: return "Virtuell";
            case 15: return "Virtuell (Datei)";
            case 17: return "NVMe";
            default: return "Bustyp " + type.ToString();
        }
    }

    private static bool Query(string path, uint code, IntPtr buf, uint size, out int error)
    {
        error = 0;
        uint[] accesses = new uint[] { 0u, 0x80000000u };
        for (int i = 0; i < accesses.Length; i++)
        {
            using (SafeFileHandle h = CreateFile(path, accesses[i], 3u, IntPtr.Zero, 3u, 0u, IntPtr.Zero))
            {
                if (h.IsInvalid) { error = Marshal.GetLastWin32Error(); continue; }
                uint ret;
                if (DeviceIoControl(h, code, IntPtr.Zero, 0u, buf, size, out ret, IntPtr.Zero)) return true;
                error = Marshal.GetLastWin32Error();
            }
        }
        return false;
    }

    // Liefert "Datentraegernummer|Partitionsnummer" oder "" wenn nicht ermittelbar.
    public static string GetVolumeLocation(string driveLetter)
    {
        if (String.IsNullOrEmpty(driveLetter)) return "";
        IntPtr buf = Marshal.AllocHGlobal(64);
        try
        {
            int error;
            if (!Query("\\\\.\\" + driveLetter.Substring(0, 1) + ":", IOCTL_STORAGE_GET_DEVICE_NUMBER, buf, 64u, out error)) return "";
            return Marshal.ReadInt32(buf, 4).ToString() + "|" + Marshal.ReadInt32(buf, 8).ToString();
        }
        finally { Marshal.FreeHGlobal(buf); }
    }

    // Erste Zeile "STYLE|GPT" oder "STYLE|MBR", danach je Partition "PART|Nummer|Typ|Aktiv|GroesseMB". Bei Fehler "ERR|...".
    public static string[] GetLayout(int disk)
    {
        List<string> result = new List<string>();
        int size = 65536;
        IntPtr buf = Marshal.AllocHGlobal(size);
        try
        {
            int error;
            if (!Query("\\\\.\\PhysicalDrive" + disk.ToString(), IOCTL_DISK_GET_DRIVE_LAYOUT_EX, buf, (uint)size, out error))
            {
                result.Add("ERR|Win32-Fehler " + error.ToString());
                return result.ToArray();
            }
            int style = Marshal.ReadInt32(buf, 0);
            int count = Marshal.ReadInt32(buf, 4);
            result.Add("STYLE|" + (style == 1 ? "GPT" : (style == 0 ? "MBR" : "RAW")));
            for (int i = 0; i < count; i++)
            {
                int off = 48 + i * 144;
                if (off + 144 > size) break;
                long length = Marshal.ReadInt64(buf, off + 16);
                int number = Marshal.ReadInt32(buf, off + 24);
                if (number == 0) continue;
                string type;
                int active = 0;
                if (style == 1)
                {
                    byte[] g = new byte[16];
                    Marshal.Copy(new IntPtr(buf.ToInt64() + off + 32), g, 0, 16);
                    type = new Guid(g).ToString("D");
                }
                else
                {
                    type = Marshal.ReadByte(buf, off + 32).ToString("X2");
                    active = Marshal.ReadByte(buf, off + 33) != 0 ? 1 : 0;
                }
                result.Add("PART|" + number.ToString() + "|" + type + "|" + active.ToString() + "|" + (length / 1048576L).ToString());
            }
        }
        finally { Marshal.FreeHGlobal(buf); }
        return result.ToArray();
    }

    // Größe des Datenträgers in Bytes (IOCTL_DISK_GET_LENGTH_INFO) oder -1.
    public static long GetSizeBytes(int disk)
    {
        IntPtr buf = Marshal.AllocHGlobal(8);
        try
        {
            int error;
            if (!Query("\\\\.\\PhysicalDrive" + disk.ToString(), 0x0007405Cu, buf, 8u, out error)) return -1;
            return Marshal.ReadInt64(buf, 0);
        }
        finally { Marshal.FreeHGlobal(buf); }
    }

    // Liefert den Laufwerksbuchstaben der Partition oder "".
    public static string FindLetter(int disk, int partition)
    {
        string wanted = disk.ToString() + "|" + partition.ToString();
        for (char c = 'A'; c <= 'Z'; c++)
        {
            if (GetVolumeLocation(c.ToString()) == wanted) return c.ToString();
        }
        return "";
    }
}
'@
        Add-Type -TypeDefinition $source
    }
}

function Mount-EfiPartition {
    # Findet die Systempartition (ESP bei GPT, aktive Partition bei MBR) auf demselben Datentraeger wie das Kunden-Windows
    # und vergibt bei Bedarf voruebergehend einen Laufwerksbuchstaben. Ohne WMI, damit es auch im WinPE funktioniert.
    param([Parameter(Mandatory=$true)][string]$WindowsDrive,[string]$LogPath)
    $ErrorActionPreference='Continue'
    Initialize-WinLiveDisk
    $winLetter=$WindowsDrive.Substring(0,1).ToUpperInvariant()
    $loc=[WinLiveDisk]::GetVolumeLocation($winLetter)
    if([string]::IsNullOrEmpty($loc)){throw ("Datenträger zu {0}: konnte nicht ermittelt werden." -f $winLetter)}
    $disk=[int]($loc.Split('|')[0])
    $layout=@([WinLiveDisk]::GetLayout($disk))
    if(-not $layout.Count -or ([string]$layout[0]).StartsWith('ERR|')){throw ("Partitionstabelle von Datenträger {0} nicht lesbar: {1}" -f $disk,($layout -join ' '))}
    $style=([string]$layout[0]).Split('|')[1]
    if($style -ne 'GPT' -and $style -ne 'MBR'){throw ("Unbekannter Partitionsstil auf Datenträger {0}: {1}" -f $disk,$style)}
    $parts=@()
    foreach($entry in $layout){
        $f=([string]$entry).Split('|')
        if($f[0] -ne 'PART'){continue}
        $parts+=[pscustomobject]@{Number=[int]$f[1];Type=[string]$f[2];Active=($f[3] -eq '1');SizeMB=[int64]$f[4]}
    }
    $espGuid='c12a7328-f81f-11d2-ba4b-00a0c93ec93b'
    $names=@{'c12a7328-f81f-11d2-ba4b-00a0c93ec93b'='EFI-Systempartition';'e3c9e316-0b5c-4db8-817d-f92df00215ae'='MSR (reserviert)';'ebd0a0a2-b9e5-4433-87c0-68b6b72699c7'='Daten/Windows';'de94bba4-06d1-4d40-a16a-bfd50179d6ac'='Wiederherstellung'}
    Write-Host ("`nPartitionen auf Datenträger {0} ({1}):" -f $disk,$style) -ForegroundColor Cyan
    foreach($p in $parts){
        $label=$p.Type;if($names.ContainsKey($p.Type.ToLowerInvariant())){$label=$names[$p.Type.ToLowerInvariant()]}
        $mark='';if($p.Active){$mark=' [aktiv]'}
        Write-Host ('  Partition {0}: {1} | {2:N0} MB{3}' -f $p.Number,$label,$p.SizeMB,$mark)
    }
    if($style -eq 'GPT'){$candidates=@($parts | Where-Object {$_.Type -ieq $espGuid})}else{$candidates=@($parts | Where-Object {$_.Active})}
    # $sysDisk/$sysStyle: Datentraeger der Systempartition. Kann vom Windows-Datentraeger abweichen.
    $sys=$null;$sysDisk=$disk;$sysStyle=$style;$foreign=@()
    if($candidates.Count -eq 1){$sys=$candidates[0]}
    elseif($candidates.Count -gt 1){Write-Host 'Mehrere mögliche Systempartitionen gefunden.' -ForegroundColor Yellow}
    else{
        # Nach dem Klonen oder einer Installation mit zwei Platten liegt die ESP/aktive Partition oft auf der anderen Platte.
        Write-Host ('Keine Systempartition auf Datenträger {0}. Suche auf den übrigen Datenträgern …' -f $disk) -ForegroundColor Yellow
        $foreign=@(Find-ForeignSystemPartition -WindowsDisk $disk -EspGuid $espGuid)
        foreach($c in $foreign){Write-Host ('  Gefunden: Datenträger {0} ({1}), Partition {2} | {3:N0} MB' -f $c.Disk,$c.Style,$c.Number,$c.SizeMB) -ForegroundColor Yellow}
        Add-ToolkitLog $LogPath ("Systempartition auf anderen Datenträgern: {0} Treffer." -f $foreign.Count)
        if($foreign.Count -eq 1){
            $c=$foreign[0]
            $question=("Auf Datenträger {0} wurde keine Systempartition gefunden.`r`n`r`nGefunden auf einem ANDEREN Datenträger:`r`nDatenträger {1} ({2}), Partition {3}, {4:N0} MB`r`n`r`nDiese Partition für die Bootdateien verwenden? Der PC muss danach von diesem Datenträger starten." -f $disk,$c.Disk,$c.Style,$c.Number,$c.SizeMB)
            if(Confirm-TaskAction -Prompt $question -Title 'Systempartition auf anderem Datenträger' -Icon Warning){$sys=$c;$sysDisk=$c.Disk;$sysStyle=$c.Style}
        }
        if(-not $sys){Write-Host 'Keine Systempartition automatisch übernommen.' -ForegroundColor Yellow}
    }
    if(-not $sys){
        $numbers=@($parts | ForEach-Object {[string]$_.Number})
        $hint=("Nummer der Systempartition (EFI/aktiv) auf Datenträger {0} eingeben ({1})" -f $disk,($numbers -join ', '))
        if($foreign.Count){$hint+=(" oder Datenträger:Partition eines Treffers ({0})" -f (($foreign | ForEach-Object {'{0}:{1}' -f $_.Disk,$_.Number}) -join ', '))}
        while($true){
            $answer=Read-TaskInput -Prompt $hint -Title 'Systempartition auswählen'
            if($null -eq $answer){throw 'Auswahl der Systempartition abgebrochen.'}
            $answer=$answer.Trim()
            $pick=$foreign | Where-Object {('{0}:{1}' -f $_.Disk,$_.Number) -eq $answer} | Select-Object -First 1
            if($pick){$sys=$pick;$sysDisk=$pick.Disk;$sysStyle=$pick.Style;break}
            $pick=$parts | Where-Object {[string]$_.Number -eq $answer} | Select-Object -First 1
            if($pick){$sys=$pick;break}
            Write-Host 'Ungültige Partitionsnummer.' -ForegroundColor Yellow
        }
    }
    # Firmwaremodus aus dem Partitionsstil des Datentraegers, auf dem die Systempartition liegt (GPT=UEFI, MBR=BIOS).
    $firmware='BIOS';if($sysStyle -eq 'GPT'){$firmware='UEFI'}
    if($sysDisk -ne $disk){Add-ToolkitLog $LogPath ("Systempartition liegt auf Datenträger {0} ({1}), Windows auf Datenträger {2} ({3})." -f $sysDisk,$sysStyle,$disk,$style)}
    $existing=[WinLiveDisk]::FindLetter($sysDisk,$sys.Number)
    if($existing){
        Add-ToolkitLog $LogPath ("Systempartition: Datenträger {0}, Partition {1} ist bereits als {2}: eingebunden." -f $sysDisk,$sys.Number,$existing)
        return [pscustomobject]@{Letter=$existing;Disk=$sysDisk;Part=$sys.Number;Firmware=$firmware;Assigned=$false}
    }
    $used=@([IO.Directory]::GetLogicalDrives() | ForEach-Object {$_.Substring(0,1).ToUpperInvariant()})
    $letter=@('S','T','U','V','W','R','Q','P') | Where-Object {$_ -notin $used} | Select-Object -First 1
    if(-not $letter){throw 'Kein freier Laufwerksbuchstabe für die Systempartition verfügbar.'}
    $file=Join-Path ([IO.Path]::GetTempPath()) 'winlive_esp_assign.txt'
    Set-Content -LiteralPath $file -Encoding ASCII -Value ("select disk {0}`r`nselect partition {1}`r`nassign letter={2}`r`nexit" -f $sysDisk,$sys.Number,$letter)
    Add-ToolkitLog $LogPath ("Weise Systempartition (Datenträger {0}, Partition {1}) voruebergehend {2}: zu." -f $sysDisk,$sys.Number,$letter)
    Invoke-WithOemConsole {& (Get-WindowsExe 'diskpart.exe') /s $file 2>&1 | ForEach-Object {Write-Host ([string]$_)}}
    $ok=$false
    for($try=0;$try -lt 8;$try++){
        if(([WinLiveDisk]::FindLetter($sysDisk,$sys.Number) -eq $letter) -and (Test-Path -LiteralPath ("{0}:\" -f $letter) -PathType Container)){$ok=$true;break}
        Start-Sleep -Milliseconds 700
    }
    if(-not $ok){throw ("Die Systempartition konnte nicht als {0}: eingebunden werden." -f $letter)}
    return [pscustomobject]@{Letter=$letter;Disk=$sysDisk;Part=$sys.Number;Firmware=$firmware;Assigned=$true}
}

function Find-ForeignSystemPartition {
    # Sucht auf allen uebrigen Datentraegern nach einer ESP (GPT) bzw. aktiven Partition (MBR).
    # Ausgenommen: der Windows-Datentraeger selbst und der Live-Stick (Datentraeger von Skript und Abbild-Partition).
    # Der Stick meldet sich ggf. als "Fixed", daher Erkennung ueber die Datentraegernummer statt ueber den Laufwerkstyp.
    # Setzt die Klasse WinLiveDisk voraus (wird in Mount-EfiPartition geladen).
    param([int]$WindowsDisk,[string]$EspGuid)
    $skip=@($WindowsDisk)
    foreach($root in @($script:ToolkitRoot,(Find-DataDrive))){
        if([string]::IsNullOrEmpty($root)){continue}
        $loc=[WinLiveDisk]::GetVolumeLocation(([string]$root).Substring(0,1))
        # CD/DVD liefert z. B. "0|-1" (CD-ROM-Geraet 0, keine Partition) -> NICHT als Datentraeger 0 werten (VM-Test).
        if($loc -and ([string]$loc).Split('|')[1] -ne '-1'){$skip+=[int]($loc.Split('|')[0])}
    }
    # RAM-Disks des PE (PhoenixPE: B: "Ramdisk", MBR mit aktiver Partition) sind keine Kandidaten.
    # Im VM-Test wurde die RAM-Disk sonst als zweite "fremde Systempartition" gefunden.
    foreach($drive in [IO.DriveInfo]::GetDrives()){
        try{
            # X: (Boot-RAM-Disk des PE) bewusst NICHT abfragen: sie ist kein PhysicalDrive, eine zufaellige
            # Geraetenummer koennte sonst einen echten Datentraeger ausschliessen.
            if($drive.Name -ieq ($env:SystemDrive.TrimEnd('\')+'\')){continue}
            $isRam=($drive.DriveType -eq [IO.DriveType]::Ram)
            if(-not $isRam -and $drive.IsReady){$isRam=([string]$drive.VolumeLabel -match '(?i)^ram ?(disk|drive)$')}
            if(-not $isRam){continue}
            $loc=[WinLiveDisk]::GetVolumeLocation($drive.Name.Substring(0,1))
            if($loc -and ([string]$loc).Split('|')[1] -ne '-1'){$skip+=[int]($loc.Split('|')[0])}
        }catch{}
    }
    $found=@()
    for($d=0;$d -lt 32;$d++){
        if($d -in $skip){continue}
        $layout=@([WinLiveDisk]::GetLayout($d))
        if(-not $layout.Count -or ([string]$layout[0]).StartsWith('ERR|')){continue}
        $st=([string]$layout[0]).Split('|')[1]
        if($st -ne 'GPT' -and $st -ne 'MBR'){continue}
        foreach($entry in $layout){
            $f=([string]$entry).Split('|')
            if($f[0] -ne 'PART'){continue}
            if($st -eq 'GPT'){$isSys=($f[2] -ieq $EspGuid)}else{$isSys=($f[3] -eq '1')}
            if($isSys){$found+=[pscustomobject]@{Disk=$d;Style=$st;Number=[int]$f[1];Type=[string]$f[2];SizeMB=[int64]$f[4]}}
        }
    }
    return $found
}

function Dismount-EfiPartition {
    param($Esp,[string]$LogPath)
    if(-not $Esp -or -not $Esp.Assigned){return}
    $ErrorActionPreference='Continue'
    try{
        $file=Join-Path ([IO.Path]::GetTempPath()) 'winlive_esp_remove.txt'
        Set-Content -LiteralPath $file -Encoding ASCII -Value ("select disk {0}`r`nselect partition {1}`r`nremove letter={2}`r`nexit" -f $Esp.Disk,$Esp.Part,$Esp.Letter)
        Invoke-WithOemConsole {& (Get-WindowsExe 'diskpart.exe') /s $file 2>&1 | ForEach-Object {Write-Host ([string]$_)}}
        Add-ToolkitLog $LogPath ("Voruebergehender Laufwerksbuchstabe {0}: wurde wieder entfernt." -f $Esp.Letter)
    }catch{Add-ToolkitLog $LogPath "WARNUNG: Laufwerksbuchstabe konnte nicht entfernt werden: $($_.Exception.Message)"}
}

function Get-SharedLogLines {
    # Liest ein Protokoll, auch wenn DISM/DismHost es noch zum Schreiben offen hat
    # ([IO.File]::ReadLines verlangt FileShare.Read und scheitert dann mit "von einem anderen Prozess verwendet").
    param([string]$Path)
    $lines=New-Object 'System.Collections.Generic.List[string]'
    if(-not (Test-Path -LiteralPath $Path -PathType Leaf)){return $lines.ToArray()}
    for($try=1;$try -le 5;$try++){
        $fs=$null;$sr=$null
        try{
            $fs=New-Object IO.FileStream($Path,[IO.FileMode]::Open,[IO.FileAccess]::Read,([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
            $sr=New-Object IO.StreamReader($fs,$true)
            $lines.Clear()
            while($null -ne ($l=$sr.ReadLine())){[void]$lines.Add($l)}
            break
        }catch{
            if($try -eq 5){throw}
            Start-Sleep -Seconds 2
        }finally{if($sr){$sr.Dispose()}elseif($fs){$fs.Dispose()}}
    }
    return $lines.ToArray()
}

function Get-DismCorruptionSummary {
    # Offene Dateien laut Abschlussliste von DISM ("CSI Payload Corrupt", letzter Stand je Datei; "(Fixed)" = repariert).
    # Rückgabe: Files, Versions, Items (File/Language), Fixed.
    param([string]$DismLog)
    $state=[ordered]@{};$old=[ordered]@{}
    if(Test-Path -LiteralPath $DismLog -PathType Leaf){
        foreach($line in (Get-SharedLogLines $DismLog)){
            if($line.IndexOf('CSI Payload Corrupt',[StringComparison]::Ordinal) -ge 0){
                $m=[regex]::Match($line,'CSI Payload Corrupt\s+(?:\(\w+\)\s*)?(\(Fixed\))?\s*([^\s\\]+)\\(.+?)\s*$')
                if($m.Success){$state[$m.Groups[2].Value+'\'+$m.Groups[3].Value]=$m.Groups[1].Success}
                continue
            }
            if($line.IndexOf('Unable to repair payload file',[StringComparison]::Ordinal) -lt 0){continue}
            $m=[regex]::Match($line,"payload file \(\[l:\d+\]'([^']+)'\).*?component \(\[[^\]]*\]'([^']+)'")
            if($m.Success){$old[$m.Groups[2].Value+'\'+$m.Groups[1].Value]=$false}
        }
    }
    if(-not $state.Count){$state=$old}
    $items=@();$fixed=0;$versions=@{}
    foreach($k in @($state.Keys)){
        if($state[$k]){$fixed++;continue}
        $component=$k.Substring(0,$k.IndexOf('\'));$file=[regex]::Match($k,'[^\\]+$').Value
        $items+=[pscustomobject]@{File=$file;Language=(Get-ComponentLanguage $component)}
        $vm=[regex]::Match($component,'_(\d+\.\d+\.\d+\.\d+)_')
        if($vm.Success){$v=$vm.Groups[1].Value;if($versions.ContainsKey($v)){$versions[$v]=$versions[$v]+1}else{$versions[$v]=1}}
    }
    return [pscustomobject]@{Files=@($items | ForEach-Object {$_.File});Versions=$versions;Items=$items;Fixed=$fixed}
}

function Get-SfcSummary {
    param([string]$SfcLog)
    $repaired=New-Object 'System.Collections.Generic.List[string]'
    $failed=@{}
    if(Test-Path -LiteralPath $SfcLog -PathType Leaf){
        foreach($line in (Get-SharedLogLines $SfcLog)){
            if($line.IndexOf('[SR] ',[StringComparison]::Ordinal) -lt 0){continue}
            $m=[regex]::Match($line,'Cannot repair member file[^'']*''([^'']+)''(?: of ([^,]+))?')
            if($m.Success){
                $c=[regex]::Match($line,'culture (?:\[[^\]]*\])?''([^'']+)''');$lang=''
                if($c.Success){$lang=ConvertTo-LanguageName $c.Groups[1].Value}
                if(-not $lang){$lang=Get-ComponentLanguage $m.Groups[2].Value}
                $key=$m.Groups[1].Value+'|'+$lang
                if(-not $failed.ContainsKey($key)){$failed[$key]=[pscustomobject]@{File=$m.Groups[1].Value;Language=$lang}}
                continue
            }
            $m=[regex]::Match($line,'\[SR\] Repairing file (.+?) from store')
            if($m.Success){[void]$repaired.Add(([regex]::Match($m.Groups[1].Value,'[^\\/]+$')).Value)}
        }
    }
    $items=@($failed.Values | Sort-Object File,Language)
    return [pscustomobject]@{Repaired=@($repaired | Sort-Object -Unique);Failed=@($items | ForEach-Object {$_.File});Items=$items}
}

function Get-CrystalDiskInfoReport {
    # Startet CrystalDiskInfo (im PE unter Programs\CrystalDiskInfo) mit /CopyExit und liefert die Zeilen von DiskInfo.txt.
    # Laeuft das Toolkit von CD/ISO (nicht beschreibbar), wird CrystalDiskInfo vorher ins RAM (X:) kopiert.
    param([string]$LogDir,[string]$LogPath)
    $ErrorActionPreference='Continue'
    $exe=Join-Path (Split-Path -Parent $script:ToolkitRoot) 'CrystalDiskInfo\DiskInfo64.exe'
    if(-not (Test-Path -LiteralPath $exe -PathType Leaf)){Add-ToolkitLog $LogPath "SMART: CrystalDiskInfo nicht gefunden ($exe)."; return $null}
    $work=Split-Path -Parent $exe
    try{$probe=Join-Path $work ('wl_'+[guid]::NewGuid().ToString('N')+'.tmp');[IO.File]::WriteAllText($probe,'x');Remove-Item -LiteralPath $probe -Force -ErrorAction Stop}
    catch{
        $copy=Join-Path ([IO.Path]::GetTempPath()) 'WinLiveCDI'
        if(-not (Test-Path -LiteralPath (Join-Path $copy 'DiskInfo64.exe'))){Copy-Item -LiteralPath $work -Destination $copy -Recurse -Force -ErrorAction SilentlyContinue}
        $work=$copy
    }
    $txt=Join-Path $work 'DiskInfo.txt';Remove-Item -LiteralPath $txt -Force -ErrorAction SilentlyContinue
    Add-ToolkitLog $LogPath "SMART: starte CrystalDiskInfo /CopyExit ($work)"
    try{
        $p=Start-Process -FilePath (Join-Path $work 'DiskInfo64.exe') -ArgumentList '/CopyExit' -WorkingDirectory $work -PassThru -ErrorAction Stop
        if(-not $p.WaitForExit(180000)){try{$p.Kill()}catch{};Add-ToolkitLog $LogPath 'SMART: CrystalDiskInfo reagiert nicht (Zeitlimit 3 min).';return $null}
    }catch{Add-ToolkitLog $LogPath "SMART: CrystalDiskInfo konnte nicht gestartet werden: $($_.Exception.Message)";return $null}
    if(-not (Test-Path -LiteralPath $txt -PathType Leaf)){Add-ToolkitLog $LogPath 'SMART: CrystalDiskInfo hat keinen Bericht erzeugt.';return $null}
    Copy-Item -LiteralPath $txt -Destination (Join-Path $LogDir 'WinRE_SMART_CrystalDiskInfo.txt') -Force -ErrorAction SilentlyContinue
    $lines=@(Get-Content -LiteralPath $txt -Encoding UTF8 -ErrorAction SilentlyContinue)   # CrystalDiskInfo schreibt UTF-8 ohne BOM
    # Bericht liegt im Protokollordner; den Verlauf von CrystalDiskInfo (Smart\<Modell+Seriennummer>) nicht auf dem Stick sammeln.
    foreach($leftover in (Join-Path $work 'Smart'),$txt){if(Test-Path -LiteralPath $leftover){Remove-Item -LiteralPath $leftover -Recurse -Force -ErrorAction SilentlyContinue}}
    return ,$lines
}

# Bekannte SSD-Firmwarefehler (Modellname laut CrystalDiskInfo); gleiche Tabelle wie System-Service-Kit (Python KNOWN_SSD_FIRMWARE_ISSUES,
# PowerShell $script:KnownSsdFirmwareIssues). Micron: Dell KB 000464492 (Techniker-News 21.12.2026) – ab 65.535 h extrem langsam.
$script:KnownSsdFirmwareIssues=@(
    [pscustomobject]@{Name='Micron 5100/5200/5300/5400';Model='(?i)micron.?5[1-4]00|^MTFDD[AV]K\d+T(BY|CB|CC|DC|DD|DN|DS|DT|GA|GB)\b';WarnHours=60000;LimitHours=65535;Note='Firmwarefehler (Dell KB 000464492, Cisco FN74426): ab 65.535 Betriebsstunden extrem langsam, SMART kann unauffällig bleiben. Aus- und Einschalten hilft nur vorübergehend (ca. 1 Stunde). Mindest-Firmware Dell: 5100 L013, 5200 F006, 5300/5400 noch ohne Lösung (Stand 12/2026); Cisco: 5300 D3MC001, 5400 D4CS003'}
)
$script:SsdFirmwareIssue=$null

function Get-SsdFirmwareIssue {
    # Bekannter SSD-Firmwarefehler? -> @{Level='limit'|'warn'|'info';Text} oder $null
    param([string]$Model,[string]$HoursText,[string]$Firmware)
    $hours=$null;$m=[regex]::Match([string]$HoursText,"\d[\d.,' ]*");if($m.Success){$d=$m.Value -replace '\D','';if($d){$hours=[int64]$d}}
    $de=[Globalization.CultureInfo]'de-DE'
    foreach($i in $script:KnownSsdFirmwareIssues){
        if($Model.Trim() -notmatch $i.Model){continue}
        $fw=if($Firmware){', Firmware '+$Firmware}else{''}
        if($null -ne $hours -and $hours -ge ($i.LimitHours-50)){return @{Level='limit';Text=('SSD-FIRMWAREFEHLER {0} ({1}{2}): {3} Betriebsstunden – {4}.' -f $Model,$i.Name,$fw,$hours.ToString('N0',$de),$i.Note)}}
        if($null -ne $hours -and $hours -ge $i.WarnHours){return @{Level='warn';Text=('HINWEIS: {0} ({1}{2}) hat {3} Betriebsstunden – kurz vor der Grenze {4}: {5}.' -f $Model,$i.Name,$fw,$hours.ToString('N0',$de),([int64]$i.LimitHours).ToString('N0',$de),$i.Note)}}
        return @{Level='info';Text=('{0} gehört zu {1}{2} – bekannter Firmwarefehler ab {3} Betriebsstunden (derzeit {4}).' -f $Model,$i.Name,$fw,([int64]$i.LimitHours).ToString('N0',$de),$(if($null -eq $hours){'unbekannt'}else{$hours.ToString('N0',$de)}))}
    }
    return $null
}

function Get-DiskHealth {
    # SMART-Kurzpruefung des Datentraegers mit dem Kunden-Windows (vor CHKDSK). Bricht nie die Reparatur ab.
    # Status: 'Gut' | 'Vorsicht' | 'Schlecht' | 'Unbekannt'
    param([string]$WindowsDrive,[string]$LogDir,[string]$LogPath)
    $ErrorActionPreference='Continue'
    $status='Unbekannt';$details=New-Object 'System.Collections.Generic.List[string]';$script:SsdFirmwareIssue=$null;$script:DiskCrcErrors=@()
    try{
        Initialize-WinLiveDisk
        $letter=$WindowsDrive.Substring(0,1).ToUpperInvariant()
        $loc=[WinLiveDisk]::GetVolumeLocation($letter)
        if($loc -and ([string]$loc).Split('|')[1] -ne '-1'){
            $disk=[int]($loc.Split('|')[0])
            $model=[WinLiveDisk]::GetModel($disk)
            if($model){[void]$details.Add(("Datenträger {0}: {1} ({2})" -f $disk,$model.Split('|')[0],$model.Split('|')[1]));$script:LastDiskModel=$model.Split('|')[0]}
            $pf=[WinLiveDisk]::PredictFailure($disk)
            if($pf -eq 'OK'){$status='Gut';[void]$details.Add('Windows-SMART-Vorhersage: kein Ausfall erwartet')}
            elseif($pf -eq 'FAIL'){$status='Schlecht';[void]$details.Add('Windows-SMART-Vorhersage: AUSFALL WIRD ERWARTET')}
            else{[void]$details.Add(("Windows-SMART-Vorhersage nicht verfügbar ({0})" -f $pf))}
        }else{[void]$details.Add("Datenträger zu $letter`: nicht ermittelbar")}
        $report=Get-CrystalDiskInfoReport -LogDir $LogDir -LogPath $LogPath
        if($report){
            # DiskInfo.txt: Abschnitte je Datentraeger, eingeleitet mit " (n) Modell"; Felder "Name : Wert".
            $blocks=New-Object 'System.Collections.Generic.List[object]';$current=$null
            foreach($line in $report){
                if([string]$line -match '^\s*\(\d+\)\s+\S'){$current=@{};[void]$blocks.Add($current);continue}
                if($current -and [string]$line -match '^C7\s+[_\d]+\s+[_\d]+\s+[_\d]+\s+([0-9A-Fa-f]{8,14})\s'){$rawHex=$Matches[1];$current['CRC']=[Convert]::ToInt64($rawHex.Substring($rawHex.Length-8),16);continue}
                if($current -and [string]$line -match '^\s*([A-Za-z][A-Za-z \-/]*?)\s*:\s*(.*\S)\s*$'){if(-not $current.ContainsKey($Matches[1])){$current[$Matches[1]]=$Matches[2]}}
            }
            # Übertragungsfehler (SMART C7, UltraDMA/CRC) aller SATA-Laufwerke: Kabel/Stecker/Anschluss; Zähler über die gesamte Lebensdauer.
            $script:DiskCrcErrors=@($blocks | Where-Object {$_.ContainsKey('CRC') -and $_['CRC'] -ge 100 -and [string]$_['Interface'] -notmatch '(?i)USB'} | ForEach-Object {[pscustomobject]@{Model=[string]$_['Model'];Letter=[string]$_['Drive Letter'];Count=[int64]$_['CRC']}})
            foreach($ce in $script:DiskCrcErrors){[void]$details.Add(('HINWEIS: {0} ({1}): {2} Übertragungsfehler (CRC) seit Inbetriebnahme – SATA-Kabel, Stecker oder Anschluss prüfen' -f $ce.Model,$ce.Letter,$ce.Count.ToString('N0',[Globalization.CultureInfo]'de-DE')))}
            $hit=$blocks | Where-Object {$_.ContainsKey('Drive Letter') -and ([string]$_['Drive Letter']) -match ("(^|\s){0}:" -f $letter)} | Select-Object -First 1
            if($hit){
                $health=[string]$hit['Health Status']
                if(-not $script:LastDiskModel -and $hit['Model']){$script:LastDiskModel=[string]$hit['Model']}
                [void]$details.Add(("CrystalDiskInfo: {0} | Zustand: {1} | Temperatur: {2} | Betriebsstunden: {3}" -f $hit['Model'],$health,$hit['Temperature'],$hit['Power On Hours']))
                if($health -match '(?i)^(bad|schlecht)'){$status='Schlecht'}
                elseif($health -match '(?i)^(caution|vorsicht)' -and $status -ne 'Schlecht'){$status='Vorsicht'}
                elseif($health -match '(?i)^(good|gut)' -and $status -eq 'Unbekannt'){$status='Gut'}
                $fwIssue=Get-SsdFirmwareIssue -Model ([string]$hit['Model']) -HoursText ([string]$hit['Power On Hours']) -Firmware ([string]$hit['Firmware'])
                if($fwIssue){[void]$details.Add($fwIssue.Text);$script:SsdFirmwareIssue=$fwIssue;if($fwIssue.Level -eq 'limit' -and $status -ne 'Schlecht'){$status='Vorsicht'}}
            }elseif(-not @($blocks | Where-Object {$_.Count}).Count){[void]$details.Add('CrystalDiskInfo: keine Datenträger mit SMART-Daten erkannt (z. B. virtuelle Platte oder RAID-Controller)')}
            else{[void]$details.Add("CrystalDiskInfo: kein Eintrag für Laufwerk $letter`: gefunden (siehe WinRE_SMART_CrystalDiskInfo.txt)")}
        }
    }catch{[void]$details.Add("SMART-Prüfung fehlgeschlagen: $($_.Exception.Message)")}
    foreach($d in $details){Add-ToolkitLog $LogPath "SMART: $d"}
    Add-ToolkitLog $LogPath "SMART: Gesamtzustand des Datenträgers: $status"
    return $status
}

# ===================== Computerschutz und Offline-Sicherungspunkte =====================
# Ein echter Wiederherstellungspunkt laesst sich nur im laufenden Windows anlegen. Offline (PE) wird daher
# (1) der Computerschutz-Status geprueft und (2) vor jeder Aenderung die Registry des Kunden-Windows auf den Stick gesichert.

$script:RestorePointHives=@('SYSTEM','SOFTWARE','COMPONENTS','DRIVERS','SAM','SECURITY','DEFAULT')

function Get-SystemProtectionStatus {
    # Rueckgabe: Enabled ($true/$false/$null = unbekannt), Volumes, PolicyOff, ShadowFiles, NewestShadow, Text
    param([string]$WindowsRoot,[string]$LogPath)
    $ErrorActionPreference='Continue'
    $enabled=$null;$volumes=0;$policyOff=$false
    $hivePath=Join-Path $WindowsRoot 'Windows\System32\Config\SOFTWARE'
    $hive='WinLiveSR_'+$PID+'_'+([guid]::NewGuid().ToString('N').Substring(0,8));$loaded=$false
    try{
        & (Get-WindowsExe 'reg.exe') load "HKLM\$hive" $hivePath 2>&1 | Out-Null
        if($LASTEXITCODE -eq 0){
            $loaded=$true
            # Geschuetzte Laufwerke: SPP\Clients, Wert {09F7EDC5-294E-4180-AF6A-FB0E6A0E9513} (Liste der Volumes)
            $k=[Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("$hive\Microsoft\Windows NT\CurrentVersion\SPP\Clients")
            if($k){try{$v=@($k.GetValue('{09F7EDC5-294E-4180-AF6A-FB0E6A0E9513}') | Where-Object {$_});$volumes=$v.Count;$enabled=($volumes -gt 0)}finally{$k.Close()}}else{$enabled=$false}
            foreach($path in "$hive\Policies\Microsoft\Windows NT\SystemRestore","$hive\Microsoft\Windows NT\CurrentVersion\SystemRestore"){
                $p=[Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($path)
                if($p){try{$d=$p.GetValue('DisableSR');if($null -ne $d -and [int]$d -eq 1){$policyOff=$true}}finally{$p.Close()}}
            }
        }
    }catch{}
    finally{if($loaded){[gc]::Collect();[gc]::WaitForPendingFinalizers();& (Get-WindowsExe 'reg.exe') unload "HKLM\$hive" 2>&1 | Out-Null}}
    if($policyOff){$enabled=$false}
    # Vorhandene Schattenkopien (Wiederherstellungspunkte liegen als VSS-Speicherdateien in "System Volume Information")
    $shadowFiles=0;$newest=$null
    try{
        $svi=Join-Path $WindowsRoot 'System Volume Information'
        $files=@(Get-ChildItem -LiteralPath $svi -Force -File -ErrorAction SilentlyContinue | Where-Object {$_.Name -match '\{3808876b-c176-4e48-b7ae-04046e6cc752\}$'})
        $shadowFiles=$files.Count;if($files.Count){$newest=($files | Sort-Object LastWriteTime -Descending | Select-Object -First 1).LastWriteTime}
    }catch{}
    $text=if($policyOff){'AUS (per Richtlinie DisableSR abgeschaltet)'}elseif($enabled -eq $true){"EIN ($volumes Laufwerk(e) geschützt)"}elseif($enabled -eq $false){'AUS'}else{'unbekannt'}
    if($shadowFiles){$text+=(', Schattenkopie-Speicher vorhanden (zuletzt geändert {0:dd.MM.yyyy HH:mm})' -f $newest)}elseif($enabled){$text+=', keine Wiederherstellungspunkte gefunden'}
    if($LogPath){Add-ToolkitLog $LogPath "Computerschutz (Wiederherstellungspunkte): $text"}
    return [pscustomobject]@{Enabled=$enabled;Volumes=$volumes;PolicyOff=$policyOff;ShadowFiles=$shadowFiles;NewestShadow=$newest;Text=$text}
}

function Get-VolumeSerial {
    param([string]$Root)
    try{$out=(& (Join-Path $env:WINDIR 'System32\cmd.exe') /c ('vol {0}' -f $Root.TrimEnd('\')) 2>$null) -join ' ';$m=[regex]::Match($out,'([0-9A-F]{4}-[0-9A-F]{4})');if($m.Success){return $m.Groups[1].Value}}catch{}
    return ''
}

function New-OfflineRestorePoint {
    # Sichert die Registry des Offline-Windows (+ pending.xml) nach <Datenpartition>\WinLive_Sicherungspunkte\<Zeit>_<Anlass>.
    # Rueckgabe: Pfad oder $null.
    param([string]$WindowsRoot,[string]$DataRoot,[string]$Reason,[string]$LogPath)
    if(-not $DataRoot){Add-ToolkitLog $LogPath 'WARNUNG: Keine Datenpartition für den Sicherungspunkt gefunden.';return $null}
    $config=Join-Path $WindowsRoot 'Windows\System32\config'
    $files=@()
    foreach($h in $script:RestorePointHives){foreach($suffix in '','.LOG1','.LOG2'){$f=Join-Path $config ($h+$suffix);if(Test-Path -LiteralPath $f -PathType Leaf){$files+=Get-Item -LiteralPath $f -Force}}}
    if(-not @($files | Where-Object {$_.Extension -eq ''}).Count){Add-ToolkitLog $LogPath "WARNUNG: Keine Registry-Dateien unter $config gefunden.";return $null}
    $size=($files | Measure-Object Length -Sum).Sum
    try{$free=(New-Object IO.DriveInfo $DataRoot).AvailableFreeSpace;if($free -lt ($size+500MB)){Add-ToolkitLog $LogPath ("WARNUNG: Zu wenig Platz für den Sicherungspunkt auf {0} ({1:N0} MB frei, {2:N0} MB nötig)." -f $DataRoot,($free/1MB),($size/1MB));return $null}}catch{}
    $safeReason=($Reason -replace '[^\p{L}\p{N}-]+','_').Trim('_')
    # Dem Kunden zugeordnet: im Kundenordner (Berichte-Logs\<Kunde>\<Termin>\Sicherungspunkte); ohne Termin wie früher.
    $visit=Get-CurrentVisit
    $pointBase=if($visit){Join-Path $visit.VisitDir 'Sicherungspunkte'}else{Join-Path $DataRoot 'WinLive_Sicherungspunkte'}
    $dest=Join-Path $pointBase ('{0}_{1}' -f (Get-Date -Format 'yyyyMMdd_HHmmss'),$safeReason)
    try{
        New-Item -ItemType Directory -Path (Join-Path $dest 'config') -Force -ErrorAction Stop | Out-Null
        Write-Host ("Lege Offline-Sicherungspunkt an ({0:N0} MB) …" -f ($size/1MB)) -ForegroundColor Cyan
        foreach($f in $files){
            $target=Join-Path (Join-Path $dest 'config') $f.Name
            [IO.File]::Copy($f.FullName,$target,$true)
            if((Get-Item -LiteralPath $target -Force).Length -ne $f.Length){throw "Größenprüfung fehlgeschlagen: $($f.Name)"}
        }
        $pending=Join-Path $WindowsRoot 'Windows\WinSxS\pending.xml'
        if(Test-Path -LiteralPath $pending -PathType Leaf){Copy-Item -LiteralPath $pending -Destination (Join-Path $dest 'pending.xml') -Force}
        $meta=@{}
        try{$md=Get-OfflineWindowsMetadata -WindowsRoot $WindowsRoot -LogPath $null;$meta=@{Build="$($md.Build).$($md.Revision)";Edition=$md.Edition}}catch{}
        $info=@("Erstellt=$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')","Anlass=$Reason","Windows=$WindowsRoot","Seriennummer=$(Get-VolumeSerial $WindowsRoot)","Build=$($meta.Build)","Edition=$($meta.Edition)","Kunde=$($script:ReportCustomer)","Geraet=$(if($visit){$visit.Device})","Termin=$(if($visit){$visit.VisitRel})","Toolkit=$($script:ToolkitVersion)","Dateien=$(($files | ForEach-Object Name) -join ',')","PendingXml=$([bool](Test-Path -LiteralPath (Join-Path $dest 'pending.xml')))")
        [IO.File]::WriteAllLines((Join-Path $dest 'info.txt'),[string[]]$info,[Text.UTF8Encoding]::new($true))
        Add-ToolkitLog $LogPath ("Offline-Sicherungspunkt angelegt: {0} ({1} Dateien, {2:N0} MB, Größen geprüft)" -f $dest,$files.Count,($size/1MB))
        return $dest
    }catch{
        Add-ToolkitLog $LogPath "FEHLER beim Sicherungspunkt: $($_.Exception.Message)"
        try{Remove-Item -LiteralPath $dest -Recurse -Force -ErrorAction SilentlyContinue}catch{}
        return $null
    }
}

function Invoke-BeforeChangeProtection {
    # Vor jeder Aenderung am Kunden-Windows: Computerschutz pruefen und Offline-Sicherungspunkt anlegen.
    # Rueckgabe $true = weitermachen; $false = Benutzer bricht ab.
    param([string]$WindowsRoot,[string]$DataRoot,[string]$Reason,[string]$LogPath)
    $sp=Get-SystemProtectionStatus -WindowsRoot $WindowsRoot -LogPath $LogPath
    Add-ReportDetail 'Computerschutz (Wiederherstellungspunkte)' $(if($sp.Enabled -eq $false){'Hinweis: ausgeschaltet'}elseif($sp.Enabled){'Eingeschaltet'}else{'Nicht ermittelbar'})
    if($sp.Enabled -eq $false){Add-ReportDetail 'Empfehlung' 'Computerschutz aktivieren, sobald Windows wieder startet: Systemsteuerung > System > Computerschutz > Laufwerk C: > Konfigurieren > "Computerschutz aktivieren", danach einen Wiederherstellungspunkt erstellen.'}
    elseif($sp.ShadowFiles){Add-ToolkitLog $LogPath 'Hinweis: Vorhandene Wiederherstellungspunkte lassen sich offline über WinRE nutzen (Problembehandlung > Erweiterte Optionen > Systemwiederherstellung).'}
    $point=New-OfflineRestorePoint -WindowsRoot $WindowsRoot -DataRoot $DataRoot -Reason $Reason -LogPath $LogPath
    if($point){Add-ReportDetail 'Sicherungspunkt vor der Änderung' 'Registry gesichert (auf dem Service-Datenträger, zurückspielbar)';return $true}
    $question="Es konnte KEIN Offline-Sicherungspunkt angelegt werden (Details im Protokoll).`r`n`r`nComputerschutz des Kunden-Windows: $($sp.Text)`r`n`r`nTrotzdem ohne Sicherungspunkt fortfahren?"
    if(Confirm-TaskAction -Prompt $question -Title 'Kein Sicherungspunkt' -Icon Warning -DefaultNo){Add-ToolkitLog $LogPath 'Ohne Sicherungspunkt fortgesetzt (vom Benutzer bestätigt).';Add-ReportDetail 'Sicherungspunkt vor der Änderung' 'Hinweis: nicht angelegt';return $true}
    Add-ToolkitLog $LogPath 'Abbruch: kein Sicherungspunkt, Benutzer hat nicht bestätigt.';return $false
}

function Invoke-RestorePointRestore {
    # Spielt einen Offline-Sicherungspunkt (Registry) in das Kunden-Windows zurueck.
    $windows=@(Get-WindowsDriveCandidates);if(-not $windows.Count -and (Invoke-BitLockerUnlock)){$windows=@(Get-WindowsDriveCandidates)};if(-not $windows.Count){throw (Add-BitLockerHint 'Kein Offline-Windows gefunden.')}
    Write-Host 'Gefundene Windows-Installationen:' -ForegroundColor Cyan;Format-DriveList $windows
    $drive=Read-DriveLetter 'In welches Windows soll der Sicherungspunkt zurückgespielt werden?' $windows -Nav 'Windows-Laufwerk';$root=$drive.TrimEnd('\')+'\'
    $logDir=New-WorkLogDir 'Sicherungspunkt_Zurueckspielen'
    $log=Join-Path $logDir 'WinRE_Sicherungspunkt.log';Initialize-Log $log "Sicherungspunkt zurueckspielen fuer $root"
    $dataRoot=Find-DataDrive
    try{
        # Sicherungspunkte vom Stick und vom Windows-Laufwerk (dort legt das System-Service-Kit sie an, wenn kein Stick steckt).
        $bases=New-Object 'System.Collections.Generic.List[string]'
        foreach($b in @(@($dataRoot,$root) | Where-Object {$_} | ForEach-Object {Join-Path $_ 'WinLive_Sicherungspunkte'} | Select-Object -Unique)){[void]$bases.Add($b)}   # alte Ablage
        # Kunden-Termine: <Stick>\Berichte-Logs\<Kunde>\<Termin>\Sicherungspunkte und vom System-Service-Kit ohne Stick:
        # <Windows>\Users\<Konto>\Documents\System-Service-Kit\Berichte-Logs\... (ohne Platzhalter, da Kundennamen [ ] enthalten können)
        $reportBases=@();if($dataRoot){$reportBases+=Join-Path $dataRoot 'Berichte-Logs'}
        foreach($u in @(Get-ChildItem -LiteralPath (Join-Path $root 'Users') -Directory -Force -ErrorAction SilentlyContinue)){foreach($docs in 'Documents','Dokumente'){$reportBases+=Join-Path $u.FullName "$docs\System-Service-Kit\Berichte-Logs"}}
        foreach($rb in $reportBases){
            foreach($customerDir in @(Get-ChildItem -LiteralPath $rb -Directory -Force -ErrorAction SilentlyContinue | Where-Object {$_.Name -ne '_Sitzung'})){
                foreach($visitDir in @(Get-ChildItem -LiteralPath $customerDir.FullName -Directory -Force -ErrorAction SilentlyContinue)){
                    $sp=Join-Path $visitDir.FullName 'Sicherungspunkte';if(Test-Path -LiteralPath $sp -PathType Container){[void]$bases.Add($sp)}
                }
            }
        }
        $points=@($bases | ForEach-Object {Get-ChildItem -LiteralPath $_ -Directory -ErrorAction SilentlyContinue} | Where-Object {Test-Path -LiteralPath (Join-Path $_.FullName 'info.txt')} | Sort-Object Name -Descending)
        if(-not $points.Count){throw 'Keine Sicherungspunkte gefunden (Kundenordner in Berichte-Logs, WinLive_Sicherungspunkte).'}
        $serial=Get-VolumeSerial $root
        $list=New-Object 'System.Collections.Generic.List[object]'
        Write-Host "`nVorhandene Sicherungspunkte (neueste zuerst):" -ForegroundColor Cyan
        $i=0;$suggest=0
        foreach($p in $points){
            $i++;$kv=@{};foreach($l in [IO.File]::ReadAllLines((Join-Path $p.FullName 'info.txt'),[Text.Encoding]::UTF8)){if($l -match '^([^=]+)=(.*)$'){$kv[$Matches[1]]=$Matches[2]}}
            $match=($serial -and $kv['Seriennummer'] -eq $serial)
            if($match -and -not $suggest){$suggest=$i}
            $line='[{0}] {1} | Kunde: {5}{8} | Anlass: {2} | Windows {3} | Build {4} | von: {7}{6}' -f $i,$kv['Erstellt'],$kv['Anlass'],$kv['Windows'],$kv['Build'],$kv['Kunde'],$(if($match){'  <- passt zu diesem Laufwerk'}elseif($serial){'  (anderes Laufwerk!)'}else{''}),$(if($kv['Toolkit'] -match '^\d'){'WinLiveStick v'+$kv['Toolkit']}elseif($kv['Toolkit']){$kv['Toolkit']}else{'WinLiveStick'}),$(if($kv['Geraet']){' ('+$kv['Geraet']+')'}else{''})
            Write-Host $line;Write-LogLine $log $line;[void]$list.Add([pscustomobject]@{Dir=$p.FullName;Info=$kv;Match=$match})
        }
        if(-not $suggest){$suggest=1}
        # Auswahl per Klick (2.28): passender Punkt (gleiche Volume-Seriennummer) vorausgewählt.
        $items=@($list | ForEach-Object {
            $kv=$_.Info;$from=if($kv['Toolkit'] -match '^\d'){'WinLiveStick v'+$kv['Toolkit']}elseif($kv['Toolkit']){$kv['Toolkit']}else{'WinLiveStick'}
            @{Title=('{0} – {1}' -f $kv['Erstellt'],($kv['Anlass'] -replace '_',' '));Sub=('Kunde: {0}{1} · Windows {2} Build {3} · von {4}' -f $kv['Kunde'],$(if($kv['Geraet']){' ('+$kv['Geraet']+')'}else{''}),$kv['Windows'],$kv['Build'],$from);Short=[string]$kv['Erstellt'];Badge=$(if($_.Match){'passt zu diesem Laufwerk'}elseif($serial){'anderes Laufwerk!'}else{''});BadgeKind=$(if($_.Match){'green'}else{'red'});Tone=$(if(-not $_.Match -and $serial){'warn'}else{''})}
        })
        $index=Read-TaskChoice -Prompt 'Welcher Sicherungspunkt soll zurückgespielt werden? (neueste zuerst)' -Title 'Sicherungspunkt wählen' -Items $items -Default ($suggest-1) -Nav 'Sicherungspunkt'
        if($index -lt 0){Add-ToolkitLog $log 'Abgebrochen bei der Auswahl.';return $false}
        $sel=$list[$index]
        Add-ToolkitLog $log ("Gewählt: {0}" -f $sel.Dir)
        $warn="Die Registry von $root wird auf den Stand vom $($sel.Info['Erstellt']) zurückgesetzt (Anlass: $($sel.Info['Anlass']))."
        if(-not $sel.Match){$warn+="`r`n`r`nACHTUNG: Der Sicherungspunkt stammt laut Seriennummer NICHT von diesem Laufwerk!"}
        if(-not (Test-Path -LiteralPath (Join-Path (Join-Path $sel.Dir 'config') 'COMPONENTS') -PathType Leaf)){$warn+="`r`n`r`nHinweis: Dieser Sicherungspunkt enthält keine COMPONENTS-Datei (online angelegt). Wurden seitdem Updates installiert oder entfernt, danach im laufenden Windows 'DISM /Online /Cleanup-Image /RestoreHealth' ausführen."}
        $warn+="`r`n`r`nDateiänderungen durch DISM/SFC werden dadurch NICHT rückgängig gemacht. Vorher wird automatisch ein Sicherungspunkt des jetzigen Stands angelegt.`r`n`r`nExakt ZURUECKSPIELEN eingeben."
        if((Read-TaskInput -Prompt $warn -Title 'Sicherungspunkt zurückspielen' -MustEqual 'ZURUECKSPIELEN' -Nav 'Bestätigung') -cne 'ZURUECKSPIELEN'){Add-ToolkitLog $log 'Abgebrochen: Bestätigung nicht eingegeben; nichts geändert.';return $false}
        $before=New-OfflineRestorePoint -WindowsRoot $root -DataRoot $dataRoot -Reason 'vor_Zurueckspielen' -LogPath $log
        if(-not $before -and -not (Confirm-TaskAction -Prompt 'Der aktuelle Stand konnte nicht gesichert werden. Trotzdem zurückspielen?' -Title 'Keine Sicherung' -Icon Warning -DefaultNo)){Add-ToolkitLog $log 'Abgebrochen: aktueller Stand nicht gesichert.';return $false}
        $config=Join-Path $root 'Windows\System32\config';$src=Join-Path $sel.Dir 'config';$count=0
        foreach($h in $script:RestorePointHives){
            if(-not (Test-Path -LiteralPath (Join-Path $src $h) -PathType Leaf)){continue}
            # Alte Transaktionsprotokolle entfernen, sonst wuerde Windows sie auf die zurueckgespielte Datei anwenden.
            foreach($suffix in '.LOG1','.LOG2'){$cur=Join-Path $config ($h+$suffix);if(Test-Path -LiteralPath $cur){Remove-Item -LiteralPath $cur -Force}}
            foreach($suffix in '','.LOG1','.LOG2'){$s=Join-Path $src ($h+$suffix);if(Test-Path -LiteralPath $s -PathType Leaf){[IO.File]::Copy($s,(Join-Path $config ($h+$suffix)),$true);$count++}}
            Add-ToolkitLog $log "Zurückgespielt: $h"
        }
        $savedPending=Join-Path $sel.Dir 'pending.xml';$livePending=Join-Path $root 'Windows\WinSxS\pending.xml'
        if(Test-Path -LiteralPath $savedPending){Copy-Item -LiteralPath $savedPending -Destination $livePending -Force;Add-ToolkitLog $log 'pending.xml aus dem Sicherungspunkt wiederhergestellt.'}
        Add-ToolkitLog $log ("Sicherungspunkt zurückgespielt ({0} Dateien). Sicherung des vorherigen Stands: {1}" -f $count,$(if($before){$before}else{'keine'}))
        Add-ReportDetail 'Zurückgespielter Sicherungspunkt' ("Registry-Stand vom {0} ({1})" -f $sel.Info['Erstellt'],$sel.Info['Anlass'])
        Add-ReportDetail 'Empfehlung' 'PC neu starten und prüfen, ob Windows startet.'
        Write-Host "`nSicherungspunkt zurückgespielt. Jetzt den PC neu starten und Windows prüfen." -ForegroundColor Green
        return $true
    }catch{Add-ToolkitLog $log ("FEHLER: {0}" -f $_.Exception.Message);throw}
    finally{$saved=$null;if($dataRoot){$saved=Save-LogsToDataDrive -LogDir $logDir -DataRoot $dataRoot};if($saved){Write-Host ("`nProtokolle gespeichert in: {0}" -f $saved) -ForegroundColor Cyan}}
}

# ===================== Windows-Systemwiederherstellung (echte Wiederherstellungspunkte, rstrui offline) =====================

function Get-OfflineShadowCopies {
    # Versucht, die Schattenkopien (= Wiederherstellungspunkte) des Kunden-Laufwerks per vssadmin aufzulisten.
    # Im PE nicht garantiert (VSS-Dienst); Rueckgabe: Liste der Erstellungszeitpunkte (Text), sonst leer.
    param([string]$WindowsRoot,[string]$LogPath)
    $result=@()
    try{
        $vss=$null;try{$vss=Get-WindowsExe 'vssadmin.exe'}catch{}
        if(-not $vss){Add-ToolkitLog $LogPath 'Wiederherstellungspunkte: vssadmin im PE nicht vorhanden – Liste zeigt die Systemwiederherstellung selbst.';return @()}
        $out=Join-Path ([IO.Path]::GetTempPath()) ('wl_vss_{0}.txt' -f [guid]::NewGuid().ToString('N'))
        $p=Start-Process -FilePath $vss -ArgumentList ('list shadows /for={0}' -f $WindowsRoot.TrimEnd('\')) -RedirectStandardOutput $out -WindowStyle Hidden -PassThru
        $null=$p.Handle   # PS 5.1: sonst ist ExitCode nach WaitForExit leer
        if(-not $p.WaitForExit(60000)){try{$p.Kill()}catch{};Add-ToolkitLog $LogPath 'Wiederherstellungspunkte: vssadmin antwortet nicht (60 s).';return @()}
        $lines=@(Get-Content -LiteralPath $out -Encoding Oem -ErrorAction SilentlyContinue);Remove-Item -LiteralPath $out -Force -ErrorAction SilentlyContinue
        $result=@($lines | Where-Object {$_ -match '(?i)(Erstellungszeitpunkt|creation time)\s*:\s*(.+)$'} | ForEach-Object {($_ -replace '^.*?:\s*','').Trim()})
        if($result.Count){Add-ToolkitLog $LogPath ("Wiederherstellungspunkte (Schattenkopien) auf {0}: {1}" -f $WindowsRoot,($result -join ' | '))}
        else{Add-ToolkitLog $LogPath ("Wiederherstellungspunkte: vssadmin liefert keine Liste (Code {0}) – die Systemwiederherstellung zeigt sie selbst an." -f $p.ExitCode)}
    }catch{Add-ToolkitLog $LogPath "Wiederherstellungspunkte nicht auflistbar: $($_.Exception.Message)"}
    return $result
}

function Invoke-SystemRestore {
    # Startet die Windows-Systemwiederherstellung (rstrui.exe /offline:<Windows>) fuer das Kunden-Windows.
    # PhoenixPE enthaelt rstrui.exe, srcore.dll und VSSVC.exe. Rueckgabe $false = abgebrochen.
    $windows=@(Get-WindowsDriveCandidates);if(-not $windows.Count -and (Invoke-BitLockerUnlock)){$windows=@(Get-WindowsDriveCandidates)};if(-not $windows.Count){throw (Add-BitLockerHint 'Kein Offline-Windows gefunden.')}
    Write-Host 'Gefundene Windows-Installationen:' -ForegroundColor Cyan;Format-DriveList $windows
    $drive=Read-DriveLetter 'Welches Windows soll bearbeitet werden?' $windows -Nav 'Windows-Laufwerk';$root=$drive.TrimEnd('\')+'\'
    $logDir=New-WorkLogDir 'Systemwiederherstellung'
    $log=Join-Path $logDir 'WinRE_Systemwiederherstellung.log';Initialize-Log $log "Windows-Systemwiederherstellung (rstrui offline) fuer $root"
    $dataRoot=Find-DataDrive
    try{
        $rstrui=$null;try{$rstrui=Get-WindowsExe 'rstrui.exe'}catch{}
        if(-not $rstrui){
            Add-ReportDetail 'Systemwiederherstellung' 'Nicht möglich: in dieser Startumgebung nicht enthalten'
            throw 'Die Systemwiederherstellung (rstrui.exe) ist in diesem PE nicht enthalten. Alternative: Kunden-PC über WinRE starten > Problembehandlung > Erweiterte Optionen > Systemwiederherstellung.'
        }
        $sp=Get-SystemProtectionStatus -WindowsRoot $root -LogPath $log
        if($sp.Enabled -ne $true -and -not $sp.ShadowFiles){
            Add-ReportDetail 'Systemwiederherstellung' 'Nicht möglich: Computerschutz aus, keine Wiederherstellungspunkte vorhanden'
            Add-ReportDetail 'Empfehlung' 'Computerschutz aktivieren, sobald Windows wieder startet.'
            throw "Für $root gibt es keine Wiederherstellungspunkte (Computerschutz: $($sp.Text)). Systemwiederherstellung nicht möglich – stattdessen 'Offline-Windows reparieren' bzw. 'Kumulatives Update entfernen'."
        }
        $points=@(Get-OfflineShadowCopies -WindowsRoot $root -LogPath $log)
        $srt=$null;try{$srt=Get-StartupRepairInfo -WindowsRoot $root -LogPath $log}catch{}
        $hint=if($srt -and $srt.LastBootDate){'Einen Punkt VOR dem letzten erfolgreichen Start wählen: {0}.' -f $srt.LastBootDate.ToString('dd.MM.yyyy HH:mm')}else{'Den letzten Punkt VOR dem Beginn des Problems wählen (z. B. vor dem letzten Windows-Update).'}
        Add-ToolkitLog $log "Empfehlung: $hint"
        $pointText=if($points.Count){"`r`n`r`nGefundene Wiederherstellungspunkte: "+(($points | Select-Object -First 8) -join '; ')}else{''}
        $question="Die Windows-Systemwiederherstellung wird für $root gestartet.`r`n`r`n$hint$pointText`r`n`r`nSie setzt Systemdateien, Treiber und Registry auf den gewählten Stand zurück; persönliche Dateien bleiben erhalten, danach installierte Programme und Updates sind weg. Offline ausgeführt lässt sie sich NICHT rückgängig machen – vorher wird ein Offline-Sicherungspunkt (Registry) auf dem Stick angelegt.`r`n`r`nVorher 'Kundendaten sichern' empfohlen.`r`n`r`nJetzt starten?"
        if(-not (Confirm-TaskAction -Prompt $question -Title 'Systemwiederherstellung')){Add-ToolkitLog $log 'Abgebrochen vor dem Start; nichts geändert.';return $false}
        if(-not (Invoke-BeforeChangeProtection -WindowsRoot $root -DataRoot $dataRoot -Reason 'vor_Systemwiederherstellung' -LogPath $log)){return $false}
        $windir=Join-Path $root 'Windows'
        Add-ToolkitLog $log ("Starte Systemwiederherstellung: {0} /offline:{1}" -f $rstrui,$windir)
        Write-Host "`nDie Systemwiederherstellung läuft in einem eigenen Fenster:" -ForegroundColor Cyan
        Write-Host "  'Anderen Wiederherstellungspunkt auswählen' → Punkt wählen → Weiter → Fertig stellen." -ForegroundColor Cyan
        Write-Host "  $hint" -ForegroundColor Cyan
        $started=Get-Date
        $process=Start-Process -FilePath $rstrui -ArgumentList ('/offline:{0}' -f $windir) -PassThru
        $null=$process.Handle
        $process.WaitForExit()
        Add-ToolkitLog $log ("Systemwiederherstellung beendet: Rueckgabecode {0}, Dauer {1:N0} Minuten" -f $process.ExitCode,((Get-Date)-$started).TotalMinutes)
        $ok=Confirm-TaskAction -Prompt "Wurde die Systemwiederherstellung erfolgreich abgeschlossen?`r`n`r`nJa = Meldung 'erfolgreich' wurde angezeigt`r`nNein = abgebrochen oder Fehlermeldung" -Title 'Ergebnis der Systemwiederherstellung'
        if($ok){
            Add-ToolkitLog $log 'SYSTEMWIEDERHERSTELLUNG: erfolgreich abgeschlossen (vom Techniker bestätigt).'
            Add-ReportDetail 'Systemwiederherstellung' 'Windows wurde auf einen früheren Wiederherstellungspunkt zurückgesetzt'
            Add-ReportDetail 'Empfehlung' 'PC normal starten und prüfen; Windows-Updates danach kontrolliert installieren.'
            Write-Host "`nSystemwiederherstellung abgeschlossen. Jetzt den PC neu starten und Windows prüfen." -ForegroundColor Green
            return $true
        }
        Add-ToolkitLog $log 'SYSTEMWIEDERHERSTELLUNG: nicht erfolgreich bzw. abgebrochen (vom Techniker angegeben).'
        Add-ReportDetail 'Systemwiederherstellung' 'Nicht abgeschlossen'
        throw "Systemwiederherstellung nicht erfolgreich abgeschlossen. Alternativen: anderen (älteren) Punkt wählen, über WinRE des Kunden-PCs versuchen oder 'Offline-Windows reparieren'."
    }catch{Add-ToolkitLog $log ("FEHLER: {0}" -f $_.Exception.Message);throw}
    finally{$saved=$null;if($dataRoot){$saved=Save-LogsToDataDrive -LogDir $logDir -DataRoot $dataRoot};if($saved){Write-Host ("`nProtokolle gespeichert in: {0}" -f $saved) -ForegroundColor Cyan}}
}

# ===================== Problemtreiber deaktivieren (umbenennen) / wieder aktivieren =====================
# PxHlpa64.sys musste per Eingabeaufforderung umbenannt werden -> eigene Aufgabe.
$script:DisabledDriverSuffix='.WinLiveStick-aus'

function Rename-OfflineDriverFile {
    # Benennt eine Treiberdatei um; bei verweigertem Zugriff Besitz übernehmen und Administratoren Vollzugriff geben, dann erneut.
    param([string]$Path,[string]$NewName,[string]$LogPath)
    try{Rename-Item -LiteralPath $Path -NewName $NewName -ErrorAction Stop;return}catch{Add-ToolkitLog $LogPath ("Umbenennen verweigert ({0}) – übernehme Besitz und versuche erneut." -f $_.Exception.Message)}
    & (Get-WindowsExe 'takeown.exe') /f $Path /a 2>&1 | ForEach-Object {Add-ToolkitLog $LogPath ("takeown: {0}" -f $_)}
    & (Get-WindowsExe 'icacls.exe') $Path /grant '*S-1-5-32-544:F' 2>&1 | ForEach-Object {Add-ToolkitLog $LogPath ("icacls: {0}" -f $_)}
    Rename-Item -LiteralPath $Path -NewName $NewName -ErrorAction Stop
}

function Invoke-DriverDisable {
    # Rückgabe $false = abgebrochen (nichts geändert).
    $windows=@(Get-WindowsDriveCandidates);if(-not $windows.Count -and (Invoke-BitLockerUnlock)){$windows=@(Get-WindowsDriveCandidates)};if(-not $windows.Count){throw (Add-BitLockerHint 'Kein Offline-Windows gefunden.')}
    Write-Host 'Gefundene Windows-Installationen:' -ForegroundColor Cyan;Format-DriveList $windows
    $drive=Read-DriveLetter 'Welches Windows soll bearbeitet werden?' $windows -Nav 'Windows-Laufwerk';$root=$drive.TrimEnd('\')+'\'
    $logDir=New-WorkLogDir 'Treiber'
    $log=Join-Path $logDir 'WinRE_Treiber_deaktivieren.log';Initialize-Log $log "Problemtreiber deaktivieren / wieder aktivieren fuer $root"
    $dataRoot=Find-DataDrive
    try{
        $driverDir=Join-Path $root 'Windows\System32\drivers'
        if(-not (Test-Path -LiteralPath $driverDir -PathType Container)){throw "Treiberordner nicht gefunden: $driverDir"}
        $items=New-Object System.Collections.ArrayList;$choices=New-Object System.Collections.ArrayList
        foreach($kd in @(Get-KnownProblemDrivers -WindowsRoot $root)){
            [void]$items.Add(@{Title=('{0} deaktivieren' -f $kd.File);Sub=('Version {0} (behoben ab {1}) – {2}' -f $kd.Version,$kd.FixedVersion,$kd.Software);Badge='Bekanntes Startproblem';BadgeKind='red'})
            [void]$choices.Add([pscustomobject]@{Action='Disable';Path=$kd.Path;File=$kd.File;Version=$kd.Version;Note=$kd.Software})
            Add-ToolkitLog $log ("Bekannter Problemtreiber gefunden: {0} Version {1}" -f $kd.Path,$kd.Version)
        }
        foreach($f in @(Get-ChildItem -LiteralPath $driverDir -Filter ('*.sys'+$script:DisabledDriverSuffix) -File -Force -ErrorAction SilentlyContinue)){
            $orig=$f.Name.Substring(0,$f.Name.Length-$script:DisabledDriverSuffix.Length)
            [void]$items.Add(@{Title=('{0} wieder aktivieren' -f $orig);Sub='Vom WinLiveStick deaktiviert – Datei zurückbenennen';Badge='Deaktiviert';BadgeKind='grey'})
            [void]$choices.Add([pscustomobject]@{Action='Enable';Path=$f.FullName;File=$orig;Version='';Note=''})
        }
        [void]$items.Add(@{Title='Anderen Treiber deaktivieren …';Sub='Dateinamen eingeben (z. B. aus Bluescreen, Startprotokoll ntbtlog.txt oder Analyse)';BadgeKind='orange'})
        [void]$choices.Add([pscustomobject]@{Action='Manual';Path='';File='';Version='';Note=''})
        $index=Read-TaskChoice -Prompt 'Welcher Treiber soll deaktiviert bzw. wieder aktiviert werden?' -Title 'Treiber auswählen' -Items $items.ToArray() -Nav 'Treiber'
        if($index -lt 0){Add-ToolkitLog $log 'Abgebrochen bei der Auswahl; nichts geändert.';return $false}
        $c=$choices[$index]
        if($c.Action -eq 'Manual'){
            $name=Read-TaskInput -Prompt 'Dateiname des Treibers in Windows\System32\drivers (z. B. PxHlpa64.sys):' -Title 'Treiber' -Nav 'Treiber'
            if($null -eq $name){Add-ToolkitLog $log 'Abgebrochen bei der Eingabe; nichts geändert.';return $false}
            $name=[IO.Path]::GetFileName($name.Trim().Trim('"'))
            if($name -notmatch '^[\w.\-]+$'){throw "Ungültiger Dateiname: $name"}
            if($name -notmatch '\.sys$'){$name+='.sys'}
            $path=Join-Path $driverDir $name
            if(-not (Test-Path -LiteralPath $path -PathType Leaf)){throw "Treiber nicht gefunden: $path"}
            $vi=$null;try{$vi=[Diagnostics.FileVersionInfo]::GetVersionInfo($path)}catch{}
            $company=if($vi){([string]$vi.CompanyName).Trim()}else{''}
            if($company -match '(?i)^Microsoft'){
                Add-ToolkitLog $log ("Abgelehnt: {0} stammt von '{1}' (Windows-eigener Treiber)." -f $name,$company)
                throw "$name ist ein Windows-eigener Treiber (Hersteller: $company). Ohne ihn startet Windows ggf. gar nicht mehr – nicht deaktivieren. Stattdessen 'Offline-Windows reparieren' bzw. 'Systemwiederherstellung'."
            }
            $c=[pscustomobject]@{Action='Disable';Path=$path;File=$name;Version=$(if($vi){([string]$vi.FileVersion).Trim()}else{''});Note=$(if($company){"Hersteller: $company"}elseif($vi -and $vi.FileDescription){[string]$vi.FileDescription}else{'Hersteller unbekannt'})}
            Add-ToolkitLog $log ("Manuell gewählt: {0} Version {1} ({2})" -f $path,$c.Version,$c.Note)
        }
        if($c.Action -eq 'Disable'){
            $target=$c.File+$script:DisabledDriverSuffix
            if(Test-Path -LiteralPath (Join-Path $driverDir $target)){throw "Es gibt bereits eine deaktivierte Kopie ($target). Zuerst diese wieder aktivieren oder von Hand löschen."}
            $question="Treiber $($c.File)$(if($c.Version){' (Version '+$c.Version+')'}) wird deaktiviert.`r`n`r`n$($c.Note)`r`n`r`nDie Datei wird in $target umbenannt; Windows lädt den Treiber dann nicht mehr. Das zugehörige Programm funktioniert danach ggf. nicht mehr – im laufenden Windows deinstallieren oder aktualisieren.`r`n`r`nRückgängig: dieselbe Aufgabe erneut starten.`r`n`r`nJetzt deaktivieren?"
            if(-not (Confirm-TaskAction -Prompt $question -Title 'Treiber deaktivieren')){Add-ToolkitLog $log 'Abgebrochen vor dem Umbenennen; nichts geändert.';return $false}
            Rename-OfflineDriverFile -Path $c.Path -NewName $target -LogPath $log
            Add-ToolkitLog $log ("TREIBER DEAKTIVIERT: {0} -> {1}" -f $c.Path,$target)
            Add-ReportDetail 'Treiber deaktiviert' ("{0}{1}" -f $c.File,$(if($c.Version){' (Version '+$c.Version+')'}else{''}))
            # Kundensätze (Befund fehlte auf Seite 1, "das zugehörige Programm" war unklar).
            if($c.File -ieq 'PxHlpa64.sys'){
                $plain='Ein veralteter Treiber einer älteren Brenn- bzw. Bildbearbeitungssoftware hat den Start von Windows verhindert (von Microsoft bestätigter Fehler). Der Treiber wurde abgeschaltet.'
                $rec='Ältere Brennsoftware (z. B. Roxio, Sonic, Corel) bzw. Photoshop Elements aktualisieren oder deinstallieren, falls nicht benötigt. Der abgeschaltete Treiber wird für Windows nicht gebraucht.'
            }else{
                $plain=('Ein Treiber ({0}) wurde abgeschaltet, weil er den Start von Windows verhindern kann.' -f $c.File)
                $rec=('PC normal starten; danach das Programm, zu dem der Treiber {0} gehört ({1}), aktualisieren oder deinstallieren.' -f $c.File,$c.Note)
            }
            if(-not $script:ReportPlain.Contains($plain)){[void]$script:ReportPlain.Add($plain)}
            Add-ReportDetail 'Empfehlung' $rec
            Write-Host ("`nTreiber {0} deaktiviert. Jetzt den PC normal starten und prüfen." -f $c.File) -ForegroundColor Green
            return $true
        }
        # Enable
        $origPath=Join-Path $driverDir $c.File
        if(Test-Path -LiteralPath $origPath){throw "$($c.File) ist bereits wieder vorhanden (z. B. durch Neuinstallation des Programms). Die deaktivierte Kopie bleibt liegen: $($c.Path)"}
        if(-not (Confirm-TaskAction -Prompt "Treiber $($c.File) wieder aktivieren (Datei zurückbenennen)?`r`n`r`nWar er die Ursache des Startproblems, startet Windows danach wieder nicht." -Title 'Treiber wieder aktivieren' -DefaultNo)){Add-ToolkitLog $log 'Abgebrochen vor dem Zurückbenennen; nichts geändert.';return $false}
        Rename-OfflineDriverFile -Path $c.Path -NewName $c.File -LogPath $log
        Add-ToolkitLog $log ("TREIBER WIEDER AKTIVIERT: {0} -> {1}" -f $c.Path,$c.File)
        Add-ReportDetail 'Treiber wieder aktiviert' $c.File
        Write-Host ("`nTreiber {0} wieder aktiviert." -f $c.File) -ForegroundColor Green
        return $true
    }catch{Add-ToolkitLog $log ("FEHLER: {0}" -f $_.Exception.Message);throw}
    finally{$saved=$null;if($dataRoot){$saved=Save-LogsToDataDrive -LogDir $logDir -DataRoot $dataRoot};if($saved){Write-Host ("`nProtokolle gespeichert in: {0}" -f $saved) -ForegroundColor Cyan}}
}

# ===================== Startproblem analysieren (nur lesen, keine Aenderungen) =====================

function Read-FileTail {
    # Liest das Ende einer (evtl. noch geoeffneten) Textdatei; Rueckgabe: Zeilen.
    param([string]$Path,[int]$MaxBytes=4MB,[Text.Encoding]$Encoding=[Text.Encoding]::UTF8)
    if(-not (Test-Path -LiteralPath $Path -PathType Leaf)){return @()}
    $fs=[IO.FileStream]::new($Path,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]'ReadWrite,Delete')
    try{
        $len=$fs.Length;$start=[Math]::Max(0,$len-$MaxBytes)
        if($Encoding -is [Text.UnicodeEncoding] -and ($start % 2)){$start++}
        [void]$fs.Seek($start,[IO.SeekOrigin]::Begin)
        $buf=New-Object byte[] ($len-$start);$read=0;while($read -lt $buf.Length){$n=$fs.Read($buf,$read,$buf.Length-$read);if($n -le 0){break};$read+=$n}
        $text=$Encoding.GetString($buf,0,$read)
        $lines=$text -split "`r?`n"
        if($start -gt 0 -and $lines.Count -gt 1){$lines=$lines[1..($lines.Count-1)]}   # erste (angeschnittene) Zeile verwerfen
        return $lines
    }finally{$fs.Dispose()}
}

function Get-CbsLogSummary {
    # Wertet das Ende von Windows\Logs\CBS\CBS.log aus (Update-Installationen, abgesicherter Modus, fehlgeschlagene Wartung).
    param([string]$WindowsRoot)
    $path=Join-Path $WindowsRoot 'Windows\Logs\CBS\CBS.log'
    if(-not (Test-Path -LiteralPath $path -PathType Leaf)){return $null}
    $lines=@(Read-FileTail -Path $path -MaxBytes 6MB)
    $last=$null;$lcu=New-Object 'System.Collections.Generic.List[object]';$safeMode=$null;$failedState=$null;$failureCodes=New-Object 'System.Collections.Generic.List[string]';$startupResult=$null
    foreach($l in $lines){
        if($l -notmatch '^(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}),'){continue}
        $ts=[datetime]::MinValue;[void][datetime]::TryParseExact($Matches[1],'yyyy-MM-dd HH:mm:ss',[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::None,[ref]$ts);$last=$ts
        if($l -match 'Reporting package change completion for package: Package_for_RollupFix~[^~]*~[^~]*~~([\d.]+), current: (\w+)'){[void]$lcu.Add([pscustomobject]@{Time=$ts;Version=$Matches[1];State=$Matches[2]})}
        elseif($l -match 'Startup: Windows is in Safe Mode'){$safeMode=$ts}
        elseif($l -match 'current ExecuteState is CbsExecuteStateFailed'){$failedState=$ts}
        elseif($l -match 'original failure status: (0x[0-9A-Fa-f]{8})' -and $Matches[1] -ne '0x00000000'){if(-not $failureCodes.Contains($Matches[1])){[void]$failureCodes.Add($Matches[1])}}
        elseif($l -match 'Startup processing completed\. \[HRESULT = (0x[0-9A-Fa-f]{8})'){$startupResult=[pscustomobject]@{Time=$ts;Code=$Matches[1]}}
    }
    return [pscustomobject]@{LastEntry=$last;Lcu=$lcu.ToArray();SafeMode=$safeMode;FailedState=$failedState;FailureCodes=$failureCodes.ToArray();StartupResult=$startupResult}
}

function Get-BugcheckName {
    param([uint32]$Code)
    # Schluessel als Hex-Text (PS 5.1 liest 0xC000021A als negative Int32-Zahl).
    $names=@{'A'='IRQL_NOT_LESS_OR_EQUAL';'19'='BAD_POOL_HEADER';'1A'='MEMORY_MANAGEMENT';'1E'='KMODE_EXCEPTION_NOT_HANDLED';'24'='NTFS_FILE_SYSTEM';'3B'='SYSTEM_SERVICE_EXCEPTION';'50'='PAGE_FAULT_IN_NONPAGED_AREA';'6B'='PROCESS1_INITIALIZATION_FAILED';'7A'='KERNEL_DATA_INPAGE_ERROR';'7B'='INACCESSIBLE_BOOT_DEVICE';'7E'='SYSTEM_THREAD_EXCEPTION_NOT_HANDLED';'9F'='DRIVER_POWER_STATE_FAILURE';'C2'='BAD_POOL_CALLER';'C4'='DRIVER_VERIFIER_DETECTED_VIOLATION';'D1'='DRIVER_IRQL_NOT_LESS_OR_EQUAL';'ED'='UNMOUNTABLE_BOOT_VOLUME';'EF'='CRITICAL_PROCESS_DIED';'F4'='CRITICAL_OBJECT_TERMINATION';'101'='CLOCK_WATCHDOG_TIMEOUT';'116'='VIDEO_TDR_FAILURE';'119'='VIDEO_SCHEDULER_INTERNAL_ERROR';'124'='WHEA_UNCORRECTABLE_ERROR';'133'='DPC_WATCHDOG_VIOLATION';'139'='KERNEL_SECURITY_CHECK_FAILURE';'154'='UNEXPECTED_STORE_EXCEPTION';'1000007E'='SYSTEM_THREAD_EXCEPTION_NOT_HANDLED_M';'1000008E'='KERNEL_MODE_EXCEPTION_NOT_HANDLED_M';'C000021A'='STATUS_SYSTEM_PROCESS_TERMINATED'}
    $key='{0:X}' -f $Code
    if($names.ContainsKey($key)){return $names[$key]}
    return ''
}

function Get-CrashDumpSummary {
    # Absturzabbilder (Minidump\*.dmp, MEMORY.DMP): Datum und Bugcheck-Code aus dem Dump-Kopf.
    param([string]$WindowsRoot)
    $files=@()
    $mini=Join-Path $WindowsRoot 'Windows\Minidump'
    if(Test-Path -LiteralPath $mini){$files+=@(Get-ChildItem -LiteralPath $mini -Filter '*.dmp' -File -Force -ErrorAction SilentlyContinue)}
    $full=Join-Path $WindowsRoot 'Windows\MEMORY.DMP';if(Test-Path -LiteralPath $full -PathType Leaf){$files+=Get-Item -LiteralPath $full -Force}
    $result=New-Object 'System.Collections.Generic.List[object]'
    foreach($f in ($files | Sort-Object LastWriteTime -Descending | Select-Object -First 10)){
        $code=$null
        try{
            $fs=[IO.FileStream]::new($f.FullName,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]'ReadWrite,Delete')
            try{$h=New-Object byte[] 0x60;[void]$fs.Read($h,0,$h.Length)}finally{$fs.Dispose()}
            $sig=[Text.Encoding]::ASCII.GetString($h,0,8)
            if($sig -eq 'PAGEDU64'){$code=[BitConverter]::ToUInt32($h,0x38)}elseif($sig -eq 'PAGEDUMP'){$code=[BitConverter]::ToUInt32($h,0x20)}
        }catch{}
        $name='';if($null -ne $code){$name=Get-BugcheckName $code}
        [void]$result.Add([pscustomobject]@{File=$f.Name;Time=$f.LastWriteTime;Code=$code;Name=$name})
    }
    return $result.ToArray()
}

function Get-BootLogSummary {
    # Startprotokoll Windows\ntbtlog.txt (nur vorhanden, wenn die Startprotokollierung aktiviert war).
    param([string]$WindowsRoot)
    $path=Join-Path $WindowsRoot 'Windows\ntbtlog.txt'
    if(-not (Test-Path -LiteralPath $path -PathType Leaf)){return $null}
    $lines=@(Read-FileTail -Path $path -MaxBytes 3MB -Encoding ([Text.Encoding]::Unicode))
    $sessions=New-Object 'System.Collections.Generic.List[object]';$cur=$null
    foreach($l in $lines){
        $m=[regex]::Match($l,'(\d{1,2}) (\d{1,2}) (\d{4}) (\d{1,2}):(\d{2}):(\d{2})')
        if($m.Success -and $l -notmatch 'BOOTLOG_'){
            $t=$null;try{$t=[datetime]::new([int]$m.Groups[3].Value,[int]$m.Groups[1].Value,[int]$m.Groups[2].Value,[int]$m.Groups[4].Value,[int]$m.Groups[5].Value,[int]$m.Groups[6].Value)}catch{}
            $cur=[pscustomobject]@{Start=$t;Loaded=0;LastLoaded='';NetworkDrivers=$false};[void]$sessions.Add($cur);continue
        }
        if($cur -and $l -match '^BOOTLOG_LOADED\s+(.+)$'){$cur.Loaded++;$cur.LastLoaded=($Matches[1] -split '\\')[-1];if($Matches[1] -match '\\(afd|tcpip)\.sys$'){$cur.NetworkDrivers=$true}}
    }
    return [pscustomobject]@{File=(Get-Item -LiteralPath $path -Force).LastWriteTime;Sessions=$sessions.ToArray()}
}

function Get-OfflineEventSummary {
    # Wichtige Ereignisse der letzten 14 Tage aus dem Offline-System-Ereignisprotokoll (falls im PE lesbar).
    param([string]$WindowsRoot)
    $path=Join-Path $WindowsRoot 'Windows\System32\winevt\Logs\System.evtx'
    if(-not (Test-Path -LiteralPath $path -PathType Leaf)){return [pscustomobject]@{Ok=$false;Note='System.evtx nicht gefunden';Events=@()}}
    $ids='41,6008,1001,7,11,51,153,55,98,129,7000,7001,7023,7026,7031,7034'
    # Nur Warnungen/Fehler (Level 1-3): Ntfs 98 ist z. B. meist nur die Info 'Volume fehlerfrei' (am Test-PC 125x).
    # Im PE meldete die lange XPath-Abfrage (16 IDs + Level + Zeit) "Die angegebene Abfrage ist ungültig".
    # Daher nur Level/Zeit abfragen und die IDs hier filtern; notfalls ganz ohne Filter die letzten Einträge lesen.
    $wanted=@($ids -split ',' | ForEach-Object {[int]$_});$since=(Get-Date).AddDays(-14);$note=''
    foreach($query in @('*[System[(Level=1 or Level=2 or Level=3) and TimeCreated[timediff(@SystemTime) <= 1209600000]]]',$null)){
        try{
            $raw=if($query){@(Get-WinEvent -Path $path -FilterXPath $query -MaxEvents 3000 -ErrorAction Stop)}else{@(Get-WinEvent -Path $path -MaxEvents 20000 -ErrorAction Stop)}
            # WHEA-Logger (Hardwarefehler Prozessor/Speicher/PCIe) zusätzlich, egal welche ID (u. a. für die Intel-13./14.-Gen-Prüfung).
            $events=@($raw | Where-Object {($_.Id -in $wanted -or [string]$_.ProviderName -match 'WHEA') -and $_.Level -in 1,2,3 -and $_.TimeCreated -ge $since} | Select-Object TimeCreated,Id,ProviderName)
            # Ereignisse von USB-Sticks/-Platten und Speicherkarten gehören nicht zum Gerät -> nicht werten.
            $external=@($events | Where-Object {[string]$_.ProviderName -match '(?i)uasp|usbstor|sdbus|sdstor'})
            if($external.Count){$events=@($events | Where-Object {[string]$_.ProviderName -notmatch '(?i)uasp|usbstor|sdbus|sdstor'})}
            $notes=@($(if(-not $query){'ohne Filter gelesen'}),$(if($external.Count){'{0} Ereignisse externer USB-Datenträger nicht gewertet' -f $external.Count})) | Where-Object {$_}
            return [pscustomobject]@{Ok=$true;Note=($notes -join '; ');Events=$events}
        }catch{
            if($_.FullyQualifiedErrorId -like 'NoMatchingEventsFound*'){return [pscustomobject]@{Ok=$true;Note='';Events=@()}}
            $note=$_.Exception.Message
        }
    }
    return [pscustomobject]@{Ok=$false;Note=$note;Events=@()}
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

function Get-StickBlueScreenViewPath {
    # BlueScreenView liegt im Programmordner (Unterordner BlueScreenView\x64), notfalls neben dem Programmordner.
    foreach($p in @((Join-Path $PSScriptRoot 'BlueScreenView\x64\BlueScreenView.exe'),(Join-Path (Split-Path -Parent $PSScriptRoot) 'BlueScreenView\x64\BlueScreenView.exe'))){if(Test-Path -LiteralPath $p -PathType Leaf){return $p}}
    return $null
}

function Get-OfflineDriverFileIssues {
    # Nicht-Microsoft-Treiber in Windows\System32\drivers, deren eingebettete Signatur nicht mehr zum Inhalt passt (HashMismatch =
    # Datei verändert oder beschädigt). 'NotSigned' wird offline NICHT gewertet: katalogsignierte Treiber sind im PE nicht prüfbar.
    param([string]$WindowsRoot)
    $result=@()
    if(-not (Get-Command Get-AuthenticodeSignature -ErrorAction SilentlyContinue)){return $result}
    foreach($f in @(Get-ChildItem -LiteralPath (Join-Path $WindowsRoot 'Windows\System32\drivers') -Filter '*.sys' -File -Force -ErrorAction SilentlyContinue)){
        $company=[string]$f.VersionInfo.CompanyName
        if($company -match '(?i)microsoft'){continue}
        try{$sig=Get-AuthenticodeSignature -LiteralPath $f.FullName -ErrorAction Stop;if([string]$sig.Status -eq 'HashMismatch'){$result+=[pscustomobject]@{File=$f.Name;Company=$company;Time=$f.LastWriteTime;Hint=(Get-DriverHint $f.Name)}}}catch{}
    }
    return $result
}
function Add-DiagnosisRecommendation {
    param($List,[int]$Priority,[string]$TaskId,[string]$Title,[string]$Reason)
    [void]$List.Add([pscustomobject]@{Priority=$Priority;TaskId=$TaskId;Title=$Title;Reason=$Reason})
}

function Invoke-StartupDiagnosis {
    $script:DiagRestorePoints=$false
    $windows=@(Get-WindowsDriveCandidates);if(-not $windows.Count -and (Invoke-BitLockerUnlock)){$windows=@(Get-WindowsDriveCandidates)};if(-not $windows.Count){throw (Add-BitLockerHint 'Kein Offline-Windows gefunden.')}
    Write-Host 'Gefundene Windows-Installationen:' -ForegroundColor Cyan;Format-DriveList $windows
    $drive=Read-DriveLetter 'Welches Windows soll bearbeitet werden?' $windows -Nav 'Windows-Laufwerk';$root=$drive.TrimEnd('\')+'\'
    $logDir=New-WorkLogDir 'Diagnose'
    $log=Join-Path $logDir 'WinRE_Diagnose.log';Initialize-Log $log "Startproblem-Analyse fuer $root (nur lesend)"
    $recFile=Join-Path $script:SessionDir 'empfehlung.json'
    $rec=New-Object 'System.Collections.Generic.List[object]';$facts=New-Object 'System.Collections.Generic.List[string]'
    $fact={param($t) [void]$facts.Add($t);Add-ToolkitLog $log "BEFUND: $t"}
    try{
        # ---- Windows-Version
        $target=$null
        try{$target=Get-OfflineWindowsMetadata -WindowsRoot $root -LogPath $log;$editionName=switch($target.Edition){'Core'{'Home'}'CoreN'{'Home N'}'Professional'{'Pro'}'ProfessionalN'{'Pro N'}default{[string]$target.Edition}};Add-ReportDetail 'Windows' ("{0} {1} (Build {2}.{3})" -f $target.Family,$editionName,$target.Build,$target.Revision)}catch{Add-ToolkitLog $log "WARNUNG: Windows-Version nicht ermittelbar: $($_.Exception.Message)"}

        # ---- Uhr des PCs (alle Zeitvergleiche unten hängen davon ab)
        $clockWarning=Get-ClockWarning
        if($clockWarning){& $fact ("UHR FALSCH: " + $clockWarning)}

        # ---- Datentraeger
        Write-Host "`n[1/8] Datenträger (SMART) …" -ForegroundColor Cyan
        $disk=Get-DiskHealth -WindowsDrive $drive -LogDir $logDir -LogPath $log
        $diskText="SMART: $disk";if($script:LastDiskModel){$diskText+=" ($($script:LastDiskModel))"};& $fact $diskText
        Add-ReportDetail 'Festplattenzustand (SMART)' $(switch($disk){'Gut'{'Gut'}'Vorsicht'{'Vorsicht – Auffälligkeiten'}'Schlecht'{'Schlecht – drohender Ausfall'}default{'Nicht ermittelbar'}})
        if($disk -eq 'Schlecht'){Add-DiagnosisRecommendation $rec 1 'Backup' 'Kundendaten sichern' 'Der Datenträger meldet einen drohenden Ausfall. Zuerst die Daten sichern und den Datenträger tauschen – Reparaturen (v. a. CHKDSK) belasten ihn zusätzlich.'}
        elseif($disk -eq 'Vorsicht'){Add-DiagnosisRecommendation $rec 2 'Backup' 'Kundendaten sichern' 'Der Datenträger meldet Auffälligkeiten (SMART: Vorsicht). Vor jeder Reparatur die Daten sichern.'}
        if($script:SsdFirmwareIssue -and $script:SsdFirmwareIssue.Level -eq 'limit'){& $fact ('SMART: '+$script:SsdFirmwareIssue.Text);Add-DiagnosisRecommendation $rec 2 '' 'SSD-Firmwarefehler' ('Bekannter Firmwarefehler: '+$script:SsdFirmwareIssue.Text+' Erklärt „PC extrem langsam/startet ewig“ auch bei gutem SMART-Zustand. Daten sichern, Firmware-Update des Geräteherstellers (z. B. Dell) bzw. von Micron prüfen, sonst SSD tauschen.')}
        elseif($script:SsdFirmwareIssue -and $script:SsdFirmwareIssue.Level -eq 'warn'){Add-DiagnosisRecommendation $rec 5 '' 'SSD-Firmware prüfen' ($script:SsdFirmwareIssue.Text+' Firmware-Update prüfen bzw. Tausch einplanen.')}
        try{$di=New-Object IO.DriveInfo $root;$freeGb=[Math]::Round($di.AvailableFreeSpace/1GB,1);& $fact ("Freier Speicher auf {0}: {1} GB von {2} GB" -f $drive.TrimEnd('\'),$freeGb,[Math]::Round($di.TotalSize/1GB));if($freeGb -lt 1){Add-DiagnosisRecommendation $rec 1 '' 'Speicherplatz freigeben' "Nur $freeGb GB frei: Windows kann so weder Updates abschließen noch zuverlässig starten. Zuerst Platz schaffen (Daten sichern und auslagern, Temp-Ordner leeren)."}elseif($freeGb -lt 8){Add-DiagnosisRecommendation $rec 5 '' 'Speicherplatz freigeben' "Nur $freeGb GB frei: kumulative Updates brauchen meist 10 GB oder mehr und scheitern sonst."}
            elseif($freeGb -lt 15 -or ($di.TotalSize -gt 0 -and $di.AvailableFreeSpace/$di.TotalSize -lt 0.10)){Add-DiagnosisRecommendation $rec 6 '' 'Speicherplatz freigeben' ("Nur {0} GB frei ({1:N0} % des Laufwerks): Windows und Updates werden langsam bzw. unzuverlässig. Sobald Windows startet, aufräumen (System-Service-Kit 'Bereinigung (Temp & Caches)', Daten auslagern)." -f $freeGb,($di.AvailableFreeSpace*100/$di.TotalSize))}}catch{}

        if($script:DiskCrcErrors.Count){
            $crcText=@($script:DiskCrcErrors | ForEach-Object {'{0} ({1}) {2}' -f $_.Model,$_.Letter,$_.Count.ToString('N0',[Globalization.CultureInfo]'de-DE')}) -join '; '
            & $fact "SATA-Übertragungsfehler (CRC): $crcText"
            Add-ReportDetail 'SATA-Übertragungsfehler (CRC)' $crcText
            Add-DiagnosisRecommendation $rec 5 '' 'SATA-Kabel prüfen (Übertragungsfehler)' "Übertragungsfehler zwischen Laufwerk und Mainboard: $crcText. Meist Kabel, Stecker oder Anschluss; mögliche Ursache für beschädigte Dateien. Der Zähler läuft über die gesamte Lebensdauer – nur ein weiterer Anstieg belegt ein aktuelles Problem."
        }

        # ---- Registry und Sprache (22.12.2026)
        $hives=$null
        try{$hives=Test-OfflineRegistry -WindowsRoot $root -LogPath $log
            if($hives.Damaged){
                & $fact ('WINDOWS-REGISTRY ZERSTÖRT: '+($hives.Problems -join '; ')+'. '+$hives.RegBack+'.')
                Add-ReportDetail 'Windows-Registry' ('Zerstört – '+($hives.Problems -join '; '))
            }else{& $fact 'Windows-Registry (SYSTEM, SOFTWARE): Kernbereiche vollständig.'}
        }catch{Add-ToolkitLog $log "WARNUNG: Registry-Prüfung fehlgeschlagen: $($_.Exception.Message)"}
        try{$langInfo=Get-OfflineLanguageInfo -WindowsRoot $root
            if($langInfo.Default){$langText=if($langInfo.Certain){$langInfo.Default}else{'mehrere, Hauptsprache nicht feststellbar'};if($langInfo.Installed.Count -gt 1){$langText+=' (Sprachpakete: '+($langInfo.Installed -join ', ')+')'};& $fact "Windows-Sprache: $langText";Add-ReportDetail 'Windows-Sprache' $langText}}catch{}

        # ---- Windows-Startreparatur
        Write-Host "`n[2/8] Protokoll der Windows-Startreparatur (SrtTrail) …" -ForegroundColor Cyan
        $srt=$null;try{$srt=Get-StartupRepairInfo -WindowsRoot $root -LogPath $log}catch{Add-ToolkitLog $log "WARNUNG: SrtTrail: $($_.Exception.Message)"}
        $srtOrig=$srt
        # Protokoll mitnehmen (Auswertung am Arbeitsplatz)
        foreach($sf in 'SrtTrail.txt','SrtTrail.log'){try{$sp0=Join-Path $root ("Windows\System32\LogFiles\Srt\"+$sf);if([IO.File]::Exists($sp0) -and ([IO.FileInfo]$sp0).Length -lt 10MB){[IO.File]::Copy($sp0,(Join-Path $logDir $sf),$true)}}catch{}}
        if($srt -and -not $srt.Recognised){& $fact 'Startreparatur: Protokoll vorhanden, Inhalt aber nicht auswertbar (Kopie SrtTrail.txt im Protokollordner).'}
        elseif($srt){& $fact ("Startreparatur: {0} Versuche, letzter erfolgreicher Start {1}, Ursache: {2}" -f $(if($srt.Attempts){$srt.Attempts}else{'unbekannt viele'}),$(if($srt.LastBoot){$srt.LastBoot}else{'unbekannt'}),$(if($srt.Causes.Count){$srt.Causes -join ' | '}else{'keine'}))}
        else{& $fact 'Kein Protokoll der Windows-Startreparatur vorhanden (WinRE hat noch nicht automatisch repariert).'}
        # Ist das SrtTrail-Protokoll überholt? Lief Windows danach noch (neuestes Ereignis im System-Ereignisprotokoll),
        # gelten dessen "letzter erfolgreicher Start" und Ursache nicht mehr.
        $srtStale=$false;$lastActivity=$null
        try{$evtx=Join-Path $root 'Windows\System32\winevt\Logs\System.evtx';if(Test-Path -LiteralPath $evtx){$lastActivity=(@(Get-WinEvent -Path $evtx -MaxEvents 1 -ErrorAction Stop) | Select-Object -First 1).TimeCreated}}catch{}
        if($lastActivity){& $fact ("Windows lief zuletzt (neuestes Ereignis im System-Protokoll): {0:dd.MM.yyyy HH:mm}" -f $lastActivity)}
        if($srt -and $srt.LastBootDate -and $lastActivity -and $lastActivity -gt $srt.LastBootDate.AddHours(2) -and $lastActivity -gt $srt.FileTime){
            $srtStale=$true
            & $fact ("Das Startreparatur-Protokoll ist überholt: Windows lief nach dessen Eintrag noch (zuletzt {0:dd.MM.yyyy HH:mm}). Dessen Ursache und Datum werden nicht mehr gewertet." -f $lastActivity)
            $srt=[pscustomobject]@{LastBoot=$lastActivity.ToString('dd.MM.yyyy HH:mm')+' Uhr (laut Ereignisprotokoll)';LastBootDate=$lastActivity;Attempts=$srt.Attempts;AttemptCount=0;Causes=@();Tokens=@();FaultyLcu=$false;FileTime=$srt.FileTime}
        }
        elseif($srt -and $srt.LastBootDate -and $lastActivity -and $lastActivity -gt $srt.LastBootDate.AddHours(2)){
            # PC lief nach dem letzten erfolgreichen Start ohne Neustart weiter, die Startreparatur kam erst danach
            # (Start 01.12., lief bis 08.12. 23:30 – Kundenbericht sagte fälschlich "startet seit 01.12. nicht").
            $srtOrig | Add-Member -NotePropertyName LastRun -NotePropertyValue $lastActivity -Force
            & $fact ("Windows lief nach dem letzten erfolgreichen Start ohne Neustart bis {0:dd.MM.yyyy HH:mm}; die Startprobleme beginnen danach." -f $lastActivity)
        }
        if($srtOrig){Add-StartupRepairReport $srtOrig}
        # Startreparatur NACH dem letzten Ereignis = Windows startet zurzeit nicht (auch wenn das letzte Ereignis < 24 h alt ist)
        $startFailsNow=[bool]($srt -and -not $srtStale -and $srt.FileTime -and $lastActivity -and $srt.FileTime -gt $lastActivity)

        # ---- Unvollstaendige Update-Vorgaenge
        Write-Host "`n[3/8] Unvollständige Update-Vorgänge …" -ForegroundColor Cyan
        $svc=Get-OfflineServicingState -WindowsRoot $root -LogPath $log
        foreach($i in $svc.Info){& $fact "Wartung: $i"}
        if($svc.Pending){
            & $fact ('Unvollständiger Update-Vorgang gespeichert: '+($svc.Reasons -join '; '))
            Add-ReportDetail 'Unvollständiger Update-Vorgang' 'Hinweis: gefunden'
            Add-DiagnosisRecommendation $rec 2 'OfflineRepair' 'Offline-Windows reparieren (bietet das Zurücknehmen an)' 'Ein unvollständiger Update-Vorgang ist gespeichert – häufige Ursache für Startschleifen ("Änderungen werden rückgängig gemacht"). Die Reparatur bietet DISM /RevertPendingActions an; danach neu starten.'
        }else{& $fact 'Kein unvollständiger Update-Vorgang gespeichert.'}
        try{$sp=Get-SystemProtectionStatus -WindowsRoot $root -LogPath $null;& $fact "Computerschutz: $($sp.Text)";Add-ReportDetail 'Computerschutz (Wiederherstellungspunkte)' $(if($sp.Enabled -eq $false){'Hinweis: ausgeschaltet'}elseif($sp.Enabled){'Eingeschaltet'}else{'Nicht ermittelbar'})
            if($sp.Enabled -and $sp.ShadowFiles){$script:DiagRestorePoints=$true}}catch{}   # Alternative 'Systemwiederherstellung' erst unten, nur neben einer Reparaturempfehlung 

        # ---- Zusatzsoftware: Abo-Virenschutz, Optimierer, PUP, veraltete Programme (Kundenbericht 'Weitere Hinweise',)
        try{
            $abo=@(Get-OfflineSubscriptionSoftware -WindowsRoot $root)
            foreach($a in $abo){Add-ToolkitLog $log ("HINWEIS Zusatzsoftware: {0} [{1}]" -f $a.Name,$a.Category)}
            if($abo.Count){
                $aboNames=@($abo | ForEach-Object {$_.Name}) -join ', '
                & $fact ("Zusatzsoftware installiert: "+(@($abo | ForEach-Object {'{0} [{1}]' -f $_.Name,$_.Category}) -join ', '))
                Add-ReportDetail 'Zusatzsoftware' (@($abo | ForEach-Object {'{0} [{1}]' -f $_.Name,$_.Category}) -join '; ')
                Add-DiagnosisRecommendation $rec 8 '' 'Zusatzsoftware mit dem Kunden klären' (Get-SubscriptionRecommendation $abo)
            }else{& $fact 'Keine Zusatzsoftware (Abo-Virenschutz, Optimierer, PUP, Bloatware/Testversionen, veraltet) gefunden.'}
        }catch{Add-ToolkitLog $log "WARNUNG: Zusatzsoftware nicht prüfbar: $($_.Exception.Message)"}

        # ---- Treiber mit bekannten Startproblemen (PxHlpa64.sys < 3.1.17 + Updates ab 28.10.2026, Microsoft 02.12.2026)
        try{
            foreach($kd in @(Get-KnownProblemDrivers -WindowsRoot $root)){
                $runsNow=($lastActivity -and $lastActivity -gt (Get-Date).AddHours(-24) -and -not $clockWarning -and -not $startFailsNow)
                & $fact ("BEKANNTER PROBLEMTREIBER: {0} Version {1} (behoben ab {2}) – {3}" -f $kd.Path,$kd.Version,$kd.FixedVersion,$kd.Software)
                Add-ReportDetail 'Bekannter Problemtreiber' ("{0} Version {1} (behoben ab {2})" -f $kd.File,$kd.Version,$kd.FixedVersion)
                $why=("{0} Version {1} ist vorhanden ({2}). Bekannter Fehler: {3}. Abhilfe laut Microsoft: Treiber umbenennen, danach die Software aktualisieren oder deinstallieren. Vor Neuinstallation oder Datenträgertausch zuerst das versuchen." -f $kd.File,$kd.Version,$kd.Software,$kd.Problem)
                if($runsNow){Add-DiagnosisRecommendation $rec 4 'DisableDriver' ("Treiber {0} ersetzen (bekanntes Startproblem)" -f $kd.File) ("Windows lief zuletzt noch – das Problem tritt nur mit aktivierter VBS auf, kann aber mit dem nächsten Update auftreten. "+$why)}
                else{Add-DiagnosisRecommendation $rec 1 'DisableDriver' ("Treiber {0} deaktivieren (bekanntes Startproblem)" -f $kd.File) $why}
            }
        }catch{Add-ToolkitLog $log "WARNUNG: Treiberprüfung (bekannte Startprobleme) fehlgeschlagen: $($_.Exception.Message)"}

        # ---- Intel Core 13./14. Gen Desktop: Vmin-Shift-Instabilität (Mikrocode laut laufendem System = BIOS-Stand dieses PCs)
        try{$cpu=Get-IntelRaptorLakeInfo;if($cpu.Generation){& $fact ("Prozessor: {0} – {1}, Mikrocode {2}" -f $cpu.Cpu,$cpu.Generation,$cpu.RevisionText)}
            $adv=Get-IntelRaptorLakeAdvice $cpu;if($adv){Add-ReportDetail 'Intel-Prozessor (Instabilität 13./14. Gen)' ("{0}, Mikrocode {1} – BIOS-Update nötig" -f $cpu.Cpu,$cpu.RevisionText);Add-DiagnosisRecommendation $rec 3 '' 'BIOS aktualisieren (Intel-Prozessor 13./14. Gen)' $adv}}catch{}

        # ---- Secure Boot (Zertifikate 2023) und Windows-Schlüssel des Herstellers: Firmware DIESES PCs, im PE direkt lesbar
        try{$sbi=Get-SecureBootCertInfo
            $yn={param($v) if($null -eq $v){'nicht lesbar'}elseif($v){'ja'}else{'NEIN'}}
            if($sbi.Firmware -ne 'UEFI'){& $fact ("Firmware: {0} (kein UEFI)" -f $sbi.Firmware)}
            elseif(-not $sbi.Readable){& $fact ("Firmware: UEFI; Secure Boot nicht lesbar ({0})" -f $sbi.Error)}
            elseif($sbi.Supported -eq $false){& $fact 'Firmware: UEFI ohne Secure Boot'}
            else{& $fact ("Firmware: UEFI; Secure Boot {0}{1}; Zertifikat 'Windows UEFI CA 2023' (db): {2}; KEK 2023: {3}; Werkschlüssel enthalten CA 2023: {4}" -f $(if($sbi.SecureBoot){'ein'}else{'AUS'}),$(if($sbi.SetupMode){' (Setup-Modus)'}else{''}),(& $yn $sbi.Db2023),(& $yn $sbi.Kek2023),(& $yn $sbi.DefaultDb2023))}
            $sbAdv=Get-SecureBootCertAdvice $sbi
            if($sbAdv){Add-ReportDetail 'Secure Boot' ('Zertifikate 2023 fehlen ({0})' -f $(if($sbi.Db2023 -eq $false){'db'}else{'KEK'}));Add-DiagnosisRecommendation $rec 7 '' 'Secure-Boot-Zertifikate 2023 nachrüsten (im laufenden Windows)' ($sbAdv+' Das ist NICHT die Ursache eines Startproblems. Startet Windows aber nach einem BIOS-Reset/-Update mit einer Secure-Boot-Meldung nicht mehr: im BIOS die Werkschlüssel laden bzw. Secure Boot testweise ausschalten.')}
        }catch{Add-ToolkitLog $log "WARNUNG: Secure-Boot-Prüfung fehlgeschlagen: $($_.Exception.Message)"}

        # ---- Supportende der Windows-Version (Techniker-News 14.12.2026: 24H2 Home/Pro seit 13.10.2026 ohne Sicherheitsupdates)
        try{if($target){$wsa=Get-WindowsServicingAdvice -Edition $target.Edition -Build $target.Build -DisplayVersion $target.Version
            if($wsa){& $fact ("Windows-Version {0} ({1}): Sicherheitsupdates bis {2:dd.MM.yyyy}{3}" -f $wsa.Version,$wsa.Group,$wsa.End,$(if($wsa.Expired){' – ABGELAUFEN'}else{''}))
                if($wsa.Text){Add-ReportDetail 'Windows-Support' $(if($wsa.Expired){'Hinweis: Version {0} seit {1:dd.MM.yyyy} ohne Sicherheitsupdates' -f $wsa.Version,$wsa.End}else{'Version {0}: Supportende am {1:dd.MM.yyyy}' -f $wsa.Version,$wsa.End})
                    Add-DiagnosisRecommendation $rec 7 '' 'Windows-Funktionsupdate installieren (im laufenden Windows)' ($wsa.Text+' Das ist NICHT die Ursache eines Startproblems.')}}
            # Ältere Windows-Versionen ohne Sicherheitsupdates (Windows 7). Windows 10: Ende 14.10.2025, ESU für Privatkunden bis 13.10.2026.
            $oldEnd=switch($target.Family){'Windows Vista'{[datetime]'2017-04-11'}'Windows 7'{[datetime]'2020-01-14'}'Windows 8'{[datetime]'2016-01-12'}'Windows 8.1'{[datetime]'2023-01-10'}'Windows 10'{[datetime]'2026-10-13'}default{$null}}
            if($oldEnd -and $target.Edition -notmatch '(?i)EnterpriseS|Server' -and (Get-Date).Date -gt $oldEnd){
                & $fact ("{0}: ohne Sicherheitsupdates seit {1:dd.MM.yyyy}" -f $target.Family,$oldEnd)
                Add-ReportDetail 'Windows-Support' ('Hinweis: {0} seit {1:dd.MM.yyyy} ohne Sicherheitsupdates' -f $target.Family,$oldEnd)
                Add-DiagnosisRecommendation $rec 7 '' 'Windows-Umstieg planen (Windows ohne Sicherheitsupdates)' ('{0} erhält seit {1:dd.MM.yyyy} keine Sicherheitsupdates mehr. Umstieg auf Windows 11 (bzw. neuen PC) mit dem Kunden klären. Das ist NICHT die Ursache eines Startproblems.' -f $target.Family,$oldEnd)}}

        }catch{Add-ToolkitLog $log "WARNUNG: Supportende der Windows-Version nicht prüfbar: $($_.Exception.Message)"}
        try{$pk=Get-FirmwareProductKey
            if($pk.Present){& $fact ("Windows-Schlüssel des Herstellers im BIOS: {0} – eine Neuinstallation derselben Edition (Home/Pro) aktiviert sich automatisch" -f $pk.Masked);Add-ReportDetail 'Windows-Lizenz' ("Herstellerschlüssel im BIOS ({0})" -f $pk.Masked)}
            elseif($pk.Readable){& $fact 'Windows-Schlüssel des Herstellers im BIOS: keiner (Lizenz per Aufkleber, Kauf oder digitale Lizenz – vor einer Neuinstallation klären)';Add-ReportDetail 'Windows-Lizenz' 'kein Herstellerschlüssel im BIOS – vor einer Neuinstallation Lizenz klären'}
        }catch{}

        # ---- CBS.log
        Write-Host "`n[4/8] Update-Protokoll (CBS.log) …" -ForegroundColor Cyan
        $cbs=$null;try{$cbs=Get-CbsLogSummary -WindowsRoot $root}catch{Add-ToolkitLog $log "WARNUNG: CBS.log: $($_.Exception.Message)"}
        if($cbs){
            if($cbs.LastEntry){& $fact ("CBS.log: letzter Eintrag {0:dd.MM.yyyy HH:mm}" -f $cbs.LastEntry)}
            foreach($u in ($cbs.Lcu | Where-Object {$_.State -eq 'Installed'} | Select-Object -Last 3)){& $fact ("CBS.log: kumulatives Update {0} installiert am {1:dd.MM.yyyy HH:mm}" -f $u.Version,$u.Time)}
            if($cbs.SafeMode){& $fact ("CBS.log: Windows lief zuletzt im abgesicherten Modus ({0:dd.MM.yyyy HH:mm})" -f $cbs.SafeMode)}
            if($cbs.FailedState){& $fact ("CBS.log: fehlgeschlagener Wartungsvorgang beim Start ({0:dd.MM.yyyy HH:mm}), Fehler {1}" -f $cbs.FailedState,($cbs.FailureCodes -join ', '))}
        }else{& $fact 'CBS.log nicht gefunden.'}

        # ---- Installierte kumulative Updates
        Write-Host "`n[5/8] Installierte kumulative Updates (DISM, dauert etwas) …" -ForegroundColor Cyan
        $packages=@();try{$packages=@(Get-InstalledRollupPackages -WindowsRoot $root -LogPath $log)}catch{Add-ToolkitLog $log "WARNUNG: Paketliste nicht lesbar: $($_.Exception.Message)"}
        $newest=$null;$newestDate=$null
        foreach($p in $packages){$d=[datetime]::MinValue;if([datetime]::TryParse([string]$p.InstallTime,[Globalization.CultureInfo]::GetCultureInfo('de-DE'),[Globalization.DateTimeStyles]::None,[ref]$d)){if(-not $newestDate -or $d -gt $newestDate){$newestDate=$d;$newest=$p}}elseif(-not $newest){$newest=$p}}
        $installedVersion='';if($newest -and $newest.Identity -match '~~([\d.]+)$'){$installedVersion=$Matches[1]}
        if($newest){& $fact ("Aktuell installiertes kumulatives Update: {0} (Install Time {1})" -f $installedVersion,$newest.InstallTime)}
        # Hat die Windows-Startreparatur ein neueres Update schon selbst entfernt? (in CBS.log installiert, jetzt nicht mehr)
        $removedByWinRe=$null
        if($cbs -and $installedVersion){
            $toV={param($s) try{[version](($s -split '\.')[0..1] -join '.')}catch{[version]'0.0'}}
            $removedByWinRe=$cbs.Lcu | Where-Object {$_.State -eq 'Installed' -and (& $toV $_.Version) -gt (& $toV $installedVersion)} | Select-Object -Last 1
            if($removedByWinRe){& $fact ("Das in CBS.log zuletzt installierte Update {0} ({1:dd.MM.yyyy}) ist nicht mehr installiert – vermutlich hat die Windows-Startreparatur es bereits entfernt." -f $removedByWinRe.Version,$removedByWinRe.Time)}
        }
        $lcuSuspect=$false;$lcuReason=''
        if($srt -and $srt.FaultyLcu){$lcuSuspect=$true;$lcuReason='Die Windows-Startreparatur meldet ein fehlerhaftes kumulatives Update (FaultyLCUInstalled).'}
        # Liegt die Installation mindestens 10 Minuten VOR dem letzten erfolgreichen Start, ist Windows mit dem Update schon
        # einmal normal hochgefahren -> nur noch schwacher Verdacht (installiert 15:06, Start 16:07 ok, Fehler erst 16:44).
        $lcuBootedOk=($newestDate -and $srt -and $srt.LastBootDate -and $newestDate -lt $srt.LastBootDate.AddMinutes(-10))
        if($newestDate -and $srt -and $srt.LastBootDate -and $newestDate -ge $srt.LastBootDate.AddDays(-2)){
            $lcuSuspect=$true
            if($lcuBootedOk -and -not $srt.FaultyLcu){$lcuReason+=(' Das Update {0} wurde am {1:dd.MM.yyyy HH:mm} installiert; Windows ist danach noch erfolgreich gestartet ({2}) – als Ursache daher nur möglich, nicht wahrscheinlich.' -f $installedVersion,$newestDate,$srt.LastBoot)}
            else{$lcuReason+=(' Das Update {0} wurde am {1:dd.MM.yyyy} installiert – kurz vor bzw. nach dem letzten erfolgreichen Start ({2}).' -f $installedVersion,$newestDate,$srt.LastBoot)}
        }
        # Wurde das jetzige Update erst NACH dem letzten erfolgreichen Start "installiert", ist es nur wieder aktiv geworden
        # (Windows setzt beim Entfernen eines neueren Updates das Datum neu) – es ist nicht die Ursache (Erfahrungswert).
        $reactivated=($newestDate -and $srt -and $srt.LastBootDate -and $newestDate -gt $srt.LastBootDate)
        if($reactivated -or ($removedByWinRe -and $lcuSuspect)){
            & $fact ("Update {0} ist vermutlich nur wieder aktiv geworden (Datum {1:dd.MM.yyyy HH:mm} liegt nach dem letzten erfolgreichen Start) – nicht die Ursache." -f $installedVersion,$newestDate)
            $lcuSuspect=$false;$lcuReactivated=$true
        }else{$lcuReactivated=$false}
        if($svc.Pending -and $lcuSuspect){& $fact 'Update-Entfernung derzeit nicht möglich: Ein Wartungsvorgang ist offen (DISM würde mit 0x800F082F abbrechen).';$lcuSuspect=$false}
        if($lcuSuspect -and $newest){
            if($removedByWinRe){Add-DiagnosisRecommendation $rec 4 'RemoveUpdate' "Kumulatives Update $installedVersion entfernen (nur wenn Reparatur nicht hilft)" ($lcuReason.Trim()+" Achtung: Das eigentlich installierte Update $($removedByWinRe.Version) ist offenbar schon entfernt. Erst die Offline-Reparatur versuchen; $installedVersion nur entfernen, wenn Windows danach immer noch nicht startet.")}
            elseif($lcuBootedOk -and -not $srt.FaultyLcu){Add-DiagnosisRecommendation $rec 5 'RemoveUpdate' "Kumulatives Update $installedVersion entfernen (nur wenn andere Schritte nicht helfen)" ($lcuReason.Trim()+' Zuerst die anderen Empfehlungen (z. B. Offline-Reparatur, Systemwiederherstellung) versuchen.')}
            else{Add-DiagnosisRecommendation $rec 3 'RemoveUpdate' "Kumulatives Update $installedVersion entfernen" ($lcuReason.Trim()+' Danach neu starten und prüfen, ob Windows wieder startet.')}
        }

        if($script:DiagRestorePoints -and ($lcuReactivated -or $removedByWinRe -or $svc.Pending)){
            $before=if($srt -and $srt.LastBootDate){$srt.LastBootDate.ToString('dd.MM.yyyy HH:mm')}else{'Beginn des Problems'}
            if($srtStale){$before+=' (letzter Betrieb)'}
            $keep=@($rec | Where-Object {$_.Title -ne 'Alternative: Systemwiederherstellung'});$rec.Clear();foreach($k in $keep){[void]$rec.Add($k)}   # allgemeinen Hinweis durch den konkreten ersetzen
            Add-DiagnosisRecommendation $rec 3 'SystemRestore' "Systemwiederherstellung auf einen Punkt vor dem $before" "Es wurden bereits Updates entfernt bzw. ein Update-Vorgang hängt. Sauberer als weiteres Entfernen: Windows-Wiederherstellung (WinRE) > Problembehandlung > Erweiterte Optionen > Systemwiederherstellung, Punkt VOR dem $before wählen (stellt Systemdateien und Registry dieses Tages wieder her; Kundendaten bleiben). Vorher 'Kundendaten sichern'."
        }

        # ---- Absturzabbilder
        Write-Host "`n[6/8] Absturzabbilder (Bluescreens) …" -ForegroundColor Cyan
        $dumps=@(Get-CrashDumpSummary -WindowsRoot $root)
        $since=(Get-Date).AddDays(-30);if($srt -and $srt.LastBootDate){$since=$srt.LastBootDate.AddDays(-3)}
        $recent=@($dumps | Where-Object {$_.Time -ge $since})
        if($dumps.Count){foreach($d in ($dumps | Select-Object -First 5)){& $fact ("Absturzabbild {0} vom {1:dd.MM.yyyy HH:mm}: {2}" -f $d.File,$d.Time,$(if($null -ne $d.Code){('0x{0:X8} {1}' -f $d.Code,$d.Name).Trim()}else{'Code nicht lesbar'}))}}
        else{& $fact 'Keine Absturzabbilder (Minidump/MEMORY.DMP) vorhanden.'}
        # Auslösender Treiber laut Absturzabbild (BlueScreenView im Programmordner)
        $bsvCrashes=@()
        if($dumps.Count){
            $bsv=Get-StickBlueScreenViewPath
            if($bsv){$bsvCrashes=@(Get-BlueScreenDrivers -DumpFolder (Join-Path $root 'Windows\Minidump') -ToolPath $bsv -Days 60 -WorkRoot $env:TEMP)}
            else{Add-ToolkitLog $log 'BlueScreenView nicht gefunden (Programmordner\BlueScreenView) – auslösender Treiber nicht ermittelbar.'}
            foreach($grp in ($bsvCrashes | Group-Object Driver | Sort-Object Count -Descending)){
                $c=$grp.Group[0];$lastCrash=($grp.Group | Where-Object {$_.Time} | Sort-Object Time -Descending | Select-Object -First 1).Time
                & $fact ("Bluescreen-Ursache laut Absturzabbild: {0} – {1}x, zuletzt {2}; {3}{4}" -f $(if($grp.Name){$grp.Name}else{'unbekannt'}),$grp.Count,$(if($lastCrash){$lastCrash.ToString('dd.MM.yyyy HH:mm')}else{'?'}),((@($grp.Group | ForEach-Object {('{0} {1}' -f $_.Name,$_.Code).Trim()} | Select-Object -Unique)) -join ', '),$(if($c.Hint){" ($($c.Hint))"}else{''}))
            }
            # Fremdtreiber = nicht als Windows-Bestandteil bekannt und Datei im Kunden-Windows nicht von Microsoft
            $isMicrosoft={param($n) try{[string](Get-Item -LiteralPath (Join-Path $root "Windows\System32\drivers\$n") -Force -ErrorAction Stop).VersionInfo.CompanyName -match '(?i)microsoft'}catch{$false}}
            $foreign=@($bsvCrashes | Where-Object {$_.Driver -and [string]$_.Hint -notmatch '^Windows-' -and -not (& $isMicrosoft $_.Driver)} | Group-Object Driver | Sort-Object Count -Descending)
            foreach($grp in $foreign){
                $c=$grp.Group[0];$label=if($c.Hint){$c.Hint}elseif($c.Description){$c.Description}else{'Fremdtreiber'}
                $advice=if($c.Hint -match 'Virenschutz|Malwarebytes'){'Windows abgesichert starten und das Programm mit dem Entfernungstool des Herstellers deinstallieren.'}elseif($c.Hint -match 'Grafik'){'Windows abgesichert starten und den Grafiktreiber mit DDU entfernen; nach dem Start den aktuellen Treiber vom Hersteller installieren.'}else{'Windows abgesichert starten und den Treiber bzw. das zugehörige Programm deinstallieren oder zurücksetzen (Geräte-Manager).'}
                Add-DiagnosisRecommendation $rec 3 '' ("Treiber {0} als Absturzursache" -f $grp.Name) ("Laut Absturzabbild ({0}x) hat der Treiber {1} ({2}) den Bluescreen ausgelöst. {3}" -f $grp.Count,$grp.Name,$label,$advice)
                Add-ReportDetail 'Absturzursache (Treiber)' ("{0} – {1} ({2}x)" -f $grp.Name,$label,$grp.Count)
            }
        }
        if($recent.Count){
            $codes=@($recent | Where-Object {$null -ne $_.Code} | ForEach-Object {'{0:X}' -f $_.Code} | Select-Object -Unique)   # Hex-Text, s. Get-BugcheckName
            $codeText=(($recent | Where-Object {$null -ne $_.Code} | ForEach-Object {('0x{0:X} {1}' -f $_.Code,$_.Name).Trim()} | Select-Object -Unique) -join ', ')
            Add-ReportDetail 'Bluescreens' ("{0} {3} seit {1:dd.MM.yyyy} ({2})" -f $recent.Count,$since,$codeText,$(if($recent.Count -eq 1){'Absturz'}else{'Abstürze'}))
            if(@($codes | Where-Object {$_ -in '7B','ED'}).Count){Add-DiagnosisRecommendation $rec 2 '' 'BIOS/UEFI: Speichercontroller prüfen' "Bluescreen ${codeText}: Windows findet das Startlaufwerk nicht. Im BIOS den SATA-/NVMe-Modus (AHCI/RAID/Intel VMD) prüfen – wurde er geändert oder ein BIOS-Update eingespielt? Danach ggf. Offline-Reparatur."}
            if(@($codes | Where-Object {$_ -in '124','1A','7A','154','24','101'}).Count){Add-DiagnosisRecommendation $rec 2 'Backup' 'Kundendaten sichern, Hardware prüfen' "Bluescreen ${codeText} deutet auf Hardware (RAM, Datenträger, CPU) oder Dateisystem hin. Daten sichern, Speichertest (z. B. MemTest86) und Datenträgertest durchführen; danach Offline-Reparatur mit CHKDSK."}
            if(@($codes | Where-Object {$_ -in 'EF','F4','C000021A','6B'}).Count){Add-DiagnosisRecommendation $rec 3 'OfflineRepair' 'Offline-Windows reparieren' "Bluescreen ${codeText}: ein wichtiger Systemprozess ist abgestürzt – oft beschädigte Systemdateien. DISM und SFC offline ausführen."}
            if(@($codes | Where-Object {$_ -in 'A','1E','3B','50','7E','9F','C2','C4','D1','116','119','133','139','1000007E','1000008E'}).Count){Add-DiagnosisRecommendation $rec 4 '' 'Treiber prüfen (abgesicherter Modus)' "Bluescreen ${codeText} deutet meist auf einen Treiber (Grafik, Virenschutz, Speicher, WLAN). Windows im abgesicherten Modus starten und zuletzt installierte Treiber/Software (z. B. Virenschutz) entfernen; ist ein kumulatives Update kurz davor installiert worden, dieses entfernen."}
        }

        # ---- Ereignisprotokoll
        Write-Host "`n[7/8] System-Ereignisprotokoll (letzte 14 Tage) …" -ForegroundColor Cyan
        $ev=Get-OfflineEventSummary -WindowsRoot $root
        if(-not $ev.Ok){& $fact "Ereignisprotokoll nicht auswertbar: $($ev.Note)"}
        else{
            if($ev.Note){Add-ToolkitLog $log "Ereignisprotokoll: $($ev.Note)"}
            $g=@($ev.Events | Group-Object Id,ProviderName)
            if(-not $g.Count){& $fact 'Ereignisprotokoll: keine auffälligen Ereignisse in den letzten 14 Tagen.'}
            foreach($x in $g){$newestEv=($x.Group | Sort-Object TimeCreated -Descending | Select-Object -First 1).TimeCreated;& $fact ("Ereignis {0} ({1}): {2}x, zuletzt {3:dd.MM.yyyy HH:mm}" -f $x.Group[0].Id,$x.Group[0].ProviderName,$x.Count,$newestEv)}
            $diskErr=@($ev.Events | Where-Object {($_.Id -in 7,11,51 -and $_.ProviderName -match '(?i)^(disk|stor|nvme|iaStor|stornvme|storahci)') -or ($_.Id -eq 55 -and $_.ProviderName -match '(?i)ntfs')})
            if($diskErr.Count){Add-DiagnosisRecommendation $rec 2 'OfflineRepair' 'Daten sichern, dann Offline-Reparatur mit CHKDSK' ("{0} Datenträger-/Dateisystemfehler im Ereignisprotokoll (ID 7/11/51 bzw. Ntfs 55). Zuerst Daten sichern, dann CHKDSK in der Offline-Reparatur." -f $diskErr.Count)}
            # Update kurz vor den ersten unerwarteten Abschaltungen + Wiederherstellungspunkt davor -> Systemwiederherstellung zuerst.
            
            $crashes=@($ev.Events | Where-Object {$_.Id -in 41,6008} | Sort-Object TimeCreated)
            if($newestDate -and $crashes.Count -and -not $lcuReactivated -and -not $srtStale){
                $firstAfter=@($crashes | Where-Object {$_.TimeCreated -ge $newestDate.AddHours(-2)} | Select-Object -First 1)
                if($firstAfter.Count -and $firstAfter[0].TimeCreated -le $newestDate.AddDays(4) -and @($crashes | Where-Object {$_.TimeCreated -lt $newestDate.AddHours(-2) -and $_.TimeCreated -ge $newestDate.AddDays(-14)}).Count -eq 0){
                    & $fact ("Die unerwarteten Abschaltungen beginnen nach der Installation von Update {0} ({1:dd.MM.yyyy HH:mm}); erste am {2:dd.MM.yyyy HH:mm}, in 14 Tagen davor keine." -f $installedVersion,$newestDate,$firstAfter[0].TimeCreated)
                    # Startet Windows normal (keine aktuelle Startreparatur) und lief nach der letzten Abschaltung weiter, ist der
                    # zeitliche Zusammenhang allein kein Grund zum Zurücksetzen – das Update käme ohnehin sofort wieder
                    # (2x Kernel-Power 41, Windows lief danach normal; vermutlich hart ausgeschaltet).
                    $afterCrashes=@($crashes | Where-Object {$_.TimeCreated -ge $newestDate.AddHours(-2)})
                    $lastCrash=($afterCrashes | Select-Object -Last 1).TimeCreated
                    # 41 (Kernel-Power) und 6008 (EventLog) melden denselben Vorfall -> 41 zählen, sonst 6008.
                    $incidents=@($afterCrashes | Where-Object {$_.Id -eq 41}).Count;if(-not $incidents){$incidents=$afterCrashes.Count}
                    $windowsRuns=((-not $srt) -or $srtStale) -and $lastActivity -and $lastActivity -ge $lastCrash.AddMinutes(10)
                    if($windowsRuns -and $incidents -lt 3){
                        & $fact ("Windows lief nach der letzten unerwarteten Abschaltung ({0:dd.MM.yyyy HH:mm}) normal weiter (bis {1:dd.MM.yyyy HH:mm}); bei nur {2} Abschaltung(en) eher ausgeschaltet/Akku leer – kein Hinweis auf ein fehlerhaftes Update, keine Empfehlung." -f $lastCrash,$lastActivity,$incidents)
                    }elseif($windowsRuns){
                        Add-DiagnosisRecommendation $rec 5 '' 'Beobachten: unerwartete Abschaltungen seit dem letzten Update' ("Seit dem kumulativen Update {0} {1}x unerwartet abgeschaltet, Windows startet aber normal. Nur wenn die Abschaltungen weitergehen: im laufenden Windows 'Startanalyse'/'Systemdiagnose' (System-Service-Kit) und Akku/Netzteil/Temperatur prüfen. Zurücksetzen bringt nichts, solange Windows Update das Update gleich wieder installiert." -f $installedVersion,$incidents)
                    }elseif($script:DiagRestorePoints){
                        $keep=@($rec | Where-Object {$_.TaskId -ne 'SystemRestore'});$rec.Clear();foreach($k in $keep){[void]$rec.Add($k)}
                        Add-DiagnosisRecommendation $rec 1 'SystemRestore' ("Systemwiederherstellung auf einen Punkt vor dem Update {0} ({1:dd.MM.yyyy HH:mm})" -f $installedVersion,$newestDate) ("Die Probleme beginnen direkt nach dem kumulativen Update {0}. Den letzten Wiederherstellungspunkt VOR dessen Installation wählen (Windows legt ihn meist unmittelbar davor an). Danach Windows Update pausieren, bis ein neueres Update erscheint. Vorher 'Kundendaten sichern'." -f $installedVersion)
                    }else{Add-DiagnosisRecommendation $rec 2 'RemoveUpdate' "Kumulatives Update $installedVersion entfernen" ("Die Probleme beginnen direkt nach dem kumulativen Update {0}; Wiederherstellungspunkte sind nicht vorhanden. Update entfernen, danach Windows Update pausieren." -f $installedVersion)}
                }
            }
        }

        # ---- Intel 13./14. Gen: Verdacht auf bereits geschädigte CPU (betroffene CPU + WHEA/Bluescreens/Programmabstürze)
        try{
            if($cpu -and $cpu.Affected){
                $wheaCount=0;$bsodCount=0;$crashApps=0
                if($ev -and $ev.Ok){$wheaCount=@($ev.Events | Where-Object {[string]$_.ProviderName -match 'WHEA'}).Count;$bsodCount=@($ev.Events | Where-Object {$_.Id -eq 1001 -and [string]$_.ProviderName -match 'SystemErrorReporting'}).Count}
                $dumps30=@($dumps | Where-Object {$_.Time -ge (Get-Date).AddDays(-30)}).Count;if($dumps30 -gt $bsodCount){$bsodCount=$dumps30}
                $appLog=Join-Path $root 'Windows\System32\winevt\Logs\Application.evtx'
                if(Test-Path -LiteralPath $appLog -PathType Leaf){
                    try{$crashApps=@(Get-WinEvent -Path $appLog -FilterXPath '*[System[(EventID=1000) and TimeCreated[timediff(@SystemTime) <= 2592000000]]]' -MaxEvents 1000 -ErrorAction Stop | Where-Object {[string]$_.ProviderName -eq 'Application Error'} | ForEach-Object {if($_.Properties.Count){([string]$_.Properties[0].Value).ToLowerInvariant()}} | Where-Object {$_} | Select-Object -Unique).Count}catch{}
                }
                & $fact ("Intel 13./14. Gen – Instabilitätszeichen: WHEA {0} (14 Tage), Bluescreens {1}, abgestürzte Programme {2} verschiedene (30 Tage)" -f $wheaCount,$bsodCount,$crashApps)
                $damage=Get-IntelCpuDamageAdvice -Info $cpu -Whea $wheaCount -Bluescreens $bsodCount -CrashApps $crashApps -Days 30
                if($damage){
                    $keep=@($rec | Where-Object {$_.Title -ne 'BIOS aktualisieren (Intel-Prozessor 13./14. Gen)'});$rec.Clear();foreach($k in $keep){[void]$rec.Add($k)}
                    Add-ReportDetail 'Intel-Prozessor (Verdacht Schaden)' ("{0}, Mikrocode {1}: WHEA {2}, Bluescreens {3}, Programme {4}" -f $cpu.Cpu,$cpu.RevisionText,$wheaCount,$bsodCount,$crashApps)
                    Add-DiagnosisRecommendation $rec 1 '' 'Verdacht auf geschädigte CPU prüfen (Intel 13./14. Gen)' $damage
                }
            }
        }catch{Add-ToolkitLog $log "WARNUNG: Intel-Prüfung (Schaden) fehlgeschlagen: $($_.Exception.Message)"}

        # ---- Startprotokoll
        Write-Host "`n[8/8] Startprotokoll (ntbtlog.txt) und Treiber …" -ForegroundColor Cyan
        $bl=$null;try{$bl=Get-BootLogSummary -WindowsRoot $root}catch{}
        if($bl -and $bl.Sessions.Count){
            $s=$bl.Sessions[-1]
            $lastHint=Get-DriverHint $s.LastLoaded
            & $fact ("Startprotokoll: {0} Start(s) protokolliert, letzter {1:dd.MM.yyyy HH:mm} mit {2} geladenen Treibern, zuletzt geladen: {3}{4}" -f $bl.Sessions.Count,$s.Start,$s.Loaded,$s.LastLoaded,$(if($lastHint){" ($lastHint)"}else{''}))
        }else{& $fact 'Kein Startprotokoll (ntbtlog.txt) vorhanden – Startprotokollierung war nicht aktiviert.'}

        # ---- Treiber: Installationen kurz vor dem Problem, fehlgeschlagene Installationen, veränderte Treiberdateien
        try{
            $setup=@(Get-SetupApiDriverEvents -Path (Join-Path $root 'Windows\INF\setupapi.dev.log') -Days 45)
            $newDrivers=@($setup | Where-Object {$_.Status -eq 'OK' -and -not $_.Arrival})
            if($newDrivers.Count){
                Add-ToolkitLog $log ("Treiberinstallationen der letzten 45 Tage: {0}" -f $newDrivers.Count)
                foreach($i in ($newDrivers | Sort-Object Time -Descending | Select-Object -First 10)){Add-ToolkitLog $log ("  {0:dd.MM.yyyy HH:mm} {1}{2}" -f $i.Time,$i.Label,$(if($i.Inf){" ($($i.Inf))"}else{''}))}
            }
            # Beginn des Problems: letzter erfolgreicher Start (SrtTrail) bzw. erster Absturz. Treiber, die regelmäßig neu installiert werden
            # (>= 3x in 45 Tagen, z. B. Gaming Services), sind Routine und zählen nicht.
            $problemStart=$null;$windowEnd=$null
            if($srt -and $srt.LastBootDate){$problemStart=$srt.LastBootDate;$windowEnd=if($srt.FileTime){$srt.FileTime}else{Get-Date}}
            elseif($recent.Count){$problemStart=($recent | Sort-Object Time | Select-Object -First 1).Time;$windowEnd=$problemStart.AddHours(1)}
            if($problemStart){
                $routine=@($newDrivers | Group-Object Label | Where-Object {$_.Count -ge 3} | ForEach-Object {$_.Name})
                $beforeProblem=@($newDrivers | Where-Object {$_.Time -ge $problemStart.AddDays(-3) -and $_.Time -le $windowEnd -and $routine -notcontains $_.Label})
                if($beforeProblem.Count){
                    $names=(@($beforeProblem | ForEach-Object {'{0} ({1:dd.MM. HH:mm})' -f $_.Label,$_.Time} | Select-Object -Unique) -join '; ')
                    & $fact ("Treiber kurz vor bzw. nach dem letzten erfolgreichen Start installiert: {0}" -f $names)
                    Add-DiagnosisRecommendation $rec 4 '' 'Kürzlich installierte Treiber als Ursache prüfen' ("Kurz vor Beginn des Problems ({0:dd.MM.yyyy HH:mm}) wurden Treiber installiert: {1}. Windows abgesichert starten und diese Treiber im Geräte-Manager zurücksetzen bzw. deinstallieren; alternativ Systemwiederherstellung auf einen Punkt davor." -f $problemStart,$names)
                }
            }
            $openFail=@(Get-OpenSetupApiFailures -Events $setup)
            foreach($grp in ($openFail | Group-Object Label | Select-Object -First 8)){
                $last=$grp.Group | Sort-Object Time -Descending | Select-Object -First 1
                & $fact ("Treiberinstallation fehlgeschlagen: {0} – {1}x, zuletzt {2:dd.MM.yyyy HH:mm}; {3}{4}" -f $grp.Name,$grp.Count,$last.Time,$last.Code,$(if($last.CodeText){" ($($last.CodeText))"}else{''}))
            }
        }catch{Add-ToolkitLog $log ("WARNUNG: setupapi.dev.log nicht auswertbar: {0}" -f $_.Exception.Message)}
        $badFiles=@();try{$badFiles=@(Get-OfflineDriverFileIssues -WindowsRoot $root)}catch{}
        foreach($b in $badFiles){& $fact ("Treiberdatei verändert oder beschädigt (Signatur passt nicht zum Inhalt): {0}{1}" -f $b.File,$(if($b.Hint){" ($($b.Hint))"}elseif($b.Company){" ($($b.Company))"}else{''}))}
        if($badFiles.Count){Add-DiagnosisRecommendation $rec 3 '' 'Beschädigte Treiberdateien ersetzen' ("{0} Treiberdatei(en) sind verändert oder beschädigt ({1}). Windows abgesichert starten und den zugehörigen Treiber bzw. das Programm neu installieren; Datenträger prüfen (SMART/CHKDSK)." -f $badFiles.Count,((@($badFiles | ForEach-Object {$_.File})) -join ', '))}

        # ---- Bootdateien: SrtTrail-Ursachen zum Start-Manager
        if($srt -and @($srt.Causes | Where-Object {$_ -match '(?i)Start-Manager|Startkonfiguration|Startkonfigurationsdaten|BCD|boot manager|boot configuration|bootmgr|winload|Startpartition|Systempartition'}).Count){
            Add-DiagnosisRecommendation $rec 3 'BootRepair' 'Bootreparatur (Startdateien neu erstellen)' ('Die Windows-Startreparatur meldet ein Problem mit dem Startvorgang: '+($srt.Causes -join '; ')+'. Die Startdateien neu erstellen (dauert ca. 1 Minute); hilft das nicht, Offline-Windows reparieren.')
        }
        if($srt -and -not $lcuSuspect -and @($srt.Causes | Where-Object {$_ -match $script:SrtCorruptPattern}).Count){
            Add-DiagnosisRecommendation $rec 3 'OfflineRepair' 'Offline-Windows reparieren' ('Die Windows-Startreparatur meldet beschädigte Startdateien: '+($srt.Causes -join '; ')+'. DISM/SFC und Bootdateien ausführen.')
        }
        if($removedByWinRe -or ($srt -and $srt.FaultyLcu)){
            Add-DiagnosisRecommendation $rec 3 'OfflineRepair' 'Offline-Windows reparieren' 'Nach einem fehlerhaften kumulativen Update: Systemdateien (DISM/SFC) und Bootdateien prüfen bzw. neu erstellen.'
        }
        # ---- Wurde in dieser Sitzung (auch vor einem Neustart) schon ein Update entfernt?
        $removal=@(Get-SessionRecords | Where-Object {$_.TaskId -eq 'RemoveUpdate' -and $_.Status -eq 'Erfolgreich'}) | Select-Object -Last 1
        if($removal){
            $removalEnd=ConvertTo-ReportDate $removal.End
            & $fact ("In dieser Sitzung wurde bereits ein kumulatives Update entfernt ({0:dd.MM.yyyy HH:mm})." -f $removalEnd)
            $keep=@($rec | Where-Object {$_.TaskId -ne 'RemoveUpdate'});$rec.Clear();foreach($k in $keep){[void]$rec.Add($k)}   # nicht gleich das naechste Update entfernen
            if($srt -and $srt.FileTime -gt $removalEnd){
                & $fact ("Windows ist danach trotzdem nicht gestartet: die Startreparatur lief erneut ({0:dd.MM.yyyy HH:mm})." -f $srt.FileTime)
                Add-DiagnosisRecommendation $rec 2 'OfflineRepair' 'Offline-Windows reparieren' 'Windows startet auch nach der Update-Entfernung nicht. Systemdateien (DISM/SFC) prüfen und die Bootdateien neu erstellen; kein weiteres Update entfernen, solange die Reparatur nicht versucht wurde.'
            }else{
                Add-DiagnosisRecommendation $rec 1 '' 'PC neu starten und Windows prüfen' 'Nach der Update-Entfernung wurde Windows noch nicht wieder gestartet (keine neuere Startreparatur). Zuerst normal starten und prüfen; weitere Reparaturen nur, wenn Windows weiterhin nicht startet.'
            }
        }
        if(-not @($rec | Where-Object {$_.TaskId}).Count){
            # Lief Windows vor kurzem noch normal (keine gültige Startreparatur, Ereignisse < 24 h alt, Uhr stimmt), keine
            # "Allgemeine Reparatur" vorschlagen (gesundes Testgerät bekam Reparatur/Systemwiederherstellung).
            if(((-not $srt) -or $srtStale) -and $lastActivity -and -not $clockWarning -and ((Get-Date)-$lastActivity).TotalHours -lt 24 -and ((Get-Date)-$lastActivity).TotalMinutes -gt -60){
                & $fact ("Windows lief zuletzt am {0:dd.MM.yyyy HH:mm} normal; keine Startreparatur und kein offener Update-Vorgang – kein Startproblem erkennbar." -f $lastActivity)
                Add-DiagnosisRecommendation $rec 6 '' 'Kein Startproblem erkennbar' ("Windows lief zuletzt am {0:dd.MM.yyyy HH:mm} normal, keine Windows-Startreparatur, kein offener Update-Vorgang. PC normal starten und prüfen; startet Windows doch nicht: 'Offline-Windows reparieren'." -f $lastActivity)
            }else{
                Add-DiagnosisRecommendation $rec 6 'OfflineRepair' 'Offline-Windows reparieren' 'Kein eindeutiger Befund. Allgemeine Reparatur: SMART, CHKDSK, DISM, SFC und bei Startproblemen die Bootdateien.'
            }
        }
        # ---- Zerstörte Registry: Reparaturen an Dateien/Startdateien helfen nicht -> Daten sichern, Rückkehrwege, Neuinstallation
        if($hives -and $hives.Damaged){
            $keep=@($rec | Where-Object {$_.TaskId -notin 'OfflineRepair','BootRepair','RemoveUpdate','DisableDriver','SystemRestore','Backup' -and $_.Title -notmatch '^(PC neu starten|Kein Startproblem)'});$rec.Clear();foreach($k in $keep){[void]$rec.Add($k)}
            Add-DiagnosisRecommendation $rec 1 'Backup' 'Kundendaten sichern' 'Die Windows-Registry ist zerstört, Windows muss voraussichtlich neu installiert werden. Vorher alle Daten sichern (auch von weiteren Laufwerken).'
            if($script:DiagRestorePoints){Add-DiagnosisRecommendation $rec 2 'SystemRestore' 'Systemwiederherstellung (stellt die Registry wieder her)' 'Es sind Wiederherstellungspunkte vorhanden. Sie enthalten eine ältere, evtl. noch vollständige Registry – nach der Datensicherung versuchen.'}
            $hiveWhy='Kernbereiche fehlen: '+($hives.Problems -join '; ')+'. CHKDSK, DISM, SFC und neue Startdateien beheben das nicht. '
            if($hives.RegBackUsable){$hiveWhy+='Rettungsweg: '+$hives.RegBack+' – nach der Datensicherung zurückkopieren. '}else{$hiveWhy+='RegBack: '+$hives.RegBack+'. '}
            Add-DiagnosisRecommendation $rec 2 '' 'Windows-Registry zerstört' ($hiveWhy+'Mögliche Auslöser: Arbeitsspeicher, SATA-Kabel, Datenträger, Stromausfall – vor einer Neuinstallation prüfen.')
        }
        if($script:DiagRestorePoints -and @($rec | Where-Object {$_.TaskId -in 'OfflineRepair','RemoveUpdate','BootRepair'}).Count -and -not @($rec | Where-Object {$_.TaskId -eq 'SystemRestore'}).Count){
            Add-DiagnosisRecommendation $rec 7 'SystemRestore' 'Alternative: Systemwiederherstellung' 'Es sind Wiederherstellungspunkte vorhanden. Wenn die Reparatur nicht hilft: WinRE > Problembehandlung > Erweiterte Optionen > Systemwiederherstellung (Stand vor dem Problem wählen).'
        }

        # ---- Ergebnis
        # Gleiche Menueaufgabe nur einmal empfehlen: hoechste Prioritaet, Gruende zusammengefasst.
        $merged=New-Object 'System.Collections.Generic.List[object]'
        foreach($grp in ($rec | Where-Object {$_.TaskId} | Group-Object TaskId)){
            $best=$grp.Group | Sort-Object Priority | Select-Object -First 1
            $reasons=@($grp.Group | Sort-Object Priority | ForEach-Object Reason | Select-Object -Unique)
            [void]$merged.Add([pscustomobject]@{Priority=$best.Priority;TaskId=$best.TaskId;Title=$best.Title;Reason=($reasons -join "`r`n   ")})
        }
        foreach($r in ($rec | Where-Object {-not $_.TaskId})){[void]$merged.Add($r)}
        $sorted=@($merged | Sort-Object Priority,@{e={if($_.TaskId){0}else{1}}})
        # Für den Bericht: alle Befunde in den Technikerteil, eindeutige Befunde verständlich für den Kunden, Plan mit Schritten.
        foreach($f in $facts){[void]$script:ReportTech.Add($f)}
        foreach($r in $sorted){
            $plain=ConvertTo-CustomerFinding $r;if($plain -and -not $script:ReportPlain.Contains($plain)){[void]$script:ReportPlain.Add($plain)}
            $steps=if($r.TaskId){@(Get-TaskSteps $r.TaskId)}else{@(Get-ManualSteps $r.Title)}
            [void]$script:ReportPlan.Add([pscustomobject]@{TaskId=$r.TaskId;Title=$r.Title;Reason=$r.Reason;Steps=$steps;Plain=(ConvertTo-CustomerRepair $r)})
        }
        $sessionTasks=@(Get-SessionRecords | ForEach-Object TaskId)
        $backupHint=''
        if(($sorted | Where-Object {$_.TaskId -in 'OfflineRepair','RemoveUpdate'}) -and $sessionTasks -notcontains 'Backup' -and -not ($sorted[0].TaskId -eq 'Backup')){$backupHint='Vor Änderungen am System empfohlen: zuerst „Kundendaten sichern“.'}
        Write-Host "`n==================== ERGEBNIS DER ANALYSE ====================" -ForegroundColor Cyan
        Add-ToolkitLog $log '==================== EMPFEHLUNGEN ===================='
        $n=0
        foreach($r in $sorted){$n++;$line="{0}. {1}{2}`r`n   Grund: {3}" -f $n,$r.Title,$(if($r.TaskId){" [Menüpunkt: $($script:TaskTitles[$r.TaskId])]"}else{' [manuell]'}),$r.Reason;Write-Host $line -ForegroundColor $(if($n -eq 1){'Yellow'}else{'White'});Write-LogLine $log $line}
        if($backupHint){Write-Host $backupHint -ForegroundColor Yellow;Add-ToolkitLog $log $backupHint}
        $first=$sorted | Where-Object {$_.TaskId} | Select-Object -First 1
        $top=$sorted[0]
        Add-ReportDetail 'Empfohlener nächster Schritt' $top.Title
        # Für Ergebnisseite und Karte "Empfehlung" (2.28): alle Empfehlungen in Reihenfolge, Zeitpunkt der Analyse
        # (danach erledigte Aufgaben gelten als umgesetzt) – auch ohne Menüaufgabe (nur manuelle Schritte).
        if(-not (Test-Path -LiteralPath $script:SessionDir)){New-Item -ItemType Directory -Path $script:SessionDir -Force | Out-Null}
        $all=@($sorted | ForEach-Object {[pscustomobject]@{TaskId=[string]$_.TaskId;Title=[string]$_.Title;Reason=[string]$_.Reason}})
        $text=$top.Title+"`r`n`r`nGrund: "+$top.Reason
        if($first -and $top -ne $first){$text+="`r`n`r`nDanach im Toolkit: "+$first.Title}
        if($backupHint){$text+="`r`n`r`n"+$backupHint}
        [IO.File]::WriteAllText($recFile,([pscustomobject]@{TaskId=$(if($first){[string]$first.TaskId}else{''});Title=$(if($first){[string]$first.Title}else{[string]$top.Title});Text=$text;BackupFirst=[bool]$backupHint;Created=(Get-Date).ToString('yyyy-MM-dd HH:mm:ss',[Globalization.CultureInfo]::InvariantCulture);All=$all} | ConvertTo-Json -Compress -Depth 4),[Text.UTF8Encoding]::new($false))
        # Auch auf der Datenpartition: nach einem PE-Neustart ist X: leer, die Empfehlung soll trotzdem weiter gelten.
        try{$pdir=Get-PersistentSessionDir -Create;if($pdir){Copy-Item -LiteralPath $recFile -Destination (Join-Path $pdir 'empfehlung.json') -Force}}catch{}
        # Befunde als eigene Datei (zum Weitergeben/Auswerten)
        [IO.File]::WriteAllLines((Join-Path $logDir 'WinRE_Diagnose_Befunde.txt'),[string[]](@("Startproblem-Analyse $root  [WinLiveStick v$($script:ToolkitVersion)]  $(Get-Date -Format 'dd.MM.yyyy HH:mm')",'','BEFUNDE:')+@($facts | ForEach-Object {"- $_"})+@('','EMPFEHLUNGEN:')+@($sorted | ForEach-Object {"- $($_.Title): $($_.Reason)"})),[Text.UTF8Encoding]::new($true))
    }catch{
        Add-ToolkitLog $log ("FEHLER: {0}" -f $_.Exception.Message);throw
    }finally{
        $dataRoot=Find-DataDrive
        $saved=$null;if($dataRoot){$saved=Save-LogsToDataDrive -LogDir $logDir -DataRoot $dataRoot}
        if($saved){Write-Host ("`nProtokolle gespeichert in: {0}" -f $saved) -ForegroundColor Cyan}else{Write-Host ("`nProtokolle liegen nur im RAM-Laufwerk: {0}" -f $logDir) -ForegroundColor Yellow}
    }
}

function Invoke-BootFilesRepair {
    # Startdateien (BCDBoot) auf die System-/EFI-Partition des Kunden-Datentraegers schreiben. Rueckgabe: Status-Text.
    # Genutzt von 'Offline-Windows reparieren' und 'Bootreparatur'.
    param([string]$root,[string]$drive,[string]$logDir,[string]$log)
    $bootStatus='Abgebrochen'
    $esp=$null
    try{
        Write-Host "`nLaufwerke und Partitionen zur Kontrolle:" -ForegroundColor Cyan
        $diskpart=Get-WindowsExe 'diskpart.exe';Invoke-WithOemConsole {"list disk`r`nlist volume`r`nexit" | & $diskpart 2>&1 | ForEach-Object {Write-Host ([string]$_);Write-LogLine $log ([string]$_)}}
        $esp=Mount-EfiPartition -WindowsDrive $drive -LogPath $log
        $peFirmware=Get-PeFirmwareMode
        Write-Host ("Systempartition: Datenträger {0}, Partition {1} -> {2}: | Modus laut Zieldatenträger: {3}" -f $esp.Disk,$esp.Part,$esp.Letter,$esp.Firmware) -ForegroundColor Yellow
        if($peFirmware -and $peFirmware -ne $esp.Firmware){Add-ToolkitLog $log ("WARNUNG: Das PE wurde im Modus {0} gestartet, der Kunden-Datenträger ist aber für {1} partitioniert. Es wird für {1} repariert." -f $peFirmware,$esp.Firmware)}
        if(Confirm-TaskAction -Prompt ("BCDBoot schreibt Startdateien ({0}) auf Datenträger {1}, Partition {2} ({3}:).`r`nFortfahren?" -f $esp.Firmware,$esp.Disk,$esp.Part,$esp.Letter) -Title 'BCDBoot bestätigen' -Icon Warning){
            $bcdRelative='Boot\BCD';if($esp.Firmware -eq 'UEFI'){$bcdRelative='EFI\Microsoft\Boot\BCD'}
            $bcdSource=Join-Path ("{0}:\" -f $esp.Letter) $bcdRelative
            if(Test-Path -LiteralPath $bcdSource -PathType Leaf){
                $bcdBackupDir=Join-Path $logDir 'BCD_Backup'
                New-Item -ItemType Directory -Path $bcdBackupDir -Force | Out-Null
                Copy-Item -LiteralPath $bcdSource -Destination (Join-Path $bcdBackupDir 'BCD') -Force -ErrorAction SilentlyContinue
                Add-ToolkitLog $log "Vorhandenes BCD gesichert (wird mit den Protokollen auf den Stick kopiert): $bcdBackupDir"
            }
            $bcd=Get-WindowsExe 'bcdboot.exe'
            $bootCode=Invoke-NativeLogged $bcd @((Join-Path $root 'Windows'),'/l',(Get-BootLocale -WindowsRoot $root -Firmware $esp.Firmware),'/s',("{0}:" -f $esp.Letter),'/f',$esp.Firmware) ("BCDBoot {0} nach {1}:" -f $esp.Firmware,$esp.Letter) $log
            if($bootCode -eq 0){$bootStatus="Erfolgreich ($($esp.Firmware))"}else{$bootStatus="FEHLER Code $bootCode"}
        }else{$bootStatus='Abgebrochen'}
    }catch{
        Add-ToolkitLog $log "FEHLER Bootreparatur: $($_.Exception.Message)"
        $bootStatus="FEHLER: $($_.Exception.Message)"
    }finally{Dismount-EfiPartition $esp $log}
    return $bootStatus
}

function Invoke-BootRepair {
    # Nur die Startdateien neu erstellen (schnell, ohne WIM/DISM/SFC) - z. B. bei 0xc000000e, defekter BCD, fehlender EFI-Partition.
    $windows=@(Get-WindowsDriveCandidates);if(-not $windows.Count -and (Invoke-BitLockerUnlock)){$windows=@(Get-WindowsDriveCandidates)};if(-not $windows.Count){throw (Add-BitLockerHint 'Kein Offline-Windows gefunden.')}
    Write-Host 'Gefundene Windows-Installationen:' -ForegroundColor Cyan;Format-DriveList $windows
    $drive=Read-DriveLetter 'Welches Windows soll bearbeitet werden?' $windows -Nav 'Windows-Laufwerk';$root=$drive.TrimEnd('\')+'\'
    $logDir=New-WorkLogDir 'Bootreparatur'
    $log=Join-Path $logDir 'WinRE_Bootreparatur.log';Initialize-Log $log "Bootreparatur fuer $root"
    $dataRoot=Find-DataDrive
    try{
        try{$t=Get-OfflineWindowsMetadata -WindowsRoot $root -LogPath $log;$en=switch($t.Edition){'Core'{'Home'}'CoreN'{'Home N'}'Professional'{'Pro'}'ProfessionalN'{'Pro N'}default{[string]$t.Edition}};Add-ReportDetail 'Windows' ("{0} {1} (Build {2}.{3})" -f $t.Family,$en,$t.Build,$t.Revision)}catch{Add-ToolkitLog $log "WARNUNG: Windows-Version nicht ermittelbar: $($_.Exception.Message)"}
        try{$srt=Get-StartupRepairInfo -WindowsRoot $root -LogPath $log;Add-StartupRepairReport $srt}catch{}
        if(-not (Invoke-BeforeChangeProtection -WindowsRoot $root -DataRoot $dataRoot -Reason 'vor_Bootreparatur' -LogPath $log)){return $false}
        $status=[string](@(Invoke-BootFilesRepair -root $root -drive $drive -logDir $logDir -log $log)[-1])
        Add-ToolkitLog $log "BOOTREPARATUR: $status"
        if($status -like 'Erfolgreich*'){Add-ReportDetail 'Startdateien (Bootloader)' 'Neu erstellt';Add-ReportDetail 'Empfehlung' 'PC neu starten und prüfen, ob Windows startet. Startet es weiterhin nicht: "Startproblem analysieren" bzw. "Offline-Windows reparieren".';Write-Host "`nStartdateien neu erstellt. Jetzt den PC neu starten und Windows prüfen." -ForegroundColor Green;return $true}
        if($status -eq 'Abgebrochen'){Add-ReportDetail 'Startdateien (Bootloader)' 'Nicht durchgeführt';return $false}
        throw "Bootreparatur nicht erfolgreich: $status"
    }catch{Add-ToolkitLog $log ("FEHLER: {0}" -f $_.Exception.Message);throw}
    finally{$saved=$null;if($dataRoot){$saved=Save-LogsToDataDrive -LogDir $logDir -DataRoot $dataRoot}else{$saved=Save-LogsToDataDrive -LogDir $logDir -DataRoot $root};if($saved){Write-Host ("`nProtokolle gespeichert in: {0}" -f $saved) -ForegroundColor Cyan}}
}

function Get-DismScanState {
    # Ergebnis von DISM /Cleanup-Image /ScanHealth aus dem Aufgabenprotokoll (Ausgabe nach der letzten "Starte DISM Offline ScanHealth"-Zeile).
    # Rückgabe: Healthy | Repairable | NotRepairable | Unknown. DISM meldet "repairable" meist mit Exitcode 0 – daher Text auswerten.
    param([string]$LogPath,[int]$ExitCode)
    $lines=@();try{$lines=@(Get-SharedLogLines $LogPath)}catch{}
    $start=-1;for($i=$lines.Count-1;$i -ge 0;$i--){if($lines[$i] -match 'Starte DISM Offline ScanHealth'){$start=$i;break}}
    $text=if($start -ge 0){($lines[$start..($lines.Count-1)]) -join "`n"}else{''}
    if($text -match '(?i)No component store corruption detected'){return 'Healthy'}
    if($text -match '(?i)component store cannot be repaired'){return 'NotRepairable'}
    if($text -match '(?i)component store is repairable'){return 'Repairable'}
    return 'Unknown'
}
function Invoke-OfflineRepair {    $windows=@(Get-WindowsDriveCandidates);if(-not $windows.Count -and (Invoke-BitLockerUnlock)){$windows=@(Get-WindowsDriveCandidates)};if(-not $windows.Count){throw (Add-BitLockerHint 'Kein Offline-Windows gefunden.')}
    Write-Host 'Gefundene Windows-Installationen:' -ForegroundColor Cyan;Format-DriveList $windows
    $drive=Read-DriveLetter 'Welches Windows soll bearbeitet werden?' $windows -Nav 'Windows-Laufwerk';$root=$drive.TrimEnd('\')+'\'
    # Waehrend der Arbeit liegen alle Protokolle im RAM (X:): CHKDSK /F sperrt das Kundenlaufwerk, dort ist kein Schreiben moeglich.
    # Am Ende werden sie auf die Datenpartition des Sticks kopiert (WinRE_Logs).
    $logDir=New-WorkLogDir 'OfflineRepair'
    $log=Join-Path $logDir 'WinRE_OfflineRepair.log';Initialize-Log $log "WinRE Offline-Reparatur fuer $root"
    $dismLog=Join-Path $logDir 'WinRE_DISM_OfflineRepair.log'
    $usb=$null;$scratch=$null;$mountDir=$null;$mounted=$false;$tempWim=$null
    try{
        $target=Get-OfflineWindowsMetadata -WindowsRoot $root -LogPath $log
        $editionName=switch($target.Edition){'Core'{'Home'}'CoreN'{'Home N'}'Professional'{'Pro'}'ProfessionalN'{'Pro N'}default{[string]$target.Edition}}
        Add-ReportDetail 'Windows' ("{0} {1} (Build {2}.{3})" -f $target.Family,$editionName,$target.Build,$target.Revision)
        # Das Windows-Abbild wird erst gebraucht, wenn DISM ScanHealth einen beschädigten Komponentenspeicher meldet (s. unten).
        $imageNames=@('install_win10.esd','install_win10.wim','install_win11.wim','install_win11.esd','install.esd','install.wim')
        $wim=$null;$index=0;$script:SelectedWimLanguages=@()
        # Sicherungspunkt und DISM-Arbeitsordner: Datenpartition des Sticks (Rückfall: Laufwerk mit sources-Ordner).
        $usb=Find-DataDrive
        if(-not $usb){$usb=@(Get-ReadyDriveRoots | Where-Object {$driveRoot=$_;@($imageNames | Where-Object {Test-Path -LiteralPath (Join-Path $driveRoot (Join-Path 'sources' $_)) -PathType Leaf}).Count}) | Select-Object -First 1}
        if(-not $usb){throw 'Keine beschreibbare Datenpartition des Sticks gefunden (für Sicherungspunkt und DISM-Arbeitsordner).'}
        $scratch=Join-Path $usb ('WinRE_DismScratch_'+[guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $scratch -ErrorAction Stop | Out-Null
        $test=Join-Path $scratch 'write_test.tmp';[IO.File]::WriteAllText($test,'test');Remove-Item -LiteralPath $test -Force
        Add-ToolkitLog $log ("DISM-Scratch: {0}" -f $scratch)

        # ---- Zerstörte Registry zuerst melden: diese Reparatur kann sie nicht beheben (22.12.2026)
        $hives=$null;try{$hives=Test-OfflineRegistry -WindowsRoot $root -LogPath $log}catch{Add-ToolkitLog $log "WARNUNG: Registry-Prüfung fehlgeschlagen: $($_.Exception.Message)"}
        if($hives -and $hives.Damaged){
            Add-ReportDetail 'Windows-Registry' ('Zerstört – '+($hives.Problems -join '; '))
            Add-ReportDetail 'Empfehlung' 'Die Windows-Registrierung ist stark beschädigt: zuerst alle Daten sichern, danach Windows neu installieren, falls kein älterer Stand zurückgeholt werden kann.'
            if(-not (Confirm-TaskAction -Prompt ("Die Windows-Registry ist zerstört:`r`n`r`n- "+($hives.Problems -join "`r`n- ")+"`r`n`r`nCHKDSK, DISM, SFC und neue Startdateien beheben das nicht. Empfohlen: hier beenden und zuerst die Kundendaten sichern.`r`n`r`nTrotzdem reparieren?") -Title 'Windows-Registry zerstört' -Icon Warning -DefaultNo)){throw 'Reparatur nicht gestartet: Windows-Registry zerstört, zuerst Daten sichern.'}
        }

        # ---- Vor jeder Aenderung: Computerschutz pruefen + Offline-Sicherungspunkt (Registry) auf den Stick
        if(-not (Invoke-BeforeChangeProtection -WindowsRoot $root -DataRoot $usb -Reason 'vor_Reparatur' -LogPath $log)){throw 'Reparatur abgebrochen: kein Sicherungspunkt angelegt (nichts wurde geändert).'}

        # ---- Befund der Windows-Startreparatur und unvollstaendige Update-Vorgaenge (vor allen Reparaturen)
        try{$srt=Get-StartupRepairInfo -WindowsRoot $root -LogPath $log;Add-StartupRepairReport $srt}catch{Add-ToolkitLog $log "WARNUNG: SrtTrail konnte nicht ausgewertet werden: $($_.Exception.Message)"}
        $pendingStatus=Invoke-PendingActionsCheck -WindowsRoot $root -LogPath $log -DismLog $dismLog -Scratch $scratch
        if($pendingStatus -eq 'Zurueckgenommen'){
            Add-ReportDetail 'Unvollständiger Update-Vorgang' 'Gefunden und zurückgenommen'
            Add-ReportDetail 'Empfehlung' 'PC normal starten: Windows schließt das Zurücknehmen beim ersten Start ab (kann einige Minuten dauern, nicht ausschalten). Danach Windows Update erneut ausführen.'
            if(-not (Confirm-TaskAction -Prompt "Der unvollständige Update-Vorgang wurde zurückgenommen.`r`n`r`nEmpfohlen: Reparatur jetzt beenden, PC neu starten und prüfen, ob Windows wieder startet. Weitere Reparaturen danach nur bei Bedarf.`r`n`r`nTrotzdem jetzt mit SMART/CHKDSK/DISM/SFC/Bootdateien weitermachen?" -Title 'Weiter reparieren?' -DefaultNo)){
                Add-ToolkitLog $log 'REPARATURSTATUS: Update-Vorgang zurückgenommen; weitere Schritte auf Wunsch übersprungen (Neustart empfohlen).'
                Write-Host "`nUnvollständiger Update-Vorgang zurückgenommen. Jetzt den PC neu starten und Windows prüfen." -ForegroundColor Green
                return
            }
        }elseif($pendingStatus -eq 'Abgelehnt'){Add-ReportDetail 'Unvollständiger Update-Vorgang' 'Hinweis: gefunden, auf Wunsch nicht zurückgenommen'}
        elseif($pendingStatus -clike 'FEHLER*'){Add-ReportDetail 'Unvollständiger Update-Vorgang' ("FEHLER: Zurücknehmen nicht erfolgreich "+($pendingStatus -replace '^FEHLER\s*',''))}

        # ---- Datentraeger-Zustand (SMART) vor CHKDSK: ein sterbender Datentraeger soll nicht zusaetzlich belastet werden.
        Write-Host "`nPrüfe den Zustand des Datenträgers (SMART) …" -ForegroundColor Cyan
        $diskStatus=Get-DiskHealth -WindowsDrive $drive -LogDir $logDir -LogPath $log
        $diskText=switch($diskStatus){'Gut'{'Gut'}'Vorsicht'{'Vorsicht – der Datenträger meldet Auffälligkeiten'}'Schlecht'{'Schlecht – der Datenträger meldet einen drohenden Ausfall'}default{'Nicht ermittelbar'}}
        if($script:LastDiskModel){$diskText+=" ($($script:LastDiskModel))"}
        Add-ReportDetail 'Festplattenzustand (SMART)' $diskText
        if($diskStatus -eq 'Schlecht'){Add-ReportDetail 'Empfehlung' 'Datenträger umgehend ersetzen und Daten sichern – es droht Datenverlust.'}
        elseif($diskStatus -eq 'Vorsicht'){Add-ReportDetail 'Empfehlung' 'Datenträger beobachten bzw. zeitnah ersetzen und regelmäßig Daten sichern.'}
        if($script:SsdFirmwareIssue -and $script:SsdFirmwareIssue.Level -ne 'info'){Add-ReportDetail 'SSD-Firmware' ($script:SsdFirmwareIssue.Text+' Firmware-Update des Geräteherstellers prüfen bzw. SSD tauschen (vorher Daten sichern).')}
        $chkPrompt='CHKDSK /F verändert das Dateisystem. Nur nach aktueller Sicherung ausführen. Jetzt starten?';$chkDefaultNo=$false
        if($diskStatus -eq 'Schlecht'){
            Write-Host 'ACHTUNG: Der Datenträger meldet einen drohenden Ausfall!' -ForegroundColor Red
            $chkPrompt="ACHTUNG: Der Datenträger meldet einen drohenden Ausfall (SMART).`r`n`r`nZuerst die Kundendaten sichern und den Datenträger tauschen. CHKDSK belastet einen defekten Datenträger zusätzlich und kann beschädigte Daten endgültig verändern.`r`n`r`nTrotzdem CHKDSK /F ausführen?";$chkDefaultNo=$true
        }elseif($diskStatus -eq 'Vorsicht'){
            Write-Host 'Hinweis: Der Datenträger meldet Auffälligkeiten (SMART: Vorsicht).' -ForegroundColor Yellow
            $chkPrompt="Hinweis: Der Datenträger meldet Auffälligkeiten (SMART: Vorsicht). Vorher unbedingt die Kundendaten sichern.`r`n`r`n"+$chkPrompt
        }
        # ---- CHKDSK
        $chkdskStatus='Uebersprungen'
        if(Confirm-TaskAction -Prompt $chkPrompt -Title 'Dateisystemprüfung' -Icon Warning -DefaultNo:$chkDefaultNo){
            $chkdskLog=Join-Path $logDir 'WinRE_CHKDSK.log';$chkdsk=Get-WindowsExe 'chkdsk.exe'
            $code=Invoke-WithOemConsole -Ansi {Invoke-NativeLogged $chkdsk @($drive.TrimEnd('\'),'/F') 'CHKDSK /F' $chkdskLog}
            if($code -eq 0){$chkdskStatus='Keine Fehler gefunden'}
            elseif($code -eq 1){$chkdskStatus='Behoben (Dateisystemfehler gefunden und korrigiert)'}
            elseif($code -eq 2){$chkdskStatus='Abgeschlossen (Bereinigung)'}
            elseif($code -eq -1){$chkdskStatus='FEHLER (nicht ausgeführt)'}
            else{$chkdskStatus="FEHLER Code $code"}
            Add-ToolkitLog $log "CHKDSK /F: $chkdskStatus (Code $code); Detailprotokoll: $chkdskLog"
        }

        # ---- DISM: zuerst ScanHealth (prüft nur, braucht kein Abbild). Intakter Komponentenspeicher -> kein Abbild nötig
        # (SFC holt Ersatzdateien aus WinSxS). Nur bei Schaden das Windows-Abbild anbieten (offline kein Windows Update!).
        # Quelle offline nur als eingebundenes WIM: 'WIM:datei:index' wird offline nicht unterstützt (0x800f082e).
        $dism=Get-WindowsExe 'dism.exe'
        $dismCode=$null;$dismStatus=$null;$dismCorruptCount=0;$imageUsed=$false;$sourceArgs=@();$sourceNote='ohne Windows-Abbild, nur lokaler Komponentenspeicher'
        # Windows 7/Vista (Build < 9200): /Cleanup-Image gibt es dort nicht (DISM Fehler 50/87,) -> DISM entfällt, SFC prüft.
        $buildNo=0;[void][int]::TryParse([string]$target.Build,[ref]$buildNo)
        if($buildNo -gt 0 -and $buildNo -lt 9200){
            $storeState='Legacy';$dismCode=0;$dismStatus=('Entfällt ({0}: DISM-Komponentenreparatur erst ab Windows 8, SFC prüft die Systemdateien)' -f $target.Family)
            Add-ToolkitLog $log ("DISM ScanHealth/RestoreHealth übersprungen: {0} (Build {1}) unterstützt /Cleanup-Image nicht; SFC prüft die Systemdateien." -f $target.Family,$buildNo)
            Add-ReportDetail 'Komponentenspeicher (DISM)' ('Entfällt bei {0} (erst ab Windows 8 möglich)' -f $target.Family)
        }else{
            Write-Host "`nPrüfe den Komponentenspeicher des Kunden-Windows (DISM ScanHealth, ca. 5–20 Minuten) …" -ForegroundColor Cyan
            $scanCode=Invoke-NativeLogged $dism @('/English',("/Image:{0}" -f $root),("/ScratchDir:{0}" -f $scratch),'/Cleanup-Image','/ScanHealth',("/LogPath:{0}" -f $dismLog)) 'DISM Offline ScanHealth' $log
            $storeState=Get-DismScanState -LogPath $log -ExitCode $scanCode
            $stateText=switch($storeState){'Healthy'{'intakt'}'Repairable'{'beschädigt (mit passender Quelle reparierbar)'}'NotRepairable'{'beschädigt (laut DISM nicht reparierbar)'}default{"nicht eindeutig prüfbar (Code $scanCode)"}}
            Add-ToolkitLog $log "Komponentenspeicher (ScanHealth): $stateText"
            Add-ReportDetail 'Komponentenspeicher (DISM ScanHealth)' $(if($storeState -eq 'Healthy'){'Intakt'}else{'Hinweis: '+$stateText})
        }
        if($storeState -eq 'Legacy'){}
        elseif($storeState -eq 'Healthy'){
            $dismCode=0;$dismStatus='OK (Komponentenspeicher intakt, kein Abbild nötig)'
            Add-ToolkitLog $log 'Komponentenspeicher intakt: RestoreHealth und Windows-Abbild entfallen; SFC nutzt den lokalen Komponentenspeicher.'
        }else{
            $imageDrives=@(Get-ReadyDriveRoots | Where-Object {$driveRoot=$_;@($imageNames | Where-Object {Test-Path -LiteralPath (Join-Path $driveRoot (Join-Path 'sources' $_)) -PathType Leaf}).Count -gt 0})
            if($imageDrives.Count){
                $found=@(foreach($d in $imageDrives){foreach($n in $imageNames){$c=Join-Path $d (Join-Path 'sources' $n);if(Test-Path -LiteralPath $c -PathType Leaf){'{0} ({1:N1} GB)' -f $c,((Get-Item -LiteralPath $c).Length/1GB)}}})
                $items=@(
                    @{Title='Mit Windows-Abbild vom Stick reparieren';Sub=('Empfohlen. Gefunden: {0}. Danach Laufwerk und Edition wählen; Einbinden/Trennen dauert am USB je einige Minuten.' -f ($found -join ', '));Short='mit Abbild';Badge='empfohlen';BadgeKind='green'},
                    @{Title='Ohne Abbild fortfahren';Sub='DISM versucht nur den lokalen Komponentenspeicher – vermutlich wird nicht alles repariert; SFC kann betroffene Systemdateien dann evtl. nicht ersetzen.';Short='ohne Abbild';Tone='warn'}
                )
                $choice=Read-TaskChoice -Prompt ("Der Komponentenspeicher des Kunden-Windows ist {0}. Für eine vollständige Reparatur braucht DISM offline ein passendes Windows-Abbild als Quelle (Windows Update steht im Live-System nicht zur Verfügung)." -f $stateText) -Title 'Komponentenspeicher beschädigt' -Items $items -Default 0 -Nav 'Abbild nutzen?'
                if($choice -lt 0){Add-ToolkitLog $log 'Auswahl Windows-Abbild abgebrochen: ohne Abbild fortgesetzt.'}
                $imageUsed=($choice -eq 0)
            }else{
                Add-ToolkitLog $log 'WARNUNG: Kein Windows-Abbild (sources\install*.wim/.esd) auf den Laufwerken gefunden.'
                $question="Der Komponentenspeicher ist $stateText, auf dem Stick liegt aber kein Windows-Abbild (Ordner sources).`r`n`r`nOhne Abbild fortfahren? DISM versucht dann nur den lokalen Speicher – vermutlich wird nicht alles repariert. SFC und Startdateien laufen trotzdem.`r`n`r`nNein = Reparatur hier beenden (z. B. passendes Abbild besorgen)."
                if(-not (Confirm-TaskAction -Prompt $question -Title 'Kein Windows-Abbild')){Add-ToolkitLog $log 'Reparatur beendet: kein Windows-Abbild für den beschädigten Komponentenspeicher.';throw 'Reparatur beendet: kein Windows-Abbild für den beschädigten Komponentenspeicher (CHKDSK ggf. schon ausgeführt).'}
            }
            if($imageUsed){
                # Passendes Abbild und Edition wählen; passt nichts (andere Sprache/Version), ohne Abbild weiter.
                try{
                    $imgRoot=if($imageDrives.Count -eq 1){$imageDrives[0]}else{Read-DriveLetter 'Auf welchem Laufwerk liegen die Windows-Abbilder (Ordner sources)?' $imageDrives -Nav 'Abbild-Laufwerk'}
                    $sources=Join-Path $imgRoot 'sources'
                    $preferredNames=switch($target.Family){'Windows 10'{@('install_win10.esd','install_win10.wim','install.esd','install.wim')}'Windows 11'{@('install_win11.wim','install_win11.esd','install.wim','install.esd')}default{@('install.wim','install.esd')}}
                    $otherNames=switch($target.Family){'Windows 10'{@('install_win11.wim','install_win11.esd')}'Windows 11'{@('install_win10.esd','install_win10.wim')}default{@()}}
                    foreach($name in $preferredNames){$candidate=Join-Path $sources $name;if(Test-Path -LiteralPath $candidate -PathType Leaf){$wim=$candidate;break}}
                    if(-not $wim){foreach($name in $otherNames){$candidate=Join-Path $sources $name;if(Test-Path -LiteralPath $candidate -PathType Leaf){throw ("Auf dem Stick liegt nur {0}, erkannt wurde aber {1}. Passendes Abbild: {2}." -f $name,$target.Family,$preferredNames[0])}}}
                    if(-not $wim){throw "Auf dem ausgewählten Laufwerk fehlt ein passendes Windows-Abbild für $($target.Family) im Ordner sources."}
                    Add-ToolkitLog $log ("Zielsystem {0}; gewählte Windows-Abbilddatei: {1}" -f $target.Family,$wim)
                    $index=[int](Select-MatchingWimIndex -WindowsRoot $root -WimFile $wim -LogPath $log)
                    if($index -lt 1){throw 'Kein gültiger WIM-Index.'}
                }catch{
                    Add-ToolkitLog $log "WARNUNG: Kein passendes Windows-Abbild nutzbar ($($_.Exception.Message)) – ohne Abbild fortgesetzt."
                    Write-Host ("Kein passendes Windows-Abbild nutzbar: {0} – DISM nutzt nur den lokalen Komponentenspeicher." -f $_.Exception.Message) -ForegroundColor Yellow
                    $wim=$null;$index=0;$imageUsed=$false
                }
            }
            if($wim){
                $wimRevision=0;$targetRevision=0
                [void][int]::TryParse([string]$script:SelectedWimRevision,[ref]$wimRevision)
                [void][int]::TryParse([string]$target.Revision,[ref]$targetRevision)
                if($wimRevision -gt 0 -and $targetRevision -gt 0 -and $wimRevision -lt $targetRevision){
                    Add-ToolkitLog $log ("WARNUNG: Das Windows-Abbild ist älter (Revision {0}) als das installierte Windows (Revision {1}). Komponenten, die durch neuere Updates ersetzt wurden, lassen sich daraus nicht reparieren." -f $wimRevision,$targetRevision)
                }
                $mountFile=$wim;$mountIndex=$index;$exportOk=$true
                if([IO.Path]::GetExtension($wim) -ieq '.esd'){
                    # ESD laesst sich nicht einbinden: passenden Index vorübergehend als WIM auf den Stick exportieren.
                    $tempWim=Join-Path $usb ('WinRE_Temp_'+[guid]::NewGuid().ToString('N')+'.wim')
                    Write-Host 'ESD wird vorübergehend in eine WIM umgewandelt (dauert einige Minuten, benötigt ca. 4-6 GB freien Platz auf dem Stick)...' -ForegroundColor Yellow
                    $exportCode=Invoke-NativeLogged $dism @('/English','/Export-Image',("/SourceImageFile:{0}" -f $wim),("/SourceIndex:{0}" -f $index),("/DestinationImageFile:{0}" -f $tempWim),'/Compress:fast',("/ScratchDir:{0}" -f $scratch),("/LogPath:{0}" -f $dismLog)) 'ESD nach WIM exportieren' $log
                    if($exportCode -eq 0 -and (Test-Path -LiteralPath $tempWim -PathType Leaf)){$mountFile=$tempWim;$mountIndex=1}else{$exportOk=$false;Add-ToolkitLog $log 'WARNUNG: ESD-Export fehlgeschlagen (Platz auf dem Stick?); DISM nutzt nur den lokalen Komponentenspeicher.'}
                }
                if($exportOk){
                    # DISM bindet nur auf festen Laufwerken ein (0xC1420134 auf der Stick-Datenpartition) ->
                    # Wechseldatenträger: Einbindeordner auf dem Kunden-Windows-Laufwerk (schreibgeschützt, wird danach entfernt).
                    $mountBase=$usb
                    try{if(([IO.DriveInfo]::new($usb)).DriveType -ne [IO.DriveType]::Fixed){$wd=[IO.DriveInfo]::new($root);if($wd.DriveType -eq [IO.DriveType]::Fixed -and $wd.AvailableFreeSpace -gt 2GB){$mountBase=$wd.RootDirectory.FullName;Add-ToolkitLog $log ("Einbindeordner auf {0} (Stick-Datenpartition ist ein Wechseldatenträger)" -f $mountBase)}}}catch{}
                    $mountDir=Join-Path $mountBase ('WinRE_Mount_'+[guid]::NewGuid().ToString('N'))
                    New-Item -ItemType Directory -Path $mountDir -ErrorAction Stop | Out-Null
                    [void](Invoke-NativeLogged $dism @('/English','/Cleanup-Mountpoints',("/LogPath:{0}" -f $dismLog)) 'Verwaiste WIM-Einbindungen bereinigen' $log)
                    $mountCode=Invoke-NativeLogged $dism @('/English','/Mount-Image',("/ImageFile:{0}" -f $mountFile),("/Index:{0}" -f $mountIndex),("/MountDir:{0}" -f $mountDir),'/ReadOnly',("/ScratchDir:{0}" -f $scratch),("/LogPath:{0}" -f $dismLog)) 'WIM-Abbild schreibgeschützt einbinden' $log
                    if($mountCode -eq 0){$mounted=$true}
                    $mountedWindows=Join-Path $mountDir 'Windows'
                    if($mounted -and (Test-Path -LiteralPath (Join-Path $mountedWindows 'WinSxS') -PathType Container)){
                        $sourceArgs=@(("/Source:{0}" -f $mountedWindows),'/LimitAccess');$sourceNote="Quelle $mountedWindows (Index $index)"
                    }else{Add-ToolkitLog $log 'WARNUNG: Das Windows-Abbild konnte nicht eingebunden werden; DISM nutzt nur den lokalen Komponentenspeicher.'}
                }
            }
            if(-not $sourceArgs.Count){$sourceArgs=@('/LimitAccess');$imageUsed=$false}
            Add-ReportDetail 'Windows-Abbild für DISM' $(if($imageUsed){'Genutzt ('+[IO.Path]::GetFileName($wim)+", Index $index)"}else{'Hinweis: ohne Abbild repariert – vermutlich nicht alles reparierbar'})
            Add-ToolkitLog $log "DISM RestoreHealth ($sourceNote)"
            $dismArgs=@('/English',("/Image:{0}" -f $root),("/ScratchDir:{0}" -f $scratch),'/Cleanup-Image','/RestoreHealth')+$sourceArgs+@(("/LogPath:{0}" -f $dismLog))
            $dismCode=Invoke-NativeLogged $dism $dismArgs 'DISM Offline RestoreHealth' $log
            if($dismCode -eq 0){$dismStatus='OK'}
            elseif($dismCode -eq 3010){$dismStatus='OK (Neustart erforderlich)'}
            elseif($dismCode -eq -1){$dismStatus='FEHLER (nicht ausgeführt)'}
            elseif($dismCode -eq -2146498513){$dismStatus='FEHLER (0x800F082F: ausstehende Update-Vorgänge – zuerst zurücknehmen und neu starten)'}
            elseif(-not $imageUsed){
                # Ohne Quelle bewusst gewählt: erwartbar, kein Fehler der Aufgabe (SFC entscheidet über die Systemdateien).
                $dismStatus=('HINWEIS: Komponentenspeicher ohne Windows-Abbild nicht vollständig reparierbar (0x{0:X8})' -f $dismCode)
                Add-ReportDetail 'Empfehlung' 'Komponentenspeicher nachreparieren: mit einem passenden Windows-Abbild (Offline-Reparatur erneut, "Mit Windows-Abbild") oder im laufenden Windows mit Internet: Eingabeaufforderung als Administrator, „DISM /Online /Cleanup-Image /RestoreHealth“.'
            }
            else{$dismStatus=('FEHLER (0x{0:X8})' -f $dismCode)}
        }
        $openItems=@()
        if($dismCode -ne 0 -and $dismCode -ne 3010 -and $dismCode -ne -1){
            # Auswertung ist nur Zusatzinfo: darf SFC und Bootreparatur nie verhindern.
            try{
                $cs=Get-DismCorruptionSummary $dismLog
                $dismCorruptCount=$cs.Files.Count
                if($cs.Files.Count){
                    Add-ToolkitLog $log ("DISM: {0} Datei(en) im Komponentenspeicher nicht reparierbar (kein Ersatz in der Quelle gefunden){1}." -f $cs.Files.Count,$(if($cs.Fixed){", $($cs.Fixed) repariert"}else{''}))
                    $versionText=(($cs.Versions.GetEnumerator() | Sort-Object Name | ForEach-Object {'{0} x{1}' -f $_.Name,$_.Value}) -join '; ')
                    Add-ToolkitLog $log ("Betroffene Komponentenversionen: {0}" -f $versionText)
                    Add-ToolkitLog $log ("Betroffene Dateien: {0}" -f (($cs.Files | Select-Object -First 30) -join ', '))
                    $openItems+=@($cs.Items)
                    $langCounts=Format-LanguageCounts $cs.Items
                    if($langCounts){Add-ToolkitLog $log ("Betroffene Sprachdateien (DISM): {0}; sprachneutral: {1}" -f $langCounts,@($cs.Items | Where-Object {-not $_.Language}).Count)}
                    if($dismCode -in -2146498529,-2146498283 -and (Test-OnlyLanguageFiles $cs.Items)){$dismStatus=("HINWEIS: nur {0} Sprachdatei(en) nicht reparierbar ({1}), für den Start unwichtig" -f $cs.Files.Count,$langCounts)}
                }
            }catch{Add-ToolkitLog $log "WARNUNG: DISM-Protokoll konnte nicht ausgewertet werden: $($_.Exception.Message)"}
        }

        # ---- SFC
        $sfc=Get-WindowsExe 'sfc.exe';$sfcLog=Join-Path $logDir 'WinRE_SFC.log'
        [Console]::OutputEncoding=[Text.Encoding]::Unicode   # SFC schreibt UTF-16
        try{$sfcCode=Invoke-NativeLogged $sfc @('/scannow',("/offbootdir={0}" -f $root),("/offwindir={0}" -f (Join-Path $root 'Windows')),("/offlogfile={0}" -f $sfcLog)) 'SFC Offline-Scan' $log}finally{[Console]::OutputEncoding=[Text.UTF8Encoding]::new($false)}
        try{$sfcInfo=Get-SfcSummary $sfcLog}
        catch{
            Add-ToolkitLog $log "WARNUNG: SFC-Protokoll konnte nicht ausgewertet werden: $($_.Exception.Message)"
            $sfcInfo=[pscustomobject]@{Repaired=@();Failed=@();Items=@()}
        }
        if($sfcInfo.Repaired.Count){Add-ToolkitLog $log ("SFC hat repariert ({0}): {1}" -f $sfcInfo.Repaired.Count,(($sfcInfo.Repaired | Select-Object -First 20) -join ', '))}
        if($sfcInfo.Failed.Count){Add-ToolkitLog $log ("SFC konnte NICHT reparieren ({0}): {1}" -f $sfcInfo.Failed.Count,(($sfcInfo.Failed | Select-Object -First 20) -join ', '))}
        $openItems+=@($sfcInfo.Items);$sfcLangs=Format-LanguageCounts $sfcInfo.Items
        if($sfcLangs){Add-ToolkitLog $log ("Betroffene Sprachdateien (SFC): {0}; sprachneutral: {1}" -f $sfcLangs,@($sfcInfo.Items | Where-Object {-not $_.Language}).Count)}
        # Sprachen, die dem genutzten Abbild fehlen -> gezielte Empfehlung
        $missingLangs=@($openItems | Where-Object {$_ -and $_.Language -and $script:SelectedWimLanguages -notcontains $_.Language} | ForEach-Object {$_.Language} | Sort-Object -Unique)
        if($missingLangs.Count){
            Add-ReportDetail 'Beschädigte Sprachdateien' ('Hinweis: '+($missingLangs -join ', ')+$(if($imageUsed){' – im genutzten Abbild ('+($script:SelectedWimLanguages -join ', ')+') nicht enthalten'}else{''}))
            Add-ReportDetail 'Empfehlung' ('Einzelne Windows-Sprachdateien ({0}) sind beschädigt. Sie lassen sich im laufenden Windows mit Internetverbindung oder mit einem Windows-Abbild in dieser Sprache ersetzen.' -f ($missingLangs -join ', '))
        }
        if($sfcCode -ne 0){$sfcStatus="FEHLER Code $sfcCode"}
        elseif($sfcInfo.Failed.Count -and (Test-OnlyLanguageFiles $sfcInfo.Items)){$sfcStatus="HINWEIS: nur $($sfcInfo.Failed.Count) Sprachdatei(en) nicht reparierbar ($sfcLangs), für den Start unwichtig"}
        elseif($sfcInfo.Failed.Count){$sfcStatus="FEHLER: $($sfcInfo.Failed.Count) Datei(en) nicht reparierbar"}
        elseif($sfcInfo.Repaired.Count){$sfcStatus="OK ($($sfcInfo.Repaired.Count) Datei(en) repariert)"}
        else{$sfcStatus='OK (keine Verletzungen)'}
        # 0x800F0915 bei sauberem SFC: nur Altbestaende im Komponentenspeicher (WinSxS) ohne Ersatz in der Quelle,
        # die aktiven Systemdateien sind intakt -> Hinweis statt Fehler (die Reparatur gilt dann als erfolgreich).
        if($dismCode -eq -2146498283 -and $sfcStatus -like 'OK*'){
            $countText=if($dismCorruptCount){"$dismCorruptCount Datei(en)"}else{'einige Dateien'}
            $dismStatus="HINWEIS: $countText im Komponentenspeicher offline nicht reparierbar (0x800F0915), Systemdateien laut SFC intakt"
            Add-ToolkitLog $log 'DISM 0x800F0915 bei sauberem SFC: als Hinweis gewertet (betrifft nur den Komponentenspeicher, nicht die aktiven Systemdateien).'
            # Allgemeine Nachreparatur-Empfehlung von oben ersetzen (beide standen im Bericht).
            foreach($old in @($script:ReportDetails.ToArray() | Where-Object {$_.Name -eq 'Empfehlung' -and [string]$_.Value -like 'Komponentenspeicher nachreparieren*'})){[void]$script:ReportDetails.Remove($old)}
            Add-ReportDetail 'Empfehlung' 'Komponentenspeicher am laufenden Windows mit Internetverbindung nachreparieren: Eingabeaufforderung als Administrator, „DISM /Online /Cleanup-Image /RestoreHealth“. Bleibt der Befund, zusätzlich „DISM /Online /Cleanup-Image /StartComponentCleanup“. Der Start und Betrieb von Windows ist davon nicht beeinträchtigt (SFC ohne Befund).'
        }

        # ---- Bootdateien
        $bootStatus='Uebersprungen'
        if(Confirm-TaskAction -Prompt 'Bootdateien nur bei weiterhin bestehendem Startproblem neu erstellen?' -Title 'Startdateien reparieren'){
            $bootStatus=[string](@(Invoke-BootFilesRepair -root $root -drive $drive -logDir $logDir -log $log)[-1])
        }
        $friendly={param($s) $s=[string]$s;if($s -match '^OK$'){'Erfolgreich'}elseif($s -match '^OK \((.+)\)$'){"Erfolgreich ($($Matches[1]))"}elseif($s -in 'Uebersprungen','Abgebrochen'){'Nicht durchgeführt'}elseif($s -cmatch '^FEHLER'){'Nicht erfolgreich – '+($s -replace '^FEHLER:?\s*','')}elseif($s -match '^HINWEIS:?\s*(.+)$'){"Hinweis: $($Matches[1])"}else{$s}}
        Add-ReportDetail 'Dateisystemprüfung (CHKDSK)' $(if($chkdskStatus -eq 'Uebersprungen'){'Nicht durchgeführt'}else{& $friendly $chkdskStatus})
        Add-ReportDetail 'Reparatur Systemkomponenten (DISM)' (& $friendly $dismStatus)
        Add-ReportDetail 'Prüfung Systemdateien (SFC)' (& $friendly $sfcStatus)
        Add-ReportDetail 'Startdateien (Bootloader)' $(if($bootStatus -like 'Erfolgreich*'){'Neu erstellt'}else{& $friendly $bootStatus})
        Add-ToolkitLog $log "REPARATURSTATUS: Datenträger(SMART)=$diskStatus; DISM=$dismStatus; SFC=$sfcStatus; CHKDSK=$chkdskStatus; BCDBoot=$bootStatus"
        Write-Host "`nREPARATURSTATUS`nDatenträger (SMART): $diskStatus`nDISM: $dismStatus`nSFC: $sfcStatus`nCHKDSK: $chkdskStatus`nBCDBoot: $bootStatus" -ForegroundColor Cyan
        if($hives -and $hives.Damaged){throw 'Windows-Registry zerstört: die Reparatur konnte das Startproblem nicht beheben. Daten sichern, danach Neuinstallation.'}
        if($dismStatus -clike 'FEHLER*' -or $sfcStatus -clike 'FEHLER*' -or $chkdskStatus -clike 'FEHLER*' -or $bootStatus -clike 'FEHLER*'){throw 'Mindestens ein Reparaturwerkzeug meldete einen Fehler. Protokolle pruefen.'}
    }catch{
        # Fehler ins Protokoll schreiben, BEVOR es im finally auf den Stick kopiert wird.
        Add-ToolkitLog $log ("FEHLER: {0}" -f $_.Exception.Message);throw
    }finally{
        if($mounted -and $mountDir){
            $unmountCode=Invoke-NativeLogged (Get-WindowsExe 'dism.exe') @('/English','/Unmount-Image',("/MountDir:{0}" -f $mountDir),'/Discard',("/LogPath:{0}" -f $dismLog)) 'WIM-Abbild trennen' $log
            if($unmountCode -eq -1052638953){
                # 0xC1420117: Abbild ist getrennt, nur der Einbindungsordner liess sich (noch geoeffnete Dateien) nicht aufraeumen.
                Add-ToolkitLog $log 'Hinweis: WIM-Abbild getrennt, Einbindungsordner war noch in Benutzung (0xC1420117) - raeume nach.'
                Start-Sleep -Seconds 5
                [void](Invoke-NativeLogged (Get-WindowsExe 'dism.exe') @('/English','/Cleanup-Mountpoints',("/LogPath:{0}" -f $dismLog)) 'Einbindungsordner nachtraeglich bereinigen' $log)
                $mounted=$false
            }elseif($unmountCode -eq 0){$mounted=$false}else{Add-ToolkitLog $log "WARNUNG: WIM-Abbild nicht getrennt (Code $unmountCode); Einbindung bleibt bis zum Neustart bestehen: $mountDir"}
        }
        if($tempWim -and (Test-Path -LiteralPath $tempWim -PathType Leaf)){Remove-Item -LiteralPath $tempWim -Force -ErrorAction SilentlyContinue}
        if($mountDir -and -not $mounted -and (Test-Path -LiteralPath $mountDir -PathType Container)){Remove-Item -LiteralPath $mountDir -Recurse -Force -ErrorAction SilentlyContinue}
        if($scratch -and (Test-Path -LiteralPath $scratch -PathType Container)){Remove-Item -LiteralPath $scratch -Recurse -Force -ErrorAction SilentlyContinue;if(Test-Path -LiteralPath $scratch){Add-ToolkitLog $log "WARNUNG: Scratch-Verzeichnis nicht entfernt: $scratch"}}
        $saved=Save-LogsToDataDrive -LogDir $logDir -DataRoot $usb
        if($saved){Write-Host ("`nProtokolle gespeichert in: {0}" -f $saved) -ForegroundColor Cyan}else{Write-Host ("`nProtokolle liegen nur im RAM-Laufwerk: {0}" -f $logDir) -ForegroundColor Yellow}
    }
    Write-Host 'Pruefe die Protokolle, starte Windows neu und kontrolliere das Ergebnis.' -ForegroundColor Green
}

function Invoke-WorkerTask {
    $start=Get-Date
    try{$visit=Get-CurrentVisit;if($visit){$script:ReportCustomer=$visit.Customer}}catch{}
    try{
        [Console]::OutputEncoding=[Text.UTF8Encoding]::new($false)
        [Console]::InputEncoding=[Text.UTF8Encoding]::new($false)
        $result=$null
        switch($TaskId){
            'Diagnose' {Invoke-StartupDiagnosis}
            'BootRepair' {$result=Invoke-BootRepair}
            'RestorePoint' {$result=Invoke-RestorePointRestore}
            'SystemRestore' {$result=Invoke-SystemRestore}
            'DisableDriver' {$result=Invoke-DriverDisable}
            'Backup' {Invoke-CustomerBackup}
            'RemoveUpdate' {$result=Invoke-RemoveLatestCumulativeUpdate}
            'OfflineRepair' {Invoke-OfflineRepair}
            default {throw "Unbekannte Aufgabe: $TaskId"}
        }
        if($TaskId -in 'RemoveUpdate','BootRepair','RestorePoint','SystemRestore','DisableDriver' -and $result -eq $false){
            Write-Host "`nVom Benutzer abgebrochen; nichts wurde geaendert." -ForegroundColor Yellow
            Save-SessionRecord -TaskId $TaskId -Status 'Abgebrochen' -Message 'Vom Benutzer abgebrochen; nichts wurde geändert.' -Start $start
            return 2
        }
        Save-SessionRecord -TaskId $TaskId -Status 'Erfolgreich' -Message '' -Start $start
        Write-Host "`nAufgabe beendet." -ForegroundColor Green
        return 0
    }catch{
        # Abbruch bei einer Auswahl-Abfrage am Anfang der Aufgabe (vor jeder Änderung) = "Abgebrochen", kein Fehler
        # (Laufwerksauswahl abgebrochen stand als "Offline-Windows reparieren – Nicht erfolgreich" im Bericht).
        $abortMessage=[string]$_.Exception.Message
        if($abortMessage -match '^(Laufwerksauswahl abgebrochen|WIM-Indexauswahl abgebrochen|WIM-Index nicht bestaetigt|Reparatur ohne passendes Abbild nicht gewünscht|Reparatur nicht gestartet)'){
            Write-Host ("`nVom Benutzer abgebrochen ({0}); nichts wurde geaendert." -f $abortMessage.TrimEnd('.')) -ForegroundColor Yellow
            Save-SessionRecord -TaskId $TaskId -Status 'Abgebrochen' -Message ("Vom Benutzer abgebrochen ({0}); nichts wurde geändert." -f $abortMessage.TrimEnd('.')) -Start $start
            return 2
        }
        Save-SessionRecord -TaskId $TaskId -Status 'Fehler' -Message $_.Exception.Message -Start $start
        Write-Host ("`n[FEHLER] "+$_.Exception.Message+"`n"+$_.InvocationInfo.PositionMessage+"`n"+$_.ScriptStackTrace) -ForegroundColor Red;return 1
    }
}

# =====================================================================================
# Oberfläche im Stil des System-Service-Kits (ab 2.28)
# Hauptmenü: Hintergrundbild (Theme WinLiveStick.png, Quelle GUI-Quelle\stick-hintergrund.html) + selbst gezeichnete
# Menüpunkte/Knöpfe. Jede Aufgabe läuft in EINEM Aufgabenfenster: links der Ablauf, rechts Vorbereitung, Rückfragen
# der laufenden Aufgabe (Auswahlzeilen, Ja/Nein, Texteingabe – per frage.json/antwort.json vom Worker), Live-Protokoll
# und Ergebnis mit Folge-Knöpfen. Keine MessageBox-Ketten mehr.
# =====================================================================================
$script:Tw=$null
$script:TwFonts=@{}
$script:TwButtons=@{}
$script:TwCol=@{Text='#12324F';Muted='#5B7089';Blue='#1F74DA';Green='#1A8F4C';Red='#C8372D';Orange='#B86A00';Line='#D6E1EE';Soft='#F4F8FC';Hover='#EAF3FE';Sel='#E1EEFF'}
$script:MenuItemState=@{}
$script:PillButtonState=@{}
$script:FontMap=$null

# Menüaufgaben: Kind = Farbpunkt (blau = liest nur, orange = ändert das Kunden-Windows).
$script:StickTasks=@(
    [pscustomobject]@{TaskId='Diagnose';Label='Startproblem analysieren';Short='Analyse';Kind='blue';Description='Wertet Protokolle und Zustand des Kunden-Windows aus und nennt die passende nächste Aufgabe. Ändert nichts.'},
    [pscustomobject]@{TaskId='Backup';Label='Kundendaten sichern';Short='Daten sichern';Kind='blue';Description='Sichert die Benutzerprofile des Kunden-Windows auf ein anderes Laufwerk (externe Platte oder Stick).'},
    [pscustomobject]@{TaskId='RemoveUpdate';Label='Kumulatives Update entfernen';Short='Update entfernen';Kind='orange';Description='Entfernt ein installiertes kumulatives Windows-Update offline. Vorher wird ein Sicherungspunkt (Registry) angelegt.'},
    [pscustomobject]@{TaskId='BootRepair';Label='Bootreparatur (Startdateien)';Short='Bootreparatur';Kind='orange';Description='Erstellt die Startdateien (BCD) neu – schnell, ca. 1 Minute. Vorher Sicherungspunkt.'},
    [pscustomobject]@{TaskId='OfflineRepair';Label='Offline-Windows reparieren';Short='Offline-Reparatur';Kind='orange';Description='SMART, CHKDSK, DISM mit dem Windows-Abbild vom Stick, SFC und Startdateien (30+ Minuten). Vorher Sicherungspunkt.'},
    [pscustomobject]@{TaskId='DisableDriver';Label='Problemtreiber deaktivieren';Short='Treiber deaktivieren';Kind='orange';Description='Benennt einen Treiber, der den Start verhindert (z. B. PxHlpa64.sys), offline um – oder macht das wieder rückgängig.'},
    [pscustomobject]@{TaskId='RestorePoint';Label='Sicherungspunkt zurückspielen';Short='Sicherungspunkt';Kind='orange';Description='Setzt die Registry des Kunden-Windows auf einen vom Toolkit oder Service-Kit angelegten Sicherungspunkt zurück.'},
    [pscustomobject]@{TaskId='SystemRestore';Label='Systemwiederherstellung (Windows)';Short='Systemwiederherst.';Kind='orange';Description='Startet die Windows-Systemwiederherstellung (rstrui) für das Kunden-Windows: zurück auf einen Wiederherstellungspunkt.'}
)

function Get-StickTask {
    param([string]$TaskId)
    return ($script:StickTasks | Where-Object {$_.TaskId -eq $TaskId} | Select-Object -First 1)
}

function Get-StickTaskIntro {
    # Inhalt der Seite "Vorbereitung" (ersetzt die frühere Startfrage).
    param([string]$TaskId)
    $rows=switch($TaskId){
        'Diagnose'{@(
            @{Title='Nur lesend';Sub='Die Analyse ändert nichts am Kunden-Windows und kann jederzeit wiederholt werden.'},
            @{Title='Was ausgewertet wird';Sub='SMART und freier Speicher, Startreparatur-Protokoll (SrtTrail), offene Update-Vorgänge, CBS.log und installierte Updates, Bluescreens, Ereignisprotokoll, Startprotokoll, Treiber, Computerschutz, PC-Uhr.'},
            @{Title='Danach';Sub='Die empfohlene Aufgabe lässt sich auf der Ergebnisseite und im Hauptmenü (Karte "Empfehlung") direkt starten.'}
        )}
        'Backup'{@(
            @{Title='Rückfragen im Fenster';Sub='Windows-Laufwerk, Ziellaufwerk und Name des Sicherungsordners werden gleich hier abgefragt.'},
            @{Title='Was gesichert wird';Sub='Persönliche Ordner aller Benutzerprofile (auch verschobene), eigene Ordner und Dateien im Benutzerverzeichnis, lokal vorhandene Cloud-Dateien, Outlook-PST und eine Liste der installierten Programme.'},
            @{Title='Ziel';Sub='Ein anderes Laufwerk: Ordner Datensicherung\<Kunde>_<Datum> (nie auf dem Kunden-Windows selbst).'}
        )}
        'RemoveUpdate'{@(
            @{Title='Vorher';Sub='Offline-Sicherungspunkt der Registry auf dem Stick; offene Update-Vorgänge werden geprüft.'},
            @{Title='Auswahl';Sub='Liste der installierten kumulativen Updates (das zuletzt installierte ist vorgeschlagen); entfernt wird erst nach Eingabe von ENTFERNEN.'},
            @{Title='Danach';Sub='PC neu starten und Windows prüfen, BEVOR eine weitere Reparatur läuft.';Tone='warn'}
        )}
        'BootRepair'{@(
            @{Title='Was passiert';Sub='Die Systempartition (EFI bzw. aktive Partition) wird gesucht, die vorhandene BCD gesichert und die Startdateien per BCDBoot neu erstellt (ca. 1 Minute).'},
            @{Title='Vorher';Sub='Offline-Sicherungspunkt der Registry auf dem Stick.'}
        )}
        'OfflineRepair'{@(
            @{Title='Ablauf';Sub='SMART-Prüfung, CHKDSK, Prüfung des Komponentenspeichers (DISM ScanHealth, ohne Abbild). Nur wenn er beschädigt ist: Rückfrage, ob mit dem Windows-Abbild vom Stick repariert wird. Danach SFC und auf Wunsch die Startdateien.'},
            @{Title='Dauer';Sub='30 bis 90 Minuten; DISM am USB-Stick deutlich länger. Rückfragen erscheinen in diesem Fenster.'},
            @{Title='Vorher';Sub='Offline-Sicherungspunkt der Registry auf dem Stick.'}
        )}
        'RestorePoint'{@(
            @{Title='Was passiert';Sub='Die Registry des Kunden-Windows wird auf einen Sicherungspunkt zurückgesetzt (WinLiveStick oder System-Service-Kit). Dateiänderungen durch DISM/SFC bleiben.'},
            @{Title='Sicherheit';Sub='Vorher wird der jetzige Stand gesichert; zurückgespielt wird erst nach Eingabe von ZURUECKSPIELEN.'}
        )}
        'DisableDriver'{@(
            @{Title='Was passiert';Sub='Bekannte Problemtreiber (z. B. PxHlpa64.sys unter 3.1.17) werden angeboten; ein anderer Treiber lässt sich per Dateiname wählen. Der Treiber wird nur umbenannt (Endung .WinLiveStick-aus) – Windows lädt ihn dann nicht mehr.'},
            @{Title='Rückgängig';Sub='Dieselbe Aufgabe zeigt deaktivierte Treiber an und benennt sie auf Wunsch zurück.'},
            @{Title='Schutz';Sub='Windows-eigene Treiber (Hersteller Microsoft) werden nicht deaktiviert – ohne sie startet Windows nicht.';Tone='warn'}
        )}
        'SystemRestore'{@(
            @{Title='Was passiert';Sub='Die Windows-Systemwiederherstellung setzt Systemdateien, Treiber und Registry auf einen Wiederherstellungspunkt zurück; persönliche Dateien bleiben.'},
            @{Title='Achtung';Sub='Offline ausgeführt lässt sie sich nicht rückgängig machen. Vorher wird ein Offline-Sicherungspunkt (Registry) angelegt.';Tone='warn'}
        )}
        default{@()}
    }
    $rows=@($rows)
    # Änderungen ohne vorherige Datensicherung: Hinweis (die Sicherung lässt sich hier nicht erzwingen, nur empfehlen).
    if($TaskId -in 'RemoveUpdate','OfflineRepair','RestorePoint','SystemRestore'){
        $backupDone=@(Get-SessionRecords | Where-Object {$_.TaskId -eq 'Backup' -and $_.Status -eq 'Erfolgreich'}).Count -gt 0
        if(-not $backupDone){$rows+=@{Title='Noch keine Datensicherung in dieser Sitzung';Sub='Vor Änderungen am System wird "Kundendaten sichern" empfohlen.';Tone='warn'}}
    }
    $errorText=$null
    if($TaskId -eq 'OfflineRepair' -and $script:updateRemovalCompleted){$errorText='Nach einer Update-Entfernung zuerst den PC neu starten und Windows prüfen. Danach den Stick neu starten, um die Offline-Reparatur zu wählen.'}
    return @{Rows=$rows;Error=$errorText}
}

# ---- Grundlagen: Skalierung, Schriften, Zeichnen ---------------------------------------
function Enable-DpiAwareness {
    if(-not ('WinLiveDpi' -as [type])){Add-Type -TypeDefinition 'using System; using System.Runtime.InteropServices; public static class WinLiveDpi { [DllImport("user32.dll")] public static extern bool SetProcessDPIAware(); }'}
    try{[void][WinLiveDpi]::SetProcessDPIAware()}catch{}
}
function Get-DisplayScale {
    $graphics=[Drawing.Graphics]::FromHwnd([IntPtr]::Zero)
    try{return [double]($graphics.DpiX/96.0)}finally{$graphics.Dispose()}
}
function Get-FitScale {
    # Größter Faktor, bei dem ein Fenster der Entwurfsgröße samt Rahmen in den Arbeitsbereich passt.
    param([int]$DesignWidth,[int]$DesignHeight,[double]$MaxScale,[double]$Fill=0.94)
    $area=[Windows.Forms.Screen]::FromPoint([Windows.Forms.Cursor]::Position).WorkingArea
    $border=[Windows.Forms.SystemInformation]::FrameBorderSize
    $scale=[Math]::Min(($area.Width*$Fill-($border.Width*2+4))/$DesignWidth,($area.Height*$Fill-([Windows.Forms.SystemInformation]::CaptionHeight+$border.Height*2+4))/$DesignHeight)
    if($MaxScale -gt 0){$scale=[Math]::Min($scale,$MaxScale)}
    return [Math]::Max(0.5,$scale)
}
function Resolve-FontName {
    # Im PE fehlen evtl. "Segoe UI Semibold"/"Segoe UI Light" -> Ersatz (sonst wählt GDI+ stillschweigend MS Sans Serif).
    param([string]$Name,[ref]$Style)
    if(-not $script:FontMap){
        $families=@();try{$families=@([Drawing.Text.InstalledFontCollection]::new().Families | ForEach-Object Name)}catch{}
        $script:FontMap=@{}
        foreach($n in 'Segoe UI','Segoe UI Semibold','Segoe UI Light','Consolas'){$script:FontMap[$n]=($families -contains $n)}
    }
    if($script:FontMap[$Name]){return $Name}
    switch($Name){
        'Segoe UI Semibold'{if($Style){$Style.Value='Bold'};if($script:FontMap['Segoe UI']){return 'Segoe UI'};return 'Arial'}
        'Segoe UI Light'{if($script:FontMap['Segoe UI']){return 'Segoe UI'};return 'Arial'}
        'Consolas'{return 'Courier New'}
        default{return 'Arial'}
    }
}
function New-UiFont {
    param([string]$Name='Segoe UI',[double]$Size=10,[string]$Style='Regular')
    $s=$Style;$resolved=Resolve-FontName $Name ([ref]$s)
    return [Drawing.Font]::new($resolved,[float]$Size,[Drawing.FontStyle]$s)
}
function Set-FormScale {
    # Skaliert Positionen, Größen und Schriften eines Fensters samt aller Steuerelemente um denselben Faktor.
    param([Parameter(Mandatory=$true)][Windows.Forms.Form]$Form,[double]$Factor=1.0)
    if($Factor -le 0){$Factor=1.0}
    # Entwurfsgröße merken: Form.Scale kappt die Fenstergröße auf die Bildschirmbreite (MaxWindowTrackSize),
    # wenn der Entwurf breiter als der Bildschirm ist (z. B. PE mit 1024x768) -> Fenster danach zu schmal.
    $designClient=$Form.ClientSize
    $Form.AutoScaleMode=[Windows.Forms.AutoScaleMode]::None
    $Form.MinimumSize=[Drawing.Size]::Empty
    $controls=New-Object 'System.Collections.Generic.List[System.Windows.Forms.Control]'
    $pending=New-Object 'System.Collections.Generic.Queue[System.Windows.Forms.Control]'
    $pending.Enqueue($Form)
    while($pending.Count){$control=$pending.Dequeue();[void]$controls.Add($control);foreach($child in $control.Controls){$pending.Enqueue($child)}}
    $fonts=@($controls | ForEach-Object {$_.Font})
    for($index=0;$index -lt $controls.Count;$index++){
        $font=$fonts[$index]
        $controls[$index].Font=[Drawing.Font]::new($font.FontFamily,[float]([Math]::Max(6.0,$font.SizeInPoints*96.0/72.0*$Factor)),$font.Style,[Drawing.GraphicsUnit]::Pixel)
    }
    $Form.Scale([Drawing.SizeF]::new([float]$Factor,[float]$Factor))
    $Form.ClientSize=[Drawing.Size]::new([int][Math]::Round($designClient.Width*$Factor),[int][Math]::Round($designClient.Height*$Factor))
}
function New-RoundedPath {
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
    # Gewölbte Glas- bzw. Glanzleiste (Menü-Hervorhebung, Knöpfe).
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
        $hex=switch($Style){'green'{@('#7EF0A8','#2FC46E','#1FA85A','#27B965')}'orange'{@('#FFD27A','#F2A43A','#E08A16','#EC9A2A')}'grey'{@('#E9F1FB','#BCCBDD','#A9BAD0','#B8C7DA')}default{@('#6CC4FF','#2F8FF0','#1F74DA','#2A86EE')}}
        $colors=[Drawing.Color[]]@($hex | ForEach-Object {
            $c=[Drawing.ColorTranslator]::FromHtml($_)
            if($Hover){[Drawing.Color]::FromArgb(255,[int]($c.R+(255-$c.R)*0.18),[int]($c.G+(255-$c.G)*0.18),[int]($c.B+(255-$c.B)*0.18))}else{$c}
        })
        $brush=[Drawing.Drawing2D.LinearGradientBrush]::new($brushRect,$colors[0],$colors[3],[float]90)
        $blend=[Drawing.Drawing2D.ColorBlend]::new(4);$blend.Colors=$colors;$blend.Positions=[single[]]@(0,0.48,0.52,1);$brush.InterpolationColors=$blend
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
    param([Drawing.Graphics]$Graphics,[string]$Text,[Drawing.Font]$Font,[Drawing.RectangleF]$Rect,[Drawing.Color]$Color,[string]$Align='Near',[int]$ShadowAlpha=110,[switch]$Wrap)
    $format=[Drawing.StringFormat]::new();$format.LineAlignment=[Drawing.StringAlignment]::Center;$format.Alignment=[Drawing.StringAlignment]$Align
    if($Wrap){$format.LineAlignment=[Drawing.StringAlignment]::Near;$format.Trimming=[Drawing.StringTrimming]::EllipsisWord;$format.FormatFlags=[Drawing.StringFormatFlags]::LineLimit}
    else{$format.Trimming=[Drawing.StringTrimming]::EllipsisCharacter;$format.FormatFlags=[Drawing.StringFormatFlags]::NoWrap}
    $Graphics.TextRenderingHint=[Drawing.Text.TextRenderingHint]::AntiAlias
    $shadow=[Drawing.SolidBrush]::new([Drawing.Color]::FromArgb($ShadowAlpha,0,20,60));$brush=[Drawing.SolidBrush]::new($Color)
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
    # Menüpunkt: Leuchtpunkt (blau = liest nur, orange = ändert das Kunden-Windows), Text, Pfeil bzw. Haken (in dieser Sitzung erledigt).
    param([Windows.Forms.Control]$Control,[Drawing.Graphics]$Graphics)
    $task=$Control.Tag;$state=$script:MenuItemState[$task.TaskId]
    $w=$Control.ClientSize.Width;$h=$Control.ClientSize.Height
    $Graphics.SmoothingMode=[Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $hover=$state.Hover -and $Control.Enabled
    if($hover){Invoke-PillPaint -Graphics $Graphics -Width $w -Height $h -Style 'blue' -Hover $false}
    $dotColor,$glowColor=switch($task.Kind){'green'{'#22C46A','#3DF08F'}'orange'{'#F0A020','#FFC040'}default{'#25A8E8','#4FD2FF'}}
    $dot=[float]($h*0.33);$dx=[float]($h*0.36);$dy=[float](($h-$dot)/2)
    $glow=[Drawing.SolidBrush]::new([Drawing.Color]::FromArgb(85,[Drawing.ColorTranslator]::FromHtml($glowColor)))
    $ball=[Drawing.Drawing2D.LinearGradientBrush]::new([Drawing.RectangleF]::new($dx,$dy,$dot,$dot),[Drawing.Color]::White,[Drawing.ColorTranslator]::FromHtml($dotColor),[float]55)
    try{
        $Graphics.FillEllipse($glow,[float]($dx-$dot*0.3),[float]($dy-$dot*0.3),[float]($dot*1.6),[float]($dot*1.6))
        $Graphics.FillEllipse($ball,$dx,$dy,$dot,$dot)
    }finally{$glow.Dispose();$ball.Dispose()}
    $textX=[float]($dx+$dot+$h*0.42)
    $textColor=if($Control.Enabled){[Drawing.Color]::White}else{[Drawing.Color]::FromArgb(150,255,255,255)}
    Write-ShadowText -Graphics $Graphics -Text $task.Label -Font $Control.Font -Rect ([Drawing.RectangleF]::new($textX,0,[float]($w-$textX-$h*1.1),[float]$h)) -Color $textColor
    if($state.Done -and -not $hover){
        Write-ShadowText -Graphics $Graphics -Text ([string][char]0x2713) -Font $Control.Font -Rect ([Drawing.RectangleF]::new([float]($w-$h*1.0),0,[float]($h*0.7),[float]$h)) -Color ([Drawing.ColorTranslator]::FromHtml('#7DFFB0')) -Align 'Center' -ShadowAlpha 60
    }else{
        $arrowAlpha=if($hover){235}else{115}
        Write-ShadowText -Graphics $Graphics -Text ([string][char]0x203A) -Font $Control.Font -Rect ([Drawing.RectangleF]::new([float]($w-$h*0.95),0,[float]($h*0.6),[float]$h)) -Color ([Drawing.Color]::FromArgb($arrowAlpha,255,255,255)) -Align 'Center' -ShadowAlpha 0
    }
}
function Invoke-PillButtonPaint {
    # Runde Knöpfe (Glas, Grün, Grau, Blau) mit kleinem Symbol.
    param([Windows.Forms.Control]$Control,[Drawing.Graphics]$Graphics)
    $state=$script:PillButtonState[$Control.Name]
    $w=$Control.ClientSize.Width;$h=$Control.ClientSize.Height
    Invoke-PillPaint -Graphics $Graphics -Width $w -Height $h -Style $state.Style -Hover ($state.Hover -and $Control.Enabled)
    $font=$Control.Font
    $Graphics.TextRenderingHint=[Drawing.Text.TextRenderingHint]::AntiAlias;$textSize=$Graphics.MeasureString($state.Text,$font,[Drawing.PointF]::Empty,[Drawing.StringFormat]::GenericTypographic)
    $icon=[float]($h*0.46);$gap=[float]($h*0.22)
    $total=[float]($textSize.Width+$(if($state.Icon){$icon+$gap}else{0}))
    $x=[float][Math]::Max($h*0.4,($w-$total)/2)
    if($state.Icon){
        $iy=[float](($h-$icon)/2)
        $pen=[Drawing.Pen]::new([Drawing.Color]::White,[float][Math]::Max(1.5,$h*0.05));$pen.StartCap='Round';$pen.EndCap='Round';$pen.LineJoin='Round'
        $white=[Drawing.SolidBrush]::new([Drawing.Color]::White)
        try{
            $px={param([double]$a)[float]($x+$icon*$a)};$py={param([double]$a)[float]($iy+$icon*$a)}
            switch($state.Icon){
                'play'{
                    $Graphics.DrawEllipse($pen,(& $px 0.02),(& $py 0.02),[float]($icon*0.96),[float]($icon*0.96))
                    $Graphics.FillPolygon($white,[Drawing.PointF[]]@([Drawing.PointF]::new((& $px 0.4),(& $py 0.28)),[Drawing.PointF]::new((& $px 0.75),(& $py 0.5)),[Drawing.PointF]::new((& $px 0.4),(& $py 0.72))))
                }
                'report'{
                    $Graphics.FillRectangle($white,(& $px 0.12),(& $py 0),[float]($icon*0.76),[float]$icon)
                    $pen.Color=[Drawing.ColorTranslator]::FromHtml('#1FA85A');$pen.Width=[float][Math]::Max(1.2,$h*0.035)
                    foreach($line in 0.32,0.54,0.76){$Graphics.DrawLine($pen,(& $px 0.28),(& $py $line),(& $px 0.72),(& $py $line))}
                }
            }
        }finally{$pen.Dispose();$white.Dispose()}
        $x+=$icon+$gap
    }
    $color=if($state.Style -eq 'grey'){[Drawing.ColorTranslator]::FromHtml('#12324F')}else{[Drawing.Color]::White}
    $shadow=if($state.Style -eq 'grey'){0}else{110}
    Write-ShadowText -Graphics $Graphics -Text $state.Text -Font $font -Rect ([Drawing.RectangleF]::new($x,0,[float]($w-$x),[float]$h)) -Color $color -ShadowAlpha $shadow
}
function New-PillButton {
    param([Windows.Forms.Control]$Parent,[string]$Name,[string]$Text,[string]$Style,[string]$Icon,[int]$X,[int]$Y,[int]$Width,[int]$Height=44)
    $button=[Windows.Forms.Label]::new();$button.Name=$Name;$button.Text='';$button.Location=[Drawing.Point]::new($X,$Y);$button.Size=[Drawing.Size]::new($Width,$Height)
    $button.BackColor=[Drawing.Color]::Transparent;$button.Cursor=[Windows.Forms.Cursors]::Hand;$button.Font=New-UiFont 'Segoe UI Semibold' 11
    $script:PillButtonState[$Name]=@{Style=$Style;Icon=$Icon;Text=$Text;Hover=$false}
    Set-ControlDoubleBuffered $button
    $button.Add_Paint({param($sender,$e) Invoke-PillButtonPaint -Control $sender -Graphics $e.Graphics})
    $button.Add_MouseEnter({$script:PillButtonState[$this.Name].Hover=$true;$this.Invalidate()})
    $button.Add_MouseLeave({$script:PillButtonState[$this.Name].Hover=$false;$this.Invalidate()})
    $Parent.Controls.Add($button)
    return $button
}

# ---- Aufgabenfenster: Bausteine (gleich wie im System-Service-Kit) -----------------------
function Get-TwColor {
    param([string]$Name,[int]$Alpha=255)
    $hex=if($script:TwCol.ContainsKey($Name)){$script:TwCol[$Name]}else{$Name}
    $c=[Drawing.ColorTranslator]::FromHtml($hex);if($Alpha -lt 255){[Drawing.Color]::FromArgb($Alpha,$c)}else{$c}
}
function Get-TwPx {param([double]$Value) [int][Math]::Round($Value*$script:Tw.Scale)}
function Get-TwPf {param([double]$Value) [float]($Value*$script:Tw.Scale)}
function Get-TwFont {
    param([double]$Size=10,[string]$Style='Regular',[string]$Name='Segoe UI')
    $key='{0}|{1}|{2}|{3}' -f $Name,$Size,$Style,$script:Tw.Scale
    if(-not $script:TwFonts.ContainsKey($key)){$s=$Style;$resolved=Resolve-FontName $Name ([ref]$s);$script:TwFonts[$key]=[Drawing.Font]::new($resolved,[float]($Size*96/72*$script:Tw.Scale),[Drawing.FontStyle]$s,[Drawing.GraphicsUnit]::Pixel)}
    return $script:TwFonts[$key]
}
function Write-TwText {
    param([Drawing.Graphics]$Graphics,[string]$Text,[Drawing.Font]$Font,[Drawing.Color]$Color,[float]$X,[float]$Y,[float]$Width,[float]$Height,[string]$Align='Near',[string]$VAlign='Center',[switch]$Wrap)
    $format=[Drawing.StringFormat]::new();$format.Alignment=[Drawing.StringAlignment]$Align;$format.LineAlignment=[Drawing.StringAlignment]$VAlign
    $format.Trimming=[Drawing.StringTrimming]::EllipsisWord;$format.FormatFlags=if($Wrap){[Drawing.StringFormatFlags]::LineLimit}else{[Drawing.StringFormatFlags]::NoWrap}
    if(-not $Wrap){$format.Trimming=[Drawing.StringTrimming]::EllipsisCharacter}
    $Graphics.TextRenderingHint=[Drawing.Text.TextRenderingHint]::AntiAlias
    $brush=[Drawing.SolidBrush]::new($Color)
    try{$Graphics.DrawString($Text,$Font,$brush,[Drawing.RectangleF]::new($X,$Y,$Width,$Height),$format)}finally{$brush.Dispose();$format.Dispose()}
}
function Measure-TwText {
    param([string]$Text,[Drawing.Font]$Font,[int]$Width)
    if(-not $Text){return 0}
    if(-not $script:TwMeasure){$script:TwMeasureBitmap=[Drawing.Bitmap]::new(4,4);$script:TwMeasure=[Drawing.Graphics]::FromImage($script:TwMeasureBitmap)}
    $script:TwMeasure.TextRenderingHint=[Drawing.Text.TextRenderingHint]::AntiAlias
    return [int][Math]::Ceiling($script:TwMeasure.MeasureString($Text,$Font,[Math]::Max(20,$Width)).Height)
}
function New-TwLabel {
    param([Windows.Forms.Control]$Parent,[double]$X,[double]$Y,[double]$Width,[double]$Height,[double]$Size=10,[string]$Style='Regular',[string]$Color='Text',[string]$Font='Segoe UI')
    $label=[Windows.Forms.Label]::new();$label.UseMnemonic=$false;$label.AutoSize=$false
    $label.Location=[Drawing.Point]::new((Get-TwPx $X),(Get-TwPx $Y));$label.Size=[Drawing.Size]::new((Get-TwPx $Width),(Get-TwPx $Height))
    $label.Font=Get-TwFont $Size $Style $Font;$label.ForeColor=Get-TwColor $Color;$label.BackColor=[Drawing.Color]::White
    $Parent.Controls.Add($label);return $label
}
function New-TwButton {
    param([Windows.Forms.Control]$Parent,[string]$Name,[string]$Text,[string]$Style,[double]$X,[double]$Y,[double]$Width,[double]$Height=42,[double]$FontSize=10.5)
    $button=[Windows.Forms.Label]::new();$button.Name=$Name;$button.Text='';$button.Location=[Drawing.Point]::new((Get-TwPx $X),(Get-TwPx $Y));$button.Size=[Drawing.Size]::new((Get-TwPx $Width),(Get-TwPx $Height))
    $button.BackColor=[Drawing.Color]::White;$button.Cursor=[Windows.Forms.Cursors]::Hand;$button.Font=Get-TwFont $FontSize 'Regular' 'Segoe UI Semibold'
    $script:TwButtons[$Name]=@{Text=$Text;Style=$Style;Hover=$false}
    Set-ControlDoubleBuffered $button
    $button.Add_Paint({
        param($sender,$e)
        $state=$script:TwButtons[$sender.Name];$on=$sender.Enabled
        Invoke-PillPaint -Graphics $e.Graphics -Width $sender.ClientSize.Width -Height $sender.ClientSize.Height -Style $(if($on){$state.Style}else{'grey'}) -Hover ($state.Hover -and $on)
        $ink=if(-not $on){Get-TwColor '#8A9BB0'}elseif($state.Style -eq 'grey'){Get-TwColor 'Text'}else{[Drawing.Color]::White}
        Write-TwText -Graphics $e.Graphics -Text $state.Text -Font $sender.Font -Color $ink -X 0 -Y 0 -Width ([float]$sender.ClientSize.Width) -Height ([float]$sender.ClientSize.Height) -Align 'Center'
    })
    $button.Add_MouseEnter({$script:TwButtons[$this.Name].Hover=$true;$this.Invalidate()})
    $button.Add_MouseLeave({$script:TwButtons[$this.Name].Hover=$false;$this.Invalidate()})
    $button.Add_EnabledChanged({$this.Cursor=if($this.Enabled){[Windows.Forms.Cursors]::Hand}else{[Windows.Forms.Cursors]::Default};$this.Invalidate()})
    $Parent.Controls.Add($button);return $button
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
        $path=New-RoundedPath -Rect $rect -Radius ([float]($radius+$i));$brush=[Drawing.SolidBrush]::new([Drawing.Color]::FromArgb(7,20,50,90))
        try{$Graphics.FillPath($brush,$path)}finally{$brush.Dispose();$path.Dispose()}
    }
    $rect=[Drawing.RectangleF]::new((Get-TwPf $X),(Get-TwPf $Y),(Get-TwPf $Width),(Get-TwPf $Height))
    $path=New-RoundedPath -Rect $rect -Radius $radius
    $brush=[Drawing.SolidBrush]::new([Drawing.Color]::White);$pen=[Drawing.Pen]::new((Get-TwColor '#D3DEEA'),[float]1)
    try{$Graphics.FillPath($brush,$path);$Graphics.DrawPath($pen,$path)}finally{$brush.Dispose();$pen.Dispose();$path.Dispose()}
}
function New-TwBackground {
    # Kopfband (Aufgabe + Beschreibung), heller Körper, Karte "Ablauf" links und Inhaltskarte rechts.
    param([int]$Width,[int]$Height,[string]$Title,[string]$Subtitle)
    $bitmap=[Drawing.Bitmap]::new($Width,$Height,[Drawing.Imaging.PixelFormat]::Format32bppPArgb)
    $g=[Drawing.Graphics]::FromImage($bitmap)
    try{
        $g.SmoothingMode=[Drawing.Drawing2D.SmoothingMode]::AntiAlias;$g.PixelOffsetMode=[Drawing.Drawing2D.PixelOffsetMode]::HighQuality
        $w=[float]$Width;$h=[float]$Height;$hh=Get-TwPf 92
        $body=[Drawing.Drawing2D.LinearGradientBrush]::new([Drawing.RectangleF]::new(0,0,$w,$h),(Get-TwColor '#F1F6FC'),(Get-TwColor '#D5E2F0'),[float]90);$g.FillRectangle($body,[float]0,[float]0,$w,$h);$body.Dispose()
        $head=[Drawing.Drawing2D.LinearGradientBrush]::new([Drawing.RectangleF]::new(0,0,$w,$hh),(Get-TwColor '#0D3770'),(Get-TwColor '#2E86DF'),[float]0);$g.FillRectangle($head,[float]0,[float]0,$w,$hh);$head.Dispose()
        $glow=[Drawing.SolidBrush]::new([Drawing.Color]::FromArgb(16,255,255,255))
        $g.FillEllipse($glow,[float]($w*0.55),[float](-$hh*1.1),[float]($hh*2.6),[float]($hh*2.6));$g.FillEllipse($glow,[float]($w*0.82),[float](-$hh*0.5),[float]($hh*1.7),[float]($hh*1.7));$glow.Dispose()
        $gloss=[Drawing.Drawing2D.LinearGradientBrush]::new([Drawing.RectangleF]::new(0,0,$w,[float]($hh/2+1)),[Drawing.Color]::FromArgb(38,255,255,255),[Drawing.Color]::FromArgb(0,255,255,255),[float]90);$g.FillRectangle($gloss,[float]0,[float]0,$w,[float]($hh/2));$gloss.Dispose()
        $shade=[Drawing.Drawing2D.LinearGradientBrush]::new([Drawing.RectangleF]::new(0,$hh,$w,(Get-TwPf 10)),[Drawing.Color]::FromArgb(45,10,40,80),[Drawing.Color]::FromArgb(0,10,40,80),[float]90);$g.FillRectangle($shade,[float]0,$hh,$w,(Get-TwPf 9));$shade.Dispose()
        Write-TwText -Graphics $g -Text $Title -Font (Get-TwFont 21 'Regular' 'Segoe UI Light') -Color ([Drawing.Color]::White) -X (Get-TwPf 28) -Y (Get-TwPf 6) -Width (Get-TwPf 940) -Height (Get-TwPf 44)
        Write-TwText -Graphics $g -Text $Subtitle -Font (Get-TwFont 9.5) -Color ([Drawing.Color]::FromArgb(228,255,255,255)) -X (Get-TwPf 31) -Y (Get-TwPf 48) -Width (Get-TwPf 940) -Height (Get-TwPf 40) -VAlign 'Near' -Wrap
        Add-TwCard -Graphics $g -X 24 -Y 112 -Width 240 -Height 548
        Add-TwCard -Graphics $g -X 284 -Y 112 -Width 692 -Height 548
        Write-TwText -Graphics $g -Text 'ABLAUF' -Font (Get-TwFont 9 'Regular' 'Segoe UI Semibold') -Color (Get-TwColor 'Muted') -X (Get-TwPf 46) -Y (Get-TwPf 124) -Width (Get-TwPf 200) -Height (Get-TwPf 22)
    }finally{$g.Dispose()}
    return $bitmap
}

# ---- Ablauf links ----------------------------------------------------------------------
function Invoke-TwNavPaint {
    param([Windows.Forms.Control]$Control,[Drawing.Graphics]$Graphics)
    $entry=$Control.Tag;$w=[float]$Control.ClientSize.Width;$h=[float]$Control.ClientSize.Height
    if(-not $entry){return}
    $Graphics.SmoothingMode=[Drawing.Drawing2D.SmoothingMode]::AntiAlias
    if($entry.Active){
        $path=New-RoundedPath -Rect ([Drawing.RectangleF]::new(0.5,0.5,[float]($w-1),[float]($h-1))) -Radius (Get-TwPf 12)
        $fill=[Drawing.SolidBrush]::new((Get-TwColor 'Sel'))
        try{$Graphics.FillPath($fill,$path)}finally{$fill.Dispose();$path.Dispose()}
        $bar=New-RoundedPath -Rect ([Drawing.RectangleF]::new(0,[float]($h*0.22),(Get-TwPf 4),[float]($h*0.56))) -Radius (Get-TwPf 2)
        $barBrush=[Drawing.SolidBrush]::new((Get-TwColor 'Blue'));try{$Graphics.FillPath($barBrush,$bar)}finally{$barBrush.Dispose();$bar.Dispose()}
    }
    $d=Get-TwPf 28;$cx=Get-TwPf 12;$cy=[float](($h-$d)/2)
    $circle=[Drawing.RectangleF]::new($cx,$cy,$d,$d)
    $c1,$c2=if($entry.Failed){'#FF9C8F','#C8372D'}elseif($entry.Warn){'#FFD27A','#E08A16'}elseif($entry.Done){'#8DF5B4','#1FA85A'}elseif($entry.Active){'#6CC4FF','#1F74DA'}else{'#F2F6FA','#C9D6E5'}
    $ball=[Drawing.Drawing2D.LinearGradientBrush]::new($circle,(Get-TwColor $c1),(Get-TwColor $c2),[float]90)
    $ring=[Drawing.Pen]::new([Drawing.Color]::FromArgb(190,255,255,255),(Get-TwPf 1.2))
    try{$Graphics.FillEllipse($ball,$circle);$Graphics.DrawEllipse($ring,$circle)}finally{$ball.Dispose();$ring.Dispose()}
    if($entry.Done -and -not $entry.Failed -and -not $entry.Warn){
        $pen=[Drawing.Pen]::new([Drawing.Color]::White,(Get-TwPf 2.4));$pen.StartCap='Round';$pen.EndCap='Round';$pen.LineJoin='Round'
        try{$Graphics.DrawLines($pen,[Drawing.PointF[]]@([Drawing.PointF]::new([float]($cx+$d*0.28),[float]($cy+$d*0.52)),[Drawing.PointF]::new([float]($cx+$d*0.44),[float]($cy+$d*0.68)),[Drawing.PointF]::new([float]($cx+$d*0.73),[float]($cy+$d*0.34))))}finally{$pen.Dispose()}
    }else{
        $numberColor=if($entry.Active -or $entry.Failed -or $entry.Warn){[Drawing.Color]::White}else{Get-TwColor 'Muted'}
        Write-TwText -Graphics $Graphics -Text $(if($entry.Failed -or $entry.Warn){'!'}elseif($entry.Question){'?'}else{[string]$entry.Number}) -Font (Get-TwFont 10.5 'Regular' 'Segoe UI Semibold') -Color $numberColor -X $cx -Y $cy -Width $d -Height $d -Align 'Center'
    }
    $tx=[float]($cx+$d+(Get-TwPf 11));$tw=[float]($w-$tx-(Get-TwPf 6))
    $titleColor=if($entry.Active -or $entry.Done -or $entry.Failed -or $entry.Warn){Get-TwColor 'Text'}else{Get-TwColor 'Muted'}
    if($entry.Sub){
        Write-TwText -Graphics $Graphics -Text $entry.Title -Font (Get-TwFont 11 'Regular' 'Segoe UI Semibold') -Color $titleColor -X $tx -Y ([float]($h*0.1)) -Width $tw -Height ([float]($h*0.46))
        Write-TwText -Graphics $Graphics -Text $entry.Sub -Font (Get-TwFont 8.5) -Color (Get-TwColor 'Muted') -X $tx -Y ([float]($h*0.52)) -Width $tw -Height ([float]($h*0.36))
    }else{
        Write-TwText -Graphics $Graphics -Text $entry.Title -Font (Get-TwFont 11 'Regular' 'Segoe UI Semibold') -Color $titleColor -X $tx -Y 0 -Width $tw -Height $h
    }
}
function Update-TwNav {
    # Ablauf: Vorbereitung, die beantworteten Rückfragen (die letzten 4), die offene Rückfrage, Ausführen, Ergebnis.
    $tw=$script:Tw
    if(-not $tw -or $tw.Form.IsDisposed){return}
    $entries=New-Object 'System.Collections.Generic.List[object]'
    if($tw.IntroNav){
        $introSub=if($tw.State -eq 'intro' -or $tw.Wizard){''}else{'gestartet {0:HH:mm} Uhr' -f $tw.RunStarted}
        [void]$entries.Add(@{Title=[string]$tw.IntroNav;Sub=$introSub;Active=($tw.State -eq 'intro');Done=($tw.State -ne 'intro')})
    }
    $answers=@($tw.Answers.ToArray())
    $skip=[Math]::Max(0,$answers.Count-4)
    for($i=$skip;$i -lt $answers.Count;$i++){[void]$entries.Add(@{Title=[string]$answers[$i].Nav;Sub=[string]$answers[$i].Summary;Done=$true;Warn=[bool]$answers[$i].Warn})}
    if($tw.State -eq 'question' -and $tw.Page){[void]$entries.Add(@{Title=[string]$tw.Page.Nav;Sub='wartet auf Antwort';Active=$true;Question=$true})}
    if($tw.RunNav){[void]$entries.Add(@{Title=[string]$tw.RunNav;Sub=[string]$tw.RunSub;Active=($tw.State -eq 'run');Done=($tw.State -eq 'done')})}
    if($tw.DoneNav){[void]$entries.Add(@{Title=[string]$tw.DoneNav;Sub=[string]$tw.DoneSub;Active=($tw.State -eq 'done' -and -not $tw.Failed -and -not $tw.Warned);Failed=($tw.State -eq 'done' -and $tw.Failed);Warn=($tw.State -eq 'done' -and $tw.Warned -and -not $tw.Failed)})}
    $panel=$tw.NavPanel
    if($tw.NavLabels.Count -ne $entries.Count){
        foreach($old in $tw.NavLabels){$panel.Controls.Remove($old);$old.Dispose()}
        $tw.NavLabels=New-Object 'System.Collections.Generic.List[object]'
        for($i=0;$i -lt $entries.Count;$i++){
            $navItem=[Windows.Forms.Label]::new();$navItem.Text='';$navItem.BackColor=[Drawing.Color]::White
            $navItem.Location=[Drawing.Point]::new(0,(Get-TwPx ($i*56)));$navItem.Size=[Drawing.Size]::new($panel.ClientSize.Width,(Get-TwPx 52))
            Set-ControlDoubleBuffered $navItem
            $navItem.Add_Paint({param($sender,$e) Invoke-TwNavPaint -Control $sender -Graphics $e.Graphics})
            $panel.Controls.Add($navItem);[void]$tw.NavLabels.Add($navItem)
        }
    }
    for($i=0;$i -lt $entries.Count;$i++){$entry=$entries[$i];$entry.Number=$i+1;$tw.NavLabels[$i].Tag=$entry;$tw.NavLabels[$i].Invalidate()}
}

# ---- Auswahlzeilen ---------------------------------------------------------------------
function Invoke-TwRowPaint {
    param([Windows.Forms.Control]$Control,[Drawing.Graphics]$Graphics)
    $tag=$Control.Tag;$page=$tag.Page
    if(-not $page -or $tag.Index -ge @($page.Items).Count){return}
    $item=$page.Items[$tag.Index]
    $marker=($page.Kind -eq 'choice') -and -not $item.Disabled
    $pick=($page.Kind -eq 'text') -and $item.Value   # Vorschlag unter einem Eingabefeld (Klick übernimmt den Wert)
    $selected=($page.Kind -eq 'choice') -and $page.Selected -eq $tag.Index
    $w=[float]$Control.ClientSize.Width;$h=[float]($Control.ClientSize.Height-(Get-TwPf 8))
    $Graphics.SmoothingMode=[Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $path=New-RoundedPath -Rect ([Drawing.RectangleF]::new(1,1,[float]($w-3),[float]($h-2))) -Radius (Get-TwPf 12)
    $back=if($selected){Get-TwColor 'Sel'}elseif($tag.Hover -and ($marker -or $pick)){Get-TwColor 'Hover'}elseif($item.Tone -eq 'warn'){Get-TwColor '#FFF6E8'}else{Get-TwColor 'Soft'}
    $fill=[Drawing.SolidBrush]::new($back)
    $pen=if($selected){[Drawing.Pen]::new((Get-TwColor 'Blue'),(Get-TwPf 1.8))}elseif($item.Tone -eq 'warn'){[Drawing.Pen]::new((Get-TwColor '#F0C98A'),[float]1)}else{[Drawing.Pen]::new((Get-TwColor 'Line'),[float]1)}
    try{$Graphics.FillPath($fill,$path);$Graphics.DrawPath($pen,$path)}finally{$fill.Dispose();$pen.Dispose();$path.Dispose()}
    if($marker){
        $d=Get-TwPf 18;$rx=Get-TwPf 18;$ry=if($item.Sub){Get-TwPf 14}else{[float](($h-$d)/2)}
        $ringColor=if($selected){Get-TwColor 'Blue'}else{Get-TwColor '#9FB2C8'}
        $ring=[Drawing.Pen]::new($ringColor,(Get-TwPf 1.6));try{$Graphics.DrawEllipse($ring,$rx,$ry,$d,$d)}finally{$ring.Dispose()}
        if($selected){$dot=[Drawing.SolidBrush]::new((Get-TwColor 'Blue'));try{$Graphics.FillEllipse($dot,[float]($rx+$d*0.25),[float]($ry+$d*0.25),[float]($d*0.5),[float]($d*0.5))}finally{$dot.Dispose()}}
    }
    if($item.Badge){
        $font=Get-TwFont 8.5 'Regular' 'Segoe UI Semibold'
        $badgeWidth=[float]$tag.BadgeWidth;$bh=Get-TwPf 24;$bx=[float]($w-$badgeWidth-(Get-TwPf 16));$by=if($item.Sub){Get-TwPf 11}else{[float](($h-$bh)/2)}
        $colors=switch($item.BadgeKind){'green'{'#DDF5E6','#17703C'}'orange'{'#FFEED6','#9A5A00'}'red'{'#FDE3E0','#A52A21'}default{'#E8EEF5','#4F647C'}}
        $bp=New-RoundedPath -Rect ([Drawing.RectangleF]::new($bx,$by,$badgeWidth,$bh)) -Radius ([float]($bh/2))
        $bb=[Drawing.SolidBrush]::new((Get-TwColor $colors[0]));try{$Graphics.FillPath($bb,$bp)}finally{$bb.Dispose();$bp.Dispose()}
        Write-TwText -Graphics $Graphics -Text $item.Badge -Font $font -Color (Get-TwColor $colors[1]) -X $bx -Y $by -Width $badgeWidth -Height $bh -Align 'Center'
    }
    $textX=[float]$tag.TextX;$textW=[float]$tag.TextWidth
    if($item.Sub){
        Write-TwText -Graphics $Graphics -Text $item.Title -Font (Get-TwFont 11.5 'Regular' 'Segoe UI Semibold') -Color (Get-TwColor 'Text') -X $textX -Y (Get-TwPf 9) -Width $textW -Height (Get-TwPf 26)
        Write-TwText -Graphics $Graphics -Text $item.Sub -Font (Get-TwFont 9.5) -Color (Get-TwColor 'Muted') -X $textX -Y (Get-TwPf 35) -Width $textW -Height ([float]($h-(Get-TwPf 38))) -VAlign 'Near' -Wrap
    }else{
        Write-TwText -Graphics $Graphics -Text $item.Title -Font (Get-TwFont 11.5 'Regular' 'Segoe UI Semibold') -Color (Get-TwColor 'Text') -X $textX -Y 0 -Width $textW -Height $h
    }
}
function Select-TwRow {
    param([int]$Index)
    $tw=$script:Tw;$page=$tw.Page
    if(-not $page -or $page.Kind -ne 'choice' -or $Index -lt 0 -or $Index -ge @($page.Items).Count){return}
    if($page.Items[$Index].Disabled){return}
    $page.Selected=$Index;$tw.ErrorLabel.Text=''
    foreach($row in $tw.Content.Controls){$row.Invalidate()}
    Update-TwButtons
}
function Select-TwPick {
    # Vorschlagszeile unter einem Eingabefeld: Wert ins Feld übernehmen.
    param([int]$Index,[switch]$Submit)
    $tw=$script:Tw;$page=$tw.Page
    if(-not $page -or $page.Kind -ne 'text' -or -not $tw.TextBox -or $Index -ge @($page.Items).Count){return}
    $value=[string]$page.Items[$Index].Value;if(-not $value){return}
    $page.Picked=$value
    $tw.TextBox.Text=$value;$tw.TextBox.SelectionStart=$value.Length;[void]$tw.TextBox.Focus()
    if($Submit -and $tw.Next.Enabled){Invoke-TwNext}
}
function Add-TwRows {
    param($Page,[int]$Top=0)
    $tw=$script:Tw;$panel=$tw.Content
    $items=@($Page.Items | Where-Object {$null -ne $_});if(-not $items.Count){return}
    $width=$panel.ClientSize.Width-(Get-TwPx 2)
    $subFont=Get-TwFont 9.5;$badgeFont=Get-TwFont 8.5 'Regular' 'Segoe UI Semibold'
    $layouts=@()
    foreach($pass in 1,2){
        $layouts=@();$total=0
        foreach($item in $items){
            $marker=($Page.Kind -eq 'choice') -and -not $item.Disabled
            $textX=if($marker){Get-TwPx 50}else{Get-TwPx 18}
            $badgeWidth=0;if($item.Badge){$badgeWidth=[int]($script:TwMeasure.MeasureString([string]$item.Badge,$badgeFont).Width+(Get-TwPx 18))}
            $textWidth=$width-$textX-$(if($badgeWidth){$badgeWidth+(Get-TwPx 28)}else{Get-TwPx 14})
            $height=Get-TwPx 62
            if($item.Sub){$height=[Math]::Max($height,(Get-TwPx 46)+(Measure-TwText -Text ([string]$item.Sub) -Font $subFont -Width $textWidth))}
            $height+=Get-TwPx 8
            $layouts+=@{TextX=$textX;TextWidth=$textWidth;BadgeWidth=$badgeWidth;Height=$height};$total+=$height
        }
        if($pass -eq 1 -and ($total+$Top) -gt $panel.ClientSize.Height){$width-=[Windows.Forms.SystemInformation]::VerticalScrollBarWidth+(Get-TwPx 2)}else{break}
    }
    $y=$Top
    for($i=0;$i -lt $items.Count;$i++){
        $layout=$layouts[$i]
        $row=[Windows.Forms.Label]::new();$row.Text='';$row.BackColor=[Drawing.Color]::White
        $row.Location=[Drawing.Point]::new(0,$y);$row.Size=[Drawing.Size]::new($width,$layout.Height);$y+=$layout.Height
        $row.Tag=@{Page=$Page;Index=$i;Hover=$false;TextX=$layout.TextX;TextWidth=$layout.TextWidth;BadgeWidth=$layout.BadgeWidth}
        if(($Page.Kind -eq 'choice' -and -not $items[$i].Disabled) -or ($Page.Kind -eq 'text' -and $items[$i].Value)){$row.Cursor=[Windows.Forms.Cursors]::Hand}
        Set-ControlDoubleBuffered $row
        $row.Add_Paint({param($sender,$e) Invoke-TwRowPaint -Control $sender -Graphics $e.Graphics})
        $row.Add_MouseEnter({$this.Tag.Hover=$true;$this.Invalidate()})
        $row.Add_MouseLeave({$this.Tag.Hover=$false;$this.Invalidate()})
        $row.Add_Click({if($script:Tw.Page.Kind -eq 'text'){Select-TwPick -Index $this.Tag.Index}else{Select-TwRow -Index $this.Tag.Index}})
        $row.Add_DoubleClick({if($script:Tw.Page.Kind -eq 'text'){Select-TwPick -Index $this.Tag.Index -Submit}elseif($script:Tw.Page.Kind -eq 'choice' -and $script:Tw.Next.Enabled){Invoke-TwNext}})
        $panel.Controls.Add($row)
    }
}
function Set-TwPageText {
    param([string]$Text)
    $tw=$script:Tw
    $tw.TextLabel.Text=$Text
    $height=[Math]::Min((Get-TwPx 250),(Measure-TwText -Text $Text -Font $tw.TextLabel.Font -Width $tw.TextLabel.Width)+(Get-TwPx 6))
    $tw.TextLabel.Height=[Math]::Max(0,$height)
    $top=$tw.TextLabel.Top+$tw.TextLabel.Height+$(if($Text){Get-TwPx 12}else{0})
    foreach($panel in @($tw.Content,$tw.RunPanel)){if($panel){$panel.Top=$top;$panel.Height=[Math]::Max((Get-TwPx 60),(Get-TwPx 556)-$top)}}
}
function Clear-TwContent {
    $panel=$script:Tw.Content;$script:Tw.TextBox=$null
    $panel.AutoScroll=$true;$panel.AutoScrollPosition=[Drawing.Point]::new(0,0)
    foreach($old in @($panel.Controls)){$panel.Controls.Remove($old);$old.Dispose()}
}
function Show-TwPage {
    # Seite im Inhaltsbereich: intro (Info-Zeilen), choice (Auswahl), text (Eingabe), confirm (Ja/Nein).
    param($Page)
    $tw=$script:Tw;$tw.Page=$Page
    $tw.ErrorLabel.Text=''
    $tw.TitleLabel.Text=[string]$Page.Title;$tw.TitleLabel.ForeColor=if($Page.Tone -eq 'warn'){Get-TwColor 'Orange'}else{Get-TwColor 'Text'}
    if($tw.RunPanel){$tw.RunPanel.Visible=$false}
    $tw.Content.Visible=$true
    Set-TwPageText ([string]$Page.Text)
    Clear-TwContent
    if($Page.Kind -eq 'text'){
        $box=[Windows.Forms.TextBox]::new();$box.Font=Get-TwFont 13;$box.Location=[Drawing.Point]::new((Get-TwPx 2),(Get-TwPx 4));$box.Width=$tw.Content.ClientSize.Width-(Get-TwPx 8)
        if($Page.Multiline){$box.Multiline=$true;$box.AcceptsReturn=$true;$box.ScrollBars='Vertical';$box.Font=Get-TwFont 11;$box.Height=Get-TwPx 130}
        if($Page.MaxLength){$box.MaxLength=[int]$Page.MaxLength}
        $box.Text=[string]$Page.Value;$tw.TextBox=$box
        $box.Add_TextChanged({$script:Tw.Page.Value=$this.Text;$script:Tw.ErrorLabel.Text='';Update-TwButtons})
        $box.Add_KeyDown({param($sender,$e) if($e.KeyCode -eq 'Return' -and -not $sender.Multiline){$e.SuppressKeyPress=$true;if($script:Tw.Next.Enabled){Invoke-TwNext}}})
        $tw.Content.Controls.Add($box)
        $hintText=if($Page.MustEqual){'Zum Bestätigen genau {0} eingeben (Großbuchstaben).' -f $Page.MustEqual}else{[string]$Page.Hint}
        $below=$box.Bottom+(Get-TwPx 10)
        if($hintText){
            $hint=[Windows.Forms.Label]::new();$hint.UseMnemonic=$false;$hint.Font=Get-TwFont 9.5;$hint.ForeColor=Get-TwColor 'Muted';$hint.BackColor=[Drawing.Color]::White
            $hintHeight=(Measure-TwText -Text $hintText -Font $hint.Font -Width $box.Width)+(Get-TwPx 4)
            $hint.Location=[Drawing.Point]::new((Get-TwPx 2),$box.Bottom+(Get-TwPx 8));$hint.Size=[Drawing.Size]::new($box.Width,$hintHeight);$hint.Text=$hintText;$tw.Content.Controls.Add($hint)
            $below=$hint.Bottom+(Get-TwPx 8)
        }
        if(@($Page.Items).Count){Add-TwRows $Page -Top $below}
        $box.Select();if($Page.Multiline){$box.SelectionStart=$box.TextLength}else{$box.SelectAll()}
    }else{
        Add-TwRows $Page
    }
    if($Page.Error){$tw.ErrorLabel.Text=[string]$Page.Error}
    Update-TwNav;Update-TwButtons
}
function Test-TwPageReady {
    param($Page)
    switch($Page.Kind){
        'choice'{return ($null -ne $Page.Selected -and $Page.Selected -ge 0)}
        'text'{$value=[string]$Page.Value;if($Page.MustEqual){return ($value -ceq $Page.MustEqual)};return $true}
        default{return $true}
    }
}
function Update-TwButtons {
    $tw=$script:Tw
    if(-not $tw -or $tw.Form.IsDisposed){return}
    switch($tw.State){
        'intro'{
            Set-TwButton $tw.Cancel -Text 'Abbrechen' -Style 'grey' -Enabled $true -Visible $true
            Set-TwButton $tw.Back -Visible $false
            $startText=if($tw.Wizard -and $tw.Wizard.StartText){[string]$tw.Wizard.StartText}else{'Starten'}
            $startStyle=if($tw.Wizard){'blue'}elseif((Get-StickTask $tw.TaskId).Kind -eq 'orange'){'orange'}else{'green'}
            Set-TwButton $tw.Next -Text $startText -Style $startStyle -Enabled (-not $tw.Page.Error) -Visible $true
        }
        'question'{
            $page=$tw.Page
            if($page.Kind -eq 'confirm'){
                Set-TwButton $tw.Cancel -Visible $false
                Set-TwButton $tw.Back -Text $(if($page.NoText){[string]$page.NoText}else{'Nein'}) -Style 'grey' -Enabled $true -Visible $true
                Set-TwButton $tw.Next -Text $(if($page.YesText){[string]$page.YesText}else{'Ja'}) -Style $(if($page.Tone -eq 'warn'){'orange'}else{'blue'}) -Enabled $true -Visible $true
            }else{
                Set-TwButton $tw.Cancel -Text $(if($page.CancelText){[string]$page.CancelText}else{'Abbrechen'}) -Style 'grey' -Enabled $true -Visible $true
                Set-TwButton $tw.Back -Visible $false
                $nextText=if($page.NextText){[string]$page.NextText}elseif($page.Kind -eq 'choice'){'Übernehmen'}else{'OK'}
                Set-TwButton $tw.Next -Text $nextText -Style $(if($page.NextStyle){[string]$page.NextStyle}else{'blue'}) -Enabled (Test-TwPageReady $page) -Visible $true
            }
        }
        'run'{
            Set-TwButton $tw.Cancel -Text 'Aufgabe abbrechen' -Style 'grey' -Enabled (-not $tw.Killing) -Visible (-not $tw.Wizard)
            Set-TwButton $tw.Back -Visible $false
            Set-TwButton $tw.Next -Text 'Läuft …' -Style 'blue' -Enabled $false -Visible $true
        }
        'done'{
            Set-TwButton $tw.Cancel -Text $(if($tw.OpenLabel){[string]$tw.OpenLabel}else{'Protokolle öffnen'}) -Style 'grey' -Enabled $true -Visible ([bool]$tw.LogPath)
            Set-TwButton $tw.Back -Visible $false
            Set-TwButton $tw.Next -Text 'Fertig' -Style 'green' -Enabled $true -Visible $true
        }
    }
}

# ---- Ablauf: Worker, Rückfragen, Ergebnis -----------------------------------------------
function Invoke-TwBarPaint {
    param([Windows.Forms.Control]$Control,[Drawing.Graphics]$Graphics)
    $w=[float]$Control.ClientSize.Width;$h=[float]$Control.ClientSize.Height
    $Graphics.SmoothingMode=[Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $trackPath=New-RoundedPath -Rect ([Drawing.RectangleF]::new(0.5,0.5,[float]($w-1),[float]($h-1))) -Radius ([float](($h-1)/2))
    $track=[Drawing.SolidBrush]::new((Get-TwColor '#E2EAF3'));try{$Graphics.FillPath($track,$trackPath)}finally{$track.Dispose()}
    $tw=$script:Tw
    if($tw.State -ne 'done'){$segment=$w*0.28;$x=[float](($w+$segment)*$tw.Phase-$segment);$fillWidth=[float]$segment;$hex=@('#7DCBFF','#2F8FF0','#1F74DA','#3A92F0')}
    else{$x=[float]0;$fillWidth=$w;$hex=if($tw.Failed){@('#FF9C8F','#E0574B','#C8372D','#D9483D')}elseif($tw.Warned){@('#FFD27A','#F2A43A','#E08A16','#EC9A2A')}else{@('#8DF5B4','#2FC46E','#1FA85A','#2BBB68')}}
    if($fillWidth -ge $h){
        $rect=[Drawing.RectangleF]::new([float]($x+0.5),0.5,[float]($fillWidth-1),[float]($h-1))
        $path=New-RoundedPath -Rect $rect -Radius ([float](($h-1)/2))
        $colors=[Drawing.Color[]]@($hex | ForEach-Object {Get-TwColor $_})
        $brush=[Drawing.Drawing2D.LinearGradientBrush]::new([Drawing.RectangleF]::new($rect.X,-1,[Math]::Max(1,$rect.Width),[float]($h+2)),$colors[0],$colors[3],[float]90)
        $blend=[Drawing.Drawing2D.ColorBlend]::new(4);$blend.Colors=$colors;$blend.Positions=[single[]]@(0,0.48,0.52,1);$brush.InterpolationColors=$blend
        try{$Graphics.SetClip($trackPath);$Graphics.FillPath($brush,$path);$Graphics.ResetClip()}finally{$brush.Dispose();$path.Dispose()}
    }
    $trackPath.Dispose()
}
function Get-TwLineColor {
    param([string]$Line)
    if($Line -cmatch '\bFEHLER\b|Fehler:|fehlgeschlagen|Startfehler'){return Get-TwColor 'Red'}
    if($Line -cmatch 'WARNUNG|Warnung|ACHTUNG|abgebrochen'){return Get-TwColor 'Orange'}
    if($Line -cmatch 'HINWEIS|BEFUND|EMPFEHLUNG|Empfehlung|=====|^\s*\?'){return Get-TwColor 'Blue'}
    if($Line -match 'erfolgreich|abgeschlossen|\bOK\b|beendet\.$'){return Get-TwColor 'Green'}
    return Get-TwColor 'Text'
}
function Add-TwLogText {
    param([string]$Text)
    $tw=$script:Tw
    if(-not $Text -or -not $tw -or -not $tw.Log -or $tw.Log.IsDisposed){return}
    $box=$tw.Log
    if($box.TextLength -gt 400000){$box.Select(0,150000);$box.ReadOnly=$false;$box.SelectedText='';$box.ReadOnly=$true}
    $lines=$Text -split "`r?`n";if($lines.Count -and $lines[-1] -eq ''){$lines=$lines[0..($lines.Count-2)]}
    if($lines.Count -gt 150){$box.SelectionStart=$box.TextLength;$box.SelectionLength=0;$box.SelectionColor=Get-TwColor 'Text';$box.AppendText(($lines -join "`n")+"`n")}
    else{foreach($line in $lines){$box.SelectionStart=$box.TextLength;$box.SelectionLength=0;$box.SelectionColor=Get-TwLineColor $line;$box.AppendText($line+"`n")}}
    $box.SelectionStart=$box.TextLength;$box.ScrollToCaret()
    $last=@($lines | Where-Object {$_.Trim()} | Select-Object -Last 1)
    if($last.Count -and $tw.RunStatus -and $tw.State -eq 'run'){$t=[string]$last[0];if($t.Length -gt 110){$t=$t.Substring(0,107)+' …'};$tw.RunStatus.Text=$t.Trim()}
}
function Read-TwLogIncrement {
    # Nur den neuen Teil des Fortschrittsprotokolls lesen (UTF-8), bis zum letzten vollständigen Zeilenumbruch.
    $tw=$script:Tw
    if(-not $tw.ProgressLog -or -not (Test-Path -LiteralPath $tw.ProgressLog -PathType Leaf)){return ''}
    try{
        $stream=[IO.FileStream]::new($tw.ProgressLog,[IO.FileMode]::Open,[IO.FileAccess]::Read,([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
        try{
            $available=$stream.Length-$tw.LogOffset;if($available -le 0){return ''}
            [void]$stream.Seek($tw.LogOffset,[IO.SeekOrigin]::Begin)
            $buffer=New-Object byte[] $available
            $read=$stream.Read($buffer,0,$buffer.Length);if($read -le 0){return ''}
            $lastNewLine=[Array]::LastIndexOf($buffer,[byte]10,$read-1);if($lastNewLine -lt 0){return ''}
            $tw.LogOffset+=($lastNewLine+1)
            return [Text.Encoding]::UTF8.GetString($buffer,0,$lastNewLine+1)
        }finally{$stream.Dispose()}
    }catch{return ''}
}
function Show-TwRunView {
    # Statuszeile, Laufbalken und Live-Protokoll (bleibt bei Rückfragen erhalten, wird nur ausgeblendet).
    $tw=$script:Tw
    $panel=[Windows.Forms.Panel]::new();$panel.BackColor=[Drawing.Color]::White;$panel.Location=$tw.Content.Location;$panel.Size=$tw.Content.Size;$tw.Form.Controls.Add($panel);$panel.BringToFront();$tw.RunPanel=$panel
    $width=$panel.ClientSize.Width-(Get-TwPx 2)
    $tw.RunStatus=[Windows.Forms.Label]::new();$tw.RunStatus.UseMnemonic=$false;$tw.RunStatus.AutoEllipsis=$true;$tw.RunStatus.Font=Get-TwFont 11 'Regular' 'Segoe UI Semibold';$tw.RunStatus.ForeColor=Get-TwColor 'Text';$tw.RunStatus.BackColor=[Drawing.Color]::White
    $tw.RunStatus.Location=[Drawing.Point]::new(0,0);$tw.RunStatus.Size=[Drawing.Size]::new($width,(Get-TwPx 26));$tw.RunStatus.Text='Aufgabe wird gestartet …';$panel.Controls.Add($tw.RunStatus)
    $tw.Bar=[Windows.Forms.Label]::new();$tw.Bar.Text='';$tw.Bar.BackColor=[Drawing.Color]::White;$tw.Bar.Location=[Drawing.Point]::new(0,(Get-TwPx 30));$tw.Bar.Size=[Drawing.Size]::new($width,(Get-TwPx 14))
    Set-ControlDoubleBuffered $tw.Bar;$tw.Bar.Add_Paint({param($sender,$e) Invoke-TwBarPaint -Control $sender -Graphics $e.Graphics});$panel.Controls.Add($tw.Bar)
    $tw.Log=[Windows.Forms.RichTextBox]::new();$tw.Log.ReadOnly=$true;$tw.Log.BorderStyle='None';$tw.Log.BackColor=Get-TwColor '#F6F9FD';$tw.Log.ForeColor=Get-TwColor 'Text'
    $tw.Log.Font=Get-TwFont 9 'Regular' 'Consolas';$tw.Log.WordWrap=$true;$tw.Log.ScrollBars='Vertical';$tw.Log.DetectUrls=$false;$tw.Log.Anchor='Top,Bottom,Left,Right'
    $tw.Log.Location=[Drawing.Point]::new(0,(Get-TwPx 54));$tw.Log.Size=[Drawing.Size]::new($width,$panel.ClientSize.Height-(Get-TwPx 56));$panel.Controls.Add($tw.Log)
}
function Show-TwRunState {
    # Zurück zur Ablaufansicht (nach einer Rückfrage).
    $tw=$script:Tw
    $tw.State='run';$tw.Page=$null;$tw.ErrorLabel.Text=''
    $tw.TitleLabel.Text='Aufgabe läuft';$tw.TitleLabel.ForeColor=Get-TwColor 'Text'
    Set-TwPageText 'Rückfragen der Aufgabe erscheinen in diesem Fenster. Bitte den Stick nicht abziehen.'
    $tw.Content.Visible=$false;$tw.RunPanel.Visible=$true;$tw.RunSub='läuft'
    Update-TwNav;Update-TwButtons
}
function Start-TwRun {
    $tw=$script:Tw
    $tw.State='run';$tw.RunStarted=Get-Date;$tw.Failed=$false;$tw.Warned=$false
    Show-TwRunView;Show-TwRunState
    $recFile=Join-Path $script:SessionDir 'empfehlung.json'
    if($tw.TaskId -eq 'Diagnose' -and (Test-Path -LiteralPath $recFile)){Remove-Item -LiteralPath $recFile -Force -ErrorAction SilentlyContinue}
    if($tw.TaskId -eq 'Diagnose'){try{$pdir=Get-PersistentSessionDir;if($pdir){$pf=Join-Path $pdir 'empfehlung.json';if(Test-Path -LiteralPath $pf){Remove-Item -LiteralPath $pf -Force -ErrorAction SilentlyContinue}}}catch{}}
    try{
        $base=Join-Path ([IO.Path]::GetTempPath()) ('WinLiveTask_{0}' -f [guid]::NewGuid().ToString('N'))
        $tw.QuestionDir=Join-Path $base 'Fragen';New-Item -ItemType Directory -Path $tw.QuestionDir -Force | Out-Null
        $tw.ProgressLog=Join-Path $base ('WinLiveStick_{0}.log' -f $tw.TaskId);[IO.File]::WriteAllText($tw.ProgressLog,'',[Text.UTF8Encoding]::new($false));$tw.LogOffset=0
        $powershell=Join-Path $PSHOME 'powershell.exe'
        $workerArgs=@('-NoLogo','-NoProfile','-ExecutionPolicy','Bypass','-STA','-File',$PSCommandPath,'-Worker','-TaskId',$tw.TaskId,'-ProgressLogPath',$tw.ProgressLog,'-QuestionDir',$tw.QuestionDir,'-GuiPid',[string]$PID)
        $script:activeProcess=Start-Process -FilePath $powershell -ArgumentList (Join-ProcessArguments $workerArgs) -WorkingDirectory $script:ToolkitRoot -WindowStyle Hidden -PassThru -ErrorAction Stop
        $null=$script:activeProcess.Handle   # PS 5.1: sonst ist ExitCode nach dem Ende leer
        $script:activeTask=Get-StickTask $tw.TaskId;$script:cancelRequested=$false
        if($script:mainStatus){$script:mainStatus.Text='Aufgabe läuft: '+$tw.Title}
    }catch{
        $tw.State='done';$tw.Failed=$true;$tw.RunSub='nicht gestartet';$tw.DoneSub='Startfehler'
        $tw.TitleLabel.Text='Nicht gestartet';$tw.TitleLabel.ForeColor=Get-TwColor 'Red'
        Set-TwPageText ('Die Aufgabe konnte nicht gestartet werden: '+$_.Exception.Message)
        Update-TwNav;Update-TwButtons
    }
}
function Get-TwQuestionSummary {
    # Kurzfassung einer beantworteten Rückfrage für den Ablauf links.
    param($Page,$Value,[bool]$Cancelled)
    if($Cancelled){return 'abgebrochen'}
    switch($Page.Kind){
        'confirm'{if($Value){return 'Ja'}else{return 'Nein'}}
        'choice'{$item=$Page.Items[[int]$Value];if($item.Short){return [string]$item.Short};return [string]$item.Title}
        'text'{if($Page.MustEqual){return 'bestätigt'};if($Page.Secret){if([string]$Value){return 'eingegeben'};return '(leer)'};$t=([string]$Value -replace '\s+',' ').Trim();if(-not $t){return '(leer)'};if($t.Length -gt 34){$t=$t.Substring(0,32)+' …'};return $t}
    }
    return ''
}
function Show-TwQuestion {
    # Rückfrage des Workers (frage.json) im Fenster anzeigen.
    param($Question)
    $tw=$script:Tw
    $items=@()
    foreach($it in @($Question.Items)){if($null -ne $it){$items+=@{Title=[string]$it.Title;Sub=[string]$it.Sub;Short=[string]$it.Short;Badge=[string]$it.Badge;BadgeKind=[string]$it.BadgeKind;Tone=[string]$it.Tone}}}
    $nav=[string]$Question.Nav;if(-not $nav){$nav=[string]$Question.Title}
    $page=@{Id=[string]$Question.Id;Kind=[string]$Question.Kind;Title=[string]$Question.Title;Nav=$nav;Text=[string]$Question.Prompt;Items=$items;Selected=-1;Value=[string]$Question.Default;MustEqual=[string]$Question.MustEqual;Secret=[bool]$Question.Secret;Tone=$(if($Question.Icon -eq 'Warning'){'warn'}else{''});DefaultNo=[bool]$Question.DefaultNo;Local=$false}
    if($page.Kind -eq 'choice'){$page.Selected=[int]$Question.Default;if($page.Selected -ge $items.Count){$page.Selected=-1}}
    if($page.Kind -eq 'text' -and $page.MustEqual){$page.Value=''}
    $tw.State='question';$tw.RunSub='Rückfrage'
    Show-TwPage $page
    if($page.Kind -eq 'confirm'){
        # Wie früher bei der MessageBox: "Nein" vorausgewählt, wenn die Aufgabe das verlangt.
        if($page.DefaultNo){$tw.Form.AcceptButton=$null;[void]$tw.Back.Focus()}else{[void]$tw.Next.Focus()}
    }
    if($tw.Form.WindowState -eq 'Minimized'){$tw.Form.WindowState='Normal'}
    $tw.Form.Activate()
}
function Send-TwAnswer {
    # Antwort an den Worker (antwort.json, atomar per Umbenennen) und zurück zur Ablaufansicht.
    param($Value,[bool]$Cancelled)
    $tw=$script:Tw;$page=$tw.Page
    if(-not $page){return}
    $summary=Get-TwQuestionSummary -Page $page -Value $Value -Cancelled $Cancelled
    [void]$tw.Answers.Add(@{Nav=$page.Nav;Summary=$summary;Warn=($Cancelled -or ($page.Kind -eq 'confirm' -and -not $Value -and -not $page.Local))})
    if($page.Local -and $tw.Wizard){
        # Assistent ohne Worker: Abbrechen schließt das Fenster, sonst entscheidet der Rückruf über die nächste Seite.
        if($Cancelled){$tw.Form.Close();return}
        $tw.State='run';$tw.Page=$null;$tw.LastPage=$page
        if($page.OnAnswer){& $page.OnAnswer $Value}
        return
    }
    if($page.Local){
        $callback=$page.OnAnswer;Show-TwRunState
        if($callback){& $callback $Value}
        return
    }
    try{
        $answerFile=Join-Path $tw.QuestionDir 'antwort.json';$tmp=$answerFile+'.tmp'
        [IO.File]::WriteAllText($tmp,(ConvertTo-Json -InputObject @{Id=$page.Id;Cancelled=$Cancelled;Value=$Value} -Compress),[Text.UTF8Encoding]::new($false))
        if(Test-Path -LiteralPath $answerFile){Remove-Item -LiteralPath $answerFile -Force}
        [IO.File]::Move($tmp,$answerFile)
    }catch{$tw.ErrorLabel.Text='Antwort konnte nicht übergeben werden: '+$_.Exception.Message;return}
    Add-TwLogText ('  -> Antwort: {0}' -f $summary)
    Show-TwRunState
}
function Invoke-TwNext {
    $tw=$script:Tw
    if(-not $tw -or $tw.Form.IsDisposed){return}
    switch($tw.State){
        'intro'{if($tw.Next.Enabled){if($tw.Wizard){& $tw.Wizard.Next}else{Start-TwRun}}}
        'question'{
            $page=$tw.Page
            if(-not (Test-TwPageReady $page)){return}
            switch($page.Kind){
                'confirm'{Send-TwAnswer -Value $true -Cancelled $false}
                'choice'{Send-TwAnswer -Value ([int]$page.Selected) -Cancelled $false}
                default{Send-TwAnswer -Value ([string]$page.Value) -Cancelled $false}
            }
        }
        'done'{$tw.Form.Close()}
    }
}
function Invoke-TwCancel {
    $tw=$script:Tw
    switch($tw.State){
        'intro'{$tw.Form.Close()}
        'question'{if($tw.Page.Kind -ne 'confirm'){Send-TwAnswer -Value $null -Cancelled $true}}
        'run'{
            if(-not $script:activeProcess -or $script:activeProcess.HasExited){return}
            # Sicherheitsfrage im selben Fenster (lokal, nicht vom Worker).
            $page=@{Id='local';Kind='confirm';Local=$true;Title='Aufgabe wirklich abbrechen?';Nav='Abbrechen?';Tone='warn';Items=@();DefaultNo=$true
                Text='Die Aufgabe wird sofort beendet. Bei einer laufenden Reparatur (DISM, CHKDSK, Update-Entfernung) kann das zu einem unvollständigen Ergebnis führen.'
                OnAnswer={param($yes) if($yes){Stop-TwWorker}}}
            $script:Tw.State='question';Show-TwPage $page;[void]$script:Tw.Back.Focus()
        }
        'done'{
            $target=$tw.LogPath
            if($target -and (Test-Path -LiteralPath $target)){
                $explorer=Join-Path $env:WINDIR 'explorer.exe'
                try{if(Test-Path -LiteralPath $explorer -PathType Leaf){Start-Process -FilePath $explorer -ArgumentList ('"{0}"' -f $target) -ErrorAction Stop}else{Start-Process -FilePath (Get-WindowsExe 'notepad.exe') -ArgumentList ('"{0}"' -f $tw.ProgressLog) -ErrorAction Stop}}catch{$tw.ErrorLabel.Text=$_.Exception.Message}
            }
        }
    }
}
function Invoke-TwBack {
    $tw=$script:Tw
    if($tw.State -eq 'question' -and $tw.Page.Kind -eq 'confirm'){Send-TwAnswer -Value $false -Cancelled $false}
}
function Stop-TwWorker {
    $tw=$script:Tw
    if(-not $script:activeProcess -or $script:activeProcess.HasExited){return}
    $script:cancelRequested=$true;$tw.Killing=$true
    $taskkill=Join-Path $env:WINDIR 'System32\taskkill.exe'
    if(Test-Path -LiteralPath $taskkill -PathType Leaf){try{Start-Process -FilePath $taskkill -ArgumentList @('/PID',[string]$script:activeProcess.Id,'/T','/F') -WindowStyle Hidden -Wait -ErrorAction Stop|Out-Null}catch{try{Stop-Process -Id $script:activeProcess.Id -Force -ErrorAction SilentlyContinue}catch{}}}
    else{try{Stop-Process -Id $script:activeProcess.Id -Force -ErrorAction SilentlyContinue}catch{}}
    Add-TwLogText 'Abbruch wird ausgeführt …'
    Update-TwButtons
}
function Invoke-TwTick {
    # Timer: Laufbalken, neue Protokollzeilen, Rückfragen des Workers, Ende des Workers.
    $tw=$script:Tw
    if(-not $tw -or $tw.Form.IsDisposed){return}
    if($tw.State -in 'run','question' -and $tw.Bar -and -not $tw.Bar.IsDisposed){$tw.Phase=($tw.Phase+0.012)%1.0;if($tw.RunPanel.Visible){$tw.Bar.Invalidate()}}
    $tw.TickCount++
    if($tw.TickCount%6 -ne 0 -or $tw.State -notin 'run','question'){return}
    Add-TwLogText (Read-TwLogIncrement)
    if($tw.State -eq 'run' -and $tw.QuestionDir){
        $questionFile=Join-Path $tw.QuestionDir 'frage.json'
        if(Test-Path -LiteralPath $questionFile -PathType Leaf){
            $question=$null
            try{$question=[IO.File]::ReadAllText($questionFile,[Text.Encoding]::UTF8) | ConvertFrom-Json;Remove-Item -LiteralPath $questionFile -Force}catch{$question=$null}
            if($question){Show-TwQuestion $question;return}
        }
    }
    if($script:activeProcess -and $script:activeProcess.HasExited){
        Add-TwLogText (Read-TwLogIncrement)
        $exitCode=$script:activeProcess.ExitCode;if($null -eq $exitCode){$exitCode=1}
        $script:activeProcess.Dispose();$script:activeProcess=$null;$script:activeTask=$null
        Complete-TwRun -ExitCode ([int]$exitCode)
    }
}

# Kurznamen und sinnvolle Folgeaufgaben für die Ergebnisseite.
function Get-StickRecommendation {
    # Ergebnis der letzten Analyse (empfehlung.json) oder $null.
    $recFile=Join-Path $script:SessionDir 'empfehlung.json'
    if(-not (Test-Path -LiteralPath $recFile -PathType Leaf)){return $null}
    try{return ([IO.File]::ReadAllText($recFile,[Text.Encoding]::UTF8) | ConvertFrom-Json)}catch{return $null}
}
function Get-SessionDoneTaskIds {
    # Erfolgreich erledigte Aufgaben dieser Sitzung (optional erst nach einem Zeitpunkt, z. B. nach der Analyse).
    param([string]$After)
    $records=@(Get-SessionRecords | Where-Object {$_.Status -eq 'Erfolgreich'})
    if($After){$records=@($records | Where-Object {[string]$_.Start -gt $After})}
    return @($records | ForEach-Object {[string]$_.TaskId} | Select-Object -Unique)
}
function Get-StickFollowUps {
    param([string]$TaskId,[int]$ExitCode)
    $ids=New-Object 'System.Collections.Generic.List[string]'
    $rec=Get-StickRecommendation
    $doneAfter=@();if($rec -and $rec.Created){$doneAfter=@(Get-SessionDoneTaskIds -After ([string]$rec.Created))}
    $doneAll=@(Get-SessionDoneTaskIds)
    if($TaskId -eq 'Diagnose' -and $ExitCode -eq 0 -and $rec){
        if($rec.BackupFirst -and $doneAll -notcontains 'Backup'){$ids.Add('Backup')}
        foreach($r in @($rec.All)){if($r.TaskId -and -not $ids.Contains([string]$r.TaskId)){$ids.Add([string]$r.TaskId)}}
        if(-not @($rec.All).Count -and $rec.TaskId){$ids.Add([string]$rec.TaskId)}
    }elseif($TaskId -eq 'RemoveUpdate' -and $ExitCode -eq 0){
        # Erst neu starten und prüfen – keine weitere Aufgabe vorschlagen.
    }else{
        if($doneAll -notcontains 'Diagnose' -and $TaskId -ne 'Diagnose'){$ids.Add('Diagnose')}
        if($rec){foreach($r in @($rec.All)){if($r.TaskId -and $doneAfter -notcontains [string]$r.TaskId -and -not $ids.Contains([string]$r.TaskId)){$ids.Add([string]$r.TaskId)}}}
    }
    $result=@($ids | Where-Object {$_ -ne $TaskId -and $doneAfter -notcontains $_ -and (Get-StickTask $_)})
    if($script:updateRemovalCompleted){$result=@($result | Where-Object {$_ -ne 'OfflineRepair'})}
    $result=@($result | Select-Object -First 3)
    if($result.Count -lt 3 -and @(Get-SessionRecords).Count){$result+='Report'}
    return $result
}
function New-TwResultBox {
    param([string[]]$FollowUps)
    $tw=$script:Tw
    Clear-TwContent
    $panel=$tw.Content;$panel.AutoScroll=$false;$panel.AutoScrollPosition=[Drawing.Point]::new(0,0)
    if($tw.RunPanel){$tw.RunPanel.Visible=$false};$panel.Visible=$true
    $width=$panel.ClientSize.Width-(Get-TwPx 2)
    $reserve=if(@($FollowUps).Count){Get-TwPx 54}else{0}
    $rowY=[double]($panel.ClientSize.Height/$tw.Scale)-42
    $box=[Windows.Forms.RichTextBox]::new();$box.ReadOnly=$true;$box.BorderStyle='None';$box.BackColor=[Drawing.Color]::White;$box.ForeColor=Get-TwColor 'Text'
    $box.Font=Get-TwFont 10;$box.ScrollBars='Vertical';$box.DetectUrls=$false;$box.Location=[Drawing.Point]::new(0,0);$box.Size=[Drawing.Size]::new($width,$panel.ClientSize.Height-(Get-TwPx 2)-$reserve)
    $panel.Controls.Add($box)
    if(@($FollowUps).Count){
        $caption=New-TwLabel -Parent $panel -X 0 -Y $rowY -Width 112 -Height 40 -Size 9.5 -Color 'Muted'
        $caption.Text='Als Nächstes:';$caption.TextAlign='MiddleLeft'
        $x=112
        for($i=0;$i -lt @($FollowUps).Count;$i++){
            $id=@($FollowUps)[$i]
            $label=switch($id){'Report'{'Abschlussbericht'}'OpenReport'{'Bericht öffnen'}default{(Get-StickTask $id).Short}}
            $button=New-TwButton -Parent $panel -Name ('tw_follow'+$i) -Text $label -Style $(if($id -in 'Report','OpenReport'){'green'}else{'blue'}) -X $x -Y $rowY -Width 172 -Height 40 -FontSize 9.5
            $script:TwButtons[$button.Name].TaskId=$id
            $button.Add_Click({
                $id=[string]$script:TwButtons[$this.Name].TaskId
                # "Bericht öffnen" bleibt im Fenster (z. B. Browser versehentlich geschlossen).
                if($id -eq 'OpenReport'){if(-not (Open-ReportFile -Path ([string]$script:Tw.Data.File))){$script:Tw.ErrorLabel.Text='Kein Browser gefunden – Datei bitte von Hand öffnen.'};return}
                $script:Tw.NextTask=$id;$script:Tw.Form.Close()
            })
            $x+=178
        }
    }
    return $box
}
function Add-TwResultLine {
    param([Windows.Forms.RichTextBox]$Box,[string]$Text,[string]$Color='Text',[bool]$Bold=$false)
    $Box.SelectionStart=$Box.TextLength;$Box.SelectionLength=0;$Box.SelectionColor=Get-TwColor $Color
    $Box.SelectionFont=if($Bold){Get-TwFont 11 'Regular' 'Segoe UI Semibold'}else{Get-TwFont 10}
    $Box.AppendText($Text+"`n")
}
function Format-TwDuration {
    param([TimeSpan]$Duration)
    if($Duration.TotalHours -ge 1){return ('{0} h {1:00} min' -f [int][Math]::Floor($Duration.TotalHours),$Duration.Minutes)}
    if($Duration.TotalMinutes -ge 1){return ('{0} min {1:00} s' -f [int][Math]::Floor($Duration.TotalMinutes),$Duration.Seconds)}
    return ('{0} s' -f [int]$Duration.TotalSeconds)
}
function Complete-TwRun {
    # Ergebnis im selben Fenster: Status, Eckdaten des Sitzungsdatensatzes, Empfehlungen, Folge-Knöpfe.
    param([int]$ExitCode)
    $tw=$script:Tw
    $runStart=$tw.RunStarted.AddSeconds(-2).ToString('yyyy-MM-dd HH:mm:ss',[Globalization.CultureInfo]::InvariantCulture)
    $record=@(Get-SessionRecords | Where-Object {$_.TaskId -eq $tw.TaskId -and [string]$_.Start -ge $runStart}) | Select-Object -Last 1
    if($script:cancelRequested){$status='Abgebrochen';$ExitCode=2}
    elseif($ExitCode -eq 0){$status='Abgeschlossen';if($tw.TaskId -eq 'RemoveUpdate'){$script:updateRemovalCompleted=$true}}
    elseif($ExitCode -eq 2){$status='Abgebrochen – nichts geändert'}
    else{$status="Mit Fehler beendet (Code $ExitCode)"}
    $hint=@($record.Details | Where-Object {$_.Value -cmatch '^(Hinweis|FEHLER|WARNUNG)'}).Count -gt 0
    if($ExitCode -eq 0 -and $hint){$status='Abgeschlossen mit Hinweis'}
    $tw.State='done';$tw.Failed=($ExitCode -ne 0 -and $ExitCode -ne 2);$tw.Warned=($ExitCode -eq 2 -or $hint)
    $tw.RunSub='erledigt';$tw.DoneSub=$status
    $visit=Get-CurrentVisit;$tw.LogPath=if($visit){$visit.LogDir}else{$null}
    $tw.TitleLabel.Text=$status
    $tw.TitleLabel.ForeColor=if($tw.Failed){Get-TwColor 'Red'}elseif($tw.Warned){Get-TwColor 'Orange'}else{Get-TwColor 'Green'}
    Set-TwPageText ('Dauer {0}{1}.' -f (Format-TwDuration ((Get-Date)-$tw.RunStarted)),$(if($tw.LogPath){" – Protokolle: $($tw.LogPath)"}else{''}))
    $follow=@(Get-StickFollowUps -TaskId $tw.TaskId -ExitCode $ExitCode)
    $box=New-TwResultBox -FollowUps $follow
    if($record -and $record.Message){Add-TwResultLine $box ([string]$record.Message) $(if($tw.Failed){'Red'}else{'Orange'});Add-TwResultLine $box ''}
    elseif($tw.Failed){Add-TwResultLine $box 'Die Aufgabe wurde mit einem Fehler beendet. Details stehen im Protokoll.' 'Red';Add-TwResultLine $box ''}
    if($tw.TaskId -eq 'RemoveUpdate' -and $ExitCode -eq 0){Add-TwResultLine $box 'Jetzt den PC neu starten und prüfen, ob Windows startet – erst danach weitere Reparaturen.' 'Blue' $true;Add-TwResultLine $box ''}
    if($tw.TaskId -eq 'Diagnose' -and $ExitCode -eq 0){
        $rec=Get-StickRecommendation
        if($rec -and @($rec.All).Count){
            Add-TwResultLine $box 'Empfohlene nächste Schritte' 'Text' $true
            $n=0;foreach($r in @($rec.All)){$n++;if($n -gt 6){break};Add-TwResultLine $box ('{0}. {1}{2}' -f $n,$r.Title,$(if($r.TaskId){''}else{'  (manuell)'})) 'Blue';Add-TwResultLine $box ('    '+(([string]$r.Reason) -replace "`r?`n\s*",' · ')) 'Muted'}
            if($rec.BackupFirst){Add-TwResultLine $box 'Vor Änderungen am System zuerst „Kundendaten sichern“.' 'Orange'}
            Add-TwResultLine $box ''
        }
    }
    $details=@($record.Details | Where-Object {$_ -and $_.Name})
    if($details.Count){
        Add-TwResultLine $box 'Ergebnis' 'Text' $true
        foreach($d in $details){$v=[string]$d.Value;Add-TwResultLine $box ('• {0}: {1}' -f $d.Name,$v) $(if($v -cmatch '^FEHLER'){'Red'}elseif($v -cmatch '^(Hinweis|WARNUNG)'){'Orange'}else{'Text'})}
        Add-TwResultLine $box ''
    }
    $plain=@($record.Plain | Where-Object {$_})
    if($plain.Count){Add-TwResultLine $box 'Festgestellt (für den Kunden)' 'Text' $true;foreach($p in $plain){Add-TwResultLine $box ('• '+$p)};Add-TwResultLine $box ''}
    if(-not $details.Count -and -not $plain.Count -and -not ($record -and $record.Message)){Add-TwResultLine $box $(if($ExitCode -eq 0){'Keine Auffälligkeiten.'}else{'Details im Protokoll (Knopf "Protokolle öffnen").'}) 'Muted'}
    $box.SelectionStart=0;$box.ScrollToCaret()
    if($script:mainStatus){$script:mainStatus.Text=('{0}: {1}' -f $tw.Title,$status)}
    Update-TwNav;Update-TwButtons
    if($tw.Form.WindowState -eq 'Minimized'){$tw.Form.WindowState='Normal'}
    $tw.Form.Activate()
}

function Open-StickTaskWindow {
    # Aufgabenfenster (modal). Rückgabe: Kennung der per Folge-Knopf gewählten nächsten Aufgabe ('Report' = Abschlussbericht) oder $null.
    # Mit -Wizard: lokaler Assistent ohne Worker (Kundenabfrage, Abschlussbericht, Rückfragen des Hauptmenüs).
    # Wizard = @{Title; Subtitle; IntroPage (optional); Start (ohne IntroPage); Next (Knopf auf der IntroPage); StartText;
    #            IntroNav; RunNav; DoneNav; Data (Hashtable, bleibt beim Aufrufer lesbar); DefaultResult}. Rückgabe dann: $tw.Result.
    param([Parameter(Mandatory=$true)][string]$TaskId,[Windows.Forms.Form]$Owner,[hashtable]$Wizard)
    if($Wizard){$task=[pscustomobject]@{TaskId=$TaskId;Label=[string]$Wizard.Title;Description=[string]$Wizard.Subtitle;Kind='blue'};$intro=$null}
    else{$task=Get-StickTask $TaskId;if(-not $task){return $null};$intro=Get-StickTaskIntro $TaskId}
    $scale=Get-FitScale -DesignWidth 1000 -DesignHeight 680 -MaxScale $script:DialogScale -Fill 0.92
    $script:Tw=@{TaskId=$TaskId;Title=$task.Label;State='intro';Scale=$scale;NavLabels=(New-Object 'System.Collections.Generic.List[object]');Answers=(New-Object 'System.Collections.Generic.List[object]');Phase=0.0;RunSub='';DoneSub='';Failed=$false;Warned=$false;LogPath=$null;RunStarted=(Get-Date);TickCount=0;NextTask=$null;Killing=$false
        Wizard=$Wizard;Data=$(if($Wizard){$Wizard.Data}else{$null});Result=$(if($Wizard){$Wizard.DefaultResult}else{$null});OpenLabel=$null;TextBox=$null
        IntroNav=$(if($Wizard){$Wizard.IntroNav}else{'Vorbereitung'});RunNav=$(if($Wizard){$Wizard.RunNav}else{'Ausführen'});DoneNav=$(if($Wizard){$Wizard.DoneNav}else{'Ergebnis'})}
    $tw=$script:Tw
    if(-not $script:TwMeasure){$script:TwMeasureBitmap=[Drawing.Bitmap]::new(4,4);$script:TwMeasure=[Drawing.Graphics]::FromImage($script:TwMeasureBitmap)}
    $form=[Windows.Forms.Form]::new();$tw.Form=$form
    $form.Text=if($task.Label -like 'WinLiveStick*'){$task.Label}else{'WinLiveStick – {0}' -f $task.Label};$form.FormBorderStyle='FixedSingle';$form.MaximizeBox=$false;$form.MinimizeBox=$true;$form.ShowInTaskbar=$true
    $form.AutoScaleMode=[Windows.Forms.AutoScaleMode]::None;$form.ClientSize=[Drawing.Size]::new((Get-TwPx 1000),(Get-TwPx 680));$form.BackColor=Get-TwColor '#E6EEF7';$form.KeyPreview=$true
    if($Owner -and $Owner.Icon){$form.Icon=$Owner.Icon}
    $tw.Background=New-TwBackground -Width $form.ClientSize.Width -Height $form.ClientSize.Height -Title $task.Label -Subtitle $task.Description
    $form.BackgroundImageLayout='None';$form.BackgroundImage=$tw.Background
    $tw.NavPanel=[Windows.Forms.Panel]::new();$tw.NavPanel.BackColor=[Drawing.Color]::White;$tw.NavPanel.Location=[Drawing.Point]::new((Get-TwPx 34),(Get-TwPx 150));$tw.NavPanel.Size=[Drawing.Size]::new((Get-TwPx 222),(Get-TwPx 500));$form.Controls.Add($tw.NavPanel)
    $tw.TitleLabel=New-TwLabel -Parent $form -X 308 -Y 126 -Width 644 -Height 34 -Size 15 -Font 'Segoe UI Semibold'
    $tw.TextLabel=New-TwLabel -Parent $form -X 308 -Y 164 -Width 644 -Height 40 -Size 10
    $tw.Content=[Windows.Forms.Panel]::new();$tw.Content.BackColor=[Drawing.Color]::White;$tw.Content.AutoScroll=$true;$tw.Content.Location=[Drawing.Point]::new((Get-TwPx 308),(Get-TwPx 214));$tw.Content.Size=[Drawing.Size]::new((Get-TwPx 646),(Get-TwPx 340));$form.Controls.Add($tw.Content)
    $tw.ErrorLabel=New-TwLabel -Parent $form -X 308 -Y 558 -Width 644 -Height 40 -Size 9.5 -Color 'Red'
    $tw.Cancel=New-TwButton -Parent $form -Name 'tw_cancel' -Text 'Abbrechen' -Style 'grey' -X 308 -Y 604 -Width 190
    $tw.Back=New-TwButton -Parent $form -Name 'tw_back' -Text 'Nein' -Style 'grey' -X 640 -Y 604 -Width 144
    $tw.Next=New-TwButton -Parent $form -Name 'tw_next' -Text 'Starten' -Style 'green' -X 796 -Y 604 -Width 156
    $tw.Cancel.Add_Click({Invoke-TwCancel})
    $tw.Back.Add_Click({Invoke-TwBack})
    $tw.Next.Add_Click({Invoke-TwNext})
    $form.Add_KeyDown({param($sender,$e)
        $t=$script:Tw;if(-not $t){return}
        if($e.KeyCode -eq 'Escape' -and $t.State -eq 'question'){$e.Handled=$true;if($t.Page.Kind -eq 'confirm'){Invoke-TwBack}else{Invoke-TwCancel}}
        elseif($e.KeyCode -eq 'Return' -and $t.State -eq 'question' -and $t.Page.Kind -ne 'text'){$e.Handled=$true;if($t.Page.Kind -eq 'confirm' -and $t.Page.DefaultNo){Invoke-TwBack}elseif($t.Next.Enabled){Invoke-TwNext}}
    })
    $tw.Timer=[Windows.Forms.Timer]::new();$tw.Timer.Interval=50
    $tw.Timer.Add_Tick({Invoke-TwTick})
    $form.Add_FormClosing({param($sender,$eventArgs)
        $t=$script:Tw
        # Solange der Worker läuft, bleibt das Fenster offen (Abbrechen geht über den Knopf).
        if($t -and $t.State -in 'run','question' -and $script:activeProcess -and -not $script:activeProcess.HasExited){$eventArgs.Cancel=$true;$t.ErrorLabel.Text='Die Aufgabe läuft noch – zum Beenden "Aufgabe abbrechen" verwenden.'}
    })
    $form.Add_FormClosed({$t=$script:Tw;if($t){$t.Timer.Stop();$t.Timer.Dispose();if($t.Background){$t.Background.Dispose()};$t.Log=$null}})
    $form.StartPosition='CenterScreen'
    if($Wizard){$page=$Wizard.IntroPage}
    else{$page=@{Kind='intro';Title='Vorbereitung';Nav='Vorbereitung';Text='Kurz prüfen, dann starten. Alle Rückfragen der Aufgabe erscheinen danach in diesem Fenster.';Items=@($intro.Rows);Error=$intro.Error}}
    $form.Add_Shown({
        $t=$script:Tw;$t.Timer.Start()
        if($t.IntroPage){Show-TwPage $t.IntroPage}else{$t.State='run';& $t.Wizard.Start}
    })
    $tw.IntroPage=$page
    try{if($Owner){[void]$form.ShowDialog($Owner)}else{[void]$form.ShowDialog()}}finally{$form.Dispose()}
    $next=if($Wizard){$tw.Result}else{$tw.NextTask}
    $script:Tw=$null
    return $next
}

# ---- Assistenten ohne Worker (Kundenabfrage, Abschlussbericht, Rückfragen des Hauptmenüs) ----------------
# Seiten-Rückrufe laufen später aus Ereignissen heraus: Daten nur über $script:Tw.Data, keine lokalen Variablen.
function Show-TwLocalPage {
    # Seite eines Assistenten zeigen; OnAnswer bekommt den Wert (Ja/Nein, Zeilenindex, Text). Abbrechen schließt das Fenster.
    param([hashtable]$Page,[scriptblock]$OnAnswer)
    $tw=$script:Tw
    $Page.Local=$true;$Page.Id='local';$Page.OnAnswer=$OnAnswer
    if($null -eq $Page.Items){$Page.Items=@()}
    if(-not $Page.Nav){$Page.Nav=$Page.Title}
    if($Page.Kind -eq 'choice' -and $null -eq $Page.Selected){$Page.Selected=0}
    $tw.State='question';$tw.Form.UseWaitCursor=$false
    Show-TwPage $Page
    if($Page.Kind -eq 'confirm'){if($Page.DefaultNo){$tw.Form.AcceptButton=$null;[void]$tw.Back.Focus()}else{[void]$tw.Next.Focus()}}
}
function Show-TwBusy {
    # Kurzer Arbeitsschritt im GUI-Prozess (z. B. Bericht erstellen): Hinweis zeigen, Knöpfe sperren.
    param([string]$Title,[string]$Text)
    $tw=$script:Tw
    $tw.State='run';$tw.Page=$null;$tw.RunSub='läuft';$tw.ErrorLabel.Text=''
    $tw.TitleLabel.Text=$Title;$tw.TitleLabel.ForeColor=Get-TwColor 'Text'
    Set-TwPageText $Text;Clear-TwContent
    $tw.Form.UseWaitCursor=$true
    Update-TwNav;Update-TwButtons;$tw.Form.Refresh();[Windows.Forms.Application]::DoEvents()
}
function Complete-TwWizard {
    # Ergebnisseite eines Assistenten. Lines = @(@{Text;Color;Bold}), FollowUps wie bei den Aufgaben (+ 'OpenReport').
    param([string]$Status,[string]$Text,[string]$Tone='ok',[object[]]$Lines=@(),[string[]]$FollowUps=@())
    $tw=$script:Tw
    $tw.State='done';$tw.Page=$null;$tw.Failed=($Tone -eq 'error');$tw.Warned=($Tone -eq 'warn');$tw.Form.UseWaitCursor=$false
    $tw.RunSub='erledigt';$tw.DoneSub=$Status
    $tw.TitleLabel.Text=$Status
    $tw.TitleLabel.ForeColor=if($tw.Failed){Get-TwColor 'Red'}elseif($tw.Warned){Get-TwColor 'Orange'}else{Get-TwColor 'Green'}
    Set-TwPageText $Text
    $box=New-TwResultBox -FollowUps $FollowUps
    foreach($l in $Lines){Add-TwResultLine $box ([string]$l.Text) $(if($l.Color){[string]$l.Color}else{'Text'}) ([bool]$l.Bold)}
    $box.SelectionStart=0;$box.ScrollToCaret()
    Update-TwNav;Update-TwButtons
}
function Show-TwChoiceDialog {
    # Auswahl im Stil der Aufgabenfenster (statt MessageBox). Rückgabe: Zeilenindex oder -1 (abgebrochen/geschlossen).
    param([Windows.Forms.Form]$Owner,[string]$Title,[string]$Subtitle,[string]$Question,[string]$Text,[string]$Nav,[object[]]$Items,[int]$Default=0,[string]$NextText='Weiter',[string]$CancelText='Abbrechen')
    $page=@{Kind='choice';Title=$Question;Nav=$Nav;Text=$Text;Items=@($Items);Selected=$Default;NextText=$NextText;CancelText=$CancelText}
    $wizard=@{Title=$Title;Subtitle=$Subtitle;IntroNav=$null;RunNav=$null;DoneNav=$null;DefaultResult=-1;Data=@{Page=$page}
        Start={Show-TwLocalPage $script:Tw.Data.Page {param($v) $script:Tw.Result=[int]$v;$script:Tw.Form.Close()}}}
    return [int](Open-StickTaskWindow -TaskId 'Choice' -Owner $Owner -Wizard $wizard)
}

# Kundenabfrage: offener Termin (nach PE-Neustart) -> Kundenname (Vorschläge bekannter Kunden) -> ggf. "Kunde vorhanden" -> Termin anlegen.
function Select-CustomerVisit {
    param([Windows.Forms.Form]$Owner,$Offer)
    if($Offer -is [string]){$Offer=$null}
    $data=@{Offer=$Offer;Name='';Folder='';Visit=$null;Decided=$false}
    $wizard=@{Title='Kunde';Subtitle='Kunde für dieses Gerät – alle Berichte und Protokolle landen auf dem Stick unter Berichte-Logs.';IntroNav=$null;RunNav=$null;DoneNav=$null;DefaultResult=$null;Data=$data
        Start={if($script:Tw.Data.Offer){Show-CustomerOfferPage}else{Show-CustomerNamePage}}}
    [void](Open-StickTaskWindow -TaskId 'Customer' -Owner $Owner -Wizard $wizard)
    if($data.Visit){return $data.Visit}
    # Fenster geschlossen: offenen Termin nie stillschweigend verwerfen; sonst wie früher "Ohne Kundenname".
    if($Offer -and -not $data.Decided -and (Resume-PersistentSession $Offer)){return (Get-CurrentVisit)}
    return (New-CustomerVisit -Customer 'Ohne Kundenname' -Folder (ConvertTo-FolderName 'Ohne Kundenname'))
}
function Show-CustomerOfferPage {
    $o=$script:Tw.Data.Offer;$v=$o.Visit
    $who=if($v){'{0}{1}' -f $v.Customer,$(if($v.Device){' · '+$v.Device}else{''})}else{'Kunde unbekannt'}
    $records=@($o.Records)
    $tasks=if($records.Count){(@($records | Select-Object -Last 4 | ForEach-Object {'{0:dd.MM. HH:mm} {1} ({2})' -f (ConvertTo-ReportDate $_.Start),$_.Title,$_.Status})) -join ' · '}else{'noch keine Aufgaben ohne Bericht'}
    $started=if($v -and $v.Started){'begonnen {0} · ' -f $v.Started}else{''}
    $items=@(
        @{Title=('Weiter mit Kunde {0}' -f $who);Sub=($started+$tasks);Short='fortsetzen';Badge='empfohlen';BadgeKind='green'},
        @{Title='Neuen Kunden anlegen';Sub='Die bisherigen Aufgaben werden abgelegt (Berichte-Logs\_Sitzung\Erledigt) und kommen in keinen Abschlussbericht mehr.';Short='neuer Kunde';Tone='warn'}
    )
    Show-TwLocalPage @{Kind='choice';Title='Kunde vom letzten Start';Nav='Letzter Kunde';Text='Beim letzten Start des Live-Sticks wurde für diesen Kunden noch kein Abschlussbericht erstellt (z. B. Neustart nach einer Update-Entfernung). Weitermachen = gleicher Kunde und Ordner, die bisherigen Aufgaben kommen mit in den Abschlussbericht.';Items=$items;Selected=0;NextText='Weiter';CancelText='Schließen'} {param($index)
        $d=$script:Tw.Data;$d.Decided=$true
        if([int]$index -eq 0){
            if(Resume-PersistentSession $d.Offer){$d.Visit=Get-CurrentVisit;$script:Tw.Result=$d.Visit;$script:Tw.Form.Close();return}
            Show-CustomerNamePage;return
        }
        Move-PersistentSessionToArchive 'nicht_fortgesetzt' -Visit
        Show-CustomerNamePage
    }
}
function Show-CustomerNamePage {
    param([string]$ErrorText)
    $items=@()
    foreach($c in @(Get-RecentCustomers | Select-Object -First 5)){
        $sub=if($c.Last -match '^(\d{4})-(\d{2})-(\d{2})_(\d{2})-(\d{2})\s*(.*)$'){'zuletzt {2}.{1}.{0} {3}:{4} Uhr{5}' -f $Matches[1],$Matches[2],$Matches[3],$Matches[4],$Matches[5],$(if($Matches[6]){' · '+$Matches[6]}else{''})}elseif($c.Last){'zuletzt '+$c.Last}else{'noch nichts abgelegt'}
        $items+=@{Title=[string]$c.Name;Sub=$sub;Value=[string]$c.Name;Badge=('{0}x bearbeitet' -f $c.Count)}
    }
    $text=if($items.Count){'Name oder Auftragsnummer für dieses Gerät. Bekannte Kunden unten anklicken (Doppelklick übernimmt sofort).'}else{'Name oder Auftragsnummer für dieses Gerät.'}
    Show-TwLocalPage @{Kind='text';Title='Kunde';Nav='Kunde';Text=$text;Value=[string]$script:Tw.Data.Name;MaxLength=80;Items=$items;Error=$ErrorText;NextText='Weiter'
        Hint='Ablage: Berichte-Logs\<Kunde>\<Datum Uhrzeit Computername>. Leer lassen = "Ohne Kundenname".'} {param($value)
        $d=$script:Tw.Data
        $name=([string]$value).Trim();if(-not $name){$name='Ohne Kundenname'};$d.Name=$name
        $folder=ConvertTo-FolderName $name
        if(-not $folder){Show-CustomerNamePage -ErrorText 'Bitte einen gültigen Namen eingeben (Buchstaben/Zahlen).';return}
        $d.Folder=$folder
        # Aus den Vorschlägen gewählt = bewusst übernommen, sonst bei vorhandenem Ordner nachfragen (gleichnamiger anderer Kunde?).
        $picked=($script:Tw.LastPage -and [string]$script:Tw.LastPage.Picked -eq $name)
        if(-not $picked -and (Test-Path -LiteralPath (Join-Path (Get-ReportsBase).Base $folder) -PathType Container)){Show-CustomerExistsPage;return}
        Complete-CustomerVisit
    }
}
function Show-CustomerExistsPage {
    $d=$script:Tw.Data
    $visits=@(Get-ChildItem -LiteralPath (Join-Path (Get-ReportsBase).Base $d.Folder) -Directory -ErrorAction SilentlyContinue | Sort-Object Name)
    $last=if($visits.Count){$visits[-1].Name}else{'–'}
    if($last -match '^(\d{4})-(\d{2})-(\d{2})_(\d{2})-(\d{2})\s*(.*)$'){$last='{2}.{1}.{0} {3}:{4} Uhr{5}' -f $Matches[1],$Matches[2],$Matches[3],$Matches[4],$Matches[5],$(if($Matches[6]){' · '+$Matches[6]}else{''})}
    $text="Den Kunden '{0}' gibt es bereits ({1}x bearbeitet, zuletzt: {2}).`r`n`r`nÜbernehmen = neue Ablage im vorhandenen Kundenordner.`r`nAnderer Name = zurück zur Eingabe (z. B. bei einem gleichnamigen anderen Kunden)." -f $d.Folder,$visits.Count,$last
    Show-TwLocalPage @{Kind='confirm';Title='Kunde bereits vorhanden';Nav='Vorhanden';Text=$text;YesText='Übernehmen';NoText='Anderer Name'} {param($yes)
        if($yes){Complete-CustomerVisit}else{$script:Tw.Data.Name='';Show-CustomerNamePage}
    }
}
function Complete-CustomerVisit {
    $tw=$script:Tw;$d=$tw.Data
    Show-TwBusy -Title 'Kunde wird angelegt …' -Text 'Computername des Kunden-Windows wird ermittelt und der Ablageordner angelegt.'
    try{$d.Visit=New-CustomerVisit -Customer $d.Name -Folder $d.Folder}
    catch{Show-CustomerNamePage -ErrorText ('Der Ablageordner konnte nicht angelegt werden: '+$_.Exception.Message);return}
    $tw.Form.UseWaitCursor=$false;$tw.Result=$d.Visit;$tw.Form.Close()
}

# Abschlussbericht: Übersicht der Aufgaben -> Kunde -> Bemerkung -> erstellen und im Browser öffnen.
function Invoke-ReportDialog {
    # $true = Bericht erstellt (oder nichts zu berichten), $false = abgebrochen/fehlgeschlagen.
    param([Windows.Forms.Form]$Owner)
    $records=@(Get-SessionRecords)
    $default=[string](@($records | Where-Object {$_.Customer}) | Select-Object -Last 1 | ForEach-Object Customer)
    $visit=Get-CurrentVisit;if($visit){$default=$visit.Customer}
    $rows=@()
    foreach($r in $records){
        $badge=[string]$r.Status;$kind=''
        switch([string]$r.Status){'Erfolgreich'{$badge='erfolgreich';$kind='green'}'Abgebrochen'{$badge='abgebrochen';$kind='orange'}'Fehler'{$badge='nicht erfolgreich';$kind='red'}}
        if($r.Status -eq 'Erfolgreich' -and @($r.Details | Where-Object {$_ -and [string]$_.Value -cmatch '^Hinweis'}).Count){$badge='mit Hinweis';$kind='orange'}
        $parts=@()
        if($r.Message){$parts+=[string]$r.Message}
        $parts+=@($r.Details | Where-Object {$_ -and $_.Name -and $_.Name -ne 'Empfehlung'} | Select-Object -First 2 | ForEach-Object {'{0}: {1}' -f $_.Name,$_.Value})
        $sub=('{0:dd.MM. HH:mm} Uhr' -f (ConvertTo-ReportDate $r.Start))
        if($parts.Count){$sub+=' · '+(($parts -join ' · ') -replace '\s+',' ')}
        if($sub.Length -gt 230){$sub=$sub.Substring(0,227)+' …'}
        $rows+=@{Title=$(if($r.TaskId -eq 'Diagnose'){'Fehleranalyse (Startproblem)'}else{[string]$r.Title});Sub=$sub;Badge=$badge;BadgeKind=$kind}
    }
    $target=if($visit){$visit.ReportDir}else{'Berichte-Logs\Ohne_Termin'}
    $introText=if($records.Count){'{0} Aufgabe(n) kommen in den Bericht. Ablage: {1}' -f $records.Count,$target}else{''}
    $intro=@{Kind='intro';Title='Aufgaben dieser Sitzung';Nav='Übersicht';Text=$introText;Items=$rows;Error=$(if($records.Count){$null}else{'In dieser Sitzung wurde noch keine Aufgabe ausgeführt – es gibt nichts zu berichten.'})}
    $wizard=@{Title='Bericht erstellen';Subtitle='Einzelbericht dieser Sitzung (Kunde + Technik) oder Abschlussbericht für den Kunden (alle Sitzungen).';IntroPage=$intro;StartText='Weiter'
        IntroNav='Übersicht';RunNav='Bericht erstellen';DoneNav='Ergebnis';DefaultResult=(-not $records.Count);Data=@{Customer=$default;Remark='';File=$null}
        Next={Show-ReportKindPage}}
    return [bool](Open-StickTaskWindow -TaskId 'Report' -Owner $Owner -Wizard $wizard)
}
function Show-ReportKindPage {
    # Einzelbericht (nur diese Sitzung, mit Technikerteil) oder Abschlussbericht (alle Sitzungen des Kunden, nur Kundenteil).
    $visit=Get-CurrentVisit
    $items=@(
        @{Title='Einzelbericht (diese Sitzung)';Sub='Kundenseite + Technikerteil dieser Sitzung, Ablage im Sitzungsordner.';Short='Einzelbericht'},
        @{Title='Abschlussbericht für den Kunden';Sub=$(if($visit){'Alle Sitzungen (Service-Stick und Service-Kit) chronologisch, nur Kundenteil – ein Bericht zum Ausdrucken.'}else{'Erst möglich, wenn ein Kunde festgelegt ist.'});Short='Abschlussbericht';Disabled=(-not $visit)}
    )
    Show-TwLocalPage @{Kind='choice';Title='Welcher Bericht?';Nav='Berichtsart';Text='Jede Sitzung hat ihren Einzelbericht. Der Abschlussbericht fasst alle Sitzungen des Kunden zusammen; gleicher Fall = derselbe Bericht wird fortgeschrieben.';Items=$items;Selected=0;NextText='Weiter'} {param($index)
        if([int]$index -eq 1){Show-FinalScopePage}else{Show-ReportCustomerPage}
    }
}
function Show-FinalScopePage {
    $d=$script:Tw.Data;$visit=Get-CurrentVisit
    $d.CustomerDir=Split-Path -Parent $visit.VisitDir
    $all=@(Get-FinalSessions $d.CustomerDir);$case=@(Get-FinalCaseSessions $all)
    if(-not $all.Count){Complete-TwWizard -Status 'Kein Abschlussbericht' -Tone 'warn' -Text 'Für diesen Kunden gibt es noch keine abgeschlossenen Aufgaben.';return}
    $desc={param($list) (@($list | ForEach-Object {'{0:dd.MM. HH:mm} {1}' -f $_.Started,$(if($_.Label -like 'Service-Stick*'){'Stick'}elseif($_.Label -like 'System*'){'Kit'}else{'Stick+Kit'})})) -join ' · '}
    $d.FinalAll=$all;$d.FinalCase=$case
    $items=@(
        @{Title=('Aktueller Fall ({0} Sitzung(en))' -f $case.Count);Sub=(& $desc $case);Short='aktueller Fall';Badge='empfohlen';BadgeKind='green'},
        @{Title=('Alle Sitzungen des Kunden ({0})' -f $all.Count);Sub=('ab {0:dd.MM.yyyy}' -f $all[0].Started);Short='alle Sitzungen';Disabled=($all.Count -le $case.Count)}
    )
    Show-TwLocalPage @{Kind='choice';Title='Welche Sitzungen?';Nav='Umfang';Text=('Kunde {0}. Aktueller Fall = Sitzungen ohne Pause von mehr als 14 Tagen.' -f $visit.Customer);Items=$items;Selected=0;NextText='Weiter'} {param($index)
        $d=$script:Tw.Data;$d.FinalSessions=if([int]$index -eq 1){$d.FinalAll}else{$d.FinalCase};Show-FinalRemarkPage
    }
}
function Show-FinalRemarkPage {
    Show-TwLocalPage @{Kind='text';Multiline=$true;Title='Bemerkung für den Kunden';Nav='Bemerkung';Text='Optional – erscheint im Abschlussbericht unter "Bemerkung". Leer lassen, wenn keine.';Value=[string]$script:Tw.Data.Remark;NextText='Abschlussbericht erstellen';NextStyle='green'} {param($value)
        $script:Tw.Data.Remark=([string]$value).Trim();Invoke-FinalReportBuild
    }
}
function Invoke-FinalReportBuild {
    $tw=$script:Tw;$d=$tw.Data;$visit=Get-CurrentVisit
    Show-TwBusy -Title 'Abschlussbericht wird erstellt …' -Text 'Alle Sitzungen des Kunden werden zusammengestellt (einige Sekunden).'
    $file=$null;$err=$null
    try{
        $logo='';$logoPath=Join-Path $script:ToolkitRoot 'Briefkopf.png';if(Test-Path -LiteralPath $logoPath -PathType Leaf){$logo=[Convert]::ToBase64String([IO.File]::ReadAllBytes($logoPath))}
        $header=@();$headFile=Join-Path $script:ToolkitRoot 'Bericht-Kopf.txt';if(Test-Path -LiteralPath $headFile -PathType Leaf){$header=@([IO.File]::ReadAllLines($headFile,[Text.Encoding]::UTF8))}
        $hwInfo=$null;try{$hwInfo=Get-ReportHardwareInfo}catch{}
        $sessions=@($d.FinalSessions)
        $html=New-FinalReportHtml -Customer $visit.Customer -Sessions $sessions -Hardware $hwInfo -ComputerName $(if($hwInfo){[string]$hwInfo.Computer}else{''}) -LogoBase64 $logo -HeaderLines $header -MadeWith ('WinLiveStick v{0}' -f $script:ToolkitVersion) -Remark $d.Remark
        $file=Get-FinalReportPath -CustomerDir $d.CustomerDir -Customer $visit.Customer -Sessions $sessions
        $existed=Test-Path -LiteralPath $file
        [IO.File]::WriteAllText($file,$html,[Text.UTF8Encoding]::new($true))
        try{[IO.File]::WriteAllText((Join-Path $script:SessionDir 'bericht_erstellt.txt'),[string]@(Get-SessionRecords).Count)}catch{}
        Move-PersistentSessionToArchive 'berichtet'
    }catch{$err=$_.Exception.Message;$file=$null}
    if(-not $file){Complete-TwWizard -Status 'Abschlussbericht nicht erstellt' -Tone 'error' -Text 'Der Abschlussbericht konnte nicht gespeichert werden.' -Lines @(@{Text=[string]$err;Color='Red'});return}
    $d.File=$file;$tw.Result=$true;$tw.LogPath=Split-Path -Parent $file;$tw.OpenLabel='Ordner öffnen'
    $opened=Open-ReportFile -Path $file
    $lines=@(@{Text=$(if($existed){'Fortgeschrieben'}else{'Gespeichert'});Bold=$true},@{Text=$file},@{Text=''},@{Text=('{0} Sitzung(en) · nur Kundenteil (Technik steht in den Einzelberichten)' -f @($d.FinalSessions).Count);Color='Muted'})
    if($opened){$lines+=@{Text='Der Bericht wurde im Browser geöffnet. Drucken mit Strg+P.';Color='Blue'}}
    Complete-TwWizard -Status 'Abschlussbericht erstellt' -Tone $(if($opened){'ok'}else{'warn'}) -Text 'Ein Bericht für den Kunden mit allen Sitzungen.' -Lines $lines -FollowUps @('OpenReport')
}function Show-ReportCustomerPage {
    Show-TwLocalPage @{Kind='text';Title='Kunde / Auftrag';Nav='Kunde';Text='So steht der Kunde oben im Bericht (Name oder Auftragsnummer).';Value=[string]$script:Tw.Data.Customer;MaxLength=80;NextText='Weiter'} {param($value)
        $name=([string]$value).Trim();if(-not $name){$name='Kunde'}
        $script:Tw.Data.Customer=$name;Show-ReportRemarkPage
    }
}
function Show-ReportRemarkPage {
    Show-TwLocalPage @{Kind='text';Multiline=$true;Title='Bemerkung für den Kunden';Nav='Bemerkung';Text='Optional – erscheint auf Seite 1 unter "Bemerkung". Leer lassen, wenn keine.';Value=[string]$script:Tw.Data.Remark;NextText='Bericht erstellen';NextStyle='green'
        Hint='Zeilenumbrüche werden übernommen. Befunde, durchgeführte Arbeiten und Empfehlungen stellt der Bericht selbst zusammen.'} {param($value)
        $script:Tw.Data.Remark=([string]$value).Trim();Invoke-ReportBuild
    }
}
function Invoke-ReportBuild {
    $tw=$script:Tw;$d=$tw.Data
    Show-TwBusy -Title 'Bericht wird erstellt …' -Text 'Hardware-Angaben, Befunde und Empfehlungen werden zusammengestellt (einige Sekunden).'
    $file=$null;$err=$null
    try{$file=New-SessionReport -Customer $d.Customer -Remark $d.Remark}catch{$err=$_.Exception.Message}
    if(-not $file){
        Complete-TwWizard -Status 'Bericht nicht erstellt' -Tone 'error' -Text 'Der Abschlussbericht konnte nicht gespeichert werden.' -Lines @(@{Text=$(if($err){$err}else{'Keine Aufgaben in dieser Sitzung.'});Color='Red'},@{Text=''},@{Text='Mit "Fertig" schließen und über "Abschlussbericht erstellen" erneut versuchen.';Color='Muted'})
        return
    }
    $d.File=$file;$tw.Result=$true;$tw.LogPath=Split-Path -Parent $file;$tw.OpenLabel='Ordner öffnen'
    $opened=Open-ReportFile -Path $file
    $lines=@(@{Text='Gespeichert';Bold=$true},@{Text=$file},@{Text=''})
    if($opened){$lines+=@{Text='Der Bericht wurde im Browser geöffnet. Drucken mit Strg+P – dort auch "Als PDF speichern".';Color='Blue'}}
    else{$lines+=@{Text='Kein Browser gefunden – die Datei bitte von Hand öffnen und drucken.';Color='Orange'}}
    $lines+=@{Text=''}
    $lines+=@{Text=('Kunde: {0} · {1} Aufgabe(n){2}' -f $d.Customer,@(Get-SessionRecords).Count,$(if($d.Remark){' · mit Bemerkung'}else{''}));Color='Muted'}
    Complete-TwWizard -Status 'Bericht erstellt' -Tone $(if($opened){'ok'}else{'warn'}) -Text 'Seite 1 ist für den Kunden, ab Seite 2 folgt der Technikerteil.' -Lines $lines -FollowUps @('OpenReport')
}

function Start-MenuTask {
    # Startet eine Menüaufgabe im Aufgabenfenster; Folge-Knöpfe öffnen die nächste Aufgabe bzw. den Abschlussbericht.
    param([string]$TaskId,[Windows.Forms.Form]$Form)
    $next=$TaskId
    while($next){
        if($next -eq 'Report'){[void](Invoke-ReportDialog -Owner $Form);break}
        $next=Open-StickTaskWindow -TaskId $next -Owner $Form
        Update-MainMenuState
    }
    Update-MainMenuState
}

function Update-MainMenuState {
    # Haken an erledigten Menüpunkten, Karte "Empfehlung", Kunde/Sitzung.
    if(-not $script:MainForm -or $script:MainForm.IsDisposed){return}
    $done=@(Get-SessionDoneTaskIds)
    foreach($id in @($script:MenuItemState.Keys)){$script:MenuItemState[$id].Done=($done -contains $id)}
    foreach($link in $script:taskLinks){$link.Invalidate()}
    $rec=Get-StickRecommendation
    $doneAfter=@();if($rec -and $rec.Created){$doneAfter=@(Get-SessionDoneTaskIds -After ([string]$rec.Created))}
    $nextId=$null;$script:RecBackupFirst=$false
    if(-not $rec){
        $script:RecLabel.Text='Noch keine Analyse in dieser Sitzung.'+"`r`n`r`n"+'Empfohlen als erster Schritt: „Startproblem analysieren“ – liest nur und schlägt die passende Aufgabe vor.'
        $nextId='Diagnose'
    }else{
        $lines=@();$n=0
        foreach($r in @($rec.All)){
            $n++;if($n -gt 4){break}
            $mark=if($r.TaskId -and $doneAfter -contains [string]$r.TaskId){[string][char]0x2713}else{"$n."}
            $lines+=('{0} {1}' -f $mark,$r.Title)
            if(-not $nextId -and $r.TaskId -and $doneAfter -notcontains [string]$r.TaskId -and -not ($r.TaskId -eq 'OfflineRepair' -and $script:updateRemovalCompleted)){$nextId=[string]$r.TaskId}
        }
        if($rec.BackupFirst -and $doneAfter -notcontains 'Backup' -and (@(Get-SessionDoneTaskIds) -notcontains 'Backup')){$lines+='Vorher empfohlen: Kundendaten sichern';if($nextId -and $nextId -ne 'Backup'){$script:RecBackupFirst=$true}}
        if(-not $lines.Count){$lines+='Die Analyse hat keinen eindeutigen Befund ergeben.'}
        $script:RecLabel.Text=($lines -join "`r`n")
    }
    $script:RecNextTask=$nextId
    $script:RecButton.Visible=[bool]$nextId
    if($nextId){$script:PillButtonState[$script:RecButton.Name].Text=('Starten: '+(Get-StickTask $nextId).Short);$script:RecButton.Invalidate()}
    & $script:UpdateCustomerLink
}

function Show-MainGui {
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    Enable-DpiAwareness
    [Windows.Forms.Application]::EnableVisualStyles()
    $script:DialogScale=Get-DisplayScale
    $form=[Windows.Forms.Form]::new();$script:MainForm=$form
    $form.Text="WinLiveStick v$($script:ToolkitVersion)"
    # Entwurfsgröße 1280x660 (96 dpi); vor dem Anzeigen wird alles einheitlich auf den Bildschirm skaliert.
    $form.StartPosition='CenterScreen';$form.FormBorderStyle='FixedSingle';$form.MaximizeBox=$false
    $form.ClientSize=[Drawing.Size]::new(1280,660);$form.Font=New-UiFont 'Segoe UI' 9;$form.BackColor=[Drawing.Color]::FromArgb(20,80,170)
    $iconPath=Join-Path $script:ToolkitRoot 'WinLive-Repair-Toolkit.ico';if(Test-Path -LiteralPath $iconPath){try{$form.Icon=[Drawing.Icon]::new($iconPath)}catch{}}
    $themePath=Join-Path $script:ToolkitRoot 'Theme WinLiveStick.png';$script:ThemeImage=$null
    if(Test-Path -LiteralPath $themePath -PathType Leaf){try{$script:ThemeImage=[Drawing.Image]::FromFile($themePath)}catch{$script:ThemeImage=$null}}
    Set-ControlDoubleBuffered $form
    $script:taskLinks=New-Object System.Collections.ArrayList;$script:activeProcess=$null;$script:activeTask=$null;$script:cancelRequested=$false;$script:updateRemovalCompleted=$false
    $script:MenuItemState=@{};$script:PillButtonState=@{}

    $version=[Windows.Forms.Label]::new();$version.Name='version';$version.Text='';$version.Location=[Drawing.Point]::new(40,118);$version.Size=[Drawing.Size]::new(108,24);$version.BackColor=[Drawing.Color]::Transparent;$version.Font=New-UiFont 'Segoe UI Semibold' 9
    $script:PillButtonState['version']=@{Style='glass';Icon='';Text=('Version {0}' -f $script:ToolkitVersion);Hover=$false}
    $version.Add_Paint({param($sender,$e) Invoke-PillButtonPaint -Control $sender -Graphics $e.Graphics});$form.Controls.Add($version)

    # Karten (müssen zum Hintergrundbild passen): Einträge ab Kartenoberkante+69, Höhe 31, Abstand 33, links +15.
    $groups=@(
        [pscustomobject]@{Left=416;Top=40;Width=414;Ids=@('Diagnose','Backup')},
        [pscustomobject]@{Left=416;Top=214;Width=414;Ids=@('RestorePoint','SystemRestore')},
        [pscustomobject]@{Left=850;Top=40;Width=400;Ids=@('RemoveUpdate','BootRepair','OfflineRepair','DisableDriver')}
    )
    foreach($group in $groups){
        $menuY=$group.Top+69
        foreach($id in $group.Ids){
            $task=Get-StickTask $id
            $script:MenuItemState[$id]=@{Hover=$false;Done=$false}
            $link=[Windows.Forms.Label]::new();$link.Text='';$link.Tag=$task;$link.Location=[Drawing.Point]::new($group.Left+15,$menuY);$link.Size=[Drawing.Size]::new($group.Width-30,31)
            $link.BackColor=[Drawing.Color]::Transparent;$link.Cursor=[Windows.Forms.Cursors]::Hand;$link.Font=New-UiFont 'Segoe UI Semibold' 11
            Set-ControlDoubleBuffered $link
            $link.Add_Paint({param($sender,$e) Invoke-MenuItemPaint -Control $sender -Graphics $e.Graphics})
            $link.Add_MouseEnter({$script:MenuItemState[$this.Tag.TaskId].Hover=$true;$this.Invalidate();$script:mainStatus.Text=$this.Tag.Description})
            $link.Add_MouseLeave({$script:MenuItemState[$this.Tag.TaskId].Hover=$false;$this.Invalidate();$script:mainStatus.Text=$script:mainStatusIdle})
            $link.Add_Click({$script:MenuItemState[$this.Tag.TaskId].Hover=$false;$this.Invalidate();Start-MenuTask -TaskId $this.Tag.TaskId -Form $script:MainForm})
            $form.Controls.Add($link);[void]$script:taskLinks.Add($link)
            $menuY+=33
        }
    }
    # Karte "Empfehlung": Ergebnis der letzten Analyse + Knopf für den nächsten offenen Schritt.
    $script:RecLabel=[Windows.Forms.Label]::new();$script:RecLabel.UseMnemonic=$false;$script:RecLabel.Location=[Drawing.Point]::new(868,345);$script:RecLabel.Size=[Drawing.Size]::new(366,95);$script:RecLabel.BackColor=[Drawing.Color]::Transparent;$script:RecLabel.ForeColor=[Drawing.Color]::White;$script:RecLabel.Font=New-UiFont 'Segoe UI Semibold' 10.5;$script:RecLabel.AutoEllipsis=$true;$form.Controls.Add($script:RecLabel)
    $script:RecButton=New-PillButton -Parent $form -Name 'btn_rec' -Text 'Starten' -Style 'green' -Icon 'play' -X 866 -Y 446 -Width 368 -Height 44
    $script:RecButton.Add_Click({
        if(-not $script:RecNextTask){return}
        $id=$script:RecNextTask
        if($script:RecBackupFirst -and (@(Get-SessionDoneTaskIds) -notcontains 'Backup')){$id='Backup'}
        Start-MenuTask -TaskId $id -Form $script:MainForm
    })
    # Kunde / Sitzung
    $script:CustomerValueLabel=[Windows.Forms.Label]::new();$script:CustomerValueLabel.UseMnemonic=$false;$script:CustomerValueLabel.Location=[Drawing.Point]::new(434,419);$script:CustomerValueLabel.Size=[Drawing.Size]::new(380,24);$script:CustomerValueLabel.BackColor=[Drawing.Color]::Transparent;$script:CustomerValueLabel.ForeColor=[Drawing.Color]::White;$script:CustomerValueLabel.Font=New-UiFont 'Segoe UI Semibold' 11;$script:CustomerValueLabel.AutoEllipsis=$true;$form.Controls.Add($script:CustomerValueLabel)
    $script:SessionValueLabel=[Windows.Forms.Label]::new();$script:SessionValueLabel.UseMnemonic=$false;$script:SessionValueLabel.Location=[Drawing.Point]::new(434,463);$script:SessionValueLabel.Size=[Drawing.Size]::new(380,24);$script:SessionValueLabel.BackColor=[Drawing.Color]::Transparent;$script:SessionValueLabel.ForeColor=[Drawing.Color]::White;$script:SessionValueLabel.Font=New-UiFont 'Segoe UI Semibold' 11;$form.Controls.Add($script:SessionValueLabel)
    $customerLink=[Windows.Forms.LinkLabel]::new();$script:customerLink=$customerLink;$customerLink.Location=[Drawing.Point]::new(612,402);$customerLink.Size=[Drawing.Size]::new(200,20);$customerLink.TextAlign='TopRight';$customerLink.LinkColor=[Drawing.Color]::FromArgb(159,240,196);$customerLink.ActiveLinkColor=[Drawing.Color]::White;$customerLink.VisitedLinkColor=[Drawing.Color]::FromArgb(159,240,196);$customerLink.LinkBehavior='AlwaysUnderline';$customerLink.BackColor=[Drawing.Color]::Transparent;$customerLink.Font=New-UiFont 'Segoe UI Semibold' 9.5;$customerLink.Text='Kunde festlegen';$form.Controls.Add($customerLink)
    $script:UpdateCustomerLink={
        $v=Get-CurrentVisit
        if($v){$script:CustomerValueLabel.Text=('{0}{1}' -f $v.Customer,$(if($v.Device){'  ·  '+$v.Device}));$script:customerLink.Text='Kunde wechseln'}
        else{$script:CustomerValueLabel.Text='noch nicht festgelegt';$script:customerLink.Text='Kunde festlegen'}
        $records=@(Get-SessionRecords)
        $since=if($v -and $v.Started){([string]$v.Started).Substring(11,5)}else{Get-Date -Format 'HH:mm'}
        $script:SessionValueLabel.Text=('{0} {1} erledigt  ·  seit {2} Uhr{3}' -f $records.Count,$(if($records.Count -eq 1){'Aufgabe'}else{'Aufgaben'}),$since,$(if(Test-SessionReportPending){'  ·  Bericht offen'}else{''}))
    }
    $customerLink.Add_LinkClicked({
        $v=Get-CurrentVisit
        if($v -and (Test-SessionReportPending)){
            $choice=Show-TwChoiceDialog -Owner $script:MainForm -Title 'Kunde wechseln' -Subtitle 'Nächstes Gerät bzw. neuer Kunde.' -Question 'Abschlussbericht fehlt noch' -Nav 'Bericht' -Text ("Für {0} wurde noch kein Abschlussbericht erstellt." -f $v.Customer) -Items @(
                @{Title='Jetzt Abschlussbericht erstellen';Sub='Danach wird der neue Kunde abgefragt.';Short='Bericht erstellen';Badge='empfohlen';BadgeKind='green'},
                @{Title='Ohne Bericht wechseln';Sub='Die bisherigen Aufgaben kommen in keinen Abschlussbericht mehr.';Short='ohne Bericht';Tone='warn'})
            if($choice -lt 0){return}
            if($choice -eq 0 -and -not (Invoke-ReportDialog -Owner $script:MainForm)){Update-MainMenuState;return}
        }
        Reset-SessionForNewCustomer
        $script:updateRemovalCompleted=$false
        [void](Select-CustomerVisit -Owner $script:MainForm);Update-MainMenuState
    })
    # Statuszeile und Fußleiste
    $status=[Windows.Forms.Label]::new();$script:mainStatus=$status;$script:mainStatusIdle='Bereit – Aufgabe wählen. Blauer Punkt = liest nur, oranger Punkt = ändert das Kunden-Windows.'
    $status.Text=$script:mainStatusIdle;$status.Location=[Drawing.Point]::new(40,528);$status.Size=[Drawing.Size]::new(1210,26);$status.BackColor=[Drawing.Color]::Transparent;$status.ForeColor=[Drawing.Color]::White;$status.Font=New-UiFont 'Segoe UI Semibold' 10;$status.TextAlign='MiddleLeft';$status.AutoEllipsis=$true;$form.Controls.Add($status)
    $report=New-PillButton -Parent $form -Name 'btn_report' -Text 'Abschlussbericht erstellen' -Style 'green' -Icon 'report' -X 850 -Y 572 -Width 250
    $report.Add_Click({[void](Invoke-ReportDialog -Owner $script:MainForm);Update-MainMenuState})
    $exit=New-PillButton -Parent $form -Name 'btn_exit' -Text 'Beenden' -Style 'grey' -Icon '' -X 1114 -Y 572 -Width 136
    $exit.Add_Click({$script:MainForm.Close()})
    $form.Add_FormClosing({param($sender,$eventArgs)
        if(Test-SessionReportPending){
            $choice=Show-TwChoiceDialog -Owner $sender -Title 'WinLiveStick beenden' -Subtitle 'Vor dem Beenden: Abschlussbericht für den Kunden.' -Question 'Abschlussbericht fehlt noch' -Nav 'Bericht' -Text 'Für die Aufgaben dieser Sitzung wurde noch kein Abschlussbericht erstellt.' -CancelText 'Nicht beenden' -Items @(
                @{Title='Abschlussbericht erstellen und beenden';Sub='Der Bericht wird gespeichert und im Browser geöffnet; danach wird das Programm beendet.';Short='Bericht erstellen';Badge='empfohlen';BadgeKind='green'},
                @{Title='Ohne Bericht beenden';Sub='Die Aufgaben bleiben auf dem Stick gespeichert und werden beim nächsten Start zum Weitermachen angeboten.';Short='ohne Bericht';Tone='warn'})
            if($choice -lt 0){$eventArgs.Cancel=$true}
            elseif($choice -eq 0){if(-not (Invoke-ReportDialog -Owner $sender)){$eventArgs.Cancel=$true;Update-MainMenuState}}
        }
    })
    $form.Add_FormClosed({if($script:ThemeImage){$script:ThemeImage.Dispose()};if($form.BackgroundImage -and $form.BackgroundImage -ne $script:ThemeImage){$form.BackgroundImage.Dispose()};if($form.Icon){$form.Icon.Dispose()}})
    if(-not ('WinLiveConsoleWindow' -as [type])){Add-Type -TypeDefinition 'using System; using System.Runtime.InteropServices; public static class WinLiveConsoleWindow { [DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow(); [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd,int nCmdShow); }'}
    $console=[WinLiveConsoleWindow]::GetConsoleWindow();if($console -ne [IntPtr]::Zero){[void][WinLiveConsoleWindow]::ShowWindow($console,0)}
    # Auf den Bildschirm skalieren; Hintergrund einmal passend vorberechnen (schnelles Neuzeichnen beim Überfahren).
    $scale=Get-FitScale -DesignWidth 1280 -DesignHeight 660 -MaxScale ([Math]::Max(1.0,$script:DialogScale)) -Fill 0.96
    Set-FormScale -Form $form -Factor $scale
    if($script:ThemeImage){
        $bitmap=[Drawing.Bitmap]::new($form.ClientSize.Width,$form.ClientSize.Height)
        $g=[Drawing.Graphics]::FromImage($bitmap);try{$g.InterpolationMode=[Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic;$g.DrawImage($script:ThemeImage,0,0,$form.ClientSize.Width,$form.ClientSize.Height)}finally{$g.Dispose()}
        $form.BackgroundImageLayout='None';$form.BackgroundImage=$bitmap
    }
    $form.Add_Shown({param($sender,$eventArgs)
        Update-MainMenuState
        $offer=Get-PersistentSessionOffer
        if(-not ($offer -is [string])){[void](Select-CustomerVisit -Owner $sender -Offer $offer)}
        Update-MainMenuState
        $clock=$null;try{$clock=Get-ClockWarning}catch{}
        if($clock){$script:mainStatusIdle='ACHTUNG: '+$clock;$script:mainStatus.Text=$script:mainStatusIdle}
    })
    [void]$form.ShowDialog()
}

# Dieses Toolkit ist nur fuer die WinPE-Umgebung gedacht.
# Zum Testen auf einem normalen Windows: Umgebungsvariable WINLIVE_ALLOW_NONPE=1 setzen (auf eigene Verantwortung).
if(-not (Test-IsWinPE) -and $env:WINLIVE_ALLOW_NONPE -ne '1'){
    Add-Type -AssemblyName System.Windows.Forms
    [Windows.Forms.MessageBox]::Show('Dieses Toolkit ist nur für die WinPE-Umgebung gedacht und wird auf einem normalen Windows nicht ausgeführt.','WinLiveStick','OK','Error')|Out-Null
    exit 1
}

if($Worker){
    $code=Invoke-WorkerTask
    exit $code
}

if(-not (Confirm-ToolkitIntegrity -Name 'WinLiveStick')){exit 1}
Show-MainGui
