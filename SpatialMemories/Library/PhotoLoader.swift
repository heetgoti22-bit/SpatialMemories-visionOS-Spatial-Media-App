import AVFoundation
import ImageIO
import os
import Photos
import UIKit

/// Loads pictures and videos from the photo library.
///
/// Everything takes a photo ID, because `PHAsset` cannot be passed between tasks safely.
enum PhotoLoader {
    static let manager = PHCachingImageManager()

    /// The size to ask for when a small picture is enough. PhotoKit answers smaller requests
    /// from stored thumbnails, and for some HEIC photos those are sideways or upside down.
    static let thumbnailSide: CGFloat = 512

    static func asset(_ id: String) -> PHAsset? {
        PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject
    }

    static func assets(_ ids: [String]) -> [PHAsset] {
        let result = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        return result.objects(at: IndexSet(integersIn: 0..<result.count))
    }

    /// The options used for thumbnails, shared so that preheated images are found again.
    static func thumbnailOptions() -> PHImageRequestOptions {
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat // The handler is called once.
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true // Photos that are only in iCloud.
        return options
    }

    /// A picture about `side` pixels in size, right way up. Cancelling the task cancels the request.
    static func image(id: String, side: CGFloat, mode: PHImageContentMode = .aspectFill) async -> CGImage? {
        guard !Task.isCancelled, let asset = asset(id) else { return nil }
        let request = PendingRequest<UIImage>()
        let image = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                request.start(continuation)
                let requestID = manager.requestImage(
                    for: asset, targetSize: CGSize(width: side, height: side),
                    contentMode: mode, options: thumbnailOptions()
                ) { @Sendable image, _ in request.finish(image) }
                request.setCancel { manager.cancelImageRequest(requestID) }
            }
        } onCancel: {
            request.cancel()
        }
        return image?.uprightCGImage
    }

    /// The original file. Without `allowsDownload`, photos that are only in iCloud return `nil`.
    static func imageData(id: String, allowsDownload: Bool = true) async -> Data? {
        guard let asset = asset(id) else { return nil }
        let options = thumbnailOptions()
        options.isNetworkAccessAllowed = allowsDownload
        let request = PendingRequest<Data>()
        return await withCheckedContinuation { continuation in
            request.start(continuation)
            manager.requestImageDataAndOrientation(for: asset, options: options) { @Sendable data, _, _, _ in
                request.finish(data)
            }
        }
    }

    /// `progress` runs from 0 to 1 while a video downloads from iCloud.
    static func video(id: String, progress: (@Sendable (Double) -> Void)? = nil) async -> AVAsset? {
        guard let asset = asset(id) else { return nil }
        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = true
        options.deliveryMode = .highQualityFormat
        options.progressHandler = { @Sendable fraction, _, _, _ in progress?(fraction) }
        let request = PendingRequest<AVAsset>()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                request.start(continuation)
                let requestID = manager.requestAVAsset(forVideo: asset, options: options) { @Sendable video, _, _ in
                    request.finish(video)
                }
                request.setCancel { manager.cancelImageRequest(requestID) }
            }
        } onCancel: {
            request.cancel()
        }
    }

    /// Decodes straight to a small size, so the full picture is never held in memory.
    static func downsampledImage(data: Data, maxPixel: Int) -> CGImage? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions) else { return nil }
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ] as CFDictionary
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options)
    }
}

/// Resumes its continuation exactly once, whether PhotoKit answers, answers twice or is cancelled.
private final class PendingRequest<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value?, Never>?
    private var cancelRequest: (@Sendable () -> Void)?
    private var isCancelled = false

    func start(_ continuation: CheckedContinuation<Value?, Never>) {
        lock.withLock { self.continuation = continuation }
    }

    func setCancel(_ action: @escaping @Sendable () -> Void) {
        let runNow = lock.withLock {
            cancelRequest = action
            return isCancelled
        }
        // Cancelled before the request ID was known.
        if runNow { cancel() }
    }

    func finish(_ value: Value?) {
        let waiting = lock.withLock {
            defer { continuation = nil }
            return continuation
        }
        waiting?.resume(returning: value)
    }

    func cancel() {
        let action = lock.withLock {
            isCancelled = true
            return cancelRequest
        }
        guard let action else { return }
        action()
        finish(nil)
    }
}

extension UIImage {
    /// The pixels with the orientation already applied.
    var uprightCGImage: CGImage? {
        if imageOrientation == .up, let cgImage { return cgImage }
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            draw(in: CGRect(origin: .zero, size: size))
        }.cgImage
    }
}

extension CGImage {
    /// The middle of the picture, cut to `aspect` (width ÷ height), so a card never stretches it.
    func croppedToFill(aspect: CGFloat) -> CGImage {
        let size = CGSize(width: width, height: height)
        let target = size.width / size.height > aspect
            ? CGSize(width: size.height * aspect, height: size.height)
            : CGSize(width: size.width, height: size.width / aspect)
        let rect = CGRect(x: (size.width - target.width) / 2, y: (size.height - target.height) / 2,
                          width: target.width, height: target.height).integral
        // Drawn, because `cropping(to:)` can cut the wrong part out of a freshly decoded HEIC photo.
        let space = colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let context = CGContext(data: nil, width: Int(rect.width), height: Int(rect.height), bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return self }
        // Core Graphics counts rows from the bottom.
        context.draw(self, in: CGRect(x: -rect.minX, y: rect.maxY - size.height, width: size.width, height: size.height))
        return context.makeImage() ?? self
    }
}
