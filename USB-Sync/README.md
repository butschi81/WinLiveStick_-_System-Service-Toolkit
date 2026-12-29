# USB-Sync

**USB-Sync gehört zum Toolkit aus System-Service-Kit und WinLiveStick** und dient dazu, die Service-Sticks bei neuen Versionen beider Werkzeuge zu aktualisieren. Übersicht: [Flyer USB-Sync.pdf](../Flyer%20USB-Sync.pdf).

Gleicht einen Ordner (z. B. ein Toolkit) automatisch auf angesteckte USB-Sticks ab und prüft die Kopie per SHA256.
Portabel: eine einzelne `USB-Sync.exe`, nichts muss installiert werden. Alle Einstellungen liegen im Ordner `data` neben der exe
(ist der Ort nicht beschreibbar, wird `%APPDATA%\USB-Sync` genutzt). Der erste Start dauert einige Sekunden (die exe entpackt sich selbst).

## Benutzung
1. `USB-Sync.exe` starten. Beim ersten Start fragt der Assistent nach dem **Ordner**, der auf die Sticks soll.
   Heißt der Ordner `Name V1.2`, wird bei jedem Lauf automatisch die **neueste Version** verwendet und ein vorhandener
   Ordner auf dem Stick auf die neue Version umbenannt.
2. Stick anstecken. Beim **ersten Mal** fragt das Programm, ob der Stick **dauerhaft gespeichert** werden soll.
3. Haken setzen, **Abgleich starten**. Ein Stick mit *neuerer* Version als im Projekt ist abgewählt (Rückfrage beim Wählen).

Es werden nur USB-/SD-Laufwerke angezeigt, nie das Systemlaufwerk. Ein **nicht formatierter** Stick (oder einer ohne
Partition) erscheint als Hinweiskarte – USB-Sync formatiert selbst nie; bitte in Windows formatieren (z. B. exFAT/NTFS).

Vor jedem Kopieren wird geprüft, ob genug Platz frei ist und ob Dateien über 4 GB auf einen FAT32-Stick sollen. Passt es nicht,
wird nichts kopiert und der Grund steht auf der Stick-Karte.

## Aufgaben
| Typ | Zweck |
|---|---|
| Ordner abgleichen | fester Quellordner -> fester Zielordner auf dem Stick |
| Versionsordner abgleichen | neuester Ordner `Name V<x>` -> Ordner auf dem Stick, wird bei neuer Version umbenannt |
| Lokales Ziel (PC) | Ordner (optional neuester Versionsordner) -> Ordner am PC, einmal je Abgleich, auch ohne Stick |

**Partition je Aufgabe** (`tasks/partition.py`): Stick-Aufgaben laufen auf jeder angehakten Partition oder nur auf der
Partition, auf der ein Erkennungsordner liegt (z. B. `Programs\WinLiveStick` = PE, `TOOLS` = Daten).
Fehlt der Ordner überall: Stick auslassen oder Partition mit dem meisten freien Platz (ohne Partitionen, die den
Erkennungsordner einer anderen Aufgabe tragen). Hat der Stick nur eine Partition und ist sie NTFS, wird in diesem Fall sie benutzt.

Neue Dateien werden kopiert, geänderte überschrieben. Bei gleicher Größe und anderem Datum entscheidet der Inhalt; ist er gleich,
wird nur das Datum angepasst. **Veraltete Toolkit-Dateien** (in einer neuen Version entfallen) werden
entfernt, damit sich nichts ansammelt – aber nur, wenn USB-Sync sie selbst dorthin kopiert hat und sie auf dem Ziel unverändert
sind. Dafür liegt im Zielordner die versteckte Datei `.usbsync-manifest.json`.

Immer erhalten bleiben: eigene Dateien auf dem Stick, auf dem Stick geänderte Dateien und „geschützte Ordner“ (z. B. `Protokolle`).
Mit der Einstellung „Veraltete Dateien: Nie etwas löschen“ wird gar nichts entfernt.

Hinweis: Ein Ordner, der vor USB-Sync 1.04 (oder mit dem alten PowerShell-Skript) befüllt wurde, hat noch kein Manifest. Dort
werden Altlasten von früher nicht erkannt; ab dem ersten Abgleich wird alles Neue sauber verfolgt.
