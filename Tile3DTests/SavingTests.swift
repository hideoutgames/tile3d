import Foundation
import simd
import Testing
import UIKit
@testable import Tile3D

/// Nobody loses work without a word, whatever happens to the file.
@MainActor @Suite(.timeLimit(.minutes(1)))
struct SavingTests {
    private let folder: URL
    private let store: ProjectStore
    /// Where a project lies that is not in the folder of the app.
    private let elsewhere: URL

    init() throws {
        let name = "SavingTests-\(UUID().uuidString)", files = FileManager.default
        folder = URL.temporaryDirectory.appending(path: name, directoryHint: .isDirectory)
        elsewhere = URL.temporaryDirectory.appending(path: "\(name)-elsewhere", directoryHint: .isDirectory)
        for place in [folder, elsewhere] { try files.createDirectory(at: place, withIntermediateDirectories: true) }
        store = ProjectStore(folder: folder, defaults: UserDefaults(suiteName: name))
    }

    private func openElsewhere(_ name: String) async throws -> ProjectSession {
        let url = elsewhere.appending(path: "\(name).tile3d", directoryHint: .isDirectory)
        try ProjectPackage.write(.starter()).write(to: url, originalContentsURL: nil)
        let item = store.add(url), file = ProjectFile(url)
        #expect(await file.openProject())
        return ProjectSession(file: file, item: item, store: store)
    }

    private func setWritable(_ isWritable: Bool) throws {
        try FileManager.default.setAttributes([.posixPermissions: isWritable ? 0o755 : 0o555], ofItemAtPath: elsewhere.path(percentEncoded: false))
    }

    private func name(_ url: URL) throws -> String { try ProjectPackage.read(FileWrapper(url: url)).objects[0].name }

    @Test func aFailedSaveIsToldUntilItWorks() async throws {
        let session = try await openElsewhere("Locked")
        try setWritable(false)
        defer { try? setWritable(true) }
        session.editor.change { $0.objects[0].name = "Changed" }
        #expect(await !session.save())
        #expect(session.problem == .readOnly && session.showsProblem)
        #expect(session.file.hasUnsavedChanges)
        // Leaving does not work either, and nothing is thrown away.
        session.showsProblem = false
        #expect(await !session.close())
        #expect(session.problem != nil && session.editor.project.objects[0].name == "Changed")
        session.editor.change { $0.objects[0].name = "Changed again" }

        try setWritable(true)
        #expect(await session.close())
        #expect(session.problem == nil)
        #expect(try name(session.item.url) == "Changed again")
    }

    /// Projects that somebody shares can be looked at only. The system would give up on them without a word, or go on with a copy that nobody
    /// has asked for.
    @Test(arguments: [true, false]) func projectsThatNobodyMayChangeAreTold(_ isFolderLocked: Bool) async throws {
        let session = try await openElsewhere("Shared"), url = session.file.fileURL, path = url.path(percentEncoded: false)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: path)
        if isFolderLocked { try setWritable(false) }
        defer { try? setWritable(true) }
        // Looking at it is fine.
        #expect(await session.save())
        #expect(session.problem == nil)
        session.editor.change { $0.objects[0].name = "Changed" }
        // The system is the first to try.
        #expect(await !withCheckedContinuation { answer in session.file.autosave { answer.resume(returning: $0) } })
        #expect(session.problem == .readOnly && session.showsProblem)
        #expect(await !session.close())
        #expect(session.file.fileURL == url && session.file.hasUnsavedChanges)
        let before = try name(url)
        #expect(await session.saveCopy())
        #expect(session.problem == nil && session.item.name == "Shared" && !session.item.isElsewhere)
        session.editor.change { $0.objects[0].name = "Changed again" }
        #expect(await session.close())
        #expect(try name(session.item.url) == "Changed again")
        #expect(try name(url) == before)
    }

    /// People read it once, and not with every attempt of the system to save.
    @Test func theSystemSavingAgainDoesNotAskAgain() async throws {
        let session = try await openElsewhere("Quiet")
        try setWritable(false)
        defer { try? setWritable(true) }
        session.editor.change { $0.objects[0].name = "Changed" }
        func autosave() async -> Bool { await withCheckedContinuation { answer in session.file.autosave { answer.resume(returning: $0) } } }
        #expect(await !autosave())
        #expect(session.showsProblem)
        session.showsProblem = false
        #expect(await !autosave())
        #expect(!session.showsProblem && session.problem != nil)
        try setWritable(true)
        #expect(await autosave())
        #expect(session.problem == nil)
        #expect(await session.close())
    }

    @Test func aCopyWithoutRoomForItIsNoCopy() async throws {
        let session = try await openElsewhere("Full")
        session.editor.change { $0.objects[0].name = "Changed" }
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path(percentEncoded: false))
        #expect(await !session.saveCopy())
        #expect(session.problem == .readOnly && session.showsProblem && session.file.hasUnsavedChanges)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path(percentEncoded: false))
        #expect(await session.save())
        #expect(session.problem == nil)
        #expect(await session.close())
        #expect(try name(session.item.url) == "Changed")
    }

    @Test func workGoesOnInACopy() async throws {
        let session = try await openElsewhere("Gone")
        for index in 0..<5 { session.editor.inOneStep { session.editor.change { $0.objects[0].name = "\(index)" } } }
        try setWritable(false)
        defer { try? setWritable(true) }
        #expect(await !session.save())
        try setWritable(true)
        let old = session.item.url
        #expect(await session.saveCopy())
        #expect(session.problem == nil && !session.item.isElsewhere)
        // The old file is not touched, even if somebody could.
        #expect(try name(old) != "4")
        #expect(session.item.url.deletingLastPathComponent().lastPathComponent == folder.lastPathComponent)
        session.editor.inOneStep { session.editor.change { $0.objects[0].name = "Later" } }
        #expect(await session.close())
        #expect(try name(session.item.url) == "Later")
        #expect(store.items.contains { $0.name == "Gone" && !$0.isElsewhere })
        let file = ProjectFile(session.item.url)
        #expect(await file.openProject())
        #expect(file.document.history.past.count == 6)
        #expect(await file.closeProject())
    }

    /// Somebody deletes the project in Files while it is open here.
    @Test func aDeletedProjectCanStillBeSaved() async throws {
        let session = try await openElsewhere("Deleted")
        session.editor.change { $0.objects[0].name = "Changed" }
        try FileManager.default.removeItem(at: session.item.url)
        if await !session.save() { #expect(await session.saveCopy()) }
        #expect(await session.close())
        #expect(try name(session.item.url) == "Changed")
    }

    @Test func discardingLeavesTheFileAlone() async throws {
        let session = try await openElsewhere("Discarded"), before = try name(session.item.url)
        try setWritable(false)
        session.editor.change { $0.objects[0].name = "Changed" }
        #expect(await !session.close())
        try setWritable(true)
        await session.file.closeWithoutSaving()
        #expect(session.file.documentState.contains(.closed))
        #expect(try name(session.item.url) == before)
    }

    @Test func reasonsAreFoundWhereTheSystemHidesThem() {
        func wrapped(_ error: NSError) -> NSError { NSError(domain: NSCocoaErrorDomain, code: CocoaError.fileWriteUnknown.rawValue, userInfo: [NSUnderlyingErrorKey: error]) }
        #expect(SaveProblem(CocoaError(.fileWriteOutOfSpace)) == .noSpace)
        #expect(SaveProblem(wrapped(NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC)))) == .noSpace)
        #expect(SaveProblem(wrapped(NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES)))) == .readOnly)
        #expect(SaveProblem(CocoaError(.fileNoSuchFile)) == .outOfReach)
        #expect(SaveProblem(nil) == .outOfReach)
        if case .other(let reason) = SaveProblem(CocoaError(.coderInvalidValue)) { #expect(!reason.isEmpty) } else { Issue.record("Another reason") }
    }

    // MARK: Meanwhile

    /// The app can be gone at any time. The system would only save every ten seconds or so.
    @Test func workIsSavedInEveryPause() async throws {
        let session = try await openElsewhere("Crash"), url = session.item.url
        func waitUntilSaved(as wanted: String) async throws {
            let start = ContinuousClock.now
            while try name(url) != wanted, start.duration(to: .now) < .seconds(6) { try await Task.sleep(for: .milliseconds(50)) }
            #expect(try name(url) == wanted)
        }
        session.editor.inOneStep { session.editor.change { $0.objects[0].name = "First" } }
        try await waitUntilSaved(as: "First")
        // Work goes on without a pause, and in the middle of a drag nothing is saved.
        for index in 0..<30 {
            session.editor.inOneStep { session.editor.change { $0.objects[0].name = "\(index)" } }
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(try name(url) != "First")
        session.editor.beginChange()
        session.editor.change { $0.objects[0].name = "Half" }
        try await Task.sleep(for: .seconds(3))
        #expect(try name(url) != "Half")
        session.editor.endChange()
        try await waitUntilSaved(as: "Half")
        // A step that was taken back is a change as well.
        session.editor.undo()
        try await waitUntilSaved(as: "29")
        #expect(session.problem == nil)
        #expect(await session.close())
    }

    /// Only the project knows its folder, so choosing one is worth saving although no model has changed.
    @Test func theFolderForExportsIsSaved() async throws {
        let session = try await openElsewhere("Place"), place = UUID()
        #expect(!session.file.hasUnsavedChanges)
        session.editor.exportPlace = place
        #expect(session.file.hasUnsavedChanges)
        let start = ContinuousClock.now
        while session.file.hasUnsavedChanges, start.duration(to: .now) < .seconds(6) { try await Task.sleep(for: .milliseconds(50)) }
        // The app is gone here, and somebody opens the project again.
        let file = ProjectFile(session.item.url)
        #expect(await file.openProject())
        #expect(file.document.tools?.exportPlace == place)
        #expect(await file.closeProject())
        #expect(await session.close())
    }

    // MARK: Two devices

    private final class Version: FileVersion {
        let url: URL
        let localizedNameOfSavingComputer: String?
        var isResolved = false

        init(_ url: URL, _ device: String?) { (self.url, localizedNameOfSavingComputer) = (url, device) }
    }

    @Test func versionsOfOtherDevicesBecomeProjects() async throws {
        let session = try await openElsewhere("Shared")
        func version(_ name: String, _ device: String?) throws -> Version {
            var project = Project.starter()
            project.objects[0].name = name
            let url = elsewhere.appending(path: "\(UUID().uuidString).tile3d", directoryHint: .isDirectory)
            try ProjectPackage.write(project).write(to: url, originalContentsURL: nil)
            return Version(url, device)
        }
        let versions = [try version("Theirs", "iPad: Kitchen"), try version("Other", nil), Version(elsewhere.appending(path: "missing.tile3d"), "Phone")]
        let conflicts = await store.keep(versions, of: session.item.url)
        #expect(conflicts.map(\.copy.name) == ["Shared (iPad- Kitchen)", "Shared"])
        #expect(try conflicts.map { try name($0.copy.url) } == ["Theirs", "Other"])
        #expect(versions.map(\.isResolved) == [true, true, false])
        #expect(store.items.contains { $0.name == "Shared (iPad- Kitchen)" })
        #expect(await session.close())
    }
}
