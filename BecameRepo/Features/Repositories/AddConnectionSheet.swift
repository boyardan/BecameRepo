import SwiftUI

struct AddConnectionSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppState.self) private var appState

    @State private var hostType: BitbucketHostType = .server
    @State private var displayName = ""
    @State private var baseURL = "https://bitbucket.company.internal"
    @State private var workspaceOrProject = ""
    @State private var username = ""
    @State private var token = ""
    @State private var isTesting = false
    @State private var statusMessage: String?
    @State private var isStatusError = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Host type") {
                    Picker("Bitbucket type", selection: $hostType) {
                        ForEach(BitbucketHostType.allCases) { option in
                            Text(option.label).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: hostType) { _, newValue in
                        if newValue == .cloud {
                            baseURL = "https://api.bitbucket.org"
                        } else if baseURL == "https://api.bitbucket.org" {
                            baseURL = "https://bitbucket.company.internal"
                        }
                    }
                }

                Section("Connection details") {
                    TextField("Label (e.g. Work Bitbucket)", text: $displayName)
                        .textInputAutocapitalization(.words)

                    if hostType == .server {
                        TextField("Server base URL", text: $baseURL)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()

                        TextField("Project key (optional, e.g. PAY)", text: $workspaceOrProject)
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                    } else {
                        TextField("Workspace slug (required)", text: $workspaceOrProject)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()

                        TextField("Bitbucket username (for App Password)", text: $username)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                }

                Section {
                    SecureField(
                        hostType == .server ? "Personal Access Token" : "App Password or API Token",
                        text: $token
                    )
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                } header: {
                    Text("Credentials")
                } footer: {
                    Text("Tokens are stored locally in iOS Keychain and never logged.")
                }

                if let statusMessage {
                    Section {
                        HStack(spacing: Theme.Space.sm) {
                            StatusDot(color: isStatusError ? Theme.Colors.negative : Theme.Colors.positive)
                            Text(statusMessage)
                                .font(Theme.Fonts.secondary)
                                .foregroundStyle(isStatusError ? Theme.Colors.negative : Theme.Colors.positive)
                        }
                    }
                }

                Section {
                    Button {
                        Task { await testConnection() }
                    } label: {
                        HStack {
                            Text(isTesting ? "Testing connection" : "Test connection")
                            Spacer()
                            if isTesting { ProgressView() }
                        }
                    }
                    .disabled(isTesting || !isValidForm)
                }
            }
            .navigationTitle("Connect Bitbucket")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        Task { await saveAndClose() }
                    }
                    .disabled(!isValidForm || isTesting)
                }
            }
        }
    }

    private var isValidForm: Bool {
        let cleanToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanToken.isEmpty else { return false }
        if hostType == .cloud {
            return !workspaceOrProject.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return !baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func buildConnection() -> BitbucketConnection {
        let fallbackName = hostType == .server ? "Bitbucket Server" : "Bitbucket Cloud"
        let name = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        var cleanedHost = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        var cleanedProject = workspaceOrProject.trimmingCharacters(in: .whitespacesAndNewlines)

        if hostType == .server, let parsed = URL(string: cleanedHost), let scheme = parsed.scheme, let host = parsed.host {
            var origin = "\(scheme)://\(host)"
            if let port = parsed.port {
                origin += ":\(port)"
            }
            let components = parsed.pathComponents.filter { $0 != "/" }
            if cleanedProject.isEmpty,
               let idx = components.firstIndex(of: "projects"),
               idx + 1 < components.count {
                cleanedProject = components[idx + 1]
            }
            cleanedHost = origin
        }

        return BitbucketConnection(
            id: UUID(),
            displayName: name.isEmpty ? fallbackName : name,
            hostType: hostType,
            baseURL: hostType == .cloud ? "https://api.bitbucket.org" : cleanedHost,
            workspaceOrProject: cleanedProject,
            username: username.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    private func testConnection() async {
        isTesting = true
        statusMessage = nil
        let candidate = buildConnection()
        do {
            try await appState.liveService.testConnection(candidate, token: token.trimmingCharacters(in: .whitespacesAndNewlines))
            isStatusError = false
            statusMessage = "Connected successfully."
        } catch {
            isStatusError = true
            statusMessage = error.localizedDescription
        }
        isTesting = false
    }

    private func saveAndClose() async {
        let candidate = buildConnection()
        await appState.saveConnection(candidate, token: token.trimmingCharacters(in: .whitespacesAndNewlines))
        dismiss()
    }
}
