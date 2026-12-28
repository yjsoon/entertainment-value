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
            // The shipped app wrote an unversioned schema, not SchemaV1.
            let schema = Schema([SchemaV1.Item.self, SchemaV1.Log.self, SchemaV1.Service.self, SchemaV1.Purchase.self])
            let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: url))
            let item = SchemaV1.Item()
            item.title = "Andor"
            item.kindRaw = "tv"
            container.mainContext.insert(item)
            let log = SchemaV1.Log()
            log.count = 2
            log.item = item
            container.mainContext.insert(log)

            let game = SchemaV1.Item()
            game.title = "Hades II"
            game.kindRaw = "game"
            container.mainContext.insert(game)
            let session = SchemaV1.Log()
            session.item = game
            container.mainContext.insert(session)
            let purchase = SchemaV1.Purchase()
            purchase.itemID = game.id
            container.mainContext.insert(purchase)

            let book = SchemaV1.Item()
            book.title = "Piranesi"
            book.kindRaw = "book"
            book.freeReasonRaw = "library"
            container.mainContext.insert(book)
            let read = SchemaV1.Log()
            read.item = book
            read.freeReasonRaw = "library"
            container.mainContext.insert(read)
            try container.mainContext.save()
        }

        let container = try LibraryStore.makeContainer(url: url)
        let items = try container.mainContext.fetch(FetchDescriptor<Item>())
        let andor = try #require(items.first { $0.title == "Andor" })
        let log = try #require(andor.logs?.first)
        #expect(log.count == 2)
        #expect(log.origin == .you)
        #expect(log.paid == .unknown)

        // Purchases and free reasons could only have come from you.
        let game = try #require(items.first { $0.title == "Hades II" })
        #expect(game.paid == .bought(guessed: false))
        #expect(game.logs?.first?.paid == .bought(guessed: false))
        let book = try #require(items.first { $0.title == "Piranesi" })
        #expect(book.paid == .free(.library, guessed: false))
        #expect(book.logs?.first?.paid == .free(.library, guessed: false))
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
