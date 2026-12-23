import AVFoundation
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// The switch in the bar at the top. The first time, it asks where a picture should come from. From then on it shows and hides all of them.
struct ReferenceSwitch: View {
    let references: ReferenceController
    @State private var isAsking = false
    /// Opens as soon as the popover is gone, because there is only room for one of them.
    @State private var next: ReferenceController.Question?

    private var isOn: Binding<Bool> {
        Binding { references.all.isEmpty ? isAsking : !references.isHidden } set: { isOn in
            if references.all.isEmpty { isAsking = isOn } else { references.isHidden = !isOn }
        }
    }

    var body: some View {
        Toggle("Pictures", systemImage: "photo", isOn: isOn)
            .popover(isPresented: $isAsking) {
                FirstReference(references: references) { (next, isAsking) = ($0, false) }
                    .onDisappear {
                        if let next { references.ask(next) }
                        next = nil
                    }
            }
    }
}

/// Asks for the first picture. The bar at the top has no room for menus, so this looks like the options beside it.
struct FirstReference: View {
    let references: ReferenceController
    /// Closes the popover, and opens what somebody has chosen.
    let go: (ReferenceController.Question?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Reference Picture").font(.headline)
            HStack(spacing: 10) {
                tile("Photos", "photo.on.rectangle") { go(.photos) }
                tile("Files", "folder") { go(.files) }
                if CameraPicker.isAvailable { tile("Camera", "camera") { go(.camera) } }
                tile("Paste", "doc.on.clipboard") {
                    references.paste()
                    go(nil)
                }
                .disabled(!UIPasteboard.general.hasImages)
            }
        }
        .padding(20)
    }

    private func tile(_ title: LocalizedStringKey, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { TileLabel(title: title, symbol: symbol) }
            .buttonStyle(.plain)
            .hoverEffect(.highlight)
    }

    private struct TileLabel: View {
        let title: LocalizedStringKey
        let symbol: String
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            VStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 20, weight: .medium))
                    .frame(width: 76, height: 52)
                    .background(.quaternary.opacity(0.7), in: .rect(cornerRadius: 16))
                Text(title).font(.caption).foregroundStyle(.secondary)
            }
            .opacity(isEnabled ? 1 : 0.35)
            .contentShape(.rect)
        }
    }
}

/// All places that a picture can come from, for a menu.
struct ReferenceSources: View {
    let references: ReferenceController
    /// The picture that makes room for the new one.
    var replaced: Reference.ID?

    var body: some View {
        Button("Photos", systemImage: "photo.on.rectangle") { references.ask(.photos, replacing: replaced) }
        Button("Files", systemImage: "folder") { references.ask(.files, replacing: replaced) }
        if CameraPicker.isAvailable { Button("Camera", systemImage: "camera") { references.ask(.camera, replacing: replaced) } }
        PasteButton(supportedContentTypes: [.image]) { references.add($0, replacing: replaced) }
    }
}

/// Everything that asks something about pictures, for a view that is always there.
struct ReferencePickers: ViewModifier {
    @Bindable var references: ReferenceController
    @State private var photos: [PhotosPickerItem] = []

    private func isAsking(_ question: ReferenceController.Question) -> Binding<Bool> {
        Binding { references.question == question } set: { if !$0, references.question == question { references.question = nil } }
    }

    private var isReplacing: Bool { references.replaced != nil }

    func body(content: Content) -> some View {
        content
            .photosPicker(
                isPresented: isAsking(.photos), selection: $photos, maxSelectionCount: isReplacing ? 1 : nil, matching: .images, preferredItemEncoding: .current)
            .onChange(of: photos) {
                guard !photos.isEmpty else { return }
                references.add(photos.map { photo in { try? await photo.loadTransferable(type: Data.self) } }, replacing: references.replaced)
                photos = []
            }
            .fileImporter(isPresented: isAsking(.files), allowedContentTypes: [.image], allowsMultipleSelection: !isReplacing) { result in
                references.add(((try? result.get()) ?? []).map { url in { await url.contents() } }, replacing: references.replaced)
            }
            .fullScreenCover(isPresented: isAsking(.camera)) {
                CameraPicker { image in references.add([{ image.jpegData(compressionQuality: 0.95) }], replacing: references.replaced) }.ignoresSafeArea()
            }
            .alert("Remove Picture?", isPresented: isAsking(.removal)) {
                Button("Cancel", role: .cancel) {}
                Button("Remove", role: .destructive) { references.removeSelected() }
            } message: {
                Text("This can’t be undone.")
            }
    }
}

private nonisolated extension URL {
    /// Reads a file that somebody chose, without holding up the interface.
    @concurrent func contents() async -> Data? {
        let access = ScopedAccess(self)
        defer { withExtendedLifetime(access) {} }
        return try? Data(contentsOf: self)
    }
}

extension ReferenceController {
    /// Adds the pictures on the clipboard, if there are any.
    func paste() { add(UIPasteboard.general.itemProviders) }

    /// Adds everything from the clipboard or from below a finger that is a picture.
    func add(_ providers: [NSItemProvider], at point: CGPoint? = nil, replacing replaced: Reference.ID? = nil) {
        add(providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.image.identifier) }.map { provider in
            // The system only lets it be read for a moment, so that begins right away.
            let (answers, answer) = AsyncStream.makeStream(of: Data?.self)
            _ = provider.loadDataRepresentation(for: .image) { data, _ in
                answer.yield(data)
                answer.finish()
            }
            return { await answers.first { _ in true } ?? nil }
        }, at: point, replacing: replaced)
    }
}

/// Takes a picture with the camera, such as one of a drawing on the desk.
struct CameraPicker: UIViewControllerRepresentable {
    let take: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    /// Somebody who has refused access would only see a black screen.
    static var isAvailable: Bool {
        UIImagePickerController.isSourceTypeAvailable(.camera) && ![.denied, .restricted].contains(AVCaptureDevice.authorizationStatus(for: .video))
    }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let finish: (UIImage?) -> Void

        init(finish: @escaping (UIImage?) -> Void) { self.finish = finish }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            finish(info[.originalImage] as? UIImage)
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { finish(nil) }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator { image in
            if let image { take(image) }
            dismiss()
        }
    }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: UIImagePickerController, context: Context) {}
}

// MARK: Dropping

/// A picture that is dragged over from another app.
private nonisolated struct DroppedPicture: Transferable, Sendable {
    var data: Data

    static var transferRepresentation: some TransferRepresentation { DataRepresentation(importedContentType: .image) { DroppedPicture(data: $0) } }
}

extension View {
    /// Pictures that are dropped on the canvas become cards.
    func takesDroppedPictures(_ references: ReferenceController) -> some View { modifier(PictureDrop(references: references)) }
}

private struct PictureDrop: ViewModifier {
    let references: ReferenceController
    @State private var origin = CGPoint.zero

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGPoint.self) { $0.frame(in: .global).origin } action: { origin = $0 }
            .dropDestination(for: DroppedPicture.self, isEnabled: references.isAllowed) { pictures, session in
                references.add(pictures.map { picture in { picture.data } }, at: CGPoint(x: session.location.x + origin.x, y: session.location.y + origin.y))
            }
    }
}
