import Foundation
import Observation
import SwiftData

/// Opens the library on disk. If it can't be opened, nothing is deleted:
/// the app shows what went wrong and lets you try again, or set the old
/// files aside and start a new library.
@MainActor
@Observable
final class LibraryStore {
    /// Where the library lives. Nil keeps it in memory (tests, the demo).
    let url: URL?
    private(set) var container: ModelContainer?
    private(set) var failure: String?
    /// Set after starting fresh: the folder the old files were moved to.
    private(set) var setAsideFolder: URL?

    init(url: URL?) {
        self.url = url
        open()
    }

    /// The app's library: on disk, or in memory for tests and the demo.
    static func forApp() -> LibraryStore {
        let process = ProcessInfo.processInfo
        let inMemory = process.arguments.contains("-inMemoryStore")
            || process.environment["XCTestConfigurationFilePath"] != nil
        return LibraryStore(url: inMemory ? nil : defaultURL)
    }

    /// The file the unversioned app used, so existing libraries are found.
    static var defaultURL: URL {
        URL.applicationSupportDirectory.appending(path: "EntertainmentValue.store")
    }

    func open() {
        do {
            container = try Self.makeContainer(url: url)
            failure = nil
        } catch {
            container = nil
            failure = String(describing: error)
        }
    }

    /// Moves the library's files into a dated folder beside it and opens an
    /// empty library. The old files stay on the phone for recovery.
    func startFresh(now: Date = .now) throws {
        guard let url else {
            open()
            return
        }
        let manager = FileManager.default
        let stamp = now.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false))
            .replacingOccurrences(of: ":", with: "-")
        let folder = url.deletingLastPathComponent().appending(path: "Set aside \(stamp)", directoryHint: .isDirectory)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        for file in Self.storeFiles(for: url) where manager.fileExists(atPath: file.path) {
            try manager.moveItem(at: file, to: folder.appending(path: file.lastPathComponent))
        }
        setAsideFolder = folder
        open()
    }

    /// The store and the files SQLite keeps beside it.
    static func storeFiles(for url: URL) -> [URL] {
        [url, URL(filePath: url.path + "-shm"), URL(filePath: url.path + "-wal")]
    }

    static func makeContainer(url: URL?) throws -> ModelContainer {
        if let url {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        do {
            return try openLatest(url: url)
        } catch let openError {
            // Libraries written before versioning have no version token, so a
            // staged plan cannot start. Open them as V1 first, then migrate.
            guard let url, FileManager.default.fileExists(atPath: url.path) else { throw openError }
            do {
                try stampUnversionedStore(at: url)
                return try openLatest(url: url)
            } catch {
                throw openError
            }
        }
    }

    private static func openLatest(url: URL?) throws -> ModelContainer {
        try ModelContainer(
            for: LibrarySchema.latest,
            migrationPlan: LibraryMigrationPlan.self,
            configurations: configuration(schema: LibrarySchema.latest, url: url)
        )
    }

    /// Writes the V1 version token onto an unversioned store that matches
    /// the models shipped before versioning.
    private static func stampUnversionedStore(at url: URL) throws {
        let schema = Schema(versionedSchema: SchemaV1.self)
        let container = try ModelContainer(
            for: schema,
            configurations: configuration(schema: schema, url: url)
        )
        try container.mainContext.save()
    }

    private static func configuration(schema: Schema, url: URL?) -> ModelConfiguration {
        if let url {
            ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
        } else {
            ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        }
    }
}
