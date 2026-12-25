import Foundation
import SwiftData
import Testing
@testable import EntertainmentValue

@Suite("Library store", .serialized)
@MainActor
struct StoreTests {
    private func temporaryURL() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appending(path: "Library.store")
    }

    @Test("The store opens the file the unversioned app wrote")
    func sameFileAsBefore() {
        let old = ModelConfiguration("EntertainmentValue", schema: Schema(versionedSchema: SchemaV1.self))
        #expect(old.url == LibraryStore.defaultURL)
    }

    @Test("A library saved before versioning opens with its logs intact")
    func migratesFromV1() throws {
        let url = try temporaryURL()
        do {
            let schema = Schema(versionedSchema: SchemaV1.self)
            let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: url))
            let item = SchemaV1.Item()
            item.title = "Andor"
            item.kindRaw = "tv"
            container.mainContext.insert(item)
            let log = SchemaV1.Log()
            log.count = 2
            log.item = item
            container.mainContext.insert(log)
            try container.mainContext.save()
        }

        let container = try LibraryStore.makeContainer(url: url)
        let items = try container.mainContext.fetch(FetchDescriptor<Item>())
        #expect(items.map(\.title) == ["Andor"])
        let log = try #require(items.first?.logs?.first)
        #expect(log.count == 2)
        #expect(log.origin == .you)
        #expect(!log.serviceChosen)
        #expect(log.paid == .unknown)
    }

    @Test("Starting fresh sets the old files aside instead of deleting them")
    func startFresh() throws {
        let url = try temporaryURL()
        try "not a database".write(to: url, atomically: true, encoding: .utf8)
        let store = LibraryStore(url: url)
        #expect(store.container == nil)
        #expect(store.failure != nil)

        try store.startFresh()
        #expect(store.container != nil)
        let folder = try #require(store.setAsideFolder)
        let kept = try String(contentsOf: folder.appending(path: "Library.store"), encoding: .utf8)
        #expect(kept == "not a database")
    }
}
