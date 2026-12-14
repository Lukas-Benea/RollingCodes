# Testbericht · Rolling Codes 1.0.0

QA-Umgebung am 23. November 2026 — macOS 26.6.2 (25G83), Apple Silicon, Xcode 27.0 (27A266a). Testbibliotheken und Dateisystem-Fixtures waren temporär oder durch separate Bundle-IDs isoliert. Die vorhandene Benutzerbibliothek wurde für die Tests nicht geöffnet oder migriert.

## Automatisiert erfolgreich

- 54 funktionale Pakettests bestanden. Dazu gehören die 50 bestehenden Tests und vier gezielte Datenbankregressionen.
- Ein separater Release-Performance-Test bestand. Der gleiche Test lief außerdem gegen einen Vergleichsstand vor den Änderungen.
- SQLite-Prüfungen deckten Schema 1 mit fehlenden späteren IDE-Feldern, Schema 2 mit Sammlungen, das Wiederöffnen von Schema 3, Rollback bei absichtlich fehlerhaftem Altschema und die unveränderte Ablehnung eines neueren Schemas ab. Die Fixtures prüfen Favoriten, Recents, IDE-Ziele, Bookmark-Daten, Mehrfachzuordnungen, verschachtelte Sammlungen, überwachte Ordner und SQLite-Integrität. Präferenzen werden separat als UserDefaults geprüft.
- Weitere Abdeckung umfasst Projekterkennung, Suche und Filter, IDE-Auswahl und Fehler, Sammlungen, Symlinks und Pfadgrenzen, inkrementelle Erkennung, Vorlagen, Git-Initialisierung, simulierte Transportfehler, Abbruch und Deduplizierung.

## Manuell erfolgreich

- Ein ad-hoc signierter Release-Build mit separater Bundle-ID startete außerhalb Xcodes. Übersicht und Sidebar waren verfügbar. Eine virtuelle Testsammlung wurde angelegt und war nach dem Neustart vorhanden.
- Die App wechselte von Deutsch auf Englisch und speicherte die Auswahl über den Neustart. Im Schnellstarter war das Suchfeld sofort fokussiert. Escape schloss das Fenster. Die Systemdialoge behalten die macOS-Sprache.
- Mit der getrennten Testbibliothek wurden Favorit setzen, die dynamische Beschriftung **Aus Favoriten entfernen**, der Wechsel in die Kachelansicht und deren Persistenz bestätigt. **⌘F** fokussierte nach dem Wechsel von Favoriten zu **Alle Projekte** tatsächlich das Suchfeld. Die Suche nach Swift blendete das zweite Testprojekt aus.
- Der Dateibrowser konnte ein Projekt über das gespeicherte Bookmark öffnen und nach README filtern. Die Git-Details desselben temporären Klons zeigten Branch, Remote und eine saubere Arbeitskopie.
- Für die acht festen Palettenvarianten wurden die Kontraste aus den sRGB-Farbwerten berechnet. Über Hintergrund, Sidebar und Kartenfläche lagen die kleinsten Verhältnisse für Primärtext bei 12,17:1 und für Sekundärtext bei 5,74:1. Prüfung mit VoiceOver und für Systemakzente steht separat aus.

## Gebaut beziehungsweise geprüft

- Debug-App und UI-Testbundle mit sieben Testmethoden kompiliert. Das eigentliche UI-Testprogramm wurde aus dem CLI-Lauf nicht ausgeführt.
- Signierter Universal-Release für `arm64` und `x86_64`, Bundle-ID `com.rollingcodes.workspace`, Version `1.0.0`, Build `1`, macOS 14.0. Signatur, Hardened Runtime, App Sandbox, Entitlements und Icon-Ressourcen wurden am Bundle geprüft. Developer-ID-Identitäten im verfügbaren Schlüsselbund: 0.
- Laufzeitprüfung auf Apple Silicon mit separater Bundle-ID, damit die produktive Bibliothek unberührt bleibt. Die produktive Bundle-ID wurde statisch verifiziert.

## Blockiert oder offen

- Der erneute Lauf von `xcodebuild test` erreichte Apples UI-Testdienst nicht. Die Meldung lautete `com.apple.testmanagerd.control … Connection init failed at lookup with error 159 - Sandbox restriction` (NSCocoaErrorDomain 4099). Das UI-Testbundle wurde erfolgreich gebaut.
- Vollständiger Desktop-Durchlauf von Dock- und Statusmenü, physische globale Tastenauslösung aus einer anderen App, Wiederöffnen nach dem Schließen und Systemprüfung auf doppelte Prozesse bleiben offen. Die technischen Hotkey-Registrierungstests früherer Meilensteine ersetzen diese Desktop-Prüfung nicht.
- UI-End-to-End-Tests auf macOS 14 und 15 sowie Intel, vollständige VoiceOver- und Textskalierungsprüfung, alle installierten und fehlenden IDEs, externe Generatoren und ein authentifizierter SSH-Klon bleiben offen. Realer HTTPS-Klon und App-Sandbox-Dateidialoge wurden in früheren Meilensteinen separat protokolliert.
- Anmeldung, Developer-ID-Verteilung und Notarisierung sind außerhalb der erteilten Freigabe. Die [Release-Checkliste](RELEASE_CHECKLIST.md) beschreibt die praktische Abnahme.

## Performance

Der Release-Performance-Test verwendet 10.000 synthetische Bibliothekseinträge und einen temporären Verzeichnisbaum mit 120 Projekten und 15.240 Dateien. Messung mit monotoner Uhr und verworfenem Warmlauf. Werte sind Millisekunden. p95 bezeichnet das 95. Perzentil nach der Nearest-Rank-Methode. APFS, Dateicache und Systemlast können Unterschiede zwischen Läufen verursachen.

| Vorgang | Messungen | p50 | p95 |
| --- | ---: | ---: | ---: |
| SQLite lädt 10.000 Datensätze | 12 | 37,72 | 38,10 |
| Einzelne SQLite-Änderung | 12 | 0,27 | 0,30 |
| Bibliothekssuche mit selektivem Begriff | 15 | 38,89 | 39,49 |
| Bibliothekssuche mit breitem Begriff | 15 | 12,83 | 12,91 |
| Schnellstarter baut Index | 12 | 26,47 | 26,93 |
| Schnellstarter sucht im bestehenden Index | 20 | 9,52 | 9,70 |
| Dateibrowser sucht rekursiv | 7 | 715,63 | 1.499,25 |
| Erkennung scannt 120 Projektwurzeln | 7 | 422,90 | 631,74 |
| Inkrementelle Erkennung einer geänderten Wurzel | 7 | 3,15 | 4,37 |

Beim Dateibrowser sank der Median im direkten Vergleich von 974,22 ms auf 688,03 ms. Im abschließenden Wiederholungslauf betrug er 715,63 ms. Die Streuung der Dateisystemmessungen ist in der Tabelle sichtbar. Die Filter-Messwerte isolieren die Aufbereitung und Suche. In der App läuft diese Arbeit jetzt außerhalb des Hauptthreads. Die Erkennungszeiten messen den Scanner und enthalten weder die FSEvents-Zustellung noch die Entprellzeit.

### Native Prozessmessung

Separat instrumentierte Release-Varianten mit zwei temporären Projekten und ohne aktive Ordnerüberwachung. Erster Messpunkt ist der erste Task der gemounteten Hauptansicht. Der App-interne Zeitstempel nutzt `DispatchTime`. Die Startzeit ab Launch Services verwendet `NSRunningApplication.launchDate`. Die Leerlauf-CPU entspricht der Änderung von Nutzer- plus Kernel-CPU-Zeit aus `getrusage`, geteilt durch die Messdauer. Der Speicherwert ist `phys_footprint` aus `task_info`.

| Stand | App-Initialisierung bis Hauptansicht | Launch Services bis Hauptansicht | Leerlauf | CPU | Speicher |
| --- | ---: | ---: | ---: | ---: | ---: |
| Vor dem letzten Fokus-Fix | 202,6 ms | 861,1 ms | 6,2 s | 0,013 % | 42,9 MiB |
| Finaler Fokus-Fix | 268,1 ms | 401,8 ms | 6,1 s | 0,669 % | 42,9 MiB |

Die Stichproben zeigen zwei Starts, keinen belastbaren Kaltstart-Mittelwert. Es wurde keine Langzeitmessung mit aktiven FSEvents-Strömen oder großer GUI-Bibliothek vorgenommen. Das ausgelieferte Bundle enthält die Instrumentierung nicht.

Reproduzierbarer Durchlauf aus dem Projektordner

```sh
swift test -c release --package-path RollingCodesCore --filter ReleasePerformanceTests
```

Im verwalteten Prüfsandbox lief SwiftPM mit `--build-system native -debug-info-format none --disable-sandbox`, weil dessen Standard-Release-Weg beim Erzeugen des Test-dSYM durch die äußere Sandbox blockiert war. Die App Sandbox des Xcode-Bundles blieb dabei aktiv.
