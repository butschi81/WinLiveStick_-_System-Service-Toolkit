# Änderungen

## WinLiveStick 2.28 / System-Service-Kit 1.37 (Dezember 2026)

- Prüfsummen (Kit und Stick): Beim Start werden die eigenen Skripte mit `Pruefsummen.txt` (SHA256) verglichen;
  bei Abweichungen (geändert, fehlt, hinzugekommen) erscheint eine Warnung, Standard ist „Nein“ (nicht starten).
  Ohne `Pruefsummen.txt` keine Prüfung. Protokolle, Berichte und Sicherungen sind nicht betroffen.
- Repository: `.gitattributes` verhindert die Umwandlung der Zeilenenden.

## WinLiveStick 2.28 / System-Service-Kit 1.36 (Dezember 2026)

- Secure Boot: Prüfung, ob die Microsoft-Zertifikate 2023 („Windows UEFI CA 2023“, „KEK 2K CA 2023“) in der Firmware
  stehen – die Zertifikate von 2011 laufen ab Juni 2026 ab (Kit: Systemdiagnose, Stick: Startanalyse).
- Windows-Lizenz: Aktivierungsstatus (Kit) und Windows-Schlüssel des Herstellers im BIOS (beide, nur maskiert).
- Kit: Windows-11-Tauglichkeit unter Windows 10 (TPM 2.0, UEFI/Secure Boot, Prozessor, RAM, Datenträger).
- Kit: Akkuzustand bei Notebooks (Restkapazität, Ladezyklen, Akkubericht von Windows im Kundenordner).
- Kit: Menüpunkt heißt jetzt „Hardwaretest (CPU/RAM)“ – zusätzlich Windows-Speicherdiagnose; das Ergebnis wertet die
  Systemdiagnose aus.
- Kit: Leistungsanalyse listet bei wenig freiem Speicher die größten Ordner auf C: auf.
- Kit: Sitzungsbericht mit Vorher-nachher-Vergleich (freier Speicher, Programme im Autostart).
- Datensicherung (Kit und Stick): optional Treiber von Drittherstellern in den Unterordner `_Treiber` (für eine
  Neuinstallation auf demselben Gerät).
- Stick: Ist das Windows-Laufwerk mit BitLocker gesperrt, wird der Wiederherstellungsschlüssel abgefragt und das Laufwerk
  entsperrt (der Schlüssel wird nicht protokolliert).

## System-Service-Kit 1.35 (Dezember 2026)

- Hauptfenster in der Größe veränderbar, maximierbar und mit den Windows-Snap-Layouts andockbar; der Inhalt skaliert mit.

## System-Service-Kit 1.34 (Dezember 2026)

- Neuer Menüpunkt „CPU-Belastungstest“: y-cruncher (läuft die gewählte Zeit und wird automatisch ausgewertet) bzw.
  Prime95 „Small FFTs“ – erkennt Rechenfehler instabiler bzw. geschädigter CPUs; das Ergebnis kommt in den Sitzungsbericht.
  Beide Programme sind nicht enthalten (siehe WERKZEUGE.md; y-cruncher: gewerbliche Nutzung nur nach Absprache mit dem Autor).

## WinLiveStick 2.28 / System-Service-Kit 1.33 (Dezember 2026)

- Vorinstallierte Werbe-Apps und Herstellerbeigaben (Bloatware) sowie Testversionen werden erkannt – mit Empfehlung zum
  Umgang (entfernen bzw. mit dem Kunden klären); Store-Apps offline über `Program Files\WindowsApps`, online über AppX.
- Intel Core 13./14. Generation (Desktop): Prüfung des Mikrocodes gegen die bekannte Instabilität (Vmin Shift, mindestens
  0x12F) mit Empfehlung zum BIOS-Update.
- Zeigt eine betroffene Intel-CPU bereits WHEA-Hardwarefehler, mehrere Bluescreens oder Abstürze in verschiedenen Programmen:
  Empfehlung „Verdacht auf geschädigte CPU“ mit Prüfablauf (Belastungstest mit Fehlererkennung, Garantie).
- Fehlt ein fremdes Werkzeug, zeigt das Kit einen anklickbaren Download-Link zur Herstellerseite und einen Knopf für den
  richtigen Zielordner.

## WinLiveStick 2.28 / System-Service-Kit 1.30 (Dezember 2026) – erste öffentliche Beta

Erste Veröffentlichung. Wesentliche Funktionen:

**WinLiveStick (Windows PE, offline)**
- Startproblem analysieren: SMART, Windows-Startreparatur (SrtTrail), offene Update-Vorgänge, CBS.log, kumulative Updates,
  Bluescreen-Abbilder, Ereignisprotokoll, Startprotokoll, Treiberinstallationen – mit sortierten Empfehlungen.
- Kundendaten sichern (inkl. Cloud-Platzhalter, verschobene Benutzerordner, Liste der installierten Programme).
- Offline-Reparatur: SMART, CHKDSK, DISM ScanHealth (Windows-Abbild nur bei Bedarf), RestoreHealth, SFC, Bootdateien.
- Kumulatives Update entfernen, Bootreparatur, Registry-Sicherungspunkte, Systemwiederherstellung offline.
- Abschlussbericht (HTML) mit Kundenteil und Technikerteil, Ablage je Kunde.
- Hinweis auf Zusatzsoftware (Abo-Virenschutz, „Optimierer“, PUP, veraltete Programme).
- Erkennt bekannte Problemtreiber (PxHlpa64.sys unter 3.1.17: Startschleife mit VBS nach Windows-Updates ab Ende Oktober 2026).

**System-Service-Kit (laufendes Windows)**
- Systemdiagnose, Leistungsanalyse, Startprobleme analysieren, Treiber prüfen/installieren.
- Windows reparieren, Windows Update reparieren/pausieren, Update entfernen, abgesicherten Modus beenden.
- Bereinigung (Temp & Caches), Laufwerke optimieren, Routine-Wartung.
- Benutzerdaten sichern/zurückspielen, WLAN-Profile, Datenumzug von einer alten Platte.
- Sitzungsbericht (HTML) für den Kunden.
- Meldet ebenfalls bekannte Problemtreiber (Systemdiagnose, Startanalyse).
- Leistungsanalyse erkennt einen stetig wachsenden WLAN-Hilfsprozess WlanExt.exe (gemeldeter Speicherverlust einiger Intel-WLAN-Treiber).
