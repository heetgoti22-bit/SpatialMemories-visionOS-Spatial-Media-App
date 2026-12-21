import Foundation

/// Remembers which memory belongs to which ARKit world anchor.
///
/// A pin points at a photo ID rather than an event, so it survives re-clustering.
public struct PinStore: Codable, Sendable, Equatable {
    public private(set) var photoIDs: [UUID: String] = [:]

    public init() {}

    public subscript(anchorID: UUID) -> String? { photoIDs[anchorID] }

    public mutating func pin(photoID: String, to anchorID: UUID) {
        photoIDs[anchorID] = photoID
    }

    @discardableResult
    public mutating func unpin(anchorID: UUID) -> String? {
        photoIDs.removeValue(forKey: anchorID)
    }

    public static func load(from url: URL) -> PinStore {
        guard let data = try? Data(contentsOf: url) else { return .init() }
        return (try? JSONDecoder().decode(PinStore.self, from: data)) ?? .init()
    }

    public func save(to url: URL) throws {
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }
}
