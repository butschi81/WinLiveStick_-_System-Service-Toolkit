# WinLiveStick & System-Service-Kit

Zwei deutschsprachige Werkzeuge für den PC-Service – entstanden aus dem Werkstattalltag:

- **WinLiveStick** – läuft in einem Windows-PE-Notfallsystem (USB-Stick) und hilft bei PCs, deren Windows **nicht mehr startet**:
  Startproblem analysieren, Kundendaten sichern, Windows offline reparieren, fehlerhaftes Update entfernen, Bootdateien neu erstellen.
- **System-Service-Kit** – das Gegenstück für das **laufende Windows**: Diagnose, Leistungsanalyse, Reparatur, Bereinigung,
  Treiber, Datensicherung und Datenumzug.

Dazu gehört **USB-Sync**: Es hält die Service-Sticks bei neuen Versionen beider Werkzeuge aktuell (siehe [USB-Sync](#usb-sync--sticks-aktuell-halten)).

Beide erstellen am Ende einen **Abschlussbericht (HTML)** mit einer verständlichen Seite für den Kunden und einem Technikerteil.

## Wofür eignet sich das?

- **Windows startet nicht mehr** (Bluescreen, Startreparatur-Schleife, Bootfehler) → Notfallstick mit Windows PE, Startproblem analysieren und Windows offline reparieren
- **Daten retten** von einem PC, der nicht mehr hochfährt → Kundendaten, Outlook-PST und Benutzerprofile per USB-Stick auf ein anderes Laufwerk sichern
- **Fehlerhaftes Windows-Update entfernen**, wenn der PC nach dem Update nicht mehr startet
- **Bootloader und Startdateien reparieren** (UEFI/BIOS, EFI-Partition, BCD)
- **Windows reparieren** mit CHKDSK, DISM und SFC, ohne die Befehle einzeln eintippen zu müssen
- **Windows-PC warten und beschleunigen** → Systemdiagnose, Leistungsanalyse, Bereinigung, Treiber prüfen, Routine-Wartung
- **Datenumzug** vom alten auf den neuen PC
- **Kundenbericht** nach jeder Reparatur, verständlich für den Kunden und detailliert für den Techniker

Gedacht für **PC-Werkstätten, IT-Service und Admins**, die Rechner vor Ort oder in der Werkstatt reparieren.

## Flyer

![Flyer Seite 1: System-Service-Kit](docs/flyer/flyer-1.png)
![Flyer Seite 2: WinLiveStick](docs/flyer/flyer-2.png)

Flyer als PDF zum Drucken: [Flyer System-Service-Kit und WinLiveStick.pdf](Flyer%20System-Service-Kit%20und%20WinLiveStick.pdf)

> **⚠ Beta – Nutzung auf eigene Gefahr.**
> Die Werkzeuge ändern bei Reparaturen Registry, Startdateien und Windows-Komponenten und kopieren Benutzerdaten.
> Vor jeder Reparatur die Daten sichern. Es gibt keine Gewährleistung und keine Haftung (siehe [LICENSE](LICENSE)).
> Getestet vor allem mit Windows 10/11 (deutsch) auf echten Kundengeräten und in VMs – nicht jede Hardware und jeder Sonderfall.

## Funktionen

### WinLiveStick (Windows PE, offline)

| Aufgabe | Kurzbeschreibung |
|---|---|
| Startproblem analysieren | nur lesend: SMART, freier Speicher, Windows-Startreparatur (SrtTrail), offene Update-Vorgänge, CBS.log, kumulative Updates, Bluescreen-Abbilder, Ereignisprotokoll, Startprotokoll, Treiberinstallationen → Befunde und sortierte Empfehlungen, empfohlene Aufgabe direkt startbar |
| Kundendaten sichern | Benutzerprofile auf ein anderes Laufwerk (Robocopy + Ersatzkopie für Cloud-Platzhalter, verschobene Ordner, Outlook-PST, Liste der installierten Programme, optional Treiber) |
| Offline-Windows reparieren | SMART → CHKDSK → DISM ScanHealth → nur bei Bedarf RestoreHealth mit Windows-Abbild → SFC → Bootdateien |
| Kumulatives Update entfernen | Auswahl des Pakets, offene Vorgänge werden vorher geprüft |
| Bootreparatur | Startdateien (UEFI/BIOS) neu erstellen, ESP-Erkennung auch auf anderen Datenträgern |
| Sicherungspunkte | vor jeder Änderung Registry-Sicherung, später zurückspielbar; Systemwiederherstellung offline |

### System-Service-Kit (laufendes Windows)

Systemdiagnose · Leistungsanalyse · Startprobleme analysieren · Treiber prüfen/installieren · Windows reparieren ·
Windows Update reparieren/pausieren · Update entfernen · Bereinigung (Temp & Caches) · Laufwerke optimieren ·
Routine-Wartung (mehrere Aufgaben am Stück) · Benutzerdaten sichern/zurückspielen · WLAN-Profile · Datenumzug von alter Platte ·

Beide Werkzeuge weisen im Bericht außerdem auf **Zusatzsoftware** hin: Abo-Virenschutz, „Optimierer“, ungewollt
mitinstallierte Programme (PUP) und veraltete Programme ohne Sicherheitsupdates.

## Voraussetzungen

- Windows 10/11 bzw. Windows PE mit **PowerShell 5.1** und .NET (Windows Forms)
- **Administratorrechte** (das Kit fordert sie bei Bedarf selbst an; im PE ist man ohnehin SYSTEM)
- für WinLiveStick: ein selbst gebautes PE-Medium, siehe [docs/PhoenixPE-Anleitung.md](docs/PhoenixPE-Anleitung.md)
- optional: Werkzeuge anderer Hersteller (CrystalDiskInfo, BlueScreenView, AdwCleaner …), siehe [WERKZEUGE.md](WERKZEUGE.md)

## Schnellstart

1. Repository als ZIP herunterladen und entpacken (oder `git clone`).
2. Optional: `Werkzeuge-einrichten.ps1` ausführen und die gewünschten Fremdprogramme ablegen.
3. **System-Service-Kit:** `System-Service-Kit\Start-System-Service-Kit.bat` starten.
4. **WinLiveStick:** Ordner `WinLiveStick` nach `<PE-Medium>\Programs\WinLiveStick` kopieren und im PE
   `Start-WinLiveStick.bat` starten.

Hinweis: Die Skripte sind nicht digital signiert und werden mit `-ExecutionPolicy Bypass` gestartet. Windows/SmartScreen
kann beim ersten Start warnen. Der Quellcode liegt offen – bitte vor dem Einsatz ansehen.

**Prüfsummen:** Beide Werkzeuge vergleichen beim Start ihre Skripte mit `Pruefsummen.txt` (SHA256) und warnen,
wenn eine Datei geändert ist, fehlt oder hinzugekommen ist (gestartet wird nur nach „Ja“). Das erkennt unvollständige
oder beschädigte Kopien – eine Signatur ersetzt es nicht. Nach **eigenen Änderungen** die Liste neu erzeugen oder
`Pruefsummen.txt` löschen (dann entfällt die Prüfung). Das Repository speichert die Dateien ohne Umwandlung der
Zeilenenden (`.gitattributes`), damit die Prüfsummen auch nach `git clone` stimmen.

## Eigener Briefkopf im Bericht

Optional ein eigenes Logo/Kopfbild (PNG, ca. 650 × 90 px) ablegen:

- WinLiveStick: `WinLiveStick\Briefkopf.png`, zusätzlich optional `WinLiveStick\Bericht-Kopf.txt` (Firmenname, Adresse, Telefon)
- System-Service-Kit: `System-Service-Kit\GUI-Assets\Briefkopf_neu.png`

Ohne diese Dateien erscheint der Bericht ohne Kopfbild.

## Datenschutz

Die Werkzeuge senden **keine Daten ins Internet**. Berichte, Protokolle und Sicherungen werden lokal abgelegt
(beim Stick auf dessen Datenpartition unter `Berichte-Logs\<Kunde>\…`). Diese Ordner enthalten Kundendaten –
bitte entsprechend behandeln und nie in ein öffentliches Repository hochladen (`.gitignore` schließt sie aus).

## Ordneraufbau

```
WinLiveStick\           Programmdateien für das PE-Medium (Programs\WinLiveStick)
System-Service-Kit\     Programmdateien für das laufende Windows
  Tools\Datenumzug\     Datenumzug (auch eigenständig nutzbar)
  Tools\…               Fremdprogramme – nicht enthalten, siehe WERKZEUGE.md
USB-Sync\               Anleitung und Patchnotes zu USB-Sync (Sticks aktuell halten)
docs\                   Anleitungen
Werkzeuge-einrichten.ps1
```

## USB-Sync – Sticks aktuell halten

**USB-Sync gehört zum gesamten Toolkit** und dient dazu, die Sticks bei neuen Versionen von System-Service-Kit und WinLiveStick
zu aktualisieren: Es gleicht den Toolkit-Ordner automatisch auf angesteckte USB-Sticks ab, kopiert nur Neues und Geändertes und
prüft die Kopie per SHA256. Anleitung und Änderungsverlauf: [USB-Sync/](USB-Sync/). Übersicht als Flyer zum Drucken:
[Flyer USB-Sync.pdf](Flyer%20USB-Sync.pdf).

**Download:** Die fertige `USB-Sync.exe` hängt an jedem [Release](../../releases/latest) unter *Assets* (keine Installation nötig,
einfach starten).

![Flyer USB-Sync](docs/flyer/flyer-usb-sync.png)

## Fehler melden / Mitmachen

Fehler bitte als *Issue* melden – mit Windows-Version und dem Protokoll der Aufgabe
(**vorher Kundendaten wie Namen, Computernamen und Pfade entfernen**).

## Unterstützen

Die Werkzeuge sind kostenlos. Wer die Arbeit daran unterstützen möchte: [SPENDEN-LINK EINTRAGEN]

## Lizenz

MIT – siehe [LICENSE](LICENSE). Fremdprogramme unterliegen den Lizenzen ihrer Hersteller.
