import SwiftUI
import Combine
import RemoteCloud

struct LocationDetails: Identifiable {
    let name: String
    let provider: CloudStorages
    let backing: (storage: String, path: String?)?
    var id: String { name }

    var providerName: String {
        switch provider {
        case .GoogleDrive: return "Google Drive"
        case .DropBox: return "Dropbox"
        case .CryptCarotDAV: return "CarotDAV"
        case .CryptRclone: return "rclone"
        case .sftp: return "SFTP"
        case .Samba: return "SMB"
        default: return CloudFactory.getServiceName(service: provider)
        }
    }
}

@MainActor final class LocationListModel: ObservableObject {
    @Published private(set) var preferences = LocationPreferences(order: [], visible: [])
    @Published private(set) var details: [String: LocationDetails] = [:]
    @Published private(set) var isLoading = true
    @Published private(set) var isSaving = false
    @Published var showingSaveError = false
    @Published var selectedLocation: String?
    @Published var showingActions = false

    private var subscription: AnyCancellable?
    private var mutation: Task<Void, Never>?
    private var pendingMutations = 0
    private var refreshVersion = 0

    init() {
        subscription = CloudFactory.shared.subject
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                Task { await self?.refresh() }
            }
    }

    func refresh() async {
        refreshVersion += 1
        let version = refreshVersion
        do {
            let saved = try await CloudFactory.shared.getLocationPreferences()
            let storages = await CloudFactory.shared.storageList.get()
            var rows: [String: LocationDetails] = [:]
            for name in saved.order {
                guard let service = storages[name] else { continue }
                let backing = await (service as? ChildStorage)?.backingLocation()
                rows[name] = LocationDetails(name: name, provider: service.getStorageType(), backing: backing)
            }
            guard version == refreshVersion else { return }
            preferences = saved
            details = rows
            isLoading = false
        } catch {
            guard version == refreshVersion else { return }
            isLoading = false
            showingSaveError = true
        }
    }

    private func perform(_ operation: @escaping () async throws -> Void) {
        let previous = mutation
        pendingMutations += 1
        isSaving = true
        mutation = Task {
            await previous?.value
            do {
                try await operation()
            } catch {
                showingSaveError = true
            }
            // No optimistic state: failed writes leave the last durable state displayed.
            await refresh()
            pendingMutations -= 1
            isSaving = pendingMutations > 0
        }
    }

    func setVisible(_ name: String, _ visible: Bool) {
        guard name != "Local" else { return }
        perform { try await CloudFactory.shared.setLocationVisible(name, visible: visible) }
    }

    func move(from offsets: IndexSet, to destination: Int) {
        var order = preferences.order
        order.move(fromOffsets: offsets, toOffset: destination)
        perform { try await CloudFactory.shared.setLocationOrder(order) }
    }

    func showActions(for name: String) {
        guard name != "Local" else { return }
        selectedLocation = name
        showingActions = true
    }

    func logoutSelected() {
        guard let name = selectedLocation, name != "Local" else { return }
        perform { await CloudFactory.shared.delStorage(tagname: name) }
    }

    func hideSelected() {
        guard let name = selectedLocation else { return }
        setVisible(name, false)
    }
}

struct LocationRowLabel: View {
    let location: LocationDetails

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if let image = CloudFactory.shared.getIcon(service: location.provider) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 32, height: 32)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: location.name)
                    .font(.headline)
                Text(verbatim: location.providerName)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if let backing = location.backing {
                    Text("Backing location: \(backing.storage)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    if let path = backing.path, !path.isEmpty {
                        Text(verbatim: path)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
    }
}

struct LocationAlerts: ViewModifier {
    @ObservedObject var locations: LocationListModel

    func body(content: Content) -> some View {
        content
            .alert("Delete", isPresented: $locations.showingActions) {
                Button("Logout", role: .destructive) { locations.logoutSelected() }
                Button("Hide") { locations.hideSelected() }
                Button("Cancel", role: .cancel) { locations.selectedLocation = nil }
            } message: {
                Text("Select the storage just to hide or logout.")
            }
            .alert("Unable to save locations", isPresented: $locations.showingSaveError) {
                Button("Retry") { Task { await locations.refresh() } }
                Button("Cancel", role: .cancel) { }
            } message: {
                Text("Location preferences could not be loaded or saved. Your last saved visibility and order have been kept. Try again when the device is unlocked.")
            }
    }
}
