import SwiftUI

/// NEU: Kleines Formular (Sheet) zum Anlegen bzw. Bearbeiten einer
/// `SavedPaymentMethod`. Wird sowohl aus `InvoiceEditorView` (inline neue
/// Methode anlegen, während man gerade eine Rechnung erstellt) als auch
/// aus `SettingsView` (Verwaltung bestehender Methoden) verwendet – daher
/// bewusst als eigenständige View mit einem Callback statt fest an eine
/// der beiden Aufrufer gebunden.
struct PaymentMethodEditorView: View {
    @Environment(ProjectManager.self) private var projectManager
    @Environment(\.dismiss) private var dismiss

    // NEU: `nil` = neue Zahlungsmethode anlegen, sonst wird eine
    // bestehende bearbeitet (Felder werden in `.onAppear` daraus vorbelegt).
    var methodToEdit: SavedPaymentMethod?

    // NEU: Wird nach erfolgreichem Speichern aufgerufen, damit z.B.
    // `InvoiceEditorView` die neu angelegte Methode direkt als Auswahl
    // übernehmen kann.
    var onSave: ((SavedPaymentMethod) -> Void)?

    @State private var label = ""
    @State private var type: InvoicePaymentMethodType = .payPal
    @State private var payPalAddress = ""
    @State private var accountHolder = ""
    @State private var iban = ""
    @State private var bic = ""
    @State private var bankName = ""

    private var isValid: Bool {
        guard !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        switch type {
        case .payPal:
            return !payPalAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .bankTransfer:
            return !iban.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !accountHolder.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Anzeigename (z.B. \"PayPal privat\")", text: $label)
                    Picker("Typ", selection: $type) {
                        Text("PayPal").tag(InvoicePaymentMethodType.payPal)
                        Text("Banküberweisung").tag(InvoicePaymentMethodType.bankTransfer)
                    }
                }

                if type == .payPal {
                    Section("PayPal") {
                        TextField("PayPal-Adresse", text: $payPalAddress)
                    }
                } else {
                    Section("Bankverbindung") {
                        TextField("Kontoinhaber", text: $accountHolder)
                        TextField("IBAN", text: $iban)
                        TextField("BIC", text: $bic)
                        TextField("Bank", text: $bankName)
                    }
                }
            }
            .navigationTitle(methodToEdit == nil ? "Neue Zahlungsmethode" : "Zahlungsmethode bearbeiten")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Speichern") { save() }
                        .disabled(!isValid)
                }
            }
        }
        .frame(minWidth: 380, minHeight: 320)
        .onAppear(perform: loadExistingValues)
    }

    private func loadExistingValues() {
        guard let methodToEdit else { return }
        label = methodToEdit.label
        type = methodToEdit.type
        payPalAddress = methodToEdit.payPalAddress ?? ""
        accountHolder = methodToEdit.accountHolder ?? ""
        iban = methodToEdit.iban ?? ""
        bic = methodToEdit.bic ?? ""
        bankName = methodToEdit.bankName ?? ""
    }

    private func save() {
        let trimmedLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let method = SavedPaymentMethod(
            id: methodToEdit?.id ?? UUID(),
            label: trimmedLabel,
            type: type,
            payPalAddress: type == .payPal ? payPalAddress.trimmingCharacters(in: .whitespacesAndNewlines) : nil,
            accountHolder: type == .bankTransfer ? accountHolder.trimmingCharacters(in: .whitespacesAndNewlines) : nil,
            iban: type == .bankTransfer ? iban.trimmingCharacters(in: .whitespacesAndNewlines) : nil,
            bic: type == .bankTransfer ? bic.trimmingCharacters(in: .whitespacesAndNewlines) : nil,
            bankName: type == .bankTransfer ? bankName.trimmingCharacters(in: .whitespacesAndNewlines) : nil
        )

        if methodToEdit != nil {
            projectManager.updatePaymentMethod(method)
        } else {
            projectManager.addPaymentMethod(method)
        }
        onSave?(method)
        dismiss()
    }
}
