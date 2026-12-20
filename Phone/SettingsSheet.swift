import SwiftUI

/// Adresse du collecteur et jeton facultatif.
struct SettingsSheet: View {
    @Environment(NowModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var tokenDraft = ""

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            Form {
                Section {
                    TextField("raspberrypi.local:8897", text: $model.server)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                } header: {
                    Text("Collecteur 24/7")
                } footer: {
                    Text("Le collecteur de Scripts/collector, sur le réseau local ou par Tailscale hors de chez vous. « demo » affiche une installation fictive.")
                }
                Section {
                    SecureField(model.hasToken ? "Enregistré" : "Facultatif", text: $tokenDraft)
                    Button("Enregistrer le jeton") {
                        model.saveToken(tokenDraft)
                        tokenDraft = ""
                    }
                    .disabled(tokenDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if model.hasToken {
                        Button("Effacer le jeton", role: .destructive) { model.saveToken("") }
                    }
                } header: {
                    Text("Jeton")
                } footer: {
                    Text("Le même que COLLECTOR_TOKEN sur le collecteur, s'il en a un. Rangé dans le trousseau.")
                }
            }
            .navigationTitle("Réglages")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("OK") { dismiss() }
                }
            }
        }
    }
}
