import SwiftUI
import UIKit
import UniformTypeIdentifiers
import AuthenticationServices

struct DriveSettings: View {
    let drive: NotebookDrive
    @Environment(\.palette) private var palette
    @State private var picking = false
    @State private var disconnecting = false
    @State private var error: String?
    @State private var copied = false
    @State private var signingOut = false
    @State private var requestState: String?
    @Environment(\.scenePhase) private var phase

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Image(systemName: "macbook").font(.title2)
                        Image(systemName: "ellipsis").foregroundStyle(palette.glow)
                        Image(systemName: "icloud").font(.title)
                        Image(systemName: "ellipsis").foregroundStyle(palette.glow)
                        Image(systemName: "iphone").font(.title2)
                        Spacer()
                        if drive.busy { ProgressView().tint(.white) }
                    }
                    Text(drive.connected ? drive.folderName ?? "Connected" : "Pick up where you left off")
                        .font(.title2.bold()).fixedSize(horizontal: false, vertical: true)
                    if let issue = drive.issue {
                        Label(issue, systemImage: "exclamationmark.triangle").font(.subheadline)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if let date = drive.lastCheck {
                        Text("Last checked \(date.formatted(date: .abbreviated, time: .shortened))").font(.subheadline)
                    } else {
                        Text("Use the same private folder on your Mac and iPhone. Your work stays available offline.")
                            .font(.subheadline).fixedSize(horizontal: false, vertical: true)
                    }
                }.padding(20).foregroundStyle(.white)
                    .listRowInsets(EdgeInsets()).listRowBackground(palette.screen)
                if drive.connected && drive.account.signedIn {
                    Button { Task { await drive.check() } } label: {
                        Label("Sync now", systemImage: "arrow.triangle.2.circlepath")
                    }.disabled(drive.busy).accessibilityIdentifier("SyncNow")
                }
            }
            Section {
                if drive.account.signedIn {
                    Label("Signed in with Apple", systemImage: "checkmark.circle.fill")
                    Button("Sign out and pause sync", role: .destructive) { signingOut = true }
                        .disabled(drive.busy).accessibilityIdentifier("SyncSignOut")
                } else if drive.available {
                    SignInWithAppleButton(.signIn) { request in
                        let state = UUID().uuidString
                        requestState = state
                        request.state = state
                        request.requestedScopes = []
                    } onCompletion: { result in
                        switch result {
                        case .success(let authorization):
                            guard let id = authorization.credential as? ASAuthorizationAppleIDCredential,
                                  let expected = requestState, expected == id.state else {
                                error = "The sign-in response didn’t match. Please try again."
                                return
                            }
                            requestState = nil
                            Task {
                                do {
                                    // A new identity must explicitly choose its private folder.
                                    try await drive.authorize(id.user)
                                } catch { self.error = error.localizedDescription }
                            }
                        case .failure(let failure):
                            requestState = nil
                            if (failure as? ASAuthorizationError)?.code != .canceled {
                                error = "Apple couldn’t sign you in. Try again when connected."
                            }
                        }
                    }
                    .signInWithAppleButtonStyle(palette.night ? .white : .black)
                    .frame(maxWidth: 375, minHeight: 48, maxHeight: 48)
                    .disabled(drive.busy || drive.account.checking)
                    .accessibilityIdentifier("SyncSignIn")
                    if let problem = drive.account.issue {
                        Text(problem).font(.footnote)
                        Button("Check sign-in again") { Task { _ = await drive.account.refresh() } }
                    }
                }
            } header: { Text("Apple Account") } footer: {
                Text("Sign-in is required only for sync. Math Zen keeps an Apple identifier in this device’s Keychain. No name or email is requested. Pro purchases use your App Store account separately.")
            }
            Section {
                Text("Run this in Terminal on your Mac. New connections use the Math Zen folder in iCloud Drive.")
                Button {
                    UIPasteboard.general.string = "math sync on"
                    copied = true
                } label: {
                    HStack {
                        Text("math sync on").font(.body.monospaced())
                        Spacer()
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    }
                }.accessibilityLabel(copied ? "Copied math sync on" : "Copy math sync on")
                Text("Select the folder shown by math sync status, even if it has the old name. Only use a private folder. Anyone with access can read and change your notebooks.")
                if drive.connected {
                    Button("Disconnect this device", role: .destructive) { disconnecting = true }.disabled(drive.busy)
                } else if drive.available && drive.account.signedIn {
                    Button { picking = true } label: {
                        Label("Choose iCloud Drive folder", systemImage: "folder.badge.plus")
                    }.accessibilityIdentifier("PickSyncFolder")
                } else if !drive.available {
                    Text("Reopen your saved notebooks before connecting.")
                } else {
                    Text("Sign in above to choose a folder.").foregroundStyle(.secondary)
                }
            } header: { Text("Connect your devices") } footer: {
                Text("All notebooks, calculations, bookmarks, local variables and functions sync both ways, including deletions. Your draft, device-wide values and preferences stay here.")
            }
            Section {
                Text("Changes save as you work. Math Zen checks the folder when you return and every 30 seconds while open. In the terminal, use /sync now to refresh an idle session.")
            } header: { Text("While connected") } footer: {
                Text("If both devices edit the same value offline, one version wins. Both calculations stay in history. Back up your notebooks before connecting.")
            }
        }
        .navigationTitle("iCloud Drive")
        .task(id: phase) {
            if phase == .active && drive.available && !drive.busy { _ = await drive.account.refresh() }
        }
        .confirmationDialog("Sign out of Math Zen?", isPresented: $signingOut, titleVisibility: .visible) {
            Button("Sign out", role: .destructive) { drive.signOut() }
        } message: {
            Text("This removes the saved login and disconnects this device. Your notebooks stay on this device and in iCloud Drive.")
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let folder): Task { await drive.connect(folder) }
            case .failure(let failure): error = failure.localizedDescription
            }
        }
        .alert("Couldn’t connect", isPresented: Binding(get: { error != nil }, set: { _ in error = nil })) {
            Button("OK", role: .cancel) {}
        } message: { Text(error ?? "") }
        .confirmationDialog("Disconnect this device?", isPresented: $disconnecting, titleVisibility: .visible) {
            Button("Disconnect", role: .destructive) { drive.disconnect() }
        } message: {
            Text("Local notebooks and Drive files will stay in place. Changes you make offline will merge if you reconnect.")
        }
    }
}
