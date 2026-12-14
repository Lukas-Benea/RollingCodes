# Changelog

## 1.0.0 · Build 1

- **Bibliothek und Start** — lokale SQLite-Bibliothek, Projekterkennung, Favoriten, zuletzt geöffnete Projekte, Suche und Filter sowie Start in der zugewiesenen IDE mit Auswahl und Fehlerbehandlung.
- **Organisation** — verschachtelte virtuelle Sammlungen mit Mehrfachzuordnung, schreibgeschützter Dateibrowser und automatische Projekterkennung für freigegebene Ordner.
- **Erstellung und Git** — Projektvorlagen, optionales Git-Repository, HTTPS- und SSH-Klonen, Git-Details und automatischer Bibliotheksimport nach erfolgreicher Erstellung.
- **macOS** — optionales Menüleistensymbol, Dock-Menü, Schnellstarter und konfigurierbares globales Tastenkürzel. Rolling Dark bleibt das Standard-Theme. Die Oberfläche ist für Deutsch und Englisch vorgesehen.
- **Stabilisierung** — die Bibliothek berechnet Filterergebnisse im Hintergrund und verwirft veraltete Suchaufträge. Beim Start entfällt die zweite vollständige SQLite-Abfrage, wenn die Prüfung der Ordnerzugriffe keine Änderungen erfordert. Die rekursive Dateisuche baut vollständige Pfaddaten nur für Treffer auf.
- **Bedienung** — ⌘F aktiviert nach einem Ansichtswechsel das native Suchfeld. Getrennte Leerzustände für Favoriten und Recents, übersetzte Standardwerte der Projekterkennung und zustandsabhängige VoiceOver-Beschriftungen für Favoriten. Mehrfache Importbefehle öffnen während eines aktiven Imports keinen zusätzlichen Dateidialog.
- **Release-Vorbereitung** — lokal ad-hoc signierter Universal-Build für Apple Silicon und Intel, macOS-Mindestversion 14.0, getrennte Testdatenbanken und Regressionstests für SQLite-Migration und Datenintegrität.

[Testergebnisse und Einschränkungen](TEST_REPORT.md) · [Release-Checkliste](RELEASE_CHECKLIST.md)
