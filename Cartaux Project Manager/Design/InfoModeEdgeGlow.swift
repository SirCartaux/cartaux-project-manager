//
//  InfoModeEdgeGlow.swift
//  Cartaux Project Manager
//
//  NEU (2026-09-30): Das „magische" Randglühen für den Info-Modus (⌘I).
//
//  Vorbild ist das neue Siri-Design: Beim Aktivieren läuft vom Rand des
//  Bildschirms ein weicher, farbiger Plasma-Schleier nach innen – die Mitte
//  bleibt ruhig und lesbar, nur der Rand glüht und die Farben wandern
//  langsam um den Rahmen herum.
//
//  AUFTEILUNG IN ZWEI TEILE (wichtig für Wartbarkeit und Testbarkeit):
//  - `InfoModeEdgeGlowLayer` zeichnet – sie kennt KEINE Zeit und KEINEN
//    Zustand, sie bekommt alles als Parameter. Dadurch lässt sie sich
//    außerhalb der App rendern und ansehen (siehe unten), und sie kann in
//    einem `Canvas` ohne Layout-Kosten pro Frame neu gezeichnet werden.
//  - `InfoModeEdgeGlow` (weiter unten) hält den Zustand: Ein/Aus-Fahrten,
//    Einlauf-Schweif, Blitz.
//

import SwiftUI
import AppKit

// MARK: - Die Farbwelt

/// Die Farben des Glühens – kräftige, aber nicht grelle Töne in der
/// Reihenfolge, in der sie um den Rahmen wandern sollen.
///
/// ⚠️ WARUM DIE FARBEN ALS ZAHLEN UND NICHT ALS `Color`-LISTE:
/// Für den fließenden Übergang muss zwischen zwei benachbarten Farben
/// GEMISCHT werden. `Color` lässt sich nicht mischen, ohne es erst in
/// Bestandteile zu zerlegen – hier stehen deshalb direkt die Bestandteile,
/// und `Color` entsteht erst beim Zeichnen.
private enum PlasmaPalette {

    /// (rot, grün, blau) in 0…1 – die Reihenfolge ist der Farbverlauf.
    /// Der Lauf endet bewusst wieder in der Nähe des Anfangs (Blau → Violett),
    /// damit das Wandern ohne sichtbaren Sprung umläuft.
    static let tones: [(r: Double, g: Double, b: Double)] = [
        (0.58, 0.36, 1.00),  // Violett
        (1.00, 0.30, 0.72),  // Magenta
        (1.00, 0.46, 0.36),  // Koralle
        (1.00, 0.78, 0.46),  // Amber
        (0.42, 0.92, 1.00),  // Cyan
        (0.40, 0.55, 1.00),  // Blau
    ]

    /// Wie stark jede Farbe beim Mischen Richtung Weiß gehoben wird.
    ///
    /// ⚠️ WARUM PASTELL STATT KNALLIG: Siri leuchtet weich und hell, nicht
    /// neonfarben. Ein knalliger Ton, der additiv auf einen dunklen Grund
    /// gelegt wird, brennt an der Kante sofort aus und sieht dann aus wie
    /// eine gezogene Linie statt wie Licht.
    private static let lift = 0.24

    /// Liefert eine Farbe für eine Phase in „Palettendurchläufen":
    /// 0 ergibt die erste Farbe, 0,5 die Mitte, 1 wieder die erste.
    /// Werte außerhalb 0…1 laufen entsprechend weiter (auch negativ).
    static func mix(_ phase: Double) -> Color {
        let count = Double(tones.count)
        let scaled = phase * count
        let index = Int(floor(scaled))
        let fraction = scaled - Double(index)

        let from = tones[((index % tones.count) + tones.count) % tones.count]
        let to = tones[(((index + 1) % tones.count) + tones.count) % tones.count]

        let r = from.r + (to.r - from.r) * fraction
        let g = from.g + (to.g - from.g) * fraction
        let b = from.b + (to.b - from.b) * fraction

        return Color(
            red: r + (1 - r) * lift,
            green: g + (1 - g) * lift,
            blue: b + (1 - b) * lift
        )
    }
}

// MARK: - Die Zeichenschicht

/// Zeichnet das Randglühen. Reine Darstellung – kein Zustand, keine Zeit,
/// kein Aufruf nach außen.
///
/// Der Aufbau besteht bewusst aus mehreren, billig zu zeichnenden Lagen
/// statt aus einer großen Unschärfe über das ganze Fenster: Vier schmale
/// Streifen (eine Farbfläche pro Fensterseite, nach innen ausblendend)
/// ergeben den weiten Farbschleier, ein weichgezeichnetes Farbband entlang
/// des Rahmens gibt den hellen Kern, eine hauchdünne Linie die scharfe
/// Kante und ein einzelner heller Fleck den umlaufenden Lichtschweif.
struct InfoModeEdgeGlowLayer: View {

    /// 0 = völlig weg, 1 = voll da. Steuert Bandbreite, Weichheit UND
    /// Deckkraft – deshalb „wächst" das Glühen beim Einschalten aus dem
    /// Rand heraus, statt bloß einzublenden.
    var strength: Double = 1
    /// 1 = eingelaufen. Beim Einschalten läuft dieser Wert von 0 auf 1 und
    /// zieht dabei den Lichtschweif gut eine Runde um das Fenster.
    var lance: Double = 1
    /// 0 = gerade eben eingeschaltet, 1 = angekommen.
    ///
    /// Steuert den ANFLUG: Bei 0 steht das Band noch gut 100 pt VOR dem
    /// Fensterrand – also außerhalb und damit unsichtbar – und fährt dann
    /// nach innen ein. Dadurch kommt das Licht beim Einschalten sichtbar
    /// „von außen ins Fenster gerauscht" statt einfach aufzutauchen.
    var arrive: Double = 1
    /// Kurzer Helligkeitsblitz beim Einschalten (0…1).
    var pulse: Double = 0
    /// Zeitgeber für die Strömung (Sekunden, beliebiger Nullpunkt).
    var time: TimeInterval = 0
    /// Auf dunklem Grund werden die Farben ADDIERT (wie Licht), auf hellem
    /// normal gemischt.
    ///
    /// ⚠️ WARUM DAS NÖTIG IST: Auf einer dunklen Oberfläche mischt sich eine
    /// halbdurchsichtige Farbe mit dem Grau darunter und wird stumpf – das
    /// sieht nach „Farbschleier" aus, nicht nach „es leuchtet". Wird die
    /// Farbe stattdessen zum Untergrund ADDIERT, verhält sie sich wie Licht.
    /// Auf hellem Grund geht das nicht: Dort läuft die Summe sofort auf Weiß
    /// zu, die Farbe wäre weg. Deshalb entscheidet der Aufrufer anhand des
    /// Erscheinungsbilds, und hier gibt es dafür zwei Wege.
    var emissive: Bool = true

    /// Mausposition im Fenster, normiert auf 0…1 (Ursprung OBEN links, so
    /// wie der Zeichenbereich rechnet). `nil` = die Maus ist außerhalb.
    var pointer: CGPoint?
    /// 0…1: wie sehr die Maus gerade unterwegs ist. Macht die Bewegung
    /// schneller, den Rand zappeliger und den Leuchtfleck heller.
    var excitement: Double = 0
    /// 0…1: wie stark die Maus gerade zählt. Fällt weich auf 0, wenn sie das
    /// Fenster verlässt – Leuchtfleck und Anziehung verschwinden dann nicht
    /// schlagartig.
    var pointerStrength: Double = 1

    /// Eckenrundung unten. Oben ist sie 0: Dort sitzt die Titelzeile, und
    /// der Fensterinhalt hat dort keine runde Ecke – ein gerundetes Glühen
    /// würde dort „um die Ecke schneiden".
    private static let bottomCornerRadius: CGFloat = 14

    /// Die wandernden Farbflecken: Ausgangswinkel (in Umläufen), Umlauf-
    /// geschwindigkeit (rad/s, negativ = andersherum), Größe, Farbton,
    /// Deckkraft und Drehgeschwindigkeit der Flocke.
    ///
    /// Die Werte sind bewusst so gewählt, dass keine zwei gleich schnell
    /// laufen und keiner ein ganzzahliges Vielfaches eines anderen ist –
    /// sonst würden sie sich immer wieder an derselben Stelle treffen und
    /// das Muster wäre nach kurzer Zeit erkennbar.
    private static let blobs: [(phase: Double, speed: Double, radius: CGFloat, tone: Double, opacity: Double, tilt: Double)] = [
        (0.00, 0.34, 190, 0.00, 0.20, 0.11),
        (0.37, -0.21, 160, 0.52, 0.22, -0.07),
        (0.63, 0.15, 225, 0.83, 0.18, 0.19),
        (0.86, -0.09, 140, 0.30, 0.20, -0.13),
    ]

    var body: some View {
        Canvas { context, size in
            draw(in: &context, size: size)
        }
        .allowsHitTesting(false)
    }

    // MARK: Zeichnen

    private func draw(in context: inout GraphicsContext, size: CGSize) {
        // Ausgeschaltet (oder noch nicht eingeschaltet): nichts tun. Das
        // ist wichtig, weil diese Schicht DAUERHAFT im Baum hängt – so
        // kostet der ausgeschaltete Zustand genau keinen Zeichenaufwand.
        guard strength > 0.002, size.width > 60, size.height > 60 else { return }

        let level = min(max(strength, 0), 1)
        let width = size.width
        let height = size.height
        let center = CGPoint(x: width / 2, y: height / 2)
        let eager = min(max(excitement, 0), 1)

        // NUR ZUR FEHLERSUCHE (Umgebungsvariable `CARTAUX_GLOW_TRACE`):
        // schreibt die tatsächlich gezeichneten Werte mit.
        InfoModeGlowTrace.record(strength: level, arrive: arrive, lance: lance, pulse: pulse)

        // Strömung: Die Phase wandert langsam, „ein Palettendurchlauf" in
        // rund 16 Sekunden – aber NICHT gleichmäßig. Die Störung (siehe
        // `wobble`) lässt den Farbstrom stocken, eilen und zeitweise sogar
        // kurz zurückschwappen. Genau so verzieht sich eine echte Wolke.
        let phase = time * 0.055 + 0.07 * wobble(time, seed: 4.2)
        // Bei schneller Mausbewegung dreht der Farbstrom ETWAS schneller.
        //
        // ⚠️ HIER LAG DER GRÖSSTE UNRUHE-HERD: Vorher kam hier ein Term mit
        // bis zu ±1,4 rad (80°) und 1,9 rad/s dazu. Zusammen mit der Wobble-
        // Drehung raste der ganze Farbverlauf bei schneller Maus hin und her,
        // statt zu fließen. Jetzt ist der Zusatz klein und langsam (0,35 rad,
        // 0,5 rad/s) – man merkt die Aufregung noch, aber sie ruckt nicht.
        let rotation = time * 0.24 + 1.15 * wobble(time, seed: 1.7) + eager * 0.35 * sin(time * 0.5)
        // Tiefes, unregelmäßiges Atmen.
        let breathe = 0.88 + 0.12 * (0.5 + 0.5 * wobble(time, seed: 6.1))

        // „Wabern": Der Rand selbst zieht sich unregelmäßig zusammen und
        // wieder auf, statt eine gerade Linie zu bleiben. Bei schneller
        // Mausbewegung wird er etwas lebhafter – aber deutlich gebremst.
        let ripple = 4.5 + 2.5 * eager
        // Anflug: 1 = am Rand, 0 = noch weit davor. Beim AUSGANG wird
        // derselbe Wert durch das Zusammenspiel mit `level` wieder groß –
        // das Glühen zieht sich dann nach außen zurück, während es verlischt.
        let push = (1 - min(max(arrive, 0), 1)) * 110 + (1 - level) * 70

        let rim = wavyEdgePath(in: size, time: time, amplitude: ripple, push: push, eagerness: eager)

        // Der Winkel der Maus, gemessen vom Fenstermittelpunkt – in genau
        // derselben Zählweise wie `pointOnBorder`, damit sich der
        // Leuchtfleck ohne Umrechnung genau unter der Maus auf den Rand
        // legen lässt.
        let pointerAngle: Double? = pointer.map { point in
            atan2(point.y * height - center.y, point.x * width - center.x)
        }
        // Position im Farbverlauf, an der die Maus liegt. Der Verlauf ist um
        // `rotation` gedreht, deshalb muss der Winkel hier wieder
        // herausgerechnet werden.
        let beacon: Double? = pointerAngle.map { angle in
            ((angle - rotation) / (2 * .pi)).truncatingRemainder(dividingBy: 1)
        }

        // Auf hellem Grund wird der Schleier sonst viel zu groß: Dort sieht
        // man schon die kleinste Tönung, während dieselbe Tönung auf einem
        // dunklen Grund kaum auffällt. Deshalb reicht das Glühen im hellen
        // Erscheinungsbild weniger weit ins Fenster hinein.
        let spread = emissive ? 1.0 : 0.62

        drawEdgeWashes(in: &context, size: size, level: level, phase: phase, pulse: pulse, spread: spread)

        // --- Weicher Kern entlang des Rahmens ---------------------------
        //
        // Das Band wird MITTIG auf der Randlinie gezeichnet, liegt also zur
        // Hälfte außerhalb des Fensterinhalts. Der äußere Teil wird vom
        // Rand der Ansicht abgeschnitten – sichtbar bleibt damit genau der
        // Teil, der nach INNEN leuchtet.
        //
        // ZWEI Bänder, nicht eins: Das schmale, helle sitzt direkt am Rand
        // und liefert die Farbigkeit; das breite, schwache liegt darüber
        // wie ein Hof und blendet erst weit innen aus. Ein einzelnes Band
        // müsste entweder schmal-und-blass oder breit-und-verwaschen sein.
        let coreGradient = ringGradient(phase: phase, time: time, brighten: false, beacon: beacon, eagerness: eager)

        // Die Bandbreite atmet mit: Die Kante wird stellenweise dicker und
        // wieder dünner, statt überall gleich breit zu bleiben.
        let swell = 1 + 0.13 * wobble(time, seed: 8.4)

        let haloWidth = (40 + 68 * level) * spread * swell
        context.drawLayer { layer in
            layer.opacity = (emissive ? 0.32 : 0.13) * level * breathe * (1 + pulse * 0.35)
            layer.blendMode = emissive ? .plusLighter : .normal
            layer.addFilter(.blur(radius: 38 + 46 * level))
            layer.stroke(
                rim,
                with: .conicGradient(coreGradient, center: center, angle: .radians(rotation)),
                lineWidth: haloWidth * 2
            )
        }

        let coreWidth = (16 + 24 * level) * spread * swell
        context.drawLayer { layer in
            layer.opacity = (emissive ? 0.46 : 0.66) * level * breathe * (1 + pulse * 0.35)
            layer.blendMode = emissive ? .plusLighter : .normal
            layer.addFilter(.blur(radius: 10 + 16 * level))
            layer.stroke(
                rim,
                with: .conicGradient(coreGradient, center: center, angle: .radians(rotation)),
                lineWidth: coreWidth * 2
            )
        }

        // --- Scharfe Lichtkante ----------------------------------------
        //
        // Ohne sie wirkt das Glühen „neblig": Erst die dünne, helle Linie
        // genau auf dem Rand macht daraus einen leuchtenden Rahmen.
        let rimGradient = ringGradient(phase: phase, time: time, brighten: true, beacon: beacon, eagerness: eager)

        context.drawLayer { layer in
            layer.opacity = (emissive ? 0.72 : 0.55) * level * (0.86 + 0.14 * breathe) + 0.18 * pulse * level
            layer.blendMode = emissive ? .plusLighter : .normal
            layer.stroke(
                rim,
                with: .conicGradient(rimGradient, center: center, angle: .radians(rotation)),
                lineWidth: 2.0
            )
        }

        // --- Wandernde Farbflecken (das „Plasma") ----------------------
        //
        // Das Farbband allein wäre ein gleichmäßig umlaufender Regenbogen –
        // schön, aber vorhersehbar. Die Flecken legen unregelmäßige, hellere
        // Stellen darüber, die mit UNTERSCHIEDLICHEN Geschwindigkeiten und
        // teils rückwärts laufen. Dadurch trifft ständig etwas Neues
        // aufeinander, ohne dass sich ein Muster erkennen lässt.
        //
        // Sie brauchen keine Unschärfe: Ein Verlauf von der Mitte nach außen
        // ist bereits weich.
        for (index, blob) in Self.blobs.enumerated() {
            let isLead = index == 0
            let seed = Double(index) * 3.7
            // Der Führende ist der Einlauf-Schweif: Er startet gut eine Runde
            // „hinter“ seiner Ruheposition und läuft dann vorwärts ein.
            let sweep = isLead ? 1 - min(max(lance, 0), 1) : 0

            // Winkel: Grundgeschwindigkeit PLUS Störung. Ohne sie liefe jeder
            // Fleck wie auf einer Schiene im Kreis; mit ihr stockt er, wird
            // schneller und dreht auch mal kurz zurück.
            var angle = blob.phase * 2 * .pi
                + time * blob.speed + 0.45 * wobble(time, seed: seed)
                - sweep * 2 * .pi * 1.25

            // MAUS-ANZIEHUNG: Die Wolken wandern ein wenig dorthin, wo die
            // Maus ist.
            //
            // ⚠️ WARUM NICHT DIREKT ZUR MAUS: Zöge man die Wolken zum
            // Mauszeiger selbst, stünden sie mitten im Inhalt und der Rand
            // wäre leer. Sie werden deshalb auf dem Rand entlanggezogen –
            // in Richtung des Randpunkts, der der Maus am nächsten liegt.
            //
            // Die Anziehung ist ABSICHTLICH SEHR SCHWACH (höchstens knapp ein
            // Fünftel des Weges, früher ein Drittel): Sie soll ein sanftes
            // „der Rand nimmt die Bewegung wahr" sein. Kräftiger wirkte es
            // nicht wie Plasma, sondern wie ein Fehler – die Wolken wurden
            // sichtbar zum Zeiger gezogen, und bei schneller Maus zuckten sie.
            if let pointerAngle {
                let delta = Self.shortestAngle(from: angle, to: pointerAngle)
                angle += delta * (0.13 + 0.05 * eager) * min(max(pointerStrength, 0), 1)
            }

            // Der Abstand zum Rand schwankt: Die Wolke zieht sich ins Fenster
            // hinein und wieder an den Rand zurück.
            let insetValue = 26 + 34 * wobble(time, seed: seed + 11)

            let radius = blob.radius
                * (0.8 + 0.25 * level)
                * (1 + 0.24 * wobble(time, seed: seed + 21))
                * (isLead ? (0.55 + 0.75 * sweep) : 1)
            let opacity = (isLead ? (0.12 + 0.55 * sweep) : blob.opacity)
                * level
                * (1 + pulse * 0.25)
                * (0.70 + 0.45 * (0.5 + 0.5 * wobble(time, seed: seed + 31)))
            guard opacity > 0.02, radius > 4 else { continue }

            // Der Punkt liegt exakt auf dem Rand: Ein Strahl vom Mittelpunkt
            // nach außen wird mit dem Rechteck geschnitten (siehe
            // `pointOnBorder`).
            //
            // ⚠️ HIER LAG EIN FEHLER: Vorher wurde der Punkt auf einer
            // einbeschriebenen ELLIPSE gesucht. In einem breiten Fenster
            // verläuft die aber weit weg vom Rand – die Flecken schwebten
            // mitten im Inhalt statt am Rand zu glühen.
            //
            // `max(..., 4)`: Der schwankende Abstand darf den Punkt nicht
            // über den Mittelpunkt hinaus schieben.
            let point = pointOnBorder(angle: angle, size: size, inset: max(insetValue, 4))
            let shade = isLead ? Color.white : PlasmaPalette.mix(phase + blob.tone)

            // ⚠️ WARUM MEHRERE KLEINE KUGELN STATT EINER GROSSEN:
            // Ein einzelner weicher Kreis sieht immer wie ein Kreis aus.
            // ZWEI dicht beieinander liegende Kugeln, die sich mit eigenen
            // Perioden bewegen und atmen, verschmelzen dagegen zu einer
            // unförmigen Flocke, die ständig ihre Gestalt ändert – und genau
            // das lässt sie wie Plasma wirken.
            //
            // Sie müssen aber DICHT zusammenbleiben: Weiter auseinander
            // gezogene Kugeln decken zusammen viel mehr Fläche ab und haben
            // in einer früheren Fassung das ganze Fenster zugeweht. Eine
            // „gestreckte" Ellipse wäre der naheliegende Weg, scheitert aber
            // an der Farbverteilung: Ein runder Verlauf passt nicht in eine
            // lange Form.
            let puffCount = 2
            let tilt = time * blob.tilt + 0.6 * wobble(time, seed: seed + 51)

            // ⚠️ WICHTIG: Die Helligkeit wird auf die Flocken AUFGETEILT.
            // Weil additiv gezeichnet wird, summieren sich die Flocken sonst
            // einfach – drei Flocken wären dreimal so hell wie eine, und die
            // ganze Fläche würde zugeweht. Geteilt bleibt die Gesamthelligkeit
            // gleich, nur die Form wird unregelmäßig.
            let puffOpacity = opacity / Double(puffCount)

            for puff in 0..<puffCount {
                let puffSeed = seed + Double(puff) * 5.3
                let offsetAngle = tilt + Double(puff) * 2.1
                // Fester, kleiner Abstand (statt schwankend): Die Flocke
                // wandert als GANZES, ihre Form ändert sich über die Größe
                // und die Deckkraft der beiden Kugeln.
                let offsetDistance = radius * 0.20 * (1 + 0.35 * sin(time * 0.16 + puffSeed))
                let puffPoint = CGPoint(
                    x: point.x + cos(offsetAngle) * offsetDistance,
                    y: point.y + sin(offsetAngle) * offsetDistance
                )
                let puffRadius = radius * 0.60 * (0.85 + 0.15 * sin(time * 0.19 + puffSeed))

                context.drawLayer { blobLayer in
                    blobLayer.blendMode = emissive ? .plusLighter : .normal
                    blobLayer.opacity = emissive ? 1.2 : 1.0
                    blobLayer.fill(
                        Path(ellipseIn: CGRect(
                            x: puffPoint.x - puffRadius,
                            y: puffPoint.y - puffRadius,
                            width: puffRadius * 2,
                            height: puffRadius * 2
                        )),
                        with: .radialGradient(
                            Gradient(stops: [
                                .init(color: shade.opacity(puffOpacity), location: 0),
                                .init(color: shade.opacity(puffOpacity * 0.45), location: 0.45),
                                .init(color: shade.opacity(0), location: 1),
                            ]),
                            center: puffPoint,
                            startRadius: 0,
                            endRadius: puffRadius
                        )
                    )
                }
            }
        }

        // --- Der Leuchtfleck unter der Maus ----------------------------
        //
        // Das eigentliche Gefühl von „das Glühen reagiert auf mich": Ein
        // heller Fleck sitzt dort, wo die Maus ist – auf den nächstgelegenen
        // Punkt des Fensterrands gelegt. Er folgt der Maus ohne Verzögerung,
        // wird größer und heller, wenn die Maus schnell unterwegs ist, und
        // verschwindet, sobald sie das Fenster verlässt (dann ist `pointer`
        // `nil`).
        if let pointerAngle {
            let point = pointOnBorder(angle: pointerAngle, size: size, inset: 18)
            let radius = 140 + 45 * eager
            let opacity = (0.09 + 0.10 * eager) * level * min(max(pointerStrength, 0), 1)

            context.drawLayer { beaconLayer in
                beaconLayer.blendMode = emissive ? .plusLighter : .normal
                beaconLayer.opacity = emissive ? 1.2 : 1.0
                beaconLayer.fill(
                    Path(ellipseIn: CGRect(
                        x: point.x - radius,
                        y: point.y - radius,
                        width: radius * 2,
                        height: radius * 2
                    )),
                    with: .radialGradient(
                        Gradient(stops: [
                            .init(color: Color.white.opacity(opacity), location: 0),
                            .init(color: Color.white.opacity(opacity * 0.35), location: 0.5),
                            .init(color: Color.white.opacity(0), location: 1),
                        ]),
                        center: point,
                        startRadius: 0,
                        endRadius: radius
                    )
                )
            }
        }
    }

    // MARK: Verlauf und Störung

    /// Der Farbverlauf des Rahmens – einmal für das Band, einmal für die
    /// Lichtkante (`brighten`).
    ///
    /// Zwei Dinge sind hier absichtlich unregelmäßig:
    /// - Die ABSTÄNDE der Haltepunkte werden gestört. Die Farbbänder laufen
    ///   dadurch nicht starr durch, sondern werden im Umlauf breiter und
    ///   schmaler, wie sich Farbe in einer Flüssigkeit zusammenzieht.
    /// - Die FARBE jedes Haltepunkts bekommt eine eigene, kleine Störung.
    ///   Benachbarte Bänder driften dadurch minimal auseinander und ziehen
    ///   weiche Schlieren – das ist der eigentliche „Wolken"-Eindruck.
    private func ringGradient(
        phase: Double,
        time: TimeInterval,
        brighten: Bool,
        beacon: Double?,
        eagerness: Double
    ) -> Gradient {
        // Mehr Haltepunkte als vorher (36 statt 18): Der Leuchtfleck unter
        // der Maus braucht eine feine Auflösung, sonst wäre er ein sichtbar
        // abgesetzter Block statt eines weichen Scheins.
        let steps = 36
        return Gradient(stops: (0...steps).map { step in
            let position = Double(step) / Double(steps)
            var shade = PlasmaPalette.mix(
                phase + position * 2.0 + 0.06 * wobble(time, seed: 2.9 + position * 3.0)
            )

            // DER LEUCHTFLECK: Je näher ein Haltepunkt an der Maus liegt,
            // desto mehr wird seine Farbe Richtung Weiß gehoben – der Rand
            // leuchtet dort also auf. Der Abstand wird dabei RUND gerechnet
            // (siehe `cyclicDistance`), sonst gäbe es an der Nahtstelle des
            // Farbverlaufs (0 %/100 %) einen Sprung.
            if let beacon {
                let distance = Self.cyclicDistance(position, beacon)
                let width = 0.085 + 0.05 * eagerness
                let boost = exp(-(distance * distance) / (2 * width * width))
                shade = shade.mix(with: .white, by: min(0.8, (brighten ? 0.5 : 0.55) * boost))
            }

            // Der Abstand bleibt streng aufsteigend: Die Störung ist klein
            // genug, dass die Steigung positiv bleibt (sonst würde der
            // Verlauf ungültig).
            let location = position + 0.022 * sin(position * 8 * .pi + time * 0.9)

            return Gradient.Stop(
                color: brighten ? shade.mix(with: .white, by: 0.60) : shade,
                location: min(max(location, 0), 1)
            )
        })
    }

    /// Abstand zweier Stellen im Umlauf (0…0,5) – die Nahtstelle bei 0 %/100 %
    /// wird dabei richtig berücksichtigt.
    private static func cyclicDistance(_ a: Double, _ b: Double) -> Double {
        let difference = abs((a - b).truncatingRemainder(dividingBy: 1))
        return min(difference, 1 - difference)
    }

    /// Der kleinste Winkelunterschied zwischen zwei Richtungen (mit
    /// Vorzeichen) – damit eine Wolke immer den kurzen Weg zur Maus nimmt
    /// und nicht einmal quer über den ganzen Rahmen läuft.
    private static func shortestAngle(from: Double, to: Double) -> Double {
        atan2(sin(to - from), cos(to - from))
    }

    /// Eine wellige Störung um 0 (±1).
    ///
    /// ⚠️ WARUM DREI SICH ÜBERLAGERNDE WELLEN UND KEINE EINZELNE:
    /// Eine einzelne Sinuswelle ist nach einer Periode wieder genau da, wo
    /// sie angefangen hat – das Auge erkennt dann sehr schnell ein Pendeln.
    /// Drei Wellen mit ungleichen, teilerfremden Frequenzen ergeben erst
    /// nach sehr langer Zeit dieselbe Lage; dazwischen wirkt die Bewegung
    /// beliebig. Der `seed` verschiebt die Wellen gegeneinander, damit nicht
    /// alle Flecken im Gleichtakt schaukeln.
    private func wobble(_ time: TimeInterval, seed: Double) -> Double {
        0.55 * sin(time * 0.23 + seed)
            + 0.30 * sin(time * 0.37 + seed * 2.3)
            + 0.15 * sin(time * 0.61 + seed * 4.1)
    }

    /// Die vier nach innen ausblendenden Farbflächen an den Fensterseiten.
    ///
    /// ⚠️ WARUM ALS VIER RECHTECKE UND NICHT ALS RING:
    /// Ein Ring (gerundetes Rechteck mit dicker Linie) lässt sich nur
    /// gleichmäßig weichzeichnen – die Weichheit wäre dann an allen Seiten
    /// gleich und würde Ecken und Kanten gleich behandeln. Vier einzelne
    /// Flächen mit je einem Verlauf nach innen ergeben genau den
    /// gewünschten Schleier, kosten nichts (keine Unschärfe nötig) und
    /// überlagern sich in den Ecken von selbst zu einem helleren Fleck.
    private func drawEdgeWashes(
        in context: inout GraphicsContext,
        size: CGSize,
        level: Double,
        phase: Double,
        pulse: Double,
        spread: Double
    ) {
        let width = size.width
        let height = size.height
        let depth = min(min(width, height) * 0.22, 90 + 110 * level) * spread
        let opacity = (0.13 + 0.10 * level) * (1 + pulse * 0.45) * level * (emissive ? 0.75 : 1.0)
        context.blendMode = emissive ? .plusLighter : .normal

        // Jede Seite bekommt eine eigene Phase: Dadurch laufen die Farben
        // nicht im Gleichtakt, und an den Ecken treffen zwei verschiedene
        // Töne aufeinander – genau das ergibt den „Plasma"-Eindruck.
        // Der Abstand ist bewusst klein (und viel kleiner als ein Viertel
        // der Palette): Bei zu verschiedenen Tönen mischt sich das
        // Übereinander in den Ecken zu Grau.
        let shades: [Color] = (0..<4).map { PlasmaPalette.mix(phase + Double($0) * 0.06) }

        let edges: [(rect: CGRect, from: CGPoint, to: CGPoint, shade: Color)] = [
            (CGRect(x: 0, y: 0, width: width, height: depth),
             CGPoint(x: 0, y: 0), CGPoint(x: 0, y: depth), shades[0]),
            (CGRect(x: 0, y: height - depth, width: width, height: depth),
             CGPoint(x: 0, y: height), CGPoint(x: 0, y: height - depth), shades[1]),
            (CGRect(x: 0, y: 0, width: depth, height: height),
             CGPoint(x: 0, y: 0), CGPoint(x: depth, y: 0), shades[2]),
            (CGRect(x: width - depth, y: 0, width: depth, height: height),
             CGPoint(x: width, y: 0), CGPoint(x: width - depth, y: 0), shades[3]),
        ]

        for edge in edges {
            context.fill(
                Path(edge.rect),
                with: .linearGradient(
                    // Vier Haltepunkte statt zwei: Der Schleier soll direkt am
                    // Rand kräftig sein und danach STARK abfallen. Der lange,
                    // sehr blasse Rest ist nur dafür da, dass die Kante nicht
                    // als harte Linie endet – frühere Fassungen mit einem
                    // flachen Verlauf haben das ganze Fenster zugeweht.
                    Gradient(stops: [
                        .init(color: edge.shade.opacity(opacity), location: 0),
                        .init(color: edge.shade.opacity(opacity * 0.42), location: 0.22),
                        .init(color: edge.shade.opacity(opacity * 0.10), location: 0.55),
                        .init(color: edge.shade.opacity(0), location: 1),
                    ]),
                    startPoint: edge.from,
                    endPoint: edge.to
                )
            )
        }
    }

    /// Der Farbfleck beim Umlaufen soll am Rand entlangwandern, nicht mitten
    /// im Fenster. Weil eine einbeschriebene Ellipse in einem breiten Fenster
    /// weit vom Rand entfernt verläuft, wird der Punkt gerechnet: Ein Strahl
    /// vom Mittelpunkt unter dem Winkel `angle` wird mit dem Rahmen
    /// geschnitten – dort liegt der Fleck, um `inset` nach innen gerückt.
    private func pointOnBorder(angle: Double, size: CGSize, inset: CGFloat) -> CGPoint {
        let halfWidth = max(size.width / 2 - inset, 1)
        let halfHeight = max(size.height / 2 - inset, 1)
        let dx = cos(angle)
        let dy = sin(angle)

        // Bis wohin der Strahl in x- bzw. y-Richtung kommt; die kleinere
        // Strecke trifft den Rand zuerst.
        let toVertical = abs(dx) < 0.0001 ? Double.greatestFiniteMagnitude : Double(halfWidth) / abs(dx)
        let toHorizontal = abs(dy) < 0.0001 ? Double.greatestFiniteMagnitude : Double(halfHeight) / abs(dy)
        let distance = min(toVertical, toHorizontal)

        return CGPoint(
            x: size.width / 2 + dx * distance,
            y: size.height / 2 + dy * distance
        )
    }

    /// Ein Punkt auf dem Fensterrand samt der Richtung nach AUSSEN.
    private struct EdgeSample {
        var point: CGPoint
        var normal: CGVector
    }

    /// Tastet den Fensterrand ab: vier gerade Strecken und die beiden runden
    /// Ecken unten. Die Reihenfolge läuft einmal im Kreis (oben links
    /// beginnend, im Uhrzeigersinn), damit sich die Welle gleichmäßig
    /// darauf verteilen lässt.
    private func edgeSamples(size: CGSize, count: Int) -> [EdgeSample] {
        let inset: CGFloat = 1
        let radius = max(min(Self.bottomCornerRadius, min(size.width, size.height) / 3), 0)
        let minX = inset
        let minY = inset
        let maxX = size.width - inset
        let maxY = size.height - inset

        let topLength = maxX - minX
        let sideLength = (maxY - radius) - minY
        let arcLength = .pi * radius / 2
        let bottomLength = max((maxX - radius) - (minX + radius), 0)
        let total = topLength + sideLength + arcLength + bottomLength + arcLength + sideLength
        guard total > 0, count > 8 else { return [] }

        var samples: [EdgeSample] = []
        samples.reserveCapacity(count)

        for index in 0..<count {
            var travel = total * CGFloat(index) / CGFloat(count)
            var point = CGPoint(x: minX, y: minY)
            var normal = CGVector(dx: 0, dy: -1)

            if travel <= topLength {
                point = CGPoint(x: minX + travel, y: minY)
                normal = CGVector(dx: 0, dy: -1)
            } else {
                travel -= topLength
                if travel <= sideLength {
                    point = CGPoint(x: maxX, y: minY + travel)
                    normal = CGVector(dx: 1, dy: 0)
                } else {
                    travel -= sideLength
                    if travel <= arcLength {
                        // Ecke unten rechts: von 0° (rechts) auf 90° (unten).
                        let angle = (travel / arcLength) * (.pi / 2)
                        let arcCenter = CGPoint(x: maxX - radius, y: maxY - radius)
                        point = CGPoint(
                            x: arcCenter.x + cos(angle) * radius,
                            y: arcCenter.y + sin(angle) * radius
                        )
                        normal = CGVector(dx: cos(angle), dy: sin(angle))
                    } else {
                        travel -= arcLength
                        if travel <= bottomLength {
                            point = CGPoint(x: maxX - radius - travel, y: maxY)
                            normal = CGVector(dx: 0, dy: 1)
                        } else {
                            travel -= bottomLength
                            if travel <= arcLength {
                                // Ecke unten links: von 90° (unten) auf 180° (links).
                                let angle = .pi / 2 + (travel / arcLength) * (.pi / 2)
                                let arcCenter = CGPoint(x: minX + radius, y: maxY - radius)
                                point = CGPoint(
                                    x: arcCenter.x + cos(angle) * radius,
                                    y: arcCenter.y + sin(angle) * radius
                                )
                                normal = CGVector(dx: cos(angle), dy: sin(angle))
                            } else {
                                travel -= arcLength
                                point = CGPoint(x: minX, y: maxY - radius - travel)
                                normal = CGVector(dx: -1, dy: 0)
                            }
                        }
                    }
                }
            }

            samples.append(EdgeSample(point: point, normal: normal))
        }

        return samples
    }

    /// Der wabernde Pfad entlang des Fensterrands.
    ///
    /// ⚠️ WARUM ABGETASTET UND NICHT ALS GERADES RECHTECK:
    /// Ein Rechteckpfad ist unveränderlich – nur seine Linienbreite und
    /// Unschärfe ließen sich bewegen, und das sieht nach „heller/dunkler"
    /// aus, nicht nach Bewegung. Hier wird der Rand stattdessen in 240
    /// Punkte zerlegt und jeder Punkt senkrecht nach innen oder außen
    /// verschoben. Zwei gegenläufige Wellen mit unterschiedlicher Länge
    /// ergeben dabei ein unregelmäßiges Ziehen und Drücken – das eigentliche
    /// „Wabern".
    private func wavyEdgePath(
        in size: CGSize,
        time: TimeInterval,
        amplitude: Double,
        push: Double,
        eagerness: Double
    ) -> Path {
        let count = 240
        let samples = edgeSamples(size: size, count: count)
        guard !samples.isEmpty else { return Path() }

        // Die Wellen laufen bei aufgeregter Maus schneller – der Rand
        // "zittert" dann förmlich.
        let speed = 0.9 + 0.7 * eagerness
        var path = Path()

        for (index, sample) in samples.enumerated() {
            let around = Double(index) / Double(count)
            let wave = 0.62 * sin(around * 2 * .pi * 2.0 + time * 0.85 * speed)
                + 0.38 * sin(around * 2 * .pi * 3.7 - time * 1.25 * speed)

            // Der Mittelwert liegt leicht nach INNEN (-0,15): Der Rand
            // strahlt dadurch im Mittel ein wenig ins Fenster hinein, und
            // die Welle schiebt ihn wellenweise noch weiter hinein bzw.
            // zieht ihn zurück. Dazu kommt `push` (Anflug/Ausgang), der das
            // ganze Band nach AUSSEN vor den Fensterrand schiebt.
            let displacement = amplitude * (0.5 * wave - 0.15) + push
            let point = CGPoint(
                x: sample.point.x + sample.normal.dx * displacement,
                y: sample.point.y + sample.normal.dy * displacement
            )

            if index == 0 {
                path.move(to: point)
            } else {
                path.addLine(to: point)
            }
        }

        path.closeSubpath()
        return path
    }
}

// MARK: - Der Zustand (Ein- und Ausgang)

/// Das Glühen samt Ein- und Ausgangs-Animation.
struct InfoModeEdgeGlow: View {

    /// Kommt direkt aus dem Controller: an = Info-Modus läuft.
    let isActive: Bool

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase

    /// Die Uhr samt Ein-/Ausgangs-Verlauf.
    ///
    /// ⚠️ WARUM NICHT `withAnimation` UND NICHT `@State`:
    /// Die Fahrten waren zuerst als SwiftUI-Animationen gebaut. Beim
    /// Umschalten werden die Startwerte aber im SELBEN Durchlauf gesetzt
    /// (erst `arrive = 0`, dann animiert auf 1) – SwiftUI sieht dann zweimal
    /// denselben Wert und springt, statt zu fahren. Ausserdem braucht die
    /// Ausblendung noch Bilder, NACHDEM der Modus schon aus ist.
    /// Deshalb rechnet die Uhr die Werte aus der Zeit: Bei 30 Bildern je
    /// Sekunde ergeben die Kurven von selbst eine weiche Fahrt – ohne jede
    /// Annahme darüber, was SwiftUI gerade tut.
    @State private var clock = InfoModeGlowClock()

    /// Mausposition und „Aufregung".
    ///
    /// ⚠️ WARUM EIN EIGENES, BEOBACHTBARES OBJEKT UND KEIN `@State`:
    /// Die Uhr unten muss diese Werte LESEN und verändern. In einem
    /// `task`-Block ist ein `@State`-Wert aber auf dem Stand eingefroren, den
    /// er beim Start des Blocks hatte – das Abklingen würde dann immer von
    /// der alten Zahl aus rechnen. Über ein Objekt geht jeder Zugriff auf den
    /// aktuellen Stand.
    private let pointer = InfoModePointer.shared

    /// Deckkraft des GESAMTEN Effekts.
    ///
    /// Die einzelnen Stärken im Zeichencode sind auf „voll" abgestimmt; hier
    /// hängt der eine Regler, mit dem sich der ganze Effekt zurücknehmen
    /// lässt, ohne überall Zahlen zu ändern.
    private static let overallOpacity: Double = 0.4

    var body: some View {
        // Nur sichtbare Animationen erhalten einen Taktgeber. Nach dem
        // Ausblenden wird die Timeline vollständig entfernt; im Hintergrund
        // pausiert sie auch bei weiterhin eingeschaltetem Info-Modus.
        Group {
            if isRunning {
                TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: scenePhase != .active)) { timeline in
                    let now = timeline.date.timeIntervalSinceReferenceDate
                    let snapshot = clock.snapshot(at: now)

                    InfoModeEdgeGlowLayer(
                        strength: snapshot.strength,
                        lance: snapshot.lance,
                        arrive: snapshot.arrive,
                        pulse: snapshot.pulse,
                        time: snapshot.time,
                        emissive: colorScheme == .dark,
                        pointer: pointer.smoothedPointer(at: now),
                        excitement: pointer.excitement(at: now),
                        pointerStrength: pointer.presence(at: now)
                    )
                    .opacity(Self.overallOpacity)
                }
            }
        }
        // Die Mausposition kommt aus einer echten AppKit-Ansicht: Das Overlay
        // schaltet das Treffer-Testen ab, damit die Maus weiter frei über die
        // Dateien fahren kann (siehe `AssetInfoOverlay`) – über Gesten wäre
        // sie also gar nicht zu bekommen.
        .background {
            if effectiveActive && scenePhase == .active {
                InfoModePointerProbe { pointer.report($0) }
            }
        }
        .allowsHitTesting(false)
        .onAppear {
            if effectiveActive { clock.start() }
        }
        .onChange(of: effectiveActive) { _, active in
            if active {
                clock.start()
            } else {
                // Mausposition vergessen: Beim nächsten Öffnen soll das Glühen
                // nicht an einer alten Stelle aufleuchten.
                pointer.reset()
                clock.release()
            }
        }
        .onDisappear { clock.stop() }
        .task {
            guard Self.selfTestEnabled else { return }
            while !Task.isCancelled {
                selfTestActive = true
                try? await Task.sleep(for: .seconds(3))
                selfTestActive = false
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    /// Läuft der Taktgeber? Solange der Modus an ist – und bis die
    /// Ausblendung durch ist, auch wenn der Modus schon aus ist.
    private var isRunning: Bool {
        effectiveActive || clock.isReleasing
    }

    /// NUR ZUM PRÜFEN: Ist die Umgebungsvariable `CARTAUX_GLOW_SELFTEST`
    /// gesetzt, schaltet sich das Glühen im Takt selbst ein und aus. Damit
    /// lassen sich die Fahrten ohne Tastendruck nachmessen (siehe
    /// `InfoModeGlowTrace`). Ohne die Variable passiert hier nichts.
    private static let selfTestEnabled = ProcessInfo.processInfo.environment["CARTAUX_GLOW_SELFTEST"] != nil

    @State private var selfTestActive = false

    private var effectiveActive: Bool {
        Self.selfTestEnabled ? selfTestActive : isActive
    }
}

/// Schreibt die gezeichneten Werte mit, wenn die Umgebungsvariable
/// `CARTAUX_GLOW_TRACE` gesetzt ist – sonst passiert hier nichts.
///
/// Damit lässt sich am LAUFENDEN Programm prüfen, ob die Ein- und
/// Ausgangsfahrten wirklich in vielen kleinen Schritten gezeichnet werden,
/// statt nur zu vermuten, dass die Oberfläche die Zwischenstände liefert.
/// Ausgabe geht auf die Standardausgabe, also dorthin, wo die App gestartet
/// wurde.
enum InfoModeGlowTrace {

    private static let isEnabled = ProcessInfo.processInfo.environment["CARTAUX_GLOW_TRACE"] != nil

    nonisolated static func record(strength: Double, arrive: Double, lance: Double, pulse: Double) {
        guard isEnabled else { return }
        let stamp = String(format: "%.3f", Date().timeIntervalSince1970)
        let values = String(
            format: "strength=%.3f arrive=%.3f lance=%.3f pulse=%.3f",
            strength, arrive, lance, pulse
        )
        print("GLOW \(stamp)  \(values)")
    }
}

// MARK: - Kurven und Uhr
/// Die mathematischen Verläufe für Ein- und Ausgang.
///
/// Reine Rechnung, keine SwiftUI-Animation. Zwei Gründe:
/// 1. Ein `withAnimation` in einem `onChange`-Behandler ist unzuverlässig –
///    die Änderung fällt in einen Durchlauf, in dem SwiftUI gerade selbst
///    aktualisiert, und wird dann ohne Fahrt übernommen.
/// 2. Ein reiner Zahlenverlauf lässt sich AUSSERHALB der App ausrechnen und
///    als Bild ansehen (siehe die Prüfbilder zum Glühen) – so lässt sich
///    belegen, dass die Zwischenstände wirklich verschieden sind.
enum InfoModeGlowCurves {

    static func clamp(_ value: Double) -> Double {
        min(max(value, 0), 1)
    }

    /// EINGANG, Gesamtstärke: kommt mit leichtem Überschwingen zur Ruhe.
    ///
    /// Eine gedämpfte Schwingung: startet bei 0, schießt ein Stück über 1
    /// hinaus (das Band wird also kurz kräftiger als im Ruhezustand) und
    /// pendelt sich auf 1 ein.
    static func rise(_ progress: Double) -> Double {
        let p = clamp(progress)
        return 1 - exp(-5.2 * p) * cos(5.6 * p)
    }

    /// EINGANG, Anflug: fährt von außen ins Fenster und überschwingt dabei
    /// leicht nach innen („easeOutBack"). Werte über 1 bedeuten: kurz etwas
    /// weiter innen als der Ruhezustand.
    static func arrive(_ progress: Double) -> Double {
        let p = clamp(progress)
        let x = p - 1
        return 1 + 2.2 * x * x * x + 1.2 * x * x
    }

    /// Weiches Auslaufen („easeOutCubic").
    static func easeOut(_ progress: Double) -> Double {
        let p = clamp(progress)
        return 1 - pow(1 - p, 3)
    }

    /// AUSGANG: beginnt ruhig und kollabiert dann – so, wie etwas verlischt,
    /// das man wegzieht. Nach der Hälfte der Zeit ist noch gut die Hälfte
    /// Helligkeit da, die letzten Drittel gehen schnell.
    static func release(_ progress: Double) -> Double {
        let p = clamp(progress)
        return 1 - p * p * (0.35 + 0.65 * p)
    }

    /// Kurzer Blitz direkt beim Einschalten: sofort hell, dann schnell weg.
    static func flash(_ progress: Double) -> Double {
        let p = clamp(progress)
        let remaining = 1 - p
        return remaining * remaining
    }
}

/// Die Uhr des Glühens: hält die Zeitpunkte und rechnet daraus den Verlauf
/// für Ein- und Ausgang (siehe `InfoModeGlowCurves`).
@MainActor
@Observable
final class InfoModeGlowClock {

    /// Alle Werte in EINEM Paket.
    ///
    /// ⚠️ WARUM ALS PAKET UND NICHT ALS FÜNF EINZELNE FELDER: Jede Zuweisung
    /// an ein beobachtetes Feld lässt die Ansicht neu zeichnen. Fünf einzelne
    /// Felder wären bei 30 Bildern je Sekunde bis zu 150 Neuzeichnungen –
    /// als Paket ist es genau eine.
    struct Snapshot: Equatable {
        var strength: Double = 0
        var arrive: Double = 1
        var lance: Double = 1
        var pulse: Double = 0
        var time: TimeInterval = Date().timeIntervalSinceReferenceDate
    }

    private(set) var isReleasing = false

    @ObservationIgnored private var startedAt: TimeInterval?
    @ObservationIgnored private var releasedAt: TimeInterval?
    @ObservationIgnored private var releaseTask: Task<Void, Never>?

    /// Dauer der einzelnen Fahrten in Sekunden.
    private static let riseDuration = 0.9
    private static let arriveDuration = 0.95
    private static let sweepDuration = 1.9
    private static let flashDuration = 0.8
    private static let releaseDuration = 0.6

    /// Der Modus wurde eingeschaltet – die Einfahrten beginnen JETZT.
    func start() {
        releaseTask?.cancel()
        releaseTask = nil
        startedAt = Date().timeIntervalSinceReferenceDate
        releasedAt = nil
        isReleasing = false
    }

    /// Der Modus wurde ausgeschaltet – die Ausblendung beginnt jetzt und läuft
    /// auch dann weiter, wenn der Controller schon „aus" meldet.
    func release() {
        // Initial inactive overlays have nothing to fade. Previously they
        // started a 60 Hz timeline that was never stopped, even while invisible.
        guard startedAt != nil, releasedAt == nil else { return }
        releasedAt = Date().timeIntervalSinceReferenceDate
        isReleasing = true
        releaseTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(Self.releaseDuration)) }
            catch { return }
            guard !Task.isCancelled else { return }
            self?.stop()
        }
    }

    func stop() {
        releaseTask?.cancel()
        releaseTask = nil
        startedAt = nil
        releasedAt = nil
        isReleasing = false
    }

    /// Der aktuelle Stand zu einem Zeitpunkt.
    ///
    /// ⚠️ REINE RECHNUNG AUS DER ZEIT – bewusst kein gespeicherter Zustand und
    /// keine SwiftUI-Animation. Der Taktgeber (siehe `InfoModeEdgeGlow`) gibt
    /// den Zeitpunkt vor und zeichnet damit 30-mal je Sekunde einen echten
    /// Zwischenstand. Frühere Fassungen haben die Fahrten über `withAnimation`
    /// laufen lassen; in einem `onChange`-Behandler passiert das aber während
    /// eines Aktualisierungs-Durchlaufs von SwiftUI und wird dann ohne Fahrt
    /// übernommen – es gab schlicht keine Animation zu sehen.
    func snapshot(at time: TimeInterval) -> Snapshot {
        var next = Snapshot(time: time)

        if let startedAt {
            let elapsed = max(0, time - startedAt)
            next.strength = InfoModeGlowCurves.rise(elapsed / Self.riseDuration)
            next.arrive = InfoModeGlowCurves.arrive(elapsed / Self.arriveDuration)
            next.lance = InfoModeGlowCurves.easeOut(elapsed / Self.sweepDuration)
            next.pulse = InfoModeGlowCurves.flash(elapsed / Self.flashDuration)
        }

        // Ausblenden wird AUFMULTIPLIZIERT: Man kann auch mitten in der
        // Einblendung wieder abschalten, und dann soll es von dort aus
        // verlöschen – nicht vorher auf „voll" springen.
        if let releasedAt {
            let progress = (time - releasedAt) / Self.releaseDuration
            next.strength *= InfoModeGlowCurves.release(progress)
            next.pulse = 0
        }

        return next
    }
}

// MARK: - Mausposition

/// Mausposition und „Aufregung" für das Randglühen.
///
/// Lebt bewusst getrennt vom `AssetInfoTooltipController`: Der wird von der
/// Zeilenliste, dem Panel und den Überschriften beobachtet. Eine Mausposition,
/// die sich bis zu 100-mal je Sekunde ändert, würde dort jedes Mal alles neu
/// zeichnen – hier dagegen interessiert sie nur das Glühen.
@MainActor
@Observable
final class InfoModePointer {

    static let shared = InfoModePointer()

    /// Normiert auf 0…1 mit Ursprung OBEN links – so, wie der Zeichenbereich
    /// rechnet. Das ist der ROHWERT; zum Zeichnen wird `smoothedPointer(at:)`
    /// benutzt.
    private(set) var rawPointer: CGPoint?

    /// Das Ziel, dem die Glättung zuläuft, und der Ausgangspunkt, von dem sie
    /// beim letzten Ereignis gestartet ist.
    @ObservationIgnored private var target: CGPoint?
    @ObservationIgnored private var origin: CGPoint?
    @ObservationIgnored private var changedAt: TimeInterval = 0

    /// Spitze der „Aufregung" und wann sie gesetzt wurde.
    @ObservationIgnored private var peak: Double?
    @ObservationIgnored private var peakAt: TimeInterval?

    @ObservationIgnored private var lastPoint: CGPoint?
    @ObservationIgnored private var lastTime: TimeInterval = 0

    /// Wie schnell die Position dem Ziel nachzieht (Sekunden bis auf ~ 1 %).
    private static let smoothingTime: Double = 0.13

    private init() {}

    /// Die GEGLÄTTETE Mausposition zu einem Zeitpunkt.
    ///
    /// ⚠️ WARUM GEGLÄTTET: Ohne Glättung springt der Leuchtfleck bei jeder
    /// Mausbewegung mit – und an den Ecken sogar von einer Fensterseite auf die
    /// andere, weil der nächstgelegene Randpunkt dort die Seite wechselt. Genau
    /// das wirkte unruhig. Hier nähert sich der Wert dem Ziel mit einer
    /// Exponentialkurve; das ergibt ein weiches Nachziehen und lässt sich zu
    /// jedem Zeitpunkt ausrechnen, ohne einen Taktgeber zu brauchen.
    func smoothedPointer(at time: TimeInterval) -> CGPoint? {
        guard let target, let origin else { return target }
        let elapsed = max(0, time - changedAt)
        let factor = exp(-elapsed / Self.smoothingTime)
        return CGPoint(
            x: target.x + (origin.x - target.x) * factor,
            y: target.y + (origin.y - target.y) * factor
        )
    }

    /// Wie stark die Maus gerade zählt (0…1). Fällt weich auf 0, wenn sie das
    /// Fenster verlässt – der Leuchtfleck verschwindet dann nicht schlagartig,
    /// und die Anziehung lässt nach.
    func presence(at time: TimeInterval) -> Double {
        guard target != nil else {
            guard origin != nil else { return 0 }
            return exp(-max(0, time - changedAt) / 0.25)
        }
        return min(1, max(0, 0.45 + (time - changedAt) / 0.12))
    }

    /// 0…1: wie sehr die Maus gerade unterwegs ist.
    ///
    /// ⚠️ DER WERT WIRD GERECHNET, NICHT GESPEICHERT – und zwar mit einer
    /// weichen Anstiegsflanke. Ein Schwung setzt die Spitze fest; der Wert
    /// selbst fährt in 0,12 s dorthin und klingt danach über etwa eine Sekunde
    /// ab. Vorher sprang er mit dem Mausereignis auf seinen Endwert, was bei
    /// jeder Bewegung als kurzer Ruck zu sehen war.
    func excitement(at time: TimeInterval) -> Double {
        guard let peak, let peakAt else { return 0 }
        let elapsed = max(0, time - peakAt)
        let attack = min(1, elapsed / 0.12)
        let release = exp(-max(0, elapsed - 0.12) / 0.9)
        return peak * attack * release
    }

    /// Meldet die Mausposition – ungeglättet. Geglättet wird beim Abfragen
    /// (siehe `smoothedPointer`).
    func report(_ point: CGPoint?) {
        let moment = Date().timeIntervalSinceReferenceDate

        // Ausgangspunkt für die Glättung ist der JETZIGE geglättete Wert:
        // So beginnt die neue Annäherung dort, wo die alte gerade stand, und
        // es gibt keinen Sprung.
        origin = smoothedPointer(at: moment)
        target = point
        rawPointer = point
        changedAt = moment

        guard let point else {
            lastPoint = nil
            return
        }

        if let lastPoint, moment > lastTime {
            // Die Werte sind auf 0…1 normiert, die Geschwindigkeit hängt
            // damit nicht an der Fenstergröße: „Fensterbreiten je Sekunde".
            let distance = hypot(point.x - lastPoint.x, point.y - lastPoint.y)
            let speed = distance / (moment - lastTime)
            let wanted = min(1, speed / 2.4)
            // Nur nach OBEN: Ein kräftiger Schwung überstrahlt ein langsames
            // Nachziehen. Die weiche Fahrt macht `excitement(at:)`.
            if wanted > (peak ?? 0) {
                peak = wanted
                peakAt = moment
            }
        }

        lastPoint = point
        lastTime = moment
    }

    /// Vergisst die Maus vollständig (beim Ausschalten des Modus).
    func reset() {
        target = nil
        origin = nil
        lastPoint = nil
        peak = nil
        peakAt = nil
        rawPointer = nil
    }
}

/// Meldet die Mausposition im Fenster – als echte AppKit-Ansicht.
///
/// Zwei Gründe für AppKit statt SwiftUI:
/// - Das Overlay, in dem das Glühen liegt, schaltet das Treffer-Testen ab
///   (siehe `AssetInfoOverlay`). Über Gesten oder `.onContinuousHover`
///   bekäme man die Maus dort schlicht nicht zu sehen.
/// - Eine Ansicht, die `hitTest` grundsätzlich `nil` zurückgeben lässt,
///   stiehlt keine Klicks – die Maus kann also weiter ungehindert über die
///   Dateien fahren. Die Mausbewegungen kommen trotzdem an: Sie laufen über
///   den Mauspositions-Dienst des Fensters und nicht über das Treffer-Testen.
struct InfoModePointerProbe: NSViewRepresentable {

    let onMove: (CGPoint?) -> Void

    func makeNSView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.onMove = onMove
        return view
    }

    func updateNSView(_ view: ProbeView, context: Context) {
        view.onMove = onMove
    }

    final class ProbeView: NSView {

        var onMove: ((CGPoint?) -> Void)?

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            guard trackingAreas.isEmpty else { return }
            addTrackingArea(NSTrackingArea(
                rect: .zero,
                options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                owner: self,
                userInfo: nil
            ))
            enableMouseMovedEvents()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            enableMouseMovedEvents()
        }

        /// Ohne das schickt das Fenster überhaupt keine Mausbewegungen –
        /// eine Tracking-Area allein genügt dafür nicht.
        private func enableMouseMovedEvents() {
            window?.acceptsMouseMovedEvents = true
        }

        override func mouseMoved(with event: NSEvent) { report(event) }
        override func mouseDragged(with event: NSEvent) { report(event) }
        override func mouseEntered(with event: NSEvent) { report(event) }
        override func mouseExited(with event: NSEvent) { onMove?(nil) }

        /// Diese Ansicht liegt über dem ganzen Fensterinhalt und darf NIE ein
        /// Mausereignis an sich ziehen.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        private func report(_ event: NSEvent) {
            guard bounds.width > 1, bounds.height > 1 else { return }
            let local = convert(event.locationInWindow, from: nil)
            onMove?(CGPoint(
                x: min(max(local.x / bounds.width, 0), 1),
                // Diese Ansicht rechnet von UNTEN, der Zeichenbereich von OBEN.
                y: 1 - min(max(local.y / bounds.height, 0), 1)
            ))
        }
    }
}

// MARK: - Kleine Farbhilfe

private extension Color {

    /// Mischt zwei Farben grob in sRGB. Reicht für eine Lichtkante völlig
    /// aus – eine farbmetrisch korrekte Mischung wäre hier unnötig teuer.
    func mix(with other: Color, by amount: Double) -> Color {
        let a = Self.rgb(of: self)
        let b = Self.rgb(of: other)
        let t = min(max(amount, 0), 1)
        return Color(
            red: a.r + (b.r - a.r) * t,
            green: a.g + (b.g - a.g) * t,
            blue: a.b + (b.b - a.b) * t
        )
    }

    static func rgb(of color: Color) -> (r: Double, g: Double, b: Double) {
        let resolved = NSColor(color).usingColorSpace(.sRGB) ?? .white
        return (Double(resolved.redComponent), Double(resolved.greenComponent), Double(resolved.blueComponent))
    }
}
