# Native macOS-Integration in Meilenstein 8

## Start und Einstellungen

`RollingCodes.xcodeproj` in Xcode öffnen, das geteilte Schema **RollingCodes** und **My Mac** auswählen und mit **⌘R** starten. Unter **Rolling Codes → Einstellungen …** oder in der Sidebar unter **Einstellungen → macOS-Integration** findest du:

- **Betriebsart** mit Dock, Dock und Menüleiste oder nur Menüleiste. Die Menüleisten-Checkbox ist der direkte Wechsel zwischen Dock und der Anzeige des Symbols.
- **Globales Tastenkürzel** mit getrennten Menüs für Modifikatortasten und Taste. Die Standardkombination ist **⌃⌥Leertaste**. Mit **Tastenkürzel übernehmen** wird die Kombination geprüft und bei erfolgreicher Registrierung gespeichert.
- **Reihenfolge im Schnellstarter** mit Favoriten oder zuletzt geöffneten Projekten zuerst. Suchtreffer nach Name haben Vorrang vor Treffern in anderen Metadaten.
- **Letzte Suche bis zum Beenden merken** sowie **Schnellstarter bei Fokusverlust schließen**.

Rolling Dark bleibt das Standard-Theme. Das Menüleistensymbol verwendet ein monochromes Systemmotiv, das macOS an die Systemleiste anpasst. Launcher, Einstellungen und Menütexte folgen der App-Sprache.

## Bedienung

| Einstieg | Verhalten |
| --- | --- |
| Menüleiste | Projektsuche, bis zu zehn Favoriten und zehn zuletzt geöffnete Projekte, Schnellstarter, Hauptfenster, Einstellungen und Beenden |
| Dock-Kontextmenü | Hauptfenster, Schnellstarter, zuletzt geöffnete Projekte, neues Projekt und Einstellungen |
| Ablage | Neues Projekt **⌘N**, Repository klonen **⇧⌘N**, Projekt hinzufügen **⌘O** |
| Bearbeiten | Projektsuche **⌘F** wechselt zu **Alle Projekte** und fokussiert das Suchfeld |
| Darstellung | Schnellstarter **⇧⌘L** innerhalb der App |
| Fenster | **Hauptfenster öffnen** |
| Rolling Codes | Einstellungen **⌘,** |

Der Schnellstarter zeigt Projektname, Sprache und zugewiesene IDE. Die Liste filtert während der Eingabe. **↑** und **↓** ändern die Auswahl, **Return** öffnet das Projekt und **Escape** schließt das Panel. Rolling Codes bleibt bei geschlossenem Hauptfenster erreichbar. Im Modus **Nur Menüleiste** öffnen das Statusmenü oder ein erneutes Öffnen der App das Hauptfenster. Beim Ausschalten des Menüleistensymbols kehrt die App zum Dock zurück.

## Implementierung und Grenzen

- Ein SwiftUI-`Window` mit fester ID stellt das wiederverwendbare Hauptfenster bereit. Die Befehle nutzen SwiftUI `Commands`, `OpenWindowAction` und `OpenSettingsAction`. Startaktionen der App verwenden die normale Launch-Services-Instanz. [Unique Windows in SwiftUI](https://developer.apple.com/videos/play/wwdc2022/10061/)
- `NSApplicationDelegate`, `NSStatusBar`, `NSStatusItem` und `NSMenu` übernehmen Dock und Menüleiste. Die Betriebsart verwendet `NSApplication.setActivationPolicy`. Ein `NSPanel` mit `NSHostingView` und einem nativen AppKit-Textfeld übernimmt Tastaturfokus und Launcher-Darstellung. [Dock-Menü](https://developer.apple.com/documentation/appkit/nsapplicationdelegate/applicationdockmenu(_:)) · [Statusleiste](https://developer.apple.com/documentation/appkit/nsstatusbar) · [Activation Policy](https://developer.apple.com/documentation/appkit/nsapplication/activationpolicy-swift.enum)
- `RegisterEventHotKey` und `UnregisterEventHotKey` verwalten die ausgewählte Tastenkombination über HIToolbox. Ein Registrierungsfehler bleibt sichtbar und ein gegebenenfalls bisher aktives Kürzel bleibt belegt, bis ein Ersatz erfolgreich registriert ist. macOS meldet Konflikte bei exklusiven Belegungen und weist bestimmte reservierte Kombinationen zurück. Kürzel, die andere Programme über eigene Tastatur-Listener beobachten, sind für diese Konflikterkennung nicht vollständig sichtbar. Die App verwendet keinen Event-Tap und fordert keine Bedienungshilfen- oder Eingabeüberwachungs-Berechtigung an.
- Der Launcher indiziert die vorhandenen Bibliotheksdaten außerhalb des Hauptthreads, wenn sich Projekte, IDE-Zuordnungen oder relevante Einstellungen ändern. Pro Suchanfrage erscheinen höchstens 40 Ergebnisse. Menüleiste, Dock, Launcher und Hauptfenster verwenden den bestehenden IDE-Start und dessen Prüfung, Zielwahl, Fehlermeldungen und Recent-Verbuchung. Das SQLite-Schema und die App-Sandbox-Entitlements blieben auf dem bisherigen Stand.
- Apple stellt ab macOS 13 `SMAppService.mainApp` mit Registrieren, Deaktivieren und Statusabfrage bereit. Eine Anmeldeoption bedarf der ausdrücklich verlangten Freigabe. [SMAppService](https://developer.apple.com/documentation/servicemanagement/smappservice)

## Manuell prüfen

1. Aus Xcode starten. In der Testbibliothek ein entbehrliches lokales Projekt hinzufügen, als Favorit markieren und einmal über Rolling Codes in der zugewiesenen IDE öffnen.
2. **Menüleistensymbol anzeigen** einschalten. Im Menüleistensymbol **Favoriten** und **Zuletzt geöffnet** aufklappen und den Eintrag prüfen. **Projektsuche**, **Einstellungen** und **Hauptfenster öffnen** aufrufen. Das Symbol anschließend ausschalten und prüfen, dass es verschwindet.
3. Den Schnellstarter über das Menü oder **⇧⌘L** öffnen. Sofort tippen, eine Suche ohne Treffer ausprobieren, mit den Pfeiltasten auswählen und mit Return starten. Mit Escape beenden. Eine verfügbare IDE und ein vorhandenes Ziel verwenden. Xcode kann einen eigenen Vertrauensdialog für ein quarantänemarkiertes Testprojekt anzeigen.
4. Eine andere App nach vorne holen und **⌃⌥Leertaste** mit der physischen Tastatur drücken. In Rolling Codes ein anderes Kürzel einstellen, übernehmen und erneut im Hintergrund prüfen. Das Kürzel abschalten und die App neu starten. Bei einer bereits exklusiv registrierten Kombination die Konfliktmeldung und das zuvor aktive Kürzel prüfen.
5. Das Hauptfenster schließen. Im Dock-Kontextmenü Schnellstarter, Recents, neues Projekt, Einstellungen und Hauptfenster prüfen. Mehrfach **Hauptfenster öffnen** ausführen und das App-Symbol erneut öffnen. Es soll bei einem Hauptfenster und einer normalen App-Instanz bleiben.
6. **Nur Menüleiste** auswählen, Hauptfenster schließen und es aus dem Statusmenü wieder öffnen. Einstellungen über das Statusmenü erreichen und durch Ausschalten des Symbols das Dock wiederherstellen. Projektsuche, Launcher und native Befehle auch mit App-Sprache **English** prüfen.
7. Die Laufzeitprüfungen unter macOS 14 und 15 wiederholen. Relevant sind insbesondere der Systemstatusbereich und das Dock, die Aktivierung bei geschlossenem Hauptfenster, Launcher-Fokus und Kurzbefehle bei fremder Vordergrund-App.

## Verifikation

- Xcode 27.0 auf macOS 26.6.2 (Apple Silicon). Debug-Build und UI-Testbundle mit unverändertem macOS-14-Ziel.
- 50 Pakettests bestanden. Die neuen Tests decken Trefferreihenfolge, Akzente, IDE-Zuordnung, Prioritäten, Favoriten- und Recent-Auswahl, eine Bibliothek mit 10.000 Projekten und gespeicherte Einstellungen ab.
- Im signierten Test-Build mit separater Bibliothek wurden sofortiger Suchfokus, Filtern, Zustand ohne Treffer, Pfeiltasten, Escape und Return geprüft. Return übergab ein temporäres Swift-Paket an Xcode und Xcode zeigte seinen Vertrauensdialog.
- Im Live-Test wurden die Menüleisten-Einstellung ein- und ausgeschaltet, der Modus **Nur Menüleiste** ausgewählt und das native Einstellungsfenster mit **⌘,** geöffnet. **⌘N** und **⇧⌘N** öffneten den Projekt- und den Klon-Assistenten. Zwei Test-Builds mit separaten Bundle-IDs bestätigten einen echten Registrierungskonflikt, die Übernahme einer anderen Kombination, die Deaktivierung und die Persistenz nach einem Neustart.
- Der Kommandozeilenlauf des UI-Testbundles war durch die Sandbox-Verbindung zu Apples Testdienst blockiert. Die Desktop-Automation bot keinen verlässlichen Zugriff auf das tatsächliche Status- oder Dock-Menü. Das Drücken des globalen Kürzels über die UI-Automation löste den Launcher nicht nachweisbar aus. Die physische Tastenaktivierung im Hintergrund, die sichtbaren Status- und Dock-Menüeinträge sowie die Systemprüfung auf doppelte Prozesse bleiben manuell zu prüfen.
