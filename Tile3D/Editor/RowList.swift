import UIKit

/// A list with rows that can be dragged, and that is still easy to scroll.
final class RowList: UICollectionView {
    init() {
        var layout = UICollectionLayoutListConfiguration(appearance: .plain)
        layout.showsSeparators = false
        layout.backgroundColor = .clear
        super.init(frame: .zero, collectionViewLayout: UICollectionViewCompositionalLayout.list(using: layout))
        backgroundColor = .clear
        showsVerticalScrollIndicator = false
        dragInteractionEnabled = true
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    /// The system picks up a row after such a short moment that many fingers rest longer than that before they begin to scroll.
    override func addInteraction(_ interaction: any UIInteraction) {
        super.addInteraction(interaction)
        (interaction as? UIDragInteraction)?.liftBehavior = .extended
    }
}
