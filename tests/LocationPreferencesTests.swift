import Foundation

private enum TestFailure: Error { case read, write }

private func check(_ condition: Bool) { precondition(condition) }

private actor Disk {
    var data: Data?
    var legacy: [String]?
    var names: [String]
    var failRead = false
    var failWrite = false
    var writes = 0

    init(names: [String], legacy: [String]? = nil, saved: LocationPreferences? = nil) throws {
        self.names = names
        self.legacy = legacy
        data = try saved.map { try JSONEncoder().encode($0) }
    }

    func read() throws -> LocationPreferences? {
        if failRead { throw TestFailure.read }
        return try data.map { try JSONDecoder().decode(LocationPreferences.self, from: $0) }
    }

    func save(_ value: LocationPreferences) async throws {
        // Force suspension so the test catches reentrant read-modify-write races.
        try await Task.sleep(for: .milliseconds(5))
        if failWrite { throw TestFailure.write }
        data = try JSONEncoder().encode(value)
        writes += 1
    }

    func setNames(_ value: [String]) { names = value }
    func setFailRead(_ value: Bool) { failRead = value }
    func setFailWrite(_ value: Bool) { failWrite = value }
}

private func store(_ disk: Disk) -> LocationPreferencesStore {
    LocationPreferencesStore(read: { try await disk.read() },
                             legacyVisible: { await disk.legacy },
                             names: { await disk.names },
                             write: { try await disk.save($0) })
}

@main struct LocationPreferencesTests {
    static func main() async throws {
        let names = ["Local", "Parent", "Encrypted", "Other"]
        let freshDisk = try Disk(names: names)
        let fresh = try await store(freshDisk).snapshot()
        assert(fresh.order == names.sorted() && fresh.visible == names.sorted())

        let disk = try Disk(names: names, legacy: ["Other", "Parent", "Other", "Gone"])
        let preferences = store(disk)
        let migrated = try await preferences.snapshot()
        assert(migrated.order == ["Other", "Parent", "Encrypted", "Local"])
        assert(migrated.visible == ["Other", "Parent", "Local"])
        check(try await store(disk).snapshot() == migrated)

        let emptyDisk = try Disk(names: names, legacy: [])
        check(try await store(emptyDisk).snapshot().visible == ["Local"])
        let noLocalDisk = try Disk(names: ["Parent"], legacy: [])
        check(try await store(noLocalDisk).snapshot().visible.isEmpty)

        let order = ["Encrypted", "Local", "Parent", "Other"]
        _ = try await preferences.update { $0.reorder(order) }
        _ = try await preferences.update { $0.setVisible("Encrypted", true) }
        let hidden = try await preferences.update { $0.setVisible("Parent", false) }
        assert(hidden.order == order && hidden.visible.contains("Encrypted"))
        assert(!hidden.visible.contains("Parent"))
        let restored = try await preferences.update { $0.setVisible("Parent", true) }
        assert(restored.order == order && restored.visible == order)

        _ = try await preferences.update { value in
            for name in names { value.setVisible(name, false) }
        }
        check(try await store(disk).snapshot().visible == ["Local"])
        await disk.setNames(names + ["New"])
        let added = try await preferences.snapshot()
        assert(added.order == order + ["New"] && added.visible == ["Local", "New"])
        await disk.setNames(["Local", "Encrypted", "Other", "New"])
        let deleted = try await store(disk).snapshot()
        assert(!deleted.order.contains("Parent") && deleted.visible == ["Local", "New"])

        // Concurrent updates must preserve each other's membership changes.
        let concurrentDisk = try Disk(names: names)
        let concurrent = store(concurrentDisk)
        _ = try await concurrent.snapshot()
        try await withThrowingTaskGroup(of: Void.self) { group in
            for name in names.filter({ $0 != "Local" }) {
                group.addTask { _ = try await concurrent.update { $0.setVisible(name, false) } }
            }
            try await group.waitForAll()
        }
        check(try await store(concurrentDisk).snapshot().visible == ["Local"])
        _ = try await concurrent.update { $0.setVisible("Parent", true) }
        check(try await store(concurrentDisk).snapshot().visible == ["Local", "Parent"])

        let beforeFailure = try await preferences.snapshot()
        await disk.setFailWrite(true)
        do {
            _ = try await preferences.update { $0.setVisible("Other", true) }
            assertionFailure("Write failure was swallowed")
        } catch TestFailure.write { }
        await disk.setFailWrite(false)
        check(try await store(disk).snapshot() == beforeFailure)
        let writes = await disk.writes
        await disk.setFailRead(true)
        do {
            _ = try await preferences.snapshot()
            assertionFailure("Read failure was treated as missing preferences")
        } catch TestFailure.read { }
        check(await disk.writes == writes)
        await disk.setFailRead(false)
        check(try await preferences.snapshot() == beforeFailure)

        let malformed = LocationPreferences(order: ["Parent", "Parent", "Gone"], visible: ["Parent", "Gone"])
            .normalized(names: ["Local", "Parent", "Other"])
        assert(malformed.order == ["Parent", "Local", "Other"])
        assert(malformed.visible == malformed.order)
        print("PASS: default/migration, empty visibility, Local policy, reorder/restore, relaunch, add/delete, concurrent mutations, read/write failures, normalization")
    }
}
