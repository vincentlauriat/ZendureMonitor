import SwiftUI

/// Saisie des identifiants du compte Zendure (compte principal) pour
/// l'historique, partagée par la section Historique (carte de configuration)
/// et Réglages → Avancé (feuille « Se connecter… »). Stockés uniquement dans
/// le trousseau.
struct ZendureAccountForm: View {
    @EnvironmentObject private var history: HistoryService
    @State private var account = ""
    @State private var password = ""
    /// Affiche un bouton Annuler (feuille) quand il est fourni.
    var onCancel: (() -> Void)?
    /// Appelé une fois les identifiants enregistrés (fermeture de la feuille).
    var onSignedIn: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("L'historique (jusqu'à 365 jours) passe par l'API privée de l'app mobile : elle exige l'e-mail et le mot de passe du **compte principal** Zendure — le Cloud Key ne suffit pas. Identifiants stockés uniquement dans le trousseau macOS.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            TextField("E-mail du compte Zendure", text: $account)
                .textFieldStyle(.roundedBorder)
                .textContentType(.username)
            SecureField("Mot de passe", text: $password)
                .textFieldStyle(.roundedBorder)
                .textContentType(.password)
                .onSubmit(apply)

            HStack {
                Spacer()
                if let onCancel {
                    Button("Annuler", action: onCancel)
                        .keyboardShortcut(.cancelAction)
                }
                Button("Se connecter", action: apply)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSubmit)
            }
        }
    }

    private var canSubmit: Bool {
        !account.trimmingCharacters(in: .whitespaces).isEmpty && !password.isEmpty
    }

    private func apply() {
        guard canSubmit else { return }
        history.saveCredentials(account: account, password: password)
        password = ""
        Task { await history.load(rangeDays: 30) }
        onSignedIn()
    }
}

/// Feuille « Se connecter… » de Réglages → Avancé.
struct ZendureAccountSignInSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("Compte Zendure (historique)", systemImage: "person.badge.key")
                .font(.headline)
            ZendureAccountForm(onCancel: { dismiss() }, onSignedIn: { dismiss() })
        }
        .padding(20)
        .frame(width: 420)
    }
}
