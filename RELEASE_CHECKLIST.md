# Release-Checkliste · Rolling Codes 1.0.0

## Lokales Release

Fertiges Bundle unter `.build/Release-1.0.0/Rolling Codes.app`. Zum Start das Bundle im Finder öffnen oder den Terminalbefehl aus der [README](README.md) verwenden.

- [x] Bundle-ID `com.rollingcodes.workspace`, Version `1.0.0`, Build `1` und Mindestversion `14.0` geprüft.
- [x] Release für `arm64` und `x86_64` gebaut. Debug und UI-Testbundle kompiliert.
- [x] App Sandbox, Security-Scoped Bookmarks, benutzergewählter Schreibzugriff und ausgehende Git-Verbindungen im signierten Bundle geprüft. Das Release enthält kein Debugger-Entitlement.
- [x] Ad-hoc-Signatur mit `codesign --verify --strict --deep` geprüft.
- [x] Neutrales vorhandenes App-Icon visuell geprüft. Alle zehn macOS-Katalogslots haben passende PNG-Auflösungen. Das Release enthält `AppIcon.icns`, `Assets.car` und `de.lproj` sowie `en.lproj`.
- [x] Standalone-Start außerhalb Xcodes mit einer separat signierten Release-Variante und isolierter Bibliothek geprüft.
- [x] SQLite-Migrationsprüfungen auf temporären Datenbanken durchgeführt. Ergebnis und Schema-Abdeckung stehen im [Testbericht](TEST_REPORT.md).

## Manuelle Abnahme

Für Dateioperationen eigene Wegwerf-Projekte und eine Testbibliothek verwenden. Serienprüfungen für macOS 14, macOS 15 und das aktuelle macOS wiederholen. Intel separat ausführen.

| Bereich | Prüfschritt und erwartetes Ergebnis |
| --- | --- |
| Erster Start und Oberfläche | App im Finder öffnen. Übersicht, Sidebar, Einstellungen und Fenstergrößen prüfen. Rolling Dark, helles Design und Systemdesign wechseln. In Deutsch und Englisch lange Beschriftungen, Dialoge, Fortschritt, Such- und Fehlerzustände kontrollieren. |
| Bibliothek und Persistenz | Ein Swift-Paket und eine einzelne Java- oder SQL-Übung hinzufügen und die Erkennungsdaten bestätigen. Favorisieren, filtern, suchen, Liste/Kacheln wechseln und nach Neustart Favorit, Anzeige und Recents kontrollieren. |
| IDEs | Je ein Scratch-Projekt für IntelliJ IDEA, DataGrip, Xcode und Visual Studio Code verwenden. Doppelklick, Öffnen mit, Standardziel, benutzerdefinierte IDE, fehlende Anwendung und fehlendes Ziel prüfen. Ein erfolgreicher Start erscheint in Recents. |
| Sammlungen | Eltern- und Untersammlung erstellen, umbenennen, verschieben und per Drag-and-drop zuordnen. Ein Projekt mehreren Sammlungen zuweisen. Löschen eines Testknotens und den Erhalt der Projektdateien kontrollieren. |
| Dateibrowser | Unterordner, Breadcrumbs, Suche, Dateitypen und Markierung von Symlinks prüfen. Eine Verknüpfung außerhalb des Testprojekts darf nicht navigierbar sein. Fehlenden Zugriff und eine große rekursive Suche prüfen. |
| Überwachung | Testordner freigeben, in einem zweiten Prozess ein gültiges Projekt und eine Quellcode-Übung anlegen, Ausschlüsse, Bestätigungs- und Automatikmodus kontrollieren. Projekt umbenennen, anschließend verschieben oder entfernen und die Bibliothek auf Dubletten sowie Erhalt der Metadaten prüfen. |
| Projekterstellung | Integrierte Vorlagen und bei installierten Werkzeugen Angular/Next.js prüfen. Wiederverwendete Zielnamen, Symlinks, Abbruch, fehlenden Generator und fehlende Schreibrechte testen. Erfolg führt zu genau einem Bibliothekseintrag. |
| Git | Git-Initialisierung und HTTPS-Klon in temporärem Ordner prüfen. Authentifizierten SSH-Test nur mit passender Testkonfiguration durchführen. Git-Details, fehlgeschlagene Klone, Abbruch und bereinigte Remote-Anzeige kontrollieren. |
| macOS | Menüleisteneintrag und Dock-Menü inklusive Favoriten und Recents aufklappen. Hauptfenster schließen und über beide Wege wieder öffnen. Normales Wiederöffnen führt zum selben Prozess und höchstens einem Hauptfenster. Globales Kürzel in einer anderen Vordergrund-App mit physischer Tastatur prüfen. |
| Barrierefreiheit | VoiceOver-Beschriftungen, Tab-Reihenfolge, Auswahlzustände, Tastaturbedienung, Kontrast und größere Systemschrift praktisch prüfen. |
| Anmeldung | Anmeldestart erfordert die separate Freigabe. Die aktuelle Version registriert keinen Login Item. |

## Externe Weitergabe

- [ ] Developer-ID-Identität und Verteilungsfreigabe vorhanden.
- [ ] Distribution signiert und notarisiert, danach Gatekeeper-Start auf einem separaten Mac geprüft.
- [ ] Offene Desktop-, IDE- und Plattformprüfungen abgeschlossen.

Die aktuelle Freigabe deckt die lokale Vorbereitung ab. Die formale Abnahme einer extern verteilbaren Version steht aus. [Apple zur Developer-ID-Signierung](https://developer.apple.com/developer-id/) · [Apple zur Notarisierung](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution/)
