import SwiftUI

/// NEU (Adressbuch-Feature): Kleines Formular (Sheet) zum Anlegen bzw.
/// Bearbeiten einer `SavedAddress` – exakt analog zu
/// `PaymentMethodEditorView`, nur eben für Adressen statt
/// Zahlungsmethoden. Wird sowohl aus `InvoiceEditorView` (inline neue
/// Adresse anlegen, während man gerade eine Rechnung erstellt) als auch
/// aus `SettingsView` (Verwaltung des globalen Adressbuchs) verwendet.
struct AddressEditorView: View {
    @Environment(ProjectManager.self) private var projectManager
    @Environment(\.dismiss) private var dismiss

    // NEU: `nil` = neue Adresse anlegen, sonst wird eine bestehende
    // bearbeitet (Felder werden in `.onAppear` daraus vorbelegt).
    var addressToEdit: SavedAddress?

    // NEU: Wird nach erfolgreichem Speichern aufgerufen, damit z.B.
    // `InvoiceEditorView` die neu angelegte Adresse direkt als Auswahl
    // übernehmen kann.
    var onSave: ((SavedAddress) -> Void)?

    @State private var label = ""
    // NEU: Der auf der Rechnung zu verwendende Name (siehe
    // `SavedAddress.fullName`), getrennt vom `label` oben.
    @State private var fullName = ""
    @State private var street = ""
    @State private var postalCode = ""
    @State private var city = ""

    private var isValid: Bool {
        !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !street.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Anzeigename (z.B. \"Musterfirma GmbH\")", text: $label)
                    // NEU: Getrennt vom Anzeigename oben – der Anzeigename
                    // dient nur zum Wiedererkennen im Dropdown, dieser Name
                    // landet tatsächlich auf der Rechnung (siehe
                    // `SavedAddress.fullName`).
                    TextField("Vollständiger Name (für die Rechnung)", text: $fullName)
                }

                Section("Adresse") {
                    TextField("Straße und Hausnummer", text: $street)
                    HStack {
                        TextField("PLZ", text: $postalCode)
                            .frame(width: 80)
                        TextField("Ort", text: $city)
                    }
                }
            }
            .navigationTitle(addressToEdit == nil ? "Neue Adresse" : "Adresse bearbeiten")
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
        .frame(minWidth: 380, minHeight: 260)
        .onAppear(perform: loadExistingValues)
    }

    private func loadExistingValues() {
        guard let addressToEdit else { return }
        label = addressToEdit.label
        fullName = addressToEdit.fullName
        street = addressToEdit.street
        postalCode = addressToEdit.postalCode
        city = addressToEdit.city
    }

    private func save() {
        let address = SavedAddress(
            id: addressToEdit?.id ?? UUID(),
            label: label.trimmingCharacters(in: .whitespacesAndNewlines),
            street: street.trimmingCharacters(in: .whitespacesAndNewlines),
            postalCode: postalCode.trimmingCharacters(in: .whitespacesAndNewlines),
            city: city.trimmingCharacters(in: .whitespacesAndNewlines),
            fullName: fullName.trimmingCharacters(in: .whitespacesAndNewlines)
        )

        if addressToEdit != nil {
            projectManager.updateAddress(address)
        } else {
            projectManager.addAddress(address)
        }
        onSave?(address)
        dismiss()
    }
}
