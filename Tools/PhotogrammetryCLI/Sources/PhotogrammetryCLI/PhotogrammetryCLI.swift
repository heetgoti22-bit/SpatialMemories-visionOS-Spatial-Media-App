import Foundation
import RealityKit

/// Turns a folder of photos of one object into a USDZ model.
///
///     swift run -c release PhotogrammetryCLI ./mug_photos ./mug.usdz [preview|reduced|medium|full|raw]
@main
struct PhotogrammetryCLI {
    static func main() async {
        do {
            try await run(Array(CommandLine.arguments.dropFirst()))
        } catch {
            FileHandle.standardError.write(Data("Error: \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }

    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    /// RealityKit does not mark the stream as Sendable, but only the listener ever reads it.
    private struct SessionOutputs: @unchecked Sendable {
        let stream: PhotogrammetrySession.Outputs
    }

    private static func run(_ arguments: [String]) async throws {
        // Reduced suits a headset: fewer polygons and smaller textures.
        let details: [String: PhotogrammetrySession.Request.Detail] = [
            "preview": .preview, "reduced": .reduced, "medium": .medium, "full": .full, "raw": .raw,
        ]
        guard (2...3).contains(arguments.count),
              let detail = details[arguments.count == 3 ? arguments[2] : "reduced"] else {
            throw Failure("Usage: PhotogrammetryCLI <photo folder> <output.usdz> [preview|reduced|medium|full|raw]")
        }
        guard PhotogrammetrySession.isSupported else { throw Failure("This Mac does not support Object Capture.") }
        let input = URL(fileURLWithPath: arguments[0], isDirectory: true)
        let output = URL(fileURLWithPath: arguments[1])
        let photoCount = try FileManager.default.contentsOfDirectory(at: input, includingPropertiesForKeys: nil)
            .filter { ["heic", "jpg", "jpeg", "png"].contains($0.pathExtension.lowercased()) }.count

        var configuration = PhotogrammetrySession.Configuration()
        configuration.sampleOrdering = .sequential
        configuration.featureSensitivity = .normal
        let session = try PhotogrammetrySession(input: input, configuration: configuration)
        let start = ContinuousClock.now

        // The listener starts before `process`, so no event is missed.
        let outputs = SessionOutputs(stream: session.outputs)
        let listener = Task {
            var lastPercent = -1
            for try await event in outputs.stream {
                switch event {
                case .requestProgress(_, let fraction):
                    let percent = Int(fraction * 100)
                    if percent != lastPercent { print("Progress: \(percent)%") }
                    lastPercent = percent
                case .invalidSample(let id, let reason):
                    print("Skipped photo \(id): \(reason)")
                case .requestError(_, let error):
                    throw error
                case .processingCancelled:
                    throw CancellationError()
                case .processingComplete:
                    return
                default:
                    break
                }
            }
        }
        try session.process(requests: [.modelFile(url: output, detail: detail)])
        try await listener.value

        let seconds = (ContinuousClock.now - start).components.seconds
        let bytes = try output.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        print("Saved \(output.path)")
        print("For docs/measurements.md: \(photoCount) photos, \(seconds) s, "
              + "\(bytes.formatted(.byteCount(style: .file))), detail \(arguments.count == 3 ? arguments[2] : "reduced")")
    }
}
