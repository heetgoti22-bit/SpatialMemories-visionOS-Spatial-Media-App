import LayoutKit
import MemoryCore
import Observation
import Photos
import VantageKit

@MainActor
@Observable
final class AppModel {
    enum LibraryState: Equatable {
        case starting, denied, loading, ready
    }

    private(set) var libraryState = LibraryState.starting
    /// The user shared only some photos.
    private(set) var isLimited = false
    private(set) var events: [MemoryEvent] = []
    /// Places the user can stand in again, for the events that have any.
    private(set) var spots: [MemoryEvent.ID: [Spot]] = [:]
    /// 0 to 1 while photos are being indexed, otherwise `nil`.
    private(set) var indexingProgress: Double?
    var errorMessage: String?

    var isImmersiveSpaceOpen = false
    /// The browsing window hides while the space is open, so it never covers the memories.
    var isMainWindowOpen = false
    var filter = MediaFilter.all { didSet { showsOnlyPlaces = false } }
    /// Shows the events with a place to stand in, instead of a kind of media.
    var showsOnlyPlaces = false
    /// The event shown in the space; `nil` shows all events.
    var focusedEventID: MemoryEvent.ID?
    /// A photo or video the space should open right away.
    var requestedPhotoID: PhotoItem.ID?
    /// The space should go straight to the event's first spot.
    var isStandingRequested = false

    var layoutStyle = LayoutStyle(rawValue: UserDefaults.standard.string(forKey: "layoutStyle") ?? "") ?? .arc {
        didSet { UserDefaults.standard.set(layoutStyle.rawValue, forKey: "layoutStyle") }
    }
    /// Looks up place names with Apple's geocoder, which sends event coordinates to Apple.
    var usesPlaceNames = UserDefaults.standard.object(forKey: "usesPlaceNames") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(usesPlaceNames, forKey: "usesPlaceNames")
            Task { await refresh() }
        }
    }
    var usesUIKitGrid = false

    let depth = DepthService()
    let objects = ObjectLibrary()
    let lab = LabModel()

    private let indexer = LibraryIndexer()
    private let spotIndexer = SpotIndexer()
    private var changeObserver: LibraryChangeObserver?
    private var startTask: Task<Void, Never>?
    private var isRefreshing = false
    private var needsAnotherRefresh = false

    func event(id: MemoryEvent.ID?) -> MemoryEvent? {
        guard let id else { return nil }
        return events.first { $0.id == id }
    }

    /// A place shows the first photo taken there, because later ones often look at the ground or the sky.
    func coverID(of event: MemoryEvent) -> PhotoItem.ID {
        spots[event.id]?.first?.shots.first?.id ?? event.keyItemID
    }

    func event(containing photoID: String) -> MemoryEvent? {
        events.first { event in event.items.contains { $0.id == photoID } }
    }

    /// Asks for photo access, then loads the library and keeps it up to date.
    ///
    /// The work belongs to the app, not to a window, so closing the window does not stop it.
    func start() {
        guard startTask == nil else { return }
        startTask = Task { await loadLibrary() }
    }

    private func loadLibrary() async {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard status == .authorized || status == .limited else {
            libraryState = .denied
            startTask = nil // Asked again when the window next opens.
            return
        }
        isLimited = status == .limited
        if changeObserver == nil {
            changeObserver = LibraryChangeObserver { [weak self] in
                Task { @MainActor in await self?.refresh() }
            }
        }
        await refresh()
    }

    /// Shows cached events at once, then indexes whatever is new.
    func refresh() async {
        guard libraryState != .denied, changeObserver != nil else { return }
        guard !isRefreshing else {
            needsAnotherRefresh = true
            return
        }
        isRefreshing = true
        defer { isRefreshing = false }

        repeat {
            needsAnotherRefresh = false
            if events.isEmpty { libraryState = .loading }
            let started = ContinuousClock.now
            show(await indexer.loadEvents())
            libraryState = .ready
            do {
                let indexed = try await indexer.indexNewPhotos { [weak self] progress in
                    await self?.setProgress(progress)
                }
                if indexed > 0 { show(await indexer.loadEvents()) }
                lab.recordIndexing(total: events.reduce(0) { $0 + $1.items.count }, indexed: indexed,
                                   events: events.count, duration: ContinuousClock.now - started)
            } catch is CancellationError {
            } catch {
                errorMessage = "The photo index could not be saved. \(error.localizedDescription)"
            }
            indexingProgress = nil
            spots = await spotIndexer.spots(in: events)
            if usesPlaceNames { await indexer.lookUpPlaces { [weak self] in await self?.show($0) } }
        } while needsAnotherRefresh
    }

    private func setProgress(_ progress: Double) { indexingProgress = progress }

    private func show(_ newEvents: [MemoryEvent]) {
        if newEvents != events { events = newEvents }
        if let focusedEventID, event(id: focusedEventID) == nil { self.focusedEventID = nil }
    }
}

/// Tells the app when photos are added, edited or removed while it runs.
private final class LibraryChangeObserver: NSObject, PHPhotoLibraryChangeObserver {
    private let onChange: @Sendable () -> Void

    init(onChange: @escaping @Sendable () -> Void) {
        self.onChange = onChange
        super.init()
        PHPhotoLibrary.shared().register(self)
    }

    deinit { PHPhotoLibrary.shared().unregisterChangeObserver(self) }

    func photoLibraryDidChange(_ changeInstance: PHChange) { onChange() }
}
