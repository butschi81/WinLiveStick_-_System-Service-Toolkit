# Änderungen

## System-Service-Kit 2.15 Beta (Dezember 2026)

- Neu: „Was wurde zuletzt geändert?“ zeigt nach Tagen geordnet Programme, Windows-Updates, Treiber, Dienste und Neustarts der letzten
  7 Tage (nur lesend).
- Neu: „Programmstart aufzeichnen“ misst eine Minute mit, während ein Problemprogramm gestartet wird: was startet, was hängt oder
  abstürzt, was die Festplatte auslastet (nur lesend).
- Systemdiagnose und Startanalyse melden beschädigte Benutzerprofile und Anmeldungen mit einem temporären Profil.
- Fehlereinträge des NVIDIA-Treibers (nvlddmkm 13) stehen im Protokoll und im Technikerteil. Eine Empfehlung gibt es erst ab 100 Einträgen.
- Behoben: Berichte nannten beschädigte Windows-Systemdateien auch nach erfolgreicher Reparatur noch als offen.
- WinLiveStick 1.18 Beta und USB-Sync 2.14 sind unverändert.

## WinLiveStick 1.18 Beta, System-Service-Kit 2.13 Beta und USB-Sync 2.14 (Dezember 2026)

- System-Service-Kit: Fortschrittsbalken beim Sichern und Wiederherstellen der Benutzerdaten, mit Datenmenge, aktuellem Ordner und
  geschätzter Restzeit. Meldet auch, wenn nichts mehr kopiert wird oder Windows-Updates nebenbei bremsen.
- USB-Sync: Dateien mit gleichem Inhalt, aber anderem Datum werden nicht mehr neu kopiert.
- USB-Sync: Sticks mit nur einer NTFS-Partition bekommen WinLiveStick und die Programme auf dieselbe Partition.
- USB-Sync: „Abbrechen“ wirkt auch während der Prüfung; Ungeprüftes wird beim nächsten Abgleich nachgeprüft. Warnung, wenn bei gleicher
  Versionsnummer Dateien auf dem Stick jünger sind.
- WinLiveStick und System-Service-Kit: Hinweis zu Micron-SSDs mit Firmwarefehler aktualisiert. Cisco hat Firmware für 5300 (D3MC001)
  und 5400 (D4CS003); „noch ohne Lösung“ gilt nur für Dell (Stand 12/2026). Aus- und Einschalten hilft nur vorübergehend (ca. 1 Stunde).
- System-Service-Kit: Die Technikerschritte nennen diese Zeit als Fenster für die Datensicherung und warnen vor Firmware eines anderen
  Geräteherstellers.
- System-Service-Kit: Bei Windows 11 ohne aktives TPM wird zusätzlich das letzte Ergebnis der Aufgabe KeyPreGenTask gelesen. Typische
  Fehler des Microsoft-Problems (0x80090010, 0x80090030) stehen als Beleg in der Empfehlung.
- USB-Sync: weiteres Programm fest ausgeblendet.

## WinLiveStick 1.17 Beta, System-Service-Kit 2.10 Beta und USB-Sync 2.12 (Dezember 2026)

- **Wichtig – System-Service-Kit:** Die Bereinigung löscht keine vorbereiteten Windows-Upgrades mehr. Bis Version 2.09 konnte sie
  `$Windows.~BT` entfernen, während ein Upgrade auf den Neustart wartete; das Upgrade scheiterte danach. Bitte aktualisieren.
- USB-Sync: Programm-Auswahl je Stick mit Version und Empfehlung, neuer Aufgabentyp „Programmsammlung“, übersichtlichere Anzeige,
  gleiche Einstellungen auf mehreren PCs.
- Startanalyse und Offline-Reparatur erkennen eine zerstörte Windows-Registry (nur lesend) und empfehlen zuerst die Datensicherung.
- SATA-Übertragungsfehler (CRC) werden gemeldet.
- Startreparatur-Protokoll, Sprachpakete und beschädigte Sprachdateien werden unabhängig von der Windows-Sprache ausgewertet.
- Windows-Abbilder in anderer Sprache sind als Reparaturquelle wählbar; Startmeldungen in der Sprache des Windows.
- Bericht: Fehlgeschlagene Aufgaben erscheinen als „Nicht erfolgreich“.
- System-Service-Kit: Startreparatur-Protokoll, SFC, DISM und Windows-Wiederherstellungsumgebung werden unabhängig von der Windows-Sprache ausgewertet.
- System-Service-Kit: Auch CHKDSK und Ereignisprotokoll werden in jeder Windows-Sprache ausgewertet; wiederholte Programmabstürze stehen wieder im Bericht.

## WinLiveStick 1.16 Beta und System-Service-Kit 2.07 Beta (Dezember 2026)

Die ausführlichen Änderungen stehen in den `Patchnotes.txt` der beiden Programme.

**System-Service-Kit 2.07 Beta**
- Bericht: Der QR-Code mit der russischen Fassung (aus 2.06) ist wieder entfernt – er war mit dem Handy nicht lesbar.
- Windows Update: Hinweis zum Fehler 0x800f081f (KB5135566) auf den Stand von Microsoft gebracht (seit 16.12.2026 gemildert);
  neue Reihenfolge: Windows Update erneut, dann „Jetzt neu installieren“ unter Einstellungen > System > Wiederherstellung,
  erst danach Inplace-Upgrade.
- SMART: bekannte SSD-Firmwarefehler werden erkannt (pflegbare Tabelle). Erster Eintrag: Micron 5100/5200/5300/5400 – ab
  65.535 Betriebsstunden extrem langsam, obwohl SMART „gut“ zeigen kann (Hinweis ab 60.000 h).
- Windows 11 ohne aktives TPM: Empfehlung, wenn das November-Update 2026 installiert ist (bekanntes Microsoft-Problem mit
  hoher CPU-Last durch svchost und langsamer Anmeldung).
- Windows 11 im Legacy-BIOS-Modus: Hinweis, dass künftige Windows-11-Versionen UEFI brauchen, mit Schritten für mbr2gpt.

**System-Service-Kit 2.06 Beta**
- Systemdiagnose, Grafik: Jeder Windows-Fehlerbericht zählt nur noch einmal (vorher wurden Sendeversuche mitgezählt);
  Abstürze vor einer Neuinstallation des Grafiktreibers werden nicht mehr gewertet; die Empfehlung nennt die gefundenen Codes.
- Systemdiagnose / Startprobleme: vom Benutzer bestätigte, selbst ausgelöste Abschaltungen zählen nicht als Einfrieren.
- Leistungsanalyse: „Aus dem Autostart nehmen“ nur noch, wenn das Programm wirklich im Autostart steht.

**WinLiveStick 1.16 Beta**
- SMART-Prüfung: bekannte SSD-Firmwarefehler (Micron 5100–5400, ab 65.535 Betriebsstunden) werden erkannt; der Datenträger
  gilt dann als „Vorsicht“, Empfehlung und Bericht nennen den Fehler – erklärt „PC extrem langsam/startet ewig“.

## WinLiveStick 1.15 Beta und System-Service-Kit 2.05 Beta (Dezember 2026)

Die ausführlichen Änderungen stehen in den `Patchnotes.txt` der beiden Programme.

**System-Service-Kit 2.05 Beta**
- Programme aktualisieren (winget): auch Programme mit unbekannter installierter Version (Kennzeichen „Version unbekannt“,
  abgewählt). Danach listet das Kit Programme, die winget nicht kennt und die sich nicht selbst aktualisieren, mit Empfehlung.
- Programme mit Leerzeichen in der winget-Kennung werden erfasst.
- Neuer Menüpunkt **Weitere Tools**: zusätzlich in den Tools-Ordner gelegte Programme erkennt das Kit selbst
  (Feinsteuerung über `Start.txt`).
- Bericht: Ergebnis des CPU-Belastungstests und Akku-Restkapazität erscheinen im Bericht; fehlgeschlagene Treiberpakete der
  Xbox-App/Gaming Services gelten als harmlos; Kundennamen mit gemischt lateinischen/kyrillischen Buchstaben werden vereinheitlicht.
- Bericht: Bei russischem Windows enthält der Kundenteil einen QR-Code mit der russischen Fassung (Text steht im Code,
  kein Internet nötig).
- Sitzungen ohne erledigte Aufgaben hinterlassen beim Schließen keine leeren Ordner mehr.

**System-Service-Kit 2.04 Beta**
- Systemdiagnose: Supportende der Windows-11-Version je Edition; abgelaufene Versionen erhalten die Empfehlung
  „Windows-Version ohne Sicherheitsupdates“ (60 Tage vorher ein Hinweis).
- Systemdiagnose: fehlgeschlagene kumulative bzw. Sicherheitsupdates der letzten 30 Tage mit Fehlercode und Hinweisen zu
  bekannten Microsoft-Problemen.
- PxHlpa64.sys: Hinweis auf das korrigierende Update KB5135566 und das Recovery-Update KB5143112.

**WinLiveStick 1.15 Beta**
- Hauptmenü bei kleiner Bildschirmauflösung im PE (z. B. 1024×768) nicht mehr rechts abgeschnitten.
- Windows 7, 8, 8.1 und Vista werden erkannt. Unter Windows 7/Vista entfällt die DISM-Komponentenprüfung (dort nicht
  möglich) statt eines falschen Befunds im Kundenbericht.
- Startproblem analysieren: Hinweis „Windows-Umstieg planen“, wenn Windows 7/8/8.1/Vista/10 keine Sicherheitsupdates mehr
  erhält; Supportende der Windows-11-Versionen je Edition (aus 1.14).
- Berichtskopf: binär gespeicherte Grafikkarten-Namen werden lesbar angezeigt.
- PxHlpa64.sys: Hinweis auf das korrigierende Update KB5135566; README-Abschnitt „Stick startet nicht (Secure Boot)“ (aus 1.14).

## WinLiveStick 1.13 Beta und System-Service-Kit 2.03 Beta (Dezember 2026)

Die ausführlichen Änderungen stehen in den `Patchnotes.txt` der beiden Programme.

**System-Service-Kit 2.03 Beta**
- Neue Aufgabe **Netzwerk prüfen und zurücksetzen**: Prüfung (Adapter, DNS, MTU, Proxy, Winsock, Filtertreiber, hosts-Datei,
  Uhrzeit, PCIe-Hardwarefehler am Netzwerkadapter) und Problembehandlung mit Wiederherstellungspunkt und Kontrolle danach.
- Sitzung fortsetzen: Der Sitzungsstand wird laufend gespeichert und nach Abbruch oder Neustart angeboten.
- Abschlussbericht über alle Sitzungen eines Kunden; neuer Abschnitt **Hauptursache** bei bekanntem Problemtreiber.
- Systemdiagnose und Routine-Wartung hängen nicht mehr scheinbar (Hinweis auf laufende Windows-Wartung, Zeitlimits, Meldung bei
  fehlender Ausgabe).
- Kundennamen mit Komma, Klammern oder & werden bei der Datensicherung akzeptiert.

**WinLiveStick 1.13 Beta**
- Abschlussbericht über alle Sitzungen, Wiederherstellung der Empfehlung nach einem Neustart des Sticks, Abschnitt **Hauptursache**.
- „Problemtreiber deaktivieren“ schreibt einen verständlichen Kundenbefund mit konkreter Empfehlung.
- Offline-Reparatur: Einbinden des Windows-Abbilds funktioniert auch, wenn die Stick-Datenpartition ein Wechseldatenträger ist.
- Kundenname mit Komma bricht die Datensicherung nicht mehr ab; genauere Berichte (Startbefund, CHKDSK, DISM).

**Neu im Repository**
- `USB-Sync/`: Anleitung, Patchnotes und Beschreibung von USB-Sync (gleicht Toolkits auf USB-Sticks ab und prüft die Kopie).
- Flyer und Übersicht auf den neuen Stand gebracht.

## v1.0 Beta – WinLiveStick und System-Service-Kit (Dezember 2026) – erste öffentliche Beta

Erste Veröffentlichung. Wesentliche Funktionen:

**WinLiveStick (Windows PE, offline)**
- Startproblem analysieren: SMART, Windows-Startreparatur (SrtTrail), offene Update-Vorgänge, CBS.log, kumulative Updates,
  Bluescreen-Abbilder, Ereignisprotokoll, Startprotokoll, Treiberinstallationen – mit sortierten Empfehlungen.
- Kundendaten sichern (inkl. Cloud-Platzhalter, verschobene Benutzerordner, Liste der installierten Programme,
  optional Treiber von Drittherstellern im Unterordner `_Treiber`).
- Ist das Windows-Laufwerk mit BitLocker gesperrt, wird der Wiederherstellungsschlüssel abgefragt und das Laufwerk
  entsperrt (der Schlüssel wird nicht protokolliert).
- Offline-Reparatur: SMART, CHKDSK, DISM ScanHealth (Windows-Abbild nur bei Bedarf), RestoreHealth, SFC, Bootdateien.
- Kumulatives Update entfernen, Bootreparatur, Registry-Sicherungspunkte, Systemwiederherstellung offline.
- Abschlussbericht (HTML) mit Kundenteil und Technikerteil, Ablage je Kunde.

**System-Service-Kit (laufendes Windows)**
- Systemdiagnose, Leistungsanalyse, Startprobleme analysieren, Treiber prüfen/installieren.
- Windows reparieren, Windows Update reparieren/pausieren, Update entfernen, abgesicherten Modus beenden.
- Bereinigung (Temp & Caches), Laufwerke optimieren, Routine-Wartung.
- Benutzerdaten sichern/zurückspielen (optional mit Treibern), WLAN-Profile, Datenumzug von einer alten Platte.
- Windows-Lizenz: Aktivierungsstatus und Windows-Schlüssel des Herstellers im BIOS (nur maskiert).
- Windows-11-Tauglichkeit unter Windows 10 (TPM 2.0, UEFI/Secure Boot, Prozessor, RAM, Datenträger).
- Akkuzustand bei Notebooks (Restkapazität, Ladezyklen, Akkubericht von Windows im Kundenordner).
- Hardwaretest (CPU/RAM): y-cruncher bzw. Prime95 „Small FFTs“ erkennen Rechenfehler instabiler bzw. geschädigter CPUs,
  dazu die Windows-Speicherdiagnose; das Ergebnis kommt in den Bericht. Beide Programme sind nicht enthalten
  (siehe WERKZEUGE.md; y-cruncher: gewerbliche Nutzung nur nach Absprache mit dem Autor).
- Leistungsanalyse listet bei wenig freiem Speicher die größten Ordner auf C: auf; erkennt einen stetig wachsenden
  WLAN-Hilfsprozess WlanExt.exe (gemeldeter Speicherverlust einiger Intel-WLAN-Treiber).
- Sitzungsbericht (HTML) für den Kunden mit Vorher-nachher-Vergleich (freier Speicher, Programme im Autostart).
- Hauptfenster in der Größe veränderbar, maximierbar und mit den Windows-Snap-Layouts andockbar.
- Fehlt ein fremdes Werkzeug, zeigt das Kit einen Download-Link zur Herstellerseite und einen Knopf für den Zielordner.

**In beiden Werkzeugen**
- Secure Boot: Prüfung, ob die Microsoft-Zertifikate 2023 („Windows UEFI CA 2023“, „KEK 2K CA 2023“) in der Firmware
  stehen – die Zertifikate von 2011 laufen ab Juni 2026 ab.
- Hinweis auf Zusatzsoftware: Abo-Virenschutz, „Optimierer“, PUP, veraltete Programme, vorinstallierte Werbe-Apps,
  Herstellerbeigaben und Testversionen – mit Empfehlung zum Umgang.
- Erkennt bekannte Problemtreiber (PxHlpa64.sys unter 3.1.17: Startschleife mit VBS nach Windows-Updates ab Ende Oktober 2026).
- Intel Core 13./14. Generation (Desktop): Prüfung des Mikrocodes gegen die bekannte Instabilität (Vmin Shift, mindestens
  0x12F) mit Empfehlung zum BIOS-Update; bei WHEA-Fehlern, mehreren Bluescreens oder Abstürzen Empfehlung
  „Verdacht auf geschädigte CPU“ mit Prüfablauf.
- Prüfsummen: Beim Start werden die eigenen Skripte mit `Pruefsummen.txt` (SHA256) verglichen; bei Abweichungen
  (geändert, fehlt, hinzugekommen) erscheint eine Warnung, Standard ist „Nein“ (nicht starten). Ohne `Pruefsummen.txt`
  keine Prüfung. `.gitattributes` verhindert die Umwandlung der Zeilenenden, damit die Prüfsummen nach dem Download stimmen.
