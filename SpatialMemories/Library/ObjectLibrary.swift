import Foundation
import Observation

/// 3D scans (USDZ files) and the memories they belong to.
@MainActor
@Observable
final class ObjectLibrary {
    /// File name to the ID of a photo in the event the object belongs to.
    private(set) var owners: [String: String]

    private static let index = AppFiles.objects.appending(path: "index.json")

    init() {
        owners = (try? Data(contentsOf: Self.index))
            .flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
    }

    func objects(for photoIDs: Set<String>) -> [URL] {
        owners.filter { photoIDs.contains($0.value) }.keys.sorted()
            .map { AppFiles.objects.appending(path: $0) }
    }

    /// Copies a file chosen by the user into the app and ties it to an event.
    func add(_ source: URL, photoID: String) throws {
        let isScoped = source.startAccessingSecurityScopedResource()
        defer { if isScoped { source.stopAccessingSecurityScopedResource() } }
        try FileManager.default.createDirectory(at: AppFiles.objects, withIntermediateDirectories: true)
        let name = "\(UUID().uuidString)-\(source.lastPathComponent)"
        try FileManager.default.copyItem(at: source, to: AppFiles.objects.appending(path: name))
        var updated = owners
        updated[name] = photoID
        try JSONEncoder().encode(updated).write(to: Self.index, options: .atomic)
        owners = updated
    }
}
