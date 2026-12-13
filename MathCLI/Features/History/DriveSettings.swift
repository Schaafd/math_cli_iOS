import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct DriveSettings: View {
    let drive: NotebookDrive
    @Environment(\.palette) private var palette
    @State private var picking = false
    @State private var disconnecting = false
    @State private var error: String?
    @State private var copied = false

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
                if drive.connected {
                    Button { Task { await drive.check() } } label: {
                        Label("Sync now", systemImage: "arrow.triangle.2.circlepath")
                    }.disabled(drive.busy).accessibilityIdentifier("SyncNow")
                }
            }
            Section {
                Text("On your Mac, run this in Terminal to create the Math CLI folder in iCloud Drive.")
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
                Text("On this device, select that same folder in Files. Everyone with access to the folder can read and change your notebooks.")
                if drive.connected {
                    Button("Disconnect this device", role: .destructive) { disconnecting = true }.disabled(drive.busy)
                } else if drive.available {
                    Button { picking = true } label: {
                        Label("Choose iCloud Drive folder", systemImage: "folder.badge.plus")
                    }.accessibilityIdentifier("PickSyncFolder")
                } else {
                    Text("Reopen your saved notebooks before connecting.")
                }
            } header: { Text("Connect your devices") } footer: {
                Text("All notebooks, calculations, bookmarks, local variables and functions sync both ways, including deletions. Your draft, device-wide values and preferences stay here.")
            }
            Section {
                Text("Changes save as you work. Math CLI checks the folder when you return and every 30 seconds while open. In the terminal, use /sync now to refresh an idle session.")
            } header: { Text("While connected") } footer: {
                Text("If both devices edit the same value offline, one version wins. Both calculations stay in history. Back up your notebooks before connecting.")
            }
        }
        .navigationTitle("iCloud Drive")
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let folder): Task { await drive.connect(folder) }
            case .failure(let failure): error = failure.localizedDescription
            }
        }
        .alert("Couldn’t open folder", isPresented: Binding(get: { error != nil }, set: { _ in error = nil })) {
            Button("OK", role: .cancel) {}
        } message: { Text(error ?? "") }
        .confirmationDialog("Disconnect this device?", isPresented: $disconnecting, titleVisibility: .visible) {
            Button("Disconnect", role: .destructive) { drive.disconnect() }
        } message: {
            Text("Local notebooks and Drive files will stay in place. Changes you make offline will merge if you reconnect.")
        }
    }
}
