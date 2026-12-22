import MemoryCore
import Photos
import SwiftUI
import UIKit

/// The same grid built on `UICollectionView`, with exact control over what is loaded ahead.
///
/// It is off by default. Turn it on in Settings to compare it with the SwiftUI grid in Instruments.
struct PhotoCollectionView: UIViewControllerRepresentable {
    let events: [MemoryEvent]
    let openInSpace: (MemoryEvent.ID, PhotoItem.ID?) -> Void

    func makeUIViewController(context: Context) -> PhotoGridController { PhotoGridController() }

    func updateUIViewController(_ controller: PhotoGridController, context: Context) {
        controller.openInSpace = openInSpace
        controller.apply(events)
    }
}

final class PhotoGridController: UICollectionViewController, UICollectionViewDataSourcePrefetching {
    var openInSpace: ((MemoryEvent.ID, PhotoItem.ID?) -> Void)?

    private static let cellSide: CGFloat = 140
    private static let targetSize = CGSize(width: PhotoLoader.thumbnailSide, height: PhotoLoader.thumbnailSide)
    private var events: [MemoryEvent] = []
    private var items: [PhotoItem.ID: PhotoItem] = [:]
    private var dataSource: UICollectionViewDiffableDataSource<MemoryEvent.ID, PhotoItem.ID>!

    init() {
        super.init(collectionViewLayout: UICollectionViewCompositionalLayout { _, environment in
            let spacing: CGFloat = 8
            let width = environment.container.effectiveContentSize.width - 32
            let columns = max(1, Int((width + spacing) / (Self.cellSide + spacing)))
            let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .fractionalWidth(1 / CGFloat(columns)),
                                                                heightDimension: .fractionalHeight(1)))
            let group = NSCollectionLayoutGroup.horizontal(
                layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .absolute(Self.cellSide)),
                repeatingSubitem: item, count: columns)
            group.interItemSpacing = .fixed(spacing)
            let section = NSCollectionLayoutSection(group: group)
            section.interGroupSpacing = spacing
            section.contentInsets = .init(top: 0, leading: 16, bottom: 16, trailing: 16)
            section.boundarySupplementaryItems = [.init(
                layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .estimated(60)),
                elementKind: UICollectionView.elementKindSectionHeader, alignment: .top)]
            return section
        })
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Created in code only") }

    override func viewDidLoad() {
        super.viewDidLoad()
        collectionView.backgroundColor = .clear
        collectionView.prefetchDataSource = self

        let cell = UICollectionView.CellRegistration<PhotoCell, PhotoItem.ID> { [weak self] cell, _, id in
            if let item = self?.items[id] { cell.show(item, side: Self.targetSize.width) }
        }
        let header = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(
            elementKind: UICollectionView.elementKindSectionHeader
        ) { [weak self] view, _, indexPath in
            guard let self, self.events.indices.contains(indexPath.section) else { return }
            let event = self.events[indexPath.section]
            var content = view.defaultContentConfiguration()
            content.text = event.title
            content.secondaryText = event.items.count == 1 ? "1 item" : "\(event.items.count) items"
            view.contentConfiguration = content
        }
        dataSource = .init(collectionView: collectionView) { view, indexPath, id in
            view.dequeueConfiguredReusableCell(using: cell, for: indexPath, item: id)
        }
        dataSource.supplementaryViewProvider = { view, _, indexPath in
            view.dequeueConfiguredReusableSupplementary(using: header, for: indexPath)
        }
    }

    func apply(_ newEvents: [MemoryEvent]) {
        loadViewIfNeeded()
        guard newEvents != events else { return }
        let renamed = Set(events.map { "\($0.id)\($0.title)" }).symmetricDifference(newEvents.map { "\($0.id)\($0.title)" })
        events = newEvents
        items = Dictionary(newEvents.flatMap(\.items).map { ($0.id, $0) }) { first, _ in first }
        var snapshot = NSDiffableDataSourceSnapshot<MemoryEvent.ID, PhotoItem.ID>()
        snapshot.appendSections(newEvents.map(\.id))
        for event in newEvents { snapshot.appendItems(event.items.map(\.id), toSection: event.id) }
        // Headers do not refresh on their own when only a title changes.
        snapshot.reloadSections(newEvents.filter { renamed.contains("\($0.id)\($0.title)") }.map(\.id))
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        openInSpace?(events[indexPath.section].id, dataSource.itemIdentifier(for: indexPath))
    }

    // PhotoKit only reuses preheated images when size, mode and options match the later request.
    func collectionView(_ collectionView: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
        PhotoLoader.manager.startCachingImages(for: assets(at: indexPaths), targetSize: Self.targetSize,
                                               contentMode: .aspectFill, options: PhotoLoader.thumbnailOptions())
    }

    func collectionView(_ collectionView: UICollectionView, cancelPrefetchingForItemsAt indexPaths: [IndexPath]) {
        stopCaching(indexPaths)
    }

    override func collectionView(_ collectionView: UICollectionView, didEndDisplaying cell: UICollectionViewCell,
                                 forItemAt indexPath: IndexPath) {
        (cell as? PhotoCell)?.cancel()
        stopCaching([indexPath])
    }

    private func stopCaching(_ indexPaths: [IndexPath]) {
        PhotoLoader.manager.stopCachingImages(for: assets(at: indexPaths), targetSize: Self.targetSize,
                                              contentMode: .aspectFill, options: PhotoLoader.thumbnailOptions())
    }

    private func assets(at indexPaths: [IndexPath]) -> [PHAsset] {
        PhotoLoader.assets(indexPaths.compactMap { dataSource.itemIdentifier(for: $0) })
    }
}

private final class PhotoCell: UICollectionViewCell {
    private let imageView = UIImageView()
    private var load: Task<Void, Never>?

    override init(frame: CGRect) {
        super.init(frame: frame)
        imageView.contentMode = .scaleAspectFill
        imageView.frame = contentView.bounds
        imageView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        contentView.addSubview(imageView)
        contentView.layer.cornerRadius = 12
        contentView.clipsToBounds = true
        contentView.backgroundColor = .tertiarySystemFill
        hoverStyle = .init(effect: .highlight, shape: .rect(cornerRadius: 12))
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Created in code only") }

    func show(_ item: PhotoItem, side: CGFloat) {
        accessibilityLabel = item.spokenLabel
        cancel()
        load = Task { [weak self] in
            let image = await PhotoLoader.image(id: item.id, side: side)
            guard !Task.isCancelled, let image else { return }
            self?.imageView.image = UIImage(cgImage: image)
        }
    }

    func cancel() { load?.cancel() }

    override func prepareForReuse() {
        super.prepareForReuse()
        cancel()
        imageView.image = nil
    }
}
