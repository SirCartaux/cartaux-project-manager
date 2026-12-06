//
//  ProjectDetailEditModifiers.swift
//  Cartaux Project Manager
//
//  NEU (Ursachenbehebung "unable to type-check in reasonable time", 2026-09-30):
//  Alerts aus der Modifier-Kette von `ProjectDetailView`.
//

import SwiftUI

/// Eine Ja/Nein-Rückfrage mit destruktiver Bestätigung.
///
/// ⚠️ WARUM DAS AUSGELAGERT IST: `mainContentColumn` in `ProjectDetailView`
/// war eine einzige, über dreihundert Zeilen lange Modifier-Kette. `alert`-
/// Blöcke mit Trailing-Closures sind darin teuer zu prüfen; der Compiler
/// brach ab mit
///
///     error: the compiler is unable to type-check this expression in
///     reasonable time; try breaking up the expression into distinct
///     sub-expressions
///
/// und die gemeldete Zeile wanderte bei jeder Änderung INNERHALB des
/// Bereichs mit (1172 → 1177 → 933 → 1243). Der Brennpunkt war also schlicht
/// der Umfang. Als eigener `ViewModifier` hat jeder Block seinen eigenen
/// Typprüfungs-Kontext, und die Kette selbst wird kürzer.
struct DestructiveConfirmationModifier: ViewModifier {

    let title: String
    let message: String?
    let confirmTitle: String
    @Binding var isPresented: Bool
    let onCancel: () -> Void
    let onConfirm: () -> Void

    func body(content: Content) -> some View {
        content.alert(title, isPresented: $isPresented) {
            Button("Abbrechen", role: .cancel) {
                onCancel()
            }
            Button(confirmTitle, role: .destructive) {
                onConfirm()
            }
        } message: {
            if let message {
                Text(message)
            }
        }
    }
}

/// Alert zum Benennen eines neuen ZIP-Archivs.
///
/// Der eigentliche Packvorgang läuft danach asynchron über
/// `ProjectManager.zipOperations` – dieser Alert blockiert also nichts.
struct CreateZipAlertModifier: ViewModifier {

    @Binding var isPresented: Bool
    @Binding var name: String
    let onCancel: () -> Void
    let onCreate: (String) -> Void

    func body(content: Content) -> some View {
        content.alert("ZIP-Archiv erstellen", isPresented: $isPresented) {
            TextField("Name", text: $name)
            Button("Abbrechen", role: .cancel) {
                onCancel()
            }
            Button("Erstellen") {
                onCreate(name)
            }
        }
    }
}
