import SwiftUI

/// Which app shortcuts the remote shows, in what order, plus any apps the user added themselves.
@MainActor
@Observable
final class AppLibrary {
    private let defaults = UserDefaults.standard
    private let visibleKey = "visibleAppIDs"
    private let customKey = "customApps"

    private(set) var customApps: [StreamingApp] = []
    private(set) var visibleIDs: [String] = []

    init() {
        if let data = defaults.data(forKey: customKey),
           let apps = try? JSONDecoder().decode([StreamingApp].self, from: data) {
            customApps = apps
        }
        let known = Set((StreamingApp.defaults + customApps).map(\.id))
        let saved = defaults.stringArray(forKey: visibleKey) ?? StreamingApp.defaults.map(\.id)
        visibleIDs = saved.filter { known.contains($0) }
    }

    var allApps: [StreamingApp] { StreamingApp.defaults + customApps }

    /// Apps shown on the remote, in the user's order.
    var visibleApps: [StreamingApp] {
        visibleIDs.compactMap { id in allApps.first { $0.id == id } }
    }

    /// Apps that exist but are currently hidden.
    var hiddenApps: [StreamingApp] {
        allApps.filter { !visibleIDs.contains($0.id) }
    }

    func isCustom(_ app: StreamingApp) -> Bool {
        customApps.contains { $0.id == app.id }
    }

    func show(_ app: StreamingApp) {
        guard !visibleIDs.contains(app.id) else { return }
        visibleIDs.append(app.id)
        save()
    }

    func hide(_ app: StreamingApp) {
        visibleIDs.removeAll { $0 == app.id }
        save()
    }

    func move(from source: IndexSet, to destination: Int) {
        visibleIDs.move(fromOffsets: source, toOffset: destination)
        save()
    }

    /// Adds an app that opens `link` on the TV, and shows it right away.
    func addCustom(name: String, link: String) {
        let app = StreamingApp(id: "custom-\(UUID().uuidString)", name: name, deepLink: link, symbol: "app.fill")
        customApps.append(app)
        visibleIDs.append(app.id)
        save()
    }

    func deleteCustom(_ app: StreamingApp) {
        customApps.removeAll { $0.id == app.id }
        visibleIDs.removeAll { $0 == app.id }
        save()
    }

    /// A link the TV can open: it needs a scheme such as https://.
    static func isValidLink(_ link: String) -> Bool {
        guard let url = URL(string: link.trimmingCharacters(in: .whitespaces)), let scheme = url.scheme else { return false }
        return !scheme.isEmpty && url.absoluteString.contains("://")
    }

    private func save() {
        defaults.set(visibleIDs, forKey: visibleKey)
        defaults.set(try? JSONEncoder().encode(customApps), forKey: customKey)
    }
}

/// Settings screen for choosing which apps appear on the remote.
struct AppsSettingsView: View {
    let library: AppLibrary
    @State private var addingCustom = false

    var body: some View {
        List {
            Section {
                if library.visibleApps.isEmpty {
                    Text("No apps are shown on the remote.").foregroundStyle(.secondary)
                }
                ForEach(library.visibleApps) { app in
                    Label(app.name, systemImage: app.symbol)
                }
                .onMove { library.move(from: $0, to: $1) }
                .onDelete { offsets in
                    let hidden = offsets.map { library.visibleApps[$0] }
                    hidden.forEach { library.hide($0) }
                }
            } header: {
                Text("On the remote")
            } footer: {
                Text("Tap Edit to reorder. Swipe an app to hide it.")
            }

            if !library.hiddenApps.isEmpty {
                Section("More apps") {
                    ForEach(library.hiddenApps) { app in
                        Button { library.show(app) } label: {
                            HStack {
                                Label(app.name, systemImage: app.symbol)
                                Spacer()
                                Image(systemName: "plus.circle.fill").foregroundStyle(.green)
                            }
                            .foregroundStyle(.primary)
                        }
                        .swipeActions {
                            if library.isCustom(app) {
                                Button("Delete", role: .destructive) { library.deleteCustom(app) }
                            }
                        }
                    }
                }
            }

            Section {
                Button("Add custom app…", systemImage: "plus") { addingCustom = true }
            } footer: {
                Text("A custom app opens a web link on your TV, like https://www.plex.tv. The TV opens it in whichever app handles that link.")
            }
        }
        .navigationTitle("Apps")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { EditButton() }
        .sheet(isPresented: $addingCustom) { CustomAppEditor(library: library) }
    }
}

private struct CustomAppEditor: View {
    let library: AppLibrary
    @State private var name = ""
    @State private var link = "https://"
    @Environment(\.dismiss) private var dismiss

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && AppLibrary.isValidLink(link)
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $name)
                TextField("Link", text: $link)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            .navigationTitle("Custom App")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        library.addCustom(
                            name: name.trimmingCharacters(in: .whitespaces),
                            link: link.trimmingCharacters(in: .whitespaces)
                        )
                        dismiss()
                    }
                    .disabled(!canSave)
                }
            }
        }
        .presentationDetents([.medium])
    }
}
