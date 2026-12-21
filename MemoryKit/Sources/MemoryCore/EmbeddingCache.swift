import Foundation

/// Feature vectors for photos that were already indexed, with the date each photo was last edited.
public struct EmbeddingCache: Sendable, Equatable {
    public struct Entry: Sendable, Equatable {
        public let modified: Date
        /// `nil` records that the photo could not be embedded, so it is not retried on every launch.
        public let vector: [Float]?

        public init(modified: Date, vector: [Float]?) {
            self.modified = modified
            self.vector = vector
        }
    }

    public enum CacheError: Error { case unreadable }

    public private(set) var entries: [String: Entry] = [:]

    public init() {}

    public var vectors: [String: [Float]] { entries.compactMapValues(\.vector) }

    public mutating func store(_ vector: [Float]?, modified: Date, for id: String) {
        entries[id] = Entry(modified: modified, vector: vector)
    }

    /// IDs that are new, or were edited since they were cached. Keeps the order of `library`.
    public func staleIDs(in library: [(id: String, modified: Date)]) -> [String] {
        library.filter { entries[$0.id]?.modified != $0.modified }.map(\.id)
    }

    /// Forgets photos that are no longer in the library.
    public mutating func prune(keeping ids: Set<String>) {
        entries = entries.filter { ids.contains($0.key) }
    }

    // File layout, little endian: magic, entry count, then for each entry
    // ID length, ID bytes, date bits, vector length (or UInt32.max for none), vector.
    private static let magic: UInt32 = 0x3143_4D53 // "SMC1"

    public func encoded() -> Data {
        var data = Data()
        func put<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        put(Self.magic)
        put(UInt32(entries.count))
        for (id, entry) in entries {
            put(UInt32(id.utf8.count))
            data.append(contentsOf: id.utf8)
            put(entry.modified.timeIntervalSinceReferenceDate.bitPattern)
            guard let vector = entry.vector else { put(UInt32.max); continue }
            put(UInt32(vector.count))
            // Every Apple platform is little endian, so the floats can be copied as they are.
            vector.withUnsafeBytes { data.append(contentsOf: $0) }
        }
        return data
    }

    public init(decoding data: Data) throws {
        var offset = data.startIndex
        func take(_ count: Int) throws -> Data {
            guard count >= 0, data.endIndex - offset >= count else { throw CacheError.unreadable }
            defer { offset += count }
            return data[offset..<offset + count]
        }
        func int<T: FixedWidthInteger>(_: T.Type) throws -> T {
            let bytes = try take(MemoryLayout<T>.size)
            return bytes.withUnsafeBytes { T(littleEndian: $0.loadUnaligned(as: T.self)) }
        }
        guard try int(UInt32.self) == Self.magic else { throw CacheError.unreadable }
        for _ in 0..<(try int(UInt32.self)) {
            let id = String(decoding: try take(Int(try int(UInt32.self))), as: UTF8.self)
            let modified = Date(timeIntervalSinceReferenceDate: Double(bitPattern: try int(UInt64.self)))
            let count = try int(UInt32.self)
            guard count != .max else {
                entries[id] = Entry(modified: modified, vector: nil)
                continue
            }
            let bytes = try take(Int(count) * MemoryLayout<Float>.size)
            let vector = [Float](unsafeUninitializedCapacity: Int(count)) { buffer, used in
                bytes.copyBytes(to: UnsafeMutableRawBufferPointer(buffer))
                used = Int(count)
            }
            entries[id] = Entry(modified: modified, vector: vector)
        }
    }

    /// Loads the cache. A missing or damaged file gives an empty cache, which only costs a re-index.
    public static func load(from url: URL) -> EmbeddingCache {
        guard let data = try? Data(contentsOf: url), let cache = try? EmbeddingCache(decoding: data) else { return .init() }
        return cache
    }

    public func save(to url: URL) throws {
        try encoded().write(to: url, options: .atomic)
    }
}
