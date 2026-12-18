/* System-Service-Kit – QR-Code mit russischer Fassung des Kundenteils (seit 18.12.2026).
   Gemeinsame Datei für Python-Kit (assets\bericht-qr-ru.js) und PowerShell-Kit (GUI-Assets\bericht-qr-ru.js) –
   bei Änderungen beide Kopien gleich halten.
   Der Bericht enthält <script type="application/json" id="qr-ru-data"> mit den deutschen Kundensätzen und
   <div id="qr-ru-code">. Dieses Skript übersetzt die Sätze, baut daraus einen Text und zeichnet den QR-Code (SVG).
   Alles läuft lokal im Browser, es wird nichts ins Internet gesendet. Der Text steht vollständig im QR-Code:
   Beim Scannen zeigt das Handy ihn direkt an (ohne Internet).
   QR-Erzeuger: Byte-Modus mit UTF-8-Kennung (ECI 26), Fehlerkorrektur L/M, Versionen 1–40
   (nach dem Verfahren von Project Nayuki „QR Code generator library“, MIT-Lizenz, neu geschrieben). */
(function () {
  "use strict";

  // ---------------------------------------------------------------- QR-Erzeuger
  var ECC_PER_BLOCK = {
    L: [-1, 7, 10, 15, 20, 26, 18, 20, 24, 30, 18, 20, 24, 26, 30, 22, 24, 28, 30, 28, 28, 28, 28, 30, 30, 26, 28, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30, 30],
    M: [-1, 10, 16, 26, 18, 24, 16, 18, 22, 22, 26, 30, 22, 22, 24, 24, 28, 28, 26, 26, 26, 26, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28]
  };
  var NUM_BLOCKS = {
    L: [-1, 1, 1, 1, 1, 1, 2, 2, 2, 2, 4, 4, 4, 4, 4, 6, 6, 6, 6, 7, 8, 8, 9, 9, 10, 12, 12, 12, 13, 14, 15, 16, 17, 18, 19, 19, 20, 21, 22, 24, 25],
    M: [-1, 1, 1, 1, 2, 2, 4, 4, 4, 5, 5, 5, 8, 9, 9, 10, 10, 11, 13, 14, 16, 17, 17, 18, 20, 21, 23, 25, 26, 28, 29, 31, 33, 35, 37, 38, 40, 43, 45, 47, 49]
  };
  var FORMAT_BITS = { L: 1, M: 0 };

  function rawDataModules(ver) {
    var r = (16 * ver + 128) * ver + 64;
    if (ver >= 2) {
      var na = Math.floor(ver / 7) + 2;
      r -= (25 * na - 10) * na - 55;
      if (ver >= 7) r -= 36;
    }
    return r;
  }
  function dataCodewords(ver, ecl) {
    return Math.floor(rawDataModules(ver) / 8) - ECC_PER_BLOCK[ecl][ver] * NUM_BLOCKS[ecl][ver];
  }
  function gfMul(x, y) {
    var z = 0;
    for (var i = 7; i >= 0; i--) {
      z = (z << 1) ^ ((z >>> 7) * 0x11D);
      z ^= ((y >>> i) & 1) * x;
    }
    return z & 0xFF;
  }
  function rsDivisor(degree) {
    var res = [];
    for (var i = 0; i < degree - 1; i++) res.push(0);
    res.push(1);
    var root = 1;
    for (i = 0; i < degree; i++) {
      for (var j = 0; j < res.length; j++) {
        res[j] = gfMul(res[j], root);
        if (j + 1 < res.length) res[j] ^= res[j + 1];
      }
      root = gfMul(root, 0x02);
    }
    return res;
  }
  function rsRemainder(data, div) {
    var res = div.map(function () { return 0; });
    data.forEach(function (b) {
      var f = b ^ res.shift();
      res.push(0);
      div.forEach(function (c, i) { res[i] ^= gfMul(c, f); });
    });
    return res;
  }
  function utf8(s) {
    if (typeof TextEncoder !== "undefined") return Array.prototype.slice.call(new TextEncoder().encode(s));
    var e = unescape(encodeURIComponent(s)), out = [];
    for (var i = 0; i < e.length; i++) out.push(e.charCodeAt(i));
    return out;
  }

  function encode(text) {
    var bytes = utf8(text), ver, ecl = "L";
    function bitsNeeded(v) { return 12 + 4 + (v < 10 ? 8 : 16) + bytes.length * 8; }   // ECI(4+8) + Modus + Länge + Daten
    for (ver = 1; ver <= 40; ver++) if (bitsNeeded(ver) <= dataCodewords(ver, "L") * 8) break;
    if (ver > 40) return null;
    if (bitsNeeded(ver) <= dataCodewords(ver, "M") * 8) ecl = "M";
    // Bitstrom
    var bb = [];
    function put(val, len) { for (var i = len - 1; i >= 0; i--) bb.push((val >>> i) & 1); }
    put(7, 4); put(26, 8);                                  // ECI 26 = UTF-8
    put(4, 4); put(bytes.length, ver < 10 ? 8 : 16);         // Byte-Modus
    bytes.forEach(function (b) { put(b, 8); });
    var cap = dataCodewords(ver, ecl) * 8;
    put(0, Math.min(4, cap - bb.length));
    put(0, (8 - bb.length % 8) % 8);
    for (var pad = 0xEC; bb.length < cap; pad ^= 0xEC ^ 0x11) put(pad, 8);
    var data = [];
    for (var i = 0; i < bb.length; i += 8) {
      var v = 0;
      for (var k = 0; k < 8; k++) v = (v << 1) | bb[i + k];
      data.push(v);
    }
    // Fehlerkorrektur und Verschachtelung
    var nb = NUM_BLOCKS[ecl][ver], eccLen = ECC_PER_BLOCK[ecl][ver], raw = Math.floor(rawDataModules(ver) / 8);
    var nShort = nb - raw % nb, shortLen = Math.floor(raw / nb), div = rsDivisor(eccLen), blocks = [], pos = 0;
    for (i = 0; i < nb; i++) {
      var dat = data.slice(pos, pos + shortLen - eccLen + (i < nShort ? 0 : 1));
      pos += dat.length;
      var ecc = rsRemainder(dat, div);
      if (i < nShort) dat.push(0);
      blocks.push(dat.concat(ecc));
    }
    var all = [];
    for (i = 0; i < blocks[0].length; i++)
      for (var j = 0; j < blocks.length; j++)
        if (i !== shortLen - eccLen || j >= nShort) all.push(blocks[j][i]);

    // Matrix
    var size = ver * 4 + 17, m = [], fn = [];
    for (i = 0; i < size; i++) { m.push(new Array(size).fill(false)); fn.push(new Array(size).fill(false)); }
    function setF(x, y, dark) { m[y][x] = dark; fn[y][x] = true; }
    for (i = 0; i < size; i++) { setF(6, i, i % 2 === 0); setF(i, 6, i % 2 === 0); }
    function finder(cx, cy) {
      for (var dy = -4; dy <= 4; dy++) for (var dx = -4; dx <= 4; dx++) {
        var d = Math.max(Math.abs(dx), Math.abs(dy)), x = cx + dx, y = cy + dy;
        if (x >= 0 && x < size && y >= 0 && y < size) setF(x, y, d !== 2 && d !== 4);
      }
    }
    finder(3, 3); finder(size - 4, 3); finder(3, size - 4);
    var al = [];
    if (ver > 1) {
      var na = Math.floor(ver / 7) + 2, step = Math.floor((ver * 8 + na * 3 + 5) / (na * 4 - 4)) * 2;
      al = [6];
      for (var p = size - 7; al.length < na; p -= step) al.splice(1, 0, p);
    }
    for (i = 0; i < al.length; i++) for (j = 0; j < al.length; j++) {
      if ((i === 0 && j === 0) || (i === 0 && j === al.length - 1) || (i === al.length - 1 && j === 0)) continue;
      for (var dy2 = -2; dy2 <= 2; dy2++) for (var dx2 = -2; dx2 <= 2; dx2++)
        setF(al[i] + dx2, al[j] + dy2, Math.max(Math.abs(dx2), Math.abs(dy2)) !== 1);
    }
    function formatBits(mask) {
      var d = FORMAT_BITS[ecl] << 3 | mask, rem = d;
      for (var q = 0; q < 10; q++) rem = (rem << 1) ^ ((rem >>> 9) * 0x537);
      var bits = (d << 10 | rem) ^ 0x5412, b = function (n) { return ((bits >>> n) & 1) !== 0; };
      for (q = 0; q <= 5; q++) setF(8, q, b(q));
      setF(8, 7, b(6)); setF(8, 8, b(7)); setF(7, 8, b(8));
      for (q = 9; q < 15; q++) setF(14 - q, 8, b(q));
      for (q = 0; q < 8; q++) setF(size - 1 - q, 8, b(q));
      for (q = 8; q < 15; q++) setF(8, size - 15 + q, b(q));
      setF(8, size - 8, true);
    }
    formatBits(0);
    if (ver >= 7) {
      var rem = ver;
      for (i = 0; i < 12; i++) rem = (rem << 1) ^ ((rem >>> 11) * 0x1F25);
      var vb = ver << 12 | rem;
      for (i = 0; i < 18; i++) {
        var c = ((vb >>> i) & 1) !== 0, a = size - 11 + i % 3, bq = Math.floor(i / 3);
        setF(a, bq, c); setF(bq, a, c);
      }
    }
    // Daten im Zickzack
    var bit = 0;
    for (var right = size - 1; right >= 1; right -= 2) {
      if (right === 6) right = 5;
      for (var vert = 0; vert < size; vert++) for (j = 0; j < 2; j++) {
        var x = right - j, up = ((right + 1) & 2) === 0, y = up ? size - 1 - vert : vert;
        if (!fn[y][x] && bit < all.length * 8) {
          m[y][x] = ((all[bit >>> 3] >>> (7 - (bit & 7))) & 1) !== 0;
          bit++;
        }
      }
    }
    function applyMask(mask) {
      for (var y = 0; y < size; y++) for (var x = 0; x < size; x++) {
        if (fn[y][x]) continue;
        var inv;
        switch (mask) {
          case 0: inv = (x + y) % 2 === 0; break;
          case 1: inv = y % 2 === 0; break;
          case 2: inv = x % 3 === 0; break;
          case 3: inv = (x + y) % 3 === 0; break;
          case 4: inv = (Math.floor(x / 3) + Math.floor(y / 2)) % 2 === 0; break;
          case 5: inv = x * y % 2 + x * y % 3 === 0; break;
          case 6: inv = (x * y % 2 + x * y % 3) % 2 === 0; break;
          default: inv = ((x + y) % 2 + x * y % 3) % 2 === 0;
        }
        if (inv) m[y][x] = !m[y][x];
      }
    }
    function penalty() {
      var s = 0, dark = 0, x, y;
      function lineScore(get) {
        var r = 0, run = 1, prev = get(0), seq = prev ? "1" : "0";
        for (var q = 1; q < size; q++) {
          var c = get(q); seq += c ? "1" : "0";
          if (c === prev) { run++; } else { if (run >= 5) r += run - 2; run = 1; prev = c; }
        }
        if (run >= 5) r += run - 2;
        var pat = /(?=(10111010000|00001011101))/g;
        while (pat.exec(seq)) { r += 40; pat.lastIndex++; }
        return r;
      }
      for (y = 0; y < size; y++) s += lineScore(function (q) { return m[y][q]; });
      for (x = 0; x < size; x++) s += lineScore(function (q) { return m[q][x]; });
      for (y = 0; y < size - 1; y++) for (x = 0; x < size - 1; x++) {
        var c = m[y][x];
        if (c === m[y][x + 1] && c === m[y + 1][x] && c === m[y + 1][x + 1]) s += 3;
      }
      for (y = 0; y < size; y++) for (x = 0; x < size; x++) if (m[y][x]) dark++;
      s += Math.floor(Math.abs(dark * 20 - size * size * 10) / (size * size)) * 10;
      return s;
    }
    var best = 0, bestScore = Infinity;
    for (var mk = 0; mk < 8; mk++) {
      applyMask(mk); formatBits(mk);
      var sc = penalty();
      if (sc < bestScore) { best = mk; bestScore = sc; }
      applyMask(mk);
    }
    applyMask(best); formatBits(best);
    return { size: size, modules: m, version: ver, ecl: ecl, mask: best };
  }

  function toSvg(qr, border) {
    var n = qr.size + border * 2, d = [];
    for (var y = 0; y < qr.size; y++) for (var x = 0; x < qr.size; x++)
      if (qr.modules[y][x]) d.push("M" + (x + border) + "," + (y + border) + "h1v1h-1z");
    return '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ' + n + " " + n + '" shape-rendering="crispEdges">' +
      '<rect width="100%" height="100%" fill="#fff"/><path d="' + d.join("") + '" fill="#000"/></svg>';
  }

  // ---------------------------------------------------------------- Übersetzung (Kundensätze, Sie-Form -> „Вы“)
  var RU = {
    // Befunde
    "Auf dem Computer läuft Windows 10. Es erhält seit Oktober 2025 keine regulären Sicherheitsupdates mehr.": "На компьютере установлена Windows 10. С октября 2025 года она больше не получает регулярных обновлений безопасности.",
    "Auf der Festplatte wurden Fehler im Dateisystem festgestellt.": "На диске обнаружены ошибки файловой системы.",
    "Der Akku hat deutlich an Kapazität verloren – die Laufzeit ist kürzer als im Neuzustand.": "Аккумулятор заметно потерял ёмкость – время работы меньше, чем у нового.",
    "Der Arbeitsspeicher ist dauerhaft fast voll.": "Оперативная память постоянно почти заполнена.",
    "Der Arbeitsspeicher ist defekt – der Speichertest hat Fehler gefunden.": "Оперативная память неисправна – тест памяти обнаружил ошибки.",
    "Der Arbeitsspeicher reicht für diese Windows-Version nicht aus.": "Оперативной памяти недостаточно для этой версии Windows.",
    "Der Arbeitsspeicher reicht zeitweise nicht aus.": "Оперативной памяти временами не хватает.",
    "Der Computer friert ein und musste mehrfach hart ausgeschaltet werden.": "Компьютер зависает, его несколько раз приходилось выключать принудительно.",
    "Der Computer hat sich mehrfach unerwartet ausgeschaltet bzw. neu gestartet.": "Компьютер несколько раз неожиданно выключался или перезагружался.",
    "Der Computer hatte keine funktionierende Netzwerkverbindung.": "У компьютера не было работающего сетевого подключения.",
    "Der Computer stürzt beim Energiesparen bzw. Aufwachen ab.": "Компьютер даёт сбой при переходе в спящий режим или при выходе из него.",
    "Der Computer wurde lange nicht neu gestartet.": "Компьютер давно не перезагружался.",
    "Der Computerschutz (Wiederherstellungspunkte) ist ausgeschaltet.": "Защита системы (точки восстановления) отключена.",
    "Der Energiesparmodus bremst den Computer.": "Режим энергосбережения замедляет компьютер.",
    "Der Grafiktreiber fehlt – die Bildschirmdarstellung ist eingeschränkt.": "Отсутствует драйвер видеокарты – изображение на экране ограничено.",
    "Der Grafiktreiber stürzt wiederholt ab.": "Драйвер видеокарты неоднократно даёт сбой.",
    "Der Netzwerkanschluss des Computers meldet wiederholt Übertragungsfehler auf Hardware-Ebene. Das kann Verbindungsabbrüche und Zeitüberschreitungen beim Laden von Webseiten verursachen.": "Сетевой порт компьютера неоднократно сообщает об аппаратных ошибках передачи. Это может вызывать обрывы связи и задержки при загрузке веб-страниц.",
    "Der Prozessor wird gebremst (Überhitzung oder Stromversorgung).": "Процессор замедляется (перегрев или проблемы с питанием).",
    "Die Abstürze passen zu einem bekannten, vom Hersteller bestätigten Schaden dieser Intel-Prozessorserie. Ob der Prozessor bereits geschädigt ist, klärt ein Belastungstest.": "Сбои соответствуют известному, подтверждённому производителем дефекту этой серии процессоров Intel. Повреждён ли процессор, покажет нагрузочный тест.",
    "Die Festplatte ist fast voll.": "Диск почти заполнен.",
    "Die Festplatte meldet einen drohenden Ausfall. Ihre Daten sind gefährdet.": "Диск сообщает о скором выходе из строя. Ваши данные под угрозой.",
    "Die Festplatte reagiert zeitweise nicht – der Computer hängt dann.": "Диск временами не отвечает – компьютер при этом зависает.",
    "Die Firewall blockiert ausgehende Internetverbindungen.": "Брандмауэр блокирует исходящие интернет-подключения.",
    "Die Internetverbindung hat große Datenpakete verloren. Deshalb ließen sich viele Webseiten nicht laden (Zeitüberschreitung), während einzelne Seiten wie Google funktionierten.": "Интернет-соединение теряло большие пакеты данных. Поэтому многие сайты не загружались (тайм-аут), хотя отдельные сайты, например Google, работали.",
    "Die Sicherheitszertifikate für den Windows-Start (Secure Boot) sind veraltet; neue Sicherheitsupdates für den Startvorgang kommen so nicht an.": "Сертификаты безопасности для запуска Windows (Secure Boot) устарели; новые обновления безопасности загрузки не устанавливаются.",
    "Die Uhrzeit des Computers ist falsch; sichere Webseiten lassen sich dann nicht öffnen.": "Время на компьютере неверное; защищённые сайты при этом не открываются.",
    "Die eingebaute Reparaturfunktion von Windows ist ausgeschaltet.": "Встроенная функция восстановления Windows отключена.",
    "Die installierte Windows-11-Version erhält keine Sicherheitsupdates mehr.": "Установленная версия Windows 11 больше не получает обновлений безопасности.",
    "Ein Gerätetreiber hat Abstürze (Bluescreens) verursacht.": "Драйвер устройства вызывал сбои (синий экран).",
    "Ein Programm hat sich in die Netzwerkfunktionen von Windows eingeklinkt (typisch für Werbe- oder alte Schutzprogramme).": "Программа встроилась в сетевые функции Windows (типично для рекламных или старых защитных программ).",
    "Ein Windows-Update lässt sich nicht installieren; der Computer bleibt dadurch auf einem älteren Sicherheitsstand.": "Обновление Windows не устанавливается; из-за этого компьютер остаётся на устаревшем уровне безопасности.",
    "Ein Windows-Update wartet auf seinen Abschluss.": "Обновление Windows ожидает завершения.",
    "Ein fehlerhaftes Windows-Update verursacht Probleme.": "Неисправное обновление Windows вызывает проблемы.",
    "Eine VPN- bzw. Tunnelverbindung ist aktiv und leitet den Internetverkehr um.": "Активно VPN- или туннельное подключение, которое перенаправляет интернет-трафик.",
    "Einzelne Programme reagieren häufig nicht mehr.": "Отдельные программы часто перестают отвечать.",
    "Einzelne Treiberinstallationen sind fehlgeschlagen.": "Установка некоторых драйверов не удалась.",
    "Es ist ein Treiber ohne gültige digitale Signatur installiert.": "Установлен драйвер без действительной цифровой подписи.",
    "Für einzelne Geräte ist kein Treiber installiert.": "Для некоторых устройств не установлен драйвер.",
    "Für einzelne Geräte stehen neuere Treiber bereit.": "Для некоторых устройств доступны более новые драйверы.",
    "In den Internetoptionen ist ein Umleitungsserver (Proxy) eingetragen; so etwas stammt oft von Werbeprogrammen.": "В настройках интернета указан прокси-сервер; обычно это следствие рекламных программ.",
    "In einer Windows-Systemdatei (hosts) sind Umleitungen für Internetadressen eingetragen.": "В системном файле Windows (hosts) прописаны перенаправления интернет-адресов.",
    "Internetadressen konnten nicht zuverlässig aufgelöst werden (DNS).": "Интернет-адреса не удавалось надёжно определить (DNS).",
    "Mehrere Webseiten waren nicht erreichbar, weil die Verbindung dorthin nicht aufgebaut werden konnte.": "Несколько сайтов были недоступны, так как не удавалось установить соединение.",
    "Mindestens ein Gerät funktioniert nicht richtig (Treiberproblem).": "Как минимум одно устройство работает неправильно (проблема с драйвером).",
    "Mindestens ein Gerät funktioniert wegen eines Treiberproblems nicht richtig.": "Как минимум одно устройство работает неправильно из-за проблемы с драйвером.",
    "Reste eines früher installierten Virenschutzprogramms greifen noch in den Internetverkehr ein.": "Остатки ранее установленного антивируса всё ещё вмешиваются в интернет-трафик.",
    "Viele Webseiten ließen sich nicht laden (Zeitüberschreitung), obwohl eine Internetverbindung bestand.": "Многие сайты не загружались (тайм-аут), хотя подключение к интернету было.",
    "Windows hat Hardwarefehler (Prozessor, Arbeitsspeicher oder Mainboard) protokolliert.": "Windows зарегистрировала аппаратные ошибки (процессор, оперативная память или материнская плата).",
    "Windows ist mit Bluescreens abgestürzt.": "Windows аварийно завершалась с синим экраном.",
    "Windows ist nicht aktiviert.": "Windows не активирована.",
    "Windows liegt auf einer älteren, langsamen Festplatte (HDD).": "Windows установлена на старом, медленном жёстком диске (HDD).",
    "Windows startet dauerhaft im abgesicherten Modus.": "Windows постоянно запускается в безопасном режиме.",
    "Windows startet sehr langsam.": "Windows запускается очень медленно.",
    "Windows-Systemdateien sind beschädigt.": "Системные файлы Windows повреждены.",
    "Zu viele Programme starten automatisch mit Windows.": "Слишком много программ запускается автоматически вместе с Windows.",
    "Zwei Virenschutzprogramme laufen gleichzeitig und bremsen sich gegenseitig.": "Одновременно работают два антивируса и мешают друг другу.",
    // Kundensätze aus den Protokollen
    "Beschädigte Windows-Systemdateien wurden gefunden und repariert.": "Повреждённые системные файлы Windows найдены и восстановлены.",
    "Einige Windows-Systemdateien sind beschädigt.": "Некоторые системные файлы Windows повреждены.",
    "Einige beschädigte Windows-Systemdateien ließen sich nicht reparieren.": "Некоторые повреждённые системные файлы Windows восстановить не удалось.",
    "Auf der Festplatte wurden Fehler im Dateisystem gefunden.": "На диске найдены ошибки файловой системы.",
    "Kleinere Fehler im Dateisystem der Festplatte wurden während der Prüfung automatisch behoben.": "Небольшие ошибки файловой системы диска были автоматически исправлены во время проверки.",
    "Die automatische Laufwerkspflege von Windows war ausgeschaltet und sollte wieder eingeschaltet werden.": "Автоматическое обслуживание дисков Windows было отключено; его следует снова включить.",
    "Der Zwischenspeicher eines geöffneten Browsers wurde nicht bereinigt (Browser war geöffnet).": "Кэш открытого браузера не был очищен (браузер был открыт).",
    "Der WLAN-Treiber belegt mit der Zeit immer mehr Arbeitsspeicher (bekanntes Problem einiger Intel-WLAN-Treiber). Ein Neustart behebt das vorübergehend; wir empfehlen den WLAN-Treiber des Geräteherstellers.": "Драйвер Wi-Fi со временем занимает всё больше оперативной памяти (известная проблема некоторых драйверов Intel Wi-Fi). Перезагрузка временно помогает; мы рекомендуем драйвер Wi-Fi от производителя устройства.",
    "Der Prozessor gehört zu einer Intel-Serie mit bekanntem, vom Hersteller bestätigtem Stabilitätsfehler, und Windows zeigt bereits passende Abstürze bzw. Hardwarefehler. Der Prozessor kann geschädigt sein; ein Belastungstest klärt das, ein Austausch erfolgt dann über die Herstellergarantie.": "Процессор относится к серии Intel с известным, подтверждённым производителем дефектом стабильности, и Windows уже показывает соответствующие сбои или аппаратные ошибки. Процессор может быть повреждён; это покажет нагрузочный тест, замена выполняется по гарантии производителя.",
    "Der Prozessor gehört zu einer Intel-Serie mit bekanntem, vom Hersteller bestätigtem Stabilitätsfehler. Ein BIOS-Update schützt ihn vor Schäden; wir empfehlen es zeitnah.": "Процессор относится к серии Intel с известным, подтверждённым производителем дефектом стабильности. Обновление BIOS защищает его от повреждений; рекомендуем выполнить его в ближайшее время.",
    "Auf dem Computer ist ein veralteter Treiber eines älteren Brenn- bzw. Bildbearbeitungsprogramms installiert. Mit den aktuellen Windows-Updates kann er verhindern, dass Windows startet (von Microsoft bestätigter Fehler).": "На компьютере установлен устаревший драйвер старой программы для записи дисков или обработки изображений. С текущими обновлениями Windows он может помешать запуску Windows (ошибка подтверждена Microsoft).",
    "Outlook-Postfächer werden nach der Anmeldung in Outlook automatisch neu geladen; dafür werden die Zugangsdaten der E-Mail-Konten benötigt.": "Почтовые ящики Outlook загрузятся заново автоматически после входа в Outlook; для этого нужны данные доступа к почтовым учётным записям.",
    // Empfehlungen
    "Abgesicherten Modus beenden und normal starten": "Выйти из безопасного режима и запустить Windows обычным образом",
    "Aktualisieren bzw. Neuinstallation der Gerätetreiber": "Обновление или переустановка драйверов устройств",
    "Aktualisieren bzw. Neuinstallation der betroffenen Programme": "Обновление или переустановка затронутых программ",
    "Aktualisieren bzw. Neuinstallation des Treibers, der die Abstürze verursacht": "Обновление или переустановка драйвера, вызывающего сбои",
    "Aktualisieren der Secure-Boot-Zertifikate (Windows-Update bzw. BIOS-Update)": "Обновление сертификатов Secure Boot (обновление Windows или BIOS)",
    "Aktualisieren von Treibern und BIOS, Energieoptionen anpassen": "Обновление драйверов и BIOS, настройка параметров электропитания",
    "Arbeitsspeicher aufrüsten": "Увеличить объём оперативной памяти",
    "Arbeitsspeicher aufrüsten bzw. Hintergrundprogramme reduzieren": "Увеличить объём оперативной памяти или сократить фоновые программы",
    "Austausch der Festplatte gegen eine schnelle SSD": "Замена жёсткого диска на быстрый SSD",
    "Austausch des Akkus": "Замена аккумулятора",
    "Austausch des defekten Arbeitsspeichers": "Замена неисправной оперативной памяти",
    "BIOS-Einstellungen anpassen und kostenloses Upgrade auf Windows 11": "Настройка BIOS и бесплатное обновление до Windows 11",
    "BIOS-Update und Belastungstest des Prozessors; bei Bestätigung Austausch über die Herstellergarantie": "Обновление BIOS и нагрузочный тест процессора; при подтверждении – замена по гарантии производителя",
    "BitLocker-Wiederherstellungsschlüssel sichern": "Сохранить ключ восстановления BitLocker",
    "Computer neu starten, damit die Zurücksetzung der Netzwerkeinstellungen wirksam wird": "Перезагрузить компьютер, чтобы сброс сетевых настроек вступил в силу",
    "Computerschutz (Wiederherstellungspunkte) einschalten": "Включить защиту системы (точки восстановления)",
    "DNS-Einstellungen von Computer und Router prüfen": "Проверить настройки DNS компьютера и роутера",
    "Datum, Uhrzeit und Zeitzone korrigieren": "Исправить дату, время и часовой пояс",
    "Energieplan auf „Ausbalanciert“ stellen": "Установить схему электропитания «Сбалансированная»",
    "Entfernen des fehlerhaften Windows-Updates": "Удаление неисправного обновления Windows",
    "Ersatz bzw. Aufrüstung des Geräts besprechen (Windows 11 ist so nicht möglich)": "Обсудить замену или модернизацию устройства (Windows 11 в текущем виде невозможна)",
    "Festplatte aufräumen und Speicher freigeben": "Очистить диск и освободить место",
    "Firewall- und Router-Einstellungen prüfen": "Проверить настройки брандмауэра и роутера",
    "Hardwaretest (Arbeitsspeicher, Temperatur) und BIOS-Update": "Проверка оборудования (оперативная память, температура) и обновление BIOS",
    "Installation des aktuellen Windows-Funktionsupdates": "Установка актуального функционального обновления Windows",
    "Installation des passenden Grafiktreibers": "Установка подходящего драйвера видеокарты",
    "Kostenloses Upgrade auf Windows 11": "Бесплатное обновление до Windows 11",
    "Netzwerkeinstellungen zurücksetzen und störende Schutz- bzw. Werbeprogramme entfernen": "Сбросить сетевые настройки и удалить мешающие защитные или рекламные программы",
    "Netzwerkfunktionen von Windows zurücksetzen": "Сбросить сетевые функции Windows",
    "Netzwerktreiber und BIOS aktualisieren, Netzwerkanschluss prüfen": "Обновить сетевой драйвер и BIOS, проверить сетевой порт",
    "Netzwerkverbindung (Kabel/WLAN, Router, Treiber) prüfen": "Проверить сетевое подключение (кабель/Wi-Fi, роутер, драйвер)",
    "Neuinstallation des Grafiktreibers": "Переустановка драйвера видеокарты",
    "Neustart des Computers": "Перезагрузка компьютера",
    "Paketgröße (MTU) der Netzwerkverbindung anpassen": "Настроить размер пакета (MTU) сетевого подключения",
    "Prüfen, ob ein Upgrade auf Windows 11 möglich ist": "Проверить, возможно ли обновление до Windows 11",
    "Prüfung von Festplatte, Anschluss und Speichertreibern": "Проверка диска, его подключения и драйверов накопителя",
    "Prüfung von Kühlung, Arbeitsspeicher und Treibern": "Проверка охлаждения, оперативной памяти и драйверов",
    "Reinigung und Prüfung der Kühlung bzw. Stromversorgung": "Чистка и проверка охлаждения и питания",
    "Reparatur der Windows-Systemdateien": "Восстановление системных файлов Windows",
    "Reparatur von Windows und erneute Installation des Updates": "Восстановление Windows и повторная установка обновления",
    "Reste des alten Virenschutzes mit dem Entfernungswerkzeug des Herstellers entfernen": "Удалить остатки старого антивируса утилитой удаления от производителя",
    "Sofortige Datensicherung und Austausch der Festplatte": "Немедленное резервное копирование данных и замена диска",
    "Umleitungen aus der hosts-Datei entfernen": "Удалить перенаправления из файла hosts",
    "Ungewollten Proxy-Eintrag entfernen": "Удалить нежелательную запись прокси",
    "Unnötige Autostart-Programme abschalten": "Отключить ненужные программы в автозагрузке",
    "VPN-Verbindung prüfen bzw. trennen": "Проверить или отключить VPN-подключение",
    "Webschutz des Virenschutzprogramms prüfen bzw. Programm aktualisieren": "Проверить веб-защиту антивируса или обновить программу",
    "Windows-Aktivierung klären": "Выяснить вопрос активации Windows",
    "Windows-Reparaturfunktion wieder einschalten": "Снова включить функцию восстановления Windows",
    "Zurücksetzen von Windows auf einen früheren, funktionierenden Stand": "Возврат Windows к более раннему рабочему состоянию",
    "Zweites Virenschutzprogramm entfernen": "Удалить второй антивирус",
    // Aufgaben
    "Windows-Systemdiagnose": "Диагностика системы Windows",
    "Startprobleme analysieren": "Анализ проблем запуска",
    "Treiber prüfen": "Проверка драйверов",
    "Computerschutz / Wiederherstellungspunkt": "Защита системы / точка восстановления",
    "Hardwaretest (CPU/RAM)": "Тест оборудования (процессор/память)",
    "Bereinigung (Temp & Caches)": "Очистка (временные файлы и кэш)",
    "Interne Laufwerke optimieren": "Оптимизация внутренних дисков",
    "Netzwerk prüfen und zurücksetzen": "Проверка и сброс сети",
    "Leistungsanalyse": "Анализ производительности",
    "Windows reparieren": "Восстановление Windows",
    "Windows-Update reparieren": "Восстановление Центра обновления Windows",
    "Kumulatives Update entfernen": "Удаление накопительного обновления",
    "Windows Update pausieren": "Приостановка обновлений Windows",
    "Abgesicherten Modus beenden": "Выход из безопасного режима",
    "Treiber installieren (Windows Update)": "Установка драйверов (Windows Update)",
    "Programme aktualisieren (winget)": "Обновление программ (winget)",
    "Routine-Wartung": "Плановое обслуживание",
    "Zu lokalem Konto wechseln": "Переход на локальную учётную запись",
    "Benutzerdaten sichern": "Резервное копирование данных пользователя",
    "Benutzerdaten wiederherstellen": "Восстановление данных пользователя",
    "WLAN-Profile sichern / zurückspielen": "Сохранение / восстановление профилей Wi-Fi",
    "Programme im Autostart": "Программы в автозагрузке",
    // Status
    "Erfolgreich abgeschlossen": "успешно",
    "Abgeschlossen mit Hinweisen": "завершено с замечаниями",
    "Abgeschlossen mit Hinweis": "завершено с замечаниями",
    "Abgebrochen – keine Änderungen": "прервано – без изменений",
    "Nicht erfolgreich": "не удалось",
    "Keine Sicherung angelegt": "резервная копия не создана",
    "Behoben: Der Treiber wurde vollständig entfernt.": "Устранено: драйвер полностью удалён.",
    "Behoben: Der Treiber wurde abgeschaltet – Windows startet wieder normal.": "Устранено: драйвер отключён – Windows снова запускается нормально.",
    "Behoben: Der Treiber wurde abgeschaltet.": "Устранено: драйвер отключён.",
    "Noch nicht behoben: Der Treiber ist weiterhin vorhanden und kann den Start von Windows jederzeit wieder verhindern.": "Ещё не устранено: драйвер по-прежнему установлен и в любой момент может снова помешать запуску Windows."
  };
  var RU_PATTERNS = [
    [/^Folgende Zusatzsoftware wurde entfernt: (.+?)\.?$/, "Удалено дополнительное ПО: $1."],
    [/^Das Virenschutzprogramm \((.+?)\) hat einzelne Wartungsschritte blockiert\..*$/, "Антивирус ($1) заблокировал отдельные шаги обслуживания. Это не страшно, но может замедлять или нарушать обновления Windows и восстановление."],
    [/^Das Programm (.+?) ist wiederholt abgestürzt \((\d+)x\)\..*$/, "Программа $1 неоднократно аварийно завершалась ($2 раз). Её следует переустановить или, если она не нужна, удалить."],
    [/^Auf dem PC wird Cloud-Speicher genutzt \((.+?)\)\..*$/, "На компьютере используется облачное хранилище ($1). Эти данные хранятся у облачного сервиса: на новой или переустановленной системе снова войдите в сервис. Локально сохранённые файлы были дополнительно скопированы."],
    [/^Im Belastungstest \((\d+) Minuten\) hat der Prozessor falsch gerechnet.*$/, "Во время нагрузочного теста ($1 мин.) процессор выдал ошибки вычислений или компьютер дал сбой. Это указывает на нестабильное или повреждённое оборудование (процессор, память, охлаждение)."],
    [/^Belastungstest von Prozessor und Arbeitsspeicher: (\d+) Minuten ohne Fehler\.$/, "Нагрузочный тест процессора и памяти: $1 мин. без ошибок."],
    [/^Ein kurzer Belastungstest \((\d+) Minuten\) lief ohne Fehler\..*$/, "Короткий нагрузочный тест ($1 мин.) прошёл без ошибок. Для надёжной оценки стабильности нужен более длительный тест (30–60 минут)."],
    [/^Der Akku hat noch (\d+) % seiner ursprünglichen Kapazität \(normale Alterung.*$/, "Аккумулятор сохранил $1 % исходной ёмкости (нормальный износ, замена пока не нужна)."],
    [/^Netzwerkeinstellungen wurden bereinigt: (.+?)\.?$/, "Сетевые настройки очищены: $1."],
    [/^Test-Webseiten erreichbar: vorher (\d+) von (\d+), nach der Behebung (\d+) von (\d+)\.$/, "Доступность тестовых сайтов: до исправления $1 из $2, после – $3 из $4."],
    [/^Bei der Netzwerkprüfung waren (\d+) von (\d+) Test-Webseiten erreichbar\.$/, "При проверке сети было доступно $1 из $2 тестовых сайтов."],
    [/^Der Treiber PxHlpa64\.sys .*(hat den Start von Windows verhindert).*$/, "Драйвер PxHlpa64.sys старой программы для записи дисков или обработки изображений несовместим с текущими обновлениями Windows и помешал запуску Windows (ошибка подтверждена Microsoft)."],
    [/^Der Treiber PxHlpa64\.sys .*$/, "Драйвер PxHlpa64.sys старой программы для записи дисков или обработки изображений несовместим с текущими обновлениями Windows и может помешать запуску Windows (ошибка подтверждена Microsoft)."],
    [/^Der Treiber (\S+) ist als Ursache für Startprobleme bekannt.*$/, "Драйвер $1 известен как причина проблем с запуском Windows."],
    [/^Freier Speicher auf (\S+)$/, "Свободное место на $1"],
    [/^vorher (.+?) – jetzt (.+)$/, "было $1 – стало $2"],
    [/^CPU-Belastungstest \((.+)\)$/, "Нагрузочный тест процессора ($1)"],
    [/^Notebook – (.*)$/, "Ноутбук – $1"],
    [/^Desktop-PC – (.*)$/, "Настольный ПК – $1"],
    [/^Weitere Tools: (.*)$/, "Дополнительные инструменты: $1"]
  ];
  function tr(s) {
    s = String(s || "").trim();
    if (!s) return "";
    if (Object.prototype.hasOwnProperty.call(RU, s)) return RU[s];
    for (var i = 0; i < RU_PATTERNS.length; i++) if (RU_PATTERNS[i][0].test(s)) return s.replace(RU_PATTERNS[i][0], RU_PATTERNS[i][1]);
    return s;   // unbekannt: deutsch lassen (besser als weglassen)
  }

  // ---------------------------------------------------------------- Text für den QR-Code
  var MAX_BYTES = 1500;   // höchstens ~Version 28 (129 Module) – auf 40 mm gedruckt ca. 0,3 mm je Modul, mit dem Handy gut lesbar
  function arr(x) {   // PowerShell 5.1 liefert leere Listen als {} bzw. einzelne Werte ohne Liste
    if (Array.isArray(x)) return x;
    if (x === null || x === undefined || x === "" || (typeof x === "object" && !Object.keys(x).length)) return [];
    return [x];
  }
  function buildText(d) {
    ["main", "found", "done", "recs", "notes"].forEach(function (k) { d[k] = arr(d[k]); });
    d.done = d.done.map(function (x) { return Array.isArray(x) ? x : [String(x), ""]; });
    var head = [d.kind === "final" ? "ОТЧЁТ О ВЫПОЛНЕННЫХ РАБОТАХ (КОМПЬЮТЕРНЫЙ СЕРВИС)" : "ОТЧЁТ О КОМПЬЮТЕРНОМ СЕРВИСЕ"];
    if (d.customer) head.push("Клиент: " + d.customer);
    if (d.date) head.push("Дата: " + d.date);
    if (d.device) head.push("Устройство: " + tr(d.device));
    var secs = [];
    if (d.main && d.main.length) secs.push({ h: "ОСНОВНАЯ ПРИЧИНА", items: d.main.map(tr), keep: true });
    secs.push({ h: "ЧТО МЫ ОБНАРУЖИЛИ", items: (d.found || []).map(tr), empty: "Явных неисправностей не обнаружено." });
    secs.push({ h: "ЧТО МЫ СДЕЛАЛИ", items: (d.done || []).map(function (x) { return tr(x[0]) + " – " + tr(x[1]); }) });
    if (d.recs && d.recs.length) secs.push({ h: "НАШИ РЕКОМЕНДАЦИИ", items: d.recs.map(tr) });
    if (d.notes && d.notes.length) secs.push({ h: "ДОПОЛНИТЕЛЬНЫЕ УКАЗАНИЯ (НЕКРИТИЧНО)", items: d.notes.map(tr) });
    if (d.remark) secs.push({ h: "ПРИМЕЧАНИЕ", items: [String(d.remark)] });
    var foot = "Полный отчёт – на немецком языке на бумаге.";
    function render() {
      var out = head.join("\n");
      secs.forEach(function (s) {
        out += "\n\n" + s.h;
        if (!s.items.length && s.empty) out += "\n" + s.empty;
        s.items.forEach(function (it) { out += "\n- " + it; });
        if (s.cut) out += "\n- …";
      });
      return out + "\n\n" + foot;
    }
    var text = render(), order = ["ЧТО МЫ СДЕЛАЛИ", "ДОПОЛНИТЕЛЬНЫЕ УКАЗАНИЯ (НЕКРИТИЧНО)", "ПРИМЕЧАНИЕ", "НАШИ РЕКОМЕНДАЦИИ", "ЧТО МЫ ОБНАРУЖИЛИ"];
    // zu lang: von hinten kürzen (zuerst die Liste der erledigten Arbeiten, dann Hinweise …)
    for (var o = 0; o < order.length && utf8(text).length > MAX_BYTES; o++) {
      var s = secs.filter(function (x) { return x.h === order[o]; })[0];
      while (s && s.items.length > 1 && utf8(text).length > MAX_BYTES) { s.items.pop(); s.cut = true; text = render(); }
    }
    return text;
  }

  window.SskQrRu = { encode: encode, toSvg: toSvg, tr: tr, buildText: buildText, utf8: utf8 };

  function run() {
    var src = document.getElementById("qr-ru-data"), box = document.getElementById("qr-ru-code");
    if (!src || !box) return;
    try {
      var text = buildText(JSON.parse(src.textContent));
      var qr = encode(text);
      if (!qr) return;
      box.innerHTML = toSvg(qr, 4);
      box.setAttribute("data-version", qr.version + "-" + qr.ecl);
      var wrap = document.getElementById("qr-ru");
      if (wrap) wrap.style.display = "";
    } catch (e) { /* Bericht bleibt ohne QR-Code nutzbar */ }
  }
  if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", run); else run();
})();
