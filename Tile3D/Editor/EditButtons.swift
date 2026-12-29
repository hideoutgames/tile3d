import SwiftUI

/// Copy, Paste, Duplicate and Delete. They are always together and in this order, whatever is in hand, so that nobody has to look for them.
/// With nothing in hand, only the way to paste something is left.
struct EditButtons: View {
    let hasSelection: Bool
    /// Edges and points are no things of their own, so there is nothing to make a copy of.
    var canCopy = true
    var canDuplicate = true
    /// Without room for all of them, Copy and Paste are in a menu for as long as something is in hand.
    var showsClipboard = true
    /// Why there is nothing to paste. Nil when there is.
    let pasteNeeds: LocalizedStringResource?
    let copy: () -> Void
    let paste: () -> Void
    let duplicate: () -> Void
    let delete: () -> Void

    var body: some View {
        if hasSelection || pasteNeeds == nil {
            HStack(spacing: 2) {
                if hasSelection, canCopy, showsClipboard { BarButton(title: "Copy", symbol: "doc.on.doc", action: copy) }
                if pasteNeeds == nil || canCopy, showsClipboard || !hasSelection { BarButton(title: "Paste", symbol: "doc.on.clipboard", action: paste).needs(pasteNeeds) }
                if hasSelection {
                    if canDuplicate { BarButton(title: "Duplicate", symbol: "plus.square.on.square", action: duplicate) }
                    BarButton(title: "Delete", symbol: "trash", action: delete)
                }
            }
            .glassBar()
        }
    }
}
