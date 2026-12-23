import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Pastes pictures. Only a button of the system gets the clipboard of another app without a question, and it can look like the buttons beside it.
struct PasteControl: UIViewRepresentable {
    enum Look { case symbol(cornerRadius: CGFloat), capsule }

    let look: Look
    let paste: ([NSItemProvider]) -> Void

    /// Looking for the kind of what is there asks nobody anything.
    static var hasPicture: Bool { UIPasteboard.general.hasImages }

    final class Coordinator: NSObject, UIPasteConfigurationSupporting {
        var pasteConfiguration: UIPasteConfiguration? = UIPasteConfiguration(acceptableTypeIdentifiers: [UTType.image.identifier])
        var take: ([NSItemProvider]) -> Void = { _ in }

        func canPaste(_ itemProviders: [NSItemProvider]) -> Bool { itemProviders.contains { $0.hasItemConformingToTypeIdentifier(UTType.image.identifier) } }
        func paste(itemProviders: [NSItemProvider]) { take(itemProviders) }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIPasteControl {
        let configuration = UIPasteControl.Configuration()
        // The system draws it, and knows neither transparent colors nor those that change with the appearance. Whoever shows it gives it a new id then.
        let isDark = context.environment.colorScheme == .dark
        configuration.baseForegroundColor = isDark ? .white : .black
        switch look {
        case .symbol(let cornerRadius):
            configuration.displayMode = .iconOnly
            configuration.cornerStyle = .fixed
            configuration.cornerRadius = cornerRadius
            configuration.baseBackgroundColor = UIColor(white: isDark ? 0.37 : 0.92, alpha: 1)
        case .capsule:
            configuration.displayMode = .iconAndLabel
            configuration.cornerStyle = .capsule
            // Forms stand in sheets, which are a little lighter in the dark.
            let sheet = UITraitCollection { ($0.userInterfaceStyle, $0.userInterfaceLevel) = (isDark ? .dark : .light, .elevated) }
            configuration.baseBackgroundColor = UIColor.secondarySystemGroupedBackground.resolvedColor(with: sheet)
        }
        let control = UIPasteControl(configuration: configuration)
        control.target = context.coordinator
        // Makes the symbol as large as those next to it. The system refuses to paste when the button itself is scaled.
        if case .symbol = look { control.traitOverrides.preferredContentSizeCategory = .extraExtraExtraLarge }
        return control
    }

    func updateUIView(_ control: UIPasteControl, context: Context) { context.coordinator.take = paste }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIPasteControl, context: Context) -> CGSize? { proposal.replacingUnspecifiedDimensions() }
}

extension NSItemProvider {
    var isPicture: Bool { hasItemConformingToTypeIdentifier(UTType.image.identifier) }

    /// The data of a picture. The system only lets it be read for a moment, so that begins right away, and whoever needs it can wait.
    var picture: ReferenceController.Source {
        // Some apps offer a kind of their own first, which nobody else can read.
        let readable = Set(CGImageSourceCopyTypeIdentifiers() as? [String] ?? [])
        let kind = registeredTypeIdentifiers.first(where: readable.contains) ?? UTType.image.identifier
        let (answers, answer) = AsyncStream.makeStream(of: Data?.self)
        _ = loadDataRepresentation(forTypeIdentifier: kind) { data, _ in
            answer.yield(data)
            answer.finish()
        }
        return { await answers.first { _ in true } ?? nil }
    }
}
