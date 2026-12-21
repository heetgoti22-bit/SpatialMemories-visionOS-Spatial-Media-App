#if canImport(AVFoundation)
import AVFoundation
import XCTest
@testable import PlaybackKit

/// Runs the player helpers on a real two-second video that is made on the spot.
@MainActor
final class AVPlayerTests: XCTestCase {
    private var folder = URL.temporaryDirectory

    override func setUp() async throws {
        folder = .temporaryDirectory.appending(path: "PlaybackKitTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try FileManager.default.removeItem(at: folder)
    }

    func testPreloadedPlayerIsReadyAndPaused() async throws {
        let player = try await makePlayer()
        XCTAssertEqual(player.currentItem?.status, .readyToPlay)
        XCTAssertEqual(player.rate, 0)
        XCTAssertEqual(player.currentTime().seconds, 0)
    }

    func testFileThatIsNotAVideoGivesNoPlayer() async throws {
        let url = folder.appending(path: "notes.mov")
        try Data("This is not a video.".utf8).write(to: url)
        let player = await AVPlayer.preloaded(asset: AVURLAsset(url: url))
        XCTAssertNil(player)
    }

    func testWaitUntilPlaying() async throws {
        let player = try await makePlayer()
        player.play()
        let isPlaying = await player.waitUntilPlaying(timeout: 10)
        XCTAssertTrue(isPlaying)
        XCTAssertEqual(player.timeControlStatus, .playing)
        player.pause()
    }

    func testWaitUntilPlayingGivesUpOnAPausedPlayer() async throws {
        let player = try await makePlayer()
        let isPlaying = await player.waitUntilPlaying(timeout: 0.05)
        XCTAssertFalse(isPlaying)
    }

    func testExactSeekLandsOnTheRequestedTime() async throws {
        let player = try await makePlayer()
        await player.seek(toSeconds: 1.25, tolerance: 0)
        XCTAssertEqual(player.currentTime().seconds, 1.25, accuracy: 0.001)
    }

    func testVolumeRampReachesItsTarget() async throws {
        let player = AVPlayer()
        player.volume = 0
        await player.rampVolume(to: 0.8, duration: 0.03)
        XCTAssertEqual(player.volume, 0.8, accuracy: 0.001)
    }

    private func makePlayer() async throws -> AVPlayer {
        let url = folder.appending(path: "clip.mov")
        try await writeVideo(to: url)
        let player = await AVPlayer.preloaded(asset: AVURLAsset(url: url))
        return try XCTUnwrap(player)
    }

    /// Twenty small frames, a tenth of a second apart, each a different grey.
    private func writeVideo(to url: URL) async throws {
        let side = 64
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: side, AVVideoHeightKey: side,
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<20 {
            var created: CVPixelBuffer?
            CVPixelBufferCreate(nil, side, side, kCVPixelFormatType_32BGRA, nil, &created)
            let buffer = try XCTUnwrap(created)
            CVPixelBufferLockBaseAddress(buffer, [])
            memset(CVPixelBufferGetBaseAddress(buffer), Int32(frame * 12), CVPixelBufferGetDataSize(buffer))
            CVPixelBufferUnlockBaseAddress(buffer, [])
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
            XCTAssertTrue(adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 10)))
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: 2, timescale: 1))
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
    }
}
#endif
