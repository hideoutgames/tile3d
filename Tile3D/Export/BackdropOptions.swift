import PhotosUI
import SwiftUI

/// Which picture is behind the model, and whether it fills everything or repeats.
struct BackdropOptions: View {
    @Bindable var export: ExportController
    @State private var question: Question?
    @State private var photo: PhotosPickerItem?

    private enum Question { case photos, files, camera }

    private var backdrops: Backdrops { .shared }
    private var hasPicture: Bool { export.render.backdrop.map(backdrops.all.contains) ?? false }

    var body: some View {
        VStack(spacing: 2) {
            HStack(spacing: 10) {
                ForEach(backdrops.all, id: \.self) { id in sample(id) }
                if backdrops.all.isEmpty {
                    sources { Label("Choose Picture", systemImage: "photo.badge.plus").frame(maxWidth: .infinity, minHeight: 38).background(.fill.tertiary, in: .capsule).contentShape(.capsule) }
                } else {
                    sources { Image(systemName: "plus").font(.callout.weight(.medium)).frame(width: 34, height: 34).background(.fill.tertiary, in: .circle).contentShape(.circle) }
                    Spacer(minLength: 0)
                }
            }
            .frame(height: 38)
            HStack(spacing: 14) {
                if hasPicture {
                    Picker("Layout", selection: $export.render.tilesBackdrop.animation(.snappy(duration: 0.2))) {
                        Text("Full").tag(false)
                        Text("Tiled").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 132)
                    if export.render.tilesBackdrop { Slider(value: size, in: -5...0) { Text("Size") }.transition(.opacity) } else { Spacer(minLength: 0) }
                }
            }
            .labelsHidden()
            .frame(height: 34)
        }
        .padding(.top, 8)
        .photosPicker(isPresented: isAsking(.photos), selection: $photo, matching: .images, preferredItemEncoding: .current)
        .onChange(of: photo) {
            guard let chosen = photo else { return }
            photo = nil
            Task { await export.addBackdrop(try? await chosen.loadTransferable(type: Data.self)) }
        }
        .fileImporter(isPresented: isAsking(.files), allowedContentTypes: [.image]) { result in
            switch result {
            case .success(let file): Task { await export.addBackdrop(await file.contents()) }
            case .failure(let error): export.editor.problem = Editor.Problem(title: "The image can’t be opened.", error)
            }
        }
        .fullScreenCover(isPresented: isAsking(.camera)) {
            CameraPicker { image in Task { await export.addBackdrop(image.jpegData(compressionQuality: 0.95)) } }.ignoresSafeArea()
        }
    }

    /// Every step doubles it, because a small tile is changed by as little as a large one.
    private var size: Binding<Float> { Binding { log2(export.render.backdropSize) } set: { export.render.backdropSize = exp2($0) } }

    private func isAsking(_ kind: Question) -> Binding<Bool> { Binding { question == kind } set: { if !$0, question == kind { question = nil } } }

    private func sample(_ id: UUID) -> some View {
        Chip(isChosen: export.render.backdrop == id) { export.render.backdrop = id } fill: {
            if let image = backdrops.samples[id] { Image(uiImage: image).resizable().interpolation(image.size.width < 64 ? .none : .medium).scaledToFill() } else { Color.clear.background(.fill.tertiary) }
        }
        .contextMenu {
            Button("Remove", systemImage: "trash", role: .destructive) {
                backdrops.remove(id)
                if export.render.backdrop == id { export.render.backdrop = backdrops.all.first }
            }
        }
        .task { await backdrops.readSample(of: id) }
        .accessibilityLabel("Picture \((backdrops.all.firstIndex(of: id) ?? 0) + 1)")
    }

    private func sources(@ViewBuilder label: () -> some View) -> some View {
        Menu {
            Button("Photos", systemImage: "photo.on.rectangle") { question = .photos }
            Button("Files", systemImage: "folder") { question = .files }
            if CameraPicker.isAvailable { Button("Camera", systemImage: "camera") { question = .camera } }
            PasteButton(supportedContentTypes: [.image]) { providers in
                guard let picture = providers.first(where: \.isPicture)?.picture else { return }
                Task { await export.addBackdrop(await picture.value) }
            }
        } label: {
            label()
        }
        .menuOrder(.fixed)
        .buttonStyle(.plain)
        .accessibilityLabel("Choose Picture")
    }
}
