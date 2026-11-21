import SwiftUI

/// Network identity and diagnostics.
struct AdvancedView: View {
    @AppStorage(Pref.customUserAgent.name) private var userAgent = Pref.customUserAgent.defaultValue
    @AppStorage(Pref.readerPerfLogging.name) private var perfLogging = Pref.readerPerfLogging.defaultValue
    @State private var logFile: URL?
    @State private var logError: String?

    var body: some View {
        List {
            Section {
                TextField(HTTPClient.builtInUserAgent, text: $userAgent, axis: .vertical)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .lineLimit(1...4)
                    .font(.footnote)
                if !userAgent.isEmpty {
                    Button("Use the built-in user agent", role: .destructive) { userAgent = "" }
                }
            } header: {
                Text("User agent")
            } footer: {
                Text("Sent to sources, images and downloads. Some sites tie their Cloudflare clearance to it, so clear cookies after changing it.")
            }
            .themedRows()

            Section {
                Toggle(isOn: $perfLogging) {
                    Label { Text("Reader performance logging") } icon: { SettingsIcon(systemName: "speedometer", color: .orange) }
                }
            } footer: {
                Text("Records memory, frame timing and page loading while you read, for Share logs. Costs a little performance while on. Keeps the last 5 sessions.")
            }
            .themedRows()

            Section {
                if let logFile {
                    ShareLink(item: logFile) {
                        Label { Text("Share logs").foregroundStyle(.primary) } icon: { SettingsIcon(systemName: "square.and.arrow.up.fill", color: .blue) }
                    }
                } else {
                    Button(action: prepareLogs) {
                        Label { Text("Prepare logs").foregroundStyle(.primary) } icon: { SettingsIcon(systemName: "doc.plaintext.fill", color: .blue) }
                    }
                }
            } footer: {
                Text(logError ?? "The last 500 lines Ahoge logged since it opened, saved reader performance sessions and Apple's crash and hang reports. They can name the titles and sources you used.")
            }
            .themedRows()
        }
        .navigationTitle("Advanced")
        .navigationBarTitleDisplayMode(.inline)
        .themedScreen()
    }

    private func prepareLogs() {
        Task {
            do {
                let url = try await Task.detached(priority: .userInitiated) { try AppLog.exportFile() }.value
                logFile = url
                logError = nil
            } catch {
                logError = "Could not read the log: \(error.localizedDescription)"
            }
        }
    }
}
