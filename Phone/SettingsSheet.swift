import SwiftUI

/// D'où viennent les mesures : compte Zendure, collecteur 24/7 ou démonstration.
struct SettingsSheet: View {
    @Environment(NowModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// Source en cours de choix : appliquée par OK, ou par une connexion réussie.
    @State private var kind = SharedStore.SourceKind.account
    @State private var tokenDraft = ""
    /// Adresse en cours de saisie : appliquée par OK ou Entrée, jamais à chaque
    /// frappe (sinon le jeton partirait vers des hôtes à moitié tapés).
    @State private var serverDraft = ""
    @State private var email = ""
    @State private var password = ""
    @State private var signInError: String?
    @State private var signingIn: Task<Void, Never>?
    @State private var askingSignOut = false

    var body: some View {
        NavigationStack {
            Form {
                Section("D'où viennent tes mesures ?") {
                    Picker("Source", selection: $kind) {
                        Text("Mon compte Zendure").tag(SharedStore.SourceKind.account)
                        Text("Un collecteur 24/7").tag(SharedStore.SourceKind.collector)
                        Text("Démonstration").tag(SharedStore.SourceKind.demo)
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
                switch kind {
                case .account: accountSection
                case .collector: collectorSections
                case .demo:
                    Section {} footer: { Text("Une installation fictive, pour découvrir l'app.") }
                }
            }
            .onAppear {
                kind = model.sourceKind ?? .account
                serverDraft = model.server == NowModel.demoServer ? "" : model.server
            }
            .onDisappear { signingIn?.cancel() }
            .navigationTitle("Réglages")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("OK") {
                        apply()
                        dismiss()
                    }
                    .disabled(signingIn != nil)
                }
            }
        }
    }

    // MARK: - Compte Zendure

    @ViewBuilder
    private var accountSection: some View {
        if model.account != nil, !model.needsSignIn {
            Section {
                Label("Connecté", systemImage: "checkmark.circle")
                signOutButton
            } footer: {
                Text("Lecture seule : l'app ne change aucun réglage de tes batteries.")
            }
        } else {
            Section {
                TextField("E-mail", text: $email)
                    .textContentType(.username)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("Mot de passe", text: $password)
                    .textContentType(.password)
                    .onSubmit(signIn)
                Button(action: signIn) {
                    HStack {
                        Text("Se connecter")
                        Spacer()
                        if signingIn != nil { ProgressView().accessibilityLabel("Connexion en cours") }
                    }
                }
                .disabled(!canSignIn)
                if let signInError {
                    Label {
                        Text(signInError)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                    }
                    .font(.footnote)
                }
                if model.account != nil { signOutButton }
            } header: {
                Text("Compte Zendure")
            } footer: {
                Text("Tes identifiants restent dans le trousseau de cet iPhone et ne servent qu'à lire tes données chez Zendure. Comptes européens seulement. Cette app n'est pas affiliée à Zendure.")
            }
        }
    }

    private var signOutButton: some View {
        Button("Se déconnecter", role: .destructive) { askingSignOut = true }
            .disabled(signingIn != nil)
            .confirmationDialog("Se déconnecter du compte Zendure ?", isPresented: $askingSignOut, titleVisibility: .visible) {
                Button("Se déconnecter", role: .destructive) { Task { await model.signOut() } }
            } message: {
                Text("Les identifiants et les mesures gardées sur cet iPhone seront effacés.")
            }
    }

    private var canSignIn: Bool {
        signingIn == nil && !password.isEmpty && !email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func signIn() {
        guard canSignIn else { return }
        signInError = nil
        signingIn = Task {
            defer { signingIn = nil }
            do {
                try await model.signIn(account: email, password: password)
                password = ""
                dismiss()
            } catch is CancellationError {
            } catch let error as URLError where error.code == .cancelled {
            } catch ZendureAccount.Failure.signInRequired {
                signInError = String(localized: "Zendure a refusé cet e-mail ou ce mot de passe.")
                AccessibilityNotification.Announcement(signInError ?? "").post()
            } catch {
                signInError = error.localizedDescription
                AccessibilityNotification.Announcement(signInError ?? "").post()
            }
        }
    }

    // MARK: - Collecteur

    @ViewBuilder
    private var collectorSections: some View {
        Section {
            TextField("raspberrypi.local:8897", text: $serverDraft)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .onSubmit(apply)
                .accessibilityLabel("Adresse du collecteur")
        } header: {
            Text("Collecteur 24/7")
        } footer: {
            Text("Le collecteur de Scripts/collector, sur le réseau local ou par Tailscale hors de chez vous (nom MagicDNS en .ts.net, pas l'adresse 100.x). Changer d'adresse efface le jeton.")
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

    /// Le compte n'est choisi qu'une fois connecté, le collecteur qu'avec une adresse.
    private func apply() {
        switch kind {
        case .account:
            if model.account != nil { model.choose(.account) }
        case .collector:
            let address = serverDraft.trimmingCharacters(in: .whitespacesAndNewlines)
            if address != model.server { model.server = address }
            if !address.isEmpty { model.choose(address == NowModel.demoServer ? .demo : .collector) }
        case .demo: model.choose(.demo)
        }
    }
}
