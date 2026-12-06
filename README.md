# Cartaux Project Manager

macOS-Anwendung für die Organisation von Film- und Videoprojekten: Kunden, Projekte,
Projektdateien, Rechnungen, Zeiterfassung, Medienbibliothek und Pinnwand – in einer
Oberfläche, die auf den Arbeitsablauf einer kleinen Produktion zugeschnitten ist.

## Funktionen

- **Kunden und Projekte** – Kundenliste mit eigener Reihenfolge, Symbolen und Aktivpunkt;
  Projekte mit Tagesgruppen, Sortierung und Filter.
- **Projektdateien** – Dateien und Links je Projekt, virtuelle Ordner, Stammdateien,
  Import per Auswahl oder Ziehen, Umsortieren per Drag & Drop, Herausziehen in andere
  Programme (Premiere Pro, Finder), Mehrfachauswahl, Quick Look.
- **Rechnungen und Finanzen** – Rechnungen mit Positionen, Zahlungsstatus und
  PDF-Export, weitere Einnahmen und Ausgaben, Auswertung.
- **Zeiterfassung** – Stoppuhr je Projekt, Zeitkonten, Timerautomatik.
- **Bibliothek** – Musik, Soundeffekte und Medien mit Filtern, Wiedergabe und
  Metadatenpflege.
- **Pinnwand** – Notizen, Bilder und verknüpfte Zonen auf einer freien Fläche.
- **Weitere Werkzeuge** – globale Suche, Dokumentbetrachter, Audiozuschnitt,
  Bildeditor, Transfer-Upload, ZIP-Funktionen.
- **Alltagsversüßer („Kritz")** – kleine Einblendungen, wahlweise offline oder über
  einen optionalen DeepSeek-Schlüssel aus dem macOS-Schlüsselbund.

## Voraussetzungen

- macOS 26.5 oder neuer, Apple Silicon
- Xcode 26 mit passendem macOS-SDK

## Bauen

Projekt in Xcode öffnen (`Cartaux Project Manager.xcodeproj`), das Ziel
**Cartaux Project Manager** wählen und unter *Signing & Capabilities* ein eigenes
Entwicklungsteam eintragen – die Team-ID ist im Repository bewusst nicht enthalten.
Danach mit ⌘R starten.

Ohne Signatur lässt sich das Projekt auch auf der Kommandozeile bauen:

```sh
xcodebuild -project "Cartaux Project Manager.xcodeproj" \
  -scheme "Cartaux Project Manager" -configuration Release \
  CODE_SIGNING_ALLOWED=NO build
```

Für den ersten Start muss in den Einstellungen ein Projektordner gewählt werden;
Medienordner und weitere Speicherorte sind optional.

## Daten und Datenschutz

Dieses Repository enthält ausschließlich Quellcode und Gestaltungsmittel. Kunden-,
Projekt-, Rechnungs- oder Mediendaten liegen nicht darin.

Die App arbeitet vollständig lokal und ist sandboxed. Ihre Datenbank und Einstellungen
liegen im Container `~/Library/Containers/Laise-Moat.Cartaux-Project-Manager/Data`,
Projekt- und Bibliotheksdateien in den Ordnern, die in den Einstellungen gewählt werden.
Zugangsdaten für externe Dienste, etwa ein DeepSeek-Schlüssel, liegen im
macOS-Schlüsselbund. Netzwerkzugriff nutzt die App nur für ausdrücklich gestartete
Funktionen (Suche bei externen Diensten, Versand von Dateien, Alltagsversüßer).

## Mitgelieferte Gestaltungsmittel

- **Schrift „Google Sans"** in `Cartaux Project Manager/Fonts`: SIL Open Font License 1.1,
  siehe `Cartaux Project Manager/Fonts/OFL.txt`. „Google" und „Google Sans" sind Marken
  der Google LLC.
- **Symbole für Premiere Pro, YouTube und Fiverr** sowie der Oberflächenklang dienen der
  Nachbildung der eigenen Oberfläche; die Rechte liegen bei den jeweiligen Urhebern.

## Lizenz

Der Quellcode steht unter der MIT-Lizenz, siehe [LICENSE](LICENSE).
