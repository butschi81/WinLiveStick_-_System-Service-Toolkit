System-Service-Kit – Wartung im laufenden Windows (Online-Gegenstück zu WinLiveStick) (Version 2.15 Beta)

Versionszählung: Ab 08.12.2026 neu mit v1.0 (wie die öffentliche Ausgabe). Angaben wie 'ab 1.22' bzw. 'ab 2.28' in diesem
Text beziehen sich auf die frühere interne Zählung (System-Service-Kit bis 1.37, WinLiveStick bis 2.28).
Versionsschema ab 1.11: Fehlerbehebungen und kleine Änderungen +0.01 (1.11, 1.12 …), neue Aufgaben oder größere
Änderungen = nächste Hauptversion (2.00, 3.00 …). Alle Änderungen stehen in Patchnotes.txt.

Start: Start-System-Service-Kit.bat (fordert Administratorrechte an).
Läuft unter Windows 10 und Windows 11 (Windows PowerShell 5.x ist dort immer vorhanden), 64 Bit, 32 Bit und ARM64.

Prüfsummen (ab 1.37): Beim Start vergleicht das Kit seine Skripte mit Pruefsummen.txt (SHA256, wird beim Abgleich der Sticks
neu erzeugt). Weicht etwas ab (Datei geändert, fehlt oder ist hinzugekommen), erscheint eine Warnung; gestartet wird nur
nach 'Ja'. Ohne Pruefsummen.txt keine Prüfung. Schützt vor unvollständigen/beschädigten Kopien, nicht vor Absicht.

Bedienung (ab 1.22): Jede Aufgabe öffnet ihr eigenes Aufgabenfenster – links der Ablauf (Schritte mit Häkchen),
rechts die Fragen als Seiten (Auswahl per Klick, Weiter/Zurück), danach läuft die Aufgabe im selben Fenster mit
Live-Protokoll; am Ende stehen Ergebnis und empfohlene nächste Schritte dort. Keine Folge von Meldungsfenstern mehr.
Während eine Aufgabe läuft, darf das Fenster ausgeblendet werden ("Ausblenden"); ein Klick auf die Statuszeile im
Hauptfenster holt es zurück. Eigene Fenster haben nur der Datenumzug (gleicher Stil) und die externen Tools.
Ab 1.23 zeigt die Ergebnisseite passende Folge-Knöpfe ('Als Nächstes'), z. B. nach 'Treiber prüfen' -> 'Treiber
installieren', nach 'Update entfernen' -> 'Updates pausieren', nach Sicherung/Wiederherstellung -> 'WLAN-Profile',
nach den Analysen die empfohlene Aufgabe (Windows reparieren, Bereinigung, Computerschutz...). Das nächste
Aufgabenfenster öffnet sich an derselben Stelle.

Routine-Wartung (grüner Knopf links oben, ab 1.23): Auswahl aus Systemdiagnose, Startanalyse (optional), Treiber prüfen,
Leistungsanalyse, Bereinigung und Laufwerke optimieren. Alle Fragen (auch die Bereinigungsauswahl) kommen vorab,
danach laufen die Aufgaben ohne Rückfrage nacheinander (Analysen zuerst) im selben Fenster. Am Ende ein gemeinsames
Ergebnis: Überblick je Aufgabe, zusammengeführte Empfehlungen (in diesem Durchgang Erledigtes entfällt), Ergebnis je
Aufgabe und Folge-Knöpfe. Reparaturen und Update-Entfernung gehören bewusst nicht dazu. Jede Aufgabe erscheint
einzeln im Sitzungsbericht; 'Protokoll öffnen' öffnet den Protokollordner des Kunden.
Die Tools werden passend zur Windows-Variante gewählt; HeavyLoad gibt es nur für x64 (ARM64 erst ab Windows 11).

Menüpunkte
- Windows-Systemdiagnose: Systemdaten, Laufwerke, SMART-Werte (CrystalDiskInfo), Updates, Ereignisse der
  letzten 7 Tage, DISM ScanHealth, SFC /verifyonly, CHKDSK /scan, BitLocker-Status aller Laufwerke, Computerschutz
  (Wiederherstellungspunkte) und Windows-Wiederherstellungsumgebung (WinRE)
  sowie eine Prüfung auf Einfrieren (30 Tage: harte Abschaltungen ohne Bluescreen, Netzschalter, WHEA-Hardwarefehler,
  Grafiktreiber-Abstürze, Arbeitsspeicher knapp, CPU-Drosselung, Platten-Zeitüberschreitungen, hängende Programme) – nur prüfen. Am Ende erscheinen die
  empfohlenen nächsten Schritte (ebenso nach Leistungsanalyse und Startanalyse).
  Systemdiagnose und Leistungsanalyse prüfen außerdem auf Zusatzsoftware: Abo-Virenschutz (TotalAV, McAfee, Norton, AVG, Avast,
  G DATA, BullGuard, Kaspersky …), 'Optimierer' (Driver Booster, CCleaner, TuneUp, Restoro …), ungewollt mitinstallierte Programme
  (PUP: McAfee WebAdvisor, Wave Browser, OneLaunch, Web Companion, µTorrent, 'Secure Browser' …) und veraltete Programme ohne
  Sicherheitsupdates (Flash Player, Silverlight, QuickTime). Funde erscheinen im Kundenbericht unter 'Weitere Hinweise'.
  Systemdiagnose und Startanalyse melden außerdem bekannte Problemtreiber (PxHlpa64.sys unter 3.1.17: Startproblem mit VBS nach Updates ab 28.10.2026).
  Die Leistungsanalyse meldet außerdem, wenn der WLAN-Hilfsprozess WlanExt.exe stetig wächst (gemeldeter Speicherverlust einiger Intel-WLAN-Treiber).
  Bloatware: vorinstallierte Werbe-Apps (Candy Crush, Booking.com …), Herstellerbeigaben (HP JumpStart, Dell Digital Delivery …) und Testversionen (CyberLink, ExpressVPN …) – auch Store-Apps – mit Empfehlung entfernen bzw. mit dem Kunden klären; Treiber-/Support-Werkzeuge des Herstellers bleiben.
  Intel Core 13./14. Gen (Desktop): Systemdiagnose und Startanalyse prüfen den Mikrocode gegen die bekannte Instabilität (Vmin Shift, mindestens 0x12F) und empfehlen sonst ein BIOS-Update. Zeigt eine betroffene CPU bereits WHEA-Fehler, Bluescreens oder Abstürze in mehreren Programmen, lautet die Empfehlung "Verdacht auf geschädigte CPU" (Belastungstest mit Fehlererkennung, ggf. Garantie).
  Hardwaretest (CPU/RAM) (Karte Tools & Konten): y-cruncher (läuft die gewählte Zeit und wird automatisch ausgewertet) bzw. Prime95 'Small FFTs' (Ergebnis wird abgefragt) – erkennt Rechenfehler instabiler/geschädigter CPUs; 'Arbeitsspeicher testen' startet die Windows-Speicherdiagnose (Test beim Neustart, Ergebnis zeigt danach die Systemdiagnose). Ergebnis im Sitzungsbericht. Programme in Tools\y-cruncher und Tools\Prime95. y-cruncher: gewerbliche Nutzung laut Lizenz nur nach Absprache mit dem Autor.
  Systemdiagnose (ab 1.36) außerdem: Secure Boot und Microsoft-Zertifikate 2023 (die Zertifikate von 2011 laufen ab Juni 2026 ab; fehlen die neuen, gibt es keine Sicherheitsupdates für den Startvorgang mehr), Windows-Aktivierung und Herstellerschlüssel im BIOS (nur maskiert), bei Windows 10 die Windows-11-Tauglichkeit (TPM 2.0, UEFI/Secure Boot, Prozessor, RAM, Datenträger), bei Notebooks der Akkuzustand (Restkapazität, Ladezyklen; Akkubericht von Windows im Kundenordner) und das letzte Ergebnis der Windows-Speicherdiagnose.
  Systemdiagnose (ab 2.04): Supportende der Windows-11-Version je Edition (z. B. 24H2 Home/Pro seit 13.10.2026 ohne Sicherheitsupdates; 60 Tage vorher Hinweis) -> Empfehlung Funktionsupdate. Fehlgeschlagene Installationen kumulativer Updates der letzten 30 Tage (Windows-Update-Verlauf, Fehlercode); bekannte Microsoft-Probleme (z. B. KB5135566 mit 0x800f081f/0x800f0989/0x800f0993) werden als solche benannt.
  Leistungsanalyse (ab 1.36): bei wenig freiem Speicher (unter 50 GB bzw. 25 %) werden die größten Ordner auf C: aufgelistet (Zeitlimit 90 s).
  Sitzungsbericht (ab 1.36): Vorher-nachher-Vergleich (freier Speicher auf C:, Programme im Autostart), wenn sich etwas deutlich geändert hat.
  Hauptfenster: in der Größe veränderbar, maximierbar und mit Windows-Snap-Layouts andockbar (Inhalt skaliert mit).
- Startprobleme analysieren (nur lesend): Protokoll der Windows-Startreparatur (SrtTrail), ausstehende Update-Vorgänge,
  Update-Verlauf (CBS.log, installierte kumulative Updates), Bluescreens mit Klartextname, Ereignisse der letzten 14 Tage
  (nur Warnungen/Fehler), Geräte mit Fehler, Startmodus (dauerhaft abgesichert?), Startprotokoll, Computerschutz.
  Ergebnis: Befunde und sortierte Empfehlungen. Abgestimmt mit der Analyse des WinLiveStick (Offline-Gegenstück).
- Treiber prüfen (nur lesend): Geräte ohne Treiber bzw. mit Fehlercode, Standard-Grafiktreiber (Microsoft Basic Display),
  Bluescreens mit auslösendem Treiber (BlueScreenView), Treiber-Ereignisse (7026, Kernel-PnP 219, Display 4101), fehlgeschlagene
  und kürzlich erfolgte Treiberinstallationen (setupapi.dev.log), nicht signierte und sehr alte Treiber, Treiber-Updates bei
  Windows Update sowie das passende Hersteller-Werkzeug (Lenovo Vantage, Dell SupportAssist, HP Support Assistant, MyASUS …).
- Treiber installieren (Windows Update): zeigt die bei "Treiber prüfen" gefundenen Treiber-Updates zur Auswahl an und
  installiert die angehakten; vorher wird ein Wiederherstellungspunkt angelegt.
- Programme aktualisieren (winget) (Karte Systemreparatur): sucht mit winget (Windows-Paketmanager / App-Installer) installierte
  Programme mit neuerer Version, zeigt sie zur Auswahl (alte -> neue Version; neue Hauptversionen sind abgewählt, da evtl.
  kostenpflichtig) und aktualisiert die angehakten still im Hintergrund; vorher Wiederherstellungspunkt. Fernwartungsprogramme
  werden nicht angezeigt. Programme mit unbekannter Version erscheinen mit Kennzeichen "Version unbekannt" (abgewählt).
  Programme, die winget nicht kennt und die sich nicht selbst aktualisieren, stehen danach im Protokoll und als Empfehlung.
  Fehlt winget: App-Installer im Microsoft Store.
- "Empfohlene Schritte" (Knopf links unter der Routine-Wartung): Checkliste aller Empfehlungen der Analysen dieser Sitzung.
  Ein Schritt wird automatisch abgehakt, sobald die zugehörige Kit-Aufgabe danach erfolgreich lief; Haken lassen sich auch von
  Hand setzen (z. B. für Schritte ohne Kit-Aufgabe). Doppelklick bzw. 'Aufgabe starten' öffnet die passende Aufgabe. Das Fenster
  bleibt offen und aktualisiert sich selbst; beim Kundenwechsel beginnt die Liste neu.
- Links unten "Computerschutz / Wiederherstellungspunkt": prüft, ob der Computerschutz für C: aktiv ist; wenn nicht, Rückfrage
  zum Einschalten (Speicherbelegung max. 2 %), danach Rückfrage, ob ein Wiederherstellungspunkt "RECOVERY" angelegt werden soll.
- Links unten "Systemwiederherstellung (Windows)": startet die Windows-Systemwiederherstellung (rstrui), sofern Punkte vorhanden sind.
- Was wurde zuletzt geändert? (ab 2.15, nur lesend): Programme, Windows-Updates, Treiber, Dienste und Neustarts der letzten 7 Tage,
  nach Tagen geordnet.
- Programmstart aufzeichnen (ab 2.15, Karte Tools, nur lesend): misst eine Minute mit, während das Problemprogramm gestartet wird.
- Leistungsanalyse (nur lesend): sucht die typischen Bremsen langsamer Geräte – HDD statt SSD, zu wenig RAM, Startdauer und
  namentliche Startbremsen laut Windows (Diagnostics-Performance), Autostart, CPU-Last über 5 s und Drosselung durch die
  Firmware (Ereignis 37), Energiesparplan, mehrere aktive Virenscanner, voller Speicher, fehlender Neustart (Schnellstart),
  Programme nach RAM zusammengefasst. Ergebnis: Befunde und sortierte Empfehlungen.
- Bereinigung (Temp & Caches): zeigt alle Teile mit Größe zum An- und Abwählen, danach eine Zusammenfassung. Teile: Benutzer-Temp und Programm-Caches (Temp älter als 7 Tage,
  Internet-, Grafik-Shader-Caches, Miniaturansichten), Browser-Caches (Chrome, Edge, Firefox, Brave, Vivaldi, Opera – Anmeldungen,
  Cookies, Lesezeichen bleiben; geöffnete Browser werden übersprungen), Windows-Temp und Fehlerberichte älter als 30 Tage (inkl. Upgrade-Reste ohne
  Rückkehrmöglichkeit), Update-Caches (Download-Cache, Übermittlungsoptimierung), Komponentenspeicher (DISM StartComponentCleanup).
  Nur falls vorhanden und nicht vorausgewählt (orange markiert): Windows.old, Speicherabbilder (Diagnosedaten), Ruhezustandsdatei. Größen werden angezeigt.
  Komponentenspeicher und Update-Download-Cache nur, wenn kein Update auf den Neustart wartet.
  Bewusst NIE bereinigt: Windows-Fehlerberichte der letzten 30 Tage, C:\Windows\Installer, WinSxS von Hand bzw. DISM /ResetBase, alte Treiber, Wiederherstellungspunkte,
  Prefetch, Schriftarten-Cache, Auslagerungsdatei.
- Windows Update pausieren: 1 bis 35 Tage (0 = Pause aufheben), z. B. nach dem Entfernen eines fehlerhaften Updates.
- Abgesicherten Modus beenden: entfernt den dauerhaften Eintrag safeboot aus der Startkonfiguration; optional
  Startprotokollierung (ntbtlog.txt) ein- oder ausschalten.
- Abgesicherter Modus: Windows kann dort keine Wiederherstellungspunkte anlegen. Das Kit sichert dann (und immer, wenn
  kein Wiederherstellungspunkt möglich ist) die Registry (SYSTEM, SOFTWARE, SAM, SECURITY, DEFAULT) im Format des
  WinLiveStick nach <Stick-Datenpartition oder C:>\WinLive_Sicherungspunkte. Zurückspielen offline mit dem WinLiveStick
  (Link 'Sicherungspunkt zurückspielen'). COMPONENTS/DRIVERS sind im laufenden Windows gesperrt.
- Windows reparieren: scheitert DISM RestoreHealth, folgen StartComponentCleanup und ein zweiter Versuch.
- Benutzerdaten sichern: vom laufenden Windows oder einer per USB angeschlossenen Kundenplatte auf ein anderes Laufwerk.
  Optional (ab 1.36) auch die Treiber von Drittherstellern in den Unterordner _Treiber (für eine Neuinstallation auf demselben
  Gerät; Installation: pnputil /add-driver *.inf /subdirs /install, siehe LIESMICH.txt im Ordner).
  Gesichert werden Desktop, Dokumente, Bilder, Musik, Videos, Downloads, verschobene Ordner (<Name>_Extern, nur einmal,
  auch wenn sie in einem anderen Benutzerordner liegen), selbst angelegte Ordner und lose Dateien im Benutzerverzeichnis
  (nie versteckte, System- oder mit "." beginnende Einträge wie.cache/.codex) und optional Browser-/Mailprofile
  (ohne Caches; Outlook nur PST, OST ist nur Zwischenspeicher). Cloud-Ordner (OneDrive, Dropbox, iCloud, Google Drive u. a.)
  werden nicht komplett gesichert: Hinweis "beim Dienst neu anmelden", nur lokal vorhandene Dateien kommen nach Cloud\.
  Je Profil kommt eine Liste der installierten Programme nach Desktop\Installierte Programme (alter PC).txt
  (landet beim Zurückspielen auf dem Desktop). Fehlerhafte Dateien stehen in Backup_Fehlerliste.txt.
- Benutzerdaten wiederherstellen: in das angemeldete Benutzerkonto, jeweils in den eigentlichen Ordner; erkennt Sicherungen
  von WinLiveStick und System-Service-Kit (auch das ältere Format mit Unterordner "Benutzer"). Doppelt gesicherte Ordner
  älterer Sicherungen (z. B. Downloads\Music = Musik_Extern) werden nur einmal zurückgespielt. Cloud-Daten nur auf Wunsch
  und nur in einen schon eingerichteten Cloud-Ordner (neuere Dateien bleiben). Es werden keine Dateien im Ziel gelöscht.
- Datenumzug (alte Platte am USB): für den NEUEN PC – die Platte des alten PCs per USB-Adapter anschließen; das alte
  Benutzerprofil wird direkt in die eigentlichen Ordner des angemeldeten Kontos kopiert (Desktop, Dokumente, Bilder, Musik,
  Videos, Downloads, eigene Ordner, lokale Cloud-Dateien, Outlook-PST, auf Wunsch Browser-/Mailprofile) und die Liste der
  installierten Programme des alten PCs auf den Desktop gelegt. Eigenes Fenster mit Ablauf (Platte, Profil, Plan prüfen,
  Umzug); Protokolle im Kundenordner (Unterordner Datenumzug). Programm: Tools\Datenumzug (LIESMICH dort).
- WLAN-Profile sichern / zurückspielen: Ablage im Kundenordner (ab 1.24) –
  Berichte-Logs\<Kunde>\<Datum Uhrzeit>\WLAN-Profile\<Computername>_<JJJJ-MM-TT_HH-mm>\*.xml (ohne festgelegten Kunden die
  alte Ablage <Laufwerk des Kits>\Datensicherung\WLAN-Profile). Sichern: netsh wlan export … key=clear
  (Kennwörter im Klartext!). Zurückspielen: Auswahl aus allen Sicherungen des aktuellen Kunden und der alten Ablage
  (neueste Kunden-Sicherung vorgeschlagen, sonst die dieses PCs; auch lose XML-Dateien oder ein anderer Ordner),
  Import für alle Benutzer; ohne WLAN-Adapter Hinweis "zuerst WLAN-Treiber installieren".
  Auf Wunsch wird die Sicherung nach vollständigem, fehlerfreiem Import gelöscht.
- BitLocker Systemlaufwerk entschlüsseln: schreibt vorher den Wiederherstellungsschlüssel ins Protokoll
  (Protokoll vertraulich behandeln), Bestätigung durch Eingabe von DEAKTIVIEREN.
- Zu lokalem Konto wechseln: öffnet die Windows-Einstellungen mit Anleitung.
- Tools: AdwCleaner, HWMonitor, Emsisoft Emergency Kit, HeavyLoad, CrystalDiskInfo (auch während einer laufenden Aufgabe).
- Weitere Tools: Programme, die zusätzlich in den Ordner Tools gelegt werden (eine exe oder ein Ordner je Programm), erkennt
  das Kit beim Start selbst und zeigt sie zum Starten an. Startet im Ordner das falsche Programm: Datei Start.txt in den
  Ordner legen (1. Zeile = Name der exe, 2. Zeile = Anzeigename).

Ordnerstruktur der Sicherung (identisch zu WinLiveStick)
  <Ziel>\Datensicherung\<Kunde>_<JJJJ-MM-TT_HHMMSS>\<Profil>\
      Desktop, Dokumente, Bilder, Musik, Videos, Downloads, <Name>_Extern,
      _Weitere_Ordner\<Ordner>, _Weitere_Dateien, Cloud\<Cloud-Ordner>,
      _Browser_Profile\<Browser>, _Mail_Profile\Thunderbird | Outlook (ältere Sicherungen: OneDrive\<Ordnername>)

Hinweise
- Rückgabecodes: 0 = abgeschlossen, 2 = abgeschlossen mit Warnungen (Details im Protokoll), 1 = Fehler.
- Im Browser gespeicherte Passwörter (Chrome, Edge, Brave, Vivaldi, Opera) sind an das alte Windows gebunden und
  nach einer Neuinstallation meist nicht lesbar – vorher per Browser-Sync oder Export sichern.
- Ablage: Beim Start Kundenname (Link "Kunde: … (Kunde wechseln)"). Mit Stick: <Stick>\Berichte-Logs\<Kunde>\<JJJJ-MM-TT_HH-MM
  Computername>\Abschlussbericht_<…> und \Logs_<…> (wie WinLiveStick), ohne Stick unter Dokumente\System-Service-Kit\Berichte-Logs.
  Kundenauswahl (ab 1.1, wie beim WinLiveStick): Name eingeben oder bekannten Kunden aus der Liste wählen (neuester zuerst,
  Doppelklick übernimmt). Getippter Name eines vorhandenen Kunden: Ja = übernehmen, Nein = anderen Namen eingeben.
- Berichte (ab 1.1, Knopf 'Berichte'): Einzelbericht = diese Sitzung (Kundenseite + Technikerteil, im Sitzungsordner).
  Abschlussbericht = ein Bericht für den Kunden: alle Sitzungen chronologisch (Service-Stick und Service-Kit), nur Kundenteil,
  Datei Berichte-Logs\<Kunde>\Abschlussbericht_<Kunde>_<Datum der ersten Sitzung>.html – gleicher Fall wird fortgeschrieben.
  Umfang: aktueller Fall (keine Pause über 14 Tage) oder alle Sitzungen. Grundlage: Kit-Aufgaben.jsonl / Stick-Aufgaben.jsonl je Sitzung.
- Netzwerk prüfen und zurücksetzen (ab 2.00, Karte Analyse): prüft Adapter, Router, DNS, Verbindungsaufbau und HTTPS-Abruf
  mehrerer Webseiten, Pfad-MTU, Proxy/PAC, hosts-Datei, Winsock-Einträge, Filtertreiber (auch Reste alter Virenscanner),
  Adapter-Filter, VPN, Firewall, TCP-Autotuning, IPv6, Uhrzeit und PCIe-Hardwarefehler (WHEA 17) am Netzwerkadapter. Option 'Prüfen und Probleme beheben': DNS-Cache, MTU,
  Proxy, hosts, Winsock, Adapter-Filter, TCP-Autotuning, Adapter-Neustart, TCP/IP (gewählte Teile; vorher Wiederherstellungs-
  punkt), danach Kontrolle. Befunde, Behebung und Empfehlungen stehen im Bericht.
- Sitzungsstand wird laufend gespeichert (Kit-Sitzung.json im Sitzungsordner): erledigte Aufgaben, empfohlene Schritte samt Haken.
  Wurde das Kit nicht regulär beendet (z. B. AdwCleaner schließt beim Bereinigen alle Programme, Neustart) oder fehlt noch
  der Bericht, fragt das Kit beim nächsten Start auf demselben PC (innerhalb von 48 Stunden): 'Sitzung fortsetzen?'.
  Eine beim Beenden noch laufende Aufgabe wird als abgebrochen geführt (ihr Protokoll bleibt erhalten).
- Einzelbericht: Seite 1 für den Kunden (verständliche Befunde, Arbeiten, Empfehlung), ab neuer A4-Seite Technikerteil
  (alle Ergebnisse, Protokollnamen, Schritt-für-Schritt-Plan).
- Optional: Datei Bericht-Kopf.txt (Firmenname, Adresse …) im Programmordner erscheint oben im Sitzungsbericht.
- Kleine Bildschirme: Das Hauptfenster passt sich an und wird scrollbar.
- Vor der Weitergabe des Kits: Tools\EEK\Logs, Reports und Quarantine leeren und Emsisoft-Signaturen aktualisieren.

Benötigte Dateien: System-Service-Kit.ps1, Start-System-Service-Kit.bat, GUI-Assets\ (Theme Service.png,
Briefkopf_neu.png, menu-*.png, system-service-kit.exe.ico), Tools\ (siehe oben).

BlueScreenView (Tools\BlueScreenView) von NirSoft (www.nirsoft.net), Freeware; wird unverändert mit allen Dateien weitergegeben.

Oberfläche (ab 1.17): Menü in vier Karten (Analyse & Optimierung, Datensicherung, Systemreparatur, Tools & Konten) mit Kunden-/Sitzungskarte. Farbpunkte: blau = nur prüfen bzw. Programm starten, grün = bereinigen/optimieren, orange = ändert das System. Hintergrund mit Karten, Symbolen und Überschriften: GUI-Assets\Theme Service.png (2560x1720).
