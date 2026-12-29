WinLiveStick – PE-Anwendungspaket (Version 1.18 Beta)

Versionszählung: Ab 08.12.2026 neu mit v1.0 (wie die öffentliche Ausgabe). Angaben wie 'ab 1.22' bzw. 'ab 2.28' in diesem
Text beziehen sich auf die frühere interne Zählung (System-Service-Kit bis 1.37, WinLiveStick bis 2.28).
Versionsschema ab 1.11: Fehlerbehebungen und kleine Änderungen +0.01 (1.11, 1.12 …), neue Aufgaben oder größere
Änderungen = nächste Hauptversion (2.00, 3.00 …). Alle Änderungen stehen in Patchnotes.txt.

Oberfläche (ab 2.28, wie im System-Service-Kit): Hauptfenster mit Karten 'Analyse & Sicherung', 'Wiederherstellung',
  'Reparatur (offline)', 'Empfehlung' (Ergebnis der letzten Analyse mit Startknopf) und 'Kunde/Sitzung'. Jede Aufgabe läuft in
  EINEM Aufgabenfenster: links der Ablauf, rechts Vorbereitung, alle Rückfragen (Laufwerk, Update, Abbild, Bestätigungen),
  Live-Protokoll und Ergebnis mit Knöpfen 'Als Nächstes' (empfohlene Folgeaufgabe, Abschlussbericht). Erledigte Aufgaben
  sind im Menü mit einem Haken markiert. Auch Kundenabfrage, Abschlussbericht (Übersicht -> Kunde -> Bemerkung -> Erstellen)
  und die Rückfragen beim Kundenwechsel/Beenden laufen in diesem Fensterstil (keine Meldungsfenster).

Prüfsummen: Beim Start vergleicht das Toolkit seine Skripte mit Pruefsummen.txt (SHA256, wird beim Abgleich der Sticks neu
  erzeugt). Bei Abweichung (geändert/fehlt/hinzugekommen) erscheint eine Warnung, gestartet wird nur nach 'Ja'.
  Ohne Pruefsummen.txt keine Prüfung. Schützt vor unvollständigen/beschädigten Kopien, nicht vor Absicht.

Menüpunkte:
- Startproblem analysieren (nur lesend): wertet SMART, SATA-Übertragungsfehler, Vollständigkeit der Windows-Registry, freien Speicher, Windows-Startreparatur (SrtTrail), unvollständige
  Update-Vorgänge, CBS.log, installierte kumulative Updates, Bluescreen-Abbilder (Minidump), System-Ereignisprotokoll
  und Startprotokoll (ntbtlog) aus, dazu Treiber: auslösender Treiber laut Bluescreen-Abbild (BlueScreenView),
  kurz vor dem Problem installierte bzw. fehlgeschlagene Treiber (setupapi.dev.log) und veränderte Treiberdateien; nennt Befunde mit Begründung und bietet die empfohlene Aufgabe direkt zum Start an.
  Prüft zusätzlich auf Zusatzsoftware: Abo-Virenschutz (TotalAV, McAfee, Norton, AVG, Avast, G DATA, BullGuard, Kaspersky …),
  'Optimierer' (Driver Booster, CCleaner …), ungewollt mitinstallierte Programme (PUP: McAfee WebAdvisor, Wave Browser, OneLaunch,
  µTorrent …) und veraltete Programme (Flash Player, Silverlight, QuickTime) -> Abschlussbericht 'Weitere Hinweise (nicht kritisch)'.
  Befunde zusätzlich in WinRE_Logs\Diagnose_<Zeitstempel>\WinRE_Diagnose_Befunde.txt.
  Bekannte Problemtreiber: PxHlpa64.sys unter Version 3.1.17 (alte Roxio/Sonic/Corel-Brennsoftware, Photoshop Elements) verhindert mit VBS seit den Updates ab 28.10.2026 den Start -> Empfehlung "Treiber deaktivieren" (umbenennen).
  Bloatware: erkennt offline auch vorinstallierte Werbe-Apps, Herstellerbeigaben und Testversionen (inkl. Store-Apps aus Program Files\WindowsApps) -> Hinweis mit Empfehlung im Abschlussbericht.
  Intel Core 13./14. Gen (Desktop): prüft den Mikrocode gegen die bekannte Instabilität (Vmin Shift, mindestens 0x12F) -> Empfehlung BIOS-Update; mit WHEA-Fehlern bzw. mehreren Bluescreens -> "Verdacht auf geschädigte CPU" (Belastungstest, ggf. Garantie).
  Secure Boot: zeigt, ob die Microsoft-Zertifikate 2023 in der Firmware stehen (die von 2011 laufen ab Juni 2026 ab; kein Startproblem, aber keine Sicherheitsupdates für den Startvorgang mehr). Windows-Schlüssel des Herstellers im BIOS (nur maskiert): wichtig vor einer Neuinstallation.
  Windows-Version (ab 1.14): Supportende der Windows-11-Version je Edition (z. B. 24H2 Home/Pro seit 13.10.2026 ohne Sicherheitsupdates) -> Hinweis "Windows-Funktionsupdate installieren" (keine Startursache).

Stick startet nicht (Secure Boot): Auf PCs mit aktualisiertem Secure Boot (Zertifikate 2023, altes Zertifikat 'Windows Production PCA 2011'
  gesperrt) startet ein PE mit altem Startmanager nicht (Secure-Boot-Verletzung) bzw. meldet 0xc0430001, wenn \EFI\Microsoft\Boot\boot.stl
  fehlt oder nicht passt. Abhilfe: PE mit aktuellen Windows-Startdateien neu bauen (Startmanager 'Windows UEFI CA 2023' + boot.stl).
  Notbehelf nur im Einzelfall: Secure Boot am Kunden-PC kurz ausschalten und danach wieder einschalten (BitLocker-Schlüssel bereithalten).
  USB-Sync zeigt beim Abgleich, womit der Startmanager des Sticks und der PhoenixPE-Ausgabe signiert ist und ob boot.stl vorhanden ist.
- BitLocker: Findet eine Aufgabe kein Windows, weil das Laufwerk mit BitLocker gesperrt ist, fragt das Toolkit den Wiederherstellungsschlüssel ab (48 Ziffern, Schlüssel-ID wird angezeigt) und entsperrt es. Der Schlüssel wird nicht protokolliert.
- Kundendaten sichern: Benutzerprofile eines nicht startenden Windows auf ein anderes Laufwerk kopieren. Je Profil zusätzlich
  Optional werden die Treiber von Drittherstellern in den Unterordner _Treiber gesichert (DISM /Export-Driver; für eine Neuinstallation auf demselben Gerät, siehe LIESMICH.txt dort).
  eine Liste der installierten Programme: <Profil>\Desktop\Installierte Programme (alter PC).txt.
- Kumulatives Update entfernen: installierte RollupFix-Pakete anzeigen, Entfernung nur nach Eingabe von ENTFERNEN.
- Vor Update-Entfernung und Reparatur: Auswertung der Windows-Startreparatur (SrtTrail: letzter erfolgreicher Start,
  Anzahl Versuche, Fehlerursache) und Prüfung auf unvollständige Update-Vorgänge (pending.xml, ExecuteState,
  RebootPending) mit Angebot, sie per DISM /RevertPendingActions zurückzunehmen.
- Bootreparatur (Startdateien): erstellt nur die Startdateien (BCDBoot) neu, ca. 1 Minute (z. B. 0xc000000e, defekte BCD).
- Offline-Windows reparieren: SMART-Prüfung des Datenträgers, CHKDSK (optional), DISM ScanHealth (prüft den Komponentenspeicher ohne Abbild),
  nur bei Schaden DISM RestoreHealth mit passender install.wim (Rückfrage: mit Abbild = empfohlen / ohne Abbild = vermutlich nicht alles reparierbar), SFC, Bootdateien (optional).
  Fehlt ein passendes Abbild (andere Sprache/Edition), kann ohne Abbild weitergemacht werden (DISM nur lokal, SFC, Startdateien).
- Problemtreiber deaktivieren (Karte Reparatur): bietet bekannte Problemtreiber an (z. B. PxHlpa64.sys unter 3.1.17, verhindert mit
  VBS den Start) oder einen Treiber per Dateiname und benennt ihn um (Endung.WinLiveStick-aus). Windows-eigene Treiber (Hersteller
  Microsoft) werden abgelehnt. Dieselbe Aufgabe zeigt deaktivierte Treiber an und benennt sie auf Wunsch zurück.
- Vor JEDER Änderung (Update-Entfernung, Bootreparatur, Offline-Reparatur): Prüfung des Computerschutzes (Wiederherstellungspunkte
  ein/aus, vorhandene Punkte) und Offline-Sicherungspunkt der Registry (SYSTEM, SOFTWARE, COMPONENTS, DRIVERS, SAM, SECURITY,
  DEFAULT + pending.xml) im Kundenordner (Berichte-Logs\<Kunde>\<Datum Uhrzeit Computer>\Sicherungspunkte; ohne Kunde <Datenpartition>\WinLive_Sicherungspunkte). Ein echter Windows-Wiederherstellungspunkt ist nur im
  laufenden Windows möglich. Menüpunkt 'Sicherungspunkt zurückspielen' (Karte Wiederherstellung) setzt die Registry zurück (DISM/SFC-Dateiänderungen nicht).
- Systemwiederherstellung (Windows) (Karte Wiederherstellung): startet die Windows-Systemwiederherstellung offline (rstrui.exe /offline:<Laufwerk>\Windows)
  mit den echten Wiederherstellungspunkten des Kunden. Prüft vorher den Computerschutz, zeigt das empfohlene Datum (vor dem letzten
  erfolgreichen Start laut SrtTrail) und legt einen Offline-Sicherungspunkt an. Offline nicht rückgängig zu machen.
- Abschlussbericht erstellen: druckfertiger Kundenbericht (HTML) aller Aufgaben der Sitzung in <Datenpartition>\Berichte.
  Berichtskopf wie im System-Service-Kit: Briefkopf (Briefkopf.png), Kunde/Datum/Computername und kompakte System- und
  Hardwareausstattung (Gerät, Windows, CPU, Mainboard/BIOS, RAM, Grafikkarte(n) aus dem Kunden-Windows, Festplatten).
  Ab 1.1 'Bericht erstellen' mit Auswahl: Einzelbericht (diese Sitzung, mit Technikerteil) oder Abschlussbericht (alle Sitzungen
  des Kunden von Service-Stick und Service-Kit chronologisch, nur Kundenteil; Berichte-Logs\<Kunde>\Abschlussbericht_<Kunde>_<Datum>.html,
  gleicher Fall wird fortgeschrieben). Jede Aufgabe wird dafür auch in <Sitzungsordner>\Stick-Aufgaben.jsonl gespeichert.
  Optional: Datei Bericht-Kopf.txt (Firmenname/Adresse) im Programmordner erscheint unter dem Briefkopf.

Ablage (ab 2.11): Beim Start fragt das Toolkit den Kundennamen ab (Link "Kunde wechseln" in der Karte Kunde/Sitzung für das nächste Gerät).
  <Datenpartition>\Berichte-Logs\<Kunde>\<JJJJ-MM-TT_HH-MM Computername>\Abschlussbericht_<…>  und  \Logs_<…>
  Bekannte Kunden werden unter dem Eingabefeld vorgeschlagen (anklicken). Gibt es den Kunden schon: Übernehmen = neue Ablage im Kundenordner, Anderer Name = zurück zur Eingabe.
  Nach einem Neustart des PE wird der letzte Kunde (noch ohne Abschlussbericht) zum Weitermachen angeboten.
Abschlussbericht: Seite 1 für den Kunden (verständliche Befunde, durchgeführte Arbeiten, empfohlene Reparatur),
  ab neuer A4-Seite der Technikerteil (detaillierte Befunde, Protokollauszüge, Schritt-für-Schritt-Plan).

Die Windows-Abbilder (install.wim, install_win10.wim, ggf. install_win11.wim) liegen separat im Ordner sources
der NTFS-Datenpartition und sind nicht Teil dieses Pakets.
Protokolle jeder Aufgabe: im Logs-Ordner des Kunden (ohne Kunde wie früher <Datenpartition>\WinRE_Logs).

Benötigte Dateien im Programmordner: WinLiveStick.ps1, Start-WinLiveStick.bat, WinLive-Repair-Toolkit.ico,
Theme WinLiveStick.png (Hintergrund), Briefkopf.png.
Für die SMART-Prüfung wird CrystalDiskInfo unter Programs\CrystalDiskInfo genutzt (fehlt es, prüft das Toolkit nur per Windows-SMART).

BlueScreenView (Unterordner BlueScreenView) von NirSoft (www.nirsoft.net), Freeware; wird unverändert mit allen Dateien weitergegeben.
