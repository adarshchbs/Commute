import AppKit
import SwiftUI

@MainActor
final class UpdateModel: ObservableObject {
    static let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
    @Published var info = ""
    @Published var busy = false
    @Published var available: Release?
    @Published var automatic = UserDefaults.standard.object(forKey: "autoCheck") as? Bool ?? true {
        didSet { UserDefaults.standard.set(automatic, forKey: "autoCheck") }
    }

    func check(manual: Bool) async {
        let last = UserDefaults.standard.double(forKey: "lastCheck")
        guard !busy, manual || (automatic && Date().timeIntervalSince1970 - last >= 86400) else { return }
        busy = true
        defer { busy = false }
        do {
            available = try await Release.check(current: Self.current)
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "lastCheck")
            info = available == nil && manual ? "Up to date" : ""
        } catch let error as URLError {
            info = manual ? "Update check failed. \(error.localizedDescription)" : ""
        } catch { info = "Couldn’t read the release list. \(error.localizedDescription)" }
    }

    func install() async {
        guard let available, !busy else { return }
        busy = true
        defer { busy = false }
        info = "Verifying the download…"
        do {
            guard let key = Bundle.main.url(forResource: "update", withExtension: "pub") else {
                throw CocoaError(.fileNoSuchFile)
            }
            let file = try await available.download(key: Data(contentsOf: key))
            guard NSWorkspace.shared.open(file) else { throw CocoaError(.fileReadUnknown) }
            info = "Finish the update in Installer."
        } catch { info = "Update stopped. \(error.localizedDescription)" }
    }
}

struct UpdateMenu: View {
    @ObservedObject var updates: UpdateModel
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Toggle("Check daily", isOn: $updates.automatic)
                    .help("Check GitHub for new versions once a day. Installation requires your approval.")
                Spacer()
                if let release = updates.available {
                    Button("Install \(release.version)…") { Task { await updates.install() } }
                        .disabled(updates.busy).buttonStyle(.borderedProminent)
                } else {
                    Button(updates.busy ? "Checking…" : "Check for Updates") {
                        Task { await updates.check(manual: true) }
                    }.disabled(updates.busy)
                }
            }.controlSize(.small)
            if !updates.info.isEmpty {
                Text(updates.info).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
