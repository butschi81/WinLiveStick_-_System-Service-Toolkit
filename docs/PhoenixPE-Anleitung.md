# WinLiveStick: Stick mit PhoenixPE erstellen

WinLiveStick läuft in einer **Windows-PE-Umgebung** (PowerShell 5.1). Eine fertige PE-ISO wird nicht verteilt, weil sie
Dateien von Microsoft enthält – jeder baut sie selbst aus seiner eigenen Windows-ISO.

## 1. PE bauen

1. [PEBakery](https://github.com/pebakery/pebakery) und das Projekt [PhoenixPE](https://github.com/PhoenixPE/PhoenixPE) herunterladen
   (Anleitung im PhoenixPE-Repository).
2. Eine offizielle Windows-10/11-ISO von Microsoft als Quelle angeben.
3. In PhoenixPE die Komponente **PowerShell** und **.NET** aktivieren (WinLiveStick braucht PowerShell 5.1 mit Windows Forms).
   Empfohlen zusätzlich: CrystalDiskInfo (SMART), Firefox (Abschlussbericht anzeigen).
4. Bauen und als ISO bzw. direkt auf einen USB-Stick ausgeben.

## 2. WinLiveStick auf das Medium

Der Ordner `WinLiveStick` gehört **nicht** in die boot.wim, sondern auf das Medium:

```
<PE-Medium>\Programs\WinLiveStick\        <- Inhalt des Ordners WinLiveStick aus diesem Repository
<PE-Medium>\Programs\CrystalDiskInfo\     <- optional, siehe WERKZEUGE.md
```

So lässt sich WinLiveStick jederzeit austauschen, ohne das PE neu zu bauen. Gestartet wird über
`Programs\WinLiveStick\Start-WinLiveStick.bat` (z. B. als Verknüpfung im PhoenixPE-Startmenü).

## 3. Empfohlen: Datenpartition

Ein USB-Stick bzw. eine USB-SSD mit **zwei Partitionen** hat sich bewährt:

| Partition | Dateisystem | Inhalt |
|---|---|---|
| PE (bootfähig) | FAT32 | PhoenixPE, `Programs\WinLiveStick` |
| Daten | NTFS | `sources\install.wim` (optional), Berichte und Protokolle (`Berichte-Logs\<Kunde>\…`), Sicherungspunkte |

Die Datenpartition erkennt WinLiveStick automatisch. Protokolle, Abschlussberichte und Registry-Sicherungspunkte landen dort
je Kunde; im PE gehen sie sonst beim Neustart verloren (RAM-Disk X:).

## 4. Windows-Abbild für die Offline-Reparatur (optional)

Für `DISM /RestoreHealth` braucht ein beschädigter Komponentenspeicher eine Quelle. Dafür `sources\install.wim` aus einer
Windows-ISO **gleicher Sprache und Edition** auf die Datenpartition kopieren (`<Daten>\sources\install.wim`).
Eine `install.esd` vorher umwandeln:

```
dism /Export-Image /SourceImageFile:install.esd /SourceIndex:<Index> /DestinationImageFile:install.wim /Compress:max /CheckIntegrity
```

Benötigt werden meist nur die Indizes für Home (`Core`) und Pro (`Professional`).
