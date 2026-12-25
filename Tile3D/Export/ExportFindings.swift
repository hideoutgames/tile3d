import SwiftUI

/// Telling people about doubled and missing tiles before a model goes to another app.
extension ExportController {
    /// Everything that the findings depend on.
    var checkKey: [AnyHashable] {
        guard kind == .model else { return [] }
        var key: [AnyHashable] = [ignoredFindings]
        for object in checkedObjects {
            key.append(object.id)
            for layer in object.layers { key += [layer.id, layer.mesh.revision, layer.isShown, layer.isCollision] as [AnyHashable] }
        }
        for sheet in editor.project.sheets { key += sheet.contentKey }
        return key
    }

    /// What goes into the file, and objects that people expect there although nothing is in them.
    private var checkedObjects: [SceneObject] {
        if case .object = subject { return exportedObjects }
        return exportedObjects + editor.project.objects.filter { object in object.layers.allSatisfy { $0.mesh.isEmpty } }
    }

    func check() async {
        let key = checkKey
        guard !key.isEmpty else { return findings = (key, []) }
        let found = await Self.findings(in: checkedObjects, of: editor.project, beside: ignoredFindings)
        if !Task.isCancelled { findings = (key, found) }
    }

    @concurrent private nonisolated static func findings(in objects: [SceneObject], of project: Project, beside ignored: Set<String>) async -> [Finding] {
        project.findings(in: objects, beside: ignored)
    }

    /// Goes to the first layer with such a place and takes everything there in hand.
    func show(_ finding: Finding) {
        guard findings.key == checkKey, let first = finding.spots.first else { return }
        let modeling = editor.modeling!, spots = finding.spots.filter { $0.owner == first.owner }
        editor.mode = .model
        switch finding.kind {
        case .empty: return modeling.select(objects: Set(finding.spots.map(\.owner)))
        case .doubled:
            editor.activateLayer(first.owner)
            modeling.select(faces: Set(spots.flatMap(\.numbers)))
        case .missing:
            editor.activateLayer(first.owner)
            modeling.select(faces: [])
            modeling.elementKind = .edge
            modeling.selection = ModelSelection(edges: Set(spots.flatMap(\.edges)))
        }
        editor.focus()
    }

    func fix(_ finding: Finding) {
        // The numbers of tiles mean something else as soon as the model has changed.
        guard findings.key == checkKey else { return }
        editor.change(finding.kind.step) { $0.fix(finding) }
        editor.validate()
        findings.list.removeAll { $0.kind == finding.kind }
    }

    /// Some gaps are windows. Whoever says so once is never asked about them again.
    func ignore(_ finding: Finding) {
        ignoredFindings.formUnion(finding.spots.map { $0.name(finding.kind) })
        findings.list.removeAll { $0.kind == finding.kind }
    }
}

extension Finding {
    var title: LocalizedStringResource {
        let count = spots.count
        return switch kind {
        case .doubled: count == 1 ? "1 overlapping tile" : "\(count) overlapping tiles"
        case .missing: count == 1 ? "1 missing tile" : "\(count) missing tiles"
        case .empty: count == 1 ? "1 empty object" : "\(count) empty objects"
        }
    }
}

extension Finding.Kind {
    var fix: LocalizedStringResource { self == .missing ? "Fill" : "Remove" }

    fileprivate var step: StepName {
        switch self {
        case .doubled: StepName("Remove Overlapping", "square.on.square.dashed")
        case .missing: StepName("Fill", "square.fill")
        case .empty: .delete
        }
    }
}

/// Takes no room for as long as everything is fine.
struct FindingRows: View {
    let export: ExportController

    var body: some View {
        VStack(spacing: 2) {
            ForEach(export.findings.list) { finding in
                HStack(spacing: 8) {
                    Button { export.show(finding) } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                            Text(finding.title).monospacedDigit()
                            Spacer(minLength: 0)
                        }
                        .frame(minHeight: 44)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Shows them on the model")
                    Button { export.fix(finding) } label: { Text(finding.kind.fix) }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                }
                .padding(.leading, 10)
                .contentShape(.contextMenuPreview, .rect(cornerRadius: 14))
                .contextMenu {
                    Button("Show", systemImage: "scope") { export.show(finding) }
                    Button("Ignore", systemImage: "eye.slash") { export.ignore(finding) }
                }
                .transition(.opacity)
            }
        }
        .animation(.snappy(duration: 0.25), value: export.findings.list)
        .task(id: export.checkKey) { await export.check() }
    }
}
