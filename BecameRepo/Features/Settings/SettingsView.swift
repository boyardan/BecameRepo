import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppState.self) private var appState

    @State private var geminiKeyInput = ""
    @State private var keyStatusMessage: String?
    @State private var showConnectSheet = false

    var body: some View {
        @Bindable var state = appState

        NavigationStack {
            Form {
                Section {
                    Picker("Model", selection: $state.selectedModelID) {
                        ForEach(appState.availableModelIDs, id: \.self) { modelID in
                            Text(GeminiModelCatalog.label(for: modelID)).tag(modelID)
                        }
                    }

                    Button {
                        Task { await appState.refreshGeminiModels() }
                    } label: {
                        HStack {
                            Text(appState.isRefreshingModels ? "Checking available models" : "Refresh model list")
                            Spacer()
                            if appState.isRefreshingModels { ProgressView() }
                        }
                    }
                    .disabled(!appState.hasGeminiAPIKey || appState.isRefreshingModels)

                    SecureField(
                        appState.hasGeminiAPIKey ? "Saved in Keychain (enter to replace)" : "Gemini API key (AIza...)",
                        text: $geminiKeyInput
                    )
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                    HStack {
                        Button("Save API key") {
                            if appState.saveGeminiAPIKey(geminiKeyInput) {
                                geminiKeyInput = ""
                                keyStatusMessage = "Saved in iOS Keychain."
                            }
                        }
                        .disabled(geminiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                        Spacer()

                        if appState.hasGeminiAPIKey {
                            Button("Remove", role: .destructive) {
                                appState.removeGeminiAPIKey()
                                keyStatusMessage = "API key removed."
                            }
                        }
                    }

                    if let keyStatusMessage {
                        Text(keyStatusMessage)
                            .font(Theme.Fonts.meta)
                            .foregroundStyle(Theme.Colors.textSecondary)
                    }
                } header: {
                    Text("Gemini Agent")
                } footer: {
                    Text(appState.modelListMessage ?? "Models are loaded from your Gemini API key. If a model is retired, the agent switches to an available one automatically.")
                }

                Section {
                    if appState.connections.isEmpty {
                        Text("No live Bitbucket host configured. Demo repositories remain available.")
                            .font(Theme.Fonts.secondary)
                            .foregroundStyle(Theme.Colors.textSecondary)
                    } else {
                        ForEach(appState.connections) { conn in
                            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                                HStack {
                                    Text(conn.displayName)
                                        .font(Theme.Fonts.bodyMedium)
                                    Spacer()
                                    KeycapBadge(text: conn.hostType == .server ? "Server" : "Cloud")
                                }
                                Text(conn.hostType == .server ? conn.normalizedBaseURL : conn.workspaceOrProject)
                                    .font(Theme.Fonts.meta)
                                    .foregroundStyle(Theme.Colors.textMuted)
                            }
                        }
                        .onDelete { offsets in
                            let targets = offsets.map { appState.connections[$0] }
                            Task {
                                for conn in targets {
                                    await appState.removeConnection(conn)
                                }
                            }
                        }
                    }

                    Button("Add Bitbucket connection") {
                        showConnectSheet = true
                    }
                } header: {
                    Text("Bitbucket connections")
                }

                Section("Appearance") {
                    Picker("Theme", selection: $state.appearance) {
                        ForEach(AppearancePreference.allCases) { pref in
                            Text(pref.label).tag(pref)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                Section {
                    VStack(alignment: .leading, spacing: Theme.Space.xs) {
                        Text("Secret File Guard active")
                            .font(Theme.Fonts.bodyMedium)
                            .foregroundStyle(Theme.Colors.textPrimary)
                        Text("Files matching .env, *.pem, *.key, *.p12, id_rsa, or credentials.json are never read by the Gemini agent. Repositories can also be locked individually on the Repos tab.")
                            .font(Theme.Fonts.secondary)
                            .foregroundStyle(Theme.Colors.textSecondary)
                    }
                    .padding(.vertical, Theme.Space.xs)
                } header: {
                    Text("Code privacy")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        if !geminiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            appState.saveGeminiAPIKey(geminiKeyInput)
                            geminiKeyInput = ""
                        }
                        dismiss()
                    }
                }
            }
            .sheet(isPresented: $showConnectSheet) {
                AddConnectionSheet()
            }
        }
    }
}

#Preview("Settings") {
    SettingsView()
        .environment(AppState())
}
