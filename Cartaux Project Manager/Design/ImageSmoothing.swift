import SwiftUI

/// NEU (Icon-Schärfe): Filtert skalierte Bilder mit der höchsten Qualität.
///
/// WARUM DAS NÖTIG IST (die eigentliche Ursache der "sichtbaren Pixel"):
///
/// Die Bild-Assets dieses Projekts (`Fiverr`, `ZIP`, `Copyright`,
/// `PremiereProLogo`) liegen als SEHR große PNGs vor – 1000×1000, 1080×1080,
/// 856×856 bzw. 256×256 Pixel. In `Assets.xcassets` sind sie außerdem in
/// ALLEN drei Maßstabs-Slots (1x/2x/3x) mit derselben Datei eingetragen.
///
/// Für die Anzeige heißt das: Ein Logo, das z.B. mit 13 pt gezeichnet wird,
/// muss von CoreGraphics jedes Mal um den Faktor 30 bis 80 VERKLEINERT
/// werden. Der Standard-Filter dafür ist bilinear – bei einer so starken
/// Verkleinerung tastet er das Bild zu grob ab und lässt an harten Kanten
/// (Kreisbogen eines Logos, feine weiße Schrift) Treppchen und Flimmern
/// entstehen. Genau das sieht wie "einzelne Pixel" aus.
///
/// `interpolation(.high)` schaltet auf einen hochwertigen Filter um, der
/// beim Verkleinern deutlich mehr Nachbarpixel einbezieht. Das ist der
/// entscheidende Hebel – und er wirkt pro Bild, nicht pro Asset, deshalb
/// wird er hier überall dort gesetzt, wo ein Bild SKALIERT wird.
///
/// Zweiter Hebel (daten-, nicht code-seitig): Die Assets liegen zusätzlich
/// jetzt in realistischen Größen pro Maßstab vor. Dann ist der Skalierungs-
/// faktor nahe 1 und der Filter hat kaum noch etwas zu tun – das ist der
/// saubere Zustand, `interpolation(.high)` bleibt aber als Sicherheitsnetz
/// für alle Bilder, die nicht aus dem Asset-Katalog kommen (Kunden-Icons,
/// Vorschaubilder, Pinnwand-Bilder).
///
/// WICHTIG: NICHT mit `.antialiased(_:)` verwechseln – das gilt für
/// gezeichnete Formen (Path/Shape), nicht für Bilder. Und NICHT
/// `.drawingGroup()` verwenden: Das rasterisiert die komplette Ansicht in
/// einen Offscreen-Puffer und macht die Qualität eher schlechter.
extension Image {
    /// Skaliert dieses Bild mit der bestmöglichen Filterung (hochwertiges
    /// Resampling statt bilinear).
    ///
    /// Reihenfolge ist egal: Sowohl `interpolation(_:)` als auch
    /// `resizable()` liefern wieder ein `Image`, die beiden lassen sich also
    /// beliebig aneinanderhängen.
    func smoothlyScaled() -> Image {
        interpolation(.high)
    }
}
