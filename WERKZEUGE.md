# Fremde Werkzeuge (nicht mitgeliefert)

Die Toolkits rufen einige bewährte Programme anderer Hersteller auf. Diese werden **nicht** mit diesem Projekt verteilt,
weil ihre Lizenzen eine Weitergabe nicht oder nur eingeschränkt erlauben. Alle sind **optional**: Fehlt ein Werkzeug,
läuft die jeweilige Prüfung ohne dieses Werkzeug weiter (z. B. SMART nur über Windows, Bluescreens ohne Treibername)
bzw. das Kit zeigt beim Start aus dem Menü „Programm nicht gefunden“ – mit anklickbarem Download-Link zur Herstellerseite
und einem Knopf, der den richtigen Zielordner öffnet.

Am einfachsten: `Werkzeuge-einrichten.ps1` starten – es zeigt, was fehlt, öffnet die Download-Seite und den Zielordner.

| Werkzeug | Hersteller / Lizenz | Wird genutzt für | Ablageort |
|---|---|---|---|
| [BlueScreenView](https://www.nirsoft.net/utils/blue_screen_view.html) | NirSoft, Freeware | auslösender Treiber in Bluescreen-Abbildern | `WinLiveStick\BlueScreenView\x64\` und `System-Service-Kit\Tools\BlueScreenView\x64\` (+ `x86\`) |
| [CrystalDiskInfo](https://crystalmark.info/en/software/crystaldiskinfo/) | Crystal Dew World, MIT | SMART-Zustand der Datenträger | Stick: `<PE-Medium>\Programs\CrystalDiskInfo\` (neben `WinLiveStick`); Kit: `System-Service-Kit\Tools\CrystalDiskInfo9_9_5\` |
| [AdwCleaner](https://www.malwarebytes.com/adwcleaner) | Malwarebytes, Freeware | Werbe-/Zusatzprogramme entfernen (Kit-Menü) | `System-Service-Kit\Tools\adwcleaner.exe` |
| [Emsisoft Emergency Kit](https://www.emsisoft.com/en/home/emergencykit/) | Emsisoft, Freeware | Malware-Zweitmeinung (Kit-Menü) | `System-Service-Kit\Tools\EEK\` |
| [HWMonitor](https://www.cpuid.com/softwares/hwmonitor.html) | CPUID, Freeware | Temperaturen/Spannungen (Kit-Menü) | `System-Service-Kit\Tools\hwmonitor_1.68\` |
| [HeavyLoad](https://www.jam-software.com/heavyload) | JAM Software, Freeware | Lasttest (Kit-Menü) | `System-Service-Kit\Tools\HeavyLoad-x64\` |
| [y-cruncher](http://www.numberworld.org/y-cruncher/) | Alexander J. Yee; frei für nicht gewerbliche Nutzung, gewerblich nur nach Absprache mit dem Autor | CPU-Belastungstest mit Fehlererkennung (Kit-Menü „Hardwaretest (CPU/RAM)“, automatische Auswertung) | `System-Service-Kit\Tools\y-cruncher\` (Inhalt des ZIP-Ordners) |
| [Prime95](https://www.mersenne.org/download/) | GIMPS, Freeware | CPU-Belastungstest „Small FFTs“ (Kit-Menü „Hardwaretest (CPU/RAM)“) | `System-Service-Kit\Tools\Prime95\` |

Die Ordnernamen (z. B. `CrystalDiskInfo9_9_5`, `hwmonitor_1.68`) sind im Skript fest hinterlegt und müssen genau so heißen,
auch wenn eine neuere Version des Programms darin liegt.

Für den WinLiveStick außerdem nötig (ebenfalls nicht enthalten):

- **PhoenixPE / PEBakery** zum Bau des Windows-PE-Mediums – siehe [docs/PhoenixPE-Anleitung.md](docs/PhoenixPE-Anleitung.md).
- **Windows-Abbild** (`sources\install.wim`) für die DISM-Reparatur – aus einer offiziellen Windows-ISO von Microsoft (optional;
  inzwischen prüft das Toolkit zuerst, ob es überhaupt gebraucht wird).
