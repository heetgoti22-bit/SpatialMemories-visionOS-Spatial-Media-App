import Foundation

/// Where the app keeps its files.
enum AppFiles {
    /// Private data that can be rebuilt or that only the app needs.
    static let support = directory(.applicationSupportDirectory)
    static let embeddings = support.appending(path: "embeddings.bin")
    static let cameraTags = support.appending(path: "cameraTags.json")
    static let places = support.appending(path: "places.json")
    static let pins = support.appending(path: "pins.json")
    static let objects = support.appending(path: "Objects", directoryHint: .isDirectory)
    static let depth = directory(.cachesDirectory).appending(path: "Depth", directoryHint: .isDirectory)

    /// Logs the user exports from the Files app.
    static let documents = directory(.documentDirectory)

    private static func directory(_ place: FileManager.SearchPathDirectory) -> URL {
        let url = FileManager.default.urls(for: place, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Adds one row to a CSV file in Documents, writing `header` first when the file is new.
    static func appendRow(_ row: String, header: String, to name: String) throws {
        let url = documents.appending(path: name)
        if !FileManager.default.fileExists(atPath: url.path) {
            try Data((header + "\n").utf8).write(to: url)
        }
        let file = try FileHandle(forWritingTo: url)
        defer { try? file.close() }
        try file.seekToEnd()
        try file.write(contentsOf: Data((row + "\n").utf8))
    }
}
