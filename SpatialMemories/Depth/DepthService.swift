import CoreML
import MemoryCore
import Vision

/// Estimates depth with Depth Anything V2 Small and keeps every result on disk.
actor DepthService {
    enum DepthError: LocalizedError {
        case modelMissing, unexpectedOutput

        var errorDescription: String? {
            switch self {
            case .modelMissing: "The depth model is not in the app. Run Tools/convert_depth.py, then build again."
            case .unexpectedOutput: "The depth model returned something unexpected."
            }
        }
    }

    /// Loading by name instead of through the generated class lets the app build without the model.
    private static let modelURL = Bundle.main.url(forResource: "DepthAnythingV2Small", withExtension: "mlmodelc")

    static var isModelInstalled: Bool { modelURL != nil }

    /// Created once: loading the model is slow, predictions after that are fast.
    private var request: VNCoreMLRequest?

    /// Returns the cached depth when there is one. `version` changes when the photo is edited.
    func depth(for image: CGImage, id: String, version: Date?) throws -> DepthMap {
        let name = id.replacingOccurrences(of: "/", with: "_") + "-\(Int(version?.timeIntervalSince1970 ?? 0)).depth"
        let file = AppFiles.depth.appending(path: name)
        if let data = try? Data(contentsOf: file), let cached = DepthMap(decoding: data) { return cached }
        let map = try Self.depthMap(from: predict(image).output)
        // A failed write only means the depth is computed again next time.
        try? FileManager.default.createDirectory(at: AppFiles.depth, withIntermediateDirectories: true)
        try? map.encoded().write(to: file, options: .atomic)
        return map
    }

    /// Milliseconds per photo, timing only the prediction, after `warmUps` runs that are not counted.
    func benchmark(photoIDs: [String], warmUps: Int = 5) async throws -> [Double] {
        var times: [Double] = []
        for (i, id) in photoIDs.enumerated() {
            try Task.checkCancellation()
            guard let image = await PhotoLoader.image(id: id, side: 1024, mode: .aspectFit) else { continue }
            let time = try predict(image).milliseconds
            if i >= warmUps { times.append(time) }
        }
        return times
    }

    private func predict(_ image: CGImage) throws -> (output: MLMultiArray, milliseconds: Double) {
        let request = try loadRequest()
        let handler = VNImageRequestHandler(cgImage: image)
        let start = ContinuousClock.now
        try handler.perform([request])
        let elapsed = ContinuousClock.now - start
        guard let output = (request.results?.first as? VNCoreMLFeatureValueObservation)?.featureValue.multiArrayValue else {
            throw DepthError.unexpectedOutput
        }
        return (output, elapsed.milliseconds)
    }

    private func loadRequest() throws -> VNCoreMLRequest {
        if let request { return request }
        guard let url = Self.modelURL else { throw DepthError.modelMissing }
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .cpuAndNeuralEngine
        let model = try VNCoreMLModel(for: MLModel(contentsOf: url, configuration: configuration))
        let new = VNCoreMLRequest(model: model)
        // Stretch rather than crop, so the depth covers the whole photo.
        new.imageCropAndScaleOption = .scaleFill
        request = new
        return new
    }

    private static func depthMap(from output: MLMultiArray) throws -> DepthMap {
        // The shape is [1, height, width], possibly with more leading ones.
        let shape = output.shape.map(\.intValue)
        guard shape.count >= 2 else { throw DepthError.unexpectedOutput }
        let values = MLShapedArray<Float>(converting: output).scalars
        guard let map = DepthMap(raw: values, width: shape[shape.count - 1], height: shape[shape.count - 2]) else {
            throw DepthError.unexpectedOutput
        }
        return map
    }
}

extension Duration {
    var milliseconds: Double {
        Double(components.seconds) * 1000 + Double(components.attoseconds) / 1e15
    }
}
