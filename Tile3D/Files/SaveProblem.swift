import SwiftUI

/// Why a project could not be saved, in words that help.
nonisolated enum SaveProblem: Equatable, Sendable {
    case noSpace
    /// Nobody may change the project, or the folder that it is in.
    case readOnly
    /// The folder is gone.
    case outOfReach
    case other(String)

    init(_ error: (any Error)?) {
        guard let error else {
            self = .outOfReach
            return
        }
        // The system often wraps the real reason into something more general.
        let chain = sequence(first: error as NSError) { $0.userInfo[NSUnderlyingErrorKey] as? NSError }.prefix(8)
        let codes = chain.filter { $0.domain == NSCocoaErrorDomain }.map { CocoaError.Code(rawValue: $0.code) }
        let numbers = chain.filter { $0.domain == NSPOSIXErrorDomain }.map { Int32($0.code) }
        if codes.contains(.fileWriteOutOfSpace) || numbers.contains(ENOSPC) || numbers.contains(EDQUOT) {
            self = .noSpace
        } else if !Set(codes).isDisjoint(with: [.fileWriteNoPermission, .fileReadNoPermission, .fileWriteVolumeReadOnly])
                    || !Set(numbers).isDisjoint(with: [EACCES, EPERM, EROFS]) {
            self = .readOnly
        } else if !Set(codes).isDisjoint(with: [.fileNoSuchFile, .fileReadNoSuchFile]) || numbers.contains(ENOENT) {
            self = .outOfReach
        } else {
            self = .other(error.localizedDescription)
        }
    }

    var message: String {
        switch self {
        case .noSpace: String(localized: "There is no space left on this iPad. Make some room, then try again.")
        case .readOnly: String(localized: "Nothing can be changed where it is stored. Save a copy to keep your work.")
        case .outOfReach: String(localized: "The place where it is stored can’t be reached. Save a copy to keep your work.")
        case .other(let reason): reason
        }
    }
}

/// Another device has changed the same project at the same time.
struct SavedConflict {
    /// What the other device is called, when the system knows that.
    var device: String?
    /// Its version, which is a project of its own now.
    var copy: ProjectItem
}

/// Tells that a project is not saved. There is no way around it: people have to choose what happens next.
struct SaveAlert<Actions: View>: ViewModifier {
    /// The project that is not saved, or nil when everything is fine.
    let session: ProjectSession?
    @Binding var isShown: Bool
    let retry: (ProjectSession) -> Void
    let saveCopy: (ProjectSession) -> Void
    /// What else people can do.
    @ViewBuilder let others: (ProjectSession) -> Actions

    func body(content: Content) -> some View {
        content.alertInTurn(Text("“\(session?.name ?? "")” can’t be saved."), isPresented: $isShown, presenting: session) { session in
            Button("Try Again") { retry(session) }
            Button("Save a Copy") { saveCopy(session) }
            others(session)
        } message: { session in
            Text(session.problem?.message ?? "")
        }
    }
}
