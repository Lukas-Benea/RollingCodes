# Projekterstellung und Git in Meilenstein 7

## In Xcode starten

1. `RollingCodes.xcodeproj` öffnen. Im geteilten Schema **RollingCodes** das Ziel **My Mac** wählen und mit ⌘R starten.
2. In der **Übersicht**, unter **Alle Projekte** oder in einer Sammlung **Neu… → Neues Projekt** wählen. Projekttyp, Sprache und Vorlage auswählen. Einen Namen eingeben und einen temporären übergeordneten Ordner im macOS-Dateidialog ausdrücklich bestätigen.
3. Optional Git initialisieren, eine Sammlung auswählen und die zugewiesene IDE öffnen lassen. In der Zusammenfassung den vollständigen Zielpfad prüfen und **Projekt erstellen** wählen.
4. **Neu… → Repository klonen** wählen und beispielsweise das öffentliche Testrepository `https://github.com/octocat/Hello-World.git` eingeben. Bei leerem Namensfeld übernimmt der Assistent den Repository-Namen. Den Speicherort erneut wählen und den Klon bestätigen.
5. Über das Kontextmenü einer Projektkarte **Projektdetails** öffnen. Im Git-Abschnitt stehen Repository, Branch oder Detached HEAD, bereinigtes `origin` und Arbeitskopiestatus, sofern verfügbar.
6. Für den Kollisionsschutz denselben Namen und Zielordner ein zweites Mal wählen. Zur Prüfung der IDE-Zuordnung eignet sich ein Swift-Paket mit **In zugewiesener IDE öffnen**. Xcode kann bei der Übergabe einen eigenen Vertrauensdialog anzeigen.

Die App verwendet Rolling Dark als Standard. Der Assistent und die Git-Informationen folgen dem bestehenden Theme und der App-Sprache.

## Projektvorlagen

| Typ | Integrierte Vorlagen | Externe Generatoren |
| --- | --- | --- |
| Java | Einfaches Java-Projekt, Maven, Gradle | |
| Swift | Swift Package mit Executable-Target, einfaches Swift-Projekt | |
| Web | HTML/CSS/JavaScript, Node.js | Angular mit `ng`, Next.js mit `create-next-app` |
| Python | Einfaches Python-Projekt | |
| SQL | SQLite-Übung mit Beispieldaten und Abfrage | |
| Rust | Cargo-Projekt | |
| Weitere | Leeres Projekt | |

Die integrierten Vorlagen schreiben Startdateien. Die passenden Toolchains werden erst zum Ausführen bzw. Bauen der erzeugten Projekte benötigt. Für Angular und Next.js müssen Node.js und der jeweilige Generator in einem für die App erreichbaren Programmverzeichnis installiert sein. Rolling Codes prüft die Programme und die erzeugten Quelldateien und Manifeste. Die Generatoren überspringen ihre automatische Abhängigkeitsinstallation und Git-Initialisierung. [Angular CLI](https://angular.dev/cli/new) · [Next.js CLI](https://nextjs.org/docs/pages/api-reference/cli/create-next-app)

## Dateizugriff und Persistenz

Der Assistent benötigt für jeden Vorgang eine neue Ordnerauswahl und eine abschließende Bestätigung. Vorlagen, externe Generatoren und Git arbeiten zuerst in einem privaten temporären Verzeichnis. Rolling Codes überträgt das Ergebnis in einen eigenen temporären Unterordner des gewählten Ordners und veröffentlicht den vollständigen Projektordner mit einer atomaren, exklusiven Umbenennung. Die Namensprüfung weist Pfadtrenner, Steuerzeichen und relative Verzeichnisnamen ab. Auch ein hängender Symlink belegt einen Zielnamen. Beim Kopieren werden Symlinks als Links behandelt. Beim Aufräumen im gewählten Ordner prüft die App die Dateisystemidentität der von ihr angelegten Einträge.

Ein Abbruch bis zur Veröffentlichung räumt die eigenen Zwischenstände auf. Nach der Veröffentlichung schließt die App den Metadatenimport ab. Bei einem Importfehler bleibt das fertig angelegte Projekt am angezeigten Speicherort erhalten und der Assistent bietet einen erneuten Import an. Die SQLite-Transaktion verwendet dieselbe Dateiidentität wie die Ordnerüberwachung. Sie bringt Bibliothek und optionale Sammlungszuordnung gemeinsam auf den neuen Stand und erhält bei einem bereits bekannten Projekt Favorit, Anzeigename, IDE-Zuordnung und Verlauf. Das SQLite-Schema bleibt auf Version 3. Sammlungs- und andere Bibliotheksoperationen schreiben ausschließlich Metadaten.

Die App Sandbox erhält Schreibzugriff über den Systemdialog und ausgehenden Netzwerkzugriff für Git. Das Projekt erhält für die spätere Nutzung ein schreibgeschütztes Security-Scoped Bookmark. [Apple zum Dateizugriff in der App Sandbox](https://developer.apple.com/documentation/security/accessing-files-from-the-macos-app-sandbox)

## Git und Grenzen

- Die App startet Git mit einzelnen Argumenten. Klone unterstützen HTTPS, SSH und die SSH-Kurzform `git@host:pfad`. Die Klon-URL akzeptiert bei HTTPS keine eingebetteten Zugangsdaten, Query-Parameter oder Fragmente. Git-Ausgaben werden zur Fortschrittsanzeige und Fehlerzuordnung ausgewertet. Die Oberfläche zeigt daraus abgeleitete Meldungen. Die Rolling-Codes-Datenbank erhält ausschließlich Projektmetadaten.
- Git verwendet bei HTTPS den macOS-Keychain-Helper, soweit erreichbar. SSH verwendet das Systemprogramm und den vorhandenen Agenten, sofern die App Sandbox die Verbindung erlaubt. Git arbeitet ohne interaktive Passwortabfrage. Benutzerdefinierte globale Git-Filter und Hooks werden beim Klonen und Initialisieren übersprungen. SSH-Hostschlüssel und private Repository-Berechtigungen hängen von der lokalen Umgebung ab. [Git clone](https://git-scm.com/docs/git-clone)
- Für den Arbeitskopiestatus nutzt Git eine private Momentaufnahme mit bis zu 5.000 Einträgen und 64 MiB. Bei besonderen Konfigurationen, Submodulen, verknüpften Worktrees oder Überschreiten der Grenzen steht der Status gegebenenfalls als **Nicht verfügbar** da. Git schreibt beim Prüfen ausschließlich in den privaten temporären Bereich. Branch und bereinigtes Remote werden, soweit zugänglich, unabhängig vom Status gelesen.
- Die App behält die macOS-Quarantäne beim Erstellen von Projektdateien bei. Xcode kann deshalb auch für ein lokal erzeugtes Swift-Paket vor dem Öffnen seine eigene Vertrauensabfrage anzeigen. [Apple zum Quarantäneverhalten](https://developer.apple.com/library/archive/documentation/Miscellaneous/Reference/EntitlementKeyReference/Chapters/EnablingAppSandbox.html)

## Geänderte Dateien

| Datei | Änderung |
| --- | --- |
| `RollingCodes/Provisioning/ProjectSetupView.swift` | Gemeinsamer Assistent für Vorlagen und Klone |
| `RollingCodes/Provisioning/ProjectGitDetails.swift` | Asynchrone Git-Informationen in den Projektdetails |
| `RollingCodes/Workspace/WorkspacePage.swift` | Zentrale Aktionen, Detailansicht und bestehende Startlogik eingebunden |
| `RollingCodes/Resources/Localizable.xcstrings` | Deutsche und englische Assistententexte |
| `RollingCodes/Resources/RollingCodes.entitlements` | Ordnerauswahl mit Schreibzugriff und ausgehende Netzverbindungen |
| `RollingCodes.xcodeproj/project.pbxproj` | Neue SwiftUI-Dateien mit dem bestehenden App-Target verknüpft |
| `RollingCodesCore/Package.swift`, `RollingCodesCore/Sources/CProjectFilesystem/` | Kleiner C-Aufruf zum exklusiven Anlegen von Dateien über einen Verzeichnisdeskriptor |
| `RollingCodesCore/Sources/RollingCodesCore/ProjectTemplates.swift` | Vorlagen und Zuordnung der Projektmetadaten |
| `RollingCodesCore/Sources/RollingCodesCore/ProjectProvisioning.swift` | Validierung, Generierung, Dateikopie und atomare Veröffentlichung |
| `RollingCodesCore/Sources/RollingCodesCore/ProvisioningProcess.swift` | Asynchrone Prozesse, Fortschritt und Abbruch |
| `RollingCodesCore/Sources/RollingCodesCore/ProjectGit.swift` | Git-Adressen, Metadaten und Arbeitskopiestatus |
| `RollingCodesCore/Sources/RollingCodesCore/ProjectLibrary.swift` | Importtransaktion mit Zusammenführung und Sammlungszuordnung |
| `RollingCodesCore/Tests/RollingCodesCoreTests/ProjectProvisioningTests.swift` | Vorlagen-, Dateisystem-, Git- und SQLite-Regressionstests |
| `RollingCodesUITests/WorkspaceUITests.swift` | UI-Test für Namensprüfung und erforderliche Ordnerwahl |
| `README.md`, `Documentation/ProjectCreation.md` | Bedienung, Testergebnisse und Grenzen |

## Verifikation

- Xcode 27.0 und macOS 26.6.2 auf Apple Silicon. Auflösung des lokalen Swift-Pakets und vollständiger Debug-Build mit macOS-14-Deployment-Target.
- 46 Pakettests bestanden. Enthalten sind alle elf integrierten Vorlagen, unzulässige Namen, Kollisionen und Symlinks, fehlende Rechte und Generatoren, unvollständige und fehlgeschlagene Generierung, Abbruch eines laufenden Prozesses, SSH- und HTTPS-Argumente, Fehlerklassen, reale Git-Initialisierung, Arbeitskopiestatus, unveränderte Git-Metadaten sowie persistente Sammlungs- und Beobachtungsdaten ohne Dubletten.
- In einer separat signierten Debug-App mit eigener Bibliothek praktisch geprüft wurden die native Ordnerwahl, vollständige Zielpfadanzeige, Erstellung eines Swift-Pakets samt Git-Initialisierung, automatischer Import, IDE-Zuordnung und Übergabe an Xcode. Xcode zeigte seinen Vertrauensdialog an. SwiftPM las das erzeugte Manifest und erkannte das Executable-Target.
- Ein reales öffentliches HTTPS-Repository wurde geklont und importiert. In der App zeigten die Details Branch, bereinigtes Remote und eine saubere Arbeitskopie.
- Die tatsächlichen Angular- und Next.js-Generatoren waren auf dem Testsystem nicht installiert. Fehler- und Erfolgspfade für die Überprüfung der Generatorausgabe wurden mit Testprozessen abgedeckt. Ein authentifizierter SSH-Klon wurde nicht durchgeführt.
- Das UI-Testbundle kompilierte. Der Kommandozeilenlauf scheiterte an der Sandbox-Verbindung zu Apples Testdienst. Die Folgeprüfung am frisch gebauten App-Fenster wurde nach Öffnen des Dateidialogs durch Zeitüberschreitungen der UI-Automation unterbrochen.
- Auf macOS 14 und 15 sind die native Dialogfreigabe, das Wiederöffnen über Bookmarks, die Sandbox-Prozessaufrufe, HTTPS/SSH, Git-Details und die IDE-Übergabe noch praktisch zu prüfen.
