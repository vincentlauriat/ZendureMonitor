import SwiftUI

/// Adresse du collecteur et jeton facultatif.
struct SettingsSheet: View {
    @Environment(NowModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var tokenDraft = ""
    /// Adresse en cours de saisie : appliquée par OK ou Entrée, jamais à chaque
    /// frappe (sinon le jeton partirait vers des hôtes à moitié tapés).
    @State private var serverDraft = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("raspberrypi.local:8897", text: $serverDraft)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .onSubmit(applyServer)
                        .accessibilityLabel("Adresse du collecteur")
                } header: {
                    Text("Collecteur 24/7")
                } footer: {
                    Text("Le collecteur de Scripts/collector, sur le réseau local ou par Tailscale hors de chez vous (nom MagicDNS en .ts.net, pas l'adresse 100.x). « demo » affiche une installation fictive. Changer d'adresse efface le jeton.")
                }
                Section {
                    SecureField(model.hasToken ? "Enregistré" : "Facultatif", text: $tokenDraft)
                        .accessibilityLabel(model.hasToken ? "Jeton, déjà enregistré" : "Jeton, facultatif")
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
            .onAppear { serverDraft = model.server }
            .navigationTitle("Réglages")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("OK") {
                        applyServer()
                        dismiss()
                    }
                }
            }
        }
    }

    private func applyServer() {
        let trimmed = serverDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed != model.server { model.server = trimmed }
    }
}
