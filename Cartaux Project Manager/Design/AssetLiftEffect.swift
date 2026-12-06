import Foundation
import CoreGraphics

/// NEU: Die Kennwerte des „Lift-Hover"-Effekts der Asset-Kacheln in
/// `ProjectDetailView` (Dateien, Links, Stammdatei-Referenzen, Ordner).
///
/// WARUM HIER UND NICHT VIERMAL IM QUELLTEXT: Der Effekt besteht aus vier
/// Modifiern (Neigung, Skalierung, zwei Schatten) und wird an vier Stellen
/// von Hand aufgebaut – er kann `HoverLiftCardModifier` nicht verwenden, weil
/// die Kacheln zusätzlich Auswahl-, Drag- und Umsortier-Zustände in denselben
/// Modifier-Stack mischen (siehe die Kommentare an `AssetItemView`). Die
/// Zahlen standen dadurch vierfach im Code; eine Änderung an einer Stelle
/// hätte die anderen drei stillschweigend abweichen lassen – und genau das
/// fällt erst auf, wenn zwei Kacheln im selben Raster sich unterschiedlich
/// verhalten. Deshalb liegen die Werte jetzt an EINER Stelle.
///
/// Getunt auf Wunsch: weniger Vergrößerung, dafür schneller.
enum AssetLiftEffect {

    /// Vergrößerung beim Überfahren.
    ///
    /// GEÄNDERT: war 1.03 (3 %), jetzt 1.02 (2 %). Zusammen mit der Neigung
    /// von 4 Grad wirkt der Effekt dadurch ruhiger – die Kachel wandert eher
    /// „nach vorn" als dass sie sichtbar wächst.
    ///
    /// Bewusst NICHT kleiner: Unter etwa 1.01 ist die Vergrößerung im
    /// Standbild praktisch nicht mehr zu erkennen, und der Lift-Effekt lebt
    /// genau davon, dass die überfahrene Kachel sich minimal von ihren
    /// Nachbarn abhebt.
    static let hoverScale: CGFloat = 1.02

    /// Dauer des Übergangs beim Betreten UND Verlassen der Kachel.
    ///
    /// GEÄNDERT: war 0,15 s, jetzt 0,10 s. Beim schnellen Durchfahren eines
    /// Rasters mit vielen Kacheln hing die Kachel dem Zeiger vorher sichtbar
    /// nach; mit 0,10 s ist sie praktisch sofort da, ohne hart umzuspringen.
    ///
    /// Bewusst weiterhin eine `easeOut`-Kurve und keine Feder: Bei einer
    /// Feder schwingt die Skalierung kurz über den Zielwert hinaus, was in
    /// einem dichten Raster wie ein Zucken wirkt.
    static let hoverDuration: Double = 0.10

    /// Neigung um die X-Achse in Grad (unverändert – nur der Vollständigkeit
    /// wegen hier, damit alle Kennwerte des Effekts beieinanderstehen).
    static let tiltDegrees: Double = 4
}
