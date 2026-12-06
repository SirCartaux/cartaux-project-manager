//
//  QuickTriggerCenter.swift
//  Cartaux Project Manager
//
//  NEU (Wunsch 2026-10-06): Auslöser für „⌘S nimmt die Datei in die Hand", die
//  OHNE den Vordergrund des Projektverwalters funktionieren.
//
//  ⚠️ WARUM ES DIESEN TYP GIBT
//
//  Ein Tastenkürzel in einer Ansicht (wie der versteckte ⌘S-Knopf in
//  `ProjectDetailView`) wirkt NUR, solange der Projektverwalter vorn ist. Wer
//  in Premiere Pro arbeitet, kann es damit nicht auslösen – genau das war der
//  Wunsch („mit BTT einen Shortkey an CPM schicken, um die ganze Zeit in
//  Premiere Pro zu bleiben").
//
//  Zwei Wege führen hier zum Ziel, und beide brauchen KEINE Sonderrechte
//  (kein Bedienungshilfen-Zugriff, kein „Eingabeüberwachung"):
//
//   1. **Globales Tastenkürzel** (`RegisterEventHotKey`, Carbon):
//      Das System ruft unsere App auf, egal wer vorn ist.
//        ⌃⌥⌘S  →  Datei in die Hand nehmen (Drag, siehe `QuickDragService.armCurrentProject`)
//        ⌃⌥⌘C  →  neueste Datei in die ZWISCHENABLAGE (ohne Drag, ohne Maus)
//      In BetterTouchTool genügt dafür die Aktion „Tastenkürzel senden".
//
//   2. **Darwin-Mitteilung** (siehe `notifyutil`): ein Shell-Befehl, den
//      BetterTouchTool als „Shell-Skript" ausführen kann – ohne Tastatur
//      überhaupt zu berühren:
//        notifyutil -p com.cartaux.quickdrag   →  Drag
//        notifyutil -p com.cartaux.quickcopy   →  Zwischenablage
//
//  ⚠️ BEWUSST NICHT ⌘S GLOBAL: In Premiere Pro ist ⌘S das Sichern. Ein global
//  registriertes ⌘S würde genau das abfangen. Deshalb liegt auf dem
//  globalen Kürzel zusätzlich ⌃ (und ⌥), während „⌘S im Programm" unverändert
//  der schnelle Weg bleibt, solange man ohnehin hier ist.
//
//  ⚠️ OHNE BTT NUTZBAR: Wer kein BetterTouchTool hat, kann den zweiten Weg
//  jederzeit im Terminal ausprobieren – genau dafür ist er da.
//

import AppKit
import Carbon.HIToolbox

/// NEU (2026-10-06): Registriert die globalen Auslöser (siehe Kopf-Kommentar).
///
/// Als App-weite Einzelinstanz wie `UndoService`/`ExternalOpener`: Die
/// Registrierung gehört ans Fenster-Ereignisziel der Anwendung
/// (`GetApplicationEventTarget`), es gibt also genau eine.
@MainActor
final class QuickTriggerCenter {

    static let shared = QuickTriggerCenter()

    /// Die Kennungen der beiden globalen Tastenkürzel – die Carbon-Rückrufe
    /// bekommen nur diese Zahl, nicht das Kürzel selbst.
    private enum HotKeyID: UInt32 {
        case drag = 1
        case copy = 2
    }

    /// Die Namen der Darwin-Mitteilungen (identisch mit dem, was auf der
    /// Kommandozeile an `notifyutil -p …` übergeben wird).
    static let dragNotification = "com.cartaux.quickdrag"
    static let copyNotification = "com.cartaux.quickcopy"

    private var hotKeyRefs: [EventHotKeyRef] = []
    private var eventHandler: EventHandlerRef?
    private var isStarted = false

    private init() {}

    /// Einmal beim Programmstart aufrufen (siehe `CartauxProjectManagerApp`).
    /// Ein zweiter Aufruf ist ein No-Op.
    func start() {
        guard !isStarted else { return }
        isStarted = true

        installEventHandler()
        registerHotKey(.drag, keyCode: UInt32(kVK_ANSI_S), modifiers: UInt32(controlKey | optionKey | cmdKey))
        registerHotKey(.copy, keyCode: UInt32(kVK_ANSI_C), modifiers: UInt32(controlKey | optionKey | cmdKey))
        registerDarwinNotifications()
    }

    // MARK: - Globales Tastenkürzel

    private func installEventHandler() {
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        // Der Rückruf darf nichts festhalten (C-Konvention) – er kommt deshalb
        // ohne Capture aus und arbeitet ausschließlich über die Einzelinstanzen.
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, _ -> OSStatus in
                guard let event else { return OSStatus(eventNotHandledErr) }

                var hotKeyID = EventHotKeyID()
                let status = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard status == noErr else { return status }

                let identifier = hotKeyID.id
                Task { @MainActor in
                    switch identifier {
                    case QuickTriggerCenter.HotKeyID.drag.rawValue:
                        QuickDragService.shared.armCurrentProject()
                    case QuickTriggerCenter.HotKeyID.copy.rawValue:
                        QuickDragService.shared.handLatestFileToClipboard()
                    default:
                        break
                    }
                }
                return noErr
            },
            1,
            &eventType,
            nil,
            &eventHandler
        )
    }

    private func registerHotKey(_ identifier: HotKeyID, keyCode: UInt32, modifiers: UInt32) {
        // Vier-Zeichen-Kennung des Anbieters ('CTX1'), wie von Carbon
        // verlangt – sie dient nur dazu, die eigenen Kürzel von fremden zu
        // unterscheiden.
        let hotKeyID = EventHotKeyID(signature: OSType(0x43545831), id: identifier.rawValue)
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            keyCode,
            modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &ref
        )
        if status == noErr, let ref {
            hotKeyRefs.append(ref)
        } else {
            // Kein Grund, den Start abzubrechen: Das Kürzel ist vielleicht von
            // einem anderen Programm belegt (dann tut dort einfach nichts) –
            // der Darwin-Weg funktioniert unabhängig davon.
            print("QuickTriggerCenter: Kürzel \(identifier) nicht registriert (Status \(status)) – evtl. von einem anderen Programm belegt.")
        }
    }

    // MARK: - Darwin-Mitteilung (für Skripte/BetterTouchTool)

    private func registerDarwinNotifications() {
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        let observer = Unmanaged.passUnretained(self).toOpaque()

        // `.deliverImmediately`: Die Mitteilung soll sofort ankommen, auch
        // wenn die App gerade nichts anderes tut – sonst wartete der Aufruf
        // auf den nächsten Leerlauf.
        for name in [Self.dragNotification, Self.copyNotification] {
            CFNotificationCenterAddObserver(
                center,
                observer,
                { _, _, name, _, _ in
                    guard let name else { return }
                    let identifier = name.rawValue as String
                    Task { @MainActor in
                        switch identifier {
                        case QuickTriggerCenter.dragNotification:
                            QuickDragService.shared.armCurrentProject()
                        case QuickTriggerCenter.copyNotification:
                            QuickDragService.shared.handLatestFileToClipboard()
                        default:
                            break
                        }
                    }
                },
                name as CFString,
                nil,
                .deliverImmediately
            )
        }
    }
}
