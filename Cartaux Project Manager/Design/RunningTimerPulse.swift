import SwiftUI

/// NEU (Timer-Puls): Ein roter Ring, der um eine Zeile pulsiert, solange in
/// ihrem Projekt ein Timer läuft.
///
/// WOZU: Ein laufender Timer ist ein Zustand, der sich sonst nirgends zeigt –
/// man muss dafür in das Projekt hineinschauen. Der Puls macht ihn in beiden
/// Listen sichtbar, ohne dass man etwas öffnen muss.
///
/// WIE ER SICH MIT DEN BISHERIGEN EFFEKTEN VERTRÄGT – das war die eigentliche
/// Anforderung, und dafür sind drei Entscheidungen getroffen worden:
///
/// 1. **Eigene Ebene, keine Umbiegung bestehender Farben.** Die Karten haben
///    bereits einen Rahmen, dessen Farbe etwas aussagt: Auswahl (Akzent),
///    Überfahren (heller), Ruhe (Haarlinie), Drop-Ziel (grün). Würde der Puls
///    diese Farbe übernehmen, ginge die Auskunft des Rahmens verloren – eine
///    ausgewählte Zeile wäre nicht mehr als ausgewählt erkennbar. Der Puls ist
///    deshalb ein ZUSÄTZLICHER Ring auf einer eigenen Ebene.
///
/// 2. **Nach INNEN versetzt.** Der Ring liegt 1,5 pt eingerückt, damit er den
///    bestehenden Rand nicht überdeckt, sondern daneben liegt. Beide bleiben
///    gleichzeitig lesbar: „ausgewählt UND Timer läuft“ ist damit ein
///    eindeutiges Bild.
///
/// 3. **Pulsieren über die Deckkraft.** Die Stärke wird als eine einzige
///    `.opacity`-Animation auf der gesamten Ring-Ebene verändert. Das ist eine
///    reine Compositing-Operation der Grafikkarte; würde stattdessen die
///    Form/das Aussehen selbst bewegt, müsste SwiftUI pro Bild neu zeichnen.
///
/// GEÄNDERT (Performance, 2026-10-11): Der frühere weiche Schein
/// (`.shadow(radius: 10)`) ist ERSETZT – ein Schatten ist auf dem Mac ein
/// Offscreen-Weichzeichner, der pro Bild neu zusammengesetzt werden muss, und
/// weil die Deckkraft darunter dauerhaft pulsiert, kostete JEDE Zeile mit
/// laufendem Timer permanent Rechenzeit. Die Aura entsteht jetzt aus zwei
/// zusätzlichen, breiteren Ringen mit niedriger Deckkraft (siehe `body`) –
/// optisch dieselbe nach außen abnehmende Weichheit, aber reines Zeichnen.
/// Zweite Änderung: Der Puls läuft nur, solange die App auch sichtbar ist
/// (`scenePhase`) – im Hintergrund (z.B. während man in Premiere arbeitet)
/// steht der Ring still, bleibt aber sichtbar.
///
/// Der Ring liegt als `.overlay` ÜBER der Karte, mit `.allowsHitTesting(false)`
/// – er kann also niemals einen Klick abfangen.
struct RunningTimerPulseModifier: ViewModifier {
    let isRunning: Bool
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        content
            .overlay {
                // `if` statt eines immer vorhandenen Rings: So entsteht der
                // Puls-Zustand in `RunningTimerPulseRing` erst dann, und der
                // `@State` darin startet bei jedem neuen Lauf sauber bei
                // „dunkel“. Ohne diese Trennung würde ein bereits
                // aufgeleuchteter Ring beim nächsten Timer-Lauf einfach
                // stehen bleiben, weil die Animation nicht erneut anläuft.
                if isRunning {
                    RunningTimerPulseRing(cornerRadius: cornerRadius)
                }
            }
    }
}

/// Der eigentliche Ring. Bewusst ein eigener Typ, damit sein `@State` an die
/// Lebensdauer des Rings gekoppelt ist (siehe oben).
private struct RunningTimerPulseRing: View {
    let cornerRadius: CGFloat

    /// `false` = gedämpft, `true` = voll leuchtend. Die Animation läuft
    /// dazwischen immer hin und her.
    @State private var isBright = false

    /// NEU (Performance, 2026-10-11): Nur pulsieren, solange die App sichtbar
    /// ist. Auf dem Mac ist das auch dann der Fall, wenn ein anderes Programm
    /// im Vordergrund steht (dann ist die Phase `.inactive`) – der Ring steht
    /// dann still, statt 60-mal pro Sekunde eine Zeile neu zusammenzusetzen,
    /// die gerade niemand ansieht. Sichtbar bleibt er trotzdem (Deckkraft
    /// 0,26, siehe `opacity` unten), der Zustand geht also nicht verloren.
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            // Nach innen versetzt, damit der eigentliche Kartenrahmen
            // sichtbar bleibt (siehe Doku oben, Punkt 2).
            .inset(by: 1.5)
            .strokeBorder(Color.red, lineWidth: 2)
            // GEÄNDERT (Performance, 2026-10-11): Hier stand ein
            // `.shadow(color: Color.red.opacity(0.5), radius: 10)`. Ein
            // Schatten ist auf dem Mac ein OFFSCREEN-WEICHZEICHNER: Die Karte
            // wird dafür in eine eigene Ebene gerendert und verwischt – und
            // weil die Deckkraft darunter dauerhaft pulsiert (Punkt 3), wurde
            // diese Ebene pro Bild neu zusammengesetzt, in JEDER Zeile mit
            // laufendem Timer, ohne dass jemand etwas tat.
            //
            // Ersetzt durch zwei zusätzliche Ringe hinter dem Hauptring: Der
            // breiteste und schwächste außen, darüber der mittlere. Zusammen
            // ergibt das denselben nach außen auslaufenden Saum – aber als
            // reines Zeichnen, ohne Weichzeichner-Ebene.
            .background {
                ZStack {
                    ring(opacity: 0.10, lineWidth: 9)
                    ring(opacity: 0.20, lineWidth: 5)
                }
            }
            // Punkt 3: EINE Deckkraft-Animation für Ring UND Schein.
            // GEÄNDERT (auf Wunsch „etwas durchsichtiger"): beide Werte
            // zurückgenommen (1,0 → 0,85 / 0,40 → 0,26). Der Ring bleibt in
            // seiner hellen Phase klar erkennbar, wirkt aber nicht mehr wie
            // auf die Karte geklebt.
            .opacity(isBright ? 0.85 : 0.26)
            .allowsHitTesting(false)
            // NEU (Performance, 2026-10-11): Beim Wechsel in den Hintergrund
            // (oder zurück) den Puls anhalten bzw. wieder aufnehmen.
            .onChange(of: scenePhase) { _, newPhase in applyPulsePhase(newPhase) }
            .onAppear {
                if AppSettingsStore.shared.animationsEnabled {
                    // Dauer 1,1 s pro Richtung – deutlich langsamer als jede
                    // Hover-Animation der App. Ein schneller Puls würde in
                    // einer Liste mit vielen Zeilen unruhig wirken; ein
                    // ruhiger Atemrhythmus ist als Zustandsanzeige
                    // wahrnehmbar, ohne den Blick zu fangen.
                    withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) {
                        isBright = true
                    }
                } else {
                    // Einstellung „Animationen“ aus: kein Puls, aber ein
                    // deutlich sichtbarer, stehender Ring. Der Zustand muss
                    // auch ohne Bewegung erkennbar bleiben, sonst wäre die
                    // Einstellung eine Informationslücke.
                    isBright = true
                }
            }
    }

    /// EIN Ring – nach innen versetzt, damit der eigentliche Kartenrahmen
    /// sichtbar bleibt (siehe Doku oben, Punkt 2). Wird dreimal mit
    /// unterschiedlicher Breite/Deckkraft gestapelt und bildet zusammen die
    /// weiche Aura (siehe `body`).
    private func ring(opacity: Double, lineWidth: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .inset(by: 1.5)
            .strokeBorder(Color.red.opacity(opacity), lineWidth: lineWidth)
    }

    /// NEU (Performance, 2026-10-11): Reagiert auf den Sichtbarkeitswechsel
    /// der App. Der Start beim Erscheinen bleibt bewusst im `onAppear` oben –
    /// hier geht es nur um das Wechseln danach.
    private func applyPulsePhase(_ phase: ScenePhase) {
        if phase == .active {
            // Zurück im Vordergrund: Puls wieder aufnehmen. `isBright = false`
            // davor ist nötig, weil eine Animation eine echte ÄNDERUNG
            // braucht – ohne diese Zeile liefe der Puls nach einem Ausflug in
            // den Hintergrund nicht wieder an.
            guard AppSettingsStore.shared.animationsEnabled else { return }
            isBright = false
            withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) {
                isBright = true
            }
        } else {
            // Nur anhalten, wenn überhaupt animiert wird: Mit abgeschalteten
            // Animationen ist der stehene, HELLE Ring die gewünschte Anzeige
            // (siehe `onAppear`) – der darf hier nicht abgedunkelt werden.
            guard AppSettingsStore.shared.animationsEnabled else { return }
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { isBright = false }
        }
    }
}

extension View {
    /// NEU: Pulsierender roter Ring, solange `isRunning` – siehe
    /// `RunningTimerPulseModifier` für die Begründung der Umsetzung.
    func runningTimerPulse(_ isRunning: Bool, cornerRadius: CGFloat) -> some View {
        modifier(RunningTimerPulseModifier(isRunning: isRunning, cornerRadius: cornerRadius))
    }
}
